import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/failures.dart';
import 'google_identity.dart' show SignInCancelled;

export '../../core/failures.dart' show AuthNotice, AuthStep;

enum SessionPhase { starting, signedOut, verify, recover, reset, ready }

class AccountAccess {
  const AccountAccess(this.id, {this.online = true});
  final String id;
  final bool online;
}

abstract interface class AuthGateway {
  Stream<void> get changes;
  bool get online;
  String? get email;
  bool get googleReady;
  Future<AccountAccess?> restore();
  Future<void> login(String email, String password);
  Future<void> register(String name, String email, String password);
  Future<void> resend(String email);
  Future<void> requestRecovery(String email);
  Future<void> verify(String email, String code, {required bool recovery});
  Future<bool> callback(Uri uri);

  /// Changes the password and ends every session. Returns the account.
  Future<String?> updatePassword(String password);
  Future<void> google();
  Future<void> logout();
  Future<String?> pendingRecoveryEmail();
}

class SessionController extends ChangeNotifier {
  SessionController(this.gateway);
  final AuthGateway? gateway;
  SessionPhase phase = SessionPhase.starting;
  SessionPhase? _flow;
  String email = '';
  String? message;
  String? error;

  /// Why the server ended the last session. Shown until something else is done
  /// on the authentication pages.
  String? ended;

  /// Account whose sessions the server has ended. Its copy on this device is
  /// removed unless it holds something that was not synchronized.
  String? closed;
  bool busy = false;

  /// What was asked for last. Its button shows the progress.
  AuthStep? step;

  /// Something was asked for and its answer is still on its way.
  bool get pending => busy && step != null;

  /// The end of the last account, while its credentials are being removed.
  /// True once they are gone.
  Future<bool>? _ending;
  int _generation = 0;
  StreamSubscription<void>? _events;
  AccountAccess? access;
  final _started = Completer<void>();

  /// Page for a signed-out user who does not ask for another one.
  String get entry => _entry;
  String _entry = _welcome;
  static const _welcome = '/auth/welcome';

  /// When another message may be requested.
  DateTime? resendAt;
  static const resendWait = Duration(seconds: 60);

  bool get signedIn => phase == SessionPhase.ready && access != null;

  Future<void> start() async {
    try {
      await _start();
    } finally {
      if (!_started.isCompleted) _started.complete();
    }
  }

  Future<void> _start() async {
    final auth = gateway;
    if (auth == null) {
      phase = SessionPhase.signedOut;
      notifyListeners();
      return;
    }
    _events = auth.changes.listen((_) {
      if (!busy && _flow == null) unawaited(refresh());
    });
    final recovery = await auth.pendingRecoveryEmail();
    if (recovery != null) {
      email = recovery;
      phase = SessionPhase.recover;
      _flow = SessionPhase.recover;
      notifyListeners();
      return;
    }
    await refresh();
    // Another check can overtake the first one, for example when the app comes
    // to the front. Until that one has answered, nobody is signed out: alarms
    // are only withdrawn once this is known.
    for (
      Future<void>? seen;
      phase == SessionPhase.starting && !identical(seen, _check);
    ) {
      await (seen = _check);
    }
  }

  Future<void>? _check;
  Future<void> refresh() => _check = _refresh();

  Future<void> _refresh() async {
    final auth = gateway;
    if (auth == null || _flow != null || busy) return;
    final generation = ++_generation;
    final captured = access;
    try {
      final next = await auth.restore();
      if (generation != _generation) return;
      access = next;
      phase = next == null ? SessionPhase.signedOut : SessionPhase.ready;
    } on SessionEnded catch (end) {
      if (generation != _generation) return;
      access = null;
      phase = SessionPhase.signedOut;
      ended = end.message;
      closed = end.account;
      _entry = '/auth/login';
    } catch (failure) {
      if (generation != _generation) return;
      reportFailure('session check', failure);
      access = captured;
      phase = captured == null ? SessionPhase.signedOut : SessionPhase.ready;
      if (captured == null) {
        error = explain(
          failure,
          'Couldn’t restore your sign-in. Please sign in again.',
        );
      }
    }
    notifyListeners();
  }

  /// Forgets the feedback of the page that is being left.
  void clear() {
    if (error == null && message == null && ended == null) return;
    error = message = ended = null;
    notifyListeners();
  }

  Future<void> login(String address, String password) =>
      _run(AuthStep.signIn, (auth) async {
        _flow = null;
        try {
          await auth.login(address, password);
        } catch (failure) {
          if (failureOf(failure) != Failure.unverified) rethrow;
          // The password was right, so this address belongs to the person.
          email = address;
          phase = _flow = SessionPhase.verify;
          message = 'Verify your email address to continue. Enter the code we sent, or request a new one.';
          return;
        }
        await _admit(auth);
      });

  Future<void> register(String name, String address, String password) =>
      _run(AuthStep.signUp, (auth) async {
        await auth.register(name, address, password);
        email = address;
        phase = _flow = SessionPhase.verify;
        _wait();
      });

  Future<void> resend() => _run(AuthStep.sendVerification, (auth) async {
    await auth.resend(email);
    _wait();
    message = 'If a new message can be sent, it will appear in your inbox.';
  });

  /// Works signed out and signed in. A signed-in account is closed once the
  /// message was sent, so the recovery never runs beside private data.
  Future<void> forgot(String address) =>
      _run(AuthStep.sendRecovery, (auth) async {
        await auth.requestRecovery(address);
        email = address;
        access = null;
        phase = _flow = SessionPhase.recover;
        _wait();
        message = 'If an account exists for this email, we’ve sent instructions to reset your password.';
      });

  void _wait() => resendAt = DateTime.now().add(resendWait);

  Future<void> confirm(String code, {required bool recovery}) =>
      _run(AuthStep.confirm, (auth) async {
        await auth.verify(email, code, recovery: recovery);
        if (recovery) {
          phase = _flow = SessionPhase.reset;
        } else {
          _flow = null;
          await _admit(auth);
        }
      });

  Future<void> completeCallback(Uri uri) async {
    // A link can start the app. What it interrupted has to be known first.
    if (phase == SessionPhase.starting && gateway != null) {
      await _started.future;
    }
    await _run(AuthStep.link, (auth) async {
      if (signedIn) {
        throw const AuthNotice(
          'You’re already signed in. Sign out first to use this link.',
        );
      }
      final previous = _flow;
      _flow = SessionPhase.recover;
      try {
        final recovery = await auth.callback(uri);
        if (recovery) {
          phase = _flow = SessionPhase.reset;
        } else {
          _flow = null;
          await _admit(auth);
        }
      } catch (_) {
        _flow = previous;
        rethrow;
      }
    });
  }

  Future<void> reset(String password) => _run(AuthStep.password, (auth) async {
    final String? account;
    try {
      account = await auth.updatePassword(password);
    } catch (failure) {
      // Without a valid proof only a new request helps.
      if (failure is! LinkExpired && failureOf(failure) != Failure.session) {
        rethrow;
      }
      await auth.logout();
      _signedOut('/auth/forgot');
      throw const LinkExpired();
    }
    _signedOut('/auth/login');
    message = passwordMessage;
    closed = account;
  });

  void _signedOut(String page) {
    _flow = null;
    access = null;
    phase = SessionPhase.signedOut;
    _entry = page;
  }

  Future<void> google() => _run(AuthStep.google, (auth) async {
    try {
      await auth.google();
    } on SignInCancelled {
      return;
    }
    _flow = null;
    await _admit(auth);
  });

  static const _kept =
      'Couldn’t remove your sign-in from this device. Please try again.';

  /// Closes the account at once, then removes its credentials. Never skipped,
  /// not even while another request is still busy.
  Future<void> logout({bool switching = false, String? notice}) async {
    email = '';
    await _leave(switching ? '/auth/login' : _welcome, notice);
  }

  /// Leaves a verification or recovery and keeps the typed address.
  Future<void> cancel() => _leave('/auth/login', null);

  Future<void> _leave(String page, String? notice) async {
    final generation = ++_generation;
    _signedOut(page);
    error = ended = null;
    message = notice;
    resendAt = null;
    step = null;
    busy = gateway != null;
    notifyListeners();
    final ending = gateway?.logout();
    _ending = ending?.then((_) => true, onError: (Object _) => false);
    try {
      await ending;
    } catch (failure) {
      reportFailure('sign out', failure);
      if (generation == _generation) {
        error = _kept;
      }
    } finally {
      if (generation == _generation) {
        _ending = null;
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _admit(AuthGateway auth) async {
    final generation = _generation;
    final next = await auth.restore();
    if (generation != _generation) return;
    if (next == null) {
      throw const AuthNotice(
        'Couldn’t open your account. Check your internet connection and try again.',
      );
    }
    access = next;
    phase = SessionPhase.ready;
    _entry = _welcome;
  }

  Future<void> _run(
    AuthStep next,
    Future<void> Function(AuthGateway) action,
  ) async {
    final auth = gateway;
    // Signing in right after signing out waits for the end of the old account.
    final ending = step == null ? _ending : null;
    if (busy && ending == null) return;
    if (auth == null) {
      error = 'Dayora authentication has not been configured for this build.';
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    busy = true;
    step = next;
    error = message = ended = null;
    notifyListeners();
    String? failed;
    try {
      if (ending != null) {
        final gone = await ending;
        if (generation != _generation) return;
        _ending = null;
        if (!gone) throw const AuthNotice(_kept);
      }
      await action(auth);
    } on AuthNotice catch (notice) {
      failed = notice.message;
    } catch (failure) {
      reportFailure(next.name, failure);
      if (failureOf(failure) == Failure.limited) _wait();
      failed = explainAuth(failure, next);
    }
    // Signing out meanwhile has already taken over the state.
    if (generation != _generation) return;
    error = failed;
    busy = false;
    notifyListeners();
  }

  @override
  void dispose() {
    // An answer that is still on its way is not wanted any more.
    ++_generation;
    unawaited(_events?.cancel());
    super.dispose();
  }
}

/// The server refuses the stored session for good.
class SessionEnded extends AuthNotice {
  const SessionEnded(super.message, {this.account});

  /// The account, when it was open or could still be opened on this device.
  final String? account;
}

/// A recovery that can only be continued with a new request.
class LinkExpired extends AuthNotice {
  const LinkExpired()
    : super('This reset link has expired. Request a new link to continue.');
}

final sessionProvider = Provider<SessionController>((ref) {
  final controller = SessionController(null);
  ref.onDispose(controller.dispose);
  unawaited(controller.start());
  return controller;
});
