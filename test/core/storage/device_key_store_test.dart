import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/storage/device_key_store.dart';
import 'package:mocktail/mocktail.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  group('InMemoryDeviceKeyStore', () {
    test('GivenKey_WhenWrittenAndCleared_ThenGone', () async {
      final store = InMemoryDeviceKeyStore();
      expect(await store.read(), isNull);

      await store.write('k');
      expect(await store.read(), 'k');

      await store.clear();
      expect(await store.read(), isNull);
    });
  });

  group('SecureDeviceKeyStore', () {
    test('GivenTheDefaultStore_WhenAReadFailsOnAndroid_ThenTheKeyIsNever'
        'Wiped (A74)', () {
      // flutter_secure_storage 11 resets the storage on a read error unless
      // told not to: a key wiped is a copy lost (A69).
      final options = SecureDeviceKeyStore().storage.aOptions.toMap();

      expect(options['resetOnError'], 'false');
    });

    test('GivenKey_WhenWrittenReadAndCleared_ThenOneEntryIsUsed', () async {
      final storage = _MockSecureStorage();
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});
      when(() => storage.read(key: any(named: 'key')))
          .thenAnswer((_) async => 'k');
      when(() => storage.delete(key: any(named: 'key')))
          .thenAnswer((_) async {});
      final store = SecureDeviceKeyStore(storage);

      await store.write('k');
      expect(await store.read(), 'k');
      await store.clear();

      verify(
        () => storage.write(key: 'fortuna.localCopy.deviceKey', value: 'k'),
      ).called(1);
      verify(() => storage.read(key: 'fortuna.localCopy.deviceKey')).called(1);
      verify(() => storage.delete(key: 'fortuna.localCopy.deviceKey'))
          .called(1);
    });
  });
}
