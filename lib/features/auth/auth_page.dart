import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/brand.dart';
import '../../shared/controls.dart';
import '../../shared/legal_notice.dart';
import '../../shared/live.dart';
import '../../shared/surface.dart';
import '../account/profile.dart';
import 'auth_motion.dart';
import 'google_mark.dart';
import 'session.dart';

enum AuthView {
  splash,
  welcome,
  login,
  register,
  verify,
  forgot,
  recover,
  reset,
  setup,
  callback,
}

class AuthenticationPage extends ConsumerStatefulWidget {
  const AuthenticationPage(this.view, {this.callback, super.key});
  final AuthView view;
  final Uri? callback;

  @override
  ConsumerState<AuthenticationPage> createState() => _AuthenticationPageState();
}

class _AuthenticationPageState extends ConsumerState<AuthenticationPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _confirmationFocus = FocusNode();

  /// After the first attempt a corrected field loses its error while typing.
  bool _tried = false;

  @override
  void initState() {
    super.initState();
    if (widget.view == AuthView.login || widget.view == AuthView.forgot) {
      _email.text = ref.read(sessionProvider).email;
    }
    final callback = widget.callback;
    if (callback != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final session = ref.read(sessionProvider);
        await session.completeCallback(callback);
        if (!mounted) return;
        if (session.phase == SessionPhase.reset) {
          context.go('/auth/reset');
        } else if (session.phase == SessionPhase.recover) {
          // The recovery page offers a new link.
          context.go('/auth/recover');
        } else if (session.signedIn) {
          final refused = session.error;
          if (refused == null) {
            context.go('/auth/setup');
          } else {
            showNotice(ScaffoldMessenger.of(context), refused);
            session.clear();
            context.go('/home');
          }
        } else {
          context.go('/auth/login');
        }
      });
    }
  }

  @override
  void dispose() {
    for (final control in [_email, _password, _confirmation, _name, _code]) {
      control.dispose();
    }
    for (final focus in [_emailFocus, _passwordFocus, _confirmationFocus]) {
      focus.dispose();
    }
    super.dispose();
  }

  /// Something of this page is under way. After a sign-in this lasts until the
  /// workspace takes over.
  bool _pending(SessionController model) =>
      model.pending ||
      model.signedIn &&
          widget.view != AuthView.setup &&
          widget.view != AuthView.callback;

  Future<void> _back(SessionController model) async {
    if (_pending(model)) return;
    final view = widget.view;
    if (view == AuthView.verify ||
        view == AuthView.recover ||
        view == AuthView.reset) {
      // Ends this page by itself, and says so when something was left behind.
      return model.cancel();
    }
    _open(model, view == AuthView.login ? '/auth/welcome' : '/auth/login');
  }

  /// Feedback belongs to the page it was given on.
  void _open(SessionController model, String page) {
    model.clear();
    context.go(page);
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(sessionProvider);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final view = widget.view;
        final copy = switch (view) {
          AuthView.splash => ('', 'Make every day count.'),
          AuthView.welcome => (
            'Your day, organized.',
            'Keep your notes, reminders and daily routines together in one personal workspace.',
          ),
          AuthView.login => (
            'Welcome back',
            'Sign in to continue to your workspace.',
          ),
          AuthView.register => (
            'Create your account',
            'Start organizing your notes and reminders in one place.',
          ),
          AuthView.verify => (
            'Check your inbox',
            'We’ve sent a verification code to your email address.',
          ),
          AuthView.forgot => (
            'Forgot password?',
            'Enter your email address and we’ll send you a link to reset your password.',
          ),
          AuthView.recover => (
            'Check your inbox',
            'Enter your recovery code, or open the approved link on this device.',
          ),
          AuthView.reset => (
            'Create a new password',
            'Choose a password to secure your Dayora account.',
          ),
          AuthView.setup => (
            'Stay on track',
            'Enable reminders and alarms so Dayora can notify you when it’s time.',
          ),
          AuthView.callback => ('', 'Checking your sign-in link…'),
        };

        final fields = _fields(model, view);
        final landing = view == AuthView.welcome || view == AuthView.splash;
        final hasBack =
            !landing && view != AuthView.setup && view != AuthView.callback;
        final p = context.palette, t = Theme.of(context).textTheme;
        final splash = view == AuthView.splash,
            welcome = view == AuthView.welcome;
        // Every form keeps its way to another page at the bottom.
        final footer = hasBack;
        final pending = _pending(model);
        final content = <Widget>[
          if (welcome) ...[
            const WelcomeIllustration(),
            const SizedBox(height: 12),
          ],
          if (view == AuthView.verify || view == AuthView.recover) ...[
            SurfaceCard(
              fill: p.background,
              child: RowTile(
                icon: Icons.mail_outline,
                iconColor: p.action,
                title: model.email,
              ),
            ),
            const SizedBox(height: 16),
            const InfoBox(
              'Enter the code from your email. Check your spam folder if you don’t see it.',
              icon: Icons.schedule,
            ),
            const SizedBox(height: 16),
          ],
          // Why this page is shown. The answer to a button appears below it.
          if (view == AuthView.login)
            Room(switch ((model.ended, model.message)) {
              (final ended?, _) => _AuthNotice(ended, Tone.warning),
              (_, final message?) => _AuthNotice(message, Tone.success),
              _ => null,
            }),
          Column(
            spacing: welcome || view == AuthView.setup ? 12 : 16,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: footer ? fields.sublist(0, fields.length - 1) : fields,
          ),
        ];
        return PopScope(
          canPop: !hasBack,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && hasBack) _back(model);
          },
          child: splash
              ? Scaffold(
                  body: SafeArea(
                    child: Column(
                      children: [
                        const Spacer(),
                        const Center(
                          child: Hero(
                            tag: 'auth-brand',
                            child: AuthEntrance(
                              logo: true,
                              child: DayoraWordmark(width: 168),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        AuthEntrance(
                          child: Text(
                            copy.$2,
                            style: t.bodyLarge!.copyWith(color: p.muted),
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(
                          height: 60,
                          child: QuietProgress(size: 18),
                        ),
                      ],
                    ),
                  ),
                )
              : AuthSurface(
                  heading: copy.$1,
                  subtitle: copy.$2,
                  showBack: hasBack,
                  back: pending ? null : () => _back(model),
                  welcome: welcome,
                  returning: view == AuthView.login,
                  form: Form(
                    key: _form,
                    autovalidateMode: _tried
                        ? AutovalidateMode.onUserInteraction
                        : AutovalidateMode.disabled,
                    // Nothing turns grey while an answer is awaited. The page
                    // only stops listening, and the button shows the progress.
                    child: AbsorbPointer(
                      absorbing: pending,
                      child: AutofillGroup(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: footer || welcome
                              ? MainAxisAlignment.spaceBetween
                              : MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // The free space goes between this and the notice.
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: content,
                            ),
                            if (footer)
                              Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: 12,
                                  children: [fields.last, const LegalNotice()],
                                ),
                              )
                            else if (view != AuthView.setup &&
                                view != AuthView.callback)
                              const Padding(
                                padding: EdgeInsets.only(top: 16),
                                child: LegalNotice(),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }

  List<Widget> _fields(SessionController model, AuthView view) {
    final signUp = view == AuthView.register;
    final password = signUp || view == AuthView.login || view == AuthView.reset;
    final confirmation = signUp || view == AuthView.reset;
    final address = signUp || view == AuthView.login || view == AuthView.forgot;
    final code = view == AuthView.verify || view == AuthView.recover;
    final canSubmit = !_pending(model);
    bool under(AuthStep step) => !canSubmit && model.step == step;
    void submit() {
      if (_pending(model)) return;
      if (!(_form.currentState?.validate() ?? false)) {
        setState(() => _tried = true);
        return;
      }
      FocusManager.instance.primaryFocus?.unfocus();
      switch (view) {
        case AuthView.login:
          model.login(_email.text.trim(), _password.text);
        case AuthView.register:
          model.register(_name.text.trim(), _email.text.trim(), _password.text);
        case AuthView.forgot:
          model.forgot(_email.text.trim());
        case AuthView.verify:
        case AuthView.recover:
          model.confirm(_code.text.trim(), recovery: view == AuthView.recover);
        case AuthView.reset:
          model.reset(_password.text);
        default:
          break;
      }
    }

    final action = switch (view) {
      AuthView.login => ('Log in', AuthStep.signIn),
      AuthView.register => ('Create account', AuthStep.signUp),
      AuthView.forgot => ('Send reset instructions', AuthStep.sendRecovery),
      AuthView.verify => ('Verify email', AuthStep.confirm),
      AuthView.recover => ('Verify recovery code', AuthStep.confirm),
      AuthView.reset => ('Update password', AuthStep.password),
      _ => null,
    };
    // Below the button that was used, so the fields never move for it.
    final answer = Room(switch ((model.error, model.message)) {
      (final error?, _) => _AuthNotice(error, Tone.error, above: true),
      // A request that was sent is not a result yet.
      (_, final message?) when view != AuthView.login => _AuthNotice(
        message,
        Tone.info,
        above: true,
      ),
      _ => null,
    });

    return [
      if (view == AuthView.splash || view == AuthView.callback)
        const Center(child: Spinner(size: 24)),
      if (view == AuthView.welcome) ...[
        ActionButton(
          'Create account',
          () => _open(model, '/auth/register'),
          hero: true,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ActionButton(
              'Log in',
              () => _open(model, '/auth/login'),
              kind: ActionKind.outlined,
              hero: true,
            ),
            answer,
          ],
        ),
      ],
      if (signUp)
        _AuthField(
          'Full name',
          _name,
          enabled: canSubmit,
          hints: const [AutofillHints.name],
          next: _emailFocus,
          validator: (value) => nameProblem(value ?? ''),
        ),
      if (address)
        _AuthField(
          'Email address',
          _email,
          enabled: canSubmit,
          keyboard: TextInputType.emailAddress,
          hints: const [AutofillHints.email],
          focus: _emailFocus,
          next: password ? _passwordFocus : null,
          onSubmit: password ? null : submit,
          validator: (value) =>
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                  .hasMatch(value?.trim() ?? '')
              ? 'Enter a valid email address.'
              : null,
        ),
      if (password)
        _AuthField(
          view == AuthView.reset ? 'New password' : 'Password',
          _password,
          enabled: canSubmit,
          secret: true,
          focus: _passwordFocus,
          next: confirmation ? _confirmationFocus : null,
          guide: confirmation ? passwordGuide : null,
          below: view != AuthView.login
              ? null
              : Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      model.email = _email.text.trim();
                      _open(model, '/auth/forgot');
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    child: Text(
                      'Forgot password?',
                      style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                        color: context.palette.link,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
          hints: [
            confirmation ? AutofillHints.newPassword : AutofillHints.password,
          ],
          validator: (value) => confirmation
              ? passwordProblem(value ?? '')
              : ((value ?? '').isEmpty ? 'Enter your password.' : null),
          onSubmit: confirmation ? null : submit,
        ),
      if (confirmation)
        _AuthField(
          'Confirm password',
          _confirmation,
          enabled: canSubmit,
          secret: true,
          focus: _confirmationFocus,
          hints: const [AutofillHints.newPassword],
          validator: (value) => (value ?? '').isEmpty
              ? 'Enter the password again.'
              : value != _password.text
              ? 'Passwords do not match.'
              : null,
          onSubmit: submit,
        ),
      if (code)
        _AuthField(
          view == AuthView.verify ? 'Verification code' : 'Recovery code',
          _code,
          enabled: canSubmit,
          keyboard: TextInputType.number,
          hints: const [AutofillHints.oneTimeCode],
          validator: (value) =>
              !RegExp(r'^\d{6,10}$').hasMatch(value?.trim() ?? '')
              ? 'Enter the code from your email.'
              : null,
          onSubmit: submit,
        ),
      if (action != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ActionButton(
              action.$1,
              submit,
              loading: under(action.$2),
              hero: true,
            ),
            answer,
          ],
        ),
      if (view == AuthView.welcome || view == AuthView.login || signUp)
        LayoutBuilder(
          builder: (_, area) => Row(
            spacing: 12,
            children: [
              const Expanded(child: Divider()),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: area.maxWidth * .7),
                child: Text(
                  'or continue with',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium!
                      .copyWith(color: context.palette.muted, letterSpacing: 0),
                ),
              ),
              const Expanded(child: Divider()),
            ],
          ),
        ),
      if (view == AuthView.welcome || view == AuthView.login || signUp)
        if (model.gateway?.googleReady ?? false)
          ActionButton(
            'Continue with Google',
            () {
              FocusManager.instance.primaryFocus?.unfocus();
              model.google();
            },
            loading: under(AuthStep.google),
            leading: const GoogleMark(),
            kind: ActionKind.outlined,
            hero: true,
          )
        else
          const ActionButton(
            'Google Sign-In unavailable',
            null,
            kind: ActionKind.outlined,
            hero: true,
          ),
      if (view == AuthView.verify)
        _ResendButton(
          'Resend verification',
          model,
          model.resend,
          loading: under(AuthStep.sendVerification),
        ),
      if (view == AuthView.recover)
        _ResendButton(
          'Request new link',
          model,
          () => model.forgot(model.email),
          loading: under(AuthStep.sendRecovery),
        ),
      if (view == AuthView.setup) ...[
        const _PermissionSetup(),
        ActionButton('Continue', () => context.go('/home'), hero: true),
        ActionButton(
          'Set up later',
          () => context.go('/home'),
          kind: ActionKind.outlined,
          hero: true,
        ),
      ],

      if (view == AuthView.login || signUp)
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              signUp ? 'Already have an account?' : 'Don’t have an account?',
              style: Theme.of(context).textTheme.bodyMedium!
                  .copyWith(color: context.palette.muted),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: context.palette.link,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: () =>
                  _open(model, signUp ? '/auth/login' : '/auth/register'),
              child: Text(signUp ? 'Log in' : 'Create account'),
            ),
          ],
        )
      else if (view != AuthView.splash &&
          view != AuthView.welcome &&
          view != AuthView.setup &&
          view != AuthView.callback)
        ActionButton(
          'Back to log in',
          () => _back(model),
          kind: ActionKind.text,
        ),
    ];
  }
}

/// Problem with a new password, or null. Supabase Auth cannot store more than
/// 72 bytes. The password itself is never changed.
String? passwordProblem(String value) {
  if (value.isEmpty) return 'Enter a password.';
  if (value.runes.length < 12) return 'Use at least 12 characters.';
  return utf8.encode(value).length > 72
      ? 'Use a shorter password, up to 72 characters.'
      : null;
}

/// Advice while typing a new password. Only the length is required.
String passwordGuide(String value) {
  final missing = 12 - value.runes.length;
  if (value.isEmpty) return 'Use at least 12 characters.';
  if (missing > 0) {
    return '$missing more ${missing == 1 ? 'character' : 'characters'} needed.';
  }
  final kinds = [
    r'\p{Ll}',
    r'\p{Lu}',
    r'\p{N}',
    r'[^\p{L}\p{N}]',
  ].where((kind) => RegExp(kind, unicode: true).hasMatch(value)).length;
  return value.runes.toSet().length < 6 || kinds < 2
      ? 'Long enough. Mix words, numbers or symbols to make it stronger.'
      : 'Strong password.';
}

/// Asks for another message once the waiting time is over.
class _ResendButton extends StatefulWidget {
  const _ResendButton(
    this.label,
    this.model,
    this.send, {
    required this.loading,
  });
  final bool loading;
  final String label;
  final SessionController model;
  final VoidCallback send;

  @override
  State<_ResendButton> createState() => _ResendButtonState();
}

class _ResendButtonState extends State<_ResendButton> {
  Timer? _tick;

  int get _left {
    final at = widget.model.resendAt;
    if (at == null) return 0;
    final left = at.difference(DateTime.now()).inSeconds + 1;
    // A clock that was set back must not lock the button.
    return left.clamp(0, SessionController.resendWait.inSeconds);
  }

  void _follow() {
    if (_left > 0) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(_follow);
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(_ResendButton old) {
    super.didUpdateWidget(old);
    _follow();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    return ActionButton(
      left > 0 ? '${widget.label} in ${left}s' : widget.label,
      left > 0 ? null : widget.send,
      loading: widget.loading,
      kind: ActionKind.outlined,
      hero: true,
    );
  }
}

class _AuthNotice extends StatelessWidget {
  const _AuthNotice(this.text, this.tone, {this.above = false});
  final String text;
  final Tone tone;

  /// Keeps its distance from what is above it, not from what follows.
  final bool above;

  @override
  Widget build(BuildContext context) {
    final (fill, ink) = context.palette.tone(tone);
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: above
            ? const EdgeInsets.only(top: 16)
            : const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: fill, borderRadius: Space.control),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(
              switch (tone) {
                Tone.error => Icons.error_outline,
                Tone.success => Icons.check_circle_outline,
                _ => Icons.info_outline,
              },
              size: 20,
              color: ink,
            ),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodyMedium!
                    .copyWith(color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuthField extends StatefulWidget {
  const _AuthField(
    this.label,
    this.controller, {
    required this.enabled,
    this.secret = false,
    this.keyboard,
    this.hints,
    this.validator,
    this.onSubmit,
    this.guide,
    this.below,
    this.focus,
    this.next,
  });

  /// Advice for the current text.
  final String Function(String text)? guide;
  final Widget? below;

  /// [next] skips the button that shows the password.
  final FocusNode? focus, next;

  final String label;
  final TextEditingController controller;
  final bool enabled;
  final bool secret;
  final TextInputType? keyboard;
  final Iterable<String>? hints;
  final FormFieldValidator<String>? validator;
  final VoidCallback? onSubmit;

  @override
  State<_AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<_AuthField> {
  bool _hide = true;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme.bodyLarge!;
    final below = Theme.of(context).textTheme.labelMedium!
        .copyWith(letterSpacing: 0);
    final code = widget.keyboard == TextInputType.number;
    OutlineInputBorder edge(Color color, [double width = 1]) => _FieldBorder(
      borderRadius: Space.card,
      borderSide: BorderSide(color: color, width: width),
    );
    return Room(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: widget.controller,
            focusNode: widget.focus,
            onEditingComplete: widget.next?.requestFocus,
            validator: widget.validator,
            // Looks the same while an answer is awaited.
            readOnly: !widget.enabled,
            keyboardType: widget.keyboard,
            inputFormatters: code
                ? [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ]
                : null,
            // Room for the next field or the button above the keyboard.
            scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
            style: code
                ? text.copyWith(
                    letterSpacing: 5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )
                : text,
            autofillHints: widget.hints,
            obscureText: widget.secret && _hide,
            autocorrect: !widget.secret && widget.keyboard == null,
            enableSuggestions: !widget.secret,
            textInputAction: widget.onSubmit == null
                ? TextInputAction.next
                : TextInputAction.done,
            onFieldSubmitted: widget.onSubmit == null
                ? null
                : (_) => widget.onSubmit!(),
            decoration: InputDecoration(
              fillColor: p.background,
              // Stays readable, smaller, above what was typed.
              labelText: widget.label == 'Email address'
                  ? 'Email'
                  : widget.label,
              labelStyle: text.copyWith(color: p.muted, height: 16 / 15),
              floatingLabelStyle: text.copyWith(color: p.body, height: 16 / 15),
              // An error takes the place of the advice.
              helper: switch (widget.guide) {
                final guide? => ValueListenableBuilder(
                  valueListenable: widget.controller,
                  builder: (_, value, _) => Text(
                    guide(value.text),
                    style: below.copyWith(color: p.body),
                  ),
                ),
                _ => null,
              },
              errorStyle: below.copyWith(color: p.error),
              prefixIcon: Icon(
                widget.secret
                    ? Icons.lock_outline
                    : code
                    ? Icons.pin_outlined
                    : widget.label == 'Full name'
                    ? Icons.person_outline
                    : Icons.mail_outline,
                size: 20,
                color: p.body,
              ),
              contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8.75),
              border: edge(p.divider),
              enabledBorder: edge(p.divider),
              focusedBorder: edge(p.focus, 2),
              errorBorder: edge(p.error),
              focusedErrorBorder: edge(p.error, 2),
              suffixIcon: widget.secret
                  ? SymbolButton(
                      _hide
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      _hide ? 'Show password' : 'Hide password',
                      () => setState(() => _hide = !_hide),
                      size: 20,
                      color: context.palette.body,
                    )
                  : null,
            ),
          ),
          ?widget.below,
        ],
      ),
    );
  }
}

/// Rounded edge without a gap. The label stays inside the field.
class _FieldBorder extends OutlineInputBorder {
  const _FieldBorder({super.borderRadius, super.borderSide});

  static _FieldBorder _from(ShapeBorder? border) {
    border as OutlineInputBorder;
    return _FieldBorder(
      borderRadius: border.borderRadius,
      borderSide: border.borderSide,
    );
  }

  @override
  bool get isOutline => false;

  @override
  _FieldBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => _FieldBorder(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is OutlineInputBorder
      ? _from(super.lerpFrom(a, t))
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is OutlineInputBorder ? _from(super.lerpTo(b, t)) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) => super.paint(canvas, rect, textDirection: textDirection);
}

class _PermissionSetup extends StatefulWidget {
  const _PermissionSetup();

  @override
  State<_PermissionSetup> createState() => _PermissionSetupState();
}

class _PermissionSetupState extends State<_PermissionSetup>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('dayora/private_storage');
  Map<String, bool> permissions = {};
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final value = await _channel.invokeMapMethod<String, bool>(
        'onboardingPermissions',
      );
      if (mounted && value != null) setState(() => permissions = value);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Couldn’t read the permission status. You can check it in Android settings.',
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _open(String permission) async {
    try {
      final launched = await _channel.invokeMethod<bool>(
        'openOnboardingPermission',
        {'permission': permission},
      );
      if (launched != true && mounted) {
        setState(
          () => error = 'Couldn’t open this page. Open Android settings and choose Dayora.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Couldn’t open this page. Open Android settings and choose Dayora.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (permission, title, description, icon) in const [
          (
            'notifications',
            'Notifications',
            'For reminder alerts',
            Icons.notifications_none,
          ),
          (
            'exact',
            'Exact alarms',
            'For alarms that ring on time',
            Icons.alarm,
          ),
          (
            'fullscreen',
            'Full-screen alarms',
            'For alarm controls while locked',
            Icons.smartphone,
          ),
        ])
          SurfaceCard(
            radius: 20,
            fill: p.background,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    IconTile(icon, radius: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(title, style: t.titleMedium),
                                if (permissions[permission] == true)
                                  const Pill(
                                    'Enabled',
                                    tone: Tone.success,
                                    icon: Icons.check_circle,
                                  )
                                else
                                  Pill(
                                    permissions.containsKey(permission)
                                        ? 'Not enabled'
                                        : 'Unavailable',
                                    tone: Tone.neutral,
                                    icon: Icons.radio_button_unchecked,
                                    fill: p.surface,
                                    edge: p.divider,
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            description,
                            style: t.bodyMedium!.copyWith(color: p.body),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (permissions[permission] != true)
                  ActionButton(
                    'Enable ${title.toLowerCase()}',
                    () => _open(permission),
                    kind: ActionKind.tonal,
                  ),
              ],
            ),
          ),
        const InfoBox(
          'You can change these permissions any time in Settings. Some features may be limited without them.',
        ),
        if (error != null)
          Text(error!, style: t.bodyMedium!.copyWith(color: p.error)),
      ],
    );
  }
}
