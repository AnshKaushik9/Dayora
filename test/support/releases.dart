import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:dayora/features/updates/release.dart';
import 'package:dayora/features/updates/updater.dart';
import 'package:flutter/foundation.dart';

/// A server on this computer that publishes one version.
class ReleaseServer {
  ReleaseServer._(this._server) {
    _server.listen(_answer);
  }

  static Future<ReleaseServer> start() async =>
      ReleaseServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// Every request in order, a download with the byte it started from.
  final requests = <String>[];
  Uint8List package = Uint8List.fromList(
    List.generate(400 * 1000, (i) => i * 7 % 256),
  );
  String manifest = '';

  /// Answers instead, for one address.
  final special = <String, Future<void> Function(HttpRequest)>{};

  String get home => 'http://127.0.0.1:${_server.port}';
  UpdateSource get source => UpdateSource('$home/manifest', FakeAndroid.key);

  /// Publishes a version. [change] edits the manifest before it is signed.
  void publish(
    int code, {
    Map<String, Object?> change = const {},
    Map<String, Object?> apk = const {},
    String key = FakeAndroid.key,
  }) => manifest = signed({
    ...manifestRow(code),
    'apk': {
      'url': '$home/v$code/Dayora.apk',
      'size': package.length,
      'sha256': '${hash.sha256.convert(package)}',
      'minimumSdk': 26,
      ...apk,
    },
    ...change,
  }, key: key);

  Future<void> _answer(HttpRequest request) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final path = request.uri.path;
    requests.add(range == null ? path : '$path $range');
    final response = request.response;
    try {
      if (special[path] case final answer?) {
        await answer(request);
      } else if (path == '/manifest') {
        response.write(manifest);
      } else if (path.endsWith('/Dayora.apk')) {
        serve(request);
      } else {
        response.statusCode = 404;
      }
      await response.close();
    } catch (_) {
      // The app closed the connection, which some tests ask for.
    }
  }

  /// The package, or its rest.
  void serve(HttpRequest request, [int? until]) {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final from = range == null
        ? 0
        : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
    final response = request.response;
    if (from > 0) {
      response.statusCode = 206;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $from-${package.length - 1}/${package.length}',
      );
    }
    response.contentLength = package.length - from;
    response.add(package.sublist(from, until));
  }

  Future<void> stop() => _server.close(force: true);
}

Map<String, Object?> manifestRow(int code) => {
  'format': 1,
  'applicationId': 'com.dayora.app',
  'channel': 'stable',
  'versionName': '1.0.$code',
  'versionCode': code,
  'minimumVersionCode': 1,
  'released': '2026-12-20T00:00:00Z',
  'expires': '2027-03-20T00:00:00Z',
  'priority': 'optional',
  'reason': null,
  'notes': ['Notes open faster.', 'Alarms show their label.'],
  'apk': {
    'url': 'https://github.com/x/y/releases/download/v1.0.$code/Dayora.apk',
    'size': 67100000,
    'sha256': 'a' * 64,
    'minimumSdk': 26,
  },
};

/// Stands in for the real signature, which the Android tests check.
List<int> _sign(List<int> manifest, String key) =>
    hash.Hmac(hash.sha256, utf8.encode(key)).convert(manifest).bytes;

String signed(Map<String, Object?> row, {String key = FakeAndroid.key}) {
  final bytes = utf8.encode(jsonEncode(row));
  return jsonEncode({
    'format': 1,
    'manifest': base64Encode(bytes),
    'signature': base64Encode(_sign(bytes, key)),
  });
}

Release release(int code, [Map<String, Object?> change = const {}]) =>
    Release.parse(utf8.encode(jsonEncode({...manifestRow(code), ...change})));

/// Android's part of the updater. The checksum is real, the rest is decided by
/// the test.
class FakeAndroid implements UpdatePlatform {
  FakeAndroid(this.folder, {this.code = 1, this.sdk = 36});
  static const key = 'the key of these tests';

  final Directory folder;
  final int code, sdk;
  int space = 1 << 40;
  bool permission = true, alarm = false;

  /// What Android finds wrong with the package itself.
  String? wrong;
  int installs = 0, asked = 0;
  void Function(String answer)? answer;

  File file(String name) => File('${folder.path}/downloads/$name');
  File get records => File('${folder.path}/records/updates.json');

  @override
  set onAnswer(void Function(String answer)? listener) => answer = listener;
  @override
  Future<Installed> info() async => (
    name: '1.0.$code',
    code: code,
    sdk: sdk,
    downloads: '${folder.path}/downloads',
    records: records.path,
  );
  @override
  Future<bool> authentic(
    Uint8List manifest,
    Uint8List signature,
    String key,
  ) async => listEquals(_sign(manifest, key), signature);
  @override
  Future<bool> ringing() async => alarm;
  @override
  Future<int> freeSpace() async => space;
  @override
  Future<String?> verify(Release release) async {
    final bytes = await file('${release.code}.apk').readAsBytes();
    if (bytes.length != release.size) return 'size';
    if ('${hash.sha256.convert(bytes)}' != release.sha256) return 'checksum';
    return wrong;
  }

  @override
  Future<String?> install(Release release) async {
    installs++;
    return verify(release);
  }

  @override
  Future<bool> allowed() async => permission;
  @override
  Future<bool> openPermission() async {
    asked++;
    return true;
  }
}
