import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';

import 'controls.dart';

class Panel extends StatelessWidget {
  const Panel(this.child, {this.note, super.key});
  final Widget child;
  final NoteColor? note;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        borderRadius: Space.card,
        color: note == null ? p.surface : p.note(note!),
        border: Border.all(color: p.divider),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class Section extends StatelessWidget {
  const Section(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(title, style: Theme.of(context).textTheme.headlineSmall),
  );
}

class SettingRow extends StatelessWidget {
  const SettingRow(this.label, this.value, this.onTap, {super.key});
  final String label, value;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: Space.target,
    title: Text(label),
    subtitle: Text(value),
    onTap: onTap,
  );
}

class NotePreview extends StatelessWidget {
  const NotePreview(
    this.title, {
    this.body = '',
    this.items = const [],
    this.color = NoteColor.plain,
    super.key,
  });
  final String title, body;
  final List<(String, bool)> items;
  final NoteColor color;
  @override
  Widget build(BuildContext context) => Panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: Space.sm),
        if (body.isNotEmpty)
          Text(body, style: Theme.of(context).textTheme.bodyLarge),
        for (final (name, done) in items)
          Text('${done ? "Done" : "To do"} · $name'),
      ],
    ),
    note: color,
  );
}

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});
  final Status status;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ink = p.status(status);
    return Container(
      decoration: BoxDecoration(
        color: p.container(ink),
        borderRadius: Space.control,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.xs,
      ),
      child: Text(
        status.label,
        style: Theme.of(context).textTheme.labelLarge!.copyWith(color: ink),
      ),
    );
  }
}

class ReminderPreview extends StatelessWidget {
  const ReminderPreview(this.title, this.time, this.priority, {super.key});
  final String title, time;
  final Status priority;
  @override
  Widget build(BuildContext context) => Panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        Text(time),
        const SizedBox(height: Space.sm),
        StatusBadge(priority),
      ],
    ),
  );
}

class FeedbackPanel extends StatelessWidget {
  const FeedbackPanel(this.message, {this.retry, super.key});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Panel(
    Column(
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            message,
            style: TextStyle(
              color: retry == null
                  ? context.palette.ink
                  : context.palette.error,
            ),
          ),
        ),
        if (retry != null) ActionButton('Retry', retry, kind: ActionKind.text),
      ],
    ),
  );
}

void notifyUser(BuildContext c, String text) =>
    ScaffoldMessenger.of(c).showSnackBar(
      SnackBar(content: Text(text)),
      snackBarAnimationStyle: AnimationStyle(
        duration: Motion.of(c),
        reverseDuration: Motion.of(c),
      ),
    );
AnimationStyle modal(BuildContext c) => AnimationStyle(
  duration: Motion.of(c, Motion.modal),
  reverseDuration: Motion.of(c, Motion.modal),
);
Future<bool?> confirm(BuildContext c, String message) => showDialog<bool>(
  context: c,
  animationStyle: modal(c),
  builder: (c) => AlertDialog(
    scrollable: true,
    constraints: const BoxConstraints(maxWidth: 560),
    content: Text(message),
    actions: [
      ActionButton(
        'Cancel',
        () => Navigator.pop(c, false),
        kind: ActionKind.text,
      ),
      ActionButton('Confirm', () => Navigator.pop(c, true)),
    ],
  ),
);

enum Creation {
  note('New note'),
  checklist('New checklist'),
  reminder('New reminder');

  const Creation(this.label);
  final String label;
}

Future<Creation?> quickCreate(BuildContext c) => showModalBottomSheet<Creation>(
  context: c,
  useSafeArea: true,
  sheetAnimationStyle: modal(c),
  builder: (c) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(Space.page),
      children: [
        const Section('Quick create'),
        for (final item in Creation.values)
          ListTile(
            minTileHeight: Space.target,
            title: Text(item.label),
            onTap: () => Navigator.pop(c, item),
          ),
      ],
    ),
  ),
);
