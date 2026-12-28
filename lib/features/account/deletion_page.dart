import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../core/failures.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';

class DeletionPage extends StatefulWidget {
  const DeletionPage(this.runtime, {super.key});
  final AccountRuntime runtime;

  @override
  State<DeletionPage> createState() => _DeletionPageState();
}

class _DeletionPageState extends State<DeletionPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _retrying = false;
  String? _message;

  Future<void> _run({required bool retry, bool google = false}) async {
    if (_busy) return;
    if (retry &&
        !google &&
        (_email.text.trim().isEmpty || _password.text.isEmpty)) {
      setState(
        () => _message =
            'Enter the email and password of the account you’re deleting.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _retrying = retry;
      _message = null;
    });
    try {
      if (google) {
        await widget.runtime.retryDeletion();
      } else if (retry) {
        await widget.runtime.retryDeletion(_email.text.trim(), _password.text);
      } else {
        await widget.runtime.checkDeletion();
      }
      if (mounted && widget.runtime.deleting) {
        setState(
          () => _message = 'Your deletion isn’t confirmed yet. Check again shortly, or retry with the same account.',
        );
      }
    } catch (error) {
      reportFailure('account deletion', error);
      if (mounted) {
        setState(
          () => _message = failureOf(error) == Failure.credentials
              ? explainAuth(error, AuthStep.signIn)
              : explain(
                  error,
                  'Couldn’t confirm the deletion. Please try again.',
                ),
        );
      }
    } finally {
      if (mounted) {
        _password.clear();
        setState(() => _busy = false);
      }
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: DayPage('Account deletion', [
      const Text(
        'You asked to delete your account. Your workspace stays locked until the deletion is confirmed.',
      ),
      ActionButton(
        'Check status',
        _busy ? null : () => _run(retry: false),
        loading: _busy && !_retrying,
      ),
      TextField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(labelText: 'Original account email'),
      ),
      DayField('Password', controller: _password, kind: FieldKind.password),
      ActionButton(
        'Confirm and retry deletion',
        _busy ? null : () => _run(retry: true),
        loading: _busy && _retrying,
        kind: ActionKind.destructive,
      ),
      if (!widget.runtime.hasPassword)
        ActionButton(
          'Confirm with Google',
          _busy ? null : () => _run(retry: true, google: true),
          kind: ActionKind.outlined,
        ),
      if (_message case final String message)
        Semantics(liveRegion: true, child: Text(message)),
    ], form: true),
  );
}
