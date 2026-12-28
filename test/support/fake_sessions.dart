import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/devices/sessions.dart';

import 'account_fixture.dart';

/// A runtime without a server that still knows who is signed in.
class SessionsRuntime extends AccountRuntime {
  SessionsRuntime(SessionController session, this._known)
    : super(session, null, MemoryAccountFactory());
  final List<DeviceSession>? _known;
  @override
  DeviceSessions? get sessions => _known == null ? null : _FakeSessions(_known);
}

class _FakeSessions implements DeviceSessions {
  _FakeSessions(this.known);
  final List<DeviceSession> known;
  @override
  Future<void> announce(String? device) async {}
  @override
  Future<List<DeviceSession>> list() async => known;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
