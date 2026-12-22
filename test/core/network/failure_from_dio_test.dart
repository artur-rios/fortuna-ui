import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/result/result.dart';

DioException answer(int status, Object? data) {
  final options = RequestOptions(path: '/api/x');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response<Object?>(
      requestOptions: options,
      statusCode: status,
      data: data,
    ),
  );
}

Map<String, Object?> envelope(String message, Object? data) => {
  'data': data,
  'messages': <String>[],
  'errors': [message],
  'success': false,
};

void main() {
  group('failureFromDioException and the billing refusals', () {
    test(
      'GivenA402WithCode_WhenMapped_ThenPaymentRequiredWithCodeAndApiMessage',
      () {
        final failure = failureFromDioException<void>(
          answer(
            402,
            envelope('A subscription is required.', {
              'code': 'subscription-required',
            }),
          ),
        );

        expect(failure.kind, FailureKind.paymentRequired);
        expect(failure.code, 'subscription-required');
        expect(failure.message, 'A subscription is required.');
      },
    );

    test('GivenA413WithBytes_WhenMapped_ThenTooLargeWithDetails', () {
      final failure = failureFromDioException<void>(
        answer(
          413,
          jsonEncode(
            envelope('The storage is full.', {
              'code': 'attachment-quota',
              'storedBytes': 1073741000,
              'allowedBytes': 1073741824,
            }),
          ),
        ),
      );

      expect(failure.kind, FailureKind.tooLarge);
      expect(failure.code, 'attachment-quota');
      expect(failure.details['storedBytes'], 1073741000);
      expect(failure.details['allowedBytes'], 1073741824);
    });

    test('GivenA409WithoutCode_WhenMapped_ThenConflictWithNullCode', () {
      final failure = failureFromDioException<void>(
        answer(409, envelope('Already there.', null)),
      );

      expect(failure.kind, FailureKind.conflict);
      expect(failure.code, isNull);
      expect(failure.details, isEmpty);
    });

    test('GivenDataWithoutAStringCode_WhenMapped_ThenNoCodeAndNoDetails', () {
      final failure = failureFromDioException<void>(
        answer(409, envelope('Nope.', {'code': 7, 'x': 1})),
      );

      expect(failure.code, isNull);
      expect(failure.details, isEmpty);
    });
  });
}
