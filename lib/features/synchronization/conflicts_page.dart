import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../core/palette.dart';
import '../../shared/content.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/motion.dart';
import '../../shared/prompt.dart';
import '../../shared/surface.dart';
import '../notes/account_store.dart';
import 'compare.dart';
import 'merge_sheet.dart';
import 'sync_status.dart';
import 'sync_worker.dart';

/// What a command changes, in the words used elsewhere in the app.
String describeEdit(String command) => switch (command) {
  'note.create' => 'New note',
  'note.update' => 'Edited note',
  'note.pin' => 'Changed pin',
  'note.archive' => 'Changed archive',
  'note.trash' => 'Deleted note',
  'note.restore' => 'Restored note',
  'note.purge' => 'Permanently deleted note',
  'item.create' => 'New list item',
  'item.update' => 'Edited list item',
  'item.remove' => 'Removed list item',
  'label.create' => 'New label',
  'label.update' => 'Renamed label',
  'label.remove' => 'Removed label',
  'membership.link' => 'Added label to note',
  'membership.unlink' => 'Removed label from note',
  'profile.update' => 'Edited profile',
  _ when command.startsWith('schedule.') => 'Reminder or alarm',
  _ when command.startsWith('occurrence.') => 'Reminder outcome',
  _ => 'Account change',
};

typedef _Data = ({SyncWork work, DateTime? checked});

/// Changes that need a decision, and those still waiting to be sent.
class ConflictsPage extends ConsumerStatefulWidget {
  const ConflictsPage(this.store, {super.key});
  final AccountStore store;

  @override
  ConsumerState<ConflictsPage> createState() => _ConflictsPageState();
}

class _ConflictsPageState extends ConsumerState<ConflictsPage> {
  bool _syncing = false;

  /// The conflict that is being decided, and how.
  (String, Keep)? _busy;
  AccountStore get store => widget.store;

  Future<_Data> _load() async {
    // An edit made since can have ended a conflict.
    if ((await store.syncWork()).conflicts.any(
      (conflict) => !conflict.needsUser,
    )) {
      await store.reviewConflicts();
    }
    return (work: await store.syncWork(), checked: await store.checkedAt());
  }

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await ref.read(accountRuntimeProvider)?.resume(force: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _decide(SyncConflict conflict, Keep choice) async {
    if (_busy != null) return;
    final host = ScaffoldMessenger.of(context);
    final runtime = ref.read(accountRuntimeProvider);
    final online = SyncState.connected(runtime);
    var values = const <String, Object?>{};
    if (choice == Keep.merge) {
      final merged = await reviewMerge(context, conflict);
      if (merged == null) return;
      values = merged;
    } else if (choice != Keep.both) {
      final text = confirmationOf(conflict, choice, online: online);
      if (!await confirmAction(
        context,
        choice == Keep.local
            ? 'Keep the version on this device?'
            : 'Keep the cloud version?',
        text,
        choice == Keep.local ? 'Keep local version' : 'Keep cloud version',
      )) {
        return;
      }
    }
    // A second tap can have started another decision meanwhile.
    if (!mounted || _busy != null || !store.active) return;
    setState(() => _busy = (conflict.key.path, choice));
    try {
      final sync = runtime?.sync;
      final Resolution result;
      if (sync != null) {
        result = await sync.resolve(conflict, choice, values: values);
      } else {
        result = switch (await store.decide(
          conflict,
          choice,
          values: values,
          verified: false,
        )) {
          Decision.done => Resolution.waiting,
          Decision.changed => Resolution.changed,
          Decision.settled => Resolution.settled,
        };
      }
      if (store.active) showNotice(host, outcomeOf(result, choice));
    } catch (_) {
      if (store.active) {
        showNotice(
          host,
          'Couldn’t save your choice. Both versions are still here. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(accountRuntimeProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([runtime, runtime?.session]),
      builder: (context, _) => LiveQuery(
        source: store,
        load: _load,
        builder: (context, snapshot) => DayPage(
          'Conflicts',
          _content(context, snapshot, SyncState.connected(runtime)),
          form: true,
          raisedBack: true,
          onBack: () => context.pop(),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    AsyncSnapshot<_Data> snapshot,
    bool online,
  ) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final quiet = t.bodyMedium!.copyWith(color: p.body);
    final data = snapshot.data;
    if (data == null) {
      return [
        if (snapshot.hasError)
          const Text(
            'Couldn’t read your pending changes. Go back and try again.',
          )
        else
          const Padding(padding: EdgeInsets.all(24), child: QuietProgress()),
      ];
    }
    final (:conflicts, :decided, :resolving, :waiting) = data.work;
    final checked = switch (data.checked) {
      final at? => momentOf(context, at),
      null => null,
    };
    final sent = <String, PendingEdit>{
      for (final edit in resolving) edit.key.path: edit,
    };
    return [
      if (!online && conflicts.isNotEmpty)
        InfoBox(
          checked == null
              ? 'You’re offline. The cloud versions below are the last ones read on this device.'
              : 'You’re offline. The cloud versions below were read on $checked and may have changed since.',
          icon: Icons.cloud_off_outlined,
        ),
      FadeThrough(
        child: conflicts.isEmpty
            ? const Panel(
                Text('No conflicts to resolve'),
                key: ValueKey('none'),
              )
            : Text(
                'These records were changed here and in the cloud. Nothing is lost until you choose.${online && checked != null ? ' Cloud versions read on $checked.' : ''}',
                key: const ValueKey('some'),
                style: quiet,
              ),
      ),
      for (final conflict in conflicts)
        _ConflictCard(
          conflict,
          online: online,
          busy: _busy?.$1 == conflict.key.path ? _busy!.$2 : null,
          decide: _busy == null ? (choice) => _decide(conflict, choice) : null,
          key: ValueKey('${conflict.key.path}/${conflict.moved.isEmpty}'),
        ),
      if (decided.isNotEmpty || sent.isNotEmpty) ...[
        _caption('Resolution pending synchronization'),
        GroupCard([
          for (final conflict in decided)
            RowTile(
              icon: Icons.cloud_sync_outlined,
              iconColor: p.action,
              title: nameOf(conflict),
              subtitle: 'Cloud version chosen. Dayora checks it first and keeps your version until then.',
              trailing: QuietButton(
                'Undo',
                _busy == null ? () => store.reconsider(conflict) : () {},
              ),
            ),
          for (final edit in sent.values)
            RowTile(
              icon: Icons.cloud_upload_outlined,
              iconColor: p.action,
              title: titleOf(edit.draft) ?? describeEdit(edit.command),
              subtitle: 'Your decision is saved and waits to be uploaded.',
            ),
        ]),
      ],
      if (waiting.isNotEmpty) ...[
        _caption('Waiting to upload · ${waiting.length}'),
        GroupCard([
          for (final edit in waiting.take(20))
            RowTile(
              icon: Icons.cloud_upload_outlined,
              iconColor: p.action,
              title: describeEdit(edit.command),
              subtitle: titleOf(edit.draft),
            ),
          if (waiting.length > 20)
            RowTile(title: 'And ${waiting.length - 20} more'),
        ]),
      ],
      if (waiting.isNotEmpty || decided.isNotEmpty || sent.isNotEmpty)
        ActionButton(
          'Sync now',
          _busy == null ? _sync : null,
          loading: _syncing,
          icon: Icons.sync,
          kind: ActionKind.tonal,
        ),
    ];
  }

  Widget _caption(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, left: 4),
    child: Caption(text),
  );
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard(
    this.conflict, {
    required this.online,
    required this.busy,
    required this.decide,
    super.key,
  });
  final SyncConflict conflict;
  final bool online;
  final Keep? busy;

  /// Null while a decision is being carried out.
  final ValueChanged<Keep>? decide;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final quiet = t.bodyMedium!.copyWith(color: p.body);
    final comparison = compare(context, conflict);
    Widget action(Keep choice, String label, ActionKind kind) => ActionButton(
      label,
      decide == null ? null : () => decide!(choice),
      kind: kind,
      loading: busy == choice,
    );
    return Panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              IconTile(iconOf(conflict), tone: Tone.warning),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(nameOf(conflict), style: t.titleMedium),
                    Text(kindOf(conflict), style: quiet),
                  ],
                ),
              ),
            ],
          ),
          Text(explanationOf(conflict), style: quiet),
          _Version(
            'On this device',
            Icons.phone_android_outlined,
            conflict.localTime,
            [
              for (final row in comparison.rows)
                (row.label, row.local, row.clash),
            ],
          ),
          _Version(
            online ? 'In the cloud' : 'In the cloud · last known',
            online ? Icons.cloud_outlined : Icons.cloud_off_outlined,
            conflict.cloudTime,
            [
              for (final row in comparison.rows)
                (row.label, row.cloud, row.clash),
            ],
          ),
          if (comparison.kept.isNotEmpty)
            Text(
              'Also changed in the cloud, and kept with either version: ${comparison.kept.join(', ')}.',
              style: quiet,
            ),
          if (conflict.canKeepLocal)
            action(Keep.local, 'Keep local version', ActionKind.primary),
          action(Keep.cloud, 'Keep cloud version', ActionKind.outlined),
          if (conflict.canMerge)
            action(Keep.merge, 'Review and merge changes', ActionKind.outlined),
          if (conflict.canKeepBoth)
            action(Keep.both, 'Keep both copies', ActionKind.outlined),
        ],
      ),
    );
  }
}

class _Version extends StatelessWidget {
  const _Version(this.label, this.icon, this.time, this.rows);
  final String label;
  final IconData icon;
  final DateTime? time;
  final List<(String label, String value, bool clash)> rows;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final small = t.labelMedium!.copyWith(color: p.body, letterSpacing: 0);
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.inset,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Row(
              spacing: 6,
              children: [
                Icon(icon, size: 16, color: p.action),
                Expanded(child: Text(label, style: small)),
              ],
            ),
            if (time case final at?)
              Text('Changed ${momentOf(context, at)}', style: small),
            for (final (name, value, clash) in rows)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (name.isNotEmpty)
                    Text(
                      name,
                      style: small.copyWith(
                        fontWeight: clash ? FontWeight.w700 : null,
                      ),
                    ),
                  SelectableText(
                    value,
                    style: t.bodyMedium,
                    minLines: 1,
                    maxLines: 8,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
