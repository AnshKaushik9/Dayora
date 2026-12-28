import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../notes/account_store.dart';

enum ExportFormat { json, markdown }

const _storage = MethodChannel('dayora/private_storage');

const _columns = <String, List<String>>{
  'note': [
    'note_id',
    'kind',
    'title',
    'body',
    'color_id',
    'pinned',
    'archived_at',
    'trashed_at',
  ],
  'item': ['item_id', 'note_id', 'content', 'position', 'completed'],
  'label': ['label_id', 'name'],
  'membership': ['note_id', 'label_id', 'linked'],
  'schedule': [
    'id',
    'type',
    'title',
    'message',
    'anchor',
    'zone',
    'repeat',
    'days',
    'enabled',
    'muted',
    'priority',
    'vibrate',
    'stop',
    'snooze',
  ],
  'occurrence': ['id', 'parent', 'state', 'at', 'target'],
  'preferences': ['appearance'],
  'delivery_preferences': ['reminders_enabled', 'vibrate', 'stop', 'snooze'],
};

Future<Document> exportSnapshot(AccountStore store) =>
    store.db.transaction(() async {
      store.checkActive();
      final result = <String, Object?>{'format_version': 1};
      for (final entry in _columns.entries) {
        final records = await store.list(entry.key);
        result[entry.key] = [
          for (final row in records)
            if (row['deleted'] != true)
              {
                for (final key in entry.value)
                  if (row.containsKey(key)) key: row[key],
              },
        ];
      }
      store.checkActive();
      return result;
    });

String encodeExport(Document data, ExportFormat format) {
  if (format == ExportFormat.json) {
    return const JsonEncoder.withIndent('  ').convert(data);
  }
  List<Document> rows(String key) => (data[key]! as List).cast<Document>();
  String text(Object? value) =>
      (value ?? '').toString().replaceAll(RegExp(r'[\r\n]+'), ' ');
  final output = StringBuffer('# Dayora export\n\n## Notes\n\n');
  final notes = rows('note');
  final items = <Object?, List<Document>>{};
  for (final item in rows('item')) {
    (items[item['note_id']] ??= []).add(item);
  }
  for (final note in notes) {
    final title = text(note['title']);
    output.writeln('### ${title.isEmpty ? 'Untitled note' : title}\n');
    if (note['trashed_at'] != null) output.writeln('In Trash\n');
    if (note['archived_at'] != null) output.writeln('Archived\n');
    if (note['body'] case final String content when content.isNotEmpty) {
      for (final line in const LineSplitter().convert(content)) {
        output.writeln('> $line');
      }
      output.writeln();
    }
    final children = items[note['note_id']] ?? [];
    children.sort(
      (a, b) => (BigInt.tryParse(text(a['position'])) ?? BigInt.zero).compareTo(
        BigInt.tryParse(text(b['position'])) ?? BigInt.zero,
      ),
    );
    for (final item in children) {
      output.writeln(
        "- [${item['completed'] == true ? 'x' : ' '}] ${text(item['content'])}",
      );
    }
    output.writeln();
  }
  for (final kind in ['alarm', 'reminder']) {
    output.writeln('## ${kind == 'alarm' ? 'Alarms' : 'Reminders'}\n');
    for (final row in rows('schedule').where((r) => r['type'] == kind)) {
      output.writeln(
        "- **${text(row['title'])}** · ${text(row['anchor'])} ${text(row['zone'])} · ${text(row['repeat'])} · ${row['enabled'] == true ? 'Enabled' : 'Disabled'}",
      );
      final message = text(row['message']);
      if (message.isNotEmpty) output.writeln('  - $message');
    }
    output.writeln();
  }
  return output.toString();
}

Future<bool> saveAccountExport(
  AccountStore store,
  ExportFormat format, {
  Future<bool> Function()? confirmShare,
}) async {
  store.checkActive();
  final destination = await _storage.invokeMethod<bool>('chooseExportFile', {
    'format': format.name,
  });
  if (destination != true) return false;
  try {
    final content = encodeExport(await exportSnapshot(store), format);
    store.checkActive();
    await _storage.invokeMethod<void>('writeExportFile', {
      'bytes': Uint8List.fromList(utf8.encode(content)),
    });
    if (store.active &&
        confirmShare != null &&
        await confirmShare() &&
        store.active) {
      await _storage.invokeMethod<void>('shareSavedExport', {
        'format': format.name,
      });
    }
    return true;
  } finally {
    await _storage.invokeMethod<void>('forgetExportFile');
  }
}

/// Text for a failed export. A full or refusing destination is only named when
/// Android reported that writing failed.
String exportProblem(Object error) => switch (error) {
  PlatformException(code: 'export_write') || FileSystemException() =>
    'Couldn’t export your data. Check available storage and try again.',
  PlatformException(code: 'export_picker') => 'Couldn’t export your data. No app on this device can choose where to save files.',
  PlatformException(code: 'share_failed' || 'share_uri') => 'Your export is saved, but it couldn’t be shared. Share it from your files instead.',
  _ => 'Couldn’t export your data. Please try again.',
};
