import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../podcasts/pocketcasts.dart';
import '../servers/api.dart';
import 'eink.dart';
import 'podcast_pages.dart' show openLink;
import 'theme.dart';
import 'widgets.dart';

/// Signing in to Pocket Casts, or the account that is.
class PocketCastsPage extends StatelessWidget {
  const PocketCastsPage({super.key, this.root = false});
  final bool root;

  @override
  Widget build(BuildContext context) {
    final pods = App.of(context).podcasts;
    return ListenableBuilder(
      listenable: pods,
      builder: (context, _) {
        if (!pods.pocketCasts.isSignedIn) return _SignIn(root: root);
        return SheetPage('Pocket Casts', root: root, [
          if (pods.problem != null) Problem(pods.problem!),
          Group(
            footer:
                'Shows, folders, Up Next, places, stars, history and settings '
                'for shows go both ways. Folders need Pocket Casts Plus to '
                'travel; here they work for everyone. Your playlists and '
                'bookmarks there stay as they are.',
            children: [
              GroupRow('Account', value: pods.account),
              GroupRow('Plan', value: pods.membership.label),
              GroupRow(
                'Sync Now',
                value: pods.step ?? (pods.refreshing ? 'Syncing…' : null),
                chevron: false,
                trailing: pods.refreshing
                    ? const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Spinner(),
                      )
                    : null,
                onTap: pods.refreshing ? null : () => pods.refresh(),
              ),
            ],
          ),
          Group(
            footer: 'Your shows stay on this device.',
            children: [
              GroupRow(
                'Sign Out',
                destructive: true,
                onTap: () async {
                  try {
                    await pods.signOut();
                  } catch (_) {
                    // It is signed out here either way.
                  }
                },
              ),
            ],
          ),
        ]);
      },
    );
  }
}

/// Something went wrong, in a sheet.
class Problem extends StatelessWidget {
  const Problem(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 0, 32, 18),
    child: Text(text, style: context.small.copyWith(color: red, height: 1.35)),
  );
}

class _SignIn extends StatefulWidget {
  const _SignIn({required this.root});
  final bool root;
  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _email = TextEditingController(), _password = TextEditingController();
  bool _busy = false, _new = false;
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    final pods = App.of(context).podcasts;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      _new
          ? await pods.register(_email.text, _password.text)
          : await pods.signIn(_email.text, _password.text);
    } on ServerException catch (e) {
      _problem = _new
          ? e.message
          : e.status == 401 || e.status == 400 || e.status == 403
          ? 'The email or the password is wrong. Accounts made with Google or '
                'Apple have no password; use the browser below.'
          : e.message;
    } catch (e) {
      _problem = 'Pocket Casts cannot be reached.';
    }
    _password.clear();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _forgot() async {
    final email = await ask(
      context,
      'Forgot Password',
      text: _email.text,
      hint: 'Email',
      action: 'Send',
    );
    if (email == null || email.isEmpty || !mounted) return;
    try {
      await PocketCasts.forgot(App.of(context).client, email);
      if (mounted) say(context, 'Pocket Casts sends you an email.');
    } catch (e) {
      if (mounted) say(context, '$e');
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => SheetPage(_new ? 'New Account' : 'Pocket Casts', root: widget.root, [
    Group(
      footer: _new
          ? 'The account is made at Pocket Casts, under their terms. Six '
                'letters or more for the password.'
          : 'The password goes to Pocket Casts and is not kept. Cadence is not '
                'made by Pocket Casts.',
      children: [
        AutofillGroup(
          child: Column(
            children: [
              Field(
                _email,
                'Email',
                type: TextInputType.emailAddress,
                fills: const [AutofillHints.username],
              ),
              Container(
                height: .5,
                margin: const EdgeInsets.only(left: 16),
                color: context.colors.hair,
              ),
              Field(
                _password,
                'Password',
                obscure: true,
                last: true,
                fills: [
                  _new ? AutofillHints.newPassword : AutofillHints.password,
                ],
                onSubmitted: (_) => _go(),
              ),
            ],
          ),
        ),
      ],
    ),
    if (_problem != null) Problem(_problem!),
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 26),
      child: PillButton(
        _new ? 'Create Account' : 'Sign In',
        wide: true,
        busy: _busy,
        onTap: _go,
      ),
    ),
    Group(
      children: [
        if (!_new)
          GroupRow(
            'Sign In with a Browser…',
            about: 'Also with Google or Apple',
            onTap: () => push(context, const _PairPage()),
          ),
        GroupRow(
          _new ? 'I Have an Account' : 'Create an Account',
          chevron: false,
          onTap: () => setState(() {
            _new = !_new;
            _problem = null;
          }),
        ),
        if (!_new) GroupRow('Forgot Password…', chevron: false, onTap: _forgot),
      ],
    ),
  ]);
}

/// Shows a code to type on Pocket Casts' own page, and waits for it.
class _PairPage extends StatefulWidget {
  const _PairPage();
  @override
  State<_PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<_PairPage> {
  Pairing? _pairing;
  String? _problem;
  Timer? _timer;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_start());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _timer?.cancel();
    setState(() => _problem = null);
    try {
      final p = await PocketCasts.pair(App.of(context).client);
      if (!mounted) return;
      setState(() => _pairing = p);
      _timer = Timer(p.wait, _look);
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  Future<void> _look() async {
    final p = _pairing!, app = App.of(context);
    if (DateTime.now().isAfter(p.expires)) {
      setState(() {
        _pairing = null;
        _problem = 'The code ran out.';
      });
      return;
    }
    try {
      final done = await PocketCasts.paired(app.client, p);
      if (done != null) {
        if (mounted) Navigator.pop(context);
        return await app.podcasts.signInWith(done);
      }
    } catch (_) {
      // The next look may get through.
    }
    if (mounted) _timer = Timer(p.wait, _look);
  }

  @override
  Widget build(BuildContext context) {
    final p = _pairing;
    return SheetPage('Sign In with a Browser', [
      if (_problem != null) ...[
        Problem(_problem!),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: PillButton('Get a New Code', wide: true, onTap: _start),
        ),
      ] else if (p == null)
        const Waiting()
      else ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 14, 32, 6),
          child: Text(
            'Sign in on Pocket Casts’ page, here or on any other device, and '
            'enter this code:',
            textAlign: TextAlign.center,
            style: context.body.copyWith(height: 1.4),
          ),
        ),
        Builder(
          builder: (context) => Tap(
            label: 'Copy the code ${p.code}',
            padding: const EdgeInsets.symmetric(vertical: 12),
            onTap: () {
              unawaited(Clipboard.setData(ClipboardData(text: p.code)));
              say(context, 'Copied');
            },
            child: Text(
              p.code,
              textAlign: TextAlign.center,
              style: context.headline.copyWith(fontSize: 38, letterSpacing: 3),
            ),
          ),
        ),
        Text(
          p.address.replaceFirst(RegExp('^https?://'), ''),
          textAlign: TextAlign.center,
          style: context.small.copyWith(color: context.colors.dim),
        ),
        const SizedBox(height: 22),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: PillButton(
            'Open the Page',
            wide: true,
            onTap: () => openLink(p.whole.isEmpty ? p.address : p.whole),
          ),
        ),
        const SizedBox(height: 22),
        const Spinner(),
        const SizedBox(height: 8),
        Text(
          'Waiting for you to finish there',
          textAlign: TextAlign.center,
          style: context.note,
        ),
      ],
    ]);
  }
}
