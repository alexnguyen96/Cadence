import 'package:flutter/material.dart';

import 'app_scope.dart';
import 'art.dart';
import 'kit.dart';
import 'shell.dart' show signInError, signInWithToken;
import 'theme.dart';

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
                    'Your tasks stay in your own Todoist account. You sign in '
                    'on Todoist’s own page.',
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
                    'Explore with sample data',
                    quiet: true,
                    onPressed: _busy ? null : context.app.startDemo,
                  ),
                  const Gap(6),
                  Center(
                    child: TextButton(
                      onPressed: _busy ? null : () => signInWithToken(context),
                      style: TextButton.styleFrom(
                        foregroundColor: context.ink.body,
                        textStyle: context.type.labelMedium,
                      ),
                      child: const Text('Use an API token instead'),
                    ),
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
