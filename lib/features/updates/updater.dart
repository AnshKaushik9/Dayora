import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' hide Uint8List;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/failures.dart';
import 'release.dart';

final updaterProvider = Provider<Updater>((ref) {
  final updater = Updater(AndroidUpdates(), UpdateSource.app);
  ref.onDispose(updater.dispose);
  return updater;
});

/// What is installed, and where the updater keeps its files.
typedef Installed = ({
  String name,
  int code,
  int sdk,
  String downloads,
  String records,
});

/// The part of the updater that only Android can do.
abstract interface class UpdatePlatform {
  /// Android's answer to an installation: `cancelled` or a reason.
  set onAnswer(void Function(String answer)? listener);
  Future<Installed> info();
  Future<bool> authentic(Uint8List manifest, Uint8List signature, String key);
  Future<bool> ringing();
  Future<int> freeSpace();

  /// Null when the downloaded file is exactly the promised package and may
  /// replace this app. Otherwise the reason.
  Future<String?> verify(Release release);

  /// Verifies again and hands the package to Android, which asks the person.
  Future<String?> install(Release release);
  Future<bool> allowed();
  Future<bool> openPermission();
}

class AndroidUpdates implements UpdatePlatform {
  static const _channel = MethodChannel('dayora/updates');

  @override
  set onAnswer(void Function(String answer)? listener) =>
      _channel.setMethodCallHandler(
        listener == null
            ? null
            : (call) async {
                if (call.method == 'installed') {
                  listener(call.arguments as String? ?? 'failed');
                }
              },
      );

  @override
  Future<Installed> info() async {
    final row = (await _channel.invokeMapMethod<String, Object>('info'))!;
    return (
      name: row['versionName']! as String,
      code: row['versionCode']! as int,
      sdk: row['sdk']! as int,
      downloads: row['downloads']! as String,
      records: row['records']! as String,
    );
  }

  @override
  Future<bool> authentic(Uint8List manifest, Uint8List signature, String key) =>
      _ask('authentic', {
        'manifest': manifest,
        'signature': signature,
        'key': key,
      });

  @override
  Future<bool> ringing() => _ask('ringing');
  @override
  Future<bool> allowed() => _ask('allowed');
  @override
  Future<bool> openPermission() => _ask('openPermission');
  Future<bool> _ask(String method, [Object? args]) async =>
      await _channel.invokeMethod<bool>(method, args) ?? false;

  @override
  Future<int> freeSpace() async =>
      (await _channel.invokeMethod<int>('freeSpace'))!;

  @override
  Future<String?> verify(Release release) => _check('verify', release);
  @override
  Future<String?> install(Release release) => _check('install', release);
  Future<String?> _check(String method, Release release) =>
      _channel.invokeMethod<String>(method, {
        'versionCode': release.code,
        'size': release.size,
        'sha256': release.sha256,
      });
}

/// What the updater is doing, in the words of the pages.
enum UpdatePhase {
  idle('No recent check'),
  checking('Checking for updates…'),
  upToDate('You’re up to date'),
  available('New version available'),
  downloading('Downloading…'),
  verifying('Checking the download…'),
  ready('Ready to install'),
  installing('Waiting for Android…'),
  cancelled('Installation cancelled'),
  failed('Update failed'),
  offline('Network unavailable'),
  unavailable('Update check unavailable');

  const UpdatePhase(this.label);
  final String label;

  /// Something runs that another request must not disturb.
  bool get busy =>
      const {checking, downloading, verifying, installing}.contains(this);
}

/// The server answered, but not with the file.
class _NoFile implements Exception {}

/// Finds, downloads and hands over new versions of the app.
///
/// It works without the website, without an account and without a server of
/// Dayora. Whatever fails here leaves the installed app as it is.
class Updater extends ChangeNotifier {
  Updater(
    this._platform,
    this.source, {
    DateTime Function()? now,
    this.patience = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now;

  final UpdatePlatform _platform;
  final UpdateSource source;
  final DateTime Function() _now;

  /// How long a server may stay silent.
  final Duration patience;

  static const interval = Duration(hours: 24);

  UpdatePhase phase = UpdatePhase.idle;

  /// Said below the state, with what helps.
  String? problem;
  Installed? installed;

  /// The newest verified release that is newer than the installed version.
  /// It stays when a later check fails.
  Release? offer;

  /// Bytes of the download that have arrived.
  int received = 0;

  /// Android has to allow Dayora to install apps first.
  bool needsPermission = false;
  DateTime? checked;

  Map<String, dynamic> _records = {};
  Future<void>? _checking;
  HttpClient? _transfer;
  bool _cancelled = false, _asked = false, _disposed = false;
  Timer? _waiting;

  /// False when the new version needs a newer Android than this phone has.
  bool get supported => (offer?.minimumSdk ?? 0) <= (installed?.sdk ?? 0);

  Priority get priority => supported
      ? offer?.priorityFor(installed!.code, _now()) ?? Priority.optional
      : Priority.optional;

  /// Only the exchange with a server that has moved on stops, and only while a
  /// verified manifest says so. Notes, alarms and waiting changes stay here.
  bool get holdsSync =>
      offer != null &&
      priority == Priority.required &&
      offer!.reason == Cause.compatibility;

  /// Reads what is known on this device, then checks when it is time.
  Future<void> start() async {
    try {
      installed = await _platform.info();
      _platform.onAnswer = _answered;
      _records = await _read();
      checked = _time('checked');
      offer = await _remembered();
      await _tidy();
    } catch (error) {
      reportFailure('update start', error);
    }
    if (_disposed || installed == null) return;
    _settle();
    await check();
  }

  /// The app is in front again.
  Future<void> resumed() async {
    if (installed == null) return;
    if (_asked) {
      _asked = needsPermission = false;
      if (await _allowed()) return install();
      problem =
          'Dayora still isn’t allowed to install updates. Nothing was changed.';
      return _notify();
    }
    if (phase == UpdatePhase.installing) {
      // Android normally answers at once. Without an answer the person left.
      _waiting ??= Timer(const Duration(seconds: 10), () {
        _waiting = null;
        if (phase == UpdatePhase.installing) _settle();
      });
      return;
    }
    await check();
  }

  /// Asks the source for the newest version. By itself about once a day, and
  /// after a failure later each time. [manual] asks at once.
  Future<void> check({bool manual = false}) {
    if (_checking case final running?) return running;
    if (installed == null || phase.busy) return Future.value();
    if (!source.configured) {
      phase = UpdatePhase.unavailable;
      problem = 'This version of Dayora has no update source yet.';
      _notify();
      return Future.value();
    }
    if (!manual && !_due) return Future.value();
    return _checking = _check().whenComplete(() => _checking = null);
  }

  bool get _due {
    final now = _now(), tried = _time('tried');
    bool waited(DateTime? since, Duration time) =>
        // A clock that was set back must not stop the checks.
        since == null || since.isAfter(now) || now.difference(since) >= time;
    final failures = _records['failures'] as int? ?? 0;
    final pause = failures == 0
        ? Duration.zero
        : Duration(minutes: 30 << min(failures - 1, 5));
    return waited(checked, interval) && waited(tried, pause);
  }

  Future<void> _check() async {
    phase = UpdatePhase.checking;
    problem = null;
    _notify();
    try {
      final text = await _manifest();
      final signed = SignedManifest.parse(text);
      final release = await _verified(signed);
      if (release == null) throw const FormatException('signature');
      checked = _now();
      _records
        ..['checked'] = checked!.millisecondsSinceEpoch
        ..remove('failures')
        ..remove('tried');
      final known = offer;
      // An older answer cannot hide a version that is already known.
      if (release.code >= (known?.code ?? installed!.code + 1)) {
        if (known?.code != release.code || known?.sha256 != release.sha256) {
          await _forget();
        }
        offer = release;
        _records['manifest'] = text;
      }
      _settle();
    } catch (error) {
      reportFailure('update check', error);
      final offline = const {
        Failure.offline,
        Failure.timeout,
      }.contains(failureOf(error));
      _records
        ..['tried'] = _now().millisecondsSinceEpoch
        ..['failures'] = (_records['failures'] as int? ?? 0) + 1;
      phase = offline ? UpdatePhase.offline : UpdatePhase.unavailable;
      problem = offline
          ? 'Dayora couldn’t reach the update source. Check your connection and try again.'
          : 'The update source didn’t give a valid answer. Please try again later.';
      _notify();
    }
    await _write();
  }

  Future<String> _manifest() async {
    final client = HttpClient()..connectionTimeout = patience;
    try {
      final response = await _get(client, Uri.parse(source.address));
      if (response.statusCode != 200) {
        throw HttpException('${response.statusCode}');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in response.timeout(patience)) {
        bytes.add(part);
        if (bytes.length > SignedManifest.largest) {
          throw const FormatException('length');
        }
      }
      return utf8.decode(bytes.takeBytes());
    } finally {
      client.close(force: true);
    }
  }

  /// Follows redirects itself, so that each address is checked first.
  Future<HttpClientResponse> _get(
    HttpClient client,
    Uri address, {
    int from = 0,
  }) async {
    var uri = address;
    for (var step = 0; step < 5; step++) {
      if (!source.trusts(uri)) throw const FormatException('address');
      final request = await client.getUrl(uri).timeout(patience);
      request
        ..followRedirects = false
        ..headers.set(HttpHeaders.userAgentHeader, 'Dayora')
        ..headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (from > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
      }
      final response = await request.close().timeout(patience);
      if (!response.isRedirect) return response;
      final next = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(patience);
      uri = uri.resolve(next ?? '');
    }
    throw const FormatException('redirects');
  }

  Future<Release?> _verified(SignedManifest signed) async =>
      await _platform.authentic(signed.manifest, signed.signature, source.key)
      ? Release.parse(signed.manifest)
      : null;

  /// The last release found. Its signature is checked again, so a changed file
  /// on this device means nothing.
  Future<Release?> _remembered() async {
    try {
      final text = _records['manifest'] as String?;
      if (text == null || !source.configured) return null;
      final release = await _verified(SignedManifest.parse(text));
      return release != null && release.code > installed!.code ? release : null;
    } catch (error) {
      reportFailure('known update', error);
      return null;
    }
  }

  File _file(String end) => File('${installed!.downloads}/${offer!.code}.$end');

  /// Downloads after the person asked for it. A download that broke off goes
  /// on where it stopped.
  Future<void> download() async {
    final release = offer;
    if (release == null || !supported || phase.busy || _downloaded) return;
    phase = UpdatePhase.downloading;
    problem = null;
    _cancelled = false;
    final part = _file('part');
    final client = _transfer = HttpClient()..connectionTimeout = patience;
    RandomAccessFile? file;
    try {
      await part.parent.create(recursive: true);
      received = await part.exists() ? await part.length() : 0;
      if (received > release.size) received = 0;
      _notify();
      // Android keeps a second copy while it installs.
      final need = 2 * release.size - received + 32 * 1024 * 1024;
      final free = await _platform.freeSpace();
      if (free < need) {
        return _fail(
          'There isn’t enough free storage. Free up about ${megabytes(need - free)} and try again.',
        );
      }
      if (received < release.size && !_cancelled) {
        final response = await _get(client, release.apk, from: received);
        final range = response.headers.value(HttpHeaders.contentRangeHeader);
        if (response.statusCode == 200) {
          received = 0;
        } else if (response.statusCode != 206 && response.statusCode != 416) {
          throw _NoFile();
        } else if (range !=
            'bytes $received-${release.size - 1}/${release.size}') {
          throw const FormatException('range');
        }
        if (response.contentLength >= 0 &&
            response.contentLength != release.size - received) {
          throw const FormatException('size');
        }
        file = await part.open(
          mode: received == 0 ? FileMode.write : FileMode.append,
        );
        var told = received;
        await for (final bytes in response.timeout(patience)) {
          received += bytes.length;
          if (received > release.size) throw const FormatException('size');
          await file.writeFrom(bytes);
          if (received - told > release.size ~/ 100) {
            told = received;
            _notify();
          }
        }
        await file.flush();
        await file.close();
        file = null;
      }
      if (_cancelled) return await _dropped();
      if (received < release.size) throw const SocketException.closed();
      phase = UpdatePhase.verifying;
      _notify();
      await part.rename(_file('apk').path);
      final reason = await _platform.verify(release);
      if (reason != null) return await _refuse(reason);
      _settle();
    } catch (error) {
      try {
        await file?.close();
      } catch (_) {
        // The reason is already known.
      }
      if (_cancelled) return await _dropped();
      reportFailure('update download', error);
      if (error is FormatException) return await _refuse(error.message);
      _fail(switch (error) {
        FileSystemException() || PlatformException() => 'The update couldn’t be saved on this phone. Check your free storage and try again.',
        _NoFile() => 'The update couldn’t be downloaded from its source. Please try again later.',
        _ => 'The download was interrupted. Check your connection and try again. It goes on where it stopped.',
      });
    } finally {
      client.close(force: true);
      _transfer = null;
    }
  }

  void cancelDownload() {
    if (phase != UpdatePhase.downloading) return;
    _cancelled = true;
    _transfer?.close(force: true);
  }

  Future<void> _dropped() async {
    await _forget();
    _settle();
  }

  /// Hands the verified package to Android, which asks before it installs.
  Future<void> install() async {
    final release = offer;
    if (release == null || phase.busy || !_downloaded) return;
    problem = null;
    if (!await _allowed()) {
      needsPermission = true;
      return _notify();
    }
    needsPermission = false;
    _records.remove('resume');
    phase = UpdatePhase.installing;
    _notify();
    try {
      final reason = await _platform.install(release);
      if (reason != null) await _refuse(reason);
    } catch (error) {
      reportFailure('update install', error);
      _fail('Android couldn’t start the installation. Please try again.');
    }
  }

  /// Not now. It is only asked again when Install is chosen again.
  void declinePermission() {
    needsPermission = false;
    _notify();
  }

  Future<bool> _allowed() async {
    try {
      return await _platform.allowed();
    } catch (error) {
      reportFailure('update permission', error);
      return false;
    }
  }

  /// Opens Android's page. Changing the setting may end this process, so the
  /// next start knows that an installation was wanted.
  Future<void> openPermission() async {
    _records['resume'] = _now().millisecondsSinceEpoch;
    await _write();
    _asked = true;
    if (await _platform.openPermission()) return;
    _asked = needsPermission = false;
    _fail('Android’s settings couldn’t be opened. Nothing was changed.');
  }

  void _answered(String answer) {
    _waiting?.cancel();
    _waiting = null;
    if (answer == 'success') return;
    if (answer != 'cancelled') {
      _refuse(answer);
      return;
    }
    phase = UpdatePhase.cancelled;
    problem = 'Your installed version stays as it is.';
    _notify();
  }

  /// Something about the package or the installation was not right.
  Future<void> _refuse(String reason) async {
    final kept = const {
      'storage',
      'blocked',
      'failed',
      'permission',
    }.contains(reason);
    if (!kept) await _forget();
    _fail(switch (reason) {
      'storage' => 'There isn’t enough free storage to install the update. Free some up and try again.',
      'blocked' => 'This phone blocked the installation. Nothing was changed.',
      'permission' =>
        'Dayora isn’t allowed to install updates. Nothing was changed.',
      'failed' => 'Android couldn’t install the update. Your installed version stays as it is.',
      'missing' => 'The downloaded file is gone. Please download it again.',
      'android' =>
        'This update doesn’t fit this version of Android, so it was removed.',
      _ => 'The downloaded file couldn’t be verified, so it was removed. Nothing was installed.',
    });
  }

  void _fail(String text) {
    phase = UpdatePhase.failed;
    problem = text;
    _notify();
  }

  /// Whether the verified package of the offer waits on this device.
  bool get _downloaded => offer != null && _file('apk').existsSync();

  /// True when Install is the next step, whatever happened before.
  bool get installable => _downloaded && !phase.busy;

  void _settle() {
    problem = null;
    final age = checked == null ? null : _now().difference(checked!).abs();
    phase = offer == null
        // An old answer says nothing about today.
        ? age == null || age >= interval
              ? UpdatePhase.idle
              : UpdatePhase.upToDate
        : _downloaded
        ? UpdatePhase.ready
        : UpdatePhase.available;
    if (!supported) {
      problem =
          'Dayora ${offer!.name} needs a newer version of Android than this phone has.';
    }
    _notify();
  }

  /// Whether the offer should open by itself now. Once told, it stays quiet
  /// for some days, also after a restart.
  bool get announces {
    if (offer == null || !supported || phase.busy) return false;
    final now = _now(), resume = _time('resume');
    if (resume != null &&
        _downloaded &&
        now.difference(resume).abs() < const Duration(minutes: 15)) {
      return true;
    }
    final quiet = _time('quiet');
    return _records['told'] != offer!.code ||
        quiet == null ||
        !now.isBefore(quiet) ||
        quiet.difference(now) > const Duration(days: 7);
  }

  /// The offer is on the screen. Also what Remind me later means.
  Future<void> told() async {
    _records
      ..['told'] = offer?.code
      ..['quiet'] = _now()
          .add(
            Duration(
              days: switch (priority) {
                Priority.optional => 7,
                Priority.recommended => 2,
                Priority.required => 1,
              },
            ),
          )
          .millisecondsSinceEpoch
      ..remove('resume');
    await _write();
  }

  Future<bool> ringing() async {
    try {
      return await _platform.ringing();
    } catch (_) {
      return false;
    }
  }

  /// Removes downloads that no offer needs any more, such as the package of
  /// the version that runs now.
  Future<void> _tidy() async {
    final folder = Directory(installed!.downloads);
    if (!await folder.exists()) return;
    final keep = [if (offer != null) '${offer!.code}.'];
    await for (final file in folder.list()) {
      final name = file.uri.pathSegments.last;
      if (!keep.any(name.startsWith)) await file.delete(recursive: true);
    }
  }

  Future<void> _forget() async {
    received = 0;
    if (offer == null) return;
    for (final end in ['part', 'apk']) {
      try {
        final file = _file(end);
        if (await file.exists()) await file.delete();
      } catch (error) {
        reportFailure('update cleanup', error);
      }
    }
  }

  DateTime? _time(String key) => switch (_records[key]) {
    final int at => DateTime.fromMillisecondsSinceEpoch(at),
    _ => null,
  };

  Future<Map<String, dynamic>> _read() async {
    try {
      final file = File(installed!.records);
      return await file.exists()
          ? jsonDecode(await file.readAsString()) as Map<String, dynamic>
          : {};
    } catch (error) {
      reportFailure('update records', error);
      return {};
    }
  }

  Future<void> _write() async {
    try {
      final file = File(installed!.records);
      await file.parent.create(recursive: true);
      final next = await File('${file.path}.new')
          .writeAsString(jsonEncode(_records), flush: true);
      await next.rename(file.path);
    } catch (error) {
      reportFailure('update records', error);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _waiting?.cancel();
    _transfer?.close(force: true);
    super.dispose();
  }
}

String megabytes(int bytes) => bytes < 1000 * 1000
    ? 'less than 1 MB'
    : '${(bytes / 1000 / 1000).toStringAsFixed(bytes < 10 * 1000 * 1000 ? 1 : 0)} MB';
