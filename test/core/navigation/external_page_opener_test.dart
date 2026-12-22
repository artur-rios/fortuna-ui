import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/navigation/external_page_opener.dart';
import 'package:fortuna_ui/core/navigation/platform_external_page_opener_io.dart';

import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../../support/fake_external_page_opener.dart';

void main() {
  group('isAllowedExternalAddress', () {
    test('GivenHttpsHostName_WhenChecked_ThenAllowed', () {
      expect(
        isAllowedExternalAddress(Uri.parse('https://moneta.example/c/1')),
        isTrue,
      );
    });
    for (final c in {
      'NonHttps': 'http://moneta.example/c/1',
      'Ipv4Host': 'https://10.0.0.1/',
      'Ipv6LoopbackHost': 'https://[::1]/',
      'Ipv6Host': 'https://[2001:db8::1]/x',
      'DecimalIpHost': 'https://2130706433/',
      'HexIpHost': 'https://0x7f.0.0.1/',
      'ShortIpv4Host': 'https://127.1/',
      'OctalIpHost': 'https://0177.0.0.1/',
      'Userinfo': 'https://user@moneta.example/',
      'JavascriptScheme': 'javascript:alert(1)',
      'EmptyHost': 'https:///path',
      'RelativeAddress': '/relative',
    }.entries) {
      test('Given${c.key}_WhenChecked_ThenRefused', () {
        expect(isAllowedExternalAddress(Uri.parse(c.value)), isFalse);
      });
    }
    test('GivenUppercaseSchemeAndHost_WhenChecked_ThenAllowed', () {
      expect(
        isAllowedExternalAddress(Uri.parse('HTTPS://Moneta.Example/c/1')),
        isTrue,
      );
    });
    test('GivenTrailingDotHost_WhenChecked_ThenAllowed', () {
      expect(
        isAllowedExternalAddress(Uri.parse('https://moneta.example./')),
        isTrue,
      );
    });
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
      final modes = <LaunchMode>[];
      final opener = IoExternalPageOpener(
        launch: (u, mode) async {
          launched.add(u);
          modes.add(mode);
          return true;
        },
      );
      final ok = await opener.begin().open(Uri.parse('https://a.example/'));
      expect(ok, isTrue);
      expect(launched, [Uri.parse('https://a.example/')]);
      expect(modes, [LaunchMode.externalApplication]);
    });

    test('GivenRefusedAddress_WhenOpened_ThenNotLaunched', () async {
      var calls = 0;
      final opener = IoExternalPageOpener(
        launch: (u, mode) async {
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
        launch: (u, mode) async => throw StateError('x'),
      );
      expect(
        await opener.begin().open(Uri.parse('https://a.example/')),
        isFalse,
      );
    });
  });
}
