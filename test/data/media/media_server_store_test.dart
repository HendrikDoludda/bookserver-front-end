import 'dart:convert';

import 'package:bookserver/data/media/media_server_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_media_servers.dart';

void main() {
  final stored = StoredMediaServers(
    server: Uri.parse('https://books.example.ts.net'),
    userId: 3,
    confirmed: true,
    records: [mediaRecord('a'), mediaRecord('b', token: null)],
  );

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'keeps the media servers from one read to the next, as one item',
    () async {
      await SecureMediaServerStore().write(stored);

      final read = await SecureMediaServerStore().read();

      expect(read?.toJson(), stored.toJson());
      expect(await const FlutterSecureStorage().readAll(), hasLength(1));
    },
  );

  test('reads none when nothing is stored', () async {
    expect(await SecureMediaServerStore().read(), isNull);
  });

  test('an unreadable item is deleted and counts as none', () async {
    final good = stored.toJson();
    for (final text in [
      'not json',
      '[]',
      jsonEncode({...good, 'user_id': '3'}),
      jsonEncode({...good, 'server': 'not a url'}),
      jsonEncode({...good, 'confirmed': null}),
      jsonEncode({
        ...good,
        'records': [
          {'id': 'a'},
        ],
      }),
    ]) {
      FlutterSecureStorage.setMockInitialValues({'media_servers': text});

      expect(await SecureMediaServerStore().read(), isNull, reason: text);
      expect(
        await const FlutterSecureStorage().read(key: 'media_servers'),
        isNull,
        reason: text,
      );
    }
  });

  test('delete removes the item', () async {
    await SecureMediaServerStore().write(stored);

    await SecureMediaServerStore().delete();

    expect(await SecureMediaServerStore().read(), isNull);
  });

  test('a storage error reads as none, and a refused write or delete throws nothing', () async {
    final store = SecureMediaServerStore(const _FailingStorage());

    expect(await store.read(), isNull);
    await store.write(stored);
    await store.delete();
  });
}

/// A secure storage the platform refuses, like a keychain that's locked.
class _FailingStorage extends FlutterSecureStorage {
  const _FailingStorage();

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => Future.error(PlatformException(code: 'locked'));

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => Future.error(PlatformException(code: 'locked'));

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => Future.error(PlatformException(code: 'locked'));
}
