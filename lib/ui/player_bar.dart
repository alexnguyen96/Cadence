part of 'player.dart';

/// The player along the bottom of a window: all that is used often, without
/// opening it.
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key});

  /// A phone on its side has no height to spare.
  static bool _low(Size window) => window.height < 500;
  static double heightIn(Size window) => _low(window) ? 60 : 84;

  @override
  Widget build(BuildContext context) {
    final p = App.of(context).player, window = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final now = p.now;
        if (now == null) return const SizedBox();
        return PlayerPaint(
          cover: p.cover,
          builder: (context, c) => Container(
            height: heightIn(window) + safe.bottom,
            padding: EdgeInsets.only(
              left: safe.left,
              right: safe.right,
              bottom: safe.bottom,
            ),
            decoration: BoxDecoration(
              color: c.ground,
              border: Border(top: BorderSide(color: c.faint, width: .5)),
            ),
            child: _low(window)
                ? _line(context, p, now, c)
                : _full(context, p, now, c, window.width),
          ),
        );
      },
    );
  }

  Widget _full(
    BuildContext context,
    Player p,
    Playing now,
    PlayerColors c,
    double width,
  ) => Row(
    children: [
      Expanded(flex: 5, child: _what(context, p, now, c, 56)),
      Expanded(
        flex: width < 900 ? 6 : 8,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _Buttons(player: p, c: c, small: true),
                _Thread(player: p, c: c),
              ],
            ),
          ),
        ),
      ),
      Expanded(
        flex: 5,
        child: Align(
          alignment: Alignment.centerRight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _tools(context, p, c, volume: width >= 960),
          ),
        ),
      ),
    ],
  );

  Widget _line(BuildContext context, Player p, Playing now, PlayerColors c) =>
      Row(
        children: [
          Expanded(flex: 4, child: _what(context, p, now, c, 40)),
          _Buttons(player: p, c: c, small: true),
          Expanded(
            flex: 4,
            child: _Thread(player: p, c: c),
          ),
          _tools(context, p, c, volume: false),
        ],
      );

  Widget _what(
    BuildContext context,
    Player p,
    Playing now,
    PlayerColors c,
    double cover,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
    child: Tap(
      label: 'Open the player',
      onTap: () => openPlayer(context),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          children: [
            SizedBox.square(
              dimension: cover,
              child: CoverView(
                p.cover,
                title: now.title,
                square: true,
                shadow: false,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    now.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      p.skipped,
                      p.offered,
                      App.of(context).downloads,
                    ]),
                    builder: (context, _) =>
                        (p.offered.value ?? p.skipped.value) == null
                        ? Text(
                            p.problem ??
                                (p.loading ? _doing(context, p) : null) ??
                                _beneath(p, now),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.note.copyWith(color: c.dim),
                          )
                        : Tap(
                            onTap: p.offered.value == null
                                ? p.hearSkipped
                                : p.passOver,
                            child: Text(
                              switch ((p.offered.value, p.skipped.value)) {
                                (final o?, _) =>
                                  'Skip ${o.piece.a}, ${clock(o.length)}',
                                (_, final s) =>
                                  'Skipped ${s!.piece.a}, '
                                      '${clock(s.length)}. Hear it',
                              },
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.note.copyWith(
                                color: c.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _tools(
    BuildContext context,
    Player p,
    PlayerColors c, {
    required bool volume,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _SpeedTap(player: p, c: c),
      _SleepTap(player: p, c: c),
      IconTap(
        CupertinoIcons.list_bullet,
        label: p.isPodcast
            ? 'Up next, chapters and transcript'
            : 'Chapters and bookmarks',
        size: 21,
        color: c.ink,
        onTap: () => openContents(context, p),
      ),
      if (volume) ...[
        IconTap(
          p.settings.volume == 0
              ? CupertinoIcons.speaker_slash_fill
              : CupertinoIcons.speaker_2_fill,
          label: p.settings.volume == 0 ? 'Sound on' : 'Sound off',
          size: 18,
          room: 36,
          color: c.ink,
          onTap: p.mute,
        ),
        SizedBox(
          width: 96,
          child: ListenableBuilder(
            listenable: p.settings,
            builder: (context, _) => Bar(
              value: p.settings.volume,
              ink: c.ink,
              knob: 5,
              label: 'Volume',
              onChanged: (v) => p.settings.volume = v,
            ),
          ),
        ),
      ],
      IconTap(
        CupertinoIcons.chevron_up,
        label: 'Open the player',
        size: 18,
        color: c.ink,
        onTap: () => openPlayer(context),
      ),
      const SizedBox(width: 8),
    ],
  );
}

/// The place in what plays, on one line with its times.
class _Thread extends StatefulWidget {
  const _Thread({required this.player, required this.c});
  final Player player;
  final PlayerColors c;
  @override
  State<_Thread> createState() => _ThreadState();
}

class _ThreadState extends State<_Thread> {
  double? _held;

  @override
  Widget build(BuildContext context) {
    final p = widget.player, c = widget.c;
    final (from, to) = p.stretch;
    final length = math.max(.001, to - from);
    final note = context.note.copyWith(
      fontSize: 12,
      color: c.dim,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return ValueListenableBuilder(
      valueListenable: p.shown,
      builder: (context, position, _) {
        final at = _held ?? ((position - from) / length).clamp(0.0, 1.0);
        return Row(
          children: [
            SizedBox(
              width: 58,
              child: Text(
                clock(at * length),
                textAlign: TextAlign.right,
                maxLines: 1,
                style: note,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Bar(
                value: at,
                ink: c.ink,
                knob: 5,
                label: 'Place',
                shades: p.shadesIn(from, to),
                onChanged: (v) => setState(() => _held = v),
                onEnd: (v) {
                  unawaited(p.seek(from + v * length));
                  setState(() => _held = null);
                },
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 58,
              child: Text(
                '-${clock((1 - at) * length)}',
                maxLines: 1,
                style: note,
              ),
            ),
          ],
        );
      },
    );
  }
}
