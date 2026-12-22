import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/store.dart';
import '../focus/focus_controller.dart';

/// Sounds, haptics and the screen lock around a focus interval.
class FocusFeedback implements FocusEffects {
  FocusFeedback(this.store);
  final AppStore store;
  AudioPlayer? _player;

  static const packs = {
    'soft_kalimba': 'Soft kalimba',
    'neon_pulse': 'Neon pulse',
    'orbit_bloom': 'Orbit bloom',
    'none': 'Off',
  };

  String get pack => store.setting<String>('sound_pack') ?? 'soft_kalimba';

  Future<void> play(String name, {String? from}) async {
    final chosen = from ?? pack;
    if (chosen == 'none') return;
    try {
      if (_player == null) {
        _player = AudioPlayer();
        await _player!.setAudioContext(
          AudioContext(
            // Respects the silent switch and never stops the user's music.
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.ambient,
              options: const {},
            ),
          ),
        );
      }
      await _player!.play(AssetSource('sounds/$chosen/$name.wav'));
    } catch (e) {
      debugPrint('Sound: $e');
    }
  }

  Future<void> _keepAwake(bool on) async {
    try {
      await WakelockPlus.toggle(
        enable: on && store.setting<bool>('keep_awake') != false,
      );
    } catch (e) {
      debugPrint('Screen lock: $e');
    }
  }

  @override
  void started(FocusPhase phase) {
    HapticFeedback.mediumImpact();
    play('focus_start');
    _keepAwake(true);
  }

  @override
  void paused() {
    HapticFeedback.selectionClick();
    play('focus_pause');
    _keepAwake(false);
  }

  @override
  void resumed() {
    HapticFeedback.selectionClick();
    play('focus_resume');
    _keepAwake(true);
  }

  @override
  void finished(FocusPhase phase) {
    HapticFeedback.heavyImpact();
    play('focus_complete');
  }

  @override
  void stopped() => _keepAwake(false);
}
