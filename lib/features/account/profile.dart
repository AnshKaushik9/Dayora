import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/account_runtime.dart';
import '../../core/failures.dart';
import '../notes/account_store.dart';

/// Name of the signed-in account for every page that shows it.
@immutable
class AccountProfile {
  const AccountProfile(this.owner, this.name, {required this.known});

  /// No account is open, or its name was not read yet.
  static const none = AccountProfile(null, '', known: false);

  /// Account the name belongs to.
  final String? owner;
  final String name;

  /// False while the name can still arrive.
  final bool known;

  bool get missing => known && name.isEmpty;

  /// Heading of the profile header.
  String get label => name.isNotEmpty
      ? name
      : known
      ? 'Add your name'
      : 'Loading…';

  /// Null without a name.
  String? get initials => name.isEmpty
      ? null
      : name
            .split(RegExp(r'\s+'))
            .take(2)
            .map((part) => part.characters.first)
            .join()
            .toUpperCase();

  @override
  bool operator ==(Object other) =>
      other is AccountProfile &&
      other.owner == owner &&
      other.name == name &&
      other.known == known;
  @override
  int get hashCode => Object.hash(owner, name, known);
}

/// Follows the stored profile of the open account.
///
/// The name comes from the file of exactly that account. When the account
/// closes, the name is gone before another one can open.
class ProfileController extends Notifier<AccountProfile> {
  AccountRuntime? _runtime;
  AccountStore? _store;
  bool _reading = false;
  bool _stale = false;

  @override
  AccountProfile build() {
    final runtime = ref.watch(accountRuntimeProvider);
    _runtime = runtime;
    _store = runtime?.store;
    runtime?.addListener(_scope);
    _store?.addListener(_changed);
    ref.onDispose(() {
      runtime?.removeListener(_scope);
      _store?.removeListener(_changed);
      _store = null;
    });
    if (_store != null) scheduleMicrotask(_changed);
    return AccountProfile.none;
  }

  void _scope() {
    final next = _runtime?.store;
    if (identical(next, _store)) return;
    _store?.removeListener(_changed);
    _store = next;
    state = AccountProfile.none;
    next?.addListener(_changed);
    if (next != null) _changed();
  }

  Future<void> _changed() async {
    _stale = true;
    if (_reading) return;
    _reading = true;
    try {
      while (_stale) {
        _stale = false;
        final store = _store;
        if (store == null) break;
        final row = await store.read(const NoteKey('profile', ''));
        if (!ref.mounted) return;
        // The account was closed meanwhile. Its name is not shown any more.
        if (!identical(store, _store)) {
          _stale = _store != null;
          continue;
        }
        final runtime = _runtime!;
        final stored = (row?['display_name'] as String?)?.trim() ?? '';
        final name = stored.isNotEmpty
            ? stored
            : runtime.gateway?.registeredName(store.owner) ?? '';
        final sync = runtime.sync;
        // A new device gets the profile with its first synchronization.
        final coming =
            row == null &&
            sync != null &&
            sync.lastSuccessfulSync == null &&
            sync.failure == null &&
            runtime.session.access?.online == true;
        state = AccountProfile(store.owner, name, known: !coming);
      }
    } catch (error) {
      // Closing the account while it is read is not a failure.
      if (_store?.active ?? false) reportFailure('profile', error);
    } finally {
      _reading = false;
      if (_stale && ref.mounted) unawaited(_changed());
    }
  }
}

final profileProvider = NotifierProvider<ProfileController, AccountProfile>(
  ProfileController.new,
);

/// Problem with a display name, or null. The server allows 120 characters.
String? nameProblem(String value) {
  final name = value.trim();
  if (name.isEmpty) return 'Enter your name.';
  return name.runes.length > 120
      ? 'Use a name with up to 120 characters.'
      : null;
}

/// Saves the name of the open account. The change is kept on this device and
/// synchronized like every other one, so it also works offline.
Future<void> saveDisplayName(AccountStore store, String value) {
  final body = {'display_name': value.trim()};
  return store.edit(const NoteKey('profile', ''), 'profile.update', body, body);
}
