import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../calendar/calendar_items.dart' show DragCard;
import '../common/format.dart';
import '../common/kit.dart';
import 'task_actions.dart';
import 'task_row.dart';
import '../common/theme.dart';

class BoardColumn {
  const BoardColumn({
    required this.id,
    required this.title,
    required this.tasks,
    this.onDrop,
    this.onAdd,
    this.onMenu,
  });
  final String id;
  final String title;
  final List<Task> tasks;
  final ValueChanged<String>? onDrop;
  final VoidCallback? onAdd;
  final VoidCallback? onMenu;
}

/// Columns side by side. Hold a card to carry it to another column.
class Board extends StatefulWidget {
  const Board({super.key, required this.columns, this.trailing});
  final List<BoardColumn> columns;
  final Widget? trailing;
  @override
  State<Board> createState() => _BoardState();
}

class _BoardState extends State<Board> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the neighbouring column into view while carrying a card.
  void _carry(DragUpdateDetails d) {
    if (!_scroll.hasClients) return;
    final width = MediaQuery.sizeOf(context).width;
    final x = d.globalPosition.dx;
    final step = x < 36
        ? -9.0
        : x > width - 36
        ? 9.0
        : 0.0;
    if (step != 0) {
      _scroll.jumpTo(
        (_scroll.offset + step).clamp(0, _scroll.position.maxScrollExtent),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).width * .8).clamp(240.0, 320.0);
    return ListView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(Screen.side, 8, 8, 0),
      children: [
        for (final column in widget.columns)
          SizedBox(
            key: ValueKey(column.id),
            width: width,
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: _column(context, column, width - 14),
            ),
          ),
        if (widget.trailing != null)
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: Align(alignment: Alignment.topLeft, child: widget.trailing),
          ),
      ],
    );
  }

  Widget _column(BuildContext context, BoardColumn column, double width) {
    final c = context.ink;
    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) =>
          column.onDrop != null && !column.tasks.any((t) => t.id == d.data.id),
      onAcceptWithDetails: (d) {
        HapticFeedback.lightImpact();
        column.onDrop!(d.data.id);
      },
      builder: (context, incoming, _) => AnimatedContainer(
        duration: Motion.of(context, Motion.press),
        color: incoming.isEmpty ? null : c.accent.withValues(alpha: .08),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Expanded(
                    child: TwoTone.auto(
                      column.title,
                      style: context.type.titleLarge,
                    ),
                  ),
                  CountText(column.tasks.length),
                  if (column.onMenu != null)
                    QuietIcon(
                      LucideIcons.ellipsis,
                      label: '${column.title} actions',
                      color: c.body,
                      onPressed: column.onMenu,
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 4, bottom: 96),
                children: [
                  for (final t in column.tasks)
                    Padding(
                      key: ValueKey(t.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _card(context, t, width, column.onDrop != null),
                    ),
                  if (column.onAdd != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PlusAction('Add task', onPressed: column.onAdd),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Task t, double width, bool movable) {
    final card = LineCard(
      onTap: () => TaskActions.open(context, t.id),
      padding: const EdgeInsets.fromLTRB(2, 2, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (t.isUncompletable)
            const SizedBox(width: 14)
          else
            CheckRing(
              done: false,
              priority: t.priority,
              label: 'Complete ${plain(t.title)}',
              onTap: () => TaskActions.complete(context, t),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(plain(t.title), style: context.type.bodyMedium),
                  TaskMeta(t, showProject: false),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (!movable) return card;
    return LongPressDraggable<Task>(
      data: t,
      delay: const Duration(milliseconds: 280),
      onDragUpdate: _carry,
      feedback: DragCard(t, width: width, height: 56),
      childWhenDragging: Opacity(opacity: .3, child: card),
      child: card,
    );
  }
}
