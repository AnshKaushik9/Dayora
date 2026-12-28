import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/links.dart';

/// How much a release asks for attention.
enum Priority { optional, recommended, required }

/// The only two reasons for which a release may be required.
enum Cause { security, compatibility }

/// The published file: the manifest as exact bytes, and their signature.
///
/// The signature covers bytes and not parsed values, so nothing has to be
/// written in the same way twice.
class SignedManifest {
  const SignedManifest(this.manifest, this.signature);

  factory SignedManifest.parse(String text) {
    final row = jsonDecode(text) as Map<String, dynamic>;
    if (row['format'] != 1) throw const FormatException('format');
    return SignedManifest(
      base64Decode(row['manifest'] as String),
      base64Decode(row['signature'] as String),
    );
  }

  final Uint8List manifest, signature;

  /// The file holds a few hundred bytes. Anything large is something else.
  static const largest = 64 * 1024;
}

/// One published version, as its manifest describes it.
class Release {
  const Release({
    required this.name,
    required this.code,
    required this.minimumCode,
    required this.released,
    required this.expires,
    required this.priority,
    required this.notes,
    required this.apk,
    required this.size,
    required this.sha256,
    required this.minimumSdk,
    this.cause,
  });

  /// Reads a manifest whose signature was already checked. Throws a
  /// [FormatException] or [TypeError] when a value is missing or out of place.
  factory Release.parse(Uint8List manifest) {
    final row = jsonDecode(utf8.decode(manifest)) as Map<String, dynamic>;
    final apk = row['apk'] as Map<String, dynamic>;
    void need(bool ok, String what) => ok ? null : throw FormatException(what);

    need(row['format'] == 1, 'format');
    need(row['applicationId'] == 'com.dayora.app', 'applicationId');
    // Drafts and previews are never offered, however they got here.
    need(row['channel'] == 'stable', 'channel');
    final release = Release(
      name: row['versionName'] as String,
      code: row['versionCode'] as int,
      minimumCode: row['minimumVersionCode'] as int,
      released: DateTime.parse(row['released'] as String),
      expires: DateTime.parse(row['expires'] as String),
      priority: Priority.values.byName(row['priority'] as String),
      cause: row['reason'] == null
          ? null
          : Cause.values.byName(row['reason'] as String),
      notes: [for (final note in row['notes'] as List) (note as String).trim()],
      apk: Uri.parse(apk['url'] as String),
      size: apk['size'] as int,
      sha256: apk['sha256'] as String,
      minimumSdk: apk['minimumSdk'] as int,
    );
    need(RegExp(r'^\d+\.\d+\.\d+$').hasMatch(release.name), 'versionName');
    need(release.code > 0, 'versionCode');
    need(
      release.minimumCode > 0 && release.minimumCode <= release.code,
      'minimumVersionCode',
    );
    need(release.released.isUtc && release.expires.isUtc, 'date');
    need(release.expires.isAfter(release.released), 'expires');
    need(
      release.priority != Priority.required || release.cause != null,
      'reason',
    );
    need(
      release.notes.length <= 20 &&
          release.notes.every((n) => n.isNotEmpty && n.length <= 300),
      'notes',
    );
    need(release.size > 0 && release.size <= 512 * 1024 * 1024, 'size');
    need(RegExp(r'^[0-9a-f]{64}$').hasMatch(release.sha256), 'sha256');
    need(release.minimumSdk > 0, 'minimumSdk');
    return release;
  }

  final String name;

  /// Android's own version number. It alone decides which version is newer.
  final int code;

  /// Installed versions below this one count as required to update.
  final int minimumCode;
  final DateTime released;

  /// From then on this manifest cannot require anything any more.
  final DateTime expires;
  final Priority priority;
  final Cause? cause;
  final List<String> notes;
  final Uri apk;
  final int size;
  final String sha256;
  final int minimumSdk;

  /// What the release asks of [installed] at [now].
  Priority priorityFor(int installed, DateTime now) {
    final asked = installed < minimumCode ? Priority.required : priority;
    return asked == Priority.required && !now.isBefore(expires)
        ? Priority.recommended
        : asked;
  }

  /// An outdated version without a named reason is one the server left behind.
  Cause get reason => cause ?? Cause.compatibility;
}

/// Where releases come from and which servers may deliver them.
class UpdateSource {
  const UpdateSource(this.address, this.key);

  /// The source of this build. Without one the app never claims to be up to
  /// date.
  static const app = UpdateSource(
    AppLinks.updateManifestUrl,
    AppLinks.updatePublicKey,
  );

  final String address, key;

  bool get configured {
    final uri = Uri.tryParse(address);
    return key.isNotEmpty && uri != null && uri.host.isNotEmpty && trusts(uri);
  }

  /// GitHub sends a download on to its file servers. Every step is checked.
  bool trusts(Uri uri) {
    final home = Uri.tryParse(address);
    if (home == null || uri.userInfo.isNotEmpty) return false;
    if (_local(home)) return _local(uri) && uri.port == home.port;
    return uri.scheme == 'https' &&
        uri.port == 443 &&
        {
          home.host,
          'github.com',
          'release-assets.githubusercontent.com',
          'objects.githubusercontent.com',
        }.contains(uri.host);
  }

  /// A test server on the developer's own computer. Never in a release build.
  static bool _local(Uri uri) =>
      kDebugMode && uri.scheme == 'http' && uri.host == '127.0.0.1';
}
