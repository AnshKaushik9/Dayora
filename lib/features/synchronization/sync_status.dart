import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../core/failures.dart';
import '../../core/palette.dart';

/// What the synchronization of an account is doing, in one phrase.
enum SyncState {
  checking('Checking changes…', Icons.cloud_sync_outlined, Tone.neutral),
  synchronizing('Synchronizing…', Icons.cloud_sync_outlined, Tone.info),
  offline('Offline · local access', Icons.cloud_off_outlined, Tone.neutral),
  failed('Synchronization failed', Icons.sync_problem_outlined, Tone.error),
  conflict(
    'Conflict requires attention',
    Icons.call_split_outlined,
    Tone.warning,
  ),
  resolving(
    'Resolution pending synchronization',
    Icons.cloud_upload_outlined,
    Tone.info,
  ),
  waiting('Changes waiting to upload', Icons.cloud_upload_outlined, Tone.info),
  upToDate('Up to date', Icons.cloud_done_outlined, Tone.success);

  const SyncState(this.label, this.icon, this.tone);
  final String label;
  final IconData icon;
  final Tone tone;

  static SyncState of(
    AccountRuntime runtime,
    ({int waiting, int blocked, int resolving})? counts,
  ) {
    final sync = runtime.sync;
    if (!connected(runtime)) return offline;
    // The regular check every few seconds would only make this flicker.
    if (sync != null &&
        sync.synchronizing &&
        (sync.requested ||
            (counts?.waiting ?? 0) > 0 ||
            sync.lastSuccessfulSync == null)) {
      return synchronizing;
    }
    if (counts == null) return checking;
    if (sync?.status != null) return failed;
    if (counts.blocked > 0) return conflict;
    if (counts.resolving > 0) return resolving;
    return counts.waiting > 0 ? waiting : upToDate;
  }

  /// False without a verified session, and while the server cannot be reached.
  static bool connected(AccountRuntime? runtime) =>
      runtime?.session.access?.online == true &&
      !const {
        Failure.offline,
        Failure.timeout,
      }.contains(runtime?.sync?.failure);
}

String countOf(int count, String one, [String? many]) =>
    count == 1 ? '1 $one' : '$count ${many ?? '${one}s'}';

String momentOf(BuildContext context, DateTime time) {
  final local = time.toLocal();
  return '${MaterialLocalizations.of(context).formatMediumDate(local)}, '
      '${TimeOfDay.fromDateTime(local).format(context)}';
}
