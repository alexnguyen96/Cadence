import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/models.dart';
import '../core/text.dart';
import '../data/library.dart';
import '../podcasts/podcasts.dart';
import 'pocketcasts_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

const _green = Color(0xff2fa84f);
const _yellow = Color(0xffe5a50a);

/// How a server is, or all of them together.
enum Health {
  unknown(CupertinoIcons.circle, null, 'not asked yet'),
  on(CupertinoIcons.checkmark_circle_fill, _green, 'connected'),
  some(CupertinoIcons.exclamationmark_triangle_fill, _yellow, 'trouble'),
  off(CupertinoIcons.exclamationmark_circle_fill, red, 'not connected');

  const Health(this.icon, this.color, this.label);
  final IconData icon;
  final Color? color;
  final String label;

  static Health of(Library lib, Account a) => lib.problems.containsKey(a.id)
      ? off
      // It answers, but would not take a change.
      : lib.troubleOf(a) != null
      ? some
      : lib.heardFrom.containsKey(a.id)
      ? on
      : unknown;

  static Health ofPocketCasts(Podcasts p) => p.problem != null
      ? off
      : p.heardFrom != null
      ? on
      : unknown;

  /// Green when all are on, yellow when one or more are not, and red when none
  /// is.
  static Health all(Iterable<Health> each) => each.every((h) => h == off)
      ? off
      : each.any((h) => h == off || h == some)
      ? some
      : each.contains(unknown)
      ? unknown
      : on;
}

/// A sign in green, yellow or red. The shapes differ too, for eyes and screens
/// that do not tell the colours apart.
class HealthDot extends StatelessWidget {
  const HealthDot(this.health, {super.key});
  final Health health;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Icon(
      health.icon,
      size: 18,
      color: health.color == null
          ? c.dim
          : c.eink
          ? c.ink
          : health.color,
      semanticLabel: health.label,
    );
  }
}

/// How the servers are doing, in the corner of the pages with books. Pressing
/// it lists them, and tries again.
class ServerSign extends StatelessWidget {
  const ServerSign({super.key, this.podcasts = false});

  /// Whether it is about Pocket Casts and the servers with podcasts.
  final bool podcasts;

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), lib = app.library, pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, if (podcasts) pods]),
      builder: (context, _) {
        final servers = [
          if (podcasts && pods.pocketCasts.isSignedIn)
            (
              name: 'Pocket Casts',
              health: Health.ofPocketCasts(pods),
              about: stateOfPocketCasts(pods),
              onTap: () => pods.unreachable
                  ? pods.tryAgain()
                  : showPages(context, const PocketCastsPage(root: true)),
            ),
          for (final a in lib.accounts)
            if (a.kind != ServerKind.device &&
                (!podcasts || pods.shows.any((s) => s.account == a.id)))
              (
                name: lib.nameOf(a),
                health: Health.of(lib, a),
                about: stateOf(context, a),
                onTap: () => lib.troubleOf(a) == null
                    ? openServer(context, a)
                    : lib.sync(only: a.id),
              ),
        ];
        if (servers.isEmpty) return const SizedBox();
        final all = Health.all([for (final s in servers) s.health]);
        final down = [
          for (final s in servers)
            if (s.health == Health.off || s.health == Health.some) s.name,
        ];
        return Tap(
          label: all == Health.some
              ? 'Servers, trouble with ${down.join(' and ')}'
              : 'Servers, ${all.label}',
          minSize: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          onTap: () => showMenuAt(context, [
            for (final s in servers)
              MenuItem(
                s.name,
                s.onTap,
                about: s.about,
                child: HealthDot(s.health),
              ),
            MenuItem(
              down.isNotEmpty
                  ? 'Try Again'
                  : podcasts
                  ? 'Look for New Episodes'
                  : 'Look for New Books',
              () {
                if (podcasts) {
                  lib.tryAgain();
                  pods.refresh();
                } else {
                  lib.sync();
                }
              },
              icon: CupertinoIcons.arrow_clockwise,
              apart: true,
            ),
          ]),
          child: ExcludeSemantics(child: HealthDot(all)),
        );
      },
    );
  }

  static String stateOfPocketCasts(Podcasts p) {
    if (p.refreshing) {
      return p.step ??
          (p.problem == null ? 'Looking for episodes…' : 'Trying again…');
    }
    if (p.problem case final trouble?) {
      return p.unreachable ? '$trouble Cadence keeps trying.' : trouble;
    }
    return switch (p.heardFrom) {
      final at? => 'Connected, ${ago(at)}',
      null => p.account ?? 'Signed in',
    };
  }

  static String stateOf(BuildContext context, Account a) {
    final lib = App.of(context).library;
    if (lib.troubleOf(a) case final trouble?) {
      return lib.syncing.contains(a.id)
          ? 'Trying again…'
          : lib.unreachable.contains(a.id)
          ? '$trouble Cadence keeps trying.'
          : trouble;
    }
    if (lib.syncing.contains(a.id)) return 'Looking for books…';
    final n = lib.books.where((b) => b.account == a.id).length;
    final at = lib.heardFrom[a.id];
    return [
      if (at != null) 'Connected',
      plural(n, 'book'),
      if (at != null) ago(at),
      ?lib.missing[a.id],
    ].join(', ');
  }
}
