import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import 'account_store.dart';
import 'note_actions.dart';

String _text(Document row, String key) => row[key] as String? ?? '';

/// Creates, renames and deletes labels in place.
class LabelsPage extends StatefulWidget {
  const LabelsPage(this.store, {this.create = false, super.key});
  final AccountStore store;

  /// Starts with the new label field ready for typing.
  final bool create;

  @override
  State<LabelsPage> createState() => _LabelsPageState();
}

class _LabelsPageState extends State<LabelsPage> {
  static const _new = '';
  final _input = TextEditingController();

  /// Label being edited, [_new] for a new one, or null.
  late String? _editing = widget.create ? _new : null;
  String _initial = '';
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _close() => setState(() {
    _editing = null;
    _error = null;
  });

  Future<void> _open(String id, String name) async {
    if (_busy || _editing == id || !await _save(leaving: true) || !mounted) {
      return;
    }
    setState(() {
      _editing = id;
      _error = null;
      _initial = name;
      _input.value = TextEditingValue(
        text: name,
        selection: TextSelection.collapsed(offset: name.length),
      );
    });
  }

  /// Returns false when the typed name cannot be saved yet. Leaving without a
  /// name drops the entry.
  Future<bool> _save({bool leaving = false}) async {
    final id = _editing;
    if (id == null) return true;
    if (_busy) return false;
    final name = _input.text.trim();
    if (name == _initial && id != _new || leaving && name.isEmpty) {
      _close();
      return true;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await saveLabel(
      widget.store,
      name,
      id: id == _new ? null : id,
    );
    if (!mounted) return error == null;
    setState(() {
      _busy = false;
      _error = error;
      if (error == null) _editing = null;
    });
    return error == null;
  }

  Future<void> _leave() async {
    // A save that is under way finishes without this page.
    if ((_busy || await _save(leaving: true)) && mounted) context.pop();
  }

  Future<void> _delete(String id) async {
    if (!await confirmAction(
          context,
          'Delete label?',
          'The label is removed from all of your notes. Your notes are kept.',
          'Delete',
        ) ||
        !mounted ||
        !widget.store.active) {
      return;
    }
    _close();
    await widget.store.edit(NoteKey('label', id), 'label.remove', {}, {});
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: _editing == null,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) unawaited(_leave());
    },
    child: LiveQuery(
      source: widget.store,
      load: () async => await widget.store.list('label')
        ..sort(labelOrder),
      builder: (context, snapshot) => DayPage(
        'Edit labels',
        [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row(_new, ''),
              for (final label in snapshot.data ?? <Document>[])
                _row(_text(label, 'label_id'), _text(label, 'name')),
            ],
          ),
          if (snapshot.hasError)
            const Text('Couldn’t load your labels. Go back and try again.'),
        ],
        form: true,
        onBack: _leave,
      ),
    ),
  );

  Widget _row(String id, String name) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final fresh = id == _new;
    final editing = _editing == id;
    final line = BorderSide(
      color: editing ? p.divider : p.divider.withValues(alpha: 0),
    );
    return AnimatedContainer(
      key: ValueKey('label-$id'),
      duration: Motion.of(context, Motion.selection),
      decoration: BoxDecoration(
        border: Border(top: line, bottom: line),
      ),
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(
        children: [
          if (!editing)
            fresh
                ? IconButton(
                    tooltip: 'New label',
                    onPressed: () => _open(id, name),
                    icon: const Icon(Icons.add, size: 22),
                  )
                : SizedBox(
                    width: 48,
                    child: Icon(Icons.label_outline, size: 22, color: p.body),
                  )
          else if (fresh)
            IconButton(
              tooltip: 'Cancel',
              onPressed: _busy ? null : _close,
              icon: const Icon(Icons.close, size: 22),
            )
          else
            IconButton(
              tooltip: 'Delete label',
              onPressed: _busy ? null : () => _delete(id),
              icon: const Icon(Icons.delete_outline, size: 22),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: editing
                ? TextField(
                    controller: _input,
                    autofocus: true,
                    readOnly: _busy,
                    maxLength: 80,
                    style: t.bodyLarge,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    // Keeps the keyboard while a name is being corrected.
                    onEditingComplete: () => unawaited(_save()),
                    decoration: InputDecoration(
                      hintText: fresh ? 'Create new label' : 'Label name',
                      hintStyle: t.bodyLarge!.copyWith(color: p.muted),
                      errorText: _error,
                      errorMaxLines: 3,
                      counterText: '',
                      filled: false,
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  )
                : Semantics(
                    button: true,
                    child: InkWell(
                      onTap: () => _open(id, name),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          fresh ? 'Create new label' : name,
                          style: t.bodyLarge!.copyWith(
                            color: fresh ? p.muted : p.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          if (editing)
            IconButton(
              tooltip: 'Save label',
              onPressed: _busy ? null : () => unawaited(_save()),
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.check, size: 22, color: p.action),
            )
          else if (!fresh)
            IconButton(
              tooltip: 'Rename label',
              onPressed: () => _open(id, name),
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
        ],
      ),
    );
  }
}
