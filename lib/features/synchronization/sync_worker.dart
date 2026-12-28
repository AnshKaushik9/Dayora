import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/failures.dart';
import '../auth/supabase_auth.dart';
import '../notes/account_store.dart';
import 'conflicts.dart';
import 'reconcile.dart';

export 'conflicts.dart';

typedef DayoraRpc = Future<Document> Function(String name, Document params);

class ScopedCloud {
  ScopedCloud(this.gateway, this.store) {
    _client = SupabaseClient(
      gateway.environment.origin.toString(),
      gateway.environment.key,
      accessToken: () async {
        final session = gateway.client.auth.currentSession;
        if (!store.active ||
            session == null ||
            session.user.id != store.owner ||
            session.isExpired) {
          throw StateError('Account authorization changed');
        }
        return session.accessToken;
      },
    );
  }
  final SupabaseAccountGateway gateway;
  final AccountStore store;
  late final SupabaseClient _client;

  Future<Document> rpc(String name, Document params) async {
    store.checkActive();
    final result = await _client
        .schema('dayora_api')
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 20));
    store.checkActive();
    return Map<String, Object?>.from(result as Map);
  }

  Future<void> close() => _client.dispose();
}

enum _Outcome { sent, incomplete, newEpoch }

enum _Overtaken { adopt, repeat, settle }

/// How far a decision about a conflict has come.
enum Resolution {
  /// The server has it.
  confirmed,

  /// It is stored here and the server does not know it yet.
  waiting,

  /// One of the versions has changed. Nothing was decided.
  changed,

  /// Both sides already agree.
  settled,
}

class SyncWorker {
  SyncWorker(this.store, this.rpc);

  final AccountStore store;
  final DayoraRpc rpc;
  Future<void>? _active;
  bool _again = false;
  String? status;

  /// Why the last run stopped early. The session is checked again then.
  Failure? failure;
  DateTime? lastSuccessfulSync;
  bool get synchronizing => _active != null;

  /// Someone asked for the current run. The regular ones pass unannounced.
  bool requested = false;
  String get _owner => store.owner;
  AccountDatabase get _db => store.db;

  /// Exchanges changes with the server. A forced run also sends changes that
  /// were waiting before another attempt. When a run is already busy, a forced
  /// one follows it and both callers wait for the end.
  Future<void> run({bool force = false}) {
    if (!store.active) return Future.value();
    requested = requested || force;
    if (_active case final active?) {
      _again = _again || force;
      return active;
    }
    return _active = _cycle(force);
  }

  Future<void> _cycle(bool force) async {
    store.changed();
    try {
      var restarts = 0;
      while (true) {
        force = force || _again;
        _again = false;
        final outcome = await _exchange(force);
        // The server started a new epoch. Unsent changes simply use it.
        if (outcome == _Outcome.newEpoch && restarts++ < 3) continue;
        failure = null;
        status = outcome == _Outcome.sent ? null : 'Some changes could not be sent. They are saved here and Dayora will try again.';
        if (outcome == _Outcome.sent) lastSuccessfulSync = DateTime.now();
        if (!_again || !store.active) break;
        force = true;
      }
    } catch (error) {
      _failed(error);
    } finally {
      _again = false;
      _active = null;
      requested = false;
      store.changed();
    }
  }

  void _failed(Object error) {
    if (store.active) {
      reportFailure('sync', error);
      failure = failureOf(error);
      status = switch (failure!) {
        _ when error is AuthNotice => error.message,
        Failure.offline || Failure.timeout => savedOfflineMessage,
        Failure.unavailable || Failure.limited => 'Saved on this device. Dayora’s server isn’t responding, so sync will try again.',
        _ => 'Saved on this device. Sync is paused and will try again.',
      };
    }
  }

  /// Carries out a decision about [shown].
  ///
  /// The cloud version is read again first. If it is not the one that was
  /// shown, nothing is decided and the caller shows the new comparison. Without
  /// a connection the decision is only recorded here. No regular run happens
  /// in between.
  Future<Resolution> resolve(
    SyncConflict shown,
    Keep choice, {
    Document values = const {},
  }) async {
    while (_active != null) {
      await _active;
    }
    store.checkActive();
    final done = Completer<void>();
    _active = done.future;
    requested = true;
    final Decision decision;
    var verified = false;
    try {
      try {
        await _catchUp();
        verified = true;
      } catch (error) {
        if (!store.active) rethrow;
        _failed(error);
      }
      decision = await store.decide(
        shown,
        choice,
        values: values,
        verified: verified,
      );
    } finally {
      _active = null;
      requested = false;
      done.complete();
      store.changed();
    }
    if (decision == Decision.changed) return Resolution.changed;
    if (verified) await run(force: true);
    if (!store.active) return Resolution.waiting;
    if (decision == Decision.settled) return Resolution.settled;
    final work = await store.syncWork();
    bool about(NoteKey key) =>
        key.path == shown.key.path || key.parent == shown.key.id;
    if (work.conflicts.any(
      (conflict) =>
          conflict.key.path == shown.key.path && conflict.clash == shown.clash,
    )) {
      return Resolution.changed;
    }
    final open =
        work.decided.any((conflict) => about(conflict.key)) ||
        work.resolving.any((edit) => about(edit.key)) ||
        status != null;
    return open ? Resolution.waiting : Resolution.confirmed;
  }

  Future<_Outcome> _exchange(bool force) async {
    final epoch = await _catchUp();
    if (force) {
      await _db.customStatement(
        'UPDATE outbox SET due=0 WHERE owner=? AND blocked=0',
        [_owner],
      );
    }
    return _push(epoch);
  }

  /// Reads everything the server has and looks at the refused changes again.
  /// Returns the epoch.
  Future<String> _catchUp() async {
    final info = await rpc('sync_state', {});
    _verify(info);
    final state = await _db
        .customSelect(
          'SELECT epoch,cursor FROM sync_state WHERE owner=?',
          variables: [Variable(_owner)],
        )
        .getSingle();
    final epoch = info['epoch']! as String;
    final cursor = state.read<String>('cursor');
    if (state.readNullable<String>('epoch') != epoch ||
        BigInt.parse(cursor) < BigInt.parse(info['floor']! as String)) {
      await _recover(info);
    } else if (!await _pull(epoch, cursor)) {
      await _recover(await rpc('sync_state', {}));
    }
    await _readUnknown();
    await store.reviewConflicts(verified: true);
    await _db.customStatement('UPDATE sync_state SET checked=? WHERE owner=?', [
      DateTime.now().millisecondsSinceEpoch,
      _owner,
    ]);
    final current = await _db
        .customSelect(
          'SELECT epoch FROM sync_state WHERE owner=?',
          variables: [Variable(_owner)],
        )
        .getSingle();
    return current.read<String>('epoch');
  }

  /// Reads the cloud version of refused changes that never had one here.
  Future<void> _readUnknown() async {
    for (final edit in await store.pending()) {
      if (edit.blocked && edit.expected != null) {
        final row = await _db
            .customSelect(
              'SELECT 1 FROM shadow WHERE owner=? AND kind=? AND id=? AND parent=?',
              variables: [
                for (final value in [
                  _owner,
                  edit.key.kind,
                  edit.key.id,
                  edit.key.parent,
                ])
                  Variable(value),
              ],
            )
            .get();
        if (row.isEmpty) await _look(edit);
      }
    }
  }

  void _verify(Document result, {String? epoch}) {
    store.checkActive();
    if (result['status'] != 'accepted' ||
        result['account_id'] != _owner ||
        (epoch != null && result['epoch'] != epoch)) {
      throw StateError('Unexpected synchronization scope');
    }
  }

  /// Sends every change that is ready. A change that fails or needs a decision
  /// holds back only those that depend on it.
  Future<_Outcome> _push(String epoch) async {
    final held = Held();
    final rounds = <String, int>{};
    var failed = false;
    var after = -1;
    while (true) {
      // Read again each time, since edits can be added or withdrawn meanwhile.
      final pending = await _next(after);
      if (pending == null) break;
      after = pending.order;
      if (pending.blocked || held.holds(pending)) {
        held.add(pending);
        continue;
      }
      if ((pending.row['due']! as int) >
          DateTime.now().millisecondsSinceEpoch) {
        held.add(pending);
        // An edit that never failed only waits for its Undo time.
        if (pending.row['attempts']! as int > 0) failed = true;
        continue;
      }
      try {
        final bound = pending.epoch ?? epoch;
        final claimed = await _db.customUpdate(
          'UPDATE outbox SET epoch=COALESCE(epoch,?) WHERE owner=? AND op=?',
          variables: [
            Variable(bound),
            Variable(_owner),
            Variable(pending.opId),
          ],
        );
        // A discarded draft may have withdrawn this edit since it was read.
        if (claimed == 0) continue;
        final result = await rpc('mutate', {
          'p_op_id': pending.opId,
          'p_epoch': bound,
          'p_command': pending.command,
          'p_id': pending.key.id.isEmpty ? null : pending.key.id,
          'p_parent': pending.key.parent.isEmpty ? null : pending.key.parent,
          'p_expected': pending.expected,
          'p_body': pending.body,
        });
        final outcome = result['status'] as String?;
        if (outcome == 'accepted') {
          await _ack(pending, result['version'] as String?);
        } else if (outcome == 'auth_required' || outcome == 'retryable') {
          throw StateError('Retry required');
        } else if (outcome == 'stale_epoch') {
          // The server has no receipt, so this edit was never applied.
          await _db.customStatement(
            'UPDATE outbox SET epoch=NULL WHERE owner=? AND op=?',
            [_owner, pending.opId],
          );
          return _Outcome.newEpoch;
        } else {
          final reason = result['reason'] as String? ?? outcome;
          final remote = await _look(pending);
          if (pending.command == 'label.create' &&
              reason == 'constraint' &&
              pending.row['attempts']! as int < 3 &&
              !await store.hasTwin(pending)) {
            // Another device was faster with this name. Its label comes with
            // the next exchange.
            await _later(pending);
            failed = true;
            held.add(pending);
            continue;
          }
          switch (_overtaken(pending, outcome, remote)) {
            case _Overtaken.adopt:
              await _adopt(pending, remote);
              continue;
            case _Overtaken.repeat:
              await _repeat(pending, remote!);
              after = pending.order - 1;
              continue;
            case _Overtaken.settle:
          }
          final round = rounds[pending.key.path] =
              (rounds[pending.key.path] ?? 0) + 1;
          await _db.transaction(
            () => store.block(pending, remote, reason ?? 'unrecognized'),
          );
          // Another device keeps changing the same record. Next time again.
          if (round > 5 || !await store.settle(pending)) held.add(pending);
        }
      } catch (error) {
        if (!store.active) rethrow;
        await _later(pending);
        // Without a connection or a session no other change can be sent.
        if (!_onlyThisEdit(error)) rethrow;
        failed = true;
        held.add(pending);
      }
    }
    return failed ? _Outcome.incomplete : _Outcome.sent;
  }

  /// Waits longer after every attempt that failed.
  Future<void> _later(PendingEdit edit) async {
    final attempts = (edit.row['attempts']! as int) + 1;
    final delay = Duration(seconds: 1 << attempts.clamp(1, 8));
    await _db.customStatement(
      'UPDATE outbox SET attempts=?, due=? WHERE owner=? AND op=?',
      [
        attempts,
        DateTime.now().add(delay).millisecondsSinceEpoch,
        _owner,
        edit.opId,
      ],
    );
  }

  Future<PendingEdit?> _next(int after) async {
    store.checkActive();
    final row = await _db
        .customSelect(
          'SELECT * FROM outbox WHERE owner=? AND seq>? ORDER BY seq LIMIT 1',
          variables: [Variable(_owner), Variable(after)],
        )
        .getSingleOrNull();
    store.checkActive();
    return row == null ? null : PendingEdit(row.data);
  }

  /// True when the server answered that it cannot process this one request.
  static bool _onlyThisEdit(Object error) {
    if (error is! PostgrestException) return false;
    final code = error.code ?? '';
    return !(code.startsWith('PGRST') ||
        code.startsWith('08') ||
        code.startsWith('53') ||
        code.startsWith('57') ||
        RegExp(r'^(401|403|429|5\d\d)$').hasMatch(code));
  }

  /// What becomes of an edit that the server refused, because another device
  /// was faster. Notes, labels and schedules are compared with the version the
  /// edit was made on.
  static _Overtaken _overtaken(
    PendingEdit op,
    String? outcome,
    Document? remote,
  ) {
    // The choice of the alarm device was made without knowing the newer one.
    if (op.command == 'assignment.save') return _Overtaken.adopt;
    if (remote == null) {
      // The reminder is gone, and what happened to it goes with it.
      return op.key.kind == 'occurrence' && outcome == 'rejected'
          ? _Overtaken.adopt
          : _Overtaken.settle;
    }
    // A device writes only its own registration.
    if (op.command == 'device.save' &&
        outcome == 'conflict' &&
        remote['version'] != op.expected) {
      return _Overtaken.repeat;
    }
    if (op.command == 'occurrence.save') {
      // Every device that shows a reminder or rings an alarm logs it. The most
      // telling state stays: completed, then what was delivered, then the rest.
      int weight(Object? state) => switch (state) {
        'completed' => 2,
        'delivered' || 'snoozed' || 'dismissed' => 1,
        _ => 0,
      };
      final ours = weight(op.body['state']), theirs = weight(remote['state']);
      // Taking back a completion that is no longer there needs nothing.
      if (op.body['reopen'] != true || theirs < 2) {
        if (ours <= theirs) return _Overtaken.adopt;
        if (remote['version'] != op.expected) return _Overtaken.repeat;
      }
    }
    return _Overtaken.settle;
  }

  /// Sends an edit again on top of the server copy that overtook it.
  Future<void> _repeat(PendingEdit op, Document remote) =>
      _db.transaction(() async {
        await store.put('shadow', op.key, remote);
        await _db.customStatement(
          // The server remembers the refused operation, so it needs a new id.
          'UPDATE outbox SET op=?,expected=?,epoch=NULL WHERE owner=? AND op=?',
          [const Uuid().v4(), remote['version'], _owner, op.opId],
        );
        store.checkActive();
      });

  /// Takes over the server copy that made an edit unnecessary.
  Future<void> _adopt(PendingEdit op, Document? remote) async {
    await _db.transaction(() async {
      await _ack(op, remote?['version'] as String?);
      if (remote != null) await store.put('shadow', op.key, remote);
      final more = (await store.pending()).any(
        (e) => e.key.path == op.key.path,
      );
      if (more) return;
      if (remote == null) {
        await store.deleteRecord(op.key);
      } else {
        await store.put('records', op.key, remote);
      }
    });
  }

  Future<Document?> _fetch(NoteKey key) async {
    final result = await rpc('get_entity', {
      'p_kind': key.kind,
      'p_id': key.id.isEmpty ? null : key.id,
      'p_parent': key.parent.isEmpty ? null : key.parent,
    });
    if (result['value'] case final Map<Object?, Object?> value) {
      return Map<String, Object?>.from(value);
    }
    // Only this answer means that there is no such record. Others say nothing
    // about it, for example that the session has ended.
    if (result['status'] == 'unavailable') return null;
    throw StateError('The server copy could not be read');
  }

  /// Reads the cloud version of a refused change and keeps it, with that of the
  /// note or label it belongs to.
  Future<Document?> _look(PendingEdit edit) async {
    final key = edit.key;
    Future<Document?> keep(NoteKey key, {required bool existed}) async {
      final remote = await _fetch(key);
      if (remote != null) {
        await store.put(
          'shadow',
          key,
          remote,
          retired: remote['retired'] == true,
        );
      } else if (existed) {
        await store.markGone(key);
      }
      return remote;
    }

    final remote = await keep(key, existed: edit.expected != null);
    if (key.kind == 'item' || key.kind == 'membership') {
      await keep(NoteKey('note', key.parent), existed: true);
    }
    if (key.kind == 'membership') {
      await keep(NoteKey('label', key.id), existed: true);
    }
    if (key.kind == 'occurrence') {
      // What happened to a deleted reminder is not kept.
      final schedule = await _fetch(NoteKey('schedule', key.parent));
      if (schedule == null || schedule['deleted'] == true) return null;
    }
    return remote;
  }

  Future<void> _ack(PendingEdit op, String? version) async {
    await _db.transaction(() async {
      store.checkActive();
      if (version != null) {
        final current = await store.read(op.key);
        if (current != null) {
          final saved = {...current, 'version': version};
          await store.put('records', op.key, saved);
          // Counts at once, also when the next choice follows before a pull.
          if (op.key.kind == 'assignment') {
            await store.put('shadow', op.key, saved);
          }
        }
        await _db.customStatement(
          '''
          UPDATE outbox SET expected=? WHERE owner=? AND kind=? AND id=? AND parent=?
          AND seq>? AND epoch IS NULL
        ''',
          [version, _owner, op.key.kind, op.key.id, op.key.parent, op.order],
        );
        // The next change was made on exactly this version.
        await _db.customStatement(
          '''
          UPDATE outbox SET base=? WHERE seq=(SELECT MIN(seq) FROM outbox
            WHERE owner=? AND kind=? AND id=? AND parent=? AND seq>?)
        ''',
          [
            jsonEncode({...op.draft, 'version': version}),
            _owner,
            op.key.kind,
            op.key.id,
            op.key.parent,
            op.order,
          ],
        );
      }
      await _db.customStatement('DELETE FROM outbox WHERE owner=? AND op=?', [
        _owner,
        op.opId,
      ]);
      // The answer can be older than what was read since, for example when the
      // first answer to this change was lost. Then the newer version counts.
      final copy = version == null ? null : await store.serverCopy(op.key);
      if (copy?['version'] case final String known
          when BigInt.parse(known) >= BigInt.parse(version!) &&
              !(await store.pending()).any((e) => e.key.path == op.key.path)) {
        await store.put('records', op.key, copy!);
      }
      store.checkActive();
    });
  }

  /// The notes in [records] that were deleted for good.
  ///
  /// The feed tells about every item of such a note, and a device that is behind
  /// can read that before it reads about the note. The items belong to the
  /// decision about the note when changes to it wait here.
  Future<Set<String>> _purged(Iterable<Map> records) async {
    final notes = <String, bool>{};
    final parents = <String>{};
    for (final record in records) {
      final key = NoteKey.wire(Map<String, Object?>.from(record['key'] as Map));
      final value = record['value'];
      if (value is! Map) continue;
      if (key.kind == 'note') notes[key.id] = value['retired'] == true;
      if (key.kind == 'item' && value['retired'] == true) {
        parents.add(key.parent);
      }
    }
    final waiting = {
      for (final edit in await store.pending())
        if (edit.key.kind == 'note') edit.key.id else edit.key.parent,
    };
    for (final note in parents.intersection(waiting)) {
      if (notes.containsKey(note)) continue;
      notes[note] = (await _fetch(NoteKey('note', note)))?['retired'] == true;
    }
    return {
      for (final MapEntry(:key, :value) in notes.entries)
        if (value) key,
    };
  }

  Future<bool> _pull(
    String epoch,
    String after, {
    String? upper,
    bool stage = false,
  }) async {
    while (store.active) {
      final page = await rpc('pull', {
        'p_account': _owner,
        'p_epoch': epoch,
        'p_after': after,
        'p_upper': ?upper,
      });
      if (page['status'] == 'snapshot_required') return false;
      _verify(page, epoch: epoch);
      final next = page['after']! as String;
      final bound = page['upper']! as String;
      if ((upper != null && upper != bound) ||
          BigInt.parse(next) > BigInt.parse(bound)) {
        throw StateError('Invalid change watermark');
      }
      final groups = page['groups']! as List;
      var expected = BigInt.parse(after);
      for (final group in groups) {
        expected += BigInt.one;
        if ((group as Map)['seq'] != expected.toString()) {
          throw StateError('Incomplete change group');
        }
      }
      if (next != expected.toString() ||
          (next == after && page['more'] == true)) {
        throw StateError('Invalid change cursor');
      }
      final batches = [
        for (final group in groups.cast<Map>())
          (group['records'] as List).cast<Map>(),
      ];
      final purged = stage
          ? const <String>{}
          : await _purged(batches.expand((records) => records));
      await _db.transaction(() async {
        store.checkActive();
        for (final records in batches) {
          await _apply(records, stage: stage, purged: purged);
        }
        if (!stage) {
          await _db.customStatement(
            'UPDATE sync_state SET cursor=? WHERE owner=?',
            [next, _owner],
          );
        }
        store.checkActive();
      });
      if (page['more'] != true) return true;
      after = next;
      upper = bound;
    }
    throw StateError('Account closed');
  }

  Future<void> _apply(
    List<Map> records, {
    required bool stage,
    required Set<String> purged,
  }) async {
    final table = stage ? 'staging' : 'shadow';
    final batch = [
      for (final record in records)
        if (record['value'] is Map)
          (
            NoteKey.wire(Map<String, Object?>.from(record['key'] as Map)),
            Map<String, Object?>.from(record['value'] as Map),
          ),
    ];
    final fences = <String, String>{};
    for (final (key, value) in batch) {
      if (key.kind == 'label' && value['retired'] == true) {
        fences[key.id] = value['version']! as String;
      }
      if (value.containsKey('account_id') && value['account_id'] != _owner) {
        throw StateError('Wrong projection owner');
      }
    }
    for (final (key, value) in batch) {
      if (key.kind == 'label_memberships_retired' &&
          (fences[key.id] != value['version'] ||
              value['scope'] != 'label_memberships')) {
        throw StateError('Invalid relationship retirement marker');
      }
    }
    // Parent and label projections precede child inserts in SQLite.
    for (final (key, value) in [
      ...batch.where(
        (x) => const {'note', 'label', 'schedule'}.contains(x.$1.kind),
      ),
      ...batch.where(
        (x) => !const {'note', 'label', 'schedule'}.contains(x.$1.kind),
      ),
    ]) {
      if (key.kind == 'label_memberships_retired') continue;
      final previous = await _db
          .customSelect(
            'SELECT version FROM $table WHERE owner=? AND kind=? AND id=? AND parent=?',
            variables: [
              Variable(_owner),
              Variable(key.kind),
              Variable(key.id),
              Variable(key.parent),
            ],
          )
          .getSingleOrNull();
      final version = value['version']! as String;
      final known = previous?.readNullable<String>('version');
      if (known != null && BigInt.parse(known) >= BigInt.parse(version)) {
        continue;
      }
      final retired = value['retired'] == true;
      if (key.kind == 'membership' &&
          value['linked'] == false &&
          fences.containsKey(key.id)) {
        continue;
      }
      await store.put(table, key, value, retired: retired);
      if (retired && (key.kind == 'note' || key.kind == 'label')) {
        final condition = key.kind == 'note'
            ? "(kind IN ('item','membership') AND parent=?)"
            : "(kind='membership' AND id=?)";
        await _db.customStatement(
          'DELETE FROM $table WHERE owner=? AND $condition',
          [_owner, key.id],
        );
      }
      if (stage) continue;
      final pending = (await store.pending())
          .where(
            (op) =>
                op.key.path == key.path ||
                (retired && key.kind == 'note' && op.key.parent == key.id) ||
                (retired &&
                    key.kind == 'label' &&
                    op.key.kind == 'membership' &&
                    op.key.id == key.id),
          )
          .toList();
      if (retired && pending.isNotEmpty) {
        // The version of this device stays until that is settled.
        for (final op in pending) {
          await store.block(op, null, 'terminal');
        }
      } else if (retired) {
        // The items of a purged note go with it, or stay with it.
        if (key.kind == 'item' && purged.contains(key.parent)) continue;
        await store.deleteRecord(key);
      } else if (pending.isEmpty) {
        await store.put('records', key, value);
      }
    }
  }

  Future<void> _recover(Document initial) async {
    _verify(initial);
    final epoch = initial['epoch']! as String;
    final start = initial['head']! as String;
    await _db.customStatement('DELETE FROM staging WHERE owner=?', [_owner]);
    for (final kind in [
      'profile',
      'preferences',
      'note',
      'label',
      'item',
      'membership',
      'schedule',
      'occurrence',
      'device',
      'assignment',
      'delivery_preferences',
    ]) {
      String? id, parent;
      while (true) {
        final page = await rpc('snapshot_page', {
          'p_account': _owner,
          'p_epoch': epoch,
          'p_start': start,
          'p_kind': kind,
          'p_after_id': ?id,
          'p_after_parent': ?parent,
        });
        _verify(page, epoch: epoch);
        if (page['kind'] != kind || page['start'] != start) {
          throw StateError('Unexpected snapshot page');
        }
        await _db.transaction(() async {
          for (final raw in page['records'] as List) {
            final value = Map<String, Object?>.from(raw as Map);
            if (value['account_id'] != _owner) {
              throw StateError('Wrong snapshot owner');
            }
            final key = switch (kind) {
              'note' => NoteKey(kind, value['note_id']! as String),
              'item' => NoteKey(
                kind,
                value['item_id']! as String,
                value['note_id']! as String,
              ),
              'label' => NoteKey(kind, value['label_id']! as String),
              'membership' => NoteKey(
                kind,
                value['label_id']! as String,
                value['note_id']! as String,
              ),
              'occurrence' => NoteKey(
                kind,
                value['id']! as String,
                value['parent']! as String,
              ),
              'schedule' ||
              'device' ||
              'assignment' ||
              'delivery_preferences' => NoteKey(kind, value['id']! as String),
              _ => NoteKey(kind, ''),
            };
            await store.put('staging', key, value);
          }
          store.checkActive();
        });
        if (page['more'] != true) break;
        final next = page['after_id']! as String;
        final nextParent = page['after_parent'] as String?;
        if (next == id && nextParent == parent) {
          throw StateError('Stalled snapshot cursor');
        }
        id = next;
        parent = nextParent;
      }
    }
    final finalState = await rpc('sync_state', {});
    _verify(finalState, epoch: epoch);
    final head = finalState['head']! as String;
    if (!await _pull(epoch, start, upper: head, stage: true)) {
      throw StateError('Snapshot fence expired');
    }
    await _publish(epoch, head);
  }

  /// Replaces everything by what was read. Records with waiting changes keep
  /// the version of this device. Whether those changes still fit is settled
  /// when they are sent, like any other change.
  Future<void> _publish(String epoch, String head) async {
    await _db.transaction(() async {
      store.checkActive();
      final pending = await store.pending();
      final staged = await _db
          .customSelect(
            '''
        SELECT * FROM staging WHERE owner=? ORDER BY CASE WHEN kind IN ('note','label','schedule') THEN 0 ELSE 1 END
      ''',
            variables: [Variable(_owner)],
          )
          .get();
      final local = {
        for (final row
            in await _db
                .customSelect(
                  'SELECT * FROM records WHERE owner=?',
                  variables: [Variable(_owner)],
                )
                .get())
          _rowKey(row).path: row,
      };
      await _db.customStatement('DELETE FROM records WHERE owner=?', [_owner]);
      await _db.customStatement('DELETE FROM shadow WHERE owner=?', [_owner]);
      final live = <String>{};
      for (final row in staged) {
        final key = _rowKey(row);
        final value = decodeDocument(row.read<String>('payload'));
        final retired = row.read<int>('retired') == 1;
        await store.put('shadow', key, value, retired: retired);
        if (retired) continue;
        live.add(key.path);
        await store.put('records', key, value);
      }

      Future<bool> keep(NoteKey key, {Document? draft}) async {
        final row = local[key.path];
        if (row == null && draft == null) return false;
        await store.put(
          'records',
          key,
          row == null ? draft! : decodeDocument(row.read<String>('payload')),
          retired: row?.read<int>('retired') == 1,
        );
        return true;
      }

      // The server no longer has these, but changes to them wait here.
      final missing = <String>{};
      Future<void> owned(NoteKey key) async {
        if (live.contains(key.path) || !missing.add(key.path)) return;
        final unsent = pending.any(
          (op) => op.key.path == key.path && op.expected == null,
        );
        if (!await keep(key)) return;
        if (!unsent) await store.markGone(key);
        if (key.kind != 'note') return;
        for (final row in local.values) {
          final part = _rowKey(row);
          if (part.parent != key.id || live.contains(part.path)) continue;
          if (part.kind == 'membership') await owned(NoteKey('label', part.id));
          if (part.kind != 'occurrence') await keep(part);
        }
      }

      for (final op in pending) {
        final key = op.key;
        final row = live.contains(key.path)
            ? await store.serverCopy(key)
            : null;
        if (key.kind == 'assignment' &&
            (op.blocked || row?['version'] != op.expected)) {
          // The server's newer choice of the alarm device stands.
          await _db.customStatement(
            'DELETE FROM conflicts WHERE owner=? AND op=?',
            [_owner, op.opId],
          );
          await _ack(op, null);
          continue;
        }
        if (key.kind == 'note' || key.kind == 'label') await owned(key);
        if (const {'item', 'membership'}.contains(key.kind)) {
          await owned(NoteKey('note', key.parent));
        }
        if (key.kind == 'membership') await owned(NoteKey('label', key.id));
        if (key.kind == 'occurrence') {
          await owned(NoteKey('schedule', key.parent));
        }
        if (row == null && op.expected != null) {
          if (await store.serverCopy(key) == null) await store.markGone(key);
          await store.block(op, null, 'terminal');
        }
        try {
          await keep(key, draft: op.draft);
        } on Object {
          await store.block(op, row, 'missing_relationship');
        }
      }
      await _db.customStatement(
        'UPDATE sync_state SET epoch=?,cursor=? WHERE owner=?',
        [epoch, head, _owner],
      );
      await _db.customStatement('DELETE FROM staging WHERE owner=?', [_owner]);
      store.checkActive();
    });
    store.changed();
  }

  NoteKey _rowKey(QueryRow row) => NoteKey(
    row.read<String>('kind'),
    row.read<String>('id'),
    row.read<String>('parent'),
  );
}
