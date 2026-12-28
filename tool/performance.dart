// Measures the app on a device or emulator with made-up data.
//
// It needs no server and no account. Build it in a copy of the project with
// another application ID, so it never touches an installed Dayora. Results are
// printed as `PERF {...}` lines.
import 'dart:async';
import 'dart:convert';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/auth/supabase_auth.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _owner = '82000000-0000-4000-8000-000000000002';
const _notes = 120, _items = 40;

/// Answers like the server, after a fixed time.
class _Gateway implements SupabaseAccountGateway {
  // Not in the version that is compared with.
  // ignore: annotate_overrides
  bool get googleLinked => false;
  bool known = true;
  static const _trip = Duration(milliseconds: 120);

  @override
  final environment = DayoraEnvironment(
    Uri.parse('https://fixture.invalid'),
    'none',
    null,
    false,
  );
  @override
  late final storage = SecureAccountStorage('fixture.invalid');
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  bool get online => false;
  @override
  String get email => 'sample@example.invalid';
  @override
  bool get googleReady => false;
  @override
  bool get hasPassword => true;
  @override
  String? registeredName(String account) => null;
  @override
  Future<String?> pendingRecoveryEmail() async => null;
  @override
  Future<AccountAccess?> restore() async {
    await Future<void>.delayed(_trip * 2);
    return known ? const AccountAccess(_owner, online: false) : null;
  }

  @override
  Future<void> login(String email, String password) async {
    await Future<void>.delayed(_trip);
    known = true;
  }

  @override
  Future<void> logout() async => known = false;
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _clock = Stopwatch()..start();
final _frames = <FrameTiming>[];
late final double _budget;
late final LiveWidgetController _hand;
late final ProviderContainer _scope;

void _say(Map<String, Object?> line) => debugPrint('PERF ${jsonEncode(line)}');

double _ms(Duration d) => d.inMicroseconds / 1000;

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// Runs [work] and reports the frames drawn meanwhile.
Future<void> _measure(String name, Future<void> Function() work) async {
  await _wait(700);
  _frames.clear();
  await work();
  await _wait(1200);
  final build = [for (final f in _frames) _ms(f.buildDuration)]..sort();
  final raster = [for (final f in _frames) _ms(f.rasterDuration)]..sort();
  double at(List<double> list, double share) =>
      list.isEmpty ? 0 : list[((list.length - 1) * share).round()];
  _say({
    'case': name,
    'frames': _frames.length,
    'build_median': at(build, .5),
    'build_p90': at(build, .9),
    'build_worst': at(build, 1),
    'raster_median': at(raster, .5),
    'raster_p90': at(raster, .9),
    'raster_worst': at(raster, 1),
    // Work that did not fit into the time of one refresh.
    'late': _frames
        .where(
          (f) =>
              _ms(f.buildDuration) > _budget || _ms(f.rasterDuration) > _budget,
        )
        .length,
    'late_60': _frames
        .where((f) => _ms(f.buildDuration) + _ms(f.rasterDuration) > 1000 / 60)
        .length,
  });
}

/// Time until a drawn frame satisfies [seen].
Future<double> _until(bool Function() seen, {int limit = 8000}) async {
  final from = _clock.elapsedMicroseconds;
  while (!seen()) {
    if (_clock.elapsedMicroseconds - from > limit * 1000) return -1;
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
  }
  return (_clock.elapsedMicroseconds - from) / 1000;
}

Future<void> _tap(Finder target) => _hand.tap(target, warnIfMissed: false);
bool _on(Finder target) => target.evaluate().isNotEmpty;
GoRouter get _router => _scope.read(routerProvider);

Future<void> _seed(AccountStore store) async {
  if ((await store.list('note')).length >= _notes) return;
  await store.atomic(() async {
    for (var i = 0; i < _notes; i++) {
      final list = i % 4 == 0;
      final id = await createNote(
        store,
        title: i == _notes - 1
            ? 'Measured list'
            : i == _notes - 2
            ? 'Measured note'
            : 'Sample note $i',
        kind: list || i == _notes - 1 ? 'checklist' : 'text',
        body: list || i == _notes - 1
            ? ''
            : 'Made-up text for measuring. ' * (1 + i % 6),
        color: ['plain', 'blue', 'green', 'yellow'][i % 4],
      );
      final count = i == _notes - 1
          ? _items
          : list
          ? 6
          : 0;
      for (var k = 0; k < count; k++) {
        final item =
            '82000000-0000-4000-8${'$i'.padLeft(3, '0')}-${'$k'.padLeft(12, '0')}';
        final body = {
          'content': 'Entry ${k + 1}',
          'completed': k % 5 == 0,
          'position': '${(k + 1) * 1024}',
        };
        await store.edit(NoteKey('item', item, id), 'item.create', body, {
          ...body,
          'item_id': item,
          'note_id': id,
        });
      }
    }
  });
}

Finder get _home => find.byKey(const ValueKey('nav-home'));
Finder get _notesTab => find.byKey(const ValueKey('nav-notes'));
Finder get _settingsTab => find.byKey(const ValueKey('nav-settings'));
Finder get _back => find.byIcon(Icons.arrow_back);

EditableTextState? get _typing => find
    .byType(EditableText)
    .evaluate()
    .map((e) => (e as StatefulElement).state as EditableTextState)
    .where((s) => s.widget.focusNode.hasFocus)
    .firstOrNull;

Future<void> _openNote(String title) async {
  await _tap(find.text(title).first);
  await _until(() => _on(find.byTooltip('Note actions')));
  await _wait(500);
}

Future<void> _leaveNote() async {
  await _hand.ensureVisible(_back.last);
  await _wait(300);
  await _tap(_back.last);
  await _until(() => !_on(find.byTooltip('Note actions')));
  await _wait(450);
}

/// Adds items with the keyboard action that this version offers.
Future<void> _addItems(int count) async {
  final add = find.text('Add item');
  await _hand.ensureVisible(add);
  await _wait(200);
  await _tap(add);
  await _until(() => _typing != null);
  await _wait(500);
  for (var i = 0; i < count; i++) {
    final field = _typing!;
    final text = 'Typed ${i + 1}';
    field.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
    await _wait(120);
    final keyboard = field.widget.textInputAction;
    if (keyboard == TextInputAction.newline) {
      // The Enter key of a multi-line field arrives as text.
      field.updateEditingValue(
        TextEditingValue(
          text: '$text\n',
          selection: TextSelection.collapsed(offset: text.length + 1),
        ),
      );
    } else {
      field.performAction(keyboard ?? TextInputAction.done);
    }
    await _wait(260);
  }
}

Future<void> _run(AccountStore store) async {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  _budget = 1000 / view.display.refreshRate;
  _say({
    'refresh_rate': view.display.refreshRate,
    'width': view.physicalSize.width / view.devicePixelRatio,
    'mode': kProfileMode
        ? 'profile'
        : kReleaseMode
        ? 'release'
        : 'debug',
  });
  await _seed(store);
  await _wait(2500);

  await _measure('switch main pages', () async {
    for (var i = 0; i < 3; i++) {
      for (final tab in [_notesTab, _settingsTab, _home]) {
        await _tap(tab);
        await _wait(420);
      }
    }
  });

  await _tap(_notesTab);
  await _wait(900);
  await _measure('scroll $_notes notes', () async {
    final area = find.byType(NotesLibrary).first;
    for (var i = 0; i < 3; i++) {
      await _hand.fling(area, const Offset(0, -500), 3500);
      await _wait(700);
    }
    for (var i = 0; i < 3; i++) {
      await _hand.fling(area, const Offset(0, 500), 5000);
      await _wait(700);
    }
  });
  await _wait(600);

  await _measure('open and close a note', () async {
    for (var i = 0; i < 4; i++) {
      await _openNote('Measured note');
      await _leaveNote();
    }
  });

  await _openNote('Measured list');
  await _measure('add 8 items to a list of $_items', () => _addItems(8));
  FocusManager.instance.primaryFocus?.unfocus();
  await _wait(600);
  await _measure('scroll a list', () async {
    for (var i = 0; i < 2; i++) {
      await _hand.fling(find.byType(NoteEditor), const Offset(0, 400), 3000);
      await _wait(600);
      await _hand.fling(find.byType(NoteEditor), const Offset(0, -400), 3000);
      await _wait(600);
    }
  });
  await _hand.ensureVisible(find.byTooltip('Reorder item').first);
  await _wait(300);
  final handle = find.byTooltip('Reorder item').first;
  if (_on(find.byType(PopupMenuButton<int>))) {
    await _measure('move an item by 3 places', () async {
      for (var i = 0; i < 3; i++) {
        await _tap(find.byTooltip('Reorder item').at(i));
        await _wait(450);
        await _tap(find.text('Move down'));
        await _wait(450);
      }
    });
  } else {
    await _measure('move an item by 3 places', () async {
      final drag = await _hand.startGesture(_hand.getCenter(handle));
      await _wait(80);
      for (var i = 0; i < 30; i++) {
        await drag.moveBy(const Offset(0, 5));
        await _wait(16);
      }
      await drag.up();
      await _wait(500);
    });
  }
  await _leaveNote();

  await _tap(_settingsTab);
  await _wait(700);
  await _measure('open and close Profile', () async {
    for (var i = 0; i < 3; i++) {
      _router.go('/settings/profile');
      await _until(() => _on(_back));
      await _wait(500);
      await _tap(_back.last);
      await _wait(600);
    }
  });
  _router.go('/settings/appearance');
  await _wait(900);
  await _measure('change the theme 5 times', () async {
    for (final name in [
      'System Dark',
      'Raspberry',
      'Laser Lemon',
      'Indigo Flame',
      'System Light',
    ]) {
      final card = find.textContaining(name).first;
      await _hand.ensureVisible(card);
      await _wait(50);
      await _tap(card);
      await _wait(350);
    }
  });
  await _hand.ensureVisible(_back.last);
  await _wait(300);
  await _tap(_back.last);
  await _wait(700);

  _router.go('/settings/profile');
  await _wait(900);
  final leave = find.text('Sign out');
  await _hand.ensureVisible(leave);
  await _wait(400);
  final waits = <double>[];
  await _measure('open and close a confirmation', () async {
    for (var i = 0; i < 5; i++) {
      await _tap(leave.first);
      waits.add(await _until(() => _on(find.byType(AlertDialog))));
      await _wait(400);
      await _tap(find.text('Cancel'));
      await _wait(400);
    }
  });
  _say({'case': 'tap to confirmation', 'ms': waits});

  await _tap(leave.first);
  await _until(() => _on(find.byType(AlertDialog)));
  await _wait(400);
  await _measure('sign out', () async {
    await _tap(find.text('Sign out').last);
    final wait = await _until(() => _on(find.text('Your day, organized.')));
    _say({'case': 'sign out to Welcome', 'ms': wait});
    await _wait(500);
  });
  _router.go('/auth/login');
  await _wait(800);
  await _measure('sign in', () async {
    unawaited(
      _scope.read(sessionProvider).login('sample@example.invalid', 'fixture'),
    );
    final blank = await _until(() => _on(_home) || !_on(find.text('Log in')));
    final wait = await _until(() => _on(find.textContaining('Good ')));
    _say({
      'case': 'sign in to workspace',
      'left_the_form_after': blank,
      'content_after_that': wait,
    });
    await _wait(500);
  });
  _say({'case': 'finished'});
}

Future<void> main([List<String> arguments = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  final begun = DateTime.now().millisecondsSinceEpoch;
  _hand = LiveWidgetController(WidgetsBinding.instance);
  SchedulerBinding.instance.addTimingsCallback(_frames.addAll);
  // As in main.dart.
  final look = LastAppearance.from(arguments);
  final gateway = _Gateway();
  final session = SessionController(gateway);
  final runtime = AccountRuntime(
    session,
    gateway,
    AndroidAccountDatabaseFactory(),
  );
  _scope = ProviderContainer(
    overrides: [
      firstAppearanceProvider.overrideWithValue(look),
      sessionProvider.overrideWithValue(session),
      accountRuntimeProvider.overrideWithValue(runtime),
    ],
  );
  runApp(
    UncontrolledProviderScope(container: _scope, child: const DayoraApp()),
  );
  unawaited(runtime.start());
  final before = DateTime.now().millisecondsSinceEpoch - begun;
  final first = await _until(() => true);
  final known = await _until(() => session.signedIn);
  final left = await _until(() => _on(_home));
  final store = await _until(() => runtime.store != null);
  final shown = await _until(
    () => _on(find.textContaining('Good ')) && runtime.store != null,
  );
  _say({
    'case': 'start signed in',
    'main_at': begun,
    'before_app': before,
    'first_frame': first,
    'session': known,
    'bar_after_session': left,
    'workspace_after_bar': store,
    'content_after_workspace': shown,
  });
  // `adb shell am start -e route /start-only` measures the start alone.
  final route = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  if (route == '/start-only') return;
  await _run(runtime.store!);
}
