import '../notes/account_store.dart';
import '../synchronization/conflicts.dart';

/// Which device rings the alarms of this account.
///
/// The server keeps one choice per account and counts its changes. Every device
/// writes into its own registration which choice it has carried out
/// (`applied`), whether it still rings alarms (`rings`) and whether Android
/// lets it (`ready`). Versions of the app before this one write none of it.
class AlarmDevice {
  const AlarmDevice(this.device, this.version);
  final String device;
  final BigInt version;

  /// The choice the server confirmed. One that still waits on this device does
  /// not count yet, so it can neither start nor silence an alarm.
  static Future<AlarmDevice?> read(AccountStore store) async {
    final key = NoteKey('assignment', store.owner);
    final row = (await _edits(store)).isEmpty
        ? await store.read(key)
        : await store.serverCopy(key);
    final version = BigInt.tryParse('${row?['version']}');
    return version == null
        ? null
        : AlarmDevice(row!['device']! as String, version);
  }

  /// The device chosen here that the server has not heard of yet.
  static Future<String?> waiting(AccountStore store) async =>
      (await _edits(store))
              .where((edit) => !edit.blocked)
              .lastOrNull
              ?.body['device']
          as String?;

  static Future<List<PendingEdit>> _edits(AccountStore store) async => [
    for (final edit in await store.pending())
      if (edit.key.kind == 'assignment') edit,
  ];

  /// Lets [device] ring the alarms once the server accepts it. The server
  /// refuses it when another device chose in the meantime.
  static Future<void> choose(AccountStore store, String device) async {
    // Left behind by an earlier version. It would hold this one back.
    for (final edit in await _edits(store)) {
      if (edit.blocked) await store.discardConflict(edit.opId);
    }
    final body = {'device': device, 'confirm_transfer': true};
    await store.edit(
      NoteKey('assignment', store.owner),
      'assignment.save',
      body,
      {...body, 'id': store.owner},
    );
  }

  /// Whether this registration comes from a version that can confirm.
  static bool reports(Document? registration) =>
      registration?['applied'] is String;

  /// Whether the device has carried out this choice, in either role.
  bool applied(Document registration) =>
      (BigInt.tryParse('${registration['applied']}') ?? BigInt.from(-1)) >=
      version;

  /// Whether the chosen device rings from now on. An older version can only
  /// have chosen itself, which took effect there at once.
  bool confirmed(Document? chosen) =>
      chosen != null &&
      chosen['active'] == true &&
      (!reports(chosen) || applied(chosen) && chosen['ready'] == true);
}
