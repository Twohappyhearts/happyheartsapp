import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import './app_language.dart';
import './auth_service.dart';
import './chat_service.dart';

/// Owns all Care Team chat state for ONE signed-in account: the patient's
/// conversations with the research team (several, by topic) and the one on screen.
/// A new instance is created per account (see ChatScreen); `dispose()` removes the
/// Realtime subscription and every async continuation checks `_alive` + the auth
/// generation so a previous user's data can never land in a new session.
///
/// "New" opens an empty thread; its conversation is created on the server when the
/// first message is sent, so starting one and leaving never adds an empty entry.
class ChatController extends ChangeNotifier {
  ChatController() : _generation = AuthService.instance.generation;

  final int _generation;
  final ChatService _service = ChatService.instance;

  // id -> message of the open conversation. Single merge point => automatic deduplication.
  final Map<String, ChatMessage> _byId = {};
  String? _conversationId;
  RealtimeChannel? _channel;
  bool _alive = true;
  bool _initializing = false;

  /// From a tapped notification while the first load was running.
  String? _openAfterInit;

  /// Changes whenever another conversation is opened or a new one started: async
  /// work for the previous one (pages, Realtime, names) is then dropped.
  int _thread = 0;

  /// The conversation being created for a new thread's first message (shared by
  /// messages sent before it exists).
  Future<String?>? _creating;

  bool isLoading = true;
  bool isLoadingOlder = false;
  bool hasMore = false;
  bool realtimeConnected = false;
  String? error;

  // ---- Conversations ----------------------------------------------------------

  /// The patient's conversations, most recent first.
  List<CareConversation> conversations = const [];
  bool listLoading = false;
  String? listError;

  /// The list of conversations is on screen instead of a conversation.
  bool showingList = false;

  /// The open conversation (null: a new one whose first message is not sent yet).
  String? get conversationId => _conversationId;

  CareConversation? get current {
    final id = _conversationId;
    if (id == null) return null;
    for (final c in conversations) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Team members' names by sender id (see ChatService.staffNames).
  Map<String, String> _staffNames = {};

  /// Sender ids already asked about (a member without a name is not asked
  /// again on every message; names refresh when the app comes back).
  final Set<String> _askedSenders = {};
  bool _loadingNames = false;

  /// Who on the team wrote [message]: their name, or null ("Research Team").
  String? staffNameFor(ChatMessage message) =>
      message.isUserMessage ? null : _staffNames[message.senderId];

  /// Ascending by (createdAt, id): stable ordering.
  List<ChatMessage> get messages {
    final list = _byId.values.toList()
      ..sort((a, b) {
        final c = a.createdAt.compareTo(b.createdAt);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return list;
  }

  bool get _stale =>
      !_alive ||
      AuthService.instance.generation != _generation ||
      !AuthService.instance.isSignedIn;

  void _notify() {
    if (!_alive) return;
    notifyListeners();
  }

  // ---- Initial load: the most recent conversation, or a new one -------------------

  Future<void> init() async {
    if (_initializing) return;
    _initializing = true;
    isLoading = true;
    error = null;
    _notify();
    try {
      final list = await _service.listConversations();
      if (_stale) return;
      conversations = list;
      listError = null;
      if (list.isEmpty) {
        _resetThread(null);
      } else {
        await _load(list.first.id);
      }
    } on ChatException catch (e) {
      if (_stale) return;
      isLoading = false;
      error = e.message;
    } catch (_) {
      if (_stale) return;
      isLoading = false;
      error = appL10n.chatErrorGeneric;
    } finally {
      _initializing = false;
      _notify();
      final pending = _openAfterInit;
      _openAfterInit = null;
      if (pending != null && !_stale) unawaited(open(pending));
    }
  }

  /// Opens a conversation from a tapped notification (after the first load, if
  /// it is still running).
  void openFromNotification(String conversationId) {
    if (_initializing) {
      _openAfterInit = conversationId;
      return;
    }
    unawaited(open(conversationId));
  }

  /// Clears the thread on screen and switches to [conversationId] (null: a new one).
  void _resetThread(String? conversationId) {
    _thread++;
    final ch = _channel;
    _channel = null;
    if (ch != null) unawaited(_service.unsubscribe(ch));
    _byId.clear();
    _staffNames = {};
    _askedSenders.clear();
    _creating = null;
    _conversationId = conversationId;
    hasMore = false;
    isLoadingOlder = false;
    realtimeConnected = false;
    isLoading = conversationId != null;
    error = null;
    showingList = false;
  }

  /// Opens a conversation: subscribe, then its latest page.
  Future<void> _load(String conversationId) async {
    _resetThread(conversationId);
    final thread = _thread;
    _notify();
    try {
      // Subscribe BEFORE the history fetch so nothing is missed in between;
      // anything received is merged by id, so overlap is harmless.
      await _subscribe();
      if (_stale || thread != _thread) return;
      final page = await _service.fetchPage(conversationId);
      if (_stale || thread != _thread) return;
      _merge(page.messages);
      hasMore = page.hasMore;
      isLoading = false;
      error = null;
      unawaited(_loadStaffNames());
    } on ChatException catch (e) {
      if (_stale || thread != _thread) return;
      isLoading = false;
      error = e.message;
    } catch (_) {
      if (_stale || thread != _thread) return;
      isLoading = false;
      error = appL10n.chatErrorGeneric;
    }
    _notify();
  }

  /// Retry after an error: the open conversation again, or everything.
  Future<void> reload() async {
    final id = _conversationId;
    if (id == null || conversations.every((c) => c.id != id)) return init();
    return _load(id);
  }

  // ---- Conversations ------------------------------------------------------------

  void showList() {
    showingList = true;
    _notify();
    unawaited(loadList(silent: conversations.isNotEmpty));
  }

  void showChat() {
    showingList = false;
    _notify();
  }

  Future<void> open(String conversationId) async {
    if (conversationId == _conversationId && error == null) {
      showChat();
      return;
    }
    await _load(conversationId);
  }

  /// An empty thread; its conversation is created with the first message.
  void startNew() {
    _resetThread(null);
    _notify();
  }

  Future<void> loadList({bool silent = false}) async {
    if (!silent) {
      listLoading = true;
      _notify();
    }
    try {
      final list = await _service.listConversations();
      if (_stale) return;
      conversations = list;
      listError = null;
    } on ChatException catch (e) {
      if (_stale) return;
      listError = e.message;
    } catch (_) {
      if (_stale) return;
      listError = appL10n.chatListError;
    } finally {
      if (!_stale) {
        listLoading = false;
        _notify();
      }
    }
  }

  /// Renames a conversation (empty: back to the start of its first message);
  /// throws [ChatException].
  Future<void> rename(String conversationId, String title) async {
    await _service.renameConversation(conversationId, title);
    if (_stale) return;
    await loadList(silent: true);
  }

  /// Removes a conversation from the list (the research team still sees it);
  /// throws [ChatException].
  Future<void> deleteConversation(String conversationId) async {
    await _service.deleteConversation(conversationId);
    if (_stale) return;
    conversations = conversations.where((c) => c.id != conversationId).toList();
    if (conversationId == _conversationId) {
      final keepList = showingList;
      _resetThread(null);
      showingList = keepList;
    }
    _notify();
  }

  // ---- Realtime -------------------------------------------------------------------

  Future<void> _subscribe() async {
    final convId = _conversationId;
    if (convId == null) return;
    final thread = _thread;
    await _service.unsubscribe(_channel);
    _channel = _service.subscribe(
      convId,
      (msg) {
        if (_stale || thread != _thread) return;
        _merge([msg]);
        _notify();
      },
      (status) {
        if (_stale || thread != _thread) return;
        final connected = status == RealtimeSubscribeStatus.subscribed;
        final wasConnected = realtimeConnected;
        realtimeConnected = connected;
        // (Re)connected after a drop: recover anything missed.
        if (connected && !wasConnected && !isLoading) {
          unawaited(resync());
        }
      },
    );
  }

  // ---- Pagination -----------------------------------------------------------------

  Future<void> loadOlder() async {
    final convId = _conversationId;
    if (convId == null || isLoadingOlder || !hasMore || isLoading) return;
    final confirmed = messages.where((m) => m.sendState == SendState.sent);
    if (confirmed.isEmpty) return;
    final thread = _thread;
    isLoadingOlder = true;
    _notify();
    try {
      final page = await _service.fetchPage(convId, before: confirmed.first);
      if (_stale || thread != _thread) return;
      _merge(page.messages);
      hasMore = page.hasMore;
    } catch (_) {
      // Keep existing messages; user can scroll again to retry.
    } finally {
      if (thread == _thread) {
        isLoadingOlder = false;
        _notify();
      }
    }
  }

  // ---- Resync (foreground / reconnect) ----------------------------------------------

  Future<void> resync() async {
    final convId = _conversationId;
    if (convId == null || isLoading) return;
    final thread = _thread;
    try {
      final confirmed = messages
          .where((m) => m.sendState == SendState.sent)
          .toList();
      if (confirmed.isEmpty) {
        final page = await _service.fetchPage(convId);
        if (_stale || thread != _thread) return;
        _merge(page.messages);
        hasMore = page.hasMore;
      } else {
        // Overlap by a few seconds; duplicates are collapsed by id.
        final since = confirmed.last.createdAt.subtract(
          const Duration(seconds: 5),
        );
        final missed = await _service.fetchSince(convId, since);
        if (_stale || thread != _thread) return;
        _merge(missed);
      }
      _notify();
    } catch (_) {}
  }

  /// Called when the app returns to the foreground.
  Future<void> onResumed() async {
    unawaited(loadList(silent: true));
    if (_conversationId == null) {
      if (error != null) await init();
      return;
    }
    if (!realtimeConnected) {
      try {
        await _subscribe();
      } catch (_) {}
    }
    await resync();
    // A team member may have set their name in the meantime.
    unawaited(_loadStaffNames());
  }

  Future<void> _loadStaffNames() async {
    final convId = _conversationId;
    if (convId == null || _loadingNames || _stale) return;
    final thread = _thread;
    _loadingNames = true;
    final asked = {
      for (final m in _byId.values)
        if (!m.isUserMessage && m.senderId != null) m.senderId!,
    };
    try {
      final names = await _service.staffNames(convId);
      if (_stale || thread != _thread) return;
      _askedSenders.addAll(asked);
      if (!mapEquals(names, _staffNames)) {
        _staffNames = names;
        _notify();
      }
    } catch (_) {
      // Keep showing "Research Team"; the next new sender or resume asks again.
    } finally {
      _loadingNames = false;
    }
  }

  // ---- Sending ----------------------------------------------------------------------

  /// Returns the message id used (so the UI can scroll), or null if rejected.
  Future<String?> send(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty || _stale || isLoading) return null;
    if (text.length > 4000) {
      error = null;
      return null;
    }
    final id = newMessageId();
    final pending = ChatMessage(
      id: id,
      senderId: AuthService.instance.userId,
      senderRole: 'user',
      content: text,
      createdAt: DateTime.now(),
      sendState: SendState.pending,
    );
    _byId[id] = pending;
    _notify();
    unawaited(_deliver(pending));
    return id;
  }

  /// Retry re-uses the SAME id, so it can never create a duplicate row.
  Future<void> retry(String messageId) async {
    final m = _byId[messageId];
    if (m == null || m.sendState != SendState.failed) return;
    final pending = m.copyWith(sendState: SendState.pending);
    _byId[messageId] = pending;
    _notify();
    await _deliver(pending);
  }

  /// Discards a failed message the user no longer wants to send.
  void discard(String messageId) {
    final m = _byId[messageId];
    if (m != null && m.sendState == SendState.failed) {
      _byId.remove(messageId);
      _notify();
    }
  }

  /// The new thread's conversation, created once on the server.
  Future<String?> _ensureConversation() {
    final existing = _creating;
    if (existing != null) return existing;
    final thread = _thread;
    final created = () async {
      final id = await _service.createConversation();
      if (_stale || thread != _thread) return null;
      _conversationId = id;
      isLoading = false;
      await _subscribe();
      return id;
    }();
    _creating = created;
    // A failed attempt is tried again with the next send or retry.
    created.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_creating, created)) _creating = null;
      },
    );
    return created;
  }

  Future<void> _deliver(ChatMessage pending) async {
    final thread = _thread;
    final isNew = _conversationId == null;
    try {
      final convId = _conversationId ?? await _ensureConversation();
      if (convId == null || _stale || thread != _thread) return;
      final saved = await _service.send(
        conversationId: convId,
        messageId: pending.id,
        content: pending.content,
      );
      if (_stale || thread != _thread) return;
      // Show the saved row immediately; a later Realtime echo merges by id.
      _byId[saved.id] = saved;
      // The list shows the new conversation, titled after this first message.
      if (isNew) unawaited(loadList(silent: true));
    } catch (_) {
      if (_stale || thread != _thread) return;
      final current = _byId[pending.id];
      // Only mark failed if Realtime hasn't already delivered the saved row.
      if (current != null && current.sendState == SendState.pending) {
        _byId[pending.id] = current.copyWith(sendState: SendState.failed);
      }
    }
    _notify();
  }

  // ---- Editing and deleting -----------------------------------------------------------

  bool _isMine(ChatMessage m) =>
      m.isUserMessage &&
      m.senderId != null &&
      m.senderId == AuthService.instance.userId &&
      m.sendState == SendState.sent &&
      !m.isDeleted;

  /// Your own message, sent less than [ChatService.editWindow] ago and edited
  /// fewer than [ChatService.maxEdits] times.
  bool canEdit(ChatMessage m) =>
      _isMine(m) &&
      m.editCount < ChatService.maxEdits &&
      DateTime.now().difference(m.createdAt) < ChatService.editWindow;

  /// Your own message, sent less than [ChatService.deleteWindow] ago.
  bool canDelete(ChatMessage m) =>
      _isMine(m) &&
      DateTime.now().difference(m.createdAt) < ChatService.deleteWindow;

  /// Edits a message in place; throws [ChatException] with a message to show.
  Future<void> edit(String messageId, String rawText) async {
    final text = rawText.trim();
    final m = _byId[messageId];
    if (m == null || text.isEmpty || _stale) return;
    if (text == m.content) return;
    final thread = _thread;
    final saved = await _service.edit(messageId, text);
    if (_stale || thread != _thread) return;
    _byId[saved.id] = saved;
    _notify();
  }

  /// Deletes a message (it stays as a placeholder); throws [ChatException].
  Future<void> delete(String messageId) async {
    if (_byId[messageId] == null || _stale) return;
    final thread = _thread;
    final saved = await _service.delete(messageId);
    if (_stale || thread != _thread) return;
    _byId[saved.id] = saved;
    _notify();
  }

  // ---- Helpers ----------------------------------------------------------------------------

  void _merge(List<ChatMessage> incoming) {
    // Server copies (from fetch, send response, or Realtime) always replace any
    // local pending/failed copy with the same id.
    var newSender = false;
    for (final m in incoming) {
      _byId[m.id] = m;
      final sender = m.senderId;
      if (!m.isUserMessage &&
          sender != null &&
          !_staffNames.containsKey(sender) &&
          !_askedSenders.contains(sender)) {
        newSender = true;
      }
    }
    // A reply from a team member whose name we do not know yet.
    if (newSender && !isLoading) unawaited(_loadStaffNames());
  }

  @override
  void dispose() {
    _alive = false;
    final ch = _channel;
    _channel = null;
    if (ch != null) unawaited(_service.unsubscribe(ch));
    _byId.clear();
    super.dispose();
  }
}
