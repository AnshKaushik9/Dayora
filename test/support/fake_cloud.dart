import 'dart:convert';
import 'dart:math';

import 'package:dayora/features/notes/account_store.dart';
import 'package:flutter/services.dart';

/// The server for several devices of one account: versions, receipts, retired
/// identities and the feed of changes, with the same rules and refusals as
/// `apply_operation`, `pull`, `get_entity` and `snapshot_page` in the
/// migrations.
class FakeCloud {
  FakeCloud(this.owner);
  final String owner;
  final records = <String, Document>{};
  final _groups = <Document>[];
  final _receipts = <String, Document>{};
  final _retired = <String, String>{};

  /// Changes in one answer of the feed.
  int page = 1000;
  bool online = true;
  int epoch = 1, floor = 0;

  /// Requests that reached the server, in order.
  final requests = <(String, Document)>[];

  /// Runs before a request is answered, for example to let another device in.
  Future<void> Function(String name, Document params)? before;

  /// Changes the answer to one request. Throwing loses it after it took effect.
  Document Function(String name, Document params, Document answer)? answer;

  /// Forgets the feed, so that every device reads everything again.
  void restart() {
    epoch++;
    floor = _groups.length;
  }

  DateTime _clock = DateTime.utc(2026, 12, 27, 9);
  String _now() =>
      (_clock = _clock.add(const Duration(minutes: 1))).toIso8601String();

  String _id(Object? kind, Object? id, Object? parent) => '$kind/$id/$parent';
  Document? record(String kind, String id, [String? parent]) =>
      records[_id(kind, id, parent)];

  Document _scoped(Document fields) => {
    'status': 'accepted',
    'account_id': owner,
    'epoch': '$epoch',
    ...fields,
  };

  Future<Document> call(String name, Document p) async {
    if (!online) throw StateError('offline');
    await before?.call(name, p);
    requests.add((name, p));
    final result = switch (name) {
      'sync_state' => _scoped({'head': '${_groups.length}', 'floor': '$floor'}),
      'snapshot_page' => _scoped({
        'start': p['p_start'],
        'kind': p['p_kind'],
        'more': false,
        'records': [
          for (final MapEntry(:key, :value) in records.entries)
            if (key.startsWith('${p['p_kind']}/')) value,
        ],
      }),
      'pull' => _pull(p),
      'get_entity' => _entity(p),
      'mutate' => _receipts[p['p_op_id']! as String] ?? _receive(p),
      _ => throw StateError(name),
    };
    // Nothing is shared between the devices.
    final sent = decodeDocument(jsonEncode(result));
    return answer?.call(name, p, sent) ?? sent;
  }

  Document _pull(Document p) {
    final after = int.parse(p['p_after']! as String);
    if (p['p_epoch'] != '$epoch' || after < floor) {
      return {'status': 'snapshot_required', 'epoch': '$epoch'};
    }
    final upper = int.parse('${p['p_upper'] ?? _groups.length}');
    final next = min(after + page, upper);
    return _scoped({
      'after': '$next',
      'upper': '$upper',
      'more': next < upper,
      'groups': [
        for (final group in _groups.sublist(after, next))
          {
            'seq': group['seq'],
            // The feed names records. Their content is read when it is asked.
            'records': [
              for (final key in group['keys']! as List)
                {'key': key, 'value': _current(key as Map)},
            ],
          },
      ],
    });
  }

  Document? _current(Map<Object?, Object?> key) {
    final kind = key['kind'] == 'label_memberships_retired'
        ? 'label'
        : key['kind'];
    final gone = _retired['$kind/${key['id']}'];
    if (gone == null) return records[_id(kind, key['id'], key['parent'])];
    return {
      'retired': true,
      'version': gone,
      if (kind != key['kind']) 'scope': 'label_memberships',
    };
  }

  Document _entity(Document p) {
    final value = _current({
      'kind': p['p_kind'],
      'id': p['p_id'],
      'parent': p['p_parent'],
    });
    return value == null || p['p_kind'] == 'item' && value['retired'] == true
        ? {'status': 'unavailable'}
        : {'status': 'accepted', 'value': value};
  }

  Document _receive(Document p) {
    if (p['p_epoch'] != '$epoch') {
      return {'status': 'stale_epoch', 'epoch': '$epoch'};
    }
    return _receipts[p['p_op_id']! as String] = _mutate(p);
  }

  static const _notes = {
    'note',
    'item',
    'label',
    'membership',
    'profile',
    'preferences',
  };

  Document _refused(String reason) => {'status': 'rejected', 'reason': reason};

  /// `apply_notes_operation`.
  Document _mutateNotes(Document p) {
    final command = p['p_command']! as String;
    final [kind, action] = command.split('.');
    final id = p['p_id'], parent = p['p_parent'];
    final body = p['p_body']! as Document;
    if (const {
          'note.update',
          'item.update',
          'label.update',
        }.contains(command) &&
        body.isEmpty) {
      return _refused('missing_field');
    }
    if (_retired['$kind/$id'] case final version?) {
      return {'status': 'terminal', 'version': version};
    }
    final key = _id(kind, id, parent);
    final prior = records[key];
    final note = record('note', '$parent');
    if (kind == 'item' &&
        (note?['kind'] != 'checklist' || note?['trashed_at'] != null)) {
      return _refused('missing_parent');
    }
    if (kind == 'membership' &&
        (note == null ||
            action == 'link' && note['trashed_at'] != null ||
            record('label', '$id') == null)) {
      return _refused('missing_parent');
    }
    final expected = p['p_expected'];
    if (action == 'create' || command == 'membership.link' && prior == null) {
      if (expected != null) return _refused('unexpected_version');
      if (prior != null) {
        return {'status': 'conflict', 'version': prior['version']};
      }
    } else if (prior == null) {
      return _refused('unavailable');
    } else if (expected != prior['version']) {
      return {'status': 'conflict', 'version': prior['version']};
    }
    final trashed = prior?['trashed_at'] != null;
    if (trashed != const {'restore', 'purge'}.contains(action)) {
      return _refused('invalid_state');
    }
    final version = '${int.parse('${prior?['version'] ?? 0}') + 1}';
    final now = _now();
    if (kind == 'label' && body['name'] != null) {
      final name = '${body['name']}'.trim();
      final taken = records.entries.any(
        (e) =>
            e.key.startsWith('label/') &&
            e.key != key &&
            '${e.value['name']}'.toLowerCase() == name.toLowerCase(),
      );
      if (taken) return _refused('constraint');
    }
    final keys = <Document>[
      {'kind': kind, 'id': ?id, 'parent': ?parent},
    ];
    if (const {'purge', 'remove'}.contains(action)) {
      _retired['$kind/$id'] = version;
      records.removeWhere((other, value) {
        final child = kind == 'note' && value['note_id'] == id;
        if (child && other.startsWith('item/')) {
          _retired['item/${value['item_id']}'] =
              '${int.parse('${value['version']}') + 1}';
        }
        return other == key ||
            child ||
            kind == 'label' && value['label_id'] == id;
      });
      if (kind == 'label') {
        keys.add({'kind': 'label_memberships_retired', 'id': id});
      }
    } else {
      records[key] = {
        'account_id': owner,
        if (prior == null) ...{
          'created_at': now,
          if (kind == 'note') ...{
            'note_id': id,
            'kind': 'text',
            'title': '',
            'body': '',
            'color_id': 'plain',
            'pinned': false,
            'archived_at': null,
            'trashed_at': null,
            'purge_after': null,
          },
          if (kind == 'item') ...{
            'item_id': id,
            'note_id': parent,
            'content': '',
            'completed': false,
          },
          if (kind == 'label') 'label_id': id,
          if (kind == 'membership') ...{'label_id': id, 'note_id': parent},
        },
        ...?prior,
        for (final MapEntry(:key, :value) in body.entries)
          if (key != 'archived') key: key == 'name' ? '$value'.trim() : value,
        if (body['archived'] == true)
          'archived_at': prior?['archived_at'] ?? now,
        if (body['archived'] == false) 'archived_at': null,
        if (action == 'trash') ...{'trashed_at': now, 'purge_after': now},
        if (action == 'restore') ...{'trashed_at': null, 'purge_after': null},
        if (kind == 'membership') 'linked': action == 'link',
        'updated_at': now,
        'version': version,
      };
    }
    _groups.add({'seq': '${_groups.length + 1}', 'keys': keys});
    return {'status': 'accepted', 'version': version};
  }

  Document _mutate(Document p) {
    final kind = (p['p_command']! as String).split('.').first;
    if (_notes.contains(kind)) return _mutateNotes(p);
    final key = _id(kind, p['p_id'], p['p_parent']);
    final prior = records[key];
    final body = p['p_body']! as Document;
    if (prior?['deleted'] == true) return {'status': 'terminal'};
    if (prior?['version'] != p['p_expected']) return {'status': 'conflict'};
    const invalid = {'status': 'rejected', 'reason': 'invalid_schedule'};
    var stored = body;
    if (kind == 'assignment') {
      final device = record('device', '${body['device']}');
      if (device?['active'] != true ||
          prior != null &&
              prior['device'] != body['device'] &&
              body['confirm_transfer'] != true) {
        return invalid;
      }
      stored = {'device': body['device']};
    }
    if (p['p_command'] == 'schedule.delete') {
      if (prior == null) return invalid;
      stored = {'deleted': true, 'enabled': false, 'type': prior['type']};
    }
    if (kind == 'occurrence') {
      final schedule = record('schedule', '${p['p_parent']}');
      if (schedule == null ||
          schedule['deleted'] == true ||
          prior?['state'] == 'completed' && body['reopen'] != true) {
        return invalid;
      }
      stored = {...body}..remove('reopen');
    }
    final version = '${int.parse('${prior?['version'] ?? 0}') + 1}';
    records[key] = {
      ...stored,
      'id': p['p_id'],
      'parent': p['p_parent'],
      'version': version,
      'account_id': owner,
      'updated_at': _now(),
    };
    _groups.add({
      'seq': '${_groups.length + 1}',
      'keys': [
        {'kind': kind, 'id': p['p_id'], 'parent': ?p['p_parent']},
      ],
    });
    return {'status': 'accepted', 'version': version};
  }
}

/// The alarm engine of one phone. It keeps a delivery record only while the
/// saved row is unchanged and repeats events until they are acknowledged.
class FakePhone {
  FakePhone(this.id, {this.name});
  final String id;
  final String? name;
  final alarms = <String, Document>{};
  final events = <Document>[];
  bool allowed = true, failing = false;
  var _seq = 0;

  static final _bound = <Object?, FakePhone>{};

  /// Requests of all phones, to notice when they have become quiet.
  static int calls = 0;
  static FakePhone? _starting;

  /// The phone that the next account to open belongs to.
  static void next(FakePhone phone) => _starting = phone;

  static Future<Object?> storage(MethodCall call) async =>
      call.method == 'deviceInfo' ? {'name': ?_starting?.name} : null;

  static Future<String> handle(MethodCall call) async {
    final args = decodeDocument(call.arguments as String);
    if (call.method == 'bind') _bound[args['scope']] = _starting!;
    final phone = _bound[args['scope']]!;
    calls++;
    if (phone.failing) throw PlatformException(code: 'engine');
    return jsonEncode({
      'device': phone.id,
      'zone': 'UTC',
      'exact': phone.allowed,
      'alarm': phone.allowed,
      'standard': phone.allowed,
      if (call.method == 'sync') ...phone._sync(args),
    });
  }

  Document _sync(Document args) {
    events.removeWhere((e) => (e['seq']! as int) <= (args['ack']! as int));
    final rows = {for (final row in args['rows']! as List) row['id']: row};
    alarms.removeWhere((id, r) => jsonEncode(rows[id]) != jsonEncode(r['row']));
    for (final MapEntry(key: id, value: row) in rows.entries) {
      alarms.putIfAbsent(
        '$id',
        () => {'row': row, 'status': 'scheduled', 'at': 4000000000000},
      );
    }
    return {
      'events': events,
      'states': [
        for (final MapEntry(:key, :value) in alarms.entries)
          {
            'id': key,
            'occurrence': '$key-today',
            'status': value['status'],
            'at': value['at'],
          },
      ],
    };
  }

  /// What the phone does on its own, also while the app is closed.
  void deliver(String id, String status, int at) {
    alarms[id]!['status'] = status == 'snoozed' ? 'scheduled' : status;
    events.add({
      'seq': ++_seq,
      'schedule': id,
      'occurrence': '$id-today',
      'status': status,
      'at': at,
      'target': 1000,
    });
  }
}
