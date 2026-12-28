import 'dart:io';

import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:drift/native.dart';

import 'fake_cloud.dart';

/// One installation without its alarm engine: its own database and connection.
class Installation {
  Installation(FakeCloud cloud) : this.on(cloud.call, cloud.owner);
  Installation.on(this.server, this.owner, {this.file}) {
    open();
  }
  final DayoraRpc server;
  final String owner;

  /// Kept on disk, so that it can be opened again after [kill].
  final File? file;
  bool online = true;
  late AccountStore store;
  late SyncWorker worker;

  void open() {
    store = AccountStore(
      AccountDatabase(
        file == null ? NativeDatabase.memory() : NativeDatabase(file!),
        owner,
      ),
    );
    worker = SyncWorker(store, (name, params) {
      if (!online) throw const SocketException('offline');
      return server(name, params);
    });
  }

  /// The app is ended and started again.
  Future<void> restart() async {
    await store.closeScope();
    open();
  }

  Future<void> sync() => worker.run(force: true);

  Future<void> change(
    String kind,
    String id,
    String command,
    Document body, {
    String parent = '',
    Document? draft,
  }) => store.edit(NoteKey(kind, id, parent), command, body, draft ?? body);

  Future<void> note(String id, Document body) =>
      change('note', id, 'note.update', body);
  Future<void> item(String note, String id, Document body) =>
      change('item', id, 'item.update', body, parent: note);
  Future<void> removeItem(String note, String id) =>
      change('item', id, 'item.remove', {}, parent: note);
  Future<void> trash(String id) => change(
    'note',
    id,
    'note.trash',
    {},
    draft: {'trashed_at': '2026-12-27T00:00:00Z', 'purge_after': null},
  );
  Future<void> restore(String id) => change(
    'note',
    id,
    'note.restore',
    {},
    draft: {'trashed_at': null, 'purge_after': null},
  );
  Future<void> purge(String id) async {
    await trash(id);
    await change('note', id, 'note.purge', {});
  }

  Future<void> archive(String id, bool on) => change(
    'note',
    id,
    'note.archive',
    {'archived': on},
    draft: {'archived_at': on ? '2026-12-27T00:00:00Z' : null},
  );
  Future<void> link(String note, String label, bool on) =>
      linkLabel(store, note, label, on);

  Future<Document?> read(String kind, String id, [String parent = '']) =>
      store.read(NoteKey(kind, id, parent));
  Future<List<String>> items(String note) async => [
    for (final item
        in itemsByNote(await store.list('item'))[note] ?? const <Document>[])
      '${item['content']}',
  ];
  Future<List<SyncConflict>> conflicts() async =>
      (await store.syncWork()).conflicts;
  Future<SyncConflict> conflict() async => (await conflicts()).single;
}

/// A checklist with [texts]. Each item has its text as identity, or its place
/// when it is empty.
Future<String> checklist(
  Installation on,
  String title,
  List<String> texts, {
  String Function(String text)? id,
}) async {
  final list = await createNote(on.store, title: title, kind: 'checklist');
  for (final (i, text) in texts.indexed) {
    final values = {
      'content': text,
      'completed': false,
      'position': '${(i + 1) * 1024}',
    };
    final item = id?.call(text) ?? (text.isEmpty ? 'empty-$i' : text);
    await on.change(
      'item',
      item,
      'item.create',
      values,
      parent: list,
      draft: {...values, 'item_id': item, 'note_id': list},
    );
  }
  return list;
}
