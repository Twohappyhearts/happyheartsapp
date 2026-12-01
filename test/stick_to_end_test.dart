// StickToEnd: after sending in a long AI conversation the list must end at
// the new reply's "Thinking…" line, not at its top edge.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:happyhearts/presentation/ai_chat/widgets/stick_to_end.dart';

/// A chat-like list: [heights] are the items' heights, built lazily.
class _List extends StatelessWidget {
  final ScrollController controller;
  final List<double> heights;
  final bool stick;
  final double viewport;
  final bool withStickToEnd;

  const _List({
    required this.controller,
    required this.heights,
    this.stick = true,
    this.viewport = 500,
    this.withStickToEnd = true,
  });

  @override
  Widget build(BuildContext context) {
    final list = ListView.builder(
      controller: controller,
      itemCount: heights.length,
      itemBuilder: (_, i) => SizedBox(
        key: ValueKey('item-$i'),
        height: heights[i],
        child: Text('item $i'),
      ),
    );
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: viewport,
            child: withStickToEnd
                ? StickToEnd(
                    controller: controller,
                    stick: () => stick,
                    child: list,
                  )
                : list,
          ),
        ),
      ),
    );
  }
}

/// What AiChatView does after a change while at the end: one jump to the end
/// after the frame.
Future<void> _jumpAfterFrame(WidgetTester tester, ScrollController c) async {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (c.hasClients) c.jumpTo(c.position.maxScrollExtent);
  });
  // AiChatView asks for it right after a setState, so a frame is coming.
  tester.binding.scheduleFrame();
  await tester.pump();
  await tester.pumpAndSettle();
}

bool _atEnd(ScrollController c) =>
    c.position.maxScrollExtent - c.position.pixels < 0.5;

void main() {
  // Many short turns, then the new question and a tall reply placeholder:
  // the list only knows the real end once those are built.
  final history = List<double>.filled(60, 48);
  final sent = <double>[...history, 120, 420];

  /// At the end of a long conversation, then the keyboard opens (the end
  /// goes out of view, the list does not move), then a question is sent:
  /// the new items are too far down to be built yet, so a single jump to the
  /// end lands short of it.
  Future<void> sendWithKeyboardOpen(
    WidgetTester tester,
    ScrollController c, {
    required bool withStickToEnd,
  }) async {
    await tester.pumpWidget(
      _List(controller: c, heights: history, withStickToEnd: withStickToEnd),
    );
    c.jumpTo(c.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _List(
        controller: c,
        heights: history,
        viewport: 180,
        withStickToEnd: withStickToEnd,
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _List(
        controller: c,
        heights: sent,
        viewport: 180,
        withStickToEnd: withStickToEnd,
      ),
    );
    await _jumpAfterFrame(tester, c);
  }

  testWidgets('after sending, the list ends at the new reply, fully in view', (
    tester,
  ) async {
    final c = ScrollController();
    addTearDown(c.dispose);
    await sendWithKeyboardOpen(tester, c, withStickToEnd: true);
    expect(_atEnd(c), isTrue);
    final last = tester.getRect(find.byKey(const ValueKey('item-61')));
    expect(last.bottom, lessThanOrEqualTo(180.5));
  });

  testWidgets('without it, one jump after sending lands short of the end', (
    tester,
  ) async {
    final c = ScrollController();
    addTearDown(c.dispose);
    await sendWithKeyboardOpen(tester, c, withStickToEnd: false);
    expect(_atEnd(c), isFalse);
  });

  testWidgets('a reply that grows (the 8 s hint) stays in view', (
    tester,
  ) async {
    final c = ScrollController();
    addTearDown(c.dispose);
    await tester.pumpWidget(_List(controller: c, heights: sent));
    await _jumpAfterFrame(tester, c);
    expect(_atEnd(c), isTrue);

    // The reply gets one more line; nothing else tells the list to move.
    await tester.pumpWidget(
      _List(controller: c, heights: <double>[...history, 120, 440]),
    );
    await tester.pumpAndSettle();
    expect(_atEnd(c), isTrue);
  });

  testWidgets('not at the end (reading further up): the list stays put', (
    tester,
  ) async {
    final c = ScrollController();
    addTearDown(c.dispose);
    await tester.pumpWidget(
      _List(controller: c, heights: history, stick: false),
    );
    c.jumpTo(300);
    await tester.pumpAndSettle();
    await tester.pumpWidget(_List(controller: c, heights: sent, stick: false));
    await tester.pumpAndSettle();
    expect(c.position.pixels, 300);
  });

  testWidgets('a smaller viewport alone (the keyboard) does not move it', (
    tester,
  ) async {
    final c = ScrollController();
    addTearDown(c.dispose);
    await tester.pumpWidget(_List(controller: c, heights: history));
    c.jumpTo(1000);
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _List(controller: c, heights: history, viewport: 250),
    );
    await tester.pumpAndSettle();
    expect(c.position.pixels, 1000);
  });
}
