import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import 'account_store.dart';

/// One line of a checklist on screen.
///
/// It keeps its text field and cursor for as long as the list is open. What
/// happens in the database, during synchronization or to other lines never
/// replaces them.
class ChecklistEntry extends ChangeNotifier {
  ChecklistEntry._(
    this.id,
    this.position, {
    String content = '',
    this.done = false,
    this.stored = false,
    this.entering = false,
  }) : text = TextEditingController(text: content),
       _saved = content;

  /// Changes only when an empty draft was discarded. The server never sees the
  /// same id twice.
  String id;
  BigInt position;
  bool done;

  /// The database knows this line.
  bool stored;

  /// Opens or closes its space. Set for lines added or removed by hand.
  bool entering, leaving = false;
  final TextEditingController text;
  final focus = FocusNode(debugLabel: 'list item');

  String _saved;
  Timer? _timer;

  bool get edited => text.text != _saved;

  /// Lines without text are kept, but they are not counted as something to do.
  bool get counts => done || hasContent(text.text);

  bool get fits => text.text.runes.length <= Checklist.limit;

  void _changed() => notifyListeners();

  @override
  void dispose() {
    _timer?.cancel();
    text.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// The items of the open checklist.
///
/// A change shows at once and is stored right after it, in order, through the
/// ordinary edits of the account. The database is read again when it changed
/// for another reason, for example after synchronizing.
class Checklist extends ChangeNotifier {
  Checklist({
    required this.store,
    required this.note,
    required this.noteStored,
    required this.enqueue,
    required this.storeNote,
    required this.onUnsaved,
    required this.onNotice,
    List<Document>? known,
    bool draft = false,
  }) {
    if (known != null) _merge(known);
    if (draft) {
      // A new list starts with one empty item, ready for typing.
      entries.add(_watch(ChecklistEntry._(_uuid.v4(), _step)));
      entries.first.focus.requestFocus();
    }
    loaded = known != null || draft;
    store.addListener(refresh);
  }

  static const _uuid = Uuid();
  static final _step = BigInt.from(1024);
  static const limit = 2000;

  final AccountStore store;

  /// Id of the note, and whether the database has it yet.
  final String Function() note;
  final bool Function() noteStored;

  /// Runs a write after all earlier ones of this editor.
  final Future<void> Function(Future<void> Function() work) enqueue;

  /// Stores a new note together with [draftWrites].
  final Future<void> Function() storeNote;

  /// Something on screen is not stored yet, or a change was taken back.
  final void Function(String message) onUnsaved, onNotice;

  /// In the order on screen.
  final entries = <ChecklistEntry>[];
  bool loaded = false;

  /// Lines that are staying.
  Iterable<ChecklistEntry> get lines => entries.where((e) => !e.leaving);

  /// Nothing more than the empty item every new list starts with. Empty items
  /// that were added by hand are kept like any others.
  bool get blank =>
      lines.length <= 1 && !lines.any((e) => hasContent(e.text.text));

  /// A line is being moved. Nothing from outside may change the list meanwhile.
  bool _held = false;
  bool get held => _held;
  set held(bool value) {
    _held = value;
    if (!value) unawaited(refresh());
  }

  int _changes = 0, _writing = 0;
  bool _reading = false, _again = false, _closed = false, _entered = false;

  /// Text is stored as soon as the cursor leaves it.
  ChecklistEntry _watch(ChecklistEntry entry) {
    entry.focus.addListener(() {
      if (!entry.focus.hasFocus && entry.edited) unawaited(flush(entry));
    });
    return entry;
  }

  // Reading

  Future<void> refresh() async {
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      do {
        _again = false;
        // The last write reads again when it is done.
        if (_closed || _held || _writing > 0 || !store.active) return;
        final before = _changes;
        final rows = noteStored()
            ? await store.list('item', parent: note())
            : const <Document>[];
        if (_closed || _held || _writing > 0) return;
        if (before != _changes) {
          _again = true;
          continue;
        }
        _merge(rows);
      } while (_again);
    } catch (_) {
      // A closing account ends the read. The lines on screen stay.
    } finally {
      _reading = false;
    }
  }

  void _merge(List<Document> rows) {
    final known = {for (final entry in entries) entry.id: entry};
    final present = <String>{};
    var changed = !loaded;
    loaded = true;
    for (final row in rows) {
      final id = row['item_id'] as String? ?? '';
      final content = row['content'] as String? ?? '';
      final done = row['completed'] == true;
      final position =
          BigInt.tryParse(row['position'] as String? ?? '') ?? BigInt.zero;
      present.add(id);
      final entry = known[id];
      if (entry == null) {
        entries.add(
          _watch(
            ChecklistEntry._(
              id,
              position,
              content: content,
              done: done,
              stored: true,
            ),
          ),
        );
        changed = true;
        continue;
      }
      entry.stored = true;
      var touched = false;
      // Text that is being typed is never replaced.
      if (!entry.edited && entry._saved != content && !entry.focus.hasFocus) {
        entry.text.text = entry._saved = content;
        touched = true;
      }
      if (entry.done != done) {
        entry.done = done;
        touched = changed = true;
      }
      if (entry.position != position) {
        entry.position = position;
        changed = true;
      }
      if (touched) entry._changed();
    }
    final gone = entries
        .where((e) => e.stored && !e.leaving && !present.contains(e.id))
        .toList();
    for (final entry in gone) {
      entries.remove(entry);
      _disposeLater(entry);
      changed = true;
    }
    if (!changed) return;
    _sort();
    notifyListeners();
  }

  void _sort() => entries.sort((a, b) {
    final order = a.position.compareTo(b.position);
    return order == 0 ? a.id.compareTo(b.id) : order;
  });

  /// The row still uses the controller until the next frame has been built.
  static void _disposeLater(ChecklistEntry entry) {
    entry._timer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) => entry.dispose());
  }

  // Writing

  /// Runs [work] in order and reads the database again after the last write.
  Future<void> _write(Future<void> Function() work) async {
    _changes++;
    _writing++;
    try {
      await enqueue(work);
    } finally {
      _writing--;
      if (_writing == 0 && !_closed) unawaited(refresh());
    }
  }

  Future<void> _update(ChecklistEntry entry, Document body) =>
      store.edit(NoteKey('item', entry.id, note()), 'item.update', body, body);

  Future<void> _create(ChecklistEntry entry, String content) async {
    final body = {
      'content': content,
      'position': '${entry.position}',
      'completed': entry.done,
    };
    await store.edit(NoteKey('item', entry.id, note()), 'item.create', body, {
      ...body,
      'item_id': entry.id,
      'note_id': note(),
    });
  }

  /// Writes every line the database does not know yet, also empty ones. Runs
  /// inside the transaction that stores the note. Returns what to do once that
  /// has succeeded.
  Future<VoidCallback> draftWrites() async {
    final fresh = {
      for (final entry in lines)
        if (!entry.stored && entry.fits) entry: entry.text.text,
    };
    for (final MapEntry(key: entry, value: content) in fresh.entries) {
      await _create(entry, content);
    }
    return () {
      fresh.forEach((entry, content) {
        entry
          ..stored = true
          .._saved = content;
      });
    };
  }

  /// Stores new lines, and the new positions of [moved], in one step.
  Future<void> _storeDrafts([List<ChecklistEntry> moved = const []]) async {
    if (moved.isEmpty && lines.every((e) => e.stored)) return;
    final finish = await store.atomic(() async {
      final finish = await draftWrites();
      for (final entry in moved) {
        if (entry.stored && !entry.leaving) {
          await _update(entry, {'position': '${entry.position}'});
        }
      }
      return finish;
    });
    finish();
  }

  /// Stores what is new, and the text of [entry]. A new note is stored with its
  /// first content.
  Future<void> _add({
    List<ChecklistEntry> moved = const [],
    ChecklistEntry? entry,
  }) async {
    try {
      await _write(() async {
        if (noteStored()) {
          await _storeDrafts(moved);
        } else if (!blank) {
          await storeNote();
        }
        // The line may have been stored before with an older text.
        if (entry == null || !entry.stored || !entry.edited || entry.leaving) {
          return;
        }
        final content = entry.text.text;
        await _update(entry, {'content': content});
        entry._saved = content;
      });
    } catch (_) {
      _unsaved();
    }
  }

  void _unsaved([
    String message = 'Couldn’t save this item. Please try again.',
  ]) {
    if (!_closed && store.active) onUnsaved(message);
  }

  void _notice(String message) {
    if (!_closed && store.active) onNotice(message);
  }

  /// Text was typed. It is stored after a short pause.
  void typed(ChecklistEntry entry) {
    entry._timer?.cancel();
    entry._timer = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(flush(entry)),
    );
    // The number of items with text may have changed.
    if (hasContent(entry.text.text) != hasContent(entry._saved)) {
      notifyListeners();
    }
  }

  /// Stores the text of [entry] when it changed.
  Future<void> flush(ChecklistEntry entry) async {
    entry._timer?.cancel();
    if (_closed || entry.leaving || !entry.edited && entry.stored) return;
    if (!entry.fits) return _unsaved('Shorten this item to 2,000 characters.');
    if (!noteStored() && blank) return;
    await _add(entry: entry);
  }

  /// Stores everything that is on screen.
  Future<void> flushAll() async {
    await Future.wait([for (final entry in lines.toList()) flush(entry)]);
  }

  // Changes by hand

  /// The Enter key in [entry]. Keyboards may report one press twice.
  void enter(ChecklistEntry entry) {
    if (_entered || _closed) return;
    _entered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _entered = false);
    insertAfter(entry);
  }

  /// Opens an empty item below [entry], or at the end, with the cursor in it.
  /// Its neighbours, their text and their marks stay as they are.
  void insertAfter(ChecklistEntry? entry, [List<String> texts = const ['']]) {
    if (_closed) return;
    var at = entry == null ? entries.length : entries.indexOf(entry) + 1;
    late ChecklistEntry last;
    for (final text in texts) {
      last = _watch(
        ChecklistEntry._(
          _uuid.v4(),
          BigInt.zero,
          content: text,
          entering: true,
        ),
      );
      entries.insert(at++, last);
    }
    final moved = _place(at - texts.length, texts.length);
    _changes++;
    // The keyboard stays: the cursor moves on when the row has been built.
    last.focus.requestFocus();
    notifyListeners();
    unawaited(_add(moved: moved));
  }

  /// Gives [count] lines from [at] on positions between their neighbours. When
  /// there is no room left, all lines are numbered again. Returns the others
  /// that got a new position.
  List<ChecklistEntry> _place(int at, int count) {
    final before = at == 0 ? BigInt.zero : entries[at - 1].position;
    if (at + count == entries.length) {
      for (var i = 0; i < count; i++) {
        entries[at + i].position = before + _step * BigInt.from(i + 1);
      }
      return const [];
    }
    final room =
        (entries[at + count].position - before) ~/ BigInt.from(count + 1);
    if (room > BigInt.zero) {
      for (var i = 0; i < count; i++) {
        entries[at + i].position = before + room * BigInt.from(i + 1);
      }
      return const [];
    }
    final moved = <ChecklistEntry>[];
    for (final (i, entry) in entries.indexed) {
      final position = _step * BigInt.from(i + 1);
      if (entry.position == position) continue;
      entry.position = position;
      if (i < at || i >= at + count) moved.add(entry);
    }
    return moved;
  }

  /// Puts the cursor into the first item, or into a new one.
  void focusFirst() {
    if (_closed) return;
    if (!loaded) {
      unawaited(refresh().then((_) => loaded ? focusFirst() : null));
      return;
    }
    final first = lines.firstOrNull;
    if (first == null) return insertAfter(null);
    first.focus.requestFocus();
  }

  Future<void> tick(ChecklistEntry entry, bool done) async {
    if (entry.done == done || entry.leaving) return;
    entry
      ..done = done
      .._changed();
    notifyListeners();
    try {
      await _write(() async {
        // A line that is not stored yet takes its mark along later.
        if (entry.stored) await _update(entry, {'completed': done});
      });
    } catch (_) {
      if (entry.done == done) {
        entry
          ..done = !done
          .._changed();
        notifyListeners();
      }
      _notice('Couldn’t save this item. Please try again.');
    }
  }

  /// Moves a line. Only its new position is stored, once.
  Future<void> move(ChecklistEntry entry, int to) async {
    final from = entries.indexOf(entry);
    if (from < 0 || to == from || to < 0 || to >= entries.length) return;
    final before = {for (final e in entries) e: e.position};
    entries
      ..removeAt(from)
      ..insert(to, entry);
    final moved = [entry, ..._place(to, 1)];
    notifyListeners();
    try {
      await _write(() async {
        if (noteStored()) await _storeDrafts(moved);
      });
    } catch (_) {
      before.forEach((line, position) => line.position = position);
      _sort();
      notifyListeners();
      _notice('Couldn’t move this item. Please try again.');
    }
  }

  /// Takes a line off the list. Its space closes, then [drop] forgets it.
  Future<void> remove(ChecklistEntry entry) async {
    if (entry.leaving) return;
    entry._timer?.cancel();
    if (entry.focus.hasFocus) {
      // The keyboard stays open while there is another item to type in.
      final rest = entries.where((e) => !e.leaving || e == entry).toList();
      final at = rest.indexOf(entry);
      (at > 0 ? rest[at - 1] : rest.elementAtOrNull(at + 1))?.focus
          .requestFocus();
    }
    entry
      ..leaving = true
      .._changed();
    notifyListeners();
    try {
      await _write(() async {
        if (!entry.stored) return;
        await store.edit(NoteKey('item', entry.id, note()), 'item.remove', {}, {
          'content': '',
        });
      });
    } catch (_) {
      if (_closed) return;
      if (entries.contains(entry)) {
        entry
          ..leaving = false
          .._changed();
        notifyListeners();
      } else {
        unawaited(refresh());
      }
      _notice('Couldn’t remove this item. Please try again.');
    }
  }

  /// The space of a removed line has closed.
  void drop(ChecklistEntry entry) {
    if (_closed || !entry.leaving || !entries.remove(entry)) return;
    _disposeLater(entry);
    notifyListeners();
  }

  /// The empty draft of these lines was discarded. They become new ones.
  void renew() {
    for (final entry in entries) {
      entry
        ..id = _uuid.v4()
        ..stored = false
        .._saved = '';
    }
  }

  @override
  void dispose() {
    _closed = true;
    store.removeListener(refresh);
    // The rows are gone already. Writes that still wait only read the text.
    for (final entry in entries) {
      entry.dispose();
    }
    super.dispose();
  }
}

final _break = RegExp(r'\r\n?|\n');

/// Turns the Enter key of a many-line keyboard into [onEnter], and pasted lines
/// into [onLines]. No line break ever reaches the text.
class LineBreaks extends TextInputFormatter {
  LineBreaks({required this.onEnter, required this.onLines});
  final VoidCallback onEnter;
  final ValueChanged<List<String>> onLines;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue now,
  ) {
    final breaks = _break.allMatches(now.text).toList();
    if (breaks.length <= _break.allMatches(old.text).length) return now;
    final cursor = now.selection.isValid ? now.selection.extentOffset : -1;
    // One break right before the cursor is the Enter key, also in the middle of
    // the text. That text stays in its item.
    if (breaks.length == 1 && breaks.single.end == cursor) {
      final at = breaks.single.start;
      onEnter();
      return TextEditingValue(
        text: now.text.replaceRange(at, breaks.single.end, ''),
        selection: TextSelection.collapsed(offset: at),
      );
    }
    final parts = now.text.split(_break);
    final rest = parts.skip(1).where(hasContent).toList();
    if (rest.isNotEmpty) onLines(rest);
    return TextEditingValue(
      text: parts.first,
      selection: TextSelection.collapsed(offset: parts.first.length),
    );
  }
}
