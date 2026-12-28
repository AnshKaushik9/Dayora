import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../core/failures.dart';
import '../devices/alarm_device.dart';
import '../devices/sessions.dart';
import '../notes/account_store.dart';

const _channel = MethodChannel('dayora/schedules/v1');

Future<Document> nativeSchedule(
  String method, [
  Document args = const {},
]) async {
  final raw = await _channel.invokeMethod<String>(method, jsonEncode(args));
  return decodeDocument(raw!);
}

Future<bool> openSoundSettings() async {
  try {
    return await const MethodChannel('dayora/private_storage')
            .invokeMethod<bool>('openOnboardingPermission', {
              'permission': 'sound',
            }) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

bool canDeliver(Document row, bool rings) =>
    row['enabled'] == true &&
    row['deleted'] != true &&
    (row['type'] == 'alarm' ? rings : row['muted'] != true);

String? eventState(String status) => switch (status) {
  'posted' || 'playing' => 'delivered',
  'stopped' || 'dismissed' || 'timedOut' => 'dismissed',
  'snoozed' || 'completed' || 'missed' || 'cancelled' || 'blocked' => status,
  'busy' || 'interrupted' => 'missed',
  'serviceDenied' ||
  'notificationsDenied' ||
  'postFailed' ||
  'toneFailed' ||
  'playbackFailed' => 'blocked',
  _ => null,
};

/// What a delivery state means to the user, or null when nothing needs saying.
String? statusLabel(String status) => switch (eventState(status)) {
  'missed' => 'Missed',
  'blocked' => 'Alert blocked · check access',
  'snoozed' => 'Snoozed',
  _ => status == 'playing' ? 'Ringing' : null,
};

/// Native states in which an alarm has rung and was then ended.
const _ended = {'stopped', 'dismissed', 'timedOut'};

class Schedules {
  Schedules(this.store);
  final AccountStore store;
  final scope = const Uuid().v4();
  static final instances = Expando<Schedules>();
  Document info = {};
  final states = <String, Document>{};

  /// Every delivery Android knows about. After an undone completion a repeating
  /// reminder can have one today and one on its next day.
  final deliveries = <Document>[];

  /// For each reminder its time today and the one after, or its only time. This
  /// does not depend on notifications: muted reminders are part of the day too.
  Map<String, List<Document>> due = {};

  /// Whether the server's choice for alarms is this device.
  bool primary = false;

  /// Name and version of this device, for the list on the other devices.
  Document _about = {};

  /// Whether Android has told since the start what is ringing.
  bool _known = false;
  bool _running = false;
  bool _again = false;
  int _ack = 0;
  String? warning;
  String? openSchedule;

  /// Next time of a schedule: as set in Android, or for a reminder without a
  /// notification as planned.
  DateTime? nextAlert(Document row, DateTime now, Set<Object?> finished) {
    final id = row['id'], state = states[id];
    final at = state?['status'] == 'scheduled'
        ? state!['at']
        : due[id]
              ?.where((time) => !finished.contains(time['occurrence']))
              .map((time) => time['at']! as int)
              .where((at) => at > now.millisecondsSinceEpoch)
              .firstOrNull;
    return at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null;
  }

  static Future<void> revoke() async {
    await nativeSchedule('bind', {'owner': '', 'scope': const Uuid().v4()});
  }

  Future<void> start() async {
    instances[store] = this;
    final about = DeviceSessions.describe(store.owner);
    info = await nativeSchedule('bind', {'owner': store.owner, 'scope': scope});
    _about = await about;
    store.checkActive();
    store.addListener(refresh);
    // Stop and Snooze can come from a notification while the app is open.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') refresh();
    });
    final device = info['device']! as String;
    final key = NoteKey('device', device);
    if (await store.read(key) == null) {
      await store.edit(
        key,
        'device.save',
        {'active': true},
        {'id': device, 'active': true},
      );
    }
    refresh();
  }

  void refresh() {
    if (!store.active) return;
    if (_running) {
      _again = true;
      return;
    }
    unawaited(_run());
  }

  Future<void> _run() async {
    _running = true;
    final before = jsonEncode([
      deliveries,
      due,
      primary,
      warning,
      info['exact'],
      info['standard'],
    ]);
    try {
      final choice = await AlarmDevice.read(store);
      final key = NoteKey('device', info['device']! as String);
      final device = await store.read(key);
      primary = choice?.device == key.id && device?['active'] == true;
      final delivery = await readDeliveryPreferences(store);
      final rows = await store.list('schedule');
      final history = await store.list('occurrence');
      // The device that rang until now goes on until the chosen one confirms,
      // so a transfer to a phone that is offline or closed loses no alarm.
      final rang = !primary && choice != null && device?['rings'] == true;
      final holds =
          rang &&
          !choice.confirmed(await store.read(NoteKey('device', choice.device)));
      final ringing = rang ? _ringing(rows, history) : const <Object?>{};
      // What is ringing is only known after the first answer of Android.
      final asks = rang && !holds && !_known;
      store.checkActive();
      final wanted = [
        for (final row in rows)
          if (canDeliver(
                row,
                primary || holds || asks || ringing.contains(row['id']),
              ) &&
              device?['active'] == true &&
              (row['type'] != 'reminder' ||
                  delivery['reminders_enabled'] != false))
            {
              for (final key in fields)
                if (row.containsKey(key)) key: row[key],
              'id': row['id'],
            },
      ];
      final day = DateTime.now();
      final result = await nativeSchedule('sync', {
        'owner': store.owner,
        'scope': scope,
        'rows': wanted,
        'completed': {
          for (final event in history)
            if (event['state'] == 'completed') event['id']! as String: true,
        },
        'ack': _ack,
        'day': {
          'from': DateTime(day.year, day.month, day.day).millisecondsSinceEpoch,
          'to': DateTime(
            day.year,
            day.month,
            day.day + 1,
          ).millisecondsSinceEpoch,
          'rows': [
            for (final row in rows)
              if (row['type'] == 'reminder' && row['deleted'] != true)
                {
                  for (final key in [
                    'id',
                    'anchor',
                    'zone',
                    'repeat',
                    'days',
                    'enabled',
                  ])
                    key: row[key],
                },
          ],
        },
      });
      store.checkActive();
      info = result;
      if (result['open'] is String) {
        openSchedule = result['open']! as String;
        store.changed();
      }
      due = {
        for (final entry in (result['due'] as Map? ?? {}).entries)
          entry.key as String: [
            for (final time in entry.value as List)
              Map<String, Object?>.from(time as Map),
          ],
      };
      states.clear();
      deliveries.clear();
      for (final item in result['states'] as List) {
        final state = Map<String, Object?>.from(item as Map);
        deliveries.add(state);
        final id = state['id']! as String;
        if ((states[id]?['at'] as int? ?? 0) < (state['at']! as int)) {
          states[id] = state;
        }
      }
      for (final item in result['events'] as List) {
        final event = Map<String, Object?>.from(item as Map);
        await _event(event);
        _ack = event['seq']! as int;
      }
      await _finishOnce(wanted);
      await _reopenLater(history, day);
      _known = true;
      if (asks) {
        _again = true;
      } else if (device != null) {
        await _report(
          key,
          device,
          choice,
          rings: primary || holds || ringing.isNotEmpty,
        );
      }
      warning = null;
    } catch (error) {
      reportFailure('scheduling', error);
      warning = info['exact'] == false || info['alarm'] == false
          ? 'Couldn’t schedule your alarms and reminders. Check your alarm permissions.'
          : 'Couldn’t schedule your alarms and reminders on this device. Pull down to try again.';
      states.clear();
      deliveries.clear();
      _known = false;
    } finally {
      _running = false;
      if (store.active &&
          before !=
              jsonEncode([
                deliveries,
                due,
                primary,
                warning,
                info['exact'],
                info['standard'],
              ])) {
        store.changed();
      }
      if (_again) {
        _again = false;
        refresh();
      }
    }
  }

  /// Alarms that ring on this device right now, are due or were snoozed here.
  Set<Object?> _ringing(List<Document> rows, List<Document> history) {
    final alarms = {
      for (final row in rows)
        if (row['type'] == 'alarm') row['id'],
    };
    final snoozed = {
      for (final event in history)
        if (event['state'] == 'snoozed') event['id'],
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    return {
      for (final d in deliveries)
        if (alarms.contains(d['id']) &&
            (d['status'] == 'starting' ||
                d['status'] == 'playing' ||
                d['status'] == 'scheduled' &&
                    ((d['at']! as int) <= now ||
                        snoozed.contains(d['occurrence']))))
          d['id'],
    };
  }

  /// Tells the other devices what this one has carried out. Only written after
  /// Android has taken over the alarms, and only when something is different.
  Future<void> _report(
    NoteKey key,
    Document device,
    AlarmDevice? choice, {
    required bool rings,
  }) async {
    final report = {
      for (final field in ['name', 'label', 'kind', 'os', 'app', 'hardware'])
        field: ?_about[field],
      // A device that still rings for another one has not carried it out yet.
      'applied': primary || !rings
          ? '${choice?.version ?? 0}'
          : device['applied'] ?? '0',
      'rings': rings,
      'ready': info['exact'] != false && info['alarm'] != false,
    };
    if (report.entries.every((field) => device[field.key] == field.value)) {
      return;
    }
    await store.edit(key, 'device.save', {
      'active': device['active'] == true,
      ...report,
    }, report);
  }

  /// Turns off alarms set to ring once that have rung and been ended.
  ///
  /// Android drops a delivery record as soon as its schedule changes, so an
  /// ended record belongs to exactly the row in [sent]. The row is compared
  /// again here in case it was edited meanwhile. Nothing depends on seeing the
  /// event live: the record is still there after a restart.
  Future<void> _finishOnce(List<Document> sent) async {
    for (final row in sent) {
      if (row['type'] != 'alarm' ||
          row['repeat'] != 'ONCE' ||
          !_ended.contains(states[row['id']]?['status'])) {
        continue;
      }
      await store.atomic(() async {
        final key = NoteKey('schedule', row['id']! as String);
        final now = await store.read(key);
        if (now == null || now['deleted'] == true) return;
        for (final field in fields) {
          if (jsonEncode(now[field]) != jsonEncode(row[field])) return;
        }
        await save(store, {...now, 'enabled': false});
      });
    }
  }

  /// Only a reminder of today can be completed. One that was completed days
  /// ahead, which earlier versions allowed, becomes pending again.
  Future<void> _reopenLater(List<Document> history, DateTime now) async {
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    for (final e in history) {
      final at = e['at'], target = e['target'];
      if (e['state'] == 'completed' &&
          at is int &&
          target is int &&
          at < target &&
          // After the clock is set back, a real completion lies ahead too.
          at <= now.millisecondsSinceEpoch &&
          target >= tomorrow.millisecondsSinceEpoch) {
        await reopen(
          NoteKey('occurrence', e['id']! as String, e['parent']! as String),
        );
      }
    }
  }

  /// Withdraws every completion of a reminder that is moved to another date.
  ///
  /// The server only lets a completion change into an open state, so each one
  /// is taken back first. A cancelled occurrence is not shown or counted.
  static Future<void> clearCompletions(AccountStore store, String id) =>
      store.atomic(() async {
        final now = DateTime.now().millisecondsSinceEpoch;
        for (final e in await store.list('occurrence', parent: id)) {
          if (e['state'] != 'completed') continue;
          final key = NoteKey('occurrence', e['id']! as String, id);
          final data = {'at': now, 'target': e['target']};
          await _write(store, key, {
            ...data,
            'state': 'scheduled',
          }, reopen: true);
          await _write(store, key, {...data, 'state': 'cancelled'});
        }
      });

  Future<void> _event(Document e) async {
    final status = eventState(e['status']! as String);
    if (status == null) return;
    final id = e['schedule']! as String;
    final row = await store.read(NoteKey('schedule', id));
    if (row == null || row['deleted'] == true) return;
    final key = NoteKey('occurrence', e['occurrence']! as String, id);
    final prior = await store.read(key);
    if (prior?['state'] == 'completed' ||
        (prior?['at'] as int? ?? 0) >= (e['at']! as int)) {
      return;
    }
    // Editing or pausing a reminder withdraws its notification. What was
    // already due stays unfinished.
    if (status == 'cancelled' &&
        prior != null &&
        row['type'] == 'reminder' &&
        (e['target']! as int) <= (e['at']! as int)) {
      return;
    }
    await outcome(key, status, e['at']! as int, e['target']! as int);
  }

  Future<void> outcome(NoteKey key, String status, int at, int target) async {
    final prior = status == 'completed' ? await store.read(key) : null;
    // Completing twice must not lose the state that Undo returns to.
    if (prior?['state'] == 'completed') return;
    await _write(store, key, {
      'state': status,
      'at': at,
      'target': target,
      'before': ?prior?['state'],
    });
  }

  /// Takes a completion back. Android schedules it again if it is still due.
  Future<void> reopen(NoteKey key) async {
    final row = await store.read(key);
    if (row == null || row['state'] != 'completed') return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final target = row['target'] as int? ?? now;
    final before = row['before'] as String?;
    await _write(store, key, {
      'state': target > now
          ? 'scheduled'
          // It was completed early and its time has passed since.
          : before == null || before == 'scheduled'
          ? 'delivered'
          : before,
      'at': now,
      'target': target,
    }, reopen: true);
  }

  static Future<void> _write(
    AccountStore store,
    NoteKey key,
    Document outcome, {
    bool reopen = false,
  }) async {
    final data = {...outcome, 'device': instances[store]?.info['device']};
    await store.edit(
      key,
      'occurrence.save',
      // The server keeps a completion unless it is taken back on purpose.
      {...data, if (reopen) 'reopen': true},
      {'before': null, ...data, 'id': key.id, 'parent': key.parent},
    );
  }

  /// Turns a schedule on or off and leaves everything else as it is stored now.
  ///
  /// A single alarm whose time has passed is set for the next time the clock
  /// shows it. Otherwise it would be on and never ring. Returns that time.
  static Future<DateTime?> enable(
    AccountStore store,
    String id,
    bool on,
    DateTime now,
  ) => store.atomic(() async {
    final row = await store.read(NoteKey('schedule', id));
    if (row == null || row['deleted'] == true) return null;
    final time = DateTime.tryParse(row['anchor'] as String? ?? '');
    DateTime? moved;
    if (on &&
        row['type'] == 'alarm' &&
        row['repeat'] == 'ONCE' &&
        time != null &&
        !time.isAfter(now)) {
      moved = DateTime(now.year, now.month, now.day, time.hour, time.minute);
      if (!moved.isAfter(now)) {
        moved = DateTime(
          now.year,
          now.month,
          now.day + 1,
          time.hour,
          time.minute,
        );
      }
    }
    await save(store, {
      ...row,
      'enabled': on,
      if (moved != null) ...{
        'anchor': moved.toIso8601String().substring(0, 16),
        'zone': instances[store]?.info['zone'] ?? row['zone'],
      },
    });
    return moved;
  });

  static const fields = [
    'title',
    'message',
    'type',
    'anchor',
    'zone',
    'repeat',
    'days',
    'enabled',
    'muted',
    'priority',
    'tone',
    'vibrate',
    'stop',
    'snooze',
  ];
  static Future<void> save(AccountStore store, Document row) async {
    final body = {
      for (final key in fields)
        if (row.containsKey(key)) key: row[key],
    };
    final id = row['id']! as String;
    await store.edit(NoteKey('schedule', id), 'schedule.save', body, {
      ...body,
      'id': id,
    });
  }
}

Future<Document> readDeliveryPreferences(AccountStore store) async =>
    await store.read(NoteKey('delivery_preferences', store.owner)) ?? {};

Future<void> updateDeliveryPreferences(
  AccountStore store,
  Document changes,
) async {
  final current = await readDeliveryPreferences(store);
  final merged = {...current, ...changes};
  final data = {
    for (final key in [
      'tone',
      'vibrate',
      'stop',
      'snooze',
      'reminders_enabled',
    ])
      if (merged.containsKey(key)) key: merged[key],
  };
  await store.edit(
    NoteKey('delivery_preferences', store.owner),
    'delivery_preferences.save',
    data,
    {...data, 'id': store.owner},
  );
}
