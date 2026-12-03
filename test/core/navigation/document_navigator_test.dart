import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/navigation/document_navigator.dart';

import '../../support/fake_document_navigator.dart';

void main() {
  test('Given an application that is not running in a browser '
      'When the document navigator is read '
      'Then there is none, and navigation stays inside the application', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(documentNavigatorProvider), isNull);
  });

  test('Given the fake document navigator '
      'When a location is loaded '
      'Then it remembers the location and nothing else', () {
    final navigator = FakeDocumentNavigator();

    expect(navigator.loaded, isEmpty);
    navigator.replace('/sign-in');

    expect(navigator.loaded, ['/sign-in']);
  });
}
