// 👍 / 👎 under an AI answer (AnswerThumbs) against a fake ratings API that
// follows the server's rules (/api/agent/ratings).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:happyhearts/l10n/app_localizations.dart';
import 'package:happyhearts/presentation/ai_chat/ai_rating_strings.dart';
import 'package:happyhearts/presentation/ai_chat/widgets/answer_thumbs.dart';
import 'package:happyhearts/services/agent_api.dart';
import 'package:happyhearts/services/agent_messages.dart';
import 'package:happyhearts/services/app_language.dart';

const _id = '2f1c9a7e-6b1d-4c1e-9a55-0d2b7c1e8f00';
final _en = AiRatingStrings.of('en');

/// The server side of /api/agent/ratings: only the fields sent change; 'up'
/// clears the reasons and the comment; with nothing left the rating is
/// deleted.
class _FakeServer {
  _FakeServer([this.saved]);

  AgentAnswerRating? saved;
  final List<Map<String, Object?>> changes = [];
  bool fail = false;

  Future<AgentAnswerRating?> apply(
    String messageId,
    Map<String, Object?> change,
  ) async {
    changes.add(Map.of(change));
    if (fail) throw const AgentApiException('offline');
    final s = saved;
    var thumb = s?.thumb;
    var reasons = s?.reasons ?? const <String>[];
    var comment = s?.comment ?? '';
    if (change.containsKey('thumb')) thumb = change['thumb'] as String?;
    if (thumb == AgentAnswerRating.up) {
      reasons = const [];
      comment = '';
    }
    if (change.containsKey('reasons') && thumb == AgentAnswerRating.down) {
      reasons = List<String>.from(change['reasons']! as List);
    }
    if (change.containsKey('comment')) comment = change['comment']! as String;
    if (thumb == null && s?.usability == null && s?.safety == null) {
      return saved = null;
    }
    return saved = AgentAnswerRating(
      messageId: messageId,
      thumb: thumb,
      reasons: reasons,
      comment: comment,
      usability: s?.usability,
      safety: s?.safety,
    );
  }
}

/// Holds the saved rating like AiChatController does: updated only when a
/// change was saved.
class _Harness extends StatefulWidget {
  final _FakeServer server;
  final AiRatingStrings strings;
  final Locale locale;
  final double textScale;

  _Harness(
    this.server, {
    AiRatingStrings? strings,
    this.locale = const Locale('en'),
    this.textScale = 1,
  }) : strings = strings ?? _en;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late AgentAnswerRating? _rating = widget.server.saved;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      locale: widget.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      localeResolutionCallback: (_, _) => widget.locale,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(widget.textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: AnswerThumbs(
            messageId: _id,
            rating: _rating,
            strings: widget.strings,
            onChange: (id, change) async {
              final saved = await widget.server.apply(id, change);
              setState(() => _rating = saved);
              return saved;
            },
          ),
        ),
      ),
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Finder _chip(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(FilterChip));

bool _picked(WidgetTester tester, String label) =>
    tester.widget<FilterChip>(_chip(label)).selected;

void main() {
  testWidgets('an answer with only the trial scores shows as not rated', (
    tester,
  ) async {
    final server = _FakeServer(
      const AgentAnswerRating(
        messageId: _id,
        usability: 4,
        safety: 3,
        comment: 'fine',
      ),
    );
    await tester.pumpWidget(_Harness(server));
    expect(find.byIcon(Icons.thumb_up_outlined), findsOneWidget);
    expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);
    expect(find.byIcon(Icons.thumb_up), findsNothing);
    expect(find.byIcon(Icons.thumb_down), findsNothing);
    expect(find.text(_en.tellUsMore), findsNothing);
  });

  testWidgets('👍 saves right away and says thanks; tapping it again clears '
      'it', (tester) async {
    final server = _FakeServer();
    await tester.pumpWidget(_Harness(server));

    await _tap(tester, find.byTooltip(_en.helpful));
    expect(server.changes, [
      {'thumb': 'up'},
    ]);
    expect(find.byIcon(Icons.thumb_up), findsOneWidget);
    expect(find.text(_en.thanks), findsOneWidget);
    expect(find.text(_en.sheetTitle), findsNothing);

    // The thanks goes away by itself.
    await tester.pump(const Duration(seconds: 4));
    expect(find.text(_en.thanks), findsNothing);

    await _tap(tester, find.byTooltip(_en.helpful));
    expect(server.changes.last, {'thumb': null});
    expect(find.byIcon(Icons.thumb_up_outlined), findsOneWidget);
    expect(server.saved, isNull);
  });

  testWidgets('👎 saves right away and asks why; "Other" opens a text box; '
      'Submit saves the reasons', (tester) async {
    final server = _FakeServer();
    await tester.pumpWidget(_Harness(server));

    await _tap(tester, find.byTooltip(_en.notHelpful));
    expect(server.changes, [
      {'thumb': 'down'},
    ]);
    expect(find.text(_en.sheetTitle), findsOneWidget);
    for (final code in AgentAnswerRating.reasonCodes) {
      expect(_chip(_en.reason(code)), findsOneWidget);
    }
    expect(find.byType(TextField), findsNothing);

    await _tap(tester, find.text(_en.reason('unclear')));
    await _tap(tester, find.text(_en.reason('other')));
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).maxLength,
      AgentAnswerRating.maxComment,
    );
    await tester.enterText(find.byType(TextField), '  Too long to read.  ');
    await tester.pump();

    await _tap(tester, find.text(_en.submit));
    expect(server.changes.last, {
      'thumb': 'down',
      'reasons': ['unclear', 'other'],
      'comment': 'Too long to read.',
    });
    expect(find.text(_en.sheetTitle), findsNothing);
    expect(find.byIcon(Icons.thumb_down), findsOneWidget);
    expect(find.text(_en.tellUsMore), findsOneWidget);
    expect(find.text(_en.thanks), findsOneWidget);
    expect(server.saved?.reasons, ['unclear', 'other']);
  });

  testWidgets('Skip keeps the 👎 only; "Tell us more" opens the sheet again; '
      '👎 again clears it', (tester) async {
    final server = _FakeServer();
    await tester.pumpWidget(_Harness(server));

    await _tap(tester, find.byTooltip(_en.notHelpful));
    await _tap(tester, find.text(_en.skip));
    expect(server.changes, [
      {'thumb': 'down'},
    ]);
    expect(find.text(_en.sheetTitle), findsNothing);
    expect(find.byIcon(Icons.thumb_down), findsOneWidget);

    await _tap(tester, find.text(_en.tellUsMore));
    expect(find.text(_en.sheetTitle), findsOneWidget);
    await _tap(tester, find.text(_en.skip));
    expect(server.changes, hasLength(1));

    await _tap(tester, find.byTooltip(_en.notHelpful));
    expect(server.changes.last, {'thumb': null});
    expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);
    expect(find.text(_en.tellUsMore), findsNothing);
    expect(find.text(_en.sheetTitle), findsNothing);
  });

  testWidgets('the sheet shows the saved reasons; unpicking "Other" clears '
      'its text', (tester) async {
    final server = _FakeServer(
      const AgentAnswerRating(
        messageId: _id,
        thumb: 'down',
        reasons: ['unsafe', 'other'],
        comment: 'It scared me.',
      ),
    );
    await tester.pumpWidget(_Harness(server));
    expect(find.byIcon(Icons.thumb_down), findsOneWidget);

    await _tap(tester, find.text(_en.tellUsMore));
    expect(_picked(tester, _en.reason('unsafe')), isTrue);
    expect(_picked(tester, _en.reason('other')), isTrue);
    expect(_picked(tester, _en.reason('incorrect')), isFalse);
    expect(find.text('It scared me.'), findsOneWidget);

    await _tap(tester, find.text(_en.reason('other')));
    expect(find.byType(TextField), findsNothing);
    await _tap(tester, find.text(_en.submit));
    expect(server.changes.last, {
      'thumb': 'down',
      'reasons': ['unsafe'],
      'comment': '',
    });
  });

  testWidgets('a trial comment is left alone when "Other" is not picked', (
    tester,
  ) async {
    final server = _FakeServer(
      const AgentAnswerRating(
        messageId: _id,
        usability: 2,
        safety: 3,
        comment: 'Trial comment',
      ),
    );
    await tester.pumpWidget(_Harness(server));

    await _tap(tester, find.byTooltip(_en.notHelpful));
    await _tap(tester, find.text(_en.reason('incorrect')));
    await _tap(tester, find.text(_en.submit));
    expect(server.changes.last, {
      'thumb': 'down',
      'reasons': ['incorrect'],
    });
    expect(server.saved?.comment, 'Trial comment');
    expect(server.saved?.usability, 2);
  });

  testWidgets('a comment is cut to 500 UTF-16 units without splitting a '
      'character', (tester) async {
    final server = _FakeServer();
    await tester.pumpWidget(_Harness(server));

    await _tap(tester, find.byTooltip(_en.notHelpful));
    await _tap(tester, find.text(_en.reason('other')));
    // 500 characters, 501 UTF-16 units.
    await tester.enterText(find.byType(TextField), '${'a' * 499}😀');
    await tester.pump();
    await _tap(tester, find.text(_en.submit));
    expect(server.changes.last['comment'], 'a' * 499);
  });

  testWidgets('a change that does not save goes back and says so', (
    tester,
  ) async {
    final server = _FakeServer()..fail = true;
    await tester.pumpWidget(_Harness(server));

    await _tap(tester, find.byTooltip(_en.helpful));
    expect(find.byIcon(Icons.thumb_up_outlined), findsOneWidget);
    expect(find.byIcon(Icons.thumb_up), findsNothing);
    expect(find.text(_en.saveError), findsOneWidget);
    expect(find.text(_en.thanks), findsNothing);

    // 👎 does not save either: the sheet stays open with the error after
    // Submit, and works once the connection is back.
    await _tap(tester, find.byTooltip(_en.notHelpful));
    expect(find.text(_en.sheetTitle), findsOneWidget);
    await _tap(tester, find.text(_en.reason('unhelpful')));
    await _tap(tester, find.text(_en.submit));
    expect(find.text(_en.sheetTitle), findsOneWidget);
    expect(find.text(_en.saveError), findsWidgets);

    server.fail = false;
    await _tap(tester, find.text(_en.submit));
    expect(find.text(_en.sheetTitle), findsNothing);
    expect(find.byIcon(Icons.thumb_down), findsOneWidget);
    expect(find.text(_en.saveError), findsNothing);
    expect(server.saved?.reasons, ['unhelpful']);
  });

  group('texts', () {
    test('every language has every text and all six reasons', () {
      for (final language in appLanguages) {
        final t = AiRatingStrings.of(language.code);
        expect(
          t.reasons.keys.toSet(),
          AgentAnswerRating.reasonCodes.toSet(),
          reason: language.code,
        );
        for (final s in [
          t.helpful,
          t.notHelpful,
          t.tellUsMore,
          t.thanks,
          t.saveError,
          t.sheetTitle,
          t.sheetSubtitle,
          t.otherHint,
          t.submit,
          t.skip,
          ...t.reasons.values,
        ]) {
          expect(s.trim(), isNotEmpty, reason: language.code);
        }
        if (language.code != 'en') {
          expect(t.thanks, isNot(_en.thanks), reason: language.code);
        }
      }
    });

    test('unknown language falls back to English', () {
      expect(AiRatingStrings.of('xx').submit, 'Submit');
    });

    for (final language in appLanguages) {
      testWidgets('${language.code}: the sheet fits a small phone at 1.4x '
          'text', (tester) async {
        tester.view.physicalSize = const Size(640, 1136); // 320 x 568
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final t = AiRatingStrings.of(language.code);
        await tester.pumpWidget(
          _Harness(
            _FakeServer(),
            strings: t,
            locale: language.locale,
            textScale: 1.4,
          ),
        );
        await _tap(tester, find.byTooltip(t.notHelpful));
        await tester.ensureVisible(find.text(t.reason('other')));
        await _tap(tester, find.text(t.reason('other')));
        expect(find.byType(TextField), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Skip and Submit stay on screen while the reasons scroll.
        final screen = Offset.zero & tester.view.physicalSize / 2;
        for (final label in [t.skip, t.submit]) {
          expect(
            screen.contains(tester.getCenter(find.text(label))),
            isTrue,
            reason: label,
          );
        }
        await _tap(tester, find.text(t.skip));
        expect(find.text(t.sheetTitle), findsNothing);
        expect(find.text(t.tellUsMore), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
