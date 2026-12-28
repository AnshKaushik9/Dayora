import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/failures.dart';
import '../features/auth/session.dart';
import '../features/auth/supabase_auth.dart';
import '../features/devices/sessions.dart';
import '../features/notes/account_store.dart';
import '../features/notes/note_images.dart';
import '../features/reminders/schedules.dart';
import '../features/synchronization/sync_worker.dart';

final accountRuntimeProvider = Provider<AccountRuntime?>((ref) => null);

class AccountRuntime extends ChangeNotifier {
  AccountRuntime(this.session, this.gateway, this.factory) {
    session.addListener(_sessionChanged);
  }

  final SessionController session;
  final SupabaseAccountGateway? gateway;
  SupabaseAccountGateway get _gateway =>
      gateway ?? (throw StateError('Cloud gateway unavailable'));
  String? get email => gateway?.email;

  /// False when only Google can confirm this account.
  bool get hasPassword => gateway?.hasPassword ?? true;

  /// What the profile says about Google. Null when this build doesn't offer it
  /// and the account doesn't use it.
  String? get googleState => gateway?.googleLinked ?? false
      ? 'Linked to this account'
      : gateway?.googleReady ?? false
      ? 'Not linked to this account'
      : null;

  /// Devices that are signed in. Null without a server.
  DeviceSessions? get sessions => _sessions;
  late final _sessions = switch (gateway) {
    final gateway? => DeviceSessions(gateway),
    _ => null,
  };
  final AccountDatabaseFactory factory;
  AccountStore? store;
  ScopedCloud? _cloud;
  SyncWorker? sync;
  Future<void> _switch = Future.value();
  Timer? _timer;
  String? _requested;
  bool? _online;
  bool _closing = false;
  bool _erasing = false;
  bool _checkingDeletion = false;

  /// The store is open, but its alarms are not connected yet.
  bool _connecting = false;
  String? storageError;

  /// Set while a verified release says that this version can no longer exchange
  /// changes with the server. Everything on this device goes on.
  bool Function() needsUpdate = () => false;
  static const updateFirst = AuthNotice(
    'Sync is paused until you update Dayora. Your changes are saved on this device.',
  );

  Future<void> start() async {
    if (gateway != null) await _resumeDeletion();
    await session.start();
    if (gateway != null && !session.signedIn) await Schedules.revoke();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (session.access?.online == false && !_erasing) {
        unawaited(session.refresh());
      }
      if (session.access?.online == true && !_erasing) unawaited(_exchange());
    });
  }

  /// One exchange with the server and what follows from its result.
  Future<void> _exchange({bool force = false}) async {
    final worker = sync;
    if (worker == null) return;
    // Said once. Asking the server again would not change it.
    if (needsUpdate() && worker.status == updateFirst.message) return;
    await worker.run(force: force);
    if (!identical(worker, sync)) return;
    if (worker.failure != null) {
      // Finds out whether only the connection is gone or the session ended.
      await session.refresh();
    } else {
      await _nameProfile(worker.store);
      if (identical(worker, sync)) unawaited(announceSession());
    }
  }

  /// The name given at registration becomes the name of the profile. It goes
  /// through the ordinary profile change, which the server checks.
  Future<void> _nameProfile(AccountStore target) async {
    if (_named == target.owner || sync?.lastSuccessfulSync == null) return;
    const key = NoteKey('profile', '');
    try {
      final profile = await target.read(key);
      // Without a stored profile there is no version to change yet.
      if (profile?['version'] == null) return;
      final current = (profile!['display_name'] as String?)?.trim() ?? '';
      final name = gateway?.registeredName(target.owner);
      _named = target.owner;
      if (current.isNotEmpty || name == null || name.runes.length > 120) return;
      final body = {'display_name': name};
      await target.edit(key, 'profile.update', body, body);
      unawaited(sync?.run());
    } catch (error) {
      if (target.active) reportFailure('profile name', error);
    }
  }

  String? _named;

  void _sessionChanged() {
    if (_closing || _erasing) return;
    _follow();
    final ended = session.closed;
    if (ended == null) return;
    session.closed = null;
    // After the account was closed and before it can be opened again.
    _switch = _switch.catchError((Object _) {}).then((_) => _discard(ended));
  }

  /// Removes the copy of an account whose sessions the server has ended, for
  /// example after a new password. It comes back with the next sign-in. A copy
  /// with changes that were not synchronized stays closed until then, and so do
  /// pictures, which exist on this device only.
  Future<void> _discard(String owner) async {
    try {
      final project = gateway?.environment.project ?? 'local-fixture';
      final copy = AccountStore(await factory.open(project, owner));
      // A device writes its own registration again by itself.
      final waiting = (await copy.pending()).any((e) => e.key.kind != 'device');
      await copy.closeScope();
      if (!waiting) await factory.forget(project, owner);
    } catch (error) {
      reportFailure('local copy', error);
    }
  }

  void _follow() {
    final id = session.signedIn ? session.access!.id : null;
    // Pages that name the connection follow it while they are open.
    final online = session.access?.online;
    final turned = online != _online;
    _online = online;
    if (id == _requested) {
      if (turned && id != null) notifyListeners();
      return;
    }
    _requested = id;
    final previous = store;
    store = null;
    sync = null;
    storageError = null;
    final cloud = _cloud;
    _cloud = null;
    // Fence it synchronously before awaiting disposal or opening another scope.
    final disarmed = gateway == null || previous == null && id != null
        ? Future<void>.value()
        : Schedules.revoke();
    final closed = previous?.closeScope();
    notifyListeners();
    _switch = _switch.catchError((Object _) {}).then((_) async {
      await disarmed;
      await closed;
      await cloud?.close();
      if (id == null || _requested != id || _closing || _erasing) return;
      try {
        final project = gateway?.environment.project ?? 'local-fixture';
        final db = await factory.open(project, id);
        final next = AccountStore(db);
        await Future.wait([
          _loadNotesLayout(next),
          _loadImages(next, project),
          _loadAppearance(next),
        ]);
        if (_requested != id || _closing || _erasing) {
          await next.closeScope();
          return;
        }
        _connecting = gateway != null;
        store = next;
        storageError = null;
        final configured = gateway;
        if (configured != null) {
          await Schedules(next).start();
          _connecting = false;
          if (!next.active || _requested != id) return;
          _cloud = ScopedCloud(configured, next);
          final cloud = _cloud!;
          sync = SyncWorker(
            next,
            (name, params) =>
                needsUpdate() ? throw updateFirst : cloud.rpc(name, params),
          );
        }
        notifyListeners();
        if (session.access?.online == true) {
          unawaited(_exchange());
          unawaited(announceSession());
        }
      } catch (error) {
        reportFailure('account storage', error);
        _connecting = false;
        storageError = 'Couldn’t open your workspace on this device. Your saved data is still there. Please try again.';
        notifyListeners();
      }
    });
  }

  /// Tells the server which device this session belongs to.
  Future<void> announceSession() async {
    final current = store;
    final device = current == null
        ? null
        : Schedules.instances[current]?.info['device'] as String?;
    await sessions?.announce(device);
  }

  /// True while an admitted account is still being opened. Until then there is
  /// no workspace to show.
  bool get opening =>
      session.signedIn &&
      (store == null || _connecting) &&
      storageError == null &&
      !_erasing;

  static Future<void> _loadAppearance(AccountStore target) async {
    final saved = await target.read(const NoteKey('preferences', ''));
    target.appearance = saved?['appearance'] as String?;
  }

  /// Pictures never stop an account from opening.
  Future<void> _loadImages(AccountStore target, String project) async {
    try {
      final folder = await factory.images(project, target.owner);
      if (folder == null) return;
      target.images = await NoteImages.open(folder);
      await target.sweepImages();
    } catch (_) {
      // Notes work without their pictures.
    }
  }

  static String _layoutKey(String owner) => 'notes-layout.$owner';
  static String _sortKey(String owner) => 'notes-sort.$owner';

  Future<void> _loadNotesLayout(AccountStore target) async {
    final storage = gateway?.storage;
    if (storage == null) return;
    final key = _layoutKey(target.owner);
    var writes = Future<void>.value();
    target.saveNotesGrid = (grid) => writes = writes
        .catchError((Object _) {})
        .then((_) => storage.setItem(key: key, value: grid ? 'grid' : 'list'));
    try {
      target.notesGrid = await storage.getItem(key: key) != 'list';
    } catch (_) {
      // The default layout is used when the choice cannot be read.
    }
    final sortKey = _sortKey(target.owner);
    target.saveNotesSort = (sort, order) {
      final value = jsonEncode({'sort': sort.name, 'order': order});
      return writes = writes
          .catchError((Object _) {})
          .then((_) => storage.setItem(key: sortKey, value: value));
    };
    try {
      final raw = await storage.getItem(key: sortKey);
      if (raw == null) return;
      final saved = decodeDocument(raw);
      target.notesOrder = List<String>.from(saved['order']! as List);
      target.notesSort = NoteSort.values.byName(saved['sort']! as String);
    } catch (_) {
      // The default order is used when the choice cannot be read.
    }
  }

  void retryStorage() {
    final account = session.access?.id;
    if (account == null || store != null) return;
    _requested = null;
    _sessionChanged();
  }

  /// [force] also sends changes that were waiting before a new attempt.
  Future<void> resume({bool force = false}) async {
    if (gateway != null) await _resumeDeletion();
    if (_erasing || _closing) return;
    // Alarms may have rung or been stopped while the app was away or offline.
    final current = store;
    if (current != null) Schedules.instances[current]?.refresh();
    await session.refresh();
    if (session.access?.online == true) {
      await _exchange(force: force);
      unawaited(announceSession());
    }
  }

  /// Checks everything a main page shows: the alarms on this device, the
  /// account and the server's changes. Every page then reads its data again.
  /// Returns a message when the server could not be reached.
  Future<String?> reload() async {
    final current = store;
    if (current == null) {
      retryStorage();
      return null;
    }
    await resume(force: true);
    if (!current.active) return null;
    current.changed();
    return session.access?.online == true
        ? sync?.status
        : 'You are offline. Changes sync when you reconnect.';
  }

  /// The listener above closes the account before the credentials are removed.
  /// Its data stays in the file of this account, which only the same account
  /// can open again.
  Future<void> logout({bool switching = false}) =>
      session.logout(switching: switching);

  /// Signs out one other device. The server asks for a recent sign-in.
  Future<SessionOutcome> endSession(String id) => sessions!.end(id);

  Future<void> confirmPassword(String password) async {
    final account = store?.owner;
    if (account == null) throw const SessionEnded(expiredMessage);
    await _gateway.reauthenticate(account, password);
    await announceSession();
  }

  Future<Document?> _deletionJournal() async {
    final raw = await _gateway.storage.getItem(key: 'pending-deletion');
    return raw == null ? null : decodeDocument(raw);
  }

  Future<void> deleteAccount(String password) async {
    final current = store;
    final address = email;
    if (_erasing ||
        current == null ||
        address == null ||
        session.access?.online != true) {
      throw const AuthNotice(
        'Connect to the internet to delete your account. Nothing was deleted.',
      );
    }
    if (await current.outstanding() != 0) {
      throw const AuthNotice(
        'Some changes haven’t synced yet. Sync them or resolve conflicts before deleting your account.',
      );
    }
    await _gateway.reauthenticate(current.owner, password);
    if (!current.active) throw const SessionEnded(expiredMessage);
    final entropy = Random.secure();
    final capability = base64UrlEncode(
      List.generate(32, (_) => entropy.nextInt(256)),
    ).replaceAll('=', '');
    final intent = <String, Object?>{
      'action': 'delete',
      'account': current.owner,
      'request': const Uuid().v4(),
      'capability': capability,
    };
    // Authorize local fencing only after the configured worker endpoint responds.
    const notReady = AuthNotice(
      'Account deletion isn’t available right now. Nothing was deleted. Please try again later.',
    );
    final Object? ready;
    try {
      final preflight = await _gateway.client.functions
          .invoke(
            'dayora-account-delete',
            body: {...intent, 'action': 'status'},
          )
          .timeout(const Duration(seconds: 10));
      ready = preflight.data;
    } catch (error) {
      reportFailure('deletion check', error);
      throw failureOf(error) == Failure.offline
          ? const AuthNotice(offlineMessage)
          : notReady;
    }
    if (ready is! Map || ready['status'] != 'unavailable') throw notReady;
    await _gateway.storage.setItem(
      key: 'pending-deletion',
      value: jsonEncode(intent),
    );
    await _fenceDeletion();
    final response = await _gateway.client.functions
        .invoke('dayora-account-delete', body: intent)
        .timeout(const Duration(seconds: 20));
    if (response.data is Map &&
        (response.data as Map)['status'] == 'completed') {
      await _completeDeletion(current.owner);
    } else {
      throw const AuthNotice(
        'Your deletion request is still being processed. Check its status again shortly.',
      );
    }
  }

  Future<void> _fenceDeletion() async {
    _erasing = true;
    final current = store;
    store = null;
    sync = null;
    _requested = null;
    notifyListeners();
    if (gateway != null) await Schedules.revoke();
    await current?.closeScope();
    await _cloud?.close();
    _cloud = null;
    await _gateway.storage.removeItem(key: 'eligibility');
  }

  Future<void> _resumeDeletion() async {
    if (_checkingDeletion) return;
    _checkingDeletion = true;
    try {
      final intent = await _deletionJournal();
      if (intent == null) return;
      if (!_erasing) await _fenceDeletion();
      final response = await _gateway.client.functions
          .invoke(
            'dayora-account-delete',
            body: {...intent, 'action': 'status'},
          )
          .timeout(const Duration(seconds: 10));
      if (response.data is Map &&
          (response.data as Map)['status'] == 'completed') {
        await _completeDeletion(intent['account']! as String);
      }
    } catch (_) {
      // Leave the explicit deletion intent fenced until the server confirms it.
    } finally {
      _checkingDeletion = false;
    }
  }

  Future<void> _completeDeletion(String owner) async {
    await factory.erase(_gateway.environment.project, owner);
    await _gateway.storage.removeItem(key: _layoutKey(owner));
    await _gateway.storage.removeItem(key: _sortKey(owner));
    await session.logout(notice: 'Your account and its data were deleted.');
    await _gateway.storage.removeItem(key: 'pending-deletion');
    _erasing = false;
    notifyListeners();
  }

  Future<void> checkDeletion() => _resumeDeletion();

  /// Without an address the account is confirmed with Google.
  Future<void> retryDeletion([String? address, String password = '']) async {
    final intent = await _deletionJournal();
    if (!_erasing || intent == null) {
      throw const AuthNotice('There is no deletion request to retry.');
    }
    final owner = intent['account']! as String;
    await _resumeDeletion();
    if (!_erasing) return;
    if (_checkingDeletion) {
      throw const AuthNotice('A deletion check is already in progress.');
    }
    _checkingDeletion = true;
    try {
      final auth = _gateway.client.auth;
      final result = address == null
          ? await _gateway.confirmGoogle()
          : await auth
                .signInWithPassword(email: address, password: password)
                .timeout(const Duration(seconds: 15));
      if (result.user?.id != owner) {
        await session.logout();
        throw const AuthNotice(
          'Use the original account to retry this request.',
        );
      }
      try {
        final response = await _gateway.client.functions
            .invoke('dayora-account-delete', body: intent)
            .timeout(const Duration(seconds: 20));
        if (response.data is Map &&
            (response.data as Map)['status'] == 'completed') {
          await _completeDeletion(owner);
        } else {
          throw const AuthNotice(
            'Your deletion request is still being processed. Check its status again shortly.',
          );
        }
      } on TimeoutException {
        throw const AuthNotice(
          'Couldn’t confirm that the request arrived. Check its status before you retry.',
        );
      }
    } finally {
      _checkingDeletion = false;
    }
  }

  bool get deleting => _erasing;

  @override
  void dispose() {
    _closing = true;
    _timer?.cancel();
    session.removeListener(_sessionChanged);
    unawaited(store?.closeScope());
    unawaited(_cloud?.close());
    unawaited(gateway?.dispose());
    super.dispose();
  }
}
