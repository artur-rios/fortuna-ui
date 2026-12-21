import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:fortuna_ui/core/storage/secure_storage_options.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:mocktail/mocktail.dart';

/// The platform's secure storage, without its platform channel.
class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

const _tokenKey = 'fortuna.session.token';

void main() {
  setUpAll(() => registerFallbackValue(const AndroidOptions()));

  group('SecureTokenStore', () {
    late _MockSecureStorage storage;

    setUp(() => storage = _MockSecureStorage());

    test('Given a token in secure storage '
        'When it is read '
        'Then it comes from the one session-token entry (IR-07)', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => 'a-token');

      final token = await SecureTokenStore(storage).read();

      expect(token, 'a-token');
      verify(() => storage.read(key: _tokenKey)).called(1);
    });

    test('Given nothing in secure storage '
        'When the token is read '
        'Then there is none', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => null);

      expect(await SecureTokenStore(storage).read(), isNull);
    });

    test('GivenTheDefaultStores_WhenBuilt_ThenTheyShareAndroidOptionsThat'
        'NeverReset (A74)', () {
      // Android keeps one native storage per preferences name and key
      // prefix, configured by whichever store reaches it first: both stores
      // must ask the same, or the first one's resetOnError wins.
      final token = SecureTokenStore().storage.aOptions.toMap();
      final key = SecureDeviceKeyStore().storage.aOptions.toMap();

      expect(token, key);
      expect(token['resetOnError'], 'false');
    });

    test('GivenAnUnreadableToken_WhenRead_ThenItIsDeletedAndNoneIsAnswered '
        '(A74)', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'read', message: 'bad block'));
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((_) async {});

      // A token is worth a sign-in: the restore goes on with none (AF-01).
      expect(await SecureTokenStore(storage).read(), isNull);
      verify(() => storage.delete(key: _tokenKey)).called(1);
    });

    test('GivenStorageThatCannotOpen_WhenTheTokenIsRead_ThenTheStorageIsReset'
        'AndNoneIsAnswered (A74)', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'init', message: 'key mismatch'));
      when(() => storage.delete(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'init', message: 'key mismatch'));
      when(
        () => storage.delete(
          key: any(named: 'key'),
          aOptions: resettingAndroidOptions,
        ),
      ).thenAnswer((_) async {});

      expect(await SecureTokenStore(storage).read(), isNull);
      verify(
        () => storage.delete(key: _tokenKey, aOptions: resettingAndroidOptions),
      ).called(1);
    });

    test('GivenStorageThatCannotBeReset_WhenTheTokenIsRead_ThenItFails (UC-11 '
        'AF-04)', () async {
      when(() => storage.read(key: any(named: 'key')))
          .thenThrow(PlatformException(code: 'init', message: 'no storage'));
      when(
        () => storage.delete(
          key: any(named: 'key'),
          aOptions: any(named: 'aOptions'),
        ),
      ).thenThrow(PlatformException(code: 'init', message: 'no storage'));

      expect(
        SecureTokenStore(storage).read(),
        throwsA(isA<PlatformException>()),
      );
    });

    test('Given a new token '
        'When it is written '
        'Then it replaces the session-token entry in secure storage and goes '
        'nowhere else (FR-SE-16)', () async {
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});

      await SecureTokenStore(storage).write('a-token');

      verify(() => storage.write(key: _tokenKey, value: 'a-token')).called(1);
      verifyNoMoreInteractions(storage);
    });

    test('Given a stored token '
        'When the store is cleared '
        'Then the session-token entry is deleted (FR-SE-21)', () async {
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((_) async {});

      await SecureTokenStore(storage).clear();

      verify(() => storage.delete(key: _tokenKey)).called(1);
    });
  });
}
