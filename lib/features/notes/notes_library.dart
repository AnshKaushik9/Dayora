import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/refresh.dart';
import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/day_clock.dart';
import '../../shared/floating_menu.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/masonry.dart';
import '../../shared/motion.dart';
import '../../shared/page_scroll.dart';
import '../../shared/surface.dart';
import 'account_store.dart';
import 'note_actions.dart';
import 'note_picture.dart';
import 'note_theme.dart';
import 'notes_drawer.dart';

String _text(Document row, String key) => row[key] as String? ?? '';
String _time() => DateTime.now().toUtc().toIso8601String();

typedef _Data = ({
  List<Document> notes,
  Map<Object?, List<Document>> items,
  List<Document> labels,

  /// Label ids of each note.
  Map<Object?, Set<Object?>> linked,
});

/// Notes, Archive and Deleted. [section] is active, archived or trash.
class NotesLibrary extends StatefulWidget {
  const NotesLibrary(
    this.store, {
    this.section = 'active',
    this.initialLabel,
    super.key,
  });

  /// Label to show. An empty value asks for all notes, null changes nothing.
  final String? initialLabel;
  final AccountStore store;
  final String section;
  @override
  State<NotesLibrary> createState() => _NotesLibraryState();
}

class _NotesLibraryState extends State<NotesLibrary> {
  final _query = TextEditingController();
  String _search = '';
  late String? _filter = _labelOf(widget.initialLabel);

  /// Notes chosen in selection mode, in the order they were chosen.
  final _selected = <String>{};

  /// Notes swiped away before the stored list has caught up.
  final _gone = <String>{};
  final _plus = GlobalKey();
  bool _picking = false;
  bool _deleting = false;
  bool _menu = false;

  /// Cards only enter with motion until the layout is changed by hand.
  bool _entering = true;
  EdgeDraggingAutoScroller? _edge;

  AccountStore get _store => widget.store;
  bool get _main => widget.section == 'active';
  bool get _trash => widget.section == 'trash';

  static String? _labelOf(String? value) =>
      value == null || value.isEmpty ? null : value;

  /// Opening a note drops the label from the address. The filter stays.
  @override
  void didUpdateWidget(NotesLibrary old) {
    super.didUpdateWidget(old);
    final label = widget.initialLabel;
    if (label != null && label != old.initialLabel) _show(_labelOf(label));
  }

  @override
  void dispose() {
    _edge?.stopAutoScroll();
    _query.dispose();
    super.dispose();
  }

  /// Shows one label or, for null, all notes. An old search would hide notes.
  void _show(String? label) {
    _filter = label;
    _selected.clear();
    _query.clear();
    _search = '';
  }

  Future<_Data> _load() async {
    final notes = await _store.list('note');
    final items = await _store.list('item');
    final labels = await _store.list('label')
      ..sort(labelOrder);
    final linked = <Object?, Set<Object?>>{};
    for (final pair in await _store.list('membership')) {
      if (pair['linked'] == true) {
        (linked[pair['note_id']] ??= {}).add(pair['label_id']);
      }
    }
    return (
      notes: notes,
      items: itemsByNote(items),
      labels: labels,
      linked: linked,
    );
  }

  static String _stateOf(Document note) => note['trashed_at'] != null
      ? 'trash'
      : note['archived_at'] != null
      ? 'archived'
      : 'active';

  List<Document> _sorted(Iterable<Document> notes, NoteSort sort) {
    DateTime date(Document note, String key) =>
        DateTime.tryParse(_text(note, key)) ??
        DateTime.tryParse(_text(note, 'updated_at')) ??
        DateTime.utc(1970);
    final key = sort == NoteSort.modified ? 'updated_at' : 'created_at';
    final dates = {for (final n in notes) n['note_id']: date(n, key)};
    final places = sort == NoteSort.custom
        ? {for (final (i, id) in _store.notesOrder.indexed) id: i}
        : const <String, int>{};
    return notes.toList()..sort((a, b) {
      final pinned =
          (b['pinned'] == true ? 1 : 0) - (a['pinned'] == true ? 1 : 0);
      if (pinned != 0) return pinned;
      // Notes that were never placed come first, newest at the top.
      final place = (places[a['note_id']] ?? -1).compareTo(
        places[b['note_id']] ?? -1,
      );
      if (place != 0) return place;
      final time = dates[b['note_id']]!.compareTo(dates[a['note_id']]!);
      return time != 0
          ? time
          : _text(a, 'note_id').compareTo(_text(b, 'note_id'));
    });
  }

  // Navigation

  Future<void> _openMenu(_Data? data) async {
    if (_menu) return;
    _menu = true;
    final choice = await openNotesDrawer(
      context,
      labels: data?.labels ?? const [],
      current: (
        place: !_main
            ? _trash
                  ? NotesPlace.deleted
                  : NotesPlace.archive
            : _filter == null
            ? NotesPlace.notes
            : NotesPlace.label,
        label: _main ? _filter : null,
      ),
    );
    _menu = false;
    if (choice == null || !mounted || !_store.active) return;
    switch (choice.place) {
      case NotesPlace.notes || NotesPlace.label:
        if (_main) setState(() => _show(choice.label));
        context.go(
          '/notes?label=${Uri.encodeQueryComponent(choice.label ?? '')}',
        );
      case NotesPlace.editLabels:
        context.go('/notes/labels');
      case NotesPlace.newLabel:
        context.go('/notes/labels?new=1');
      case NotesPlace.archive:
        context.go('/notes/archive');
      case NotesPlace.deleted:
        context.go('/notes/trash');
    }
  }

  void _back() {
    if (_selected.isNotEmpty) return setState(_selected.clear);
    setState(() => _show(null));
    context.go('/notes?label=');
  }

  // Creating and deleting

  Future<void> _create() async {
    if (_picking) return;
    _picking = true;
    final kind = await showFloatingMenu<String>(
      _plus.currentContext!,
      label: 'New note',
      inset: 4,
      choices: const [
        (value: 'text', label: 'Text', icon: Icons.notes),
        (value: 'checklist', label: 'List', icon: Icons.check_box_outlined),
      ],
    );
    _picking = false;
    if (kind != null && mounted && _store.active) startNote(context, kind);
  }

  Future<void> _deleteAll(List<Document> notes) async {
    final ids = [for (final note in notes) _text(note, 'note_id')];
    if (_deleting ||
        !await confirmAction(
          context,
          'Delete all notes?',
          'All notes in Deleted will be permanently deleted. This action cannot be undone.',
          'Delete all',
        ) ||
        !mounted ||
        _deleting ||
        !_store.active) {
      return;
    }
    final host = ScaffoldMessenger.of(context);
    final store = _store;
    setState(() => _deleting = true);
    final result = await store.purgeTrash(ids);
    await _sweep(store);
    if (mounted) setState(() => _deleting = false);
    if (!store.active) return;
    showNotice(
      host,
      result.failed > 0
          ? '${countNotes(result.deleted)} deleted. ${countNotes(result.failed)} couldn’t be deleted. Please try again.'
          : result.deleted == 0
          ? 'No notes left to delete'
          : '${countNotes(result.deleted)} permanently deleted',
    );
  }

  // Swipe, selection and order

  Future<void> _swiped(String id) async {
    setState(() {
      _gone.add(id);
      _selected.remove(id);
    });
    final kept = await moveNotes(
      ScaffoldMessenger.of(context),
      _store,
      [id],
      command: 'note.archive',
      onUndo: () {
        if (mounted) setState(() => _gone.remove(id));
      },
    );
    if (!kept && mounted) setState(() => _gone.remove(id));
  }

  void _toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _select(String id) {
    if (_selected.contains(id)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.mediumImpact();
    setState(() => _selected.add(id));
  }

  /// Leaves selection mode and runs [work] on what was selected.
  Future<void> _act(
    List<String> ids,
    Future<void> Function() work, [
    String? done,
  ]) async {
    final host = ScaffoldMessenger.of(context);
    final store = _store;
    setState(_selected.clear);
    try {
      await work();
      if (done != null && store.active) showNotice(host, done);
    } catch (_) {
      if (store.active) {
        showNotice(host, 'Couldn’t finish this action. Please try again.');
      }
    }
  }

  void _changeSort(NoteSort sort, _Data data) {
    // Custom starts from the order that is on screen.
    final order = sort == NoteSort.custom && _store.notesOrder.isEmpty
        ? _ids(_sorted(data.notes, _store.notesSort))
        : null;
    setState(() => _store.sortNotes(sort, order));
  }

  static List<String> _ids(List<Document> notes) => [
    for (final note in notes) _text(note, 'note_id'),
  ];

  /// Puts [id] where [target] is now. Notes hidden by a filter keep their place.
  void _place(String id, String target, _Data data) {
    final order = _ids(_sorted(data.notes, NoteSort.custom));
    final to = order.indexOf(target);
    if (!order.remove(id) || to < 0) return;
    order.insert(to, id);
    HapticFeedback.lightImpact();
    setState(() {
      _selected.clear();
      _store.sortNotes(NoteSort.custom, order);
    });
  }

  @override
  Widget build(BuildContext context) => LiveQuery(
    source: _store,
    load: _load,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (snapshot.hasError) {
        return DayPage(_title, const [
          Text('Couldn’t load your notes. Please try again.'),
        ], onBack: _main ? null : () => context.pop());
      }
      if (data == null) return const Scaffold(body: QuietProgress());
      return _library(context, data);
    },
  );

  String get _title => switch (widget.section) {
    'archived' => 'Archive',
    'trash' => 'Deleted',
    _ => 'Notes',
  };

  Widget _library(BuildContext context, _Data data) {
    final needle = _search.trim().toLowerCase();
    // A label removed elsewhere can no longer be shown.
    final label = !_main || _filter == null
        ? null
        : data.labels.where((l) => l['label_id'] == _filter).firstOrNull;
    final filter = label?['label_id'];
    bool matches(Document note) {
      final id = note['note_id'];
      if (filter != null && data.linked[id]?.contains(filter) != true) {
        return false;
      }
      return needle.isEmpty ||
          _text(note, 'title').toLowerCase().contains(needle) ||
          _text(note, 'body').toLowerCase().contains(needle) ||
          (data.items[id] ?? const <Document>[]).any(
            (item) => _text(item, 'content').toLowerCase().contains(needle),
          );
    }

    for (final note in data.notes) {
      if (_stateOf(note) != 'active') _gone.remove(note['note_id']);
    }
    final notes = _sorted(
      data.notes.where(
        (n) =>
            _stateOf(n) == widget.section &&
            !_gone.contains(n['note_id']) &&
            matches(n),
      ),
      _main ? _store.notesSort : NoteSort.modified,
    );
    // A label also shows its archived notes, so none of them seem lost.
    final archived = filter == null
        ? const <Document>[]
        : _sorted(
            data.notes.where((n) => _stateOf(n) == 'archived' && matches(n)),
            NoteSort.modified,
          );
    final shown = {..._ids(notes), ..._ids(archived)};
    _selected.retainAll(shown);
    final chosen = [
      for (final note in [...notes, ...archived])
        if (_selected.contains(note['note_id'])) note,
    ];
    final selecting = chosen.isNotEmpty;
    final t = Theme.of(context).textTheme;
    final arrange =
        _main && _store.notesSort == NoteSort.custom && needle.isEmpty;

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
      child: Caption(text),
    );
    Widget cards(List<Document> notes, {bool swipe = false}) => _Masonry(
      grid: _store.notesGrid && !_trash,
      children: [
        for (final (i, note) in notes.indexed)
          Reveal(
            key: ValueKey(note['note_id']),
            order: i,
            play: needle.isEmpty && _entering,
            child: _card(data, note, swipe: swipe, arrange: swipe && arrange),
          ),
      ],
    );

    final pinned = notes.where((n) => _main && n['pinned'] == true).toList();
    final others = notes.where((n) => !_main || n['pinned'] != true).toList();
    // The grid fills the screen. A list keeps a comfortable reading width.
    final width = _store.notesGrid && !_trash ? double.infinity : 728.0;
    final large = crowded(context);
    final clear = _DeleteAll(_deleting ? null : () => _deleteAll(notes));
    final offerClear = _trash && (notes.isNotEmpty || _deleting);
    return PopScope<Object?>(
      canPop: !selecting && (!_main || _filter == null),
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        floatingActionButton: _main && !selecting
            ? AddButton(
                key: _plus,
                tooltip: 'New note',
                inset: MediaQuery.paddingOf(context).bottom,
                onPressed: _create,
              )
            : null,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width + 24),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: FadeThrough(
                      child: selecting
                          ? KeyedSubtree(
                              key: const ValueKey('selection-bar'),
                              child: _selectionBar(context, chosen),
                            )
                          : KeyedSubtree(
                              key: const ValueKey('search-bar'),
                              child: _trash
                                  ? _deletedBar(
                                      data,
                                      offerClear && !large ? clear : null,
                                    )
                                  : _searchBar(context, data),
                            ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: PageScroll(
                  onRefresh: _main ? () => refreshWorkspace(context) : null,
                  padding: EdgeInsets.fromLTRB(
                    12,
                    4,
                    12,
                    (_main ? 88 : 24) + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: width),
                      child: FadeThrough(
                        child: Column(
                          key: ValueKey((_store.notesGrid, filter)),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (label != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    _text(label, 'name'),
                                    style: t.subpageTitle,
                                  ),
                                ),
                              ),
                            if (_trash) ...[
                              if (offerClear && large) clear,
                              const SizedBox(height: 8),
                              const InfoBox(
                                'Deleted notes are permanently removed 30 days after the server accepts the move.',
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (notes.isEmpty && archived.isEmpty)
                              _Empty(
                                needle.isNotEmpty
                                    ? Icons.search
                                    : _trash
                                    ? Icons.delete_outline
                                    : !_main
                                    ? Icons.archive_outlined
                                    : label != null
                                    ? Icons.label_outline
                                    : Icons.lightbulb_outline,
                                needle.isNotEmpty
                                    ? 'No matching notes'
                                    : _trash
                                    ? 'No deleted notes'
                                    : !_main
                                    ? 'No archived notes'
                                    : label != null
                                    ? 'No notes with this label yet'
                                    : 'No notes yet',
                              ),
                            if (pinned.isNotEmpty) ...[
                              heading('Pinned'),
                              cards(pinned, swipe: true),
                              if (others.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                heading('Others'),
                              ],
                            ] else
                              const SizedBox(height: 4),
                            if (others.isNotEmpty) cards(others, swipe: _main),
                            if (archived.isNotEmpty) ...[
                              if (notes.isNotEmpty) const SizedBox(height: 12),
                              heading('Archive'),
                              cards(archived),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuButton(_Data data) => IconButton(
    tooltip: 'Open menu',
    onPressed: () => _openMenu(data),
    icon: Icon(Icons.menu, size: 22, color: context.palette.ink),
  );

  Widget _searchBar(BuildContext context, _Data data) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final grid = _store.notesGrid;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: p.hairline),
        boxShadow: softShadow(2, 8, .05),
      ),
      child: Row(
        children: [
          _menuButton(data),
          Expanded(
            child: TextField(
              controller: _query,
              onChanged: (s) => setState(() => _search = s),
              style: t.bodyLarge,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: _main ? 'Search notes' : 'Search archive',
                hintStyle: t.bodyLarge!.copyWith(color: p.muted),
                hintMaxLines: 1,
                filled: false,
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
              ),
            ),
          ),
          if (_search.isNotEmpty)
            IconButton(
              tooltip: 'Clear search',
              onPressed: () {
                _query.clear();
                setState(() => _search = '');
              },
              icon: const Icon(Icons.close, size: 20),
            ),
          IconButton(
            tooltip: grid ? 'Switch to list view' : 'Switch to grid view',
            onPressed: () => setState(() {
              _entering = false;
              _store.showNotesGrid(!grid);
            }),
            icon: Icon(
              grid ? Icons.view_agenda_outlined : Icons.grid_view,
              size: 21,
            ),
          ),
          if (_main)
            Builder(
              builder: (anchor) => IconButton(
                tooltip: 'Sort notes',
                icon: const Icon(Icons.sort, size: 22),
                onPressed: () async {
                  final sort = await showFloatingMenu<NoteSort>(
                    anchor,
                    label: 'Sort by',
                    heading: true,
                    selected: _store.notesSort,
                    choices: [
                      for (final sort in NoteSort.values)
                        (value: sort, label: sort.label, icon: null),
                    ],
                  );
                  if (sort != null && mounted && _store.active) {
                    _changeSort(sort, data);
                  }
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _deletedBar(_Data data, Widget? action) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 52),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        spacing: 8,
        children: [
          _menuButton(data),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                'Deleted',
                style: Theme.of(context).textTheme.subpageTitle,
              ),
            ),
          ),
          ?action,
        ],
      ),
    ),
  );

  Widget _selectionBar(BuildContext context, List<Document> chosen) {
    final p = context.palette;
    final ids = _ids(chosen);
    final store = _store;
    final pinned = chosen.every((n) => n['pinned'] == true);
    final archived = chosen.every((n) => n['archived_at'] != null);
    final colors = {
      for (final n in chosen) n['color_id'] as String? ?? 'plain',
    };
    Future<void> move(String command, {bool archived = true}) => _act(
      ids,
      () => moveNotes(
        ScaffoldMessenger.of(context),
        store,
        ids,
        command: command,
        archived: archived,
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Close selection',
            onPressed: () => setState(_selected.clear),
            icon: const Icon(Icons.close, size: 22),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  liveRegion: true,
                  label: '${ids.length} selected',
                  excludeSemantics: true,
                  child: Text(
                    '${ids.length}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: pinned ? 'Unpin' : 'Pin',
            onPressed: () => _act(ids, () => pinNotes(store, ids, !pinned)),
            icon: Icon(
              pinned ? Icons.push_pin : Icons.push_pin_outlined,
              size: 22,
              color: pinned ? p.action : null,
            ),
          ),
          IconButton(
            tooltip: 'Note colour',
            onPressed: () async {
              final color = await pickNoteColor(
                context,
                colors.length == 1 ? colors.single : null,
              );
              if (color == null || !mounted || !store.active) return;
              await _act(ids, () => colorNotes(store, ids, color));
            },
            icon: const Icon(Icons.palette_outlined, size: 22),
          ),
          IconButton(
            tooltip: 'Label',
            onPressed: () async {
              await showNoteLabels(context, store, ids);
              if (mounted) setState(_selected.clear);
            },
            icon: const Icon(Icons.label_outline, size: 22),
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert, size: 22),
            position: PopupMenuPosition.under,
            onSelected: (action) => switch (action) {
              'archive' => move('note.archive', archived: !archived),
              'delete' => move('note.trash'),
              'copy' => _act(
                ids,
                () => copyNotes(store, ids),
                ids.length == 1 ? 'Note copied' : '${ids.length} notes copied',
              ),
              _ => _act(ids, () async {
                final text = await notesAsText(store, ids);
                if (text.isEmpty) throw StateError('Nothing to send');
                await sendText(text);
              }),
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'archive',
                child: Text(archived ? 'Unarchive' : 'Archive'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
              const PopupMenuItem(value: 'copy', child: Text('Make a copy')),
              const PopupMenuItem(
                value: 'send',
                child: Arriving(child: Text('Send')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _card(
    _Data data,
    Document note, {
    required bool swipe,
    required bool arrange,
  }) {
    final id = _text(note, 'note_id');
    if (_trash) {
      return _NoteCard(
        note: note,
        items: data.items[id] ?? const [],
        images: _store.images?.of(id) ?? const [],
        footer: _TrashFooter(note, _store),
      );
    }
    final selecting = _selected.isNotEmpty;
    final selected = _selected.contains(id);
    Widget face({VoidCallback? onLongPress}) => _NoteCard(
      note: note,
      items: data.items[id] ?? const [],
      labels: [
        for (final label in data.labels)
          if (data.linked[id]?.contains(label['label_id']) ?? false)
            _text(label, 'name'),
      ],
      images: _store.images?.of(id) ?? const [],
      selected: selected,
      onLongPress: onLongPress,
      onTap: () {
        if (selecting) return _toggle(id);
        _store
          ..opening = note
          ..openingItems = data.items[id] ?? const [];
        OriginCard.opened = id;
        context.go('/notes/edit/$id');
      },
    );
    Widget card = arrange
        ? _Arrange(
            id: id,
            group: note['pinned'] == true,
            onHold: () => _select(id),
            onPlace: (from) => _place(from, id, data),
            scroller: (context) => _edge = EdgeDraggingAutoScroller(
              Scrollable.of(context),
              velocityScalar: 20,
            ),
            child: face(),
          )
        : face(onLongPress: () => selecting ? _toggle(id) : _select(id));
    card = OriginCard(id: id, child: card);
    if (!swipe) return card;
    return Dismissible(
      key: ValueKey('swipe-$id'),
      // A plain swipe moves between the main pages. Hold a note first, and a
      // swipe archives it.
      direction: selected ? DismissDirection.horizontal : DismissDirection.none,
      resizeDuration: MediaQuery.disableAnimationsOf(context)
          ? null
          : Motion.navigation,
      onDismissed: (_) => unawaited(_swiped(id)),
      child: card,
    );
  }
}

/// Two equal columns, or one column as a list. Very large text uses the list.
class _Masonry extends StatelessWidget {
  const _Masonry({required this.grid, required this.children});
  final bool grid;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MasonryGrid(
    columns: grid && MediaQuery.textScalerOf(context).scale(15) < 20 ? 2 : 1,
    gap: 8,
    children: children,
  );
}

/// Holds a card to select it. Moving on from there drags it to a new place.
class _Arrange extends StatefulWidget {
  const _Arrange({
    required this.id,
    required this.group,
    required this.onHold,
    required this.onPlace,
    required this.scroller,
    required this.child,
  });
  final String id;

  /// Pinned and other notes keep their own order.
  final bool group;
  final VoidCallback onHold;
  final ValueChanged<String> onPlace;
  final EdgeDraggingAutoScroller Function(BuildContext) scroller;
  final Widget child;

  @override
  State<_Arrange> createState() => _ArrangeState();
}

class _ArrangeState extends State<_Arrange> {
  EdgeDraggingAutoScroller? _edge;

  void _stop() => _edge?.stopAutoScroll();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => DragTarget<({String id, bool group})>(
      onWillAcceptWithDetails: (drag) =>
          drag.data.id != widget.id && drag.data.group == widget.group,
      onAcceptWithDetails: (drag) => widget.onPlace(drag.data.id),
      builder: (context, over, _) => LongPressDraggable(
        data: (id: widget.id, group: widget.group),
        hapticFeedbackOnStart: false,
        onDragStarted: () {
          _edge = widget.scroller(context);
          widget.onHold();
        },
        onDragUpdate: (drag) => _edge?.startAutoScrollIfNecessary(
          Rect.fromCenter(center: drag.globalPosition, width: 1, height: 160),
        ),
        onDragEnd: (_) => _stop(),
        onDraggableCanceled: (_, _) => _stop(),
        feedback: SizedBox(
          width: box.maxWidth,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: Space.control,
                boxShadow: softShadow(8, 20, .22),
              ),
              child: widget.child,
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: .25, child: widget.child),
        child: Semantics(
          onLongPress: widget.onHold,
          child: AnimatedScale(
            scale: over.isEmpty ? 1 : .94,
            duration: Motion.of(context, Motion.selection),
            curve: enterCurve,
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 96, bottom: 24),
      child: Column(
        spacing: 16,
        children: [
          Icon(icon, size: 72, color: p.action.withValues(alpha: .55)),
          Text(
            text,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium!
                .copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }
}

/// Deleted header action. Shows progress while [onTap] is null.
class _DeleteAll extends StatelessWidget {
  const _DeleteAll(this.onTap);
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (fill, ink) = context.palette.tone(Tone.error);
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: fill,
        foregroundColor: ink,
        disabledBackgroundColor: fill,
        disabledForegroundColor: ink,
        shape: const StadiumBorder(),
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontWeight: FontWeight.w500),
      ),
      icon: onTap == null
          ? SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: ink),
            )
          : const Icon(Icons.delete_outline, size: 18),
      label: Text(onTap == null ? 'Deleting…' : 'Delete All'),
      onPressed: onTap,
    );
  }
}

/// Flat outlined card used by Notes, Archive and Deleted.
class _NoteCard extends StatelessWidget {
  const _NoteCard({
    required this.note,
    required this.items,
    this.labels = const [],
    this.images = const [],
    this.selected = false,
    this.footer,
    this.onTap,
    this.onLongPress,
  });
  final Document note;
  final List<Document> items;
  final List<String> labels;
  final List<File> images;
  final bool selected;
  final Widget? footer;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final color =
        NoteColor.values.where((c) => c.name == note['color_id']).firstOrNull ??
        NoteColor.plain;
    final plain = color == NoteColor.plain;
    final title = _text(note, 'title'), body = _text(note, 'body');
    final checklist = note['kind'] == 'checklist';
    final n = p.noteStyle(color);
    final copy = t.copy.copyWith(color: plain ? n.soft : n.ink);
    final quiet = copy.copyWith(color: plain ? p.muted : n.soft);
    // An item without text only matters where the list is edited.
    final shown = items.where((i) => hasContent(_text(i, 'content')));
    final open = shown.where((i) => i['completed'] != true).toList();
    final done = shown.length - open.length;
    const limit = 8;
    final parts = [
      if (hasContent(title))
        Text(
          title,
          style: t.rowTitle.copyWith(color: n.ink),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      if (!checklist && hasContent(body))
        Text(body, style: copy, maxLines: 10, overflow: TextOverflow.ellipsis),
      if (checklist && shown.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            for (final item in open.take(limit))
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.check_box_outline_blank,
                      size: 16,
                      color: plain ? p.outline : n.soft,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      _text(item, 'content'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: copy,
                    ),
                  ),
                ],
              ),
            if (open.length > limit)
              Text('+ ${open.length - limit} more', style: quiet),
            if (done > 0)
              Text(
                '+ $done checked ${done == 1 ? 'item' : 'items'}',
                style: quiet,
              ),
          ],
        ),
      if (labels.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final label in labels.take(3))
                Pill(label, tone: Tone.neutral, fill: n.tint, ink: n.soft),
              if (labels.length > 3)
                Pill(
                  '+${labels.length - 3}',
                  tone: Tone.neutral,
                  fill: n.tint,
                  ink: n.soft,
                ),
            ],
          ),
        ),
    ];
    return Semantics(
      selected: selected,
      child: SurfaceCard(
        radius: 12,
        fill: n.fill,
        edge: selected ? n.accent : n.edge,
        stroke: selected ? 2.5 : 1,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (images.isNotEmpty)
              NotePicture(
                images.first,
                more: images.length - 1,
                maxHeight: 220,
              ),
            if (parts.isNotEmpty || images.isEmpty || footer != null)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    if (parts.isEmpty && images.isEmpty)
                      Text('Empty note', style: quiet),
                    ...parts,
                    if (footer != null) NoteTheme(n, child: footer!),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Pictures left behind are tried again when the account next opens.
Future<void> _sweep(AccountStore store) async {
  try {
    await store.sweepImages();
  } catch (_) {}
}

/// Days left, Restore and permanent deletion.
class _TrashFooter extends StatelessWidget {
  const _TrashFooter(this.note, this.store);
  final Document note;
  final AccountStore store;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final key = NoteKey('note', _text(note, 'note_id'));
    final purge = DateTime.tryParse(_text(note, 'purge_after'));
    final days = purge == null
        ? null
        : (purge.difference(displayTime(context)).inMilliseconds /
                  Duration.millisecondsPerDay)
              .ceil();
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text(
          days == null
              ? 'Deleted'
              : days <= 0
              ? 'Pending removal'
              : days == 1
              ? '1 day remaining'
              : '$days days remaining',
          style: t.rowDetail.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => store.edit(key, 'note.restore', {}, {
                'trashed_at': null,
                'purge_after': null,
                'updated_at': _time(),
              }),
              child: const Text('Restore'),
            ),
            IconButton(
              tooltip: 'Delete permanently',
              icon: const Icon(Icons.delete_outline, size: 20),
              onPressed: () async {
                if (await confirmAction(
                      context,
                      'Delete permanently?',
                      'This note cannot be restored.',
                      'Delete permanently',
                    ) &&
                    store.active) {
                  await store.edit(key, 'note.purge', {}, {});
                  await _sweep(store);
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}
