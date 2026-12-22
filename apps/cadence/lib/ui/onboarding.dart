import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'app_scope.dart';
import 'art.dart';
import 'kit.dart';
import 'shell.dart' show signInError;
import 'task_detail.dart' show openLink;
import 'theme.dart';

class Onboarding extends StatefulWidget {
  const Onboarding({super.key});
  @override
  State<Onboarding> createState() => _OnboardingState();
}

class _OnboardingState extends State<Onboarding> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final token = _token.text.trim();
    if (token.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.app.signIn(token);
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
                    'Your tasks stay in your own Todoist account. Sign in with '
                    'your API token.',
                    textAlign: TextAlign.center,
                    style: context.type.bodySmall,
                  ),
                  const Gap(24),
                  TextField(
                    controller: _token,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.go,
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) => _signIn(),
                    decoration: InputDecoration(
                      hintText: 'Todoist API token',
                      errorText: _error,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PlusAction(
                      'Where do I find it?',
                      icon: LucideIcons.externalLink,
                      onPressed: () => openLink(
                        context,
                        'https://app.todoist.com/app/settings/integrations/developer',
                      ),
                    ),
                  ),
                  const Gap(8),
                  BlockButton(
                    'Continue with Todoist',
                    busy: _busy,
                    onPressed: _token.text.trim().isEmpty ? null : _signIn,
                  ),
                  const Gap(12),
                  BlockButton(
                    'Explore with sample data',
                    outlined: true,
                    onPressed: _busy ? null : context.app.startDemo,
                  ),
                  const Gap(18),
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
