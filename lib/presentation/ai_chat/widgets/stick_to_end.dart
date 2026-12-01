import 'package:flutter/widgets.dart';

/// Keeps the list of [controller] at its end, while [stick] says the patient
/// is there, whenever its content grows after a layout: items the list only
/// builds when they come near (so a jump to the end can land short of the
/// real end), a reply's status line, its "can take up to 30 seconds" hint.
/// The patient then sees "Thinking…" right after sending, not just the top
/// edge of the reply. A change of the viewport alone (the keyboard opening
/// or closing) does not move the list.
class StickToEnd extends StatefulWidget {
  final ScrollController controller;
  final bool Function() stick;

  /// The scroll view (directly, so its notifications reach this widget).
  final Widget child;

  const StickToEnd({
    required this.controller,
    required this.stick,
    required this.child,
    super.key,
  });

  @override
  State<StickToEnd> createState() => _StickToEndState();
}

class _StickToEndState extends State<StickToEnd> {
  /// Content height (scroll range + viewport) at the last notification.
  double? _content;

  // Sent after the frame's layout, so the end is where it really is now.
  bool _onMetrics(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    final m = n.metrics;
    final content = m.maxScrollExtent + m.viewportDimension;
    final grew = _content != null && content > _content! + 0.5;
    _content = content;
    final c = widget.controller;
    if (grew && widget.stick() && c.hasClients) {
      final p = c.position;
      if (p.maxScrollExtent - p.pixels > 0.5) c.jumpTo(p.maxScrollExtent);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: widget.child,
    );
  }
}
