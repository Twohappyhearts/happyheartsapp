import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../services/app_language.dart';
import '../../services/chat_controller.dart';
import '../../services/chat_service.dart';
import '../../theme/app_theme.dart';

/// The patient's Care Team conversations (by topic): open one, start a new one,
/// rename or delete one. Laid out like the AI Assist history (AiConversationList).
class CareConversationList extends StatelessWidget {
  final ChatController controller;
  final void Function(String conversationId) onOpen;
  final VoidCallback onNew;
  final void Function(CareConversation conversation) onRename;
  final void Function(CareConversation conversation) onDelete;

  const CareConversationList({
    required this.controller,
    required this.onOpen,
    required this.onNew,
    required this.onRename,
    required this.onDelete,
    super.key,
  });

  /// The hour today, "Yesterday", the weekday this week, else the date.
  String _when(BuildContext context, CareConversation c) {
    final d = c.activityAt;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final l10n = context.l10n;
    if (day == today) return l10n.time(d);
    if (day == today.subtract(const Duration(days: 1))) return l10n.dateYesterday;
    if (today.difference(day).inDays < 7) {
      return DateFormat.E(l10n.localeName).format(d);
    }
    return d.year == now.year ? l10n.monthDay(d) : l10n.monthDayYear(d);
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l10n = context.l10n;
    final titleStyle = GoogleFonts.plusJakartaSans(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: AppTheme.textDark,
    );
    return Column(
      children: [
        // Header: back to the conversation, title, New.
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: const BoxDecoration(
            color: AppTheme.surfaceLight,
            border: Border(bottom: BorderSide(color: AppTheme.borderColor)),
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: l10n.chatBackToConversation,
                onPressed: c.showChat,
                icon: const BackButtonIcon(),
                color: AppTheme.textDark,
              ),
              Expanded(child: Text(l10n.chatYourConversations, style: titleStyle)),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ElevatedButton.icon(
                  onPressed: onNew,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(
                    l10n.chatNew,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (c.listError != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.errorColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    c.listError!,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: AppTheme.errorColor,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => c.loadList(),
                  child: Text(
                    l10n.retry,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.errorColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: c.listLoading && c.conversations.isEmpty
              ? const Center(
                  child: CircularProgressIndicator(color: AppTheme.primary),
                )
              : c.conversations.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      l10n.chatNoConversations,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        color: AppTheme.textMedium,
                      ),
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: AppTheme.primary,
                  onRefresh: () => c.loadList(silent: true),
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: c.conversations.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1, color: AppTheme.borderColor),
                    itemBuilder: (context, i) {
                      final conv = c.conversations[i];
                      final active = conv.id == c.conversationId;
                      final title = conv.title.isEmpty
                          ? l10n.chatNewConversation
                          : conv.title;
                      return Material(
                        color: active
                            ? AppTheme.primaryContainer.withValues(alpha: 0.5)
                            : AppTheme.backgroundLight,
                        child: InkWell(
                          onTap: () => onOpen(conv.id),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              16,
                              12,
                              4,
                              12,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: titleStyle,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _when(context, conv),
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          color: AppTheme.textLight,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  icon: const Icon(
                                    Icons.more_vert_rounded,
                                    color: AppTheme.textLight,
                                  ),
                                  onSelected: (action) => action == 'rename'
                                      ? onRename(conv)
                                      : onDelete(conv),
                                  itemBuilder: (context) => [
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: Row(
                                        children: [
                                          const Icon(Icons.edit_outlined, size: 18),
                                          const SizedBox(width: 10),
                                          Text(l10n.chatRename),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 18,
                                            color: AppTheme.errorColor,
                                          ),
                                          const SizedBox(width: 10),
                                          Text(
                                            l10n.chatDeleteConversation,
                                            style: const TextStyle(
                                              color: AppTheme.errorColor,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
