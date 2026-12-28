import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../podcasts/choices.dart';
import '../podcasts/models.dart';
import 'podcast_pages.dart';
import 'theme.dart';
import 'widgets.dart';

/// What is chosen for one show.
/// Notices of new episodes, for which the system has to be asked.
Future<void> switchNotices(BuildContext context, bool on) async {
  final app = App.of(context);
  if (on && !await app.device.askToNotify()) {
    if (context.mounted) {
      say(
        context,
        "Allow Cadence's notifications in the system's settings first",
      );
    }
    return;
  }
  app.settings.notify = on;
}

class ShowSettings extends StatelessWidget {
  const ShowSettings(this.show, {super.key});
  final Show show;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts, s = app.settings;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, s]),
      builder: (context, _) {
        final p = pods.prefs(show.id);
        void set(Pref what, Object v) => pods.choose(show.id, what, v);
        final fx = pods.effects(show.id);
        return SheetPage(show.title, root: true, [
          Group(
            title: 'New Episodes',
            children: [
              if (pods.onNew != null)
                SwitchRow('Notify Me', p.notify, (v) {
                  set(Pref.notify, v);
                  if (v) unawaited(switchNotices(context, true));
                }),
              SwitchRow('Download', p.download, (v) => set(Pref.download, v)),
              Pick(
                'Add to Up Next',
                const {0: 'Off', 1: 'At the Top', 2: 'At the End'},
                !p.queue
                    ? 0
                    : p.queueFirst
                    ? 1
                    : 2,
                (v) {
                  if (v > 0) set(Pref.queueFirst, v == 1 ? 1 : 0);
                  set(Pref.queue, v > 0);
                },
              ),
            ],
          ),
          Group(
            title: 'Playing',
            children: [
              StepRow(
                'Skip First',
                p.first == 0 ? 'Off' : '${p.first} sec',
                onLess: p.first == 0
                    ? null
                    : () => set(Pref.first, (p.first - 5).clamp(0, 600)),
                onMore: () => set(Pref.first, (p.first + 5).clamp(0, 600)),
              ),
              StepRow(
                'Skip Last',
                p.last == 0 ? 'Off' : '${p.last} sec',
                onLess: p.last == 0
                    ? null
                    : () => set(Pref.last, (p.last - 5).clamp(0, 600)),
                onMore: () => set(Pref.last, (p.last + 5).clamp(0, 600)),
              ),
              SwitchRow('Own Speed and Effects', p.ownEffects, (v) {
                // Its own begin where everyone's are.
                if (v) {
                  set(Pref.speed, fx.speed);
                  set(Pref.trim, fx.trim.index);
                  set(Pref.boost, fx.boost);
                }
                set(Pref.ownEffects, v);
              }),
              if (p.ownEffects)
                ...effectRows(
                  speed: p.speed,
                  trim: p.trim,
                  boost: p.boost,
                  onSpeed: (v) => set(Pref.speed, v),
                  onTrim: (v) => set(Pref.trim, v.index),
                  onBoost: (v) => set(Pref.boost, v),
                ),
            ],
          ),
          Group(
            title: 'Archive',
            footer: p.ownArchive
                ? 'Archived episodes leave every list and their downloads go. '
                      'What waits in Up Next stays.'
                : null,
            children: [
              SwitchRow(
                'Own Rules',
                p.ownArchive,
                (v) => set(Pref.ownArchive, v),
              ),
              if (p.ownArchive) ...[
                Pick(
                  'Played',
                  {for (final a in AfterPlayed.values) a: a.label},
                  p.afterPlayed,
                  (v) => set(Pref.afterPlayed, v.index),
                ),
                Pick(
                  'Not Touched',
                  {for (final a in Inactive.values) a: a.label},
                  p.inactive,
                  (v) => set(Pref.inactive, v.index),
                ),
                Pick(
                  'Keep',
                  {
                    0: 'All Episodes',
                    for (final n in const [1, 2, 5, 10])
                      n: 'Newest ${n == 1 ? '' : '$n'}'.trim(),
                  },
                  p.limit,
                  (v) => set(Pref.limit, v),
                ),
              ],
            ],
          ),
          Group(
            children: [
              Pick(
                'Folder',
                {'': 'None', for (final f in pods.folders) f.id: f.name},
                pods.folderOf(show)?.id ?? '',
                (v) => pods.moveTo(show, pods.folder(v)),
              ),
              if (show.source != ShowSource.server)
                GroupRow(
                  'Unfollow…',
                  destructive: true,
                  onTap: () async {
                    await follow(context, show, false);
                    if (context.mounted && !pods.follows(show.id)) {
                      Navigator.of(context, rootNavigator: true).pop();
                    }
                  },
                ),
            ],
          ),
          if (show.feed case final feed? when show.source == ShowSource.feed)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 0, 32, 20),
              child: Text(feed, style: context.note),
            ),
        ]);
      },
    );
  }
}

/// Speed, trimming and boost, wherever they are chosen.
List<Widget> effectRows({
  required double speed,
  required Trim trim,
  required bool boost,
  required ValueChanged<double> onSpeed,
  required ValueChanged<Trim> onTrim,
  required ValueChanged<bool> onBoost,
}) {
  double next(double by) => ((speed + by) * 20).round() / 20;
  return [
    StepRow(
      'Speed',
      speedLabel(speed),
      onLess: speed <= .5 ? null : () => onSpeed(next(-.05).clamp(.5, 5)),
      onMore: speed >= 5 ? null : () => onSpeed(next(.05).clamp(.5, 5)),
    ),
    Pick(
      'Trim Silence',
      {for (final t in Trim.values) t: t.label},
      trim,
      onTrim,
    ),
    SwitchRow(
      'Volume Boost',
      boost,
      onBoost,
      about: 'Quiet voices come up, loud ones stay',
    ),
  ];
}
