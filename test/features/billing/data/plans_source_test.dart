import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/storage/token_store.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/plans_source.dart';

import '../../../support/api_stub.dart';

AppConfig _config(String apiBaseUrl, Transport transport) => AppConfig(
  apiBaseUrl: apiBaseUrl,
  googleClientId: '',
  transport: transport,
  databasePath: '',
);

ProviderContainer _local(String apiBaseUrl) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(_config(apiBaseUrl, Transport.ffi)),
      coreLibraryProbeProvider.overrideWithValue(
        const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

class _FixedInstance extends InstanceConfigController {
  _FixedInstance(this._mode);

  final AppMode _mode;

  @override
  InstanceConfig build() => InstanceConfig(
    address: 'https://fortuna.example',
    mode: _mode,
    coreLibrary: CoreLibraryAvailability.absent,
  );
}

void main() {
  test('GivenLocalModeWithDefaultInstance_WhenPlansDioRead_ThenDefaultAddressWithoutToken', () async {
    final container = _local('https://fortuna.example');

    final dio = container.read(plansDioProvider)!;
    final stub = ApiStub.data({'paymentsEnabled': false});
    dio.httpClientAdapter = stub;
    await dio.get<Object?>('/api/server');

    expect(dio.options.baseUrl, 'https://fortuna.example');
    expect(stub.request.uri.toString(), 'https://fortuna.example/api/server');
    expect(stub.request.headers.keys.map((k) => k.toLowerCase()), ['accept']);
  });

  test('GivenLocalModeWithoutDefaultInstance_WhenOfferRead_ThenNull', () async {
    final container = _local('');

    expect(container.read(plansDioProvider), isNull);
    expect(await container.read(offerProvider.future), isNull);
  });

  for (final mode in [AppMode.connected, AppMode.selfHosted]) {
    test('Given${mode.name}Mode_WhenPlansDioRead_ThenTheMainDio', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            _config('https://fortuna.example', Transport.http),
          ),
          tokenStoreProvider.overrideWithValue(InMemoryTokenStore()),
          instanceConfigProvider.overrideWith(() => _FixedInstance(mode)),
        ],
      );
      addTearDown(container.dispose);

      expect(
        identical(
          container.read(plansDioProvider),
          container.read(dioProvider),
        ),
        isTrue,
      );
    });
  }

  test('GivenAnUnreachableInstance_WhenOfferRead_ThenNull', () async {
    final container = _local('https://fortuna.example');
    container.read(plansDioProvider)!.httpClientAdapter = ApiStub.unreachable();

    expect(await container.read(offerProvider.future), isNull);
  });
}
