import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../services/agent_messages.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/chat/chat_widgets.dart';
import '../ai_rating_strings.dart';

/// The line under a complete AI answer: [leading] (the time) at the start,
/// small 👍 / 👎 at the end, saved to agent_answer_ratings
/// (/api/agent/ratings). Rating is not an everyday action, so it stays out
/// of the answer bubble and out of the way (decision 0008, layout A).
///   - 👍 is saved right away; tapping it again clears it.
///   - 👎 is saved right away and opens "What was wrong?": reasons (several
///     can be picked) and, with "Other", a text box. Submit saves them; Skip
///     keeps the 👎 only. With a 👎, "Tell us more" (small grey text, like
///     the time) before the thumbs opens it again. Tapping 👎 again clears
///     it.
///   - "Thanks for your feedback" for 3 s, in the place of "Tell us more":
///     with the 👍 itself (taken back if it does not save), or after a
///     Submit; not when the sheet is only closed.
///   - Changes go out one after another, in tap order. A change that fails
///     goes back to what is saved and says it could not save.
///   - The line keeps one height whatever it shows, so the chat never jumps.
/// An answer that has only the trial scores (usability / safety, builds up
/// to 79) shows as not rated.
class AnswerThumbs extends StatefulWidget {
  final String messageId;
  final AgentAnswerRating? rating;
  final AiRatingStrings strings;

  /// At the start of the line (the time of the answer).
  final Widget? leading;

  /// Saves [change] ('thumb' / 'reasons' / 'comment'); returns the rating as
  /// saved, or null when it was deleted. Throws when it could not save.
  final Future<AgentAnswerRating?> Function(
    String messageId,
    Map<String, Object?> change,
  )
  onChange;

  const AnswerThumbs({
    required this.messageId,
    required this.rating,
    required this.strings,
    required this.onChange,
    this.leading,
    super.key,
  });

  /// Each thumb can be tapped in a 40 x 40 area, though it looks smaller.
  static const double tapSize = 40;

  @override
  State<AnswerThumbs> createState() => _AnswerThumbsState();
}

class _AnswerThumbsState extends State<AnswerThumbs> {
  static const String _up = AgentAnswerRating.up;
  static const String _down = AgentAnswerRating.down;

  String? _thumb;
  List<String> _reasons = const [];
  String _comment = '';
  bool _failed = false;
  bool _thanked = false;
  Timer? _thanksTimer;

  /// Requests still on their way. They run one after another, in tap order.
  int _pending = 0;
  Future<void> _queue = Future<void>.value();
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    _showSaved();
  }

  @override
  void didUpdateWidget(AnswerThumbs old) {
    super.didUpdateWidget(old);
    // The saved rating changed (loaded, or saved from here): show it, unless
    // taps are still being saved (the screen is already ahead of it).
    if (widget.rating != old.rating && _pending == 0 && !_sheetOpen) {
      _showSaved();
    }
  }

  @override
  void dispose() {
    _thanksTimer?.cancel();
    super.dispose();
  }

  void _showSaved() {
    final r = widget.rating;
    _thumb = r?.thumb;
    _reasons = r?.thumb == _down ? r!.reasons : const [];
    _comment = r?.comment ?? '';
  }

  void _showThanks() {
    _thanksTimer?.cancel();
    setState(() => _thanked = true);
    _thanksTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _thanked = false);
    });
  }

  void _clearStatus() {
    _thanksTimer?.cancel();
    _thanked = false;
    _failed = false;
  }

  /// Sends one change after the ones before it; true when it was saved.
  /// Does not depend on this widget staying on screen.
  Future<bool> _send(Map<String, Object?> change) {
    final done = Completer<bool>();
    if (mounted) setState(() => _pending++);
    _queue = _queue.then((_) async {
      var ok = true;
      try {
        await widget.onChange(widget.messageId, change);
      } catch (e) {
        debugPrint('AI chat: rating not saved: $e');
        ok = false;
      }
      done.complete(ok);
    });
    return done.future.whenComplete(() {
      if (mounted) setState(() => _pending--);
    });
  }

  /// A change did not save: show what is saved again, and say so.
  void _showFailure() {
    _thanksTimer?.cancel();
    setState(() {
      _showSaved();
      _thanked = false;
      _failed = true;
    });
  }

  /// Sends [change]; when it fails, shows what is saved again and says so.
  Future<void> _save(Map<String, Object?> change) async {
    final ok = await _send(change);
    if (!ok && mounted) _showFailure();
  }

  void _tapUp() {
    final clear = _thumb == _up;
    setState(() {
      _clearStatus();
      _thumb = clear ? null : _up;
      _reasons = const [];
      if (!clear) _comment = ''; // the server clears it with 👍
    });
    // Thanks together with the filled thumb; a failed save takes both back
    // and shows the error instead.
    if (!clear) _showThanks();
    unawaited(_save({'thumb': _thumb}));
  }

  void _tapDown() {
    if (_thumb == _down) {
      setState(() {
        _clearStatus();
        _thumb = null;
        _reasons = const [];
      });
      unawaited(_save({'thumb': null}));
      return;
    }
    setState(() {
      _clearStatus();
      _thumb = _down;
      _reasons = const [];
    });
    unawaited(_save({'thumb': _down}));
    unawaited(_openSheet());
  }

  Future<void> _openSheet() async {
    if (_sheetOpen) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _sheetOpen = true);
    // A comment belongs to "Other". An answer without "Other" may still have
    // a comment from the trial scores: it is not shown or changed here.
    final hadOther = _reasons.contains('other');
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceLight,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ReasonSheet(
        strings: widget.strings,
        initialReasons: _reasons,
        initialComment: hadOther ? _comment : '',
        onSubmit: (reasons, comment) async {
          final other = reasons.contains('other');
          final change = <String, Object?>{
            // Again, in case the first 👎 did not save.
            'thumb': _down,
            'reasons': reasons,
            if (other)
              'comment': _fitComment(comment)
            else if (hadOther)
              'comment': '',
          };
          final ok = await _send(change);
          if (!mounted) return ok;
          if (ok) {
            setState(() {
              _failed = false;
              _thumb = _down;
              _reasons = reasons;
              final saved = change['comment'];
              if (saved is String) _comment = saved;
            });
            _showThanks();
          } else if (!_sheetOpen) {
            // The sheet was swiped away while saving: say it here.
            _showFailure();
          }
          return ok;
        },
      ),
    );
    if (!mounted) return;
    setState(() {
      _sheetOpen = false;
      // Catch up with what was saved while the sheet was open.
      if (_pending == 0) _showSaved();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.strings;
    const fontSize = 11.5;
    const lineHeight = 1.3;
    final small = GoogleFonts.plusJakartaSans(
      fontSize: fontSize,
      height: lineHeight,
      color: AppTheme.textMedium,
    );
    // One height for the line, enough for the thumbs' tap areas and for a
    // two-line message at the phone's text size.
    final height = math.max(
      AnswerThumbs.tapSize,
      MediaQuery.textScalerOf(context).scale(fontSize) * lineHeight * 2,
    );
    final down = _thumb == _down;

    // Before the thumbs: an error, the thanks, "Tell us more" (with a 👎),
    // or nothing, one at a time in the same place. "Tell us more" and the
    // thanks look like the time on the same line (small grey text); an
    // error is red.
    final meta = chatMetaTextStyle();
    final String kind;
    final Widget note;
    if (_failed || _thanked) {
      kind = _failed ? 'error' : 'thanks';
      note = Semantics(
        liveRegion: true,
        child: Text(
          _failed ? t.saveError : t.thanks,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: _failed ? small.copyWith(color: AppTheme.errorColor) : meta,
        ),
      );
    } else if (down) {
      kind = 'more';
      note = TextButton(
        onPressed: _openSheet,
        style: TextButton.styleFrom(
          foregroundColor: AppTheme.textLight,
          minimumSize: const Size(0, AnswerThumbs.tapSize),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          // Standard, not compact: compact takes 8 off the 40-high tap area.
          visualDensity: VisualDensity.standard,
        ),
        child: Text(
          t.tellUsMore,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: meta,
        ),
      );
    } else {
      kind = 'none';
      note = const SizedBox.shrink();
    }

    return SizedBox(
      height: height,
      child: Row(
        children: [
          ?widget.leading,
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                layoutBuilder: (current, previous) => Stack(
                  alignment: AlignmentDirectional.centerEnd,
                  children: [...previous, ?current],
                ),
                child: KeyedSubtree(key: ValueKey(kind), child: note),
              ),
            ),
          ),
          _ThumbButton(
            icon: Icons.thumb_up_outlined,
            selectedIcon: Icons.thumb_up,
            selected: _thumb == _up,
            label: t.helpful,
            onTap: _tapUp,
          ),
          _ThumbButton(
            icon: Icons.thumb_down_outlined,
            selectedIcon: Icons.thumb_down,
            selected: down,
            label: t.notHelpful,
            onTap: _tapDown,
          ),
        ],
      ),
    );
  }
}

/// [s] trimmed and cut to the server's limit (counted in UTF-16 units, like
/// the server does), without splitting a character.
String _fitComment(String s) {
  final t = s.trim();
  if (t.length <= AgentAnswerRating.maxComment) return t;
  final out = StringBuffer();
  for (final c in t.characters) {
    if (out.length + c.length > AgentAnswerRating.maxComment) break;
    out.write(c);
  }
  return out.toString();
}

/// Unselected thumbs: a grey between the theme's medium and light text.
const Color _thumbGrey = Color(0xFF64748B);

/// One small thumb: a grey outline, filled in the primary color when
/// selected. The icon is small; the tap area is [AnswerThumbs.tapSize].
class _ThumbButton extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  const _ThumbButton({
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: IconButton(
        onPressed: onTap,
        tooltip: label,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(
          width: AnswerThumbs.tapSize,
          height: AnswerThumbs.tapSize,
        ),
        icon: Icon(
          selected ? selectedIcon : icon,
          size: 17,
          color: selected ? AppTheme.primary : _thumbGrey,
        ),
      ),
    );
  }
}

/// "What was wrong with this answer?": reasons to pick, a text box for
/// "Other" (optional), then Skip or Submit.
class _ReasonSheet extends StatefulWidget {
  final AiRatingStrings strings;
  final List<String> initialReasons;
  final String initialComment;

  /// Saves; true when it worked.
  final Future<bool> Function(List<String> reasons, String comment) onSubmit;

  const _ReasonSheet({
    required this.strings,
    required this.initialReasons,
    required this.initialComment,
    required this.onSubmit,
  });

  @override
  State<_ReasonSheet> createState() => _ReasonSheetState();
}

class _ReasonSheetState extends State<_ReasonSheet> {
  late final Set<String> _picked = {...widget.initialReasons};
  late final TextEditingController _text = TextEditingController(
    text: widget.initialComment,
  );
  final FocusNode _textFocus = FocusNode();
  bool _saving = false;
  bool _failed = false;

  bool get _other => _picked.contains('other');

  @override
  void dispose() {
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  void _toggle(String code, bool on) {
    setState(() {
      if (on) {
        _picked.add(code);
      } else {
        _picked.remove(code);
      }
    });
    // Picking "Other" goes straight to its text box.
    if (code == 'other' && on) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _other) _textFocus.requestFocus();
      });
    }
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _failed = false;
    });
    final reasons = AgentAnswerRating.reasonCodes
        .where(_picked.contains)
        .toList();
    final ok = await widget.onSubmit(reasons, _other ? _text.text : '');
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.strings;
    final muted = GoogleFonts.plusJakartaSans(
      fontSize: 12.5,
      color: AppTheme.textMedium,
    );
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        // The reasons scroll when they do not fit (small phone, large text,
        // keyboard open); Skip and Submit stay in view below them.
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      t.sheetTitle,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(t.sheetSubtitle, style: muted),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final code in AgentAnswerRating.reasonCodes)
                          FilterChip(
                            label: Text(t.reason(code)),
                            selected: _picked.contains(code),
                            onSelected: _saving
                                ? null
                                : (on) => _toggle(code, on),
                            labelStyle: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              color: _picked.contains(code)
                                  ? AppTheme.primaryDark
                                  : AppTheme.textDark,
                            ),
                            backgroundColor: AppTheme.surfaceLight,
                            selectedColor: AppTheme.primaryContainer,
                            checkmarkColor: AppTheme.primaryDark,
                            side: BorderSide(
                              color: _picked.contains(code)
                                  ? AppTheme.primary
                                  : AppTheme.borderColor,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                      ],
                    ),
                    if (_other) ...[
                      const SizedBox(height: 14),
                      TextField(
                        // Tapping anywhere outside the field closes the keyboard.
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        controller: _text,
                        focusNode: _textFocus,
                        enabled: !_saving,
                        onChanged: (_) => setState(() {}),
                        maxLength: AgentAnswerRating.maxComment,
                        minLines: 3,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        buildCounter:
                            (
                              _, {
                              required currentLength,
                              required isFocused,
                              maxLength,
                            }) => null,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          color: AppTheme.textDark,
                        ),
                        decoration: InputDecoration(
                          hintText: t.otherHint,
                          hintStyle: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            color: AppTheme.textLight,
                          ),
                          filled: true,
                          fillColor: AppTheme.backgroundLight,
                          contentPadding: const EdgeInsets.all(14),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: AppTheme.borderColor,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: AppTheme.borderColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(
                          '${_text.text.characters.length}/'
                          '${AgentAnswerRating.maxComment}',
                          style: muted,
                        ),
                      ),
                    ],
                    if (_failed) ...[
                      const SizedBox(height: 8),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          t.saveError,
                          style: muted.copyWith(color: AppTheme.errorColor),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: const BorderSide(color: AppTheme.borderColor),
                        foregroundColor: AppTheme.textDark,
                      ),
                      child: Text(t.skip),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _saving ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppTheme.primary.withValues(
                          alpha: 0.6,
                        ),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(t.submit),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
