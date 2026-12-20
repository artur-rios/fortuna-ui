import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/bindings/core_library.dart';
import 'package:fortuna_ui/core/config/app_config.dart';
import 'package:fortuna_ui/core/config/instance_config.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/data/plans_source.dart';

ProviderContainer _local(String apiBaseUrl) {
  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        AppConfig(
          apiBaseUrl: apiBaseUrl,
          googleClientId: '',
          transport: Transport.ffi,
          databasePath: '',
        ),
      ),
      coreLibraryProbeProvider.overrideWithValue(
        const FixedCoreLibraryProbe(CoreLibraryAvailability.available),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('GivenLocalModeWithDefaultInstance_WhenPlansDioRead_ThenDefaultAddressWithoutToken', () {
    final container = _local('https://fortuna.example');

    final dio = container.read(plansDioProvider)!;

    expect(dio.options.baseUrl, 'https://fortuna.example');
    expect(dio.interceptors.whereType<InterceptorsWrapper>(), isEmpty);
  });

  test('GivenLocalModeWithoutDefaultInstance_WhenOfferRead_ThenNull', () async {
    final container = _local('');

    expect(container.read(plansDioProvider), isNull);
    expect(await container.read(offerProvider.future), isNull);
  });
}
