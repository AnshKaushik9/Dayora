import 'dart:convert';
import 'dart:io';

import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'support/devices.dart';

/// Two and more devices with their own databases against the real functions,
/// policies and sessions of the isolated local server. Started by
/// `supabase/tests/run-local-auth.py --sync`, which makes the accounts and
/// passes them on. Never against a hosted project.
void main() {
  final setup = Platform.environment['DAYORA_LIVE_SYNC'];
  if (setup == null) {
    test('real server', () {}, skip: 'Needs the isolated local server');
    return;
  }
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final config = jsonDecode(setup) as Map<String, Object?>;
  const origin = 'http://127.0.0.1:55531';
  final key = config['key']! as String;
  final owner = config['owner']! as String;
  final tokens = (config['tokens']! as List).cast<String>();
  final clients = <SupabaseClient>[];

  DayoraRpc server(String token) {
    final client = SupabaseClient(origin, key, accessToken: () async => token);
    clients.add(client);
    return (name, params) async => Map<String, Object?>.from(
      await client.schema('dayora_api').rpc<Object?>(name, params: params)
          as Map,
    );
  }

  late Installation a, b;
  setUp(() async {
    a = Installation.on(server(tokens[0]), owner);
    b = Installation.on(server(tokens[1]), owner);
    await a.sync();
    await b.sync();
    expect((a.worker.status, b.worker.status), (null, null));
  });
  tearDown(() async {
    for (final device in [a, b]) {
      if (device.store.active) await device.store.closeScope();
    }
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
  });

  Future<Map<String, String>> contents(Installation device) async {
    final rows = await device.store.db
        .customSelect(
          'SELECT kind,id,parent,payload FROM records WHERE retired=0',
        )
        .get();
    String plain(Object? value) => switch (value) {
      final Map<String, Object?> map => jsonEncode({
        for (final key in map.keys.toList()..sort())
          if (map[key] != null) key: map[key],
      }),
      _ => '$value',
    };
    return {
      for (final row in rows)
        '${row.read<String>('kind')}/${row.read<String>('id')}/${row.read<String>('parent')}':
            plain(jsonDecode(row.read<String>('payload'))),
    };
  }

  /// Nothing waits anywhere, and both devices hold the same as a device that
  /// reads everything from the server for the first time.
  Future<void> settled() async {
    for (final device in [a, b, a, b]) {
      await device.sync();
    }
    final fresh = Installation.on(server(tokens[0]), owner);
    await fresh.sync();
    final truth = await contents(fresh);
    await fresh.store.closeScope();
    for (final device in [a, b]) {
      expect(device.worker.status, isNull);
      expect(await device.store.outstanding(), 0);
      expect(await device.store.conflicts(), isEmpty);
      expect(await contents(device), truth);
    }
  }

  Future<String> clash(String title) async {
    final id = await createNote(a.store, title: title, body: 'Plan');
    await a.sync();
    await b.sync();
    await b.note(id, {'body': 'Theirs'});
    await b.sync();
    await a.note(id, {'body': 'Mine'});
    await a.sync();
    return id;
  }

  test('equal and independent changes need no decision', () async {
    final id = await createNote(a.store, title: 'Title', body: 'Body');
    final list = await checklist(a, 'List', [
      'Milk',
      '',
      'Eggs',
    ], id: (_) => const Uuid().v4());
    await a.sync();
    await b.sync();
    final milk = (await a.store.list(
      'item',
      parent: list,
    )).firstWhere((item) => item['content'] == 'Milk')['item_id']!;
    await b.note(id, {'title': 'Same', 'body': 'Body'});
    await b.change('note', id, 'note.pin', {'pinned': true});
    await b.archive(id, true);
    await b.item(list, '$milk', {'completed': true});
    await a.note(id, {'title': 'Same', 'body': 'New'});
    await a.item(list, '$milk', {'content': 'Oat milk'});
    await Future.wait([a.sync(), b.sync()]);
    expect([...await a.conflicts(), ...await b.conflicts()], isEmpty);
    await settled();
    final note = (await b.read('note', id))!;
    expect(
      (note['title'], note['body'], note['pinned']),
      ('Same', 'New', true),
    );
    expect(note['archived_at'], isNotNull);
    final item = (await b.read('item', '$milk', list))!;
    expect((item['content'], item['completed']), ('Oat milk', true));
    expect(await b.items(list), ['Oat milk', '', 'Eggs']);
  });

  test('each decision reaches the server', () async {
    for (final (keep, body) in [
      (Keep.local, 'Mine'),
      (Keep.cloud, 'Theirs'),
      (Keep.both, 'Theirs'),
      (Keep.merge, 'Theirs and mine'),
    ]) {
      final id = await clash('Decision $keep');
      final shown = await a.conflict();
      expect(shown.cloud!['body'], 'Theirs');
      expect(shown.cloudTime, isNotNull);
      final results = await Future.wait([
        for (var i = 0; i < 3; i++)
          a.worker.resolve(
            shown,
            keep,
            values: {if (keep == Keep.merge) 'body': body},
          ),
      ]);
      expect(
        results.where((result) => result == Resolution.confirmed),
        hasLength(1),
      );
      await settled();
      expect((await b.read('note', id))!['body'], body);
      final copies = [
        for (final note in await b.store.list('note'))
          if (note['title'] == 'Decision $keep') note['body'],
      ];
      expect(copies, unorderedEquals([body, if (keep == Keep.both) 'Mine']));
    }
  });

  test('a newer cloud version is compared again', () async {
    final id = await clash('Newer');
    final shown = await a.conflict();
    await b.note(id, {'body': 'Theirs again'});
    await b.sync();
    expect(await a.worker.resolve(shown, Keep.local), Resolution.changed);
    final again = await a.conflict();
    expect(again.cloud!['body'], 'Theirs again');
    expect(again.local!['body'], 'Mine');
    a.online = false;
    expect(await a.worker.resolve(again, Keep.cloud), Resolution.waiting);
    expect((await a.read('note', id))!['body'], 'Mine');
    a.online = true;
    await settled();
    expect((await a.read('note', id))!['body'], 'Theirs again');
  });

  test('an ended app and a lost answer lose nothing', () async {
    final folder = Directory.systemTemp.createTempSync('dayora-live');
    addTearDown(() => folder.deleteSync(recursive: true));
    final real = server(tokens[0]);
    var lose = false;
    await a.store.closeScope();
    a = Installation.on(
      (name, params) async {
        final result = await real(name, params);
        if (lose && name == 'mutate') throw const SocketException('lost');
        return result;
      },
      owner,
      file: File('${folder.path}/a.sqlite'),
    );
    await a.sync();
    final id = await clash('Ended');
    await a.restart();
    lose = true;
    expect(
      await a.worker.resolve(await a.conflict(), Keep.local),
      Resolution.waiting,
    );
    expect((await a.store.syncCounts()).resolving, 1);
    await a.restart();
    lose = false;
    await settled();
    expect((await b.read('note', id))!['body'], 'Mine');
    await a.store.closeScope();
  });

  test('deleted notes, lists and items', () async {
    for (final keep in [Keep.local, Keep.cloud]) {
      final trashed = await createNote(a.store, title: 'Trashed', body: 'x');
      final list = await checklist(a, 'Purged $keep', [
        'One',
        'Two',
      ], id: (_) => const Uuid().v4());
      await a.sync();
      await b.sync();
      await b.trash(trashed);
      await b.purge(list);
      await b.sync();
      await a.note(trashed, {'body': 'Mine'});
      final one = (await a.store.list('item', parent: list)).first['item_id']!;
      await a.item(list, '$one', {'completed': true});
      await a.sync();
      final open = {for (final c in await a.conflicts()) c.key.id: c};
      expect(open[trashed]!.clash, Clash.trashed);
      expect(open[list]!.clash, Clash.gone);
      expect(await a.items(list), ['One', 'Two']);
      for (final id in [trashed, list]) {
        final shown = (await a.conflicts()).firstWhere((c) => c.key.id == id);
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
      }
      await settled();
      final note = (await b.read('note', trashed))!;
      expect(note['trashed_at'] == null, keep == Keep.local);
      expect(await b.read('note', list), isNull);
      final copies = [
        for (final note in await b.store.list('note'))
          if (note['title'] == 'Purged $keep') '${note['note_id']}',
      ];
      expect(copies, hasLength(keep == Keep.local ? 1 : 0));
      if (copies case [final copy]) {
        expect(await b.items(copy), ['One', 'Two']);
      }
    }
  });

  test('both orders of a list', () async {
    final list = await checklist(a, 'Order', [
      'One',
      'Two',
      'Three',
    ], id: (_) => const Uuid().v4());
    await a.sync();
    await b.sync();
    final one =
        '${(await a.store.list('item', parent: list)).firstWhere((item) => item['content'] == 'One')['item_id']}';
    await b.item(list, one, {'position': '9000'});
    await b.sync();
    await a.item(list, one, {'position': '2500'});
    await a.sync();
    final shown = await a.conflict();
    expect(shown.clash, Clash.order);
    expect(shown.localOrder, ['Two', 'One', 'Three']);
    expect(shown.cloudOrder, ['Two', 'Three', 'One']);
    expect(await a.worker.resolve(shown, Keep.local), Resolution.confirmed);
    await settled();
    expect(await b.items(list), ['Two', 'One', 'Three']);
  });

  test('labels with the same name', () async {
    final id = await createNote(a.store, title: 'Labelled');
    await a.sync();
    await b.sync();
    for (final (mine, theirs, asked) in [
      ('Work', 'Work', false),
      ('home', 'Home', true),
    ]) {
      await saveLabel(b.store, theirs);
      await saveLabel(a.store, mine);
      final own = (await a.store.list('label'))
          .firstWhere((label) => label['name'] == mine)['label_id']!;
      await a.link(id, '$own', true);
      await b.sync();
      await a.sync();
      expect(await a.conflicts(), hasLength(asked ? 1 : 0));
      if (asked) {
        expect(
          await a.worker.resolve(await a.conflict(), Keep.cloud),
          Resolution.confirmed,
        );
      }
      await settled();
      final label = (await b.store.list('label')).singleWhere(
        (label) => '${label['name']}'.toLowerCase() == mine.toLowerCase(),
      );
      expect(label['name'], theirs);
      expect(
        (await b.read('membership', '${label['label_id']}', id))!['linked'],
        isTrue,
      );
    }
  });

  test('reminders and what happened to them', () async {
    final id = const Uuid().v4(), event = const Uuid().v4();
    final reminder = <String, Object?>{
      'id': id,
      'type': 'reminder',
      'title': 'Pay',
      'message': '',
      'anchor': '2030-01-01T08:00',
      'zone': 'UTC',
      'repeat': 'DAILY',
      'days': <int>[],
      'enabled': true,
    };
    await Schedules.save(a.store, reminder);
    await a.sync();
    await b.sync();
    // Time there and title here fit together.
    await Schedules.save(b.store, {...reminder, 'anchor': '2030-01-01T09:00'});
    await b.sync();
    await Schedules.save(a.store, {...reminder, 'title': 'Pay rent'});
    await a.sync();
    expect(await a.conflicts(), isEmpty);
    await settled();
    var row = (await b.read('schedule', id))!;
    expect((row['title'], row['anchor']), ('Pay rent', '2030-01-01T09:00'));

    // Two times do not.
    await Schedules.save(b.store, {...row, 'repeat': 'WEEKLY'});
    await b.sync();
    await Schedules.save(a.store, {...row, 'anchor': '2030-01-01T10:00'});
    await a.sync();
    final shown = await a.conflict();
    expect(shown.canKeepBoth, isFalse);
    expect(shown.compared.clashes, {'time'});
    expect(await a.worker.resolve(shown, Keep.local), Resolution.confirmed);
    await settled();
    row = (await b.read('schedule', id))!;
    expect((row['anchor'], row['repeat']), ('2030-01-01T10:00', 'DAILY'));

    Future<void> log(Installation device, String state) => device.change(
      'occurrence',
      event,
      'occurrence.save',
      {'state': state, 'at': 123, 'target': 123},
      parent: id,
      draft: {
        'state': state,
        'at': 123,
        'target': 123,
        'id': event,
        'parent': id,
      },
    );
    await log(b, 'completed');
    await log(a, 'delivered');
    await b.sync();
    await a.sync();
    expect(await a.conflicts(), isEmpty);
    await settled();
    expect((await a.read('occurrence', event, id))!['state'], 'completed');

    // Deleted there, changed here.
    await b.change(
      'schedule',
      id,
      'schedule.delete',
      {},
      draft: {'deleted': true, 'enabled': false},
    );
    await b.sync();
    await Schedules.save(a.store, {...row, 'title': 'Still needed'});
    await a.sync();
    expect((await a.conflict()).clash, Clash.gone);
    await a.worker.resolve(await a.conflict(), Keep.local);
    await settled();
    final live = [
      for (final row in await b.store.list('schedule'))
        if (row['deleted'] != true) row['title'],
    ];
    expect(live, ['Still needed']);
  });

  test('another account and an ended session change nothing', () async {
    final id = await clash('Private');
    // The other account is refused although it uses the same identities.
    final other = Installation.on(
      server(config['other_token']! as String),
      config['other']! as String,
    );
    addTearDown(other.store.closeScope);
    await other.sync();
    expect(other.worker.status, isNull);
    expect(await other.store.list('note'), isEmpty);
    final wrong = Installation.on(
      server(config['other_token']! as String),
      owner,
    );
    addTearDown(wrong.store.closeScope);
    await wrong.sync();
    expect(wrong.worker.status, isNotNull);
    expect(await wrong.store.list('note'), isEmpty);

    // The session of this device is ended while a decision is open.
    final gone = Installation.on(server(tokens[2]), owner);
    addTearDown(gone.store.closeScope);
    await gone.sync();
    await b.note(id, {'body': 'Theirs again'});
    await b.sync();
    await gone.note(id, {'body': 'Third'});
    await gone.sync();
    final shown = await gone.conflict();
    final http = HttpClient();
    final request = await http.postUrl(
      Uri.parse('$origin/auth/v1/logout?scope=local'),
    );
    request.headers
      ..set('apikey', key)
      ..set('authorization', 'Bearer ${tokens[2]}');
    expect((await request.close()).statusCode, 204);
    http.close();
    expect(await gone.worker.resolve(shown, Keep.cloud), Resolution.waiting);
    expect((await gone.read('note', id))!['body'], 'Third');
    expect((await gone.store.syncCounts()).resolving, 1);
    await b.sync();
    expect((await b.read('note', id))!['body'], 'Theirs again');
    await a.sync();
    await a.worker.resolve(await a.conflict(), Keep.cloud);
    await settled();
  });
}
