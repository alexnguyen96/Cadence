import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart' show newUuid;
import '../../focus/focus_controller.dart';
import '../common/app_scope.dart';
import '../common/art.dart';
import '../common/format.dart';
import '../common/kit.dart';
import 'reports_screen.dart';
import '../tasks/task_actions.dart';
import '../tasks/task_detail.dart' show pickTask;
import '../common/theme.dart';
import '../common/paper.dart';

String phaseName(FocusPhase phase) => switch (phase) {
  FocusPhase.work => 'Focus',
  FocusPhase.shortBreak => 'Short break',
  FocusPhase.longBreak => 'Long break',
};

class FocusScreen extends StatelessWidget {
  const FocusScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    // Rebuilds when the task itself changes, the timer drives the rest.
    context.store;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) {
        final a = focus.active;
        final phase = a?.phase ?? FocusPhase.work;
        final idle = a == null || a.isWaiting;
        final task = focus.task;
        final finished = focus.justFinished;
        return Screen(
          title: TwoTone(
            phase == FocusPhase.work ? 'Focus' : 'Take a',
            phase == FocusPhase.work ? 'time' : 'break',
          ),
          subtitle: focus.preset.strict && !idle
              ? 'Strict session: no pausing or skipping.'
              : null,
          actions: [
            QuietIcon(
              LucideIcons.chartNoAxesColumn,
              label: 'Reports',
              onPressed: () => push(context, const ReportsScreen()),
            ),
            QuietIcon(
              LucideIcons.slidersHorizontal,
              label: 'Focus presets',
              onPressed: () =>
                  showSheet<void>(context, (_) => const PresetSheet()),
            ),
          ],
          children: [
            if (finished != null && a?.phase != FocusPhase.work)
              _Finished(key: ValueKey(finished.raw['id']), finished),
            LineCard(
              rule: false,
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              onTap: () async {
                final id = await pickTask(context);
                if (id == null) return;
                idle ? focus.select(id) : focus.start(taskId: id);
              },
              child: Row(
                children: [
                  const IconTile(LucideIcons.target),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      task == null
                          ? 'Choose what to work on'
                          : plain(task.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.titleSmall,
                    ),
                  ),
                  if (task != null) ...[
                    if (task.estimate != null)
                      Text(
                        '${task.focusCount}/${task.estimate}',
                        style: context.type.labelMedium,
                      ),
                    QuietIcon(
                      LucideIcons.chevronRight,
                      label: 'Open task',
                      color: context.ink.body,
                      onPressed: () => TaskActions.open(context, task.id),
                    ),
                  ] else
                    const SizedBox(height: 44),
                ],
              ),
            ),
            const Gap(20),
            Center(child: FocusDial(focus)),
            const Gap(20),
            _Rounds(focus),
            const Gap(20),
            _controls(context, focus),
            if (idle && a?.phase != FocusPhase.shortBreak) ...[
              const Gap(24),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final p in focus.presets)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Pick(
                          label: '${p.name} ${p.work}/${p.short}',
                          selected: p.id == focus.preset.id,
                          onTap: () => focus.usePreset(p.id),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (!idle && phase == FocusPhase.work) ...[
              const Gap(12),
              Line(
                title: 'Got distracted',
                subtitle: a.distractions == 0
                    ? 'Tap to note it and carry on'
                    : 'Noted ${plural(a.distractions, 'time')}',
                icon: LucideIcons.zap,
                trailing: CountText(a.distractions),
                onTap: focus.logDistraction,
              ),
            ],
            Heading('Today’s', 'sessions', count: focus.completedOn(focus.now)),
            if (focus
                .between(dateOnly(focus.now), addDays(dateOnly(focus.now), 1))
                .isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  children: [
                    const Art('desk', height: 150),
                    const Gap(8),
                    Text(
                      'Your focus rounds will show up here.',
                      style: context.type.bodySmall,
                    ),
                  ],
                ),
              ),
            for (final s
                in focus
                    .between(
                      dateOnly(focus.now),
                      addDays(dateOnly(focus.now), 1),
                    )
                    .toList()
                    .reversed)
              Line(
                title: plain(s.title),
                subtitle:
                    '${context.time(s.start)}, ${duration(max(1, s.seconds ~/ 60))}'
                    '${s.completed ? '' : ', stopped early'}',
                icon: s.completed
                    ? LucideIcons.circleCheck
                    : LucideIcons.circleDashed,
                trailing: QuietIcon(
                  LucideIcons.trash2,
                  label: 'Delete session',
                  size: 16,
                  color: context.ink.body,
                  onPressed: () => focus.deleteSession(s.raw['id'] as String),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _controls(BuildContext context, FocusController focus) {
    final a = focus.active;
    if (a == null || a.isWaiting) {
      final phase = a?.phase ?? FocusPhase.work;
      return Row(
        children: [
          Expanded(
            child: BlockButton(
              phase == FocusPhase.work ? 'Start focus' : 'Start break',
              icon: LucideIcons.play,
              onPressed: () {
                focus.start();
                context.app.notifier.requestPermission();
              },
            ),
          ),
          if (phase != FocusPhase.work) ...[
            const Gap(10),
            Expanded(
              child: BlockButton(
                'Skip break',
                quiet: true,
                onPressed: focus.skip,
              ),
            ),
          ],
        ],
      );
    }
    final strict = focus.preset.strict && a.phase == FocusPhase.work;
    return Column(
      children: [
        Row(
          children: [
            if (!strict)
              Expanded(
                child: BlockButton(
                  a.isPaused ? 'Resume' : 'Pause',
                  icon: a.isPaused ? LucideIcons.play : LucideIcons.pause,
                  onPressed: a.isPaused ? focus.resume : focus.pause,
                ),
              ),
            if (!strict) const Gap(10),
            Expanded(
              child: BlockButton(
                'Finish',
                quiet: true,
                icon: LucideIcons.square,
                onPressed: () async {
                  if (strict) {
                    final ok = await confirm(
                      context,
                      title: 'Give up this round?',
                      body: 'The time so far is saved, but the round will not count.',
                      action: 'Give up',
                    );
                    if (!ok) return;
                  }
                  focus.stop();
                },
              ),
            ),
          ],
        ),
        const Gap(6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PlusAction('5 min', onPressed: () => focus.extend(5)),
            const Gap(20),
            if (!strict)
              PlusAction(
                'Skip',
                icon: LucideIcons.skipForward,
                onPressed: focus.skip,
              ),
          ],
        ),
      ],
    );
  }
}

/// The countdown inside a thin ring.
class FocusDial extends StatelessWidget {
  const FocusDial(this.focus, {super.key});
  final FocusController focus;

  @override
  Widget build(BuildContext context) {
    final a = focus.active;
    final planned = a?.plannedSeconds ?? focus.preset.work * 60;
    final left = a?.remaining(focus.now) ?? planned;
    final phase = a?.phase ?? FocusPhase.work;
    final width = min(MediaQuery.sizeOf(context).width - 80, 300.0);
    return Semantics(
      label:
          '${phaseName(phase)}, ${duration((left / 60).ceil())} left of '
          '${duration(planned ~/ 60)}',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: width,
        child: CustomPaint(
          painter: _DialPainter(
            progress: planned == 0
                ? 0
                : 1 - (Paper.isOn ? (left / 60).ceil() * 60 : left) / planned,
            ink: phase == FocusPhase.work
                ? context.ink.ink
                : context.ink.accent,
            line: context.ink.line,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                a?.isPaused == true ? 'Paused' : phaseName(phase),
                style: context.type.labelMedium,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: FittedBox(
                  child: Text(
                    countdown(left),
                    textScaler: TextScaler.noScaling,
                    style: context.type.displayLarge,
                  ),
                ),
              ),
              Text(
                a?.endsAt == null
                    ? duration(planned ~/ 60)
                    : 'until ${context.time(a!.endsAt!)}',
                style: context.type.labelMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  const _DialPainter({
    required this.progress,
    required this.ink,
    required this.line,
  });
  final double progress;
  final Color ink;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 10;
    final track = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, radius, track);
    if (progress <= 0) return;
    final sweep = 2 * pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -pi / 2,
      sweep,
      false,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4,
    );
    canvas.drawCircle(
      center + Offset.fromDirection(sweep - pi / 2, radius),
      6,
      Paint()..color = ink,
    );
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.progress != progress || old.ink != ink || old.line != line;
}

class _Rounds extends StatelessWidget {
  const _Rounds(this.focus);
  final FocusController focus;

  @override
  Widget build(BuildContext context) {
    final every = focus.preset.every;
    final a = focus.active;
    final round = a?.round ?? 1;
    // During a break the current round is already finished.
    final done = a == null || a.phase == FocusPhase.work ? round - 1 : round;
    return Semantics(
      label: 'Round $round of $every',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < every; i++)
            Container(
              width: 26,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              color: i < done
                  ? context.ink.ink
                  : i == done && a?.isWaiting == false
                  ? context.ink.accent
                  : context.ink.line,
            ),
        ],
      ),
    );
  }
}

/// Shown once after a completed round: a drawn ring, tick and small burst.
class _Finished extends StatefulWidget {
  const _Finished(this.session, {super.key});
  final FocusSession session;
  @override
  State<_Finished> createState() => _FinishedState();
}

class _FinishedState extends State<_Finished>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = 1;
    } else if (!_motion.isCompleted && !_motion.isAnimating) {
      _motion.forward();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    final id = widget.session.taskId;
    final task = id == null ? null : context.store.task(id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LineCard(
        child: Column(
          children: [
            ExcludeSemantics(
              child: AnimatedBuilder(
                animation: _motion,
                builder: (context, _) => CustomPaint(
                  size: const Size(120, 84),
                  painter: _BurstPainter(
                    _motion.value,
                    context.ink.ink,
                    context.ink.accent,
                    context.ink.faint,
                  ),
                ),
              ),
            ),
            const Gap(6),
            Semantics(
              liveRegion: true,
              child: TwoTone(
                'Round',
                'complete',
                style: context.type.headlineMedium,
              ),
            ),
            Text(
              '${duration(widget.session.seconds ~/ 60)} on '
              '${plain(widget.session.title)}',
              textAlign: TextAlign.center,
              style: context.type.bodySmall,
            ),
            const Gap(10),
            Row(
              children: [
                if (task != null)
                  Expanded(
                    child: BlockButton(
                      'Task done',
                      icon: LucideIcons.check,
                      quiet: true,
                      onPressed: () {
                        TaskActions.complete(context, task);
                        focus.select(null);
                      },
                    ),
                  ),
                if (task != null) const Gap(10),
                Expanded(
                  child: BlockButton(
                    'Keep going',
                    onPressed: () {
                      focus.justFinished = null;
                      // Leaves the break and starts the next round.
                      if (focus.active?.phase != FocusPhase.work) focus.skip();
                      focus.start();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BurstPainter extends CustomPainter {
  const _BurstPainter(this.t, this.ink, this.accent, this.faint);
  final double t;
  final Color ink;
  final Color accent;
  final Color faint;

  double _part(double from, double to) =>
      Curves.easeOutCubic.transform(((t - from) / (to - from)).clamp(0, 1));

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const radius = 26.0;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3
      ..color = ink;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -pi / 2,
      2 * pi * _part(0, .45),
      false,
      pen,
    );
    final tick = Path()
      ..moveTo(center.dx - 10, center.dy + 1)
      ..lineTo(center.dx - 3, center.dy + 8)
      ..lineTo(center.dx + 11, center.dy - 8);
    for (final metric in tick.computeMetrics()) {
      canvas.drawPath(
        metric.extractPath(0, metric.length * _part(.3, .6)),
        pen..color = accent,
      );
    }
    final burst = _part(.35, 1);
    if (burst <= 0 || t >= 1) return;
    for (var i = 0; i < 12; i++) {
      final angle = i * pi / 6 + .2;
      final distance = radius + 4 + burst * (i.isEven ? 26 : 17);
      canvas.drawCircle(
        center + Offset.fromDirection(angle, distance),
        i % 3 == 0 ? 2.6 : 1.8,
        Paint()
          ..color = (i.isEven ? accent : faint).withValues(alpha: 1 - burst),
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t || old.ink != ink;
}

class PresetSheet extends StatelessWidget {
  const PresetSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) => SheetBody(
        title: 'Focus',
        second: 'presets',
        children: [
          for (final p in focus.presets)
            Semantics(
              selected: p.id == focus.preset.id,
              child: Line(
                title: p.name,
                subtitle:
                    '${p.work} min focus, ${p.short} min break, '
                    '${p.long} min after ${p.every} rounds'
                    '${p.strict ? ', strict' : ''}',
                icon: p.id == focus.preset.id
                    ? LucideIcons.circleCheck
                    : LucideIcons.circle,
                onTap: () => focus.usePreset(p.id),
                trailing: QuietIcon(
                  LucideIcons.pencil,
                  label: 'Edit ${p.name}',
                  size: 16,
                  onPressed: () => _edit(context, p),
                ),
              ),
            ),
          PlusAction(
            'New preset',
            onPressed: () => _edit(
              context,
              FocusPreset(
                id: newUuid(),
                name: 'My preset',
                work: 30,
                short: 5,
                long: 15,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, FocusPreset preset) =>
      showSheet<void>(context, (_) => _PresetEditor(preset), tall: true);
}

class _PresetEditor extends StatefulWidget {
  const _PresetEditor(this.preset);
  final FocusPreset preset;
  @override
  State<_PresetEditor> createState() => _PresetEditorState();
}

class _PresetEditorState extends State<_PresetEditor> {
  late final _name = TextEditingController(text: widget.preset.name);
  late int _work = widget.preset.work;
  late int _short = widget.preset.short;
  late int _long = widget.preset.long;
  late int _every = widget.preset.every;
  late bool _autoBreaks = widget.preset.autoBreaks;
  late bool _autoWork = widget.preset.autoWork;
  late bool _strict = widget.preset.strict;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    final exists = focus.presets.any((p) => p.id == widget.preset.id);
    return SheetBody(
      title: 'Edit',
      second: 'preset',
      trailing: exists && focus.presets.length > 1
          ? QuietIcon(
              LucideIcons.trash2,
              label: 'Delete preset',
              color: context.ink.danger,
              onPressed: () {
                focus.deletePreset(widget.preset.id);
                Navigator.pop(context);
              },
            )
          : null,
      footer: BlockButton(
        'Save preset',
        onPressed: () {
          focus.savePreset(
            FocusPreset(
              id: widget.preset.id,
              name: _name.text.trim().isEmpty ? 'Preset' : _name.text.trim(),
              work: _work,
              short: _short,
              long: _long,
              every: _every,
              autoBreaks: _autoBreaks,
              autoWork: _autoWork,
              strict: _strict,
            ),
          );
          Navigator.pop(context);
        },
      ),
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        const Gap(8),
        NumberLine(
          'Focus',
          _work,
          'min',
          5,
          180,
          5,
          (v) => setState(() => _work = v),
        ),
        NumberLine(
          'Short break',
          _short,
          'min',
          1,
          60,
          1,
          (v) => setState(() => _short = v),
        ),
        NumberLine(
          'Long break',
          _long,
          'min',
          5,
          90,
          5,
          (v) => setState(() => _long = v),
        ),
        NumberLine(
          'Rounds before a long break',
          _every,
          '',
          1,
          12,
          1,
          (v) => setState(() => _every = v),
        ),
        SwitchLine(
          title: 'Start breaks by themselves',
          value: _autoBreaks,
          onChanged: (v) => setState(() => _autoBreaks = v),
        ),
        SwitchLine(
          title: 'Start the next round by itself',
          value: _autoWork,
          onChanged: (v) => setState(() => _autoWork = v),
        ),
        SwitchLine(
          title: 'Strict',
          subtitle: 'No pausing or skipping during focus',
          value: _strict,
          onChanged: (v) => setState(() => _strict = v),
        ),
      ],
    );
  }
}

/// A labelled number with minus and plus buttons.
class NumberLine extends StatelessWidget {
  const NumberLine(
    this.label,
    this.value,
    this.unit,
    this.min,
    this.max,
    this.step,
    this.onChanged, {
    super.key,
  });
  final String label;
  final int value;
  final String unit;
  final int min;
  final int max;
  final int step;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Line(
    title: label,
    merge: false,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        QuietIcon(
          LucideIcons.chevronDown,
          label: 'Less, $label',
          onPressed: value - step < min ? null : () => onChanged(value - step),
        ),
        SizedBox(
          width: 58,
          child: Text(
            '$value $unit'.trim(),
            textAlign: TextAlign.center,
            style: context.type.titleSmall,
          ),
        ),
        QuietIcon(
          LucideIcons.chevronUp,
          label: 'More, $label',
          onPressed: value + step > max ? null : () => onChanged(value + step),
        ),
      ],
    ),
  );
}
