// Explicit capture run only. Fixture data, Flutter test renderer.
// Menus, list items, pictures and conflicts in every theme.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/notes/note_images.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

void main() {
  prepare();
  for (final look in Appearance.values.skip(1)) {
    testWidgets('capture ${look.name}', (t) async {
      shape(t, const Size(452, 985));
      final scope = await seeded(t);
      scope.read(appearanceProvider.notifier).select(look);
      final store = scope.read(accountRuntimeProvider)!.store!;
      final router = scope.read(routerProvider);
      final root = Directory.systemTemp.createTempSync('dayora-shot');
      addTearDown(() => root.deleteSync(recursive: true));
      final note = await createNote(store, title: 'Beach', color: 'blue');
      final list = await createNote(
        store,
        title: 'Shopping',
        kind: 'checklist',
        color: NoteColor.values[3].name,
      );
      await t.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder)
          ..drawRect(
            const Rect.fromLTWH(0, 0, 600, 400),
            Paint()..color = const Color(0xff7ec8e3),
          )
          ..drawCircle(
            const Offset(450, 100),
            50,
            Paint()..color = const Color(0xffffd54f),
          );
        final image = await recorder.endRecording().toImage(600, 400);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('${root.path}/a.png')
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
        store.images = await NoteImages.open(Directory('${root.path}/i'));
        await store.images!.add(note, [file, file]);
      });
      store.changed();
      Future<void> pictures() async {
        // File reads finish in real time, their results arrive with a frame.
        for (var i = 0; i < 6; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await t.pump();
        }
        await t.pumpAndSettle();
      }

      await visit(t, router, '/notes');
      await pictures();
      await t.tap(find.byTooltip('New note'));
      await t.pumpAndSettle();
      await snap(t, '${look.name}-plus');
      await t.tapAt(const Offset(10, 300));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Sort notes'));
      await t.pumpAndSettle();
      await snap(t, '${look.name}-sort');
      await t.tapAt(const Offset(10, 700));
      await t.pumpAndSettle();
      await visit(t, router, '/notes/edit/$list');
      await t.tap(find.text('Add item'));
      await t.pumpAndSettle();
      t.testTextInput.enterText('Milk');
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pumpAndSettle();
      await snap(t, '${look.name}-list');
      await visit(t, router, '/notes/edit/$note');
      await pictures();
      await t.tap(find.byTooltip('Add to note'));
      await t.pumpAndSettle();
      await snap(t, '${look.name}-picture');
      await t.tapAt(const Offset(200, 600));
      await t.pumpAndSettle();
      final op = (await store.pending()).firstWhere((e) => e.key.id == note);
      final remote = {...op.draft, 'title': 'Beach trip', 'version': '4'};
      await store.put('shadow', op.key, remote);
      await store.db.customStatement(
        "UPDATE outbox SET blocked=1, cmd='note.update' WHERE op=?",
        [op.opId],
      );
      await store.db.customStatement(
        'INSERT INTO conflicts(owner,op,local,remote,reason) VALUES(?,?,?,?,?)',
        [
          store.owner,
          op.opId,
          jsonEncode(op.draft),
          jsonEncode(remote),
          'conflict',
        ],
      );
      store.changed();
      await visit(t, router, '/notes/conflicts');
      await snap(t, '${look.name}-conflicts');
    });
  }
}
