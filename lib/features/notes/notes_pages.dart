import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/account_runtime.dart';
import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/controls.dart';
import '../../shared/day_clock.dart';
import '../../shared/floating_menu.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/motion.dart';
import '../../shared/one_line_field.dart';
import '../../shared/page_scroll.dart';
import '../../shared/surface.dart';
import 'account_store.dart';
import 'checklist.dart';
import 'checklist_view.dart';
import 'note_actions.dart';
import 'note_images.dart';
import 'note_picture.dart';
import 'note_theme.dart';

export '../synchronization/conflicts_page.dart';
export 'labels_page.dart';
export 'note_actions.dart';
export 'notes_library.dart';

String _text(Document row, String key) => row[key] as String? ?? '';
String _time() => DateTime.now().toUtc().toIso8601String();
const _uuid = Uuid();

bool _hasText(String value) => hasContent(value);

NoteColor _color(Document note) =>
    NoteColor.values.where((c) => c.name == note['color_id']).firstOrNull ??
    NoteColor.plain;

class ScopedPage extends ConsumerWidget {
  const ScopedPage(this.title, this.builder, {super.key});
  final String title;
  final Widget Function(AccountStore) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(accountRuntimeProvider);
    if (runtime == null) {
      return DayPage(title, const [Text('Sign in to open your workspace.')]);
    }
    return ListenableBuilder(
      listenable: runtime,
      builder: (context, _) {
        final store = runtime.store;
        if (store == null) {
          if (!runtime.deleting && runtime.storageError == null) {
            return const Scaffold(body: QuietProgress());
          }
          return DayPage(title, [
            if (runtime.deleting)
              const Text('Account deletion is pending.')
            else ...[
              Text(runtime.storageError!),
              ActionButton('Retry', runtime.retryStorage),
            ],
          ]);
        }
        return KeyedSubtree(key: ObjectKey(store), child: builder(store));
      },
    );
  }
}

class NoteEditor extends StatefulWidget {
  const NoteEditor(this.store, this.id, {this.draft, super.key});
  final AccountStore store;
  final String id;

  /// Kind of a new note that has not been stored yet.
  final String? draft;
  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> with WidgetsBindingObserver {
  final _title = TextEditingController();
  final _body = TextEditingController();
  bool _choosing = false;

  /// The items of a checklist, and the one widget that shows them. Typing in
  /// the title or a change elsewhere does not build the list again.
  Checklist? _list;
  Widget? _listView;
  Document? _record;
  Timer? _timer;
  bool _dirty = false;
  bool _missing = false;
  bool _saved = true;
  String? _error;
  Future<void> _writes = Future.value();

  /// True for a note that was started in this editor.
  bool _fresh = false;
  bool _stored = true;
  bool _leaving = false;

  /// Changes when a stored draft is discarded while the editor stays open.
  late String _id = widget.id;
  final _draftLabels = <String>{};
  NoteKey get _key => NoteKey('note', _id);
  AccountStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The first frame already shows the note, so opening does not flash.
    final known = _store.opening, items = _store.openingItems;
    _store
      ..opening = null
      ..openingItems = null;
    if (known?['note_id'] == _id) {
      _record = known;
      _fill(known!);
      _openList(known: items);
    } else if (widget.draft != null) {
      _fresh = true;
      _stored = false;
      _record = {
        'kind': widget.draft == 'checklist' ? 'checklist' : 'text',
        'color_id': 'plain',
        'pinned': false,
      };
      _openList(draft: true);
    }
    _load();
    _store.addListener(_reloadHeader);
  }

  Future<void> _load() async {
    final row = await _store.read(_key);
    if (!mounted) return;
    if (row == null && widget.draft != null) return;
    setState(() {
      // A new note that turns out to be stored already is read like any other.
      if (_fresh) _closeList();
      _fresh = false;
      _stored = true;
      _record = row;
      _missing = row == null;
      if (row != null && !_dirty && _saved) _fill(row);
      if (row != null) _openList();
    });
  }

  void _fill(Document row) {
    final title = _text(row, 'title'), body = _text(row, 'body');
    final shown = row['kind'] == 'checklist' ? oneLine(title) : title;
    // Writing the same text again would move the cursor.
    if (_title.text != shown) _title.text = shown;
    if (_body.text != body) _body.text = body;
  }

  void _openList({List<Document>? known, bool draft = false}) {
    if (_list != null || _record?['kind'] != 'checklist') return;
    final list = Checklist(
      store: _store,
      note: () => _id,
      noteStored: () => _stored,
      enqueue: _enqueue,
      storeNote: () {
        final title = _title.text;
        return _insert(title.runes.length > 500 ? '' : title, '');
      },
      onUnsaved: (message) {
        if (mounted) setState(() => _error = message);
      },
      onNotice: (message) {
        if (mounted) showNotice(ScaffoldMessenger.of(context), message);
      },
      known: known,
      draft: draft,
    );
    _list = list;
    _listView = ChecklistView(list, key: ObjectKey(list));
    if (!draft) unawaited(list.refresh());
  }

  void _closeList() {
    _list?.dispose();
    _list = _listView = null;
  }

  void _reloadHeader() {
    final id = _id;
    _store.read(_key).then((record) {
      if (mounted &&
          _stored &&
          id == _id &&
          (_missing != (record == null) || !mapEquals(record, _record))) {
        setState(() {
          _record = record;
          _missing = record == null;
        });
      }
    }, onError: (_) {});
  }

  void _changed(String _) {
    _dirty = true;
    if (_saved) setState(() => _saved = false);
    _timer?.cancel();
    _timer = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(_flush()),
    );
  }

  Future<void> _flush() {
    _timer?.cancel();
    if (!_dirty || !_store.active) return _writes;
    final title = _title.text;
    final body = _body.text;
    if (title.runes.length > 500 || body.runes.length > 100000) {
      if (mounted) {
        setState(() => _error = 'Shorten the title or note before saving.');
      }
      return _writes;
    }
    _dirty = false;
    unawaited(
      _enqueue(() async {
        try {
          if (_stored) {
            await _store.edit(
              _key,
              'note.update',
              {'title': title, 'body': body},
              {'title': title, 'body': body, 'updated_at': _time()},
            );
          } else if (_hasText(title) || _hasText(body)) {
            await _insert(title, body);
          }
          if (mounted && !_dirty) {
            setState(() {
              _saved = true;
              _error = null;
            });
          }
        } catch (_) {
          _dirty = true;
          if (mounted) {
            setState(
              () => _error = 'Couldn’t save this note. Please try again.',
            );
          }
        }
      }),
    );
    return _writes;
  }

  /// Keeps every write from this editor in order. A failure reaches the caller
  /// and does not stop later writes.
  Future<void> _enqueue(Future<void> Function() work) {
    final result = _writes.then((_) async {
      if (_store.active) await work();
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  /// Stores a new note with everything chosen before it had content.
  Future<void> _insert(String title, String body) async {
    final row = _record!;
    void Function()? finish;
    await _store.atomic(() async {
      await createNote(
        _store,
        id: _id,
        kind: _text(row, 'kind'),
        title: title,
        body: body,
        color: _text(row, 'color_id'),
        pinned: row['pinned'] == true,
      );
      for (final label in await _store.list('label')) {
        final id = _text(label, 'label_id');
        if (_draftLabels.contains(id)) await _link(id, true);
      }
      finish = await _list?.draftWrites();
    });
    _stored = true;
    finish?.call();
    _reloadHeader();
  }

  Future<void> _link(String label, bool linked) => _store.edit(
    NoteKey('membership', label, _id),
    linked ? 'membership.link' : 'membership.unlink',
    {},
    {'note_id': _id, 'label_id': label, 'linked': linked},
  );

  /// Writes what is on screen.
  Future<void> _settle() async {
    if (_error != null && mounted) setState(() => _error = null);
    await Future.wait([?_list?.flushAll(), _flush()]);
  }

  /// Removes a note started here that ended up without content.
  Future<void> _discardEmpty() {
    // Empty items that were added by hand are content.
    if (_fresh && (_list?.blank ?? true)) {
      unawaited(
        _enqueue(() async {
          if (!_stored || _dirty) return;
          final labels = [
            for (final m in await _store.list('membership', parent: _id))
              if (m['linked'] == true) _text(m, 'label_id'),
          ];
          _stored = false;
          var gone = false;
          try {
            gone = await _store.discardEmptyNote(_id);
          } finally {
            if (gone) {
              // Text typed later becomes a new note. A purged id is never used
              // again.
              _id = _uuid.v4();
              _list?.renew();
              _draftLabels
                ..clear()
                ..addAll(labels);
            } else {
              _stored = true;
            }
          }
        }).catchError((Object _) {}),
      );
    }
    return _writes;
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    if (!mounted) return;
    if (_error != null) {
      _leaving = false;
      return;
    }
    await _discardEmpty();
    if (mounted) context.pop();
  }

  /// Leaves without archiving or trashing a new note that has no content.
  Future<bool> _dropEmpty(ScaffoldMessengerState host) async {
    if (!_fresh) return false;
    await _settle();
    if (_error != null) return false;
    await _discardEmpty();
    if (_stored) return false;
    if (mounted) context.go('/notes');
    showNotice(host, 'Empty note discarded');
    return true;
  }

  Future<void> _archive() async {
    if (_leaving) return;
    _leaving = true;
    final host = ScaffoldMessenger.of(context);
    final store = _store;
    final id = _id;
    if (await _dropEmpty(host)) return;
    await _settle();
    if (_error != null || !_stored) {
      _leaving = false;
      return;
    }
    try {
      await _changeNote(
        'note.archive',
        {'archived': true},
        {'archived_at': _time()},
      );
    } catch (_) {
      _leaving = false;
      if (store.active) {
        showNotice(host, 'Couldn’t archive this note. Please try again.');
      }
      return;
    }
    if (!store.active) return;
    if (mounted) context.go('/notes');
    showNotice(
      host,
      'Note archived',
      duration: const Duration(seconds: 6),
      action: 'Undo',
      onAction: () async {
        if (!store.active) return;
        try {
          await undoArchive(store, id);
        } catch (_) {
          if (store.active) {
            showNotice(
              host,
              'Couldn’t restore this note. Open Archive to restore it.',
            );
          }
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    unawaited(_settle());
    // Android may end the app from here without closing the editor.
    if (state == AppLifecycleState.paused) unawaited(_discardEmpty());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_reloadHeader);
    unawaited(_list?.flushAll());
    unawaited(_flush());
    unawaited(_discardEmpty());
    _list?.dispose();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _changeNote(
    String command,
    Document body,
    Document draft,
  ) async {
    await _flush();
    if (!_stored) {
      if (mounted) setState(() => _record = {...?_record, ...draft});
      return;
    }
    await _enqueue(
      () => _store.edit(_key, command, body, {...draft, 'updated_at': _time()}),
    );
  }

  Future<({List<Document> labels, List<Document> memberships})>
  _details() async => (
    labels: await _store.list('label'),
    memberships: _stored
        ? await _store.list('membership', parent: _id)
        : [
            for (final id in _draftLabels) {'label_id': id, 'linked': true},
          ],
  );

  @override
  Widget build(BuildContext context) => LiveQuery(
    source: _store,
    load: _details,
    builder: (context, details) => _editor(context, details.data),
  );

  Widget _editor(
    BuildContext context,
    ({List<Document> labels, List<Document> memberships})? data,
  ) {
    final row = _record;
    if (row == null) {
      if (!_missing) return const Scaffold(body: QuietProgress());
      return DayPage('Note', const [
        Text('This note is no longer available.'),
      ], onBack: () => context.pop());
    }
    final checklist = row['kind'] == 'checklist';
    final archived = row['archived_at'] != null;
    {
      final p = context.palette, t = Theme.of(context).textTheme;
      final pinned = row['pinned'] == true;
      final updated = DateTime.tryParse(_text(row, 'updated_at'))?.toLocal();
      InputDecoration writing(String hint) =>
          InputDecoration.collapsed(hintText: hint).copyWith(
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.zero,
          );
      final stamp = updated == null
          ? ''
          : "Edited ${DateUtils.isSameDay(updated, displayTime(context)) ? 'today' : MaterialLocalizations.of(context).formatShortMonthDay(updated)}, ${TimeOfDay.fromDateTime(updated).format(context)}";
      Future<void> copyChecklist() async {
        await _flush();
        if (!context.mounted || _error != null) return;
        final lines = _body.text
            .split('\n')
            .where((s) => s.trim().isNotEmpty)
            .toList();
        if (lines.isEmpty && !_hasText(_title.text)) {
          showNotice(
            ScaffoldMessenger.of(context),
            'Write something before making a checklist copy.',
          );
          return;
        }
        if (lines.any((s) => s.runes.length > 2000)) {
          showNotice(
            ScaffoldMessenger.of(context),
            'Shorten lines to 2,000 characters to copy them as items.',
          );
          return;
        }
        if (!await confirmAction(
              context,
              'Create checklist copy?',
              'Each nonempty line becomes an item. Your original note stays unchanged.',
              'Create copy',
              kind: ActionKind.primary,
            ) ||
            !mounted ||
            !_store.active) {
          return;
        }
        final store = _store;
        final name = _title.text;
        final id = await store.atomic(() async {
          final key = await createNote(store, title: name, kind: 'checklist');
          for (final (i, line) in lines.indexed) {
            final item = _uuid.v4();
            final values = {
              'content': line,
              'position': '${(i + 1) * 1024}',
              'completed': false,
            };
            await store.edit(
              NoteKey('item', item, key),
              'item.create',
              values,
              {...values, 'item_id': item, 'note_id': key},
            );
          }
          return key;
        });
        if (context.mounted) context.go('/notes/edit/$id');
      }

      Future<void> labels() async {
        await showDaySheet<void>(
          context,
          (sheet) => LiveQuery(
            source: _store,
            load: _details,
            builder: (c, s) {
              final d = s.data;
              return SheetFrame(
                title: 'Labels',
                footer: [
                  ActionButton(
                    'Manage labels',
                    () async {
                      Navigator.pop(sheet);
                      await _flush();
                      if (context.mounted && _error == null) {
                        context.push('/notes/labels');
                      }
                    },
                    kind: ActionKind.tonal,
                    pill: true,
                  ),
                ],
                children: [
                  if (d != null && d.labels.isEmpty)
                    Text(
                      'No labels yet',
                      style: t.bodyLarge!.copyWith(color: p.muted),
                    ),
                  if (d != null && d.labels.isNotEmpty)
                    GroupCard([
                      for (final l in d.labels)
                        CheckboxListTile(
                          title: Text(_text(l, 'name')),
                          value: d.memberships.any(
                            (m) =>
                                m['label_id'] == l['label_id'] &&
                                m['linked'] == true,
                          ),
                          onChanged: (v) {
                            if (v == null) return;
                            final id = _text(l, 'label_id');
                            if (_stored) {
                              _enqueue(() => _link(id, v));
                              return;
                            }
                            v ? _draftLabels.add(id) : _draftLabels.remove(id);
                            _store.changed();
                          },
                        ),
                    ], fill: p.inset),
                ],
              );
            },
          ),
        );
      }

      final color = _color(row), n = p.noteStyle(color);
      final words = t.apply(bodyColor: n.ink, displayColor: n.ink);
      final tint = color == NoteColor.plain ? p.selected : n.tint;
      return PopScope<Object?>(
        // An edit that could not be saved keeps the note open.
        canPop: _error == null,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) {
            _leave();
          } else if (!_leaving) {
            // Save now, so the library is current while this page slides away.
            _leaving = true;
            unawaited(_settle().then((_) => _discardEmpty()));
          }
        },
        child: Scaffold(
          backgroundColor: n.fill,
          bottomNavigationBar: Container(
            decoration: BoxDecoration(
              color: p.surface,
              border: Border(top: BorderSide(color: p.divider)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: SafeArea(
              top: false,
              child: Row(
                spacing: 4,
                children: [
                  Builder(
                    builder: (anchor) => IconButton(
                      tooltip: 'Add to note',
                      onPressed: () => _addMenu(anchor),
                      icon: const Icon(Icons.add_box_outlined, size: 21),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Note colour',
                    onPressed: () => _noteAction('color', row, archived),
                    icon: const Icon(Icons.palette_outlined, size: 21),
                  ),
                  IconButton(
                    tooltip: 'Assign label',
                    onPressed: labels,
                    icon: const Icon(Icons.label_outline, size: 21),
                  ),
                  if (!checklist)
                    IconButton(
                      tooltip: 'Create checklist copy',
                      onPressed: copyChecklist,
                      icon: const Icon(Icons.check_box_outlined, size: 21),
                    ),
                  Expanded(
                    child: Text(
                      // The same place, so the page below the text stays still.
                      _saved || _error != null ? stamp : 'Saving…',
                      textAlign: TextAlign.center,
                      style: t.bodySmall!.copyWith(color: p.muted),
                    ),
                  ),
                ],
              ),
            ),
          ),
          body: NoteTheme(
            n,
            child: SafeArea(
              child: ScreenColumn([
                Row(
                  children: [
                    Transform.translate(
                      offset: const Offset(-12, 0),
                      child: IconButton(
                        tooltip: 'Back',
                        onPressed: _leave,
                        icon: Icon(Icons.arrow_back, size: 22, color: n.ink),
                      ),
                    ),
                    const Spacer(),
                    Transform.translate(
                      offset: const Offset(8, 0),
                      child: Row(
                        spacing: 4,
                        children: [
                          IconButton(
                            tooltip: pinned ? 'Unpin' : 'Pin',
                            onPressed: () => _noteAction('pin', row, archived),
                            icon: AnimatedContainer(
                              duration: Motion.of(context, Motion.selection),
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tint.withValues(alpha: pinned ? 1 : 0),
                              ),
                              child: Icon(
                                pinned
                                    ? Icons.push_pin
                                    : Icons.push_pin_outlined,
                                color: pinned ? n.accent : n.soft,
                                size: 20,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: archived ? 'Unarchive' : 'Archive',
                            onPressed: () =>
                                _noteAction('archive', row, archived),
                            icon: Icon(
                              archived
                                  ? Icons.unarchive_outlined
                                  : Icons.archive_outlined,
                              size: 20,
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'Note actions',
                            icon: const Icon(Icons.more_vert, size: 20),
                            onSelected: (v) => v == 'copy'
                                ? copyChecklist()
                                : _noteAction(v, row, archived),
                            itemBuilder: (_) => [
                              if (!checklist)
                                const PopupMenuItem(
                                  value: 'copy',
                                  child: Text('Create checklist copy'),
                                ),
                              PopupMenuItem(
                                value: 'archive',
                                child: Text(
                                  archived ? 'Unarchive' : 'Archive note',
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'trash',
                                child: Arriving(child: Text('Delete')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final file in _store.images?.of(_id) ?? const <File>[])
                  _Attachment(
                    file,
                    key: ValueKey(file.path),
                    onRemove: () => _removeImage(file),
                  ),
                if (checklist)
                  OneLineField(
                    controller: _title,
                    onChanged: _changed,
                    onNext: () => _list?.focusFirst(),
                    style: words.pageTitle,
                    decoration: writing('Title'),
                  )
                else
                  TextField(
                    controller: _title,
                    onChanged: _changed,
                    maxLines: null,
                    style: words.pageTitle,
                    decoration: writing('Title'),
                  ),
                if (checklist) ...[const SizedBox(height: 10), ?_listView],
                if (!checklist) ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _body,
                    onChanged: _changed,
                    maxLines: null,
                    minLines: 4,
                    keyboardType: TextInputType.multiline,
                    style: words.bodyLarge!.copyWith(
                      height: 24 / 15,
                      letterSpacing: 0,
                    ),
                    decoration: writing('Write your note...'),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final l in data?.labels ?? <Document>[])
                      if (data!.memberships.any(
                        (m) =>
                            m['label_id'] == l['label_id'] &&
                            m['linked'] == true,
                      ))
                        Semantics(
                          button: true,
                          child: InkWell(
                            onTap: labels,
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              // Small to look at, full size to tap.
                              margin: const EdgeInsets.symmetric(vertical: 10),
                              constraints: const BoxConstraints(minHeight: 28),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: n.ink.withValues(alpha: .05),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 6,
                                children: [
                                  Icon(
                                    Icons.label_outline,
                                    size: 14,
                                    color: n.soft,
                                  ),
                                  Flexible(
                                    child: Text(
                                      _text(l, 'name'),
                                      style: words.labelMedium!.copyWith(
                                        color: n.soft,
                                        letterSpacing: 0,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    if (_error != null)
                      TextButton(onPressed: _settle, child: Text(_error!)),
                  ],
                ),
              ]),
            ),
          ),
        ),
      );
    }
  }

  Future<void> _addMenu(BuildContext anchor) async {
    final choice = await showFloatingMenu<String>(
      anchor,
      label: 'Add to note',
      choices: const [
        (value: 'image', label: 'Image', icon: Icons.image_outlined),
      ],
    );
    if (choice != null && mounted && _store.active) await _addImages();
  }

  /// Attaches pictures chosen in the Android picker. A new note is stored
  /// first, because a picture counts as content.
  Future<void> _addImages() async {
    if (_choosing) return;
    _choosing = true;
    final host = ScaffoldMessenger.of(context);
    final store = _store, images = _store.images;
    var chosen = const <File>[];
    try {
      if (images == null) throw StateError('No picture storage');
      chosen = await pickImages();
      if (chosen.isEmpty || !store.active) return;
      await _flush();
      await _enqueue(() async {
        if (!_stored) {
          final title = _title.text, body = _body.text;
          await _insert(
            title.runes.length > 500 ? '' : title,
            body.runes.length > 100000 ? '' : body,
          );
        }
        await images.add(_id, chosen);
      });
      if (store.active) store.changed();
    } catch (_) {
      if (store.active) {
        showNotice(
          host,
          'Couldn’t add this picture. Please try again or choose another one.',
        );
      }
    } finally {
      _choosing = false;
      for (final file in chosen) {
        file.delete().ignore();
      }
    }
  }

  Future<void> _removeImage(File file) async {
    if (!await confirmAction(
          context,
          'Remove this picture?',
          'It is deleted from this note and cannot be restored.',
          'Remove',
        ) ||
        !mounted ||
        !_store.active) {
      return;
    }
    final host = ScaffoldMessenger.of(context);
    try {
      await _store.images?.remove(_id, file);
      if (_store.active) _store.changed();
    } catch (_) {
      if (_store.active) {
        showNotice(host, 'Couldn’t remove this picture. Please try again.');
      }
    }
  }

  Future<void> _noteAction(String action, Document row, bool archived) async {
    switch (action) {
      case 'color':
        final color = await pickNoteColor(context, _text(row, 'color_id'));
        if (color != null && mounted && _store.active) {
          await _changeNote(
            'note.update',
            {'color_id': color.name},
            {'color_id': color.name},
          );
        }
      case 'pin':
        final pinned = row['pinned'] != true;
        await _changeNote('note.pin', {'pinned': pinned}, {'pinned': pinned});
      case 'archive':
        if (!archived) return _archive();
        await _changeNote(
          'note.archive',
          {'archived': false},
          {'archived_at': null},
        );
      case 'trash':
        if (await _dropEmpty(ScaffoldMessenger.of(context))) return;
        if (!mounted || !_stored) return;
        if (!await confirmAction(
          context,
          'Delete this note?',
          'You can restore it from Deleted before its retention period ends.',
          'Delete',
        )) {
          return;
        }
        if (!mounted || !_store.active) return;
        await _changeNote('note.trash', {}, {
          'trashed_at': _time(),
          'purge_after': null,
        });
        if (mounted) context.pop();
    }
  }
}

/// Picture in the editor. A tap shows it larger.
class _Attachment extends StatelessWidget {
  const _Attachment(this.file, {required this.onRemove, super.key});
  final File file;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        children: [
          GestureDetector(
            onTap: () => openPicture(context, file),
            child: NotePicture(file),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton(
              tooltip: 'Remove picture',
              onPressed: onRemove,
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              icon: const Icon(Icons.close, size: 18, color: Colors.white),
            ),
          ),
        ],
      ),
    ),
  );
}
