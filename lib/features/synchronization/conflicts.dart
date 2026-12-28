import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../notes/account_store.dart';
import '../notes/note_actions.dart';
import '../reminders/schedules.dart';
import 'reconcile.dart';

/// Why a change needs a decision.
enum Clash {
  /// Both sides changed the same thing.
  edited,

  /// Changed here, moved to Deleted in the cloud.
  trashed,

  /// Changed here, deleted for good in the cloud.
  gone,

  /// Deleted here, changed in the cloud.
  deletedHere,

  /// Both sides moved the same items of a checklist.
  order,

  /// A new label has the name of another one in the cloud.
  sameName,

  /// The server does not accept the change.
  refused,
}

enum Keep { local, cloud, both, merge }

enum Decision {
  /// Stored. What the server needs to know is waiting in the outbox.
  done,

  /// One of the versions is not the one that was shown.
  changed,

  /// Nothing is left to decide.
  settled,
}

/// A record that needs a decision, with both of its versions.
class SyncConflict {
  SyncConflict._({
    required this.key,
    required this.clash,
    required this.edits,
    required this.parts,
    required this.compared,
    required this.local,
    required this.cloud,
    required this.note,
    this.twin,
    this.moved = const [],
    this.localOrder = const [],
    this.cloudOrder = const [],
    this.seen,
    this.needsUser = true,
  });

  final NoteKey key;
  final Clash clash;

  /// The waiting changes to the record, the refused one first.
  final List<PendingEdit> edits;

  /// Waiting changes to the items and labels of the note.
  final List<PendingEdit> parts;
  final Comparison compared;

  /// The working copy on this device, with every change made so far.
  final Document? local;

  /// The last version read from the server. Null when it never had one.
  final Document? cloud;

  /// The note this belongs to, or the note itself.
  final Document? note;

  /// The label in the cloud with the same name.
  final Document? twin;

  /// The items that both sides moved, and the list in both orders.
  final List<SyncConflict> moved;
  final List<String> localOrder, cloudOrder;

  /// What was shown when the cloud version was chosen without a connection.
  final String? seen;

  /// False when the next look at it settles it.
  final bool needsUser;

  bool get decided => seen != null;

  DateTime? get localTime => [
    for (final edit in [...edits, ...parts]) ?edit.made,
  ].fold(null, (last, at) => last == null || at.isAfter(last) ? at : last);
  DateTime? get cloudTime =>
      DateTime.tryParse('${(twin ?? cloud)?['updated_at']}');

  bool get _gone => compared.cloud == null;
  bool get _withParts => _gone || compared.cloud!['trashed'] == true;

  /// A name that is taken cannot be used by trying again.
  bool get canKeepLocal =>
      clash != Clash.refused ||
      key.kind != 'label' ||
      twin == null && cloud != null;
  bool get canKeepBoth => switch (key.kind) {
    'note' => clash == Clash.edited || clash == Clash.refused,
    'item' => clash == Clash.edited && compared.clashes.contains('content'),
    _ => false,
  };

  /// Text can be combined, several fields can be taken from both sides.
  bool get canMerge =>
      clash == Clash.edited &&
      const {'note', 'item', 'schedule'}.contains(key.kind) &&
      (compared.clashes.length > 1 ||
          compared.clashes.any(
            const {'title', 'body', 'content', 'message'}.contains,
          ));

  /// Identifies both versions. A decision counts only for the ones shown.
  late final String stamp = jsonEncode([
    for (final edit in [...edits, if (_withParts) ...parts]) edit.opId,
    for (final row in [cloud, twin])
      [row?['version'], row?['retired'], row?['deleted']],
    for (final item in moved) item.stamp,
  ]);
}

/// Everything the synchronization still has to do.
typedef SyncWork = ({
  List<SyncConflict> conflicts,

  /// Decisions that the server has not confirmed.
  List<SyncConflict> decided,
  List<PendingEdit> resolving,
  List<PendingEdit> waiting,
});

const _uuid = Uuid();

/// Refusals because of another version, not because of the change itself.
const _overtaken = {
  'conflict',
  'terminal',
  'recovery',
  'missing_relationship',
  'missing_parent',
  'unavailable',
};

/// Keeps the refused changes of an account until they are settled.
///
/// Four things stay apart: the working copy in `records`, the refused change
/// and the version it was based on in `outbox`, and the last version read from
/// the server in `shadow`. Nothing is dropped without a decision, unless both
/// sides are equal or the change has no effect any more.
extension Conflicts on AccountStore {
  Future<Document?> _row(String table, NoteKey key) async {
    final row = await db
        .customSelect(
          'SELECT payload, retired FROM $table WHERE owner=? AND kind=? AND id=? AND parent=?',
          variables: [
            for (final value in [owner, key.kind, key.id, key.parent])
              Variable(value),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return {
      ...decodeDocument(row.read<String>('payload')),
      if (row.read<int>('retired') == 1) 'retired': true,
    };
  }

  /// Notes that [key] is no longer on the server.
  Future<void> markGone(NoteKey key) =>
      put('shadow', key, const {'retired': true}, retired: true);

  /// Sets a refused change aside. It is not sent again until it is settled.
  Future<void> block(PendingEdit edit, Document? cloud, String reason) async {
    await db.customStatement(
      'UPDATE outbox SET blocked=1 WHERE owner=? AND op=?',
      [owner, edit.opId],
    );
    await db.customStatement(
      '''
      INSERT INTO conflicts(owner,op,local,remote,reason) VALUES(?,?,?,?,?)
      ON CONFLICT(op) DO NOTHING
    ''',
      [
        owner,
        edit.opId,
        edit.row['draft'],
        cloud == null ? null : jsonEncode(cloud),
        reason,
      ],
    );
  }

  Future<void> _drop(PendingEdit edit) async {
    for (final table in ['conflicts', 'outbox']) {
      await db.customStatement('DELETE FROM $table WHERE owner=? AND op=?', [
        owner,
        edit.opId,
      ]);
    }
  }

  Future<void> _queue(
    NoteKey key,
    Step step, {
    required Object? expected,
    required Document draft,
    Document? base,
    int? made,
    bool resolves = false,
  }) => db.customStatement(
    '''
    INSERT INTO outbox(owner,op,cmd,kind,id,parent,group_id,expected,body,draft,base,made,resolves)
    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
  ''',
    [
      owner,
      // The server remembers a refused operation, so it needs a new id.
      _uuid.v4(),
      step.$1,
      key.kind,
      key.id,
      key.parent,
      key.scope,
      expected,
      jsonEncode(step.$2),
      jsonEncode(draft),
      base == null ? null : jsonEncode(base),
      made ?? DateTime.now().millisecondsSinceEpoch,
      resolves ? 1 : 0,
    ],
  );

  /// The record a decision about [edit] is made for. That is the note or the
  /// label, when an item or a link cannot be changed because that one was
  /// deleted, or because the server did not accept it in the first place.
  Future<NoteKey> _subject(PendingEdit edit, List<PendingEdit> pending) async {
    final key = edit.key;
    for (final parent in [
      if (key.kind == 'item' || key.kind == 'membership')
        NoteKey('note', key.parent),
      if (key.kind == 'membership') NoteKey('label', key.id),
    ]) {
      final cloud = await _row('shadow', parent);
      if (cloud == null
          ? pending.any(
              (other) =>
                  other.blocked &&
                  other.expected == null &&
                  other.key.path == parent.path,
            )
          : cloud['retired'] == true || cloud['trashed_at'] != null) {
        return parent;
      }
    }
    return key;
  }

  static List<PendingEdit> _partsOf(NoteKey key, List<PendingEdit> pending) => [
    for (final edit in pending)
      if (key.kind == 'note' &&
              const {'item', 'membership'}.contains(edit.key.kind) &&
              edit.key.parent == key.id ||
          key.kind == 'label' &&
              edit.key.kind == 'membership' &&
              edit.key.id == key.id)
        edit,
  ];

  Future<SyncConflict> _examine(
    NoteKey key,
    List<PendingEdit> pending,
    Map<Object?, Document> found,
  ) async {
    final kind = key.kind;
    final edits = [
      for (final edit in pending)
        if (edit.key.path == key.path) edit,
    ];
    final parts = _partsOf(key, pending);
    final cloud = await _row('shadow', key);
    final byPart = <String, List<PendingEdit>>{};
    for (final edit in parts) {
      (byPart[edit.key.path] ??= []).add(edit);
    }
    final compared = Comparison(
      kind,
      edits,
      cloud,
      parts: byPart.values.any(
        (part) => Comparison(part.first.key.kind, part, null).matters,
      ),
    );
    // Earlier versions of the app replaced the working copy in some cases, so
    // the waiting changes are put on top once more.
    var local = await _row('records', key) ?? edits.lastOrNull?.draft;
    for (final edit in edits) {
      local = projected(local!, (edit.command, edit.body), edit.draft);
    }
    final refusal = edits.where((edit) => edit.blocked).firstOrNull;
    final reason = found[refusal?.opId]?['reason'];
    final created = cloud == null && edits.firstOrNull?.expected == null;
    var refused =
        refusal != null &&
        !_overtaken.contains(reason) &&
        (cloud == null || cloud['version'] == refusal.expected);

    Document? twin;
    if (kind == 'label' && refused) {
      twin = await _twinOf(key, local);
      // Renamed since. Nothing is known against the new name.
      if (twin == null && _nameKey(refusal.body) != _nameKey(local)) {
        refused = false;
      }
    }
    final sameLabel = twin != null && twin['name'] == local?['name'];
    final mine = compared.mine;
    final trashed = compared.cloud?['trashed'] == true;
    final clash = switch (kind) {
      _ when created => twin == null ? Clash.refused : Clash.sameName,
      _ when compared.cloud == null => Clash.gone,
      _ when mine['gone'] == true || mine['trashed'] == true && !trashed =>
        Clash.deletedHere,
      _ when trashed && compared.base?['trashed'] != true => Clash.trashed,
      _ when refused => Clash.refused,
      'item' when compared.clashes.difference(const {'position'}).isEmpty =>
        Clash.order,
      _ => Clash.edited,
    };
    final seen = {
      for (final edit in [
        ...edits,
        if (compared.cloud == null || trashed) ...parts,
      ])
        found[edit.opId]?['choice'] == 'cloud'
            ? found[edit.opId]!['seen'] as String?
            : null,
    };
    return SyncConflict._(
      key: key,
      clash: clash,
      edits: edits,
      parts: parts,
      compared: compared,
      local: local,
      cloud: cloud,
      twin: twin,
      note: switch (kind) {
        'note' => local,
        'item' ||
        'membership' => await _row('records', NoteKey('note', key.parent)),
        _ => null,
      },
      seen: seen.length == 1 ? seen.single : null,
      needsUser: created
          ? refused && !sameLabel
          : refused
          ? compared.verdict != Verdict.settled
          : compared.verdict == Verdict.ask,
    );
  }

  static String _nameKey(Document? label) =>
      '${label?['name'] ?? ''}'.trim().toLowerCase();

  /// The other label in the cloud that has the name of [label].
  Future<Document?> _twinOf(NoteKey key, Document? label) async {
    final rows = await db
        .customSelect(
          "SELECT payload FROM shadow WHERE owner=? AND kind='label' AND retired=0 AND id<>?",
          variables: [Variable(owner), Variable(key.id)],
        )
        .get();
    return [for (final row in rows) decodeDocument(row.read<String>('payload'))]
        .where((other) => _nameKey(other) == _nameKey(label))
        .firstOrNull;
  }

  Future<Map<Object?, Document>> _found() async => {
    for (final row in await conflicts()) row['op']: row,
  };

  /// Everything that needs a decision, one entry per record.
  Future<List<SyncConflict>> syncConflicts() => db.transaction(() async {
    final pending = await this.pending();
    if (!pending.any((edit) => edit.blocked)) return const [];
    final found = await _found();
    final seen = <String>{};
    final result = <SyncConflict>[];
    final moved = <String, List<SyncConflict>>{};
    for (final edit in pending.where((edit) => edit.blocked)) {
      final key = await _subject(edit, pending);
      if (!seen.add(key.path)) continue;
      final conflict = await _examine(key, pending, found);
      if (conflict.clash != Clash.order) {
        result.add(conflict);
      } else {
        (moved[key.parent] ??= []).add(conflict);
      }
    }
    for (final MapEntry(key: note, value: items) in moved.entries) {
      result.add(await _reordered(note, items));
    }
    return result;
  });

  /// One decision for all items of a list that were moved on both sides.
  Future<SyncConflict> _reordered(String note, List<SyncConflict> items) async {
    final cloud = {for (final item in items) item.key.id: item.cloud};
    List<String> names(List<Document> rows) => [
      for (final row in itemsByNote(rows)[note] ?? const <Document>[])
        '${row['content'] ?? ''}',
    ];
    final here = await list('item', parent: note);
    return SyncConflict._(
      key: NoteKey('note', note),
      clash: Clash.order,
      edits: [for (final item in items) ...item.edits],
      parts: const [],
      compared: Comparison('note', const [], const {}),
      local: null,
      cloud: null,
      note: await _row('records', NoteKey('note', note)),
      moved: items,
      localOrder: names(here),
      cloudOrder: names([
        for (final row in here)
          {...row, 'position': (cloud[row['item_id']] ?? row)['position']},
      ]),
      seen: items.every((item) => item.decided) ? items.first.seen : null,
      needsUser: items.any((item) => item.needsUser),
    );
  }

  Future<SyncWork> syncWork() async {
    final all = await syncConflicts();
    final waiting = <PendingEdit>[], resolving = <PendingEdit>[];
    final held = Held();
    for (final edit in await pending()) {
      if (edit.blocked || held.holds(edit)) {
        held.add(edit);
      } else {
        (edit.resolves ? resolving : waiting).add(edit);
      }
    }
    return (
      conflicts: all.where((conflict) => !conflict.decided).toList(),
      decided: all.where((conflict) => conflict.decided).toList(),
      resolving: resolving,
      waiting: waiting,
    );
  }

  /// Changes that can be sent, records that need a decision, and records whose
  /// decision the server has not confirmed.
  Future<({int waiting, int blocked, int resolving})> syncCounts() async {
    final work = await syncWork();
    return (
      waiting: work.waiting.length,
      blocked: work.conflicts.length,
      resolving:
          work.decided.length +
          {for (final edit in work.resolving) edit.key.path}.length,
    );
  }

  /// Looks at every refused change again. What needs nobody is settled.
  ///
  /// A choice made without a connection only takes effect right after the cloud
  /// was [verified], and if both versions still are the ones that were shown.
  Future<void> reviewConflicts({bool verified = false}) async {
    if (!(await pending()).any((edit) => edit.blocked)) return;
    await atomic(() async {
      for (final conflict in await syncConflicts()) {
        if (conflict.decided) {
          if (!verified) continue;
          if (conflict.stamp == conflict.seen) {
            await _apply(conflict, Keep.cloud);
            continue;
          }
          await _choose(conflict, null);
        }
        await _settle(conflict);
      }
    });
  }

  /// Settles the refused change [edit] if that needs nobody. True when nothing
  /// is left to ask.
  Future<bool> settle(PendingEdit edit) => atomic(() async {
    final waiting = await pending();
    final conflict = await _examine(
      await _subject(edit, waiting),
      waiting,
      await _found(),
    );
    if (await _settle(conflict)) return true;
    // Every change to a deleted note waits for the same decision.
    if (conflict._withParts) {
      for (final other in [...conflict.edits, ...conflict.parts]) {
        if (!other.blocked) await block(other, null, 'missing_parent');
      }
    }
    return false;
  });

  Future<bool> _settle(SyncConflict c) async {
    if (c.moved.isNotEmpty) {
      for (final item in c.moved) {
        if (!item.needsUser) await _settle(item);
      }
      return !c.needsUser;
    }
    if (c.needsUser) return false;
    if (c.cloud == null && c.edits.firstOrNull?.expected == null) {
      if (c.twin case final twin?) {
        await _join(c, twin);
      } else {
        await _createAgain(c);
      }
      return true;
    }
    if (c.compared.verdict == Verdict.merge) {
      await _send(c, c.compared.mine);
    } else {
      await _takeCloud(c);
    }
    return true;
  }

  /// Replaces the waiting changes by those that lead from the cloud version to
  /// it with [changes] on top.
  Future<void> _send(
    SyncConflict c,
    Document changes, {
    bool resolves = false,
  }) async {
    final cloud = c.cloud!;
    final steps = stepsFor(
      c.key.kind,
      c.compared.cloud!,
      changes,
      parts: c.parts.isNotEmpty,
      last: c.edits.lastOrNull,
    );
    for (final edit in c.edits) {
      await _drop(edit);
    }
    var row = cloud, first = true;
    Future<void> add(Step step) async {
      row = projected(row, step, c.local);
      await _queue(
        c.key,
        step,
        expected: cloud['version'],
        base: first ? cloud : null,
        draft: row,
        made: c.localTime?.millisecondsSinceEpoch,
        resolves: resolves,
      );
      first = false;
    }

    for (final step in steps.open) {
      await add(step);
    }
    final restored = steps.open.any((step) => step.$1 == 'note.restore');
    if (restored || changes['gone'] == true) {
      for (final part in c.parts) {
        await _drop(part);
        if (!restored) continue;
        await _queue(
          part.key,
          (part.command, part.body),
          expected: part.expected,
          base: part.base,
          draft: part.draft,
          made: part.made?.millisecondsSinceEpoch,
          resolves: resolves,
        );
      }
    }
    for (final step in steps.close) {
      await add(step);
    }
    await _deleteLast(c.key);
    await put('records', c.key, {
      ...row,
      if (!first) 'updated_at': ?c.local?['updated_at'],
    }, retired: changes['gone'] == true && c.key.kind != 'schedule');
  }

  /// The parts of a deleted note can no longer be changed, so a deletion that
  /// waits goes behind the change to [part].
  Future<void> _deleteLast(NoteKey part) async {
    if (part.kind != 'item' && part.kind != 'membership') return;
    var found = false;
    for (final edit in await pending()) {
      if (edit.key.kind != 'note' || edit.key.id != part.parent) continue;
      found = found || edit.command == 'note.trash';
      if (!found) continue;
      await db.customStatement(
        'UPDATE outbox SET seq=(SELECT MAX(seq)+1 FROM outbox) WHERE owner=? AND op=?',
        [owner, edit.opId],
      );
    }
  }

  /// Drops the changes made here and shows the cloud version.
  Future<void> _takeCloud(SyncConflict c) async {
    for (final edit in c.edits) {
      await _drop(edit);
    }
    if (c._gone) {
      for (final part in c.parts) {
        await _drop(part);
      }
      // A deleted reminder stays as a deleted record.
      if (c.cloud?['deleted'] == true) {
        await put('records', c.key, c.cloud!);
      } else {
        await deleteRecord(c.key);
      }
      return;
    }
    await put('records', c.key, c.cloud!);
    if (!c._withParts) return;
    for (final part in c.parts) {
      await _drop(part);
      final copy = await _row('shadow', part.key);
      if (copy == null || copy['retired'] == true) {
        await deleteRecord(part.key);
      } else {
        await put('records', part.key, copy);
      }
    }
  }

  Future<void> _createAgain(SyncConflict c) async {
    final first = c.edits.first;
    for (final edit in c.edits) {
      await _drop(edit);
    }
    final local = c.local!;
    await _queue(
      c.key,
      (first.command, {...first.body, ...c.compared.mine}),
      expected: null,
      draft: local,
    );
    await put('records', c.key, local);
    for (final part in c.parts) {
      await _drop(part);
      await _queue(
        part.key,
        (part.command, part.body),
        expected: part.expected,
        base: part.base,
        draft: part.draft,
      );
    }
  }

  /// Uses the label of the cloud on every note that has the new one here.
  Future<void> _join(SyncConflict c, Document twin) async {
    final target = twin['label_id']! as String;
    final notes = [
      for (final pair in await list('membership'))
        if (pair['label_id'] == c.key.id && pair['linked'] == true)
          pair['note_id']! as String,
    ];
    for (final edit in [...c.edits, ...c.parts]) {
      await _drop(edit);
    }
    await deleteRecord(c.key);
    for (final note in notes) {
      final pair = await read(NoteKey('membership', target, note));
      if (pair?['linked'] != true) await linkLabel(this, note, target, true);
    }
  }

  /// Saves the version of this device as a new record. An identity that was
  /// deleted for good is never used again.
  Future<String?> _saveAsNew(SyncConflict c) async {
    final local = c.local ?? const <String, Object?>{};
    final id = _uuid.v4();
    switch (c.key.kind) {
      case 'note':
        final items = {
          for (final row in await list('item', parent: c.key.id))
            '${row['item_id']}': row,
          for (final part in c.parts)
            if (part.key.kind == 'item' && !ends(part.command))
              part.key.id: part.draft,
        };
        for (final part in c.parts) {
          if (part.command == 'item.remove') items.remove(part.key.id);
        }
        return copyNote(
          this,
          {if (items.isNotEmpty) 'kind': 'checklist', ...local},
          items.values.toList(),
          [
            for (final pair in await list('membership', parent: c.key.id))
              if (pair['linked'] == true) '${pair['label_id']}',
          ],
          whole: true,
        );
      case 'item':
        final here = BigInt.tryParse('${local['position']}') ?? BigInt.zero;
        final values = {
          'content': local['content'] ?? '',
          'completed': local['completed'] == true,
          'position': '${here + BigInt.one}',
        };
        await edit(NoteKey('item', id, c.key.parent), 'item.create', values, {
          ...values,
          'item_id': id,
          'note_id': c.key.parent,
        });
        await _deleteLast(c.key);
      case 'label':
        final name = {'name': local['name']};
        await edit(NoteKey('label', id), 'label.create', name, {
          ...name,
          'label_id': id,
        });
        for (final pair in await list('membership')) {
          if (pair['label_id'] == c.key.id && pair['linked'] == true) {
            await linkLabel(this, '${pair['note_id']}', id, true);
          }
        }
      case 'schedule':
        await Schedules.save(this, {...local, 'id': id});
    }
    return null;
  }

  Future<void> _choose(SyncConflict c, String? seen) async {
    final items = c.moved.isEmpty ? [c] : c.moved;
    for (final item in items) {
      for (final edit in [...item.edits, if (item._withParts) ...item.parts]) {
        if (seen != null && !edit.blocked) {
          await block(edit, null, 'missing_parent');
        }
        await db.customStatement(
          'UPDATE conflicts SET choice=?, seen=? WHERE owner=? AND op=?',
          [seen == null ? null : 'cloud', seen, owner, edit.opId],
        );
      }
    }
  }

  /// Carries out a decision. Returns the copy of the note, if one was made.
  Future<String?> _apply(
    SyncConflict c,
    Keep choice, [
    Document values = const {},
  ]) async {
    if (c.moved.isNotEmpty) {
      for (final item in c.moved) {
        final changes = {...item.compared.mine};
        if (choice == Keep.cloud) changes.remove('position');
        await _send(item, changes, resolves: true);
      }
      return null;
    }
    switch (choice) {
      case Keep.cloud when c.clash == Clash.sameName:
        await _join(c, c.twin!);
      case Keep.cloud:
        await _takeCloud(c);
      case Keep.local when c.clash == Clash.sameName:
        final name = {'name': c.local!['name']};
        await _join(c, c.twin!);
        await edit(
          NoteKey('label', '${c.twin!['label_id']}'),
          'label.update',
          name,
          name,
        );
      case Keep.both:
      case Keep.local when c._gone:
        final copy = await _saveAsNew(c);
        await _takeCloud(c);
        return copy;
      case Keep.local || Keep.merge:
        await _send(c, {
          if (c.clash == Clash.trashed) 'trashed': false,
          ...c.compared.mine,
          ...values,
        }, resolves: true);
    }
    return null;
  }

  /// Records what the user decided about the versions in [shown].
  ///
  /// Everything happens in one transaction and only while both versions are
  /// still the ones that were shown, so a repeated tap changes nothing. Without
  /// a [verified] cloud version the changes made here are not given up: the
  /// choice is kept and takes effect with the next synchronization.
  Future<Decision> decide(
    SyncConflict shown,
    Keep choice, {
    Document values = const {},
    bool verified = true,
  }) async {
    String? copy;
    final decision = await atomic(() async {
      final now = (await syncConflicts())
          .where(
            (conflict) =>
                conflict.key.path == shown.key.path &&
                conflict.moved.isEmpty == shown.moved.isEmpty,
          )
          .firstOrNull;
      if (now == null) return Decision.settled;
      if (now.stamp != shown.stamp) return Decision.changed;
      final possible = switch (choice) {
        Keep.local => now.canKeepLocal,
        Keep.cloud => true,
        Keep.both => now.canKeepBoth,
        Keep.merge => now.canMerge,
      };
      if (!possible) return Decision.changed;
      if (choice == Keep.cloud && !verified) {
        await _choose(now, now.stamp);
      } else {
        copy = await _apply(now, choice, values);
      }
      checkActive();
      return Decision.done;
    });
    if (images case final images? when copy != null) {
      await images.add(copy!, images.of(shown.key.id));
      changed();
    }
    return decision;
  }

  /// Takes back a choice that has not taken effect.
  Future<void> reconsider(SyncConflict shown) =>
      atomic(() => _choose(shown, null));

  /// When everything on the server was read last.
  Future<DateTime?> checkedAt() async {
    final row = await db
        .customSelect(
          'SELECT checked FROM sync_state WHERE owner=?',
          variables: [Variable(owner)],
        )
        .getSingle();
    return switch (row.readNullable<int>('checked')) {
      final at? => DateTime.fromMillisecondsSinceEpoch(at),
      _ => null,
    };
  }

  /// Whether the cloud's label with the name of the new one is known here.
  Future<bool> hasTwin(PendingEdit edit) async =>
      await _twinOf(edit.key, await read(edit.key)) != null;

  Future<SyncConflict?> _conflictOf(String op) async => (await syncConflicts())
      .where((c) => [...c.edits, ...c.parts].any((edit) => edit.opId == op))
      .firstOrNull;

  /// Gives up the refused change [op] for the last known cloud version.
  Future<void> discardConflict(String op) async {
    final conflict = await _conflictOf(op);
    if (conflict != null) await decide(conflict, Keep.cloud);
  }
}
