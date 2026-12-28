import 'dart:convert';

import '../notes/account_store.dart';

/// What becomes of changes that another device overtook.
enum Verdict {
  /// The cloud already has them, or they have no effect any more.
  settled,

  /// They fit onto the newer cloud version.
  merge,

  /// Only the user can decide.
  ask,
}

/// Commands after which a record is gone.
bool ends(String command) => const {
  'note.purge',
  'item.remove',
  'label.remove',
  'schedule.delete',
}.contains(command);

/// When a schedule rings. These fields only make sense together.
const scheduleTime = {'type', 'anchor', 'zone', 'repeat', 'days', 'enabled'};

String _group(String kind, String field) => switch (kind) {
  'schedule' when scheduleTime.contains(field) => 'time',
  _ => field,
};

bool sameValue(Object? a, Object? b) =>
    (a ?? '') == '' && (b ?? '') == '' || jsonEncode(a) == jsonEncode(b);

/// The fields of a record that can be compared, or null when it is gone.
Document? stateOf(String kind, Document? row) {
  if (row == null || row['retired'] == true || row['deleted'] == true) {
    return null;
  }
  return switch (kind) {
    'note' => {
      'title': row['title'] ?? '',
      'body': row['body'] ?? '',
      'color_id': row['color_id'] ?? 'plain',
      'pinned': row['pinned'] == true,
      'archived': row['archived_at'] != null,
      'trashed': row['trashed_at'] != null,
    },
    'item' => {
      'content': row['content'] ?? '',
      'completed': row['completed'] == true,
      'position': row['position'],
    },
    'label' => {'name': '${row['name'] ?? ''}'.trim()},
    'membership' => {'linked': row['linked'] == true},
    'profile' => {'display_name': row['display_name']},
    'preferences' => {'appearance': row['appearance']},
    'occurrence' => {'state': row['state']},
    _ => {
      for (final field in row.entries)
        if (!const {
          'account_id',
          'id',
          'parent',
          'version',
          'updated_at',
        }.contains(field.key))
          field.key: field.value,
    },
  };
}

/// What one change sets, named like the fields of [stateOf].
Document changeOf(PendingEdit edit) => switch (edit.command) {
  'note.trash' => {'trashed': true},
  'note.restore' => {'trashed': false},
  'membership.link' => {'linked': true},
  'membership.unlink' => {'linked': false},
  'occurrence.save' => {'state': edit.body['state']},
  final command when ends(command) => {'gone': true},
  _ => {
    for (final field in edit.body.entries)
      if (!const {'reopen', 'confirm_transfer'}.contains(field.key) &&
          !(field.key == 'kind' && edit.key.kind == 'note'))
        field.key: field.value,
  },
};

/// The state [first] was made on, or null when that is not known.
Document? _baseOf(PendingEdit first) {
  final kind = first.key.kind;
  if (first.base case final known?) return stateOf(kind, known);
  if (first.expected != null) return null;
  return switch (kind) {
    'membership' => const {'linked': false},
    'delivery_preferences' => const {},
    // The cloud can only have such a record from this very change.
    'note' ||
    'item' ||
    'label' ||
    'schedule' => stateOf(kind, {...first.draft}..remove('deleted')),
    _ => null,
  };
}

/// Compares the changes of this device to one record with its cloud version.
class Comparison {
  Comparison._(
    this.kind,
    this.base,
    this.mine,
    this.cloud,
    this.parts,
    this._yields,
  );

  factory Comparison(
    String kind,
    List<PendingEdit> edits,
    Document? cloud, {
    bool parts = false,
  }) {
    final base = edits.isEmpty ? null : _baseOf(edits.first);
    final mine = <String, Object?>{};
    for (final edit in edits) {
      mine.addAll(changeOf(edit));
    }
    if (base != null) {
      mine.removeWhere((key, v) => key != 'gone' && sameValue(v, base[key]));
    }
    final state = stateOf(kind, cloud);
    var yields = false;
    if (kind == 'schedule' && base != null && state != null) {
      final here = mine.keys.where(scheduleTime.contains).toSet();
      final there = {
        for (final key in scheduleTime)
          if (!sameValue(base[key], state[key])) key,
      };
      yields = _ranOut(base, there, state);
      if (there.isNotEmpty && _ranOut(base, here, mine)) {
        mine.remove('enabled');
      } else if (here.isNotEmpty) {
        // Parts of two different times make a time that nobody chose.
        for (final key in scheduleTime) {
          mine.putIfAbsent(key, () => base[key]);
        }
      }
    }
    return Comparison._(kind, base, mine, state, parts, yields);
  }

  /// A single alarm that has rung turns itself off. That is nobody's decision,
  /// so it gives way to a new time.
  static bool _ranOut(Document base, Set<String> changed, Document after) {
    final anchor = DateTime.tryParse('${base['anchor']}');
    return changed.length == 1 &&
        changed.single == 'enabled' &&
        after['enabled'] == false &&
        base['repeat'] == 'ONCE' &&
        anchor != null &&
        anchor.isBefore(DateTime.now());
  }

  final String kind;
  final Document? base, cloud;

  /// The fields changed on this device, with their latest value.
  final Document mine;

  /// Items or labels of this note were changed here as well.
  final bool parts;

  /// The cloud only noted that a single alarm has rung.
  final bool _yields;

  /// The fields changed in the cloud. Without a known [base] this names every
  /// changed field that differs.
  late final Set<String> theirs = switch ((base, cloud)) {
    (_, null) => const {},
    (null, final cloud?) => {
      for (final MapEntry(:key, :value) in mine.entries)
        // A switch changed here had the other position before.
        if ((value is! bool || kind == 'schedule') &&
            !sameValue(value, cloud[key]))
          key,
    },
    (final base?, final cloud?) => {
      for (final key in {...base.keys, ...cloud.keys})
        if (!sameValue(base[key], cloud[key])) key,
    },
  };

  /// The fields, or groups of fields, that both sides set differently.
  late final Set<String> clashes = () {
    final cloud = this.cloud;
    // Contract: preferences follow the change that reaches the server last.
    if (cloud == null ||
        const {'preferences', 'delivery_preferences'}.contains(kind)) {
      return const <String>{};
    }
    final changed = {for (final key in theirs) _group(kind, key)};
    final result = <String>{};
    for (final field in mine.keys) {
      final group = _group(kind, field);
      if (const {'gone', 'trashed'}.contains(field) ||
          !changed.contains(group)) {
        continue;
      }
      if (group == 'time' && _yields) continue;
      final differs = {...cloud.keys, ...mine.keys}.any(
        (key) =>
            _group(kind, key) == group &&
            !sameValue(localValue(key), cloud[key]),
      );
      if (differs) result.add(group);
    }
    return result;
  }();

  Object? localValue(String field) =>
      mine.containsKey(field) ? mine[field] : (base ?? cloud)?[field];

  /// The cloud version with the changes of this device on top.
  Document get merged => {...?cloud, ...mine}..remove('gone');

  /// Whether something would be lost without the changes of this device. The
  /// place in a list or a deletion alone means nothing for a deleted record.
  bool get matters =>
      parts ||
      mine.entries.any(
        (change) => switch (change) {
          MapEntry(key: 'position' || 'gone') => false,
          MapEntry(key: 'trashed', value: true) => false,
          MapEntry(key: 'linked', value: false) => false,
          MapEntry(key: 'enabled', value: false) => false,
          _ => true,
        },
      );

  late final Verdict verdict = () {
    final cloud = this.cloud;
    if (cloud == null) {
      return mine['gone'] == true || !matters ? Verdict.settled : Verdict.ask;
    }
    final trashed = cloud['trashed'] == true;
    if (mine['gone'] == true || mine['trashed'] == true && !trashed) {
      // Deleted here. That stands unless the cloud has something new.
      final news = {...theirs}..remove('position');
      if (trashed) news.remove('trashed');
      if (cloud['enabled'] == false) news.remove('enabled');
      return base != null && news.isEmpty ? Verdict.merge : Verdict.ask;
    }
    if (trashed && base?['trashed'] != true && mine['trashed'] != true) {
      return matters ? Verdict.ask : Verdict.settled;
    }
    if (clashes.isNotEmpty) return Verdict.ask;
    final done = mine.entries.every((e) => sameValue(e.value, cloud[e.key]));
    return done && !(trashed && parts) ? Verdict.settled : Verdict.merge;
  }();
}

typedef Step = (String command, Document body);

/// The commands that bring the [changes] into the [cloud] version of a record,
/// in an order the server accepts. Changes to the parts of a note belong
/// between `open` and `close`.
({List<Step> open, List<Step> close}) stepsFor(
  String kind,
  Document cloud,
  Document changes, {
  required bool parts,
  required PendingEdit? last,
}) {
  final gone = changes['gone'] == true;
  final sets = {
    for (final MapEntry(:key, :value) in changes.entries)
      if (key != 'gone' && key != 'trashed' && !sameValue(value, cloud[key]))
        key: value,
  };
  List<Step> one(String command, Document body) =>
      sets.isEmpty ? const [] : [(command, body)];
  if (kind != 'note') {
    final steps = switch (kind) {
      'item' =>
        gone
            ? [('item.remove', <String, Object?>{})]
            : one('item.update', sets),
      'label' =>
        gone
            ? [('label.remove', <String, Object?>{})]
            : one('label.update', sets),
      'schedule' =>
        gone
            ? [('schedule.delete', <String, Object?>{})]
            : one('schedule.save', {...cloud, ...sets}),
      'membership' => one(
        sets['linked'] == true ? 'membership.link' : 'membership.unlink',
        {},
      ),
      'profile' || 'preferences' => one('$kind.update', sets),
      'delivery_preferences' => one('$kind.save', {...cloud, ...sets}),
      _ => [(last!.command, last.body)],
    };
    return (open: steps, close: const []);
  }
  final text = {
    for (final key in ['title', 'body', 'color_id'])
      if (sets.containsKey(key)) key: sets[key],
  };
  final trashed = cloud['trashed'] == true;
  if (gone) {
    return (
      open: const [],
      close: [if (!trashed) ('note.trash', {}), ('note.purge', {})],
    );
  }
  final trash = (changes['trashed'] ?? trashed) == true;
  final reopen = trashed && (sets.isNotEmpty || parts || !trash);
  return (
    open: [
      if (reopen) ('note.restore', {}),
      if (text.isNotEmpty) ('note.update', text),
      if (sets.containsKey('pinned')) ('note.pin', {'pinned': sets['pinned']}),
      if (sets.containsKey('archived'))
        ('note.archive', {'archived': sets['archived']}),
    ],
    close: [if (trash && (reopen || !trashed)) ('note.trash', {})],
  );
}

/// The stored [row] after one command. Times that only the server can set are
/// taken from [local], this device's own version.
Document projected(Document row, Step step, Document? local) {
  final (command, body) = step;
  String now(String key) =>
      local?[key] as String? ?? DateTime.now().toUtc().toIso8601String();
  return {
    ...row,
    for (final MapEntry(:key, :value) in body.entries)
      if (!const {'archived', 'reopen', 'confirm_transfer'}.contains(key))
        key: value,
    ...switch (command) {
      'note.archive' => {
        'archived_at': body['archived'] == true ? now('archived_at') : null,
      },
      'note.trash' => {'trashed_at': now('trashed_at'), 'purge_after': null},
      'note.restore' => {'trashed_at': null, 'purge_after': null},
      'membership.link' => {'linked': true},
      'membership.unlink' => {'linked': false},
      'schedule.delete' => {'deleted': true, 'enabled': false},
      _ => const <String, Object?>{},
    },
  };
}

/// Holds back changes that need an earlier one that could not be sent.
/// Everything else goes on.
class Held {
  final _records = <String>{};
  final _notes = <String>{}, _parts = <String>{}, _labels = <String>{};
  final _schedules = <String>{}, _devices = <String>{};

  void add(PendingEdit edit) {
    final key = edit.key;
    _records.add(key.path);
    switch (edit.command) {
      case 'note.create' || 'note.restore' || 'note.trash' || 'note.purge':
        _notes.add(key.id);
      case 'label.create':
        _labels.add(key.id);
      case 'schedule.save' when edit.expected == null:
        _schedules.add(key.id);
      case 'device.save':
        _devices.add(key.id);
      default:
        if (key.kind == 'item' || key.kind == 'membership') {
          _parts.add(key.parent);
        }
    }
  }

  bool holds(PendingEdit edit) {
    final key = edit.key;
    return _records.contains(key.path) ||
        switch (key.kind) {
          'item' => _notes.contains(key.parent),
          'membership' =>
            _notes.contains(key.parent) || _labels.contains(key.id),
          'occurrence' => _schedules.contains(key.parent),
          'assignment' => _devices.contains(edit.body['device']),
          // The parts of a note can no longer be changed after these.
          _ =>
            const {'note.trash', 'note.purge'}.contains(edit.command) &&
                _parts.contains(key.id),
        };
  }
}
