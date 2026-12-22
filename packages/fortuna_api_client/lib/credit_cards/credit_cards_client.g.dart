// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'credit_cards_client.dart';

// dart format off

// **************************************************************************
// RetrofitGenerator
// **************************************************************************

// ignore_for_file: type=lint
// ignore_for_file: unnecessary_brace_in_string_interps,no_leading_underscores_for_local_identifiers,unused_element,unnecessary_string_interpolations,unused_element_parameter,avoid_unused_constructor_parameters,unreachable_from_main,avoid_redundant_argument_values

class _CreditCardsClient extends CreditCardsClient {
  _CreditCardsClient._(
    this._dio,
    Dio _transport, {
    this.baseUrl,
    this.errorLogger,
  }) : super._(_transport);

  final Dio _dio;

  String? baseUrl;

  final ParseErrorLogger? errorLogger;

  @override
  Future<CreditCardOutputPaginatedOutput$Response> getApiCreditCards({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    String? name,
    String? issuer,
    String? currencyCode,
    bool? includeDeleted,
    String? sortBy,
    bool? descending,
    int? pageNumber,
    int? pageSize,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{
      r'Name': name,
      r'Issuer': issuer,
      r'CurrencyCode': currencyCode,
      r'IncludeDeleted': includeDeleted,
      r'SortBy': sortBy,
      r'Descending': descending,
      r'PageNumber': pageNumber,
      r'PageSize': pageSize,
    };
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{r'Accept': 'application/json'};
    _headers.removeWhere((k, v) => v == null);
    const Map<String, dynamic>? _data = null;
    final _options = _setStreamType<CreditCardOutputPaginatedOutput$Response>(
      Options(method: 'GET', headers: _headers, extra: _extra)
          .compose(
            _dio.options,
            '/api/credit-cards',
            queryParameters: queryParameters,
            data: _data,
            cancelToken: cancelToken,
          )
          .copyWith(baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl)),
    );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late CreditCardOutputPaginatedOutput$Response _value;
    try {
      _value = CreditCardOutputPaginatedOutput$Response.fromJson(_result.data!);
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  @override
  Future<CreateCreditCardCommandOutputDataOutput$Response> postApiCreditCards({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    String? fortunaAssignedIds,
    String? fortunaReplayId,
    String? fortunaCopyCursor,
    required CreateCreditCardCommand body,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{};
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{
      r'Accept': 'application/json',
      r'Content-Type': 'application/json',
      r'Fortuna-Assigned-Ids': fortunaAssignedIds,
      r'Fortuna-Replay-Id': fortunaReplayId,
      r'Fortuna-Copy-Cursor': fortunaCopyCursor,
    };
    _headers.removeWhere((k, v) => v == null);
    final _data = <String, dynamic>{};
    _data.addAll(body.toJson());
    final _options =
        _setStreamType<CreateCreditCardCommandOutputDataOutput$Response>(
          Options(
                method: 'POST',
                headers: _headers,
                extra: _extra,
                contentType: 'application/json',
              )
              .compose(
                _dio.options,
                '/api/credit-cards',
                queryParameters: queryParameters,
                data: _data,
                cancelToken: cancelToken,
              )
              .copyWith(
                baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl),
              ),
        );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late CreateCreditCardCommandOutputDataOutput$Response _value;
    try {
      _value = CreateCreditCardCommandOutputDataOutput$Response.fromJson(
        _result.data!,
      );
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  @override
  Future<CreditCardOutputDataOutput$Response> getApiCreditCardsById({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    required String id,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{};
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{r'Accept': 'application/json'};
    _headers.removeWhere((k, v) => v == null);
    const Map<String, dynamic>? _data = null;
    final _options = _setStreamType<CreditCardOutputDataOutput$Response>(
      Options(method: 'GET', headers: _headers, extra: _extra)
          .compose(
            _dio.options,
            '/api/credit-cards/${id}',
            queryParameters: queryParameters,
            data: _data,
            cancelToken: cancelToken,
          )
          .copyWith(baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl)),
    );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late CreditCardOutputDataOutput$Response _value;
    try {
      _value = CreditCardOutputDataOutput$Response.fromJson(_result.data!);
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  @override
  Future<UpdateCreditCardCommandOutputDataOutput$Response>
  putApiCreditCardsById({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    required String id,
    String? fortunaAssignedIds,
    String? fortunaReplayId,
    String? fortunaCopyCursor,
    String? ifMatch,
    required UpdateCreditCardCommand body,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{};
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{
      r'Accept': 'application/json',
      r'Content-Type': 'application/json',
      r'Fortuna-Assigned-Ids': fortunaAssignedIds,
      r'Fortuna-Replay-Id': fortunaReplayId,
      r'Fortuna-Copy-Cursor': fortunaCopyCursor,
      r'If-Match': ifMatch,
    };
    _headers.removeWhere((k, v) => v == null);
    final _data = <String, dynamic>{};
    _data.addAll(body.toJson());
    final _options =
        _setStreamType<UpdateCreditCardCommandOutputDataOutput$Response>(
          Options(
                method: 'PUT',
                headers: _headers,
                extra: _extra,
                contentType: 'application/json',
              )
              .compose(
                _dio.options,
                '/api/credit-cards/${id}',
                queryParameters: queryParameters,
                data: _data,
                cancelToken: cancelToken,
              )
              .copyWith(
                baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl),
              ),
        );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late UpdateCreditCardCommandOutputDataOutput$Response _value;
    try {
      _value = UpdateCreditCardCommandOutputDataOutput$Response.fromJson(
        _result.data!,
      );
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  @override
  Future<CreditCardLifecycleCommandOutputDataOutput$Response>
  deleteApiCreditCardsById({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    required String id,
    String? fortunaAssignedIds,
    String? fortunaReplayId,
    String? fortunaCopyCursor,
    String? ifMatch,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{};
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{
      r'Accept': 'application/json',
      r'Fortuna-Assigned-Ids': fortunaAssignedIds,
      r'Fortuna-Replay-Id': fortunaReplayId,
      r'Fortuna-Copy-Cursor': fortunaCopyCursor,
      r'If-Match': ifMatch,
    };
    _headers.removeWhere((k, v) => v == null);
    const Map<String, dynamic>? _data = null;
    final _options =
        _setStreamType<CreditCardLifecycleCommandOutputDataOutput$Response>(
          Options(method: 'DELETE', headers: _headers, extra: _extra)
              .compose(
                _dio.options,
                '/api/credit-cards/${id}',
                queryParameters: queryParameters,
                data: _data,
                cancelToken: cancelToken,
              )
              .copyWith(
                baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl),
              ),
        );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late CreditCardLifecycleCommandOutputDataOutput$Response _value;
    try {
      _value = CreditCardLifecycleCommandOutputDataOutput$Response.fromJson(
        _result.data!,
      );
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  @override
  Future<CreditCardLifecycleCommandOutputDataOutput$Response>
  deleteApiCreditCardsByIdHard({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    required String id,
    String? fortunaAssignedIds,
    String? fortunaReplayId,
    String? fortunaCopyCursor,
    String? ifMatch,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{};
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{
      r'Accept': 'application/json',
      r'Fortuna-Assigned-Ids': fortunaAssignedIds,
      r'Fortuna-Replay-Id': fortunaReplayId,
      r'Fortuna-Copy-Cursor': fortunaCopyCursor,
      r'If-Match': ifMatch,
    };
    _headers.removeWhere((k, v) => v == null);
    const Map<String, dynamic>? _data = null;
    final _options =
        _setStreamType<CreditCardLifecycleCommandOutputDataOutput$Response>(
          Options(method: 'DELETE', headers: _headers, extra: _extra)
              .compose(
                _dio.options,
                '/api/credit-cards/${id}/hard',
                queryParameters: queryParameters,
                data: _data,
                cancelToken: cancelToken,
              )
              .copyWith(
                baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl),
              ),
        );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late CreditCardLifecycleCommandOutputDataOutput$Response _value;
    try {
      _value = CreditCardLifecycleCommandOutputDataOutput$Response.fromJson(
        _result.data!,
      );
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  @override
  Future<CreditCardLifecycleCommandOutputDataOutput$Response>
  postApiCreditCardsByIdRestore({
    Map<String, Object?> extra = const {
      "openapi.security": [{}],
      "openapi.securitySchemes": {},
    },
    CancelToken? cancelToken,
    Options? options,
    required String id,
    String? fortunaAssignedIds,
    String? fortunaReplayId,
    String? fortunaCopyCursor,
    String? ifMatch,
  }) async {
    final _extra = <String, dynamic>{};
    _extra.addAll(extra);
    final queryParameters = <String, dynamic>{};
    queryParameters.removeWhere((k, v) => v == null);
    final _headers = <String, dynamic>{
      r'Accept': 'application/json',
      r'Fortuna-Assigned-Ids': fortunaAssignedIds,
      r'Fortuna-Replay-Id': fortunaReplayId,
      r'Fortuna-Copy-Cursor': fortunaCopyCursor,
      r'If-Match': ifMatch,
    };
    _headers.removeWhere((k, v) => v == null);
    const Map<String, dynamic>? _data = null;
    final _options =
        _setStreamType<CreditCardLifecycleCommandOutputDataOutput$Response>(
          Options(method: 'POST', headers: _headers, extra: _extra)
              .compose(
                _dio.options,
                '/api/credit-cards/${id}/restore',
                queryParameters: queryParameters,
                data: _data,
                cancelToken: cancelToken,
              )
              .copyWith(
                baseUrl: _combineBaseUrls(_dio.options.baseUrl, baseUrl),
              ),
        );
    final _result = await _dio.fetch<Map<String, Object?>>(_options);
    late CreditCardLifecycleCommandOutputDataOutput$Response _value;
    try {
      _value = CreditCardLifecycleCommandOutputDataOutput$Response.fromJson(
        _result.data!,
      );
    } on Object catch (e, s) {
      errorLogger?.logError(e, s, _options, response: _result);
      rethrow;
    }
    return _value;
  }

  RequestOptions _setStreamType<T>(RequestOptions requestOptions) {
    if (T != dynamic &&
        !(requestOptions.responseType == ResponseType.bytes ||
            requestOptions.responseType == ResponseType.stream)) {
      if (T == String) {
        requestOptions.responseType = ResponseType.plain;
      } else {
        requestOptions.responseType = ResponseType.json;
      }
    }
    return requestOptions;
  }

  String _combineBaseUrls(String dioBaseUrl, String? baseUrl) {
    if (baseUrl == null || baseUrl.trim().isEmpty) {
      return dioBaseUrl;
    }

    final url = Uri.parse(baseUrl);

    if (url.isAbsolute) {
      return url.toString();
    }

    return Uri.parse(dioBaseUrl).resolveUri(url).toString();
  }
}

// dart format on
