import 'package:flutter/material.dart';

import '../../../services/agent_messages.dart';
import '../../../widgets/chat/chat_widgets.dart';
import '../agent_reply.dart';
import '../ai_chat_strings.dart';
import '../ai_rating_strings.dart';
import '../ai_tool_strings.dart';
import 'ai_message_view.dart';
import 'answer_thumbs.dart';

/// One reply of the assistant: the reply in a bubble, and under it the time.
/// Once the reply is complete and can be rated ([canRateAnswer]: saved by
/// the server, not failed, not empty), the time line also has 👍 / 👎 at
/// its end, outside the bubble. Nothing while the reply is on its way.
class AiAnswerBubble extends StatelessWidget {
  final AgentMessage message;

  /// This reply is still streaming.
  final bool streaming;

  /// The time of the reply, as shown under it.
  final String time;
  final String senderLabel;
  final Widget avatar;

  /// Widest the bubble (and its time line) may be.
  final double maxWidth;
  final AiChatStrings strings;
  final AiToolStrings toolStrings;
  final AiRatingStrings ratingStrings;

  /// The patient's saved rating of this reply, if any.
  final AgentAnswerRating? rating;
  final Future<AgentAnswerRating?> Function(
    String messageId,
    Map<String, Object?> change,
  )
  onRate;
  final void Function(Uri uri) onOpenLink;
  final Future<void> Function(String documentId) onOpenDocument;

  const AiAnswerBubble({
    required this.message,
    required this.streaming,
    required this.time,
    required this.senderLabel,
    required this.avatar,
    required this.maxWidth,
    required this.strings,
    required this.toolStrings,
    required this.ratingStrings,
    required this.rating,
    required this.onRate,
    required this.onOpenLink,
    required this.onOpenDocument,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final timeText = Text(time, style: chatMetaTextStyle());
    final Widget? footer = streaming
        ? null
        : canRateAnswer(message)
        ? ConstrainedBox(
            // As wide as the bubble can be (less the footer's padding).
            constraints: BoxConstraints(maxWidth: maxWidth - 8),
            child: AnswerThumbs(
              key: ValueKey('rating-${message.id}'),
              messageId: message.id,
              rating: rating,
              strings: ratingStrings,
              onChange: onRate,
              leading: timeText,
            ),
          )
        : timeText;
    return ChatBubble(
      isUser: false,
      avatar: avatar,
      senderLabel: senderLabel,
      maxWidth: maxWidth,
      footer: footer,
      child: AiMessageView(
        message: message,
        streaming: streaming,
        strings: strings,
        toolStrings: toolStrings,
        onOpenLink: onOpenLink,
        onOpenDocument: onOpenDocument,
      ),
    );
  }
}
