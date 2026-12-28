import 'package:material_ui/material_ui.dart';

import '../core/failures.dart';
import '../core/palette.dart';
import 'controls.dart';
import 'surface.dart';

/// Asks for one line of text and returns it, or null when dismissed.
///
/// The dialog owns its controller, so the field stays valid until the closing
/// animation has finished. [submit] may save the text first and returns a
/// message to show when that is not possible.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String action = 'Save',
  String? label,
  String initial = '',
  int? maxLength,
  bool password = false,
  bool readOnly = false,
  String? detail,
  ActionKind? kind,
  Future<String?> Function(String text)? submit,
}) => showDayDialog<String>(
  context,
  (_) => _TextPrompt(
    title,
    action,
    label,
    initial,
    maxLength,
    password,
    readOnly,
    detail,
    kind ?? (password ? ActionKind.destructive : ActionKind.primary),
    submit,
  ),
);

/// Asks before something happens. True once it was confirmed.
///
/// [kind] gives the confirming button its colour: red for what cannot be taken
/// back, the account red for account actions, the theme's own for the rest.
Future<bool> confirmAction(
  BuildContext context,
  String title,
  String detail,
  String action, {
  ActionKind kind = ActionKind.destructive,
}) async =>
    await showDayDialog<bool>(
      context,
      (dialog) => DayDialog(
        title: title,
        content: Text(detail),
        actions: [
          QuietButton('Cancel', () => Navigator.pop(dialog, false)),
          ActionButton(action, () => Navigator.pop(dialog, true), kind: kind),
        ],
      ),
    ) ??
    false;

/// Asks for the password until [submit] accepts it. True once it did.
///
/// The dialog stays open with the reason when it does not, and [failed] is said
/// when the reason is not known. With [google] there is no password to ask for:
/// the button opens the account chooser.
Future<bool> askPassword(
  BuildContext context, {
  bool google = false,
  required String action,
  required Future<void> Function(String password) submit,
  required String failed,
  String? detail,
  ActionKind kind = ActionKind.destructive,
}) async =>
    await askText(
      context,
      title: google ? 'Confirm it’s you' : 'Verify your password',
      label: google ? null : 'Password',
      action: action,
      password: true,
      kind: kind,
      detail:
          detail ??
          (google ? 'Choose your Google account again to continue.' : null),
      submit: (password) async {
        if (password.isEmpty && !google) return 'Enter your password.';
        try {
          await submit(password);
          return null;
        } catch (error) {
          reportFailure('password check', error);
          return explain(error, failed);
        }
      },
    ) !=
    null;

class _TextPrompt extends StatefulWidget {
  const _TextPrompt(
    this.title,
    this.action,
    this.label,
    this.initial,
    this.maxLength,
    this.password,
    this.readOnly,
    this.detail,
    this.kind,
    this.submit,
  );
  final String title, action, initial;
  final String? label, detail;
  final int? maxLength;
  final bool password, readOnly;
  final ActionKind kind;
  final Future<String?> Function(String)? submit;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _input = TextEditingController(text: widget.initial);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _close([String? value]) {
    // A dismissed dialog stays mounted while it fades. Popping again would
    // remove the page beneath it.
    if (mounted && ModalRoute.of(context)!.isCurrent) {
      Navigator.pop(context, value);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final text = _input.text;
    final submit = widget.submit;
    if (submit == null) return _close(text);
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await submit(text);
    if (!mounted) return;
    if (error == null) return _close(text);
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  void _edited(String _) {
    if (_error != null) setState(() => _error = null);
  }

  /// Null for a dialog that only asks for a confirmation.
  Widget? get _field => widget.password && widget.label == null
      ? _error == null
            ? null
            : Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: context.palette.error),
                ),
              )
      : widget.password
      ? DayField(
          widget.label!,
          controller: _input,
          kind: FieldKind.password,
          error: _error,
          enabled: !_busy,
          onChanged: _edited,
          onSubmitted: (_) => _submit(),
        )
      : TextField(
          controller: _input,
          autofocus: !widget.readOnly,
          readOnly: widget.readOnly,
          maxLength: widget.maxLength,
          onChanged: _edited,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: widget.label,
            errorText: _error,
            errorMaxLines: 5,
          ),
        );

  @override
  Widget build(BuildContext context) => PopScope(
    // What was sent cannot be taken back by closing the dialog.
    canPop: !_busy,
    child: _dialog(context),
  );

  Widget _dialog(BuildContext context) => DayDialog(
    title: widget.title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [if (widget.detail case final detail?) Text(detail), ?_field],
    ),
    actions: [
      QuietButton('Cancel', _busy ? null : _close),
      ActionButton(widget.action, _submit, loading: _busy, kind: widget.kind),
    ],
  );
}
