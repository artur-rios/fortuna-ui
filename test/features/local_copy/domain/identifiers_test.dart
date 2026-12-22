import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/features/local_copy/domain/identifiers.dart';

void main() {
  test('GivenNewDeviceKey_WhenDecoded_Then32BytesAndTwoKeysDiffer', () {
    final a = newDeviceKey();
    final b = newDeviceKey();

    expect(base64.decode(a), hasLength(32));
    expect(base64.decode(b), hasLength(32));
    expect(a, isNot(b));
  });

  test('GivenNewReplayId_WhenMade_ThenLowercaseGuidVersion4', () {
    final id = newReplayId();

    expect(
      id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ),
      ),
    );
    expect(newReplayId(), isNot(id));
  });
}
