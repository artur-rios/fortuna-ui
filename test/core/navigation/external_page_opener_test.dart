import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/navigation/external_page_opener.dart';
import 'package:fortuna_ui/core/navigation/platform_external_page_opener_io.dart';

import '../../support/fake_external_page_opener.dart';

void main() {
  group('isAllowedExternalAddress', () {
    test('GivenHttpsHostName_WhenChecked_ThenAllowed', () {
      expect(
        isAllowedExternalAddress(Uri.parse('https://moneta.example/c/1')),
        isTrue,
      );
    });
    for (final bad in [
      'http://moneta.example/c/1',
      'https://10.0.0.1/',
      'https://[::1]/',
      'https://[2001:db8::1]/x',
      'https://user@moneta.example/',
      'javascript:alert(1)',
      'https:///path',
      '/relative',
    ]) {
      test('Given${bad}_WhenChecked_ThenRefused', () {
        expect(isAllowedExternalAddress(Uri.parse(bad)), isFalse);
      });
    }
  });

  group('FakeExternalPageOpener', () {
    test('GivenPendingPages_WhenOpenedAndAbandoned_ThenBothRecorded', () async {
      final opener = FakeExternalPageOpener();
      final a = opener.begin();
      final b = opener.begin();
      expect(await a.open(Uri.parse('https://moneta.example/c/1')), isTrue);
      b.abandon();
      expect(opener.opened, [Uri.parse('https://moneta.example/c/1')]);
      expect(opener.abandoned, 1);
    });
  });

  group('IoExternalPageOpener', () {
    test('GivenAllowedAddress_WhenOpened_ThenLaunched', () async {
      final launched = <Uri>[];
      final opener = IoExternalPageOpener(
        launch: (u) async {
          launched.add(u);
          return true;
        },
      );
      final ok = await opener.begin().open(Uri.parse('https://a.example/'));
      expect(ok, isTrue);
      expect(launched, [Uri.parse('https://a.example/')]);
    });

    test('GivenRefusedAddress_WhenOpened_ThenNotLaunched', () async {
      var calls = 0;
      final opener = IoExternalPageOpener(
        launch: (u) async {
          calls++;
          return true;
        },
      );
      expect(
        await opener.begin().open(Uri.parse('http://a.example/')),
        isFalse,
      );
      expect(calls, 0);
    });

    test('GivenLauncherThrows_WhenOpened_ThenFalse', () async {
      final opener = IoExternalPageOpener(
        launch: (u) async => throw StateError('x'),
      );
      expect(
        await opener.begin().open(Uri.parse('https://a.example/')),
        isFalse,
      );
    });
  });
}
