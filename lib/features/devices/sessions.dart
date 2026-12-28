import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../core/failures.dart';
import '../auth/session.dart';
import '../auth/supabase_auth.dart';

/// One signed-in session of this account, as the server reports it.
class DeviceSession {
  const DeviceSession({
    required this.id,
    required this.current,
    this.name,
    this.label,
    this.kind,
    this.os,
    this.app,
    this.location,
    this.device,
    this.signedIn,
    this.lastActive,
  });

  factory DeviceSession.fromJson(
    Map<String, Object?> row, [
    Map<String, String> countries = const {},
  ]) {
    DateTime? time(String key) =>
        DateTime.tryParse(row[key] as String? ?? '')?.toLocal();
    return DeviceSession(
      id: row['id']! as String,
      current: row['current'] == true,
      name: row['name'] as String?,
      label: row['label'] as String?,
      kind: row['kind'] as String?,
      os: row['os'] as String?,
      app: row['app'] as String?,
      location: countries[row['country']],
      device: row['device'] as String?,
      signedIn: time('signed_in_at'),
      lastActive: time('last_active_at'),
    );
  }

  final String id;
  final bool current;

  /// Null for a session that never told the server its device. [name] is maker
  /// and model, [label] the name its owner gave the device.
  final String? name, label, kind, os, app;

  /// Country of the sign-in as the server saw it. Null when it is not known.
  final String? location;

  /// Registration that alarms use. It says nothing about being signed in.
  final String? device;
  final DateTime? signedIn, lastActive;

  /// Maker and model, unless they are the title already.
  String? get model => label == null ? null : name;
}

enum SessionOutcome { done, passwordNeeded, gone }

/// Reads and ends the sessions of the signed-in account.
///
/// Every check happens on the server. This class holds no privileged key and
/// never decides itself whether a session belongs to the account.
class DeviceSessions {
  DeviceSessions(this.gateway);
  final SupabaseAccountGateway gateway;
  static const _native = MethodChannel('dayora/private_storage');

  /// What was announced last and when it is announced again.
  (String, String?)? _announced;
  DateTime? _next;
  Future<void>? _announcing;

  Future<Map<String, Object?>> _call(
    String name, [
    Map<String, Object?>? params,
  ]) async {
    final result = await gateway.client
        .schema('dayora_api')
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 15));
    return Map<String, Object?>.from(result as Map);
  }

  /// This device as Android describes it. With an [account] also what
  /// recognizes the phone after the app was installed again.
  static Future<Map<String, Object?>> describe([String? account]) async {
    try {
      return await _native.invokeMapMethod<String, Object?>(
            'deviceInfo',
            account,
          ) ??
          {};
    } catch (_) {
      return {};
    }
  }

  /// Names this device for its current session: right after signing in, with
  /// every new token and every 15 minutes while the app is open. Without it the
  /// lists show an unknown device, and the server treats it as a new one.
  Future<void> announce(String? device) =>
      _announcing ??= _announce(device).whenComplete(() => _announcing = null);

  Future<void> _announce(String? device) async {
    final token = gateway.client.auth.currentSession?.accessToken;
    if (token == null) return;
    final next = _next, now = DateTime.now();
    if (_announced == (token, device) &&
        next != null &&
        now.isBefore(next) &&
        next.difference(now) <= _again) {
      return;
    }
    var wait = const Duration(minutes: 1);
    try {
      final info = await describe();
      final known = {
        'p_device': device,
        'p_name': info['name'],
        'p_kind': info['kind'],
        'p_os': info['os'],
        'p_app': info['app'],
      };
      Map<String, Object?> result;
      try {
        result = await _call('register_session', {
          ...known,
          'p_label': info['label'],
          'p_proof': await _proof(),
        });
      } catch (error) {
        // A server without the two newer values.
        if (failureOf(error) != Failure.unsupported) rethrow;
        result = await _call('register_session', known);
      }
      if (result['status'] == 'accepted') wait = _again;
    } catch (error) {
      reportFailure('session registration', error);
    }
    _announced = (token, device);
    _next = DateTime.now().add(wait);
  }

  static const _again = Duration(minutes: 15);

  /// Lets the server recognize this installation. Never shown anywhere and gone
  /// with the app. The server only keeps a digest for each account.
  Future<String> _proof() async {
    const key = 'device-proof';
    final known = await gateway.storage.getItem(key: key);
    if (known != null) return known;
    final entropy = Random.secure();
    final proof = base64UrlEncode(
      List.generate(32, (_) => entropy.nextInt(256)),
    ).replaceAll('=', '');
    await gateway.storage.setItem(key: key, value: proof);
    return proof;
  }

  Future<List<DeviceSession>> list() async {
    final result = await _call('list_sessions');
    if (result['status'] != 'accepted') {
      throw StateError('Sessions are not available');
    }
    final rows = [
      for (final row in result['sessions']! as List)
        Map<String, Object?>.from(row as Map),
    ];
    final countries = <String, String>{};
    for (final code in {for (final row in rows) ?row['country'] as String?}) {
      try {
        final name = await _native.invokeMethod<String>('countryName', code);
        if (name != null) countries[code] = name;
      } catch (_) {
        // Shown as unavailable.
      }
    }
    return [for (final row in rows) DeviceSession.fromJson(row, countries)];
  }

  /// Ends one other session. The server refuses its data requests from then on
  /// and the device removes its credentials when it next connects.
  Future<SessionOutcome> end(String id) async {
    final result = await _call('revoke_session', {'p_session': id});
    return switch (result['status']) {
      'accepted' => SessionOutcome.done,
      'recent_auth_required' => SessionOutcome.passwordNeeded,
      'not_found' => SessionOutcome.gone,
      _ => throw StateError('Session was not ended'),
    };
  }

  /// Ends every session except this one through Supabase Auth.
  Future<void> endOthers() async {
    try {
      // Lets the other devices learn the reason. Supabase Auth does the rest.
      final result = await _call('revoke_other_sessions');
      if (result['status'] != 'accepted') {
        throw const SessionEnded(expiredMessage);
      }
    } catch (error) {
      if (failureOf(error) != Failure.unsupported) rethrow;
    }
    await gateway.endOtherSessions();
  }
}
