// What a patient sees of one AI reply (AiMessageView): the answer and its
// sources, never the searches behind it (what was searched, what came back,
// the retrieved text).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:happyhearts/presentation/ai_chat/ai_chat_strings.dart';
import 'package:happyhearts/presentation/ai_chat/ai_tool_strings.dart';
import 'package:happyhearts/presentation/ai_chat/widgets/ai_message_view.dart';
import 'package:happyhearts/services/agent_messages.dart';

const _query = 'low dose aspirin 81 mg preeclampsia';
const _excerpt =
    'Take 81 mg of aspirin every day from 12 weeks until delivery.';
const _webExcerpt = 'Doses above 150 mg are not recommended in pregnancy.';

final _t = AiChatStrings.of('en');
final _tools = AiToolStrings.of('en');

AgentPart _search({
  String tool = kSearchTool,
  String id = 'c1',
  String state = 'output-available',
  String query = _query,
  List<Map<String, Object?>> results = const [],
}) => AgentPart.fromJson({
  'type': 'tool-$tool',
  'toolCallId': id,
  'state': state,
  'input': {'query': query},
  if (state == 'output-available') 'output': {'results': results},
});

final _libraryResults = [
  {
    'ref': 1,
    'title': 'Aspirin and preeclampsia',
    'section': 'Dosing',
    'source': 'the National Institutes of Health (NICHD)',
    'documentId': 'd1',
    'content': _excerpt,
  },
];

final _webResults = [
  {
    'ref': 2,
    'title': 'Low-dose aspirin use during pregnancy',
    'kind': 'web',
    'url': 'https://www.acog.org/aspirin',
    'source': 'ACOG',
    'content': _webExcerpt,
  },
];

AgentPart _text(String text) => AgentPart(type: 'text', text: text);

Future<void> _show(
  WidgetTester tester,
  List<AgentPart> parts, {
  bool streaming = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AiMessageView(
            message: AgentMessage(
              id: '2f1c9a7e-6b1d-4c1e-9a55-0d2b7c1e8f00',
              role: 'assistant',
              parts: parts,
            ),
            streaming: streaming,
            strings: _t,
            toolStrings: _tools,
            onOpenLink: (_) {},
            onOpenDocument: (_) async {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _anyText(String s) => find.textContaining(s, findRichText: true);

/// Nothing of the searches is on screen: no query, no excerpt, no search row.
void _expectNoSearchDetails() {
  expect(_anyText(_query), findsNothing);
  expect(_anyText('81 mg'), findsNothing);
  expect(_anyText(_excerpt), findsNothing);
  expect(_anyText(_webExcerpt), findsNothing);
  expect(_anyText('Dosing'), findsNothing);
  expect(_anyText('Searched'), findsNothing);
  expect(_anyText('result'), findsNothing);
}

void main() {
  testWidgets('a finished reply (as history loads it) shows the answer and '
      'its sources, not the searches or what they found', (tester) async {
    await _show(tester, [
      AgentPart(type: 'step-start'),
      _search(results: _libraryResults),
      _search(
        tool: kWebSearchTool,
        id: 'c2',
        query: 'aspirin dose pregnancy',
        results: _webResults,
      ),
      AgentPart(type: 'step-start'),
      _text('Your provider may suggest a daily aspirin.\n\n[sources: 1, 2]'),
    ]);

    expect(_anyText('Your provider may suggest a daily aspirin.'), findsOne);
    expect(find.text(_t.sources(2)), findsOneWidget);
    _expectNoSearchDetails();
    expect(_anyText('aspirin dose pregnancy'), findsNothing);
    expect(find.byType(AiWaitingStatus), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // The list of sources: names and titles only.
    await tester.tap(find.text(_t.sources(2)));
    await tester.pump();
    expect(
      _anyText('National Institutes of Health · Aspirin and preeclampsia'),
      findsOneWidget,
    );
    expect(
      _anyText('ACOG · Low-dose aspirin use during pregnancy'),
      findsOneWidget,
    );
    _expectNoSearchDetails();
  });

  testWidgets('while a search runs: which kind of source, never the query', (
    tester,
  ) async {
    await _show(tester, [_search(state: 'input-available')], streaming: true);
    expect(find.text(_tools.searchingLibrary), findsOneWidget);
    _expectNoSearchDetails();

    await _show(tester, [
      _search(results: _libraryResults),
      _search(
        tool: kWebSearchTool,
        id: 'c2',
        state: 'input-streaming',
        query: 'aspirin dose pregnancy',
      ),
    ], streaming: true);
    expect(find.text(_tools.searchingWeb), findsOneWidget);
    expect(find.text(_tools.searchingLibrary), findsNothing);
    expect(_anyText('aspirin dose pregnancy'), findsNothing);
    _expectNoSearchDetails();
  });

  testWidgets('before and after the searches: "Thinking…", then "Writing '
      'your answer…" until text comes', (tester) async {
    await _show(tester, [AgentPart(type: 'step-start')], streaming: true);
    expect(find.text(_t.thinking), findsOneWidget);

    await _show(tester, [_search(results: _libraryResults)], streaming: true);
    expect(find.text(_t.writingAnswer), findsOneWidget);
    _expectNoSearchDetails();

    await _show(tester, [
      _search(results: _libraryResults),
      _text('Your provider may suggest'),
    ], streaming: true);
    expect(find.byType(AiWaitingStatus), findsNothing);

    // A search after some text still shows that the assistant is working.
    await _show(tester, [
      _search(results: _libraryResults),
      _text('Your provider may suggest'),
      _search(id: 'c3', state: 'input-available', query: 'second query'),
    ], streaming: true);
    expect(find.text(_tools.searchingLibrary), findsOneWidget);
    expect(_anyText('second query'), findsNothing);
  });

  testWidgets('the wait hint still shows after 8 seconds', (tester) async {
    await _show(tester, [_search(state: 'input-available')], streaming: true);
    expect(find.text(_t.waitHint), findsNothing);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text(_t.waitHint), findsOneWidget);
  });
}
