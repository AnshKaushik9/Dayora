import 'package:material_ui/material_ui.dart';

import '../notes/account_store.dart';
import '../reminders/pages.dart' show repeatLabel, stamp;
import 'conflicts.dart';
import 'reconcile.dart';
import 'sync_worker.dart' show Resolution;

/// One field in both versions, in words.
typedef Difference = ({String label, String local, String cloud, bool clash});

String? titleOf(Document? row) {
  for (final key in ['title', 'name', 'content', 'body', 'display_name']) {
    final text = '${row?[key] ?? ''}'.trim();
    if (text.isNotEmpty) return text.split('\n').first;
  }
  return null;
}

/// The name under which the user knows the record.
String nameOf(SyncConflict c) => switch (c.key.kind) {
  'note' || 'item' || 'membership' =>
    titleOf(c.note) ??
        (c.note?['kind'] == 'checklist'
            ? 'Untitled checklist'
            : 'Untitled note'),
  'preferences' => 'Theme',
  'delivery_preferences' => 'Alarm preferences',
  'profile' => 'Your name',
  'occurrence' => 'Reminder outcome',
  _ => titleOf(c.local) ?? titleOf(c.cloud) ?? 'Untitled',
};

String kindOf(SyncConflict c) => switch (c.key.kind) {
  _ when c.clash == Clash.order => 'Checklist · order of the items',
  'item' => 'Checklist item',
  'note' => c.note?['kind'] == 'checklist' ? 'Checklist' : 'Note',
  'membership' => 'Label of a note',
  'label' => 'Label',
  'schedule' => (c.local ?? c.cloud)?['type'] == 'alarm' ? 'Alarm' : 'Reminder',
  'occurrence' => 'Reminder',
  'profile' => 'Profile',
  _ => 'Settings',
};

IconData iconOf(SyncConflict c) => switch (c.key.kind) {
  _ when c.clash == Clash.order => Icons.swap_vert,
  'item' => Icons.checklist,
  'note' when c.note?['kind'] == 'checklist' => Icons.checklist,
  'note' => Icons.description_outlined,
  'label' || 'membership' => Icons.label_outline,
  'schedule' when c.local?['type'] == 'alarm' => Icons.alarm,
  'schedule' || 'occurrence' => Icons.notifications_outlined,
  'profile' => Icons.person_outline,
  _ => Icons.settings_outlined,
};

/// The record in the middle of a sentence.
String _thing(SyncConflict c) => switch (c.key.kind) {
  'item' => 'item',
  'note' when c.note?['kind'] == 'checklist' => 'checklist',
  'note' => 'note',
  'label' => 'label',
  'schedule' => c.local?['type'] == 'alarm' ? 'alarm' : 'reminder',
  _ => 'record',
};

String explanationOf(SyncConflict c) {
  final thing = _thing(c);
  return switch (c.clash) {
    Clash.edited => 'You changed this here, and another device changed the same thing in a different way.',
    Clash.trashed =>
      'Another device moved this $thing to Deleted. You have changed it here since you last synchronized.',
    Clash.gone =>
      'Another device deleted this $thing permanently. Your version is still on this device.',
    Clash.deletedHere =>
      'You deleted this $thing here, but another device has changed it since.',
    Clash.order => 'The same items were moved to different places here and on another device.',
    Clash.sameName =>
      'Another device created a label with this name, written differently.',
    Clash.refused when c.key.kind == 'label' && c.twin != null => 'Another label in the cloud already has this name. Choose a different name under Labels, or keep the cloud version.',
    Clash.refused =>
      'The cloud did not accept this change. It is still saved on this device.',
  };
}

String confirmationOf(SyncConflict c, Keep choice, {required bool online}) {
  final thing = _thing(c);
  if (choice == Keep.local) {
    final effect = switch (c.clash) {
      Clash.edited || Clash.refused =>
        'The cloud version is replaced by yours on all your devices.',
      Clash.trashed =>
        'The $thing leaves Deleted on all your devices and gets your changes.',
      Clash.gone =>
        'The original no longer exists, so your version is saved as a new $thing.',
      Clash.deletedHere =>
        c.compared.mine['gone'] == true && c.key.kind == 'note'
            ? 'The $thing is deleted permanently on all your devices, together with the newer changes.'
            : 'The $thing is deleted on all your devices, together with the newer changes.',
      Clash.order => 'The order in the cloud is replaced by yours.',
      Clash.sameName => 'The label is written like here on all your devices.',
    };
    return online
        ? effect
        : '$effect\n\nYou’re offline, so this happens when you reconnect. If the cloud version has changed by then, Dayora asks you again.';
  }
  final effect = switch (c.clash) {
    Clash.edited || Clash.refused =>
      'Your changes to this $thing on this device are discarded.',
    Clash.trashed =>
      'The $thing moves to Deleted here as well, and your changes to it are discarded.',
    Clash.gone => 'The $thing is removed from this device, with your changes.',
    Clash.deletedHere =>
      'The $thing comes back on this device with the newer changes.',
    Clash.order => 'Your order of the items is discarded.',
    Clash.sameName => 'Your notes use the label as it is written in the cloud.',
  };
  return online
      ? effect
      : '$effect\n\nYou’re offline, so nothing is discarded yet. When you reconnect, Dayora checks the cloud version first and asks you again if it has changed.';
}

String outcomeOf(Resolution result, Keep choice) => switch (result) {
  Resolution.confirmed => switch (choice) {
    Keep.local => 'Your version is now in the cloud',
    Keep.cloud => 'Now using the cloud version',
    Keep.both => 'Both versions are saved. Yours is a new copy.',
    Keep.merge => 'The merged version is now in the cloud',
  },
  Resolution.waiting =>
    'Your decision is saved. It is completed when Dayora reaches the cloud.',
  Resolution.changed => 'One of the versions has changed since. Nothing was decided. Please compare them again.',
  Resolution.settled => 'Both versions already match. Nothing was changed.',
};

const _labels = {
  'title': 'Title',
  'body': 'Text',
  'color_id': 'Colour',
  'pinned': 'Pin',
  'archived': 'Archive',
  'trashed': 'Deleted',
  'content': 'Text',
  'completed': 'Status',
  'position': 'Place in the list',
  'name': 'Name',
  'display_name': 'Name',
  'linked': 'Label',
  'appearance': 'Theme',
  'message': 'Note',
  'time': 'Time',
  'state': 'Outcome',
  'tone': 'Sound',
  'vibrate': 'Vibration',
  'stop': 'Stop method',
  'snooze': 'Snooze',
  'muted': 'Sound',
  'priority': 'Priority',
};
String labelOf(String field) => _labels[field] ?? 'Other settings';

/// Title first, then text, whatever was edited first.
List<String> inOrder(Iterable<String> fields) {
  final order = _labels.keys.toList();
  int place(String field) =>
      order.contains(field) ? order.indexOf(field) : order.length;
  return fields.toList()..sort((a, b) => place(a).compareTo(place(b)));
}

String _capital(String text) => text.isEmpty
    ? text
    : '${text[0].toUpperCase()}${text.substring(1).replaceAll('_', ' ')}';

/// One field, or the time of a schedule, as a person reads it.
String valueOf(BuildContext context, Document state, String field) {
  final value = state[field];
  if (field == 'time') {
    final at = DateTime.tryParse('${state['anchor']}');
    return [
      if (at != null) stamp(context, at.millisecondsSinceEpoch),
      repeatLabel(state),
      state['enabled'] == false ? 'Off' : 'On',
    ].join(' · ');
  }
  return switch ((field, value)) {
    ('pinned', final on) => on == true ? 'Pinned' : 'Not pinned',
    ('archived', final on) => on == true ? 'Archived' : 'Not archived',
    ('trashed', final on) => on == true ? 'In Deleted' : 'Not deleted',
    ('completed', final on) => on == true ? 'Checked' : 'Not checked',
    ('linked', final on) => on == true ? 'Added' : 'Not added',
    ('color_id', 'plain') => 'Default',
    ('color_id', 'gray') => 'Grey',
    ('color_id', final name) => _capital('$name'),
    ('snooze', final int minutes) => '$minutes min',
    (_, true) => 'On',
    (_, false) => 'Off',
    (_, null) => 'Not set',
    ('title' || 'body' || 'content' || 'message' || 'name', final text) =>
      '$text'.trim().isEmpty ? 'Empty' : '$text',
    (_, final other) => _capital('$other'),
  };
}

/// Leaves out the lines at the start and the end that both texts share, so that
/// a change far down in a long note can be seen.
(String, String) changedLines(String a, String b) {
  final x = a.split('\n'), y = b.split('\n');
  final shorter = x.length < y.length ? x.length : y.length;
  var start = 0, end = 0;
  while (start < shorter && x[start] == y[start]) {
    start++;
  }
  while (end < shorter - start &&
      x[x.length - 1 - end] == y[y.length - 1 - end]) {
    end++;
  }
  // One shared line on both sides shows where the change is.
  start = start > 1 ? start - 1 : 0;
  end = end > 1 ? end - 1 : 0;
  String part(List<String> lines) => [
    if (start > 0) '…',
    ...lines.sublist(start, lines.length - end),
    if (end > 0) '…',
  ].join('\n');
  return (part(x), part(y));
}

/// The fields that differ, and those that only the cloud changed.
({List<Difference> rows, List<String> kept}) compare(
  BuildContext context,
  SyncConflict c,
) {
  Difference whole(String local, String cloud) =>
      (label: '', local: local, cloud: cloud, clash: true);
  final compared = c.compared, kind = c.key.kind;
  if (c.clash == Clash.order) {
    String lines(List<String> names) => [
      for (final (i, name) in names.indexed)
        '${i + 1}. ${name.trim().isEmpty ? 'Empty item' : name}',
    ].join('\n');
    final (local, cloud) = changedLines(
      lines(c.localOrder),
      lines(c.cloudOrder),
    );
    return (rows: [whole(local, cloud)], kept: const []);
  }
  if (c.clash == Clash.sameName ||
      c.clash == Clash.refused && kind == 'label' && c.twin != null) {
    return (
      rows: [
        (
          label: 'Name',
          local: '${c.local?['name']}',
          cloud: '${(c.cloud ?? c.twin)?['name']}',
          clash: true,
        ),
      ],
      kept: const [],
    );
  }
  String group(String field) =>
      kind == 'schedule' && scheduleTime.contains(field) ? 'time' : field;
  final cloud = compared.cloud;
  // The latest values on this device, also of fields that nobody else changed.
  final local = {...?compared.base ?? cloud, ...compared.mine};
  String summary(Document? row) {
    final state = stateOf(kind, row) ?? const {};
    return [
      for (final field in ['title', 'content', 'name', 'message', 'body'])
        if ('${state[field] ?? ''}'.trim().isNotEmpty) '${state[field]}'.trim(),
      if (kind == 'schedule') valueOf(context, state, 'time'),
      for (final part in c.parts)
        if (part.key.kind == 'item')
          ends(part.command)
              ? '– Removed item'
              : '– ${titleOf(part.draft) ?? 'Empty item'}',
    ].join('\n');
  }

  String or(String text, String empty) => text.isEmpty ? empty : text;
  switch (c.clash) {
    case Clash.gone:
      return (
        rows: [whole(or(summary(c.local), 'No text'), 'Deleted permanently')],
        kept: const [],
      );
    case Clash.trashed:
      return (
        rows: [whole(or(summary(c.local), 'No text'), 'In Deleted')],
        kept: const [],
      );
    case Clash.refused when cloud == null:
      return (
        rows: [whole(or(summary(c.local), 'No text'), 'Not in the cloud')],
        kept: const [],
      );
    case Clash.deletedHere:
      final changed = {
        for (final field in compared.theirs)
          if (field != 'trashed') group(field),
      };
      return (
        rows: [
          whole(
            compared.mine['gone'] == true && kind == 'note'
                ? 'Deleted permanently'
                : 'Deleted',
            compared.base == null || changed.isEmpty
                ? or(summary(c.cloud), 'No text')
                : [
                    for (final field in changed)
                      '${labelOf(field)}: ${valueOf(context, cloud!, field)}',
                  ].join('\n'),
          ),
        ],
        kept: const [],
      );
    case _:
  }
  final here = {
    for (final field in compared.mine.keys)
      if (field != 'gone') group(field),
  };
  final rows = <Difference>[];
  for (final field in inOrder(here)) {
    if (field == 'position') continue;
    var a = valueOf(context, local, field);
    var b = valueOf(context, cloud!, field);
    if (a == b) continue;
    if (field == 'body') (a, b) = changedLines(a, b);
    rows.add((
      label: labelOf(field),
      local: a,
      cloud: b,
      clash: compared.clashes.contains(field),
    ));
  }
  if (rows.isEmpty) {
    rows.add(
      whole(
        or(summary(c.local), 'Changed'),
        or(summary(c.cloud), 'Not changed'),
      ),
    );
  }
  return (
    rows: rows,
    kept: {
      if (compared.base != null)
        for (final field in inOrder(compared.theirs))
          if (field != 'position' && !here.contains(group(field)))
            labelOf(group(field)),
    }.toList(),
  );
}
