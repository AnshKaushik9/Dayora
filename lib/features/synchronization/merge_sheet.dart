import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/controls.dart';
import '../../shared/surface.dart';
import '../notes/account_store.dart';
import 'compare.dart';
import 'conflicts.dart';
import 'reconcile.dart';

/// Lets the user put one version together from both. Returns the values of the
/// fields that differ, or null when nothing was saved.
Future<Document?> reviewMerge(BuildContext context, SyncConflict conflict) =>
    showDaySheet<Document>(context, (_) => _MergeSheet(conflict));

/// Longest texts that the server stores.
const _limits = {
  ('note', 'title'): 500,
  ('note', 'body'): 100000,
  ('item', 'content'): 2000,
  ('schedule', 'title'): 160,
  ('schedule', 'message'): 2000,
};

class _MergeSheet extends StatefulWidget {
  const _MergeSheet(this.conflict);
  final SyncConflict conflict;

  @override
  State<_MergeSheet> createState() => _MergeSheetState();
}

class _MergeSheetState extends State<_MergeSheet> {
  late final compared = widget.conflict.compared;
  late final Document local = {
    ...?compared.base ?? compared.cloud,
    ...compared.mine,
  };
  Document get cloud => compared.cloud!;

  late final fields = inOrder(
    compared.clashes.where((field) => field != 'position'),
  );
  late final chosen = {for (final field in fields) field: 0};
  late final texts = {
    for (final field in fields)
      if (_isText(field))
        field: TextEditingController(text: _text(local, field)),
  };

  static bool _isText(String field) =>
      const {'title', 'body', 'content', 'message'}.contains(field);
  static bool _isLong(String field) => field == 'body' || field == 'message';
  static String _text(Document state, String field) => '${state[field] ?? ''}';

  @override
  void dispose() {
    for (final text in texts.values) {
      text.dispose();
    }
    super.dispose();
  }

  void _choose(String field, int side) => setState(() {
    chosen[field] = side;
    final here = _text(local, field), there = _text(cloud, field);
    texts[field]?.text = switch (side) {
      0 => here,
      1 => there,
      _ => [there, here].where((text) => text.isNotEmpty).join('\n\n'),
    };
  });

  void _save() {
    final values = <String, Object?>{};
    for (final field in fields) {
      final side = chosen[field] == 1 ? cloud : local;
      if (texts[field] case final text?) {
        values[field] = text.text;
      } else if (field == 'time') {
        for (final part in scheduleTime) {
          values[part] = side[part];
        }
      } else {
        values[field] = side[field];
      }
    }
    Navigator.pop(context, values);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final kind = widget.conflict.key.kind;
    // A reminder without a title cannot be stored.
    final incomplete =
        kind == 'schedule' &&
        texts['title'] != null &&
        !hasContent(texts['title']!.text);
    return SheetFrame(
      title: 'Review and merge',
      spacing: 16,
      footer: [
        QuietButton('Cancel', () => Navigator.pop(context)),
        Flexible(
          child: ActionButton('Save', incomplete ? null : _save, pill: true),
        ),
      ],
      children: [
        Text(
          'Choose a side for each difference. Texts can be edited before you save.',
          style: t.bodyMedium,
        ),
        for (final field in fields)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Caption(labelOf(field)),
              SegmentedTabs(
                ['This device', 'Cloud', if (_isLong(field)) 'Both'],
                chosen[field]!,
                (side) => _choose(field, side),
              ),
              if (texts[field] case final text?)
                TextField(
                  controller: text,
                  minLines: _isLong(field) ? 3 : 1,
                  maxLines: _isLong(field) ? 8 : 3,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(_limits[(kind, field)]),
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Merged ${labelOf(field).toLowerCase()}',
                    errorText: incomplete && field == 'title'
                        ? 'Enter a title.'
                        : null,
                  ),
                )
              else
                Text(
                  valueOf(context, chosen[field] == 1 ? cloud : local, field),
                  style: t.bodyLarge,
                ),
            ],
          ),
      ],
    );
  }
}
