import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/app_lock.dart';
import 'common/app_scope.dart';
import 'common/kit.dart';
import 'common/theme.dart';

/// Covers the whole app, sheets included, until its owner unlocks it.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;
  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> {
  late final AppLock _lock = context.app.lock;
  late final AppLifecycleListener _life;
  bool _wasLocked = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onHide: _lock.left, onShow: _lock.returned);
    _lock.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    _lock.removeListener(_changed);
    _life.dispose();
    super.dispose();
  }

  void _changed() {
    final locked = _lock.isLocked;
    if (locked && !_wasLocked) {
      FocusManager.instance.primaryFocus?.unfocus();
      // After the frame, so the cover is up before the system asks.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_lock.unlock()),
      );
    }
    _wasLocked = locked;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // Kept alive, so a running focus round and open sheets survive.
      Offstage(
        offstage: _lock.isLocked,
        child: TickerMode(enabled: !_lock.isLocked, child: widget.child),
      ),
      if (_lock.isLocked)
        Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: IconTile(LucideIcons.lock, size: 56)),
                      const Gap(20),
                      TwoTone(
                        'Cadence is',
                        'locked',
                        style: context.type.headlineMedium,
                        align: TextAlign.center,
                      ),
                      const Gap(24),
                      BlockButton(
                        'Unlock',
                        onPressed: () => unawaited(_lock.unlock()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
