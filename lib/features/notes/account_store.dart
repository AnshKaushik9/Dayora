import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import 'note_images.dart';

typedef Document = Map<String, Object?>;

class NoteKey {
  const NoteKey(this.kind, this.id, [this.parent = '']);

  factory NoteKey.wire(Map<String, Object?> value) => NoteKey(
    value['kind']! as String,
    value['id'] as String? ?? '',
    value['parent'] as String? ?? '',
  );

  final String kind, id, parent;
  String get path => '$kind/$id/$parent';

  String get scope => switch (kind) {
    'item' || 'membership' || 'occurrence' => parent,
    'profile' || 'preferences' => kind,
    _ => id,
  };
}

class PendingEdit {
  PendingEdit(this.row);
  final Map<String, Object?> row;

  int get order => row['seq']! as int;
  String get opId => row['op']! as String;
  String get command => row['cmd']! as String;
  String get group => row['group_id']! as String;
  NoteKey get key => NoteKey(
    row['kind']! as String,
    row['id']! as String,
    row['parent']! as String,
  );
  String? get expected => row['expected'] as String?;
  String? get epoch => row['epoch'] as String?;
  Document get body => decodeDocument(row['body']! as String);
  Document get draft => decodeDocument(row['draft']! as String);
  bool get blocked => row['blocked'] == 1;

  /// Carries out a decision about a conflict.
  bool get resolves => row['resolves'] == 1;

  /// The cloud version this change was made on. Null when it is not known, or
  /// when an earlier change to the same record still waits.
  Document? get base => switch (row['base']) {
    final String raw => decodeDocument(raw),
    _ => null,
  };
  DateTime? get made => switch (row['made']) {
    final int at => DateTime.fromMillisecondsSinceEpoch(at),
    _ => null,
  };
}

final _unseen = RegExp(
  r'[\s\u0000-\u001F\u00AD\u180E\u200B-\u200F\u2060-\u206F\uFEFF]',
);

/// True when [text] holds something other than spaces, line breaks and
/// invisible characters.
bool hasContent(String text) => text.replaceAll(_unseen, '').isNotEmpty;

Document decodeDocument(String raw) =>
    Map<String, Object?>.from(jsonDecode(raw) as Map);

class AccountDatabase extends GeneratedDatabase {
  AccountDatabase(super.executor, this.owner);

  final String owner;
  Future<void> _createRecords() async {
    await customStatement('''
        CREATE TABLE records (
          owner TEXT NOT NULL REFERENCES owner(id),
          kind TEXT NOT NULL CHECK(kind IN ('profile','preferences','note','item','label','membership','schedule','occurrence','device','assignment','delivery_preferences')),
          id TEXT NOT NULL, parent TEXT NOT NULL, payload TEXT NOT NULL,
          version TEXT, retired INTEGER NOT NULL DEFAULT 0 CHECK(retired IN (0,1)),
          note_kind TEXT GENERATED ALWAYS AS (CASE WHEN kind IN ('item','membership') THEN 'note' END),
          note_id TEXT GENERATED ALWAYS AS (CASE WHEN kind IN ('item','membership') THEN parent END),
          label_kind TEXT GENERATED ALWAYS AS (CASE WHEN kind='membership' THEN 'label' END),
          label_id TEXT GENERATED ALWAYS AS (CASE WHEN kind='membership' THEN id END),
          schedule_kind TEXT GENERATED ALWAYS AS (CASE WHEN kind='occurrence' THEN 'schedule' END),
          schedule_id TEXT GENERATED ALWAYS AS (CASE WHEN kind='occurrence' THEN parent END),
          dependency_parent TEXT GENERATED ALWAYS AS (''),
          PRIMARY KEY (owner,kind,id,parent),
          FOREIGN KEY (owner,schedule_kind,schedule_id,dependency_parent)
            REFERENCES records(owner,kind,id,parent) ON DELETE CASCADE,
          FOREIGN KEY (owner,note_kind,note_id,dependency_parent)
            REFERENCES records(owner,kind,id,parent) ON DELETE CASCADE,
          FOREIGN KEY (owner,label_kind,label_id,dependency_parent)
            REFERENCES records(owner,kind,id,parent) ON DELETE CASCADE
        )
      ''');
    await customStatement(
      'CREATE INDEX records_parent ON records(owner,kind,parent)',
    );
    await customStatement('''
        CREATE TABLE native_delivery (
          owner TEXT NOT NULL REFERENCES owner(id),
          schedule TEXT NOT NULL, occurrence TEXT,
          generation INTEGER NOT NULL CHECK(generation > 0),
          status TEXT NOT NULL, target INTEGER,
          PRIMARY KEY(owner,schedule)
        )
      ''');
  }

  @override
  int get schemaVersion => 3;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE owner (id TEXT PRIMARY KEY NOT NULL)',
      );
      await customStatement('INSERT INTO owner VALUES (?)', [owner]);
      await _createRecords();
      await customStatement('''
        CREATE TABLE outbox (
          seq INTEGER PRIMARY KEY AUTOINCREMENT, owner TEXT NOT NULL REFERENCES owner(id),
          op TEXT NOT NULL UNIQUE, cmd TEXT NOT NULL, kind TEXT NOT NULL,
          id TEXT NOT NULL, parent TEXT NOT NULL, group_id TEXT NOT NULL,
          expected TEXT, epoch TEXT, body TEXT NOT NULL, draft TEXT NOT NULL,
          attempts INTEGER NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0,
          blocked INTEGER NOT NULL DEFAULT 0,
          base TEXT, made INTEGER, resolves INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await customStatement(
        'CREATE INDEX outbox_group ON outbox(owner,group_id,seq)',
      );
      await customStatement('''
        CREATE TABLE conflicts (
          owner TEXT NOT NULL REFERENCES owner(id), op TEXT PRIMARY KEY NOT NULL,
          local TEXT NOT NULL, remote TEXT, reason TEXT NOT NULL,
          choice TEXT, seen TEXT
        )
      ''');
      for (final table in ['shadow', 'staging']) {
        await customStatement('''
          CREATE TABLE $table (
            owner TEXT NOT NULL REFERENCES owner(id), kind TEXT NOT NULL, id TEXT NOT NULL,
            parent TEXT NOT NULL, payload TEXT NOT NULL, version TEXT, retired INTEGER NOT NULL,
            PRIMARY KEY (owner,kind,id,parent)
          )
        ''');
      }
      await customStatement('''
        CREATE TABLE sync_state (
          owner TEXT PRIMARY KEY NOT NULL REFERENCES owner(id), epoch TEXT, cursor TEXT NOT NULL DEFAULT '0',
          checked INTEGER
        )
      ''');
      await customStatement('INSERT INTO sync_state(owner) VALUES (?)', [
        owner,
      ]);
    },
    onUpgrade: (_, from, to) async {
      if (from < 1 || from > 2 || to != 3) {
        throw StateError('Unsupported database version');
      }
      await transaction(() async {
        if (from == 1) await _addSchedules();
        await _addBases();
      });
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys=ON');
      final rows = await customSelect('SELECT id FROM owner').get();
      if (rows.length != 1 || rows.single.read<String>('id') != owner) {
        throw StateError('Account database owner mismatch');
      }
    },
  );

  Future<void> _addSchedules() async {
    await customStatement('ALTER TABLE records RENAME TO records_v1');
    await customStatement('DROP INDEX records_parent');
    await _createRecords();
    const columns = 'owner,kind,id,parent,payload,version,retired';
    await customStatement(
      'INSERT INTO records($columns) SELECT $columns FROM records_v1',
    );
    if ((await customSelect(
      'PRAGMA foreign_key_check(records)',
    ).get()).isNotEmpty) {
      throw StateError('Invalid migrated dependencies');
    }
    await customStatement('DROP TABLE records_v1');
  }

  /// Version 3 remembers what a change was based on, a decision that waits for
  /// the cloud, and when the cloud was last read completely.
  Future<void> _addBases() async {
    for (final column in [
      'outbox ADD COLUMN base TEXT',
      'outbox ADD COLUMN made INTEGER',
      'outbox ADD COLUMN resolves INTEGER NOT NULL DEFAULT 0',
      'conflicts ADD COLUMN choice TEXT',
      'conflicts ADD COLUMN seen TEXT',
      'sync_state ADD COLUMN checked INTEGER',
    ]) {
      await customStatement('ALTER TABLE $column');
    }
    // Known where the cloud copy still is the one the change expects.
    await customStatement('''
      UPDATE outbox SET base=(
        SELECT payload FROM shadow s WHERE s.owner=outbox.owner AND s.kind=outbox.kind
          AND s.id=outbox.id AND s.parent=outbox.parent AND s.retired=0
          AND s.version=outbox.expected
      ) WHERE seq=(
        SELECT MIN(seq) FROM outbox o WHERE o.owner=outbox.owner AND o.kind=outbox.kind
          AND o.id=outbox.id AND o.parent=outbox.parent
      )
    ''');
  }
}

abstract interface class AccountDatabaseFactory {
  Future<AccountDatabase> open(String project, String owner);
  Future<void> erase(String project, String owner);

  /// Removes what the server has as well. Pictures stay.
  Future<void> forget(String project, String owner);

  /// Folder of the note pictures, or null when none can be kept.
  Future<Directory?> images(String project, String owner);
}

class AndroidAccountDatabaseFactory implements AccountDatabaseFactory {
  static const _paths = MethodChannel('dayora/private_storage');

  Future<File> _file(String project, String owner) async {
    if (!RegExp(r'^[a-z0-9.-]+$').hasMatch(project) ||
        !RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
            .hasMatch(owner)) {
      throw ArgumentError('Invalid account namespace');
    }
    final base = await _paths.invokeMethod<String>('noBackupDir');
    if (base == null) throw StateError('Private account directory unavailable');
    final dir = await Directory('$base/dayora/$project')
        .create(recursive: true);
    return File('${dir.path}/$owner.sqlite');
  }

  @override
  Future<AccountDatabase> open(String project, String owner) async {
    final file = await _file(project, owner);
    return AccountDatabase(NativeDatabase.createInBackground(file), owner);
  }

  @override
  Future<void> erase(String project, String owner) async {
    await forget(project, owner);
    final pictures = await images(project, owner);
    if (await pictures.exists()) await pictures.delete(recursive: true);
  }

  @override
  Future<void> forget(String project, String owner) async {
    final file = await _file(project, owner);
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final part = File(file.path + suffix);
      if (await part.exists()) await part.delete();
    }
  }

  @override
  Future<Directory> images(String project, String owner) async {
    final file = await _file(project, owner);
    return Directory('${file.parent.path}/$owner.images');
  }
}

/// Order of the notes in the library.
enum NoteSort {
  custom('Custom'),
  created('Date created'),
  modified('Date modified');

  const NoteSort(this.label);
  final String label;
}

/// One note that was archived, unarchived or trashed, with what is needed to
/// take that back.
typedef NoteMove = ({String id, String command, String op, Document before});

class AccountStore extends ChangeNotifier {
  AccountStore(this.db);
  final AccountDatabase db;
  bool _active = true;
  String get owner => db.owner;
  bool get active => _active;

  /// Pictures on this device. Loaded before the store is published.
  NoteImages? images;

  /// Deletes pictures of notes that no longer exist. A note with a blocked
  /// change is kept, because its text can still be recovered.
  Future<void> sweepImages() async {
    checkActive();
    // Without a finished synchronization the notes are not known yet.
    final state = await db
        .customSelect(
          'SELECT 1 FROM sync_state WHERE owner=? AND epoch IS NOT NULL',
          variables: _parameters([owner]),
        )
        .get();
    if (state.isEmpty) return;
    final rows = await db
        .customSelect(
          "SELECT id FROM records WHERE owner=? AND kind='note' AND retired=0 "
          'UNION SELECT group_id FROM outbox WHERE owner=? AND blocked=1',
          variables: _parameters([owner, owner]),
        )
        .get();
    checkActive();
    await images?.keepOnly({for (final row in rows) row.read<String>('id')});
  }

  /// The chosen theme, read before the store is published. The first page of the
  /// workspace is already drawn with it.
  String? appearance;

  /// Note being opened from a card, so the editor can draw it at once.
  Document? opening;

  /// Its items, when it is a checklist.
  List<Document>? openingItems;

  /// Notes layout on this device for this account. Loaded before the store is
  /// published. Never synchronized.
  bool notesGrid = true;
  Future<void> Function(bool grid)? saveNotesGrid;

  void showNotesGrid(bool grid) {
    notesGrid = grid;
    final save = saveNotesGrid;
    if (save != null) unawaited(save(grid).catchError((Object _) {}));
  }

  /// Notes order on this device for this account, kept like [notesGrid].
  NoteSort notesSort = NoteSort.modified;
  List<String> notesOrder = const [];
  Future<void> Function(NoteSort sort, List<String> order)? saveNotesSort;

  void sortNotes(NoteSort sort, [List<String>? order]) {
    notesSort = sort;
    if (order != null) notesOrder = order;
    final save = saveNotesSort;
    if (save != null) {
      unawaited(save(sort, notesOrder).catchError((Object _) {}));
    }
  }

  void checkActive() {
    if (!_active) throw StateError('Account scope closed');
  }

  void changed() {
    if (_active && Zone.current[_batch] != true) notifyListeners();
  }

  static final _batch = Object();

  /// Runs [work] and announces its changes once, after it has finished.
  Future<T> _together<T>(Future<T> Function() work) async {
    try {
      return await runZoned(work, zoneValues: {_batch: true});
    } finally {
      changed();
    }
  }

  /// One transaction for several edits. Listeners only read once it is closed.
  Future<T> atomic<T>(Future<T> Function() work) =>
      _together(() => db.transaction(work));

  List<Variable<Object>> _parameters(List<Object> values) => [
    for (final value in values) Variable<Object>(value),
  ];

  Future<Document?> read(NoteKey key) async {
    checkActive();
    final row = await db
        .customSelect(
          'SELECT payload FROM records WHERE owner=? AND kind=? AND id=? AND parent=? AND retired=0',
          variables: _parameters([owner, key.kind, key.id, key.parent]),
        )
        .getSingleOrNull();
    checkActive();
    return row == null ? null : decodeDocument(row.read<String>('payload'));
  }

  Future<List<Document>> list(String kind, {String? parent}) async {
    checkActive();
    final rows = await db
        .customSelect(
          'SELECT payload FROM records WHERE owner=? AND kind=? AND retired=0'
          '${parent == null ? '' : ' AND parent=?'}',
          variables: _parameters([owner, kind, ?parent]),
        )
        .get();
    checkActive();
    return rows
        .map((row) => decodeDocument(row.read<String>('payload')))
        .toList();
  }

  Future<void> put(
    String table,
    NoteKey key,
    Document value, {
    bool retired = false,
  }) => db.customStatement(
    '''
        INSERT INTO $table(owner,kind,id,parent,payload,version,retired)
        VALUES(?,?,?,?,?,?,?) ON CONFLICT(owner,kind,id,parent) DO UPDATE SET
          payload=excluded.payload,version=excluded.version,retired=excluded.retired
      ''',
    [
      owner,
      key.kind,
      key.id,
      key.parent,
      jsonEncode(value),
      value['version'],
      retired ? 1 : 0,
    ],
  );

  Future<void> edit(
    NoteKey key,
    String command,
    Document body,
    Document projection,
  ) async {
    checkActive();
    await db.transaction(() async {
      checkActive();
      final previous = await read(key);
      final next = {...?previous, ...projection, 'account_id': owner};
      // Without an earlier change that waits, this is the cloud version.
      final based =
          previous?['version'] != null && (await _waitingFor(key)).isEmpty;
      await put('records', key, next, retired: _removes(command));
      await db.customStatement(
        '''
        INSERT INTO outbox(owner,op,cmd,kind,id,parent,group_id,expected,body,draft,base,made)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
      ''',
        [
          owner,
          const Uuid().v4(),
          command,
          key.kind,
          key.id,
          key.parent,
          key.scope,
          previous?['version'],
          jsonEncode(body),
          jsonEncode(next),
          based ? jsonEncode(previous) : null,
          DateTime.now().millisecondsSinceEpoch,
        ],
      );
      checkActive();
    });
    changed();
  }

  Future<List<QueryRow>> _waitingFor(NoteKey key) => db
      .customSelect(
        'SELECT 1 FROM outbox WHERE owner=? AND kind=? AND id=? AND parent=? LIMIT 1',
        variables: _parameters([owner, key.kind, key.id, key.parent]),
      )
      .get();

  /// Drops a note that never gained any content.
  ///
  /// A note the server cannot know about leaves no trace. One that may have
  /// been sent is retired with the ordinary commands. Returns false, changing
  /// nothing, when the note holds text or has an unresolved conflict.
  Future<bool> discardEmptyNote(String id) => atomic(() async {
    bool blank(Document row, String key) =>
        !hasContent(row[key] as String? ?? '');
    final key = NoteKey('note', id);
    final note = await read(key);
    if (note == null ||
        !blank(note, 'title') ||
        !blank(note, 'body') ||
        note['archived_at'] != null ||
        note['trashed_at'] != null) {
      return false;
    }
    if (images?.of(id).isNotEmpty ?? false) return false;
    final items = await list('item', parent: id);
    if (items.any((item) => !blank(item, 'content'))) return false;
    final edits = (await pending()).where((edit) => edit.group == id).toList();
    if (edits.any((edit) => edit.row['blocked'] == 1)) return false;
    final unsent =
        note['version'] == null &&
        edits.any((edit) => edit.command == 'note.create') &&
        edits.every((edit) => edit.epoch == null);
    if (unsent) {
      await db.customStatement(
        'DELETE FROM outbox WHERE owner=? AND group_id=?',
        [owner, id],
      );
      await deleteRecord(key);
      return true;
    }
    await edit(key, 'note.trash', {}, {
      'trashed_at': DateTime.now().toUtc().toIso8601String(),
      'purge_after': null,
    });
    await edit(key, 'note.purge', {}, {});
    return true;
  });

  /// How long a change that offers Undo waits before it may be sent.
  static const undoWindow = Duration(seconds: 8);

  /// Archives, unarchives or trashes notes together, or changes none of them.
  Future<List<NoteMove>> moveNotes(
    Iterable<String> ids,
    String command,
    Document body,
    Document draft,
  ) => atomic(() async {
    final moves = <NoteMove>[];
    for (final id in ids) {
      final key = NoteKey('note', id);
      final before = await read(key);
      if (before == null || before['trashed_at'] != null) continue;
      await edit(key, command, body, draft);
      final op = (await pending()).lastWhere((e) => e.key.id == id).opId;
      await db.customStatement(
        'UPDATE outbox SET due=? WHERE owner=? AND op=?',
        [DateTime.now().add(undoWindow).millisecondsSinceEpoch, owner, op],
      );
      moves.add((id: id, command: command, op: op, before: before));
    }
    return moves;
  });

  /// Takes [moves] back. A change that was not sent yet is withdrawn, so the
  /// note keeps its dates and place. Later changes to a note are left alone.
  Future<void> undoMoves(List<NoteMove> moves) => atomic(() async {
    for (final move in moves) {
      final key = NoteKey('note', move.id);
      final now = await read(key);
      if (now == null) continue;
      final edits = (await pending())
          .where((e) => e.key.kind == 'note' && e.key.id == move.id)
          .toList();
      final last = edits.lastOrNull;
      if (last?.opId == move.op &&
          last!.epoch == null &&
          last.row['blocked'] != 1) {
        await db.customStatement('DELETE FROM outbox WHERE owner=? AND op=?', [
          owner,
          move.op,
        ]);
        final newer = edits.length > 1 ? null : await _newerCopy(key, now);
        await put(
          'records',
          key,
          newer ?? {...move.before, 'version': ?now['version']},
        );
        continue;
      }
      final dates = {'updated_at': move.before['updated_at']};
      if (move.command == 'note.trash') {
        if (now['trashed_at'] == null) continue;
        await edit(key, 'note.restore', {}, {
          ...dates,
          'trashed_at': null,
          'purge_after': null,
        });
      } else {
        final archived = move.before['archived_at'] != null;
        if (now['trashed_at'] != null ||
            (now['archived_at'] != null) == archived) {
          continue;
        }
        await edit(
          key,
          'note.archive',
          {'archived': archived},
          {...dates, 'archived_at': move.before['archived_at']},
        );
      }
    }
  });

  /// Server copy that arrived while a local edit was waiting.
  Future<Document?> _newerCopy(NoteKey key, Document now) async {
    final row = await db
        .customSelect(
          'SELECT payload, version FROM shadow WHERE owner=? AND kind=? AND id=? AND parent=? AND retired=0',
          variables: _parameters([owner, key.kind, key.id, key.parent]),
        )
        .getSingleOrNull();
    final remote = BigInt.tryParse(row?.readNullable<String>('version') ?? '');
    final local = BigInt.tryParse(now['version'] as String? ?? '');
    if (remote == null || local == null || remote <= local) return null;
    return decodeDocument(row!.read<String>('payload'));
  }

  /// Permanently deletes the given notes that are still in Trash.
  /// Notes restored in the meantime are left alone and not counted.
  Future<({int deleted, int failed})> purgeTrash(List<String> ids) =>
      _together(() async {
        var deleted = 0, failed = 0;
        for (final id in ids) {
          final key = NoteKey('note', id);
          try {
            checkActive();
            final gone = await db.transaction(() async {
              if ((await read(key))?['trashed_at'] == null) return false;
              await edit(key, 'note.purge', {}, {});
              return true;
            });
            if (gone) deleted++;
          } catch (_) {
            failed++;
          }
        }
        return (deleted: deleted, failed: failed);
      });

  Future<List<PendingEdit>> pending() async {
    checkActive();
    final rows = await db
        .customSelect(
          'SELECT * FROM outbox WHERE owner=? ORDER BY seq',
          variables: _parameters([owner]),
        )
        .get();
    checkActive();
    return rows.map((row) => PendingEdit(row.data)).toList();
  }

  Future<int> outstanding() async => (await pending()).length;

  static bool _removes(String command) =>
      command == 'note.purge' ||
      command == 'label.remove' ||
      command == 'item.remove';

  Future<Document?> serverCopy(NoteKey key) async {
    final row = await db
        .customSelect(
          'SELECT payload FROM shadow WHERE owner=? AND kind=? AND id=? AND parent=? AND retired=0',
          variables: _parameters([owner, key.kind, key.id, key.parent]),
        )
        .getSingleOrNull();
    return row == null ? null : decodeDocument(row.read<String>('payload'));
  }

  /// The refused changes, as they were found.
  Future<List<Document>> conflicts() async {
    checkActive();
    final rows = await db
        .customSelect(
          'SELECT * FROM conflicts WHERE owner=? ORDER BY op',
          variables: _parameters([owner]),
        )
        .get();
    checkActive();
    return rows.map((row) => row.data).toList();
  }

  Future<void> deleteRecord(NoteKey key) => db.customStatement(
    'DELETE FROM records WHERE owner=? AND kind=? AND id=? AND parent=?',
    [owner, key.kind, key.id, key.parent],
  );

  Future<void> closeScope() async {
    _active = false;
    await db.close();
    dispose();
  }
}
