import 'package:flutter/material.dart';

import 'common/app_scope.dart';
import 'common/art.dart';
import 'common/format.dart';
import 'common/kit.dart';
import 'shell.dart' show signInError, signInWithToken;
import 'common/theme.dart';
import 'common/paper.dart';

class Onboarding extends StatefulWidget {
  const Onboarding({super.key});
  @override
  State<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<Onboarding> {
  bool _busy = false;
  String? _error;

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.app.signIn();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = signInError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Rings(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (Paper.isPossible) const ScreenChoice(),
                  const Art('rocket', height: 200),
                  const Gap(20),
                  TwoTone(
                    'I have decided to',
                    'stick with work',
                    style: context.type.headlineLarge,
                    align: TextAlign.center,
                  ),
                  const Gap(10),
                  Text(
                    'Sign in on Todoist’s own page, or keep your tasks on this '
                    '$deviceName and sync them with Nextcloud, Tasks.org or '
                    'another server you trust.',
                    textAlign: TextAlign.center,
                    style: context.type.bodySmall,
                  ),
                  const Gap(24),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: context.type.bodySmall?.copyWith(
                            color: context.ink.danger,
                          ),
                        ),
                      ),
                    ),
                  BlockButton(
                    'Continue with Todoist',
                    busy: _busy,
                    onPressed: _signIn,
                  ),
                  const Gap(12),
                  BlockButton(
                    'Use without an account',
                    quiet: true,
                    onPressed: _busy ? null : context.app.startLocal,
                  ),
                  const Gap(6),
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      for (final (label, action) in [
                        ('Try sample data', context.app.startDemo),
                        ('Use an API token', () => signInWithToken(context)),
                      ])
                        TextButton(
                          onPressed: _busy ? null : action,
                          style: TextButton.styleFrom(
                            foregroundColor: context.ink.body,
                            textStyle: context.type.labelMedium,
                          ),
                          child: Text(label),
                        ),
                    ],
                  ),
                  const Gap(12),
                  Text(
                    'Not created by, affiliated with, or supported by Doist.',
                    textAlign: TextAlign.center,
                    style: context.type.labelSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
