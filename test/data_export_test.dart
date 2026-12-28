import 'dart:convert';

import 'package:dayora/features/account/data_export.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'export shares only on explicit consent and forgets the destination',
    () async {
      final store = AccountStore(
        AccountDatabase(NativeDatabase.memory(), 'owner'),
      );
      addTearDown(store.closeScope);
      const channel = MethodChannel('dayora/private_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'chooseExportFile' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (final consent in [false, true]) {
        calls.clear();
        expect(
          await saveAccountExport(
            store,
            ExportFormat.json,
            confirmShare: () async => consent,
          ),
          isTrue,
        );
        expect(calls, [
          'chooseExportFile',
          'writeExportFile',
          if (consent) 'shareSavedExport',
          'forgetExportFile',
        ]);
      }
    },
  );

  test(
    'exports a scoped offline snapshot, including Trash and queued edits',
    () async {
      final first = AccountStore(
        AccountDatabase(NativeDatabase.memory(), 'first'),
      );
      final second = AccountStore(
        AccountDatabase(NativeDatabase.memory(), 'second'),
      );
      addTearDown(() async {
        if (first.active) await first.closeScope();
      });
      addTearDown(second.closeScope);
      await first.edit(const NoteKey('note', 'note'), 'note.create', {}, {
        'note_id': 'note',
        'title': '朝の計画',
        'body': List.filled(12000, '日').join(),
        'trashed_at': '2026-12-20',
        'secret': 'excluded',
        'version': '1',
      });
      await first.edit(
        const NoteKey('item', 'item', 'note'),
        'item.create',
        {},
        {
          'item_id': 'item',
          'note_id': 'note',
          'content': 'Water',
          'completed': true,
        },
      );
      final data = await exportSnapshot(first);
      final json = encodeExport(data, ExportFormat.json);
      expect(jsonDecode(json)['format_version'], 1);
      expect(jsonDecode(json)['note'][0]['body'].length, 12000);
      expect(json, contains('朝の計画'));
      expect(json, isNot(contains('excluded')));
      expect(json, isNot(contains('account_id')));
      final markdown = encodeExport(data, ExportFormat.markdown);
      expect(markdown, contains('- [x] Water'));
      expect(markdown, contains('In Trash'));
      final empty = await exportSnapshot(second);
      expect(empty['note'], isEmpty);
      await first.closeScope();
      await expectLater(exportSnapshot(first), throwsStateError);
    },
  );
}
