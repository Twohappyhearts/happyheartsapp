import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../firebase_options.dart';
import '../presentation/inbox/inbox_screen.dart';
import '../routes/app_routes.dart';
import './app_language.dart';
import './auth_service.dart';
import './supabase_service.dart';

/// Push notifications (Firebase Cloud Messaging).
///
/// While someone is signed in, this phone's FCM token is registered for their
/// account (`register_push_device`, with the app language for the notification
/// text) and the app subscribes to the topic of their group and language
/// (`hh-<role>-<language>`, for broadcasts to a whole group). Signing out removes
/// both. Notifications carry no message text, only what to open:
///   * `team_message` → the Care Team conversation (`ref_id`);
///   * `broadcast` → the Inbox.
///
/// The phone shows them only while the app is in the background. While it is
/// open, the screens update live instead (Realtime): the Inbox count, and the
/// conversation on screen; a message for another conversation gets a short
/// in-app notice with a View button.
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  /// A Care Team conversation to open, from a tapped notification. ChatScreen
  /// takes it (and sets it back to null).
  final ValueNotifier<String?> conversationToOpen = ValueNotifier(null);

  /// For MaterialApp.scaffoldMessengerKey: the in-app notice.
  final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey();

  /// The Care Team conversation on screen, if any (set by ChatScreen).
  String? Function()? conversationOnScreen;

  static const _topicKey = 'push_topic';

  bool _started = false;
  bool _enabled = false;
  String? _token;

  /// What was last registered: account (AuthService.generation) and language.
  int _syncedGeneration = -1;
  String? _syncedLanguage;
  Future<void> _queue = Future.value();

  /// Tapped before the app was ready (cold start, or not signed in yet).
  RemoteMessage? _pendingTap;

  bool get _supported =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid) && SupabaseService.isConfigured;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    if (!_supported) return;
    try {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    } catch (e) {
      debugPrint('PushService: push notifications are off ($e)');
      return;
    }
    _enabled = true;
    final fm = FirebaseMessaging.instance;
    // No system notification while the app is open (see _onForeground).
    unawaited(_quiet(() => fm.setForegroundNotificationPresentationOptions(
          alert: false,
          badge: false,
          sound: false,
        )));
    FirebaseMessaging.onMessage.listen(_onForeground);
    fm.onTokenRefresh.listen((token) {
      _token = token;
      _syncedGeneration = -1;
      _sync();
    });
    FirebaseMessaging.onMessageOpenedApp.listen(_onTap);
    AuthService.instance.addListener(_onChanged);
    AppLanguageController.instance.addListener(_onChanged);
    try {
      final initial = await fm.getInitialMessage();
      if (initial != null) _onTap(initial);
    } catch (_) {}
    _onChanged();
  }

  /// Before signing out (the session is still valid): this phone stops getting
  /// this account's notifications.
  Future<void> signOut() async {
    if (!_enabled) return;
    _pendingTap = null;
    conversationToOpen.value = null;
    _syncedGeneration = -1;
    _syncedLanguage = null;
    _queue = _queue.then((_) => _detach()).catchError((Object _) {});
    try {
      await _queue.timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  // ---- Registration ---------------------------------------------------------

  void _onChanged() {
    _deliverTap();
    _sync();
  }

  /// One registration at a time, in order.
  void _sync() {
    _queue = _queue.then((_) => _register()).catchError((Object e) {
      debugPrint('PushService: registration failed ($e)');
    });
  }

  Future<void> _register() async {
    final auth = AuthService.instance;
    if (!_enabled || !auth.isSignedIn) return;
    final generation = auth.generation;
    final language = AppLanguageController.instance.code;
    if (_syncedGeneration == generation && _syncedLanguage == language) return;

    final fm = FirebaseMessaging.instance;
    final settings = await fm.requestPermission(alert: true, badge: true, sound: true);
    if (auth.generation != generation) return;
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      await _detach();
      _syncedGeneration = generation;
      _syncedLanguage = language;
      return;
    }

    if (Platform.isIOS) {
      // FCM needs the APNs token first (it can take a moment after launch).
      String? apns = await fm.getAPNSToken();
      for (var i = 0; apns == null && i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        apns = await fm.getAPNSToken();
      }
      if (apns == null) return; // e.g. no network yet; retried on the next change
    }
    final token = await fm.getToken();
    if (token == null || auth.generation != generation) return;
    _token = token;

    final client = Supabase.instance.client;
    await client.rpc('register_push_device', params: {
      'p_token': token,
      'p_platform': Platform.isIOS ? 'ios' : 'android',
      'p_language': language,
    });
    final role = await _role(client, auth.userId);
    if (auth.generation != generation) return;
    await _setTopic(role == null ? null : 'hh-$role-$language');
    _syncedGeneration = generation;
    _syncedLanguage = language;
  }

  Future<String?> _role(SupabaseClient client, String? userId) async {
    if (userId == null) return null;
    final row = await client
        .from('account_roles')
        .select('role')
        .eq('user_id', userId)
        .maybeSingle();
    final role = row?['role'];
    return role is String && const {'patient', 'staff', 'admin'}.contains(role)
        ? role
        : null;
  }

  /// Subscribes to this account's group topic (and leaves the previous one).
  Future<void> _setTopic(String? topic) async {
    final fm = FirebaseMessaging.instance;
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_topicKey);
    if (previous != null && previous != topic) {
      await _quiet(() => fm.unsubscribeFromTopic(previous));
    }
    if (topic == null) {
      await prefs.remove(_topicKey);
      return;
    }
    await fm.subscribeToTopic(topic);
    await prefs.setString(_topicKey, topic);
  }

  /// Leaves the topic, removes the token from the account, and replaces the
  /// token (so the old one stops working even if those calls could not be made).
  Future<void> _detach() async {
    final fm = FirebaseMessaging.instance;
    final prefs = await SharedPreferences.getInstance();
    final topic = prefs.getString(_topicKey);
    final token = _token;
    await Future.wait([
      if (topic != null) _quiet(() => fm.unsubscribeFromTopic(topic)),
      if (token != null)
        _quiet(() async {
          await Supabase.instance.client
              .rpc('unregister_push_device', params: {'p_token': token});
        }),
    ]);
    await prefs.remove(_topicKey);
    await _quiet(fm.deleteToken);
    _token = null;
  }

  // ---- While the app is open -------------------------------------------------

  /// A notification arrived while the app is open. Broadcasts: the Inbox count
  /// already updates. Care Team: nothing if that conversation is on screen (the
  /// message appears there), otherwise a short notice with View.
  void _onForeground(RemoteMessage message) {
    if (message.data['type'] != 'team_message') return;
    final ref = message.data['ref_id'];
    if (ref is! String || ref.isEmpty) return;
    final onChatTab =
        appRouter.routerDelegate.currentConfiguration.uri.path == AppRoutes.chat;
    if (onChatTab && conversationOnScreen?.call() == ref) return;
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    final l10n = appL10n;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(l10n.pushNewTeamMessage),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: l10n.view,
          onPressed: () => _onTap(message),
        ),
      ));
  }

  // ---- Tapped notifications ---------------------------------------------------

  void _onTap(RemoteMessage message) {
    _pendingTap = message;
    _deliverTap();
  }

  void _deliverTap() {
    final message = _pendingTap;
    if (message == null || !AuthService.instance.isSignedIn) return;
    _pendingTap = null;
    final type = message.data['type'];
    final ref = message.data['ref_id'];
    unawaited(() async {
      // Let the router finish what it is doing (e.g. the redirect after sign-in).
      await WidgetsBinding.instance.endOfFrame;
      if (type == 'team_message' && ref is String && ref.isNotEmpty) {
        conversationToOpen.value = ref;
        appRouter.go(AppRoutes.chat);
      } else if (type == 'broadcast') {
        final context = appRouter.routerDelegate.navigatorKey.currentContext;
        if (context != null && context.mounted) unawaited(openInbox(context));
      }
    }());
  }

  static Future<void> _quiet(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }
}
