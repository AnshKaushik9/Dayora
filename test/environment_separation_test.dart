// Development and production never share anything on a phone, not even for an
// account with the same id.
import 'dart:io';

import 'package:dayora/features/auth/supabase_auth.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/account_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const development = 'development.supabase.co';
  const production = 'production.supabase.co';

  test('a test build knows the development server alone', () {
    // tool/release.py searches the finished official APK for its server.
    expect(DayoraEnvironment.hosted, contains('cowiqvkuqpyjkwalwxsd'));
  });

  test('a session of one server is unknown to the other', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final dev = SecureAccountStorage(development);
    final prod = SecureAccountStorage(production);
    for (final key in ['session', 'eligibility', 'device-proof']) {
      await dev.setItem(key: key, value: 'development');
      expect(await prod.getItem(key: key), isNull);
    }
    await prod.removeItem(key: 'session');
    expect(await dev.getItem(key: 'session'), 'development');
  });

  test('notes and unsent changes stay with their server', () async {
    final folder = await Directory.systemTemp.createTemp('dayora-separation');
    addTearDown(() => folder.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dayora/private_storage'),
          (_) async => folder.path,
        );
    // Two files on purpose.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final factory = AndroidAccountDatabaseFactory();

    final dev = AccountStore(await factory.open(development, testOwner));
    await createNote(dev, title: 'Development', body: 'Not sent', color: '');
    expect(await dev.outstanding(), greaterThan(0));

    final prod = AccountStore(await factory.open(production, testOwner));
    expect(await prod.outstanding(), 0);
    expect(await prod.list('note'), isEmpty);
    expect(
      (await factory.images(production, testOwner)).path,
      isNot((await factory.images(development, testOwner)).path),
    );

    // Leaving one of them does not touch the other.
    await prod.closeScope();
    await factory.erase(production, testOwner);
    expect(await dev.list('note'), hasLength(1));
    await dev.closeScope();
  });
}
