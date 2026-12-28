import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/palette.dart';
import '../../shared/live.dart';
import '../../shared/prompt.dart';
import '../../shared/surface.dart';
import 'account_store.dart';

export '../../shared/prompt.dart' show confirmAction;

String _text(Document row, String key) => row[key] as String? ?? '';
String _time() => DateTime.now().toUtc().toIso8601String();
const _uuid = Uuid();

/// Opens the editor for a new note. Nothing is stored until it has content.
void startNote(BuildContext context, String kind) =>
    context.go('/notes/edit/${_uuid.v4()}?new=$kind');

Future<String> createNote(
  AccountStore store, {
  String? id,
  String kind = 'text',
  String title = '',
  String body = '',
  String color = 'plain',
  bool pinned = false,
}) async {
  id ??= _uuid.v4();
  await store.edit(
    NoteKey('note', id),
    'note.create',
    {
      'kind': kind,
      'title': title,
      'body': body,
      if (color != 'plain') 'color_id': color,
      if (pinned) 'pinned': pinned,
    },
    {
      'note_id': id,
      'kind': kind,
      'title': title,
      'body': body,
      'color_id': color,
      'pinned': pinned,
      'updated_at': _time(),
      'created_at': _time(),
    },
  );
  return id;
}

/// Takes one note back out of the archive unless that already happened.
Future<void> undoArchive(AccountStore store, String id) async {
  final key = NoteKey('note', id);
  final row = await store.read(key);
  if (row == null || row['archived_at'] == null || row['trashed_at'] != null) {
    return;
  }
  await store.edit(
    key,
    'note.archive',
    {'archived': false},
    {'archived_at': null, 'updated_at': _time()},
  );
}

/// Saves a label. Returns a message when the name cannot be used.
Future<String?> saveLabel(AccountStore store, String text, {String? id}) async {
  final name = text.trim();
  if (name.isEmpty) return 'Enter a label name.';
  if (name.runes.length > 80) return 'Use 80 characters or fewer.';
  try {
    return await store.atomic(() async {
      final key = name.toLowerCase();
      for (final label in await store.list('label')) {
        final other = _text(label, 'name');
        if (label['label_id'] == id) {
          if (other == name) return null;
        } else if (other.trim().toLowerCase() == key) {
          return 'You already have a label with this name.';
        }
      }
      final target = id ?? _uuid.v4();
      await store.edit(
        NoteKey('label', target),
        id == null ? 'label.create' : 'label.update',
        {'name': name},
        {'label_id': target, 'name': name},
      );
      return null;
    });
  } catch (_) {
    return 'Couldn’t save this label. Please try again.';
  }
}

int _byPosition(Document a, Document b) {
  BigInt at(Document row) =>
      BigInt.tryParse(_text(row, 'position')) ?? BigInt.zero;
  final result = at(a).compareTo(at(b));
  return result == 0
      ? _text(a, 'item_id').compareTo(_text(b, 'item_id'))
      : result;
}

/// Checklist items of every note, in order.
Map<Object?, List<Document>> itemsByNote(List<Document> items) {
  final result = <Object?, List<Document>>{};
  for (final item in items) {
    (result[item['note_id']] ??= []).add(item);
  }
  for (final list in result.values) {
    list.sort(_byPosition);
  }
  return result;
}

int labelOrder(Document a, Document b) =>
    _text(a, 'name').toLowerCase().compareTo(_text(b, 'name').toLowerCase());

String countNotes(int n) => n == 1 ? '1 note' : '$n notes';

/// Archives, unarchives or deletes notes and offers to take it back.
/// Returns false when nothing was changed.
Future<bool> moveNotes(
  ScaffoldMessengerState host,
  AccountStore store,
  List<String> ids, {
  required String command,
  bool archived = true,
  VoidCallback? onUndo,
}) async {
  final trash = command == 'note.trash';
  final List<NoteMove> moves;
  try {
    moves = await store.moveNotes(
      ids,
      command,
      trash ? {} : {'archived': archived},
      {
        if (trash) ...{'trashed_at': _time(), 'purge_after': null},
        if (!trash) 'archived_at': archived ? _time() : null,
        'updated_at': _time(),
      },
    );
  } catch (_) {
    if (store.active) {
      showNotice(host, 'Couldn’t save this change. Please try again.');
    }
    return false;
  }
  if (!store.active || moves.isEmpty) return moves.isNotEmpty;
  final subject = moves.length == 1 ? 'Note' : '${moves.length} notes';
  showNotice(
    host,
    trash
        ? '$subject moved to Deleted'
        : archived
        ? '$subject archived'
        : '$subject unarchived',
    duration: const Duration(seconds: 6),
    action: 'Undo',
    onAction: () async {
      if (!store.active) return;
      onUndo?.call();
      try {
        await store.undoMoves(moves);
      } catch (_) {
        if (store.active) {
          showNotice(host, 'Couldn’t undo this change. Please try again.');
        }
      }
    },
  );
  return true;
}

Future<void> pinNotes(AccountStore store, List<String> ids, bool pinned) =>
    _updateNotes(store, ids, 'note.pin', 'pinned', pinned);

Future<void> colorNotes(
  AccountStore store,
  List<String> ids,
  NoteColor color,
) => _updateNotes(store, ids, 'note.update', 'color_id', color.name);

Future<void> _updateNotes(
  AccountStore store,
  List<String> ids,
  String command,
  String field,
  Object value,
) => store.atomic(() async {
  for (final id in ids) {
    final key = NoteKey('note', id);
    final note = await store.read(key);
    if (note == null || note['trashed_at'] != null || note[field] == value) {
      continue;
    }
    await store.edit(
      key,
      command,
      {field: value},
      {field: value, 'updated_at': _time()},
    );
  }
});

/// Copies notes with their colour, labels, items and pictures. Copies are not
/// pinned.
Future<void> copyNotes(AccountStore store, List<String> ids) async {
  final copies = await _copyNotes(store, ids);
  final images = store.images;
  if (images == null) return;
  for (final MapEntry(key: id, value: copy) in copies.entries) {
    await images.add(copy, images.of(id));
  }
  store.changed();
}

Future<Map<String, String>> _copyNotes(AccountStore store, List<String> ids) =>
    store.atomic(() async {
      final copies = <String, String>{};
      for (final id in ids) {
        final note = await store.read(NoteKey('note', id));
        if (note == null || note['trashed_at'] != null) continue;
        copies[id] = await copyNote(
          store,
          note,
          await store.list('item', parent: id),
          [
            for (final pair in await store.list('membership', parent: id))
              if (pair['linked'] == true) _text(pair, 'label_id'),
          ],
        );
      }
      return copies;
    });

/// Saves [note] with its [items] and [labels] as a new note. A [whole] copy is
/// pinned and archived like the original.
Future<String> copyNote(
  AccountStore store,
  Document note,
  List<Document> items,
  List<String> labels, {
  bool whole = false,
}) async {
  final copy = await createNote(
    store,
    kind: note['kind'] == 'checklist' ? 'checklist' : 'text',
    title: _text(note, 'title'),
    body: _text(note, 'body'),
    color: note['color_id'] as String? ?? 'plain',
    pinned: whole && note['pinned'] == true,
  );
  for (final (i, item) in ([...items]..sort(_byPosition)).indexed) {
    final values = {
      'content': _text(item, 'content'),
      'position': '${(i + 1) * 1024}',
      'completed': item['completed'] == true,
    };
    final target = _uuid.v4();
    await store.edit(NoteKey('item', target, copy), 'item.create', values, {
      ...values,
      'item_id': target,
      'note_id': copy,
    });
  }
  for (final label in labels) {
    await linkLabel(store, copy, label, true);
  }
  if (whole && note['archived_at'] != null) {
    await store.edit(
      NoteKey('note', copy),
      'note.archive',
      {'archived': true},
      {'archived_at': note['archived_at']},
    );
  }
  return copy;
}

Future<void> linkLabel(
  AccountStore store,
  String note,
  String label,
  bool linked,
) => store.edit(
  NoteKey('membership', label, note),
  linked ? 'membership.link' : 'membership.unlink',
  {},
  {'note_id': note, 'label_id': label, 'linked': linked},
);

/// Adds or removes one label on several notes.
Future<void> labelNotes(
  AccountStore store,
  List<String> ids,
  String label,
  bool linked,
) => store.atomic(() async {
  for (final id in ids) {
    final pair = await store.read(NoteKey('membership', label, id));
    if ((pair?['linked'] == true) != linked) {
      await linkLabel(store, id, label, linked);
    }
  }
});

/// Plain text of notes for other apps.
Future<String> notesAsText(AccountStore store, List<String> ids) async {
  final parts = <String>[];
  for (final id in ids) {
    final note = await store.read(NoteKey('note', id));
    if (note == null) continue;
    final items = [
      for (final item in await store.list('item', parent: id))
        if (hasContent(_text(item, 'content'))) item,
    ]..sort(_byPosition);
    parts.add(
      [
        if (hasContent(_text(note, 'title'))) _text(note, 'title'),
        if (note['kind'] != 'checklist' && hasContent(_text(note, 'body')))
          _text(note, 'body'),
        if (note['kind'] == 'checklist' && items.isNotEmpty)
          [
            for (final item in items)
              '[${item['completed'] == true ? 'x' : ' '}] ${_text(item, 'content')}',
          ].join('\n'),
      ].join('\n\n'),
    );
  }
  return parts.where(hasContent).join('\n\n\n');
}

/// Opens the Android share sheet. Nothing leaves the app before a choice there.
Future<void> sendText(String text) =>
    const MethodChannel('dayora/private_storage')
        .invokeMethod<void>('shareText', {'text': text});

const _colorNames = {NoteColor.plain: 'Default', NoteColor.gray: 'Grey'};

/// "Note colour" sheet. [current] is null when the notes differ.
Future<NoteColor?> pickNoteColor(
  BuildContext context,
  String? current,
) => showDaySheet<NoteColor>(context, (sheet) {
  final p = sheet.palette;
  return SheetFrame(
    title: 'Note colour',
    children: [
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final color in NoteColor.values)
            _Swatch(
              name:
                  _colorNames[color] ??
                  '${color.name[0].toUpperCase()}${color.name.substring(1)}',
              style: p.noteStyle(color),
              plain: color == NoteColor.plain,
              selected: color.name == current,
              onTap: () {
                if (ModalRoute.of(sheet)!.isCurrent) {
                  Navigator.pop(sheet, color);
                }
              },
            ),
        ],
      ),
    ],
  );
});

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.name,
    required this.style,
    required this.plain,
    required this.selected,
    required this.onTap,
  });
  final String name;
  final NoteStyle style;
  final bool plain, selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: name,
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: name,
        child: Material(
          color: style.fill,
          shape: CircleBorder(
            side: BorderSide(
              color: selected ? p.action : style.edge,
              width: selected ? 2.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox.square(
              dimension: 52,
              child: selected
                  ? Icon(Icons.check, color: style.accent)
                  : plain
                  ? Icon(Icons.format_color_reset_outlined, color: p.muted)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Assigns labels to several notes. A dash marks a label only some of them have.
Future<void> showNoteLabels(
  BuildContext context,
  AccountStore store,
  List<String> ids,
) {
  final host = ScaffoldMessenger.of(context);
  Future<void> set(String label, bool linked) async {
    try {
      await labelNotes(store, ids, label, linked);
    } catch (_) {
      if (store.active) {
        showNotice(host, 'Couldn’t change this label. Please try again.');
      }
    }
  }

  return showDaySheet<void>(
    context,
    (sheet) => LiveQuery(
      source: store,
      load: () async => (
        labels: await store.list('label')
          ..sort(labelOrder),
        pairs: await store.list('membership'),
      ),
      builder: (sheet, data) {
        final p = sheet.palette;
        bool? value(Object? label) {
          final count = (data.data?.pairs ?? <Document>[])
              .where(
                (m) =>
                    m['label_id'] == label &&
                    m['linked'] == true &&
                    ids.contains(m['note_id']),
              )
              .length;
          return count == 0
              ? false
              : count == ids.length
              ? true
              : null;
        }

        return SheetFrame(
          title: ids.length == 1 ? 'Label note' : 'Label notes',
          children: [
            GroupCard([
              for (final label in data.data?.labels ?? <Document>[])
                CheckboxListTile(
                  title: Text(_text(label, 'name')),
                  secondary: const Icon(Icons.label_outline, size: 20),
                  tristate: true,
                  value: value(label['label_id']),
                  onChanged: (_) => set(
                    _text(label, 'label_id'),
                    value(label['label_id']) != true,
                  ),
                ),
              RowTile(
                title: 'Create new label',
                icon: Icons.add,
                arrow: false,
                onTap: () async {
                  final name = await askText(
                    sheet,
                    title: 'New label',
                    label: 'Label name',
                    maxLength: 80,
                    submit: (text) => saveLabel(store, text),
                  );
                  if (name == null || !store.active) return;
                  final made = (await store.list('label'))
                      .where((l) => l['name'] == name.trim())
                      .firstOrNull;
                  if (made != null) await set(_text(made, 'label_id'), true);
                },
              ),
            ], fill: p.inset),
          ],
        );
      },
    ),
  );
}
