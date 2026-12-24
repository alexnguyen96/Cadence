import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/quick_add.dart';
import '../../data/store.dart';
import '../common/app_scope.dart';
import '../common/kit.dart';
import '../common/paper.dart';
import '../common/pickers.dart';
import '../common/theme.dart';

/// What Quick Add and the title of a task share: words that were understood get
/// a color, a chip, and a way to take them back.

QuickAddParser wordParser(AppStore store) => QuickAddParser(
  dates: store.dates,
  projects: store.projects,
  sections: store.allSections,
  people: store.people,
);

typedef Suggestion = ({String text, IconData icon, Color? color});

Color dayColor(BuildContext context, DateTime? day) =>
    day != null && day.isBefore(context.app.store.today)
    ? context.ink.danger
    : context.mark(Marks.date);

/// The color of a word that was understood, and of its chip. [projectId] is
/// where the task is unless the text says otherwise.
Color wordColor(
  BuildContext context,
  QuickToken t,
  QuickAddResult result, {
  String? projectId,
}) {
  final store = context.app.store;
  return switch (t.kind) {
    TokenKind.date ||
    TokenKind.duration => dayColor(context, result.date?.date),
    TokenKind.priority => context.priorityColor(
      int.parse(t.text[t.text.length - 1]),
    ),
    TokenKind.project ||
    TokenKind.section when result.newProject != null => namedColor(''),
    TokenKind.project || TokenKind.section => projectColor(
      store.project(result.projectId ?? projectId ?? store.inboxId),
    ),
    // A name with spaces stands in quotes.
    TokenKind.label => labelColor(
      store,
      t.text.substring(1).replaceAll('"', ''),
    ),
    TokenKind.deadline => context.mark(Marks.deadline),
    TokenKind.reminder => context.mark(Marks.reminder),
    TokenKind.assignee => context.mark(Marks.person),
    TokenKind.estimate || TokenKind.description => context.mark(Marks.other),
  };
}

/// One understood word. The cross, or a tap, takes it back.
class WordChip extends StatelessWidget {
  const WordChip(
    this.token, {
    super.key,
    this.label,
    required this.color,
    required this.onClear,
  });
  final QuickToken token;

  /// What it means, where that says more than the word.
  final String? label;
  final Color color;
  final VoidCallback onClear;

  static const _icons = {
    TokenKind.date: LucideIcons.calendar,
    TokenKind.priority: LucideIcons.flag,
    TokenKind.label: LucideIcons.tag,
    TokenKind.reminder: LucideIcons.alarmClock,
    TokenKind.deadline: LucideIcons.target,
    TokenKind.estimate: LucideIcons.timer,
    TokenKind.project: LucideIcons.hash,
    TokenKind.section: LucideIcons.cornerDownRight,
    TokenKind.assignee: LucideIcons.user,
    TokenKind.duration: LucideIcons.hourglass,
    TokenKind.description: LucideIcons.list,
  };

  @override
  Widget build(BuildContext context) => Reach(
    onTap: onClear,
    child: Pick(
      compact: true,
      label:
          label ??
          (token.kind == TokenKind.description
              ? 'Description'
              : token.text.trim()),
      icon: _icons[token.kind],
      iconColor: color,
      textColor: token.kind == TokenKind.date ? color : null,
      onTap: onClear,
      onClear: onClear,
    ),
  );
}

class SuggestionChip extends StatelessWidget {
  const SuggestionChip(this.suggestion, {super.key, required this.onTap});
  final Suggestion suggestion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Reach(
    onTap: onTap,
    child: Pick(
      compact: true,
      label: suggestion.text,
      icon: suggestion.icon,
      iconColor: suggestion.color,
      onTap: onTap,
    ),
  );
}

/// Gives a small button a comfortable touch area without moving anything.
class Reach extends StatelessWidget {
  const Reach({super.key, required this.onTap, required this.child});
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      ),
    ),
  );
}

/// Colors the words the parser understood while the user types.
class WordController extends TextEditingController {
  WordController({super.text});
  List<QuickToken> tokens = const [];
  Color Function(QuickToken token)? colorOf;

  static final _trigger = RegExp(r'(?:^|\s)([#@/+])([^\s#@/+]*)$');

  /// Names that fit the word at the cursor, once it begins with a marker.
  List<Suggestion> suggestions(
    AppStore store,
    QuickAddResult result,
    String? projectId,
  ) {
    final cursor = selection.baseOffset;
    if (cursor < 0 || cursor > text.length) return const [];
    final match = _trigger.firstMatch(text.substring(0, cursor));
    if (match == null) return const [];
    final kind = match[1]!;
    final typed = match[2]!.toLowerCase();
    final sections = store.sectionsOf(
      result.projectId ?? projectId ?? store.inboxId,
    );
    // A finished token is highlighted already and needs no suggestions.
    if (typed.isNotEmpty && result.tokens.any((t) => t.end == cursor)) {
      final names = switch (kind) {
        '#' => store.projects.map((p) => p.name),
        '@' => store.labelNames,
        '/' => store.allSections.map((s) => s.name),
        _ => store.people.keys,
      };
      if (names.any((n) => n.toLowerCase() == typed)) return const [];
    }
    bool fits(String name) => name.toLowerCase().contains(typed);
    return switch (kind) {
      '#' => [
        for (final p in store.projects)
          if (fits(p.name))
            (
              text: '#${p.name}',
              icon: LucideIcons.hash,
              color: projectColor(p),
            ),
      ],
      '@' => [
        for (final l in store.labelNames)
          if (fits(l))
            (
              text: labelToken(l),
              icon: LucideIcons.tag,
              color: labelColor(store, l),
            ),
      ],
      '/' => [
        for (final s in sections)
          if (fits(s.name))
            (
              text: '/${s.name}',
              icon: LucideIcons.cornerDownRight,
              color: null,
            ),
      ],
      _ => [
        for (final p in store.people.keys)
          if (fits(p)) (text: '+$p', icon: LucideIcons.user, color: null),
      ],
    }.take(8).toList();
  }

  /// Puts a suggestion in place of the word at the cursor.
  void accept(String word) {
    final cursor = selection.baseOffset;
    final head = text.substring(0, cursor);
    final start = head.lastIndexOf(RegExp('[#@/+]'));
    final next = '${head.substring(0, start)}$word ';
    value = TextEditingValue(
      text: next + text.substring(cursor),
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <TextSpan>[];
    var at = 0;
    for (final t in [...tokens]..sort((a, b) => a.start.compareTo(b.start))) {
      // The text can be one edit ahead of the last parse.
      if (t.start < at || t.end > text.length) continue;
      final color = colorOf?.call(t) ?? context.ink.ink;
      spans
        ..add(TextSpan(text: text.substring(at, t.start)))
        ..add(
          TextSpan(
            text: text.substring(t.start, t.end),
            style: TextStyle(
              color: readable(color, context.ink),
              backgroundColor: color.withValues(alpha: Marks.tint),
              decoration: Paper.isOn ? TextDecoration.underline : null,
            ),
          ),
        );
      at = t.end;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}
