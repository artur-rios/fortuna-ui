/// The configured HTTP client (IR-08, FR-DA-12).
///
/// One `dio` instance, shared by every generated client, carrying the base
/// address, the timeouts and the bearer-token interceptor. The token is
/// attached to the `Authorization` header and **never** placed in a URL, where
/// it would reach logs, history and referrers.
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:json_annotation/json_annotation.dart'
    show BadKeyException, CheckedFromJsonException;

import '../bindings/core_dispatcher.dart';
import '../bindings/core_library.dart';
import '../config/instance_config.dart';
import '../result/result.dart';
import '../session/session.dart';
import '../session/session_controller.dart';
import '../storage/token_store.dart';
import 'copy_transport.dart';
import 'date_only_fields.dart';
import 'explicit_nulls.dart';
import 'ffi_transport.dart';
import 'local_copy_access.dart';

/// Routes a caller reaches without a session (`UC-03`, `UC-04`, `UC-05`, `UC-09`,
/// `UC-47`, `UC-48`). A 401 from one of them is the API refusing what was submitted — a
/// password, a code, a confirmation — never the API rejecting a session token,
/// so it must not end the session (`FR-SE-19` is about the latter).
///
/// Matched against `RequestOptions.path`, which is the route as the generated
/// clients write it (`/api/auth/login`), relative to the base address.
const anonymousAuthPaths = <String>{
  '/api/auth/login',
  '/api/auth/google',
  '/api/auth/2fa/verify',
  '/api/auth/2fa/challenge/resend',
  '/api/auth/password-recovery',
  '/api/auth/password-reset',
  '/api/auth/verify-email',
  '/api/auth/register',
  '/api/auth/registration-mode',
  '/api/auth/invitations/check',
};

/// The subscription's own read, which a `402` does not ask to read again.
const subscriptionPath = '/api/subscription';

/// Counts the `402` answers the API gave (UC-52), for whatever shows the
/// subscription to watch: one anywhere means it may have changed.
final paymentRequiredSignalProvider =
    NotifierProvider<PaymentRequiredSignal, int>(PaymentRequiredSignal.new);

class PaymentRequiredSignal extends Notifier<int> {
  @override
  int build() => 0;

  void signal() => state++;
}

/// Builds the application's `dio` instance.
class ApiClientFactory {
  const ApiClientFactory({
    required this.baseUrl,
    required this.tokenStore,
    this.onUnauthenticated,
    this.onPaymentRequired,
    this.offlineDispatcher,
    this.adapter,
  });

  final String baseUrl;
  final TokenStore tokenStore;

  /// Set in local mode. When present, requests go to the in-process
  /// core instead of the network — the same `dio`, a different way out of it
  /// (`UC-02`, `FR-DA-02`).
  final CoreDispatcher? offlineDispatcher;

  /// The way out of the `dio`, which wins over [offlineDispatcher]: a local
  /// copy's routing between the core and the server.
  final HttpClientAdapter? adapter;

  /// Invoked when the API rejects the token, so the session can end
  /// (`FR-SE-19`). Deliberately a callback rather than a direct dependency on
  /// the session: the network layer reports the fact, and does not decide what
  /// to do about it.
  final void Function()? onUnauthenticated;

  /// Invoked when the API answers `402` to a request: the subscription may
  /// have changed, so whoever shows it reads it again (UC-52). The read of
  /// the subscription itself is left out, so that it cannot ask for itself.
  final void Function()? onPaymentRequired;

  Dio create() {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        headers: const {'Accept': 'application/json'},
      ),
    );

    final dispatcher = offlineDispatcher;
    final custom = adapter;
    if (custom != null) {
      dio.httpClientAdapter = custom;
    } else if (dispatcher != null) {
      dio.httpClientAdapter = FfiHttpClientAdapter(dispatcher);
    }

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final token = await tokenStore.read();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
        onResponse: (response, handler) {
          // A success with no body (a 204, or a 200 with nothing in it) to a
          // call that reads the API's envelope: the generated client would
          // fail on the missing map with a TypeError no repository catches.
          // It reads instead as an envelope with no data, which every
          // repository already answers.
          final body = response.data;
          if (response.requestOptions.responseType == ResponseType.json &&
              (body == null || body == '')) {
            response.data = <String, Object?>{};
          }
          handler.next(response);
        },
        onError: (error, handler) {
          final anonymous = anonymousAuthPaths.contains(
            error.requestOptions.path,
          );
          if (error.response?.statusCode == 401 && !anonymous) {
            onUnauthenticated?.call();
          }
          if (error.response?.statusCode == 402 &&
              error.requestOptions.path != subscriptionPath) {
            onPaymentRequired?.call();
          }
          handler.next(error);
        },
      ),
    );

    dio.interceptors.add(const RequestBodyInterceptor());

    return dio;
  }
}

/// Puts every request body into the contract's shape, on either transport:
/// calendar dates as `yyyy-MM-dd` (see date_only_fields.dart) and the
/// explicit nulls of an update (see explicit_nulls.dart).
class RequestBodyInterceptor extends Interceptor {
  const RequestBodyInterceptor();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (options.data is Map || options.data is List) {
      options.data = withExplicitNulls(
        options.method,
        options.path,
        normalizeDateOnlyFields(options.data),
      );
    }
    handler.next(options);
  }
}

/// The application's usual text for an instance that did not answer, for a
/// screen that has a failure to show but no message of the API's own.
const instanceUnreachableMessage = 'The instance could not be reached.';

/// Translates a `dio` failure into a [Failure], preserving the API's own
/// message wherever it sent one (`FR-DA-14`).
///
/// The message is only invented where the API said nothing at all — a timeout,
/// a DNS failure, a 5xx that is not the API's — because in those cases there
/// is no API reason to show.
Failure<T> failureFromDioException<T>(DioException exception) {
  final status = exception.response?.statusCode;
  final apiMessage = _messageFromResponse(exception.response?.data);

  final kind = switch (status) {
    400 || 422 => FailureKind.invalidInput,
    401 => FailureKind.unauthenticated,
    403 => FailureKind.forbidden,
    402 => FailureKind.paymentRequired,
    404 => FailureKind.notFound,
    409 => FailureKind.conflict,
    // The API's and the offline core's FORTUNA_STATUS_PAYLOAD_TOO_LARGE.
    413 => FailureKind.tooLarge,
    // The offline core's FORTUNA_STATUS_NOT_IMPLEMENTED, and the adapter's own
    // refusal of a route the core does not export. The API itself never
    // answers 501, so over HTTP this changes nothing. Ahead of the 5xx below,
    // with or without a reason.
    501 => FailureKind.unavailableOffline,
    null => FailureKind.unreachable,
    // A 5xx with no message of the API's own is not the API's answer: the API
    // and the offline core state a reason with every failure they send. It is
    // whatever stands in front of the API answering for it — a reverse
    // proxy's 502, 503 or 504 page while fortuna-api is down — so the
    // instance could not be reached. The API's own 5xx (its 503 for Heimdall
    // being down) keeps its reason, and stays a server error.
    >= 500 when apiMessage == null => FailureKind.unreachable,
    _ => FailureKind.serverError,
  };

  final message =
      apiMessage ??
      switch (exception.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout =>
          'The instance did not respond in time.',
        DioExceptionType.connectionError => instanceUnreachableMessage,
        // The bare 5xx above.
        DioExceptionType.badResponse when kind == FailureKind.unreachable =>
          instanceUnreachableMessage,
        _ => 'The request could not be completed.',
      };

  final data = _dataOf(exception.response?.data);
  final code = data?['code'];
  return Failure<T>(
    message: message,
    kind: kind,
    code: code is String ? code : null,
    details: code is String ? Map<String, Object?>.of(data!) : const {},
  );
}

/// The envelope's `data` when it is an object, or `null`.
Map<String, Object?>? _dataOf(Object? body) {
  final envelope = _decodedBody(body);
  if (envelope is! Map) return null;
  final data = envelope['data'];
  return data is Map ? data.cast<String, Object?>() : null;
}

/// Translates an answer the generated client could not read into a
/// [Failure] (`UC-02 AF-07`), and rethrows anything else.
///
/// The generated client decodes strictly: a key the contract does not declare
/// (every DTO is `additionalProperties: false`), a null where a value is
/// required, or a value of the wrong type fails the parse — with a
/// [BadKeyException], a [CheckedFromJsonException], a [TypeError], an
/// [ArgumentError] or a [FormatException], never a [DioException]. Such an
/// answer fails the way a body that is not JSON at all already does: dio
/// reports that as an `unknown` [DioException] with no response, so this is
/// that failure.
///
/// Any other [error] is not an unreadable answer, and is rethrown with its
/// [stackTrace] rather than reported as one.
Failure<T> failureFromUnreadableAnswer<T>(Object error, StackTrace stackTrace) {
  if (!isUnreadableAnswer(error)) {
    Error.throwWithStackTrace(error, stackTrace);
  }
  return failureFromDioException<T>(
    DioException(requestOptions: RequestOptions(), error: error),
  );
}

/// Whether [error] is what the generated decoders throw for an answer that
/// does not match the contract (see [failureFromUnreadableAnswer]).
bool isUnreadableAnswer(Object error) =>
    error is BadKeyException ||
    error is CheckedFromJsonException ||
    error is TypeError ||
    error is ArgumentError ||
    error is FormatException;

/// Reads the reason out of the API's `DataOutput` envelope.
///
/// A refusal's reasons travel in `errors` — that is where both the API and the
/// offline core put them, and what the envelope's `success` is computed from.
/// `messages` carries informational text and is only a fallback, for an answer
/// that failed without stating an error.
String? _messageFromResponse(Object? body) {
  final data = _decodedBody(body);
  if (data is! Map) return null;

  for (final key in const ['errors', 'messages']) {
    final entries = data[key];
    if (entries is List && entries.isNotEmpty) {
      final joined = entries
          .whereType<String>()
          .where((entry) => entry.trim().isNotEmpty)
          .join(' ');
      if (joined.isNotEmpty) return joined;
    }
  }

  final message = data['message'];
  return message is String && message.isNotEmpty ? message : null;
}

/// The body of a failed answer as JSON, where it arrived undecoded.
///
/// A download asks for `ResponseType.bytes`, and `dio` hands a refusal's body
/// back the same way, so the envelope with the API's reason is still bytes
/// here. Anything that is not JSON is no reason to show.
Object? _decodedBody(Object? body) {
  final text = switch (body) {
    final List<int> bytes => utf8.decode(bytes, allowMalformed: true),
    final String text => text,
    _ => null,
  };
  if (text == null) return body;

  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// Resolves the database path handed to the core; the platform's by default.
///
/// A provider so a test can stand in for another platform, as the web, whose
/// answer is not reachable from the VM.
final databasePathResolverProvider = Provider<String Function(String)>(
  (ref) => platformDatabasePath,
);

/// The core dispatcher, in local mode only (`UC-02`).
///
/// `null` on every other transport, which is what makes the offline branch in
/// [dioProvider] a single question rather than a mode flag threaded everywhere.
final coreDispatcherProvider = Provider<CoreDispatcher?>((ref) {
  // Only what decides whether there is a core: a rewrite of the copy's
  // marker (its ending, marked and cleared around a refresh) must not shut
  // down the core the copy is working in.
  final (:mode, :holdsLocalCopy) = ref.watch(
    instanceConfigProvider.select(
      (instance) =>
          (mode: instance.mode, holdsLocalCopy: instance.holdsLocalCopy),
    ),
  );
  // A device that holds a local copy opens the same core, for the copy
  // (FR-SY-15): unless another tab holds it, when this one works on the
  // server only.
  final holdsCopy = holdsLocalCopy && !ref.watch(copyHeldElsewhereProvider);
  if (mode != AppMode.local && !holdsCopy) return null;

  final path = ref.watch(coreLibraryProbeProvider).libraryPath;
  if (path == null) return null;

  final config = ref.watch(appConfigProvider);
  final dispatcher = InitializingCoreDispatcher(
    createCoreDispatcher(libraryPath: path),
    configurationJson: coreConfigurationJson(
      ref.watch(databasePathResolverProvider)(config.databasePath),
    ),
  );

  ref.onDispose(() => unawaited(dispatcher.dispose()));
  return dispatcher;
});

/// The configuration the core is initialized from, on the database at
/// [databasePath]: the same for the main dispatcher and for a short-lived
/// session that moves this device's data (billing's `LocalCoreSession`).
String coreConfigurationJson(String databasePath) => jsonEncode({
  // An empty FORTUNA_DB_PATH means fortuna.db beside the executable, which
  // is what makes the portable package portable; the core needs the path
  // itself, so it is resolved by the caller (#113).
  'databasePath': databasePath,
  'localAuthEnabled': true,
  'tokenLifetimeSeconds': 3600,
});

/// The local core's problems as they happen — another tab holds the web core,
/// the browser refused it storage, or it crashed — for a screen to explain.
///
/// Only the web's worker reports any; on every other platform, and over HTTP,
/// this never has a value.
final coreProblemProvider = StreamProvider<CoreUnavailableKind>((ref) {
  return switch (ref.watch(coreDispatcherProvider)) {
    final CoreProblemSource source => source.problems,
    _ => const Stream<CoreUnavailableKind>.empty(),
  };
});

/// The application's shared `dio` instance (IR-08).
///
/// Derived from the resolved instance rather than wired by hand at start-up, so
/// that pointing the application at a different instance rebuilds the client
/// that talks to it, with no step for anyone to forget.
final dioProvider = Provider<Dio>((ref) {
  // M1: only what the client is built from. A copy's marker rewritten (its
  // ending marked) does not replace the client, nor the requests in flight.
  final (address, _, holdsLocalCopy) = ref.watch(
    instanceConfigProvider.select(
      (instance) => (instance.address, instance.mode, instance.holdsLocalCopy),
    ),
  );
  final copyDispatcher = holdsLocalCopy && !ref.watch(copyHeldElsewhereProvider)
      ? ref.watch(coreDispatcherProvider)
      : null;
  // In a local copy each request goes to the core or to the server (FR-SY-15).
  final dispatcher = holdsLocalCopy ? null : ref.watch(coreDispatcherProvider);

  return ApiClientFactory(
    // In offline mode nothing is ever sent anywhere, but `dio` still requires a
    // base against which to resolve a path. This one names the transport rather
    // than a host, so a request that somehow escaped would fail visibly instead
    // of reaching a real address.
    baseUrl: dispatcher != null ? 'core://fortuna/' : address,
    tokenStore: ref.watch(tokenStoreProvider),
    offlineDispatcher: dispatcher,
    adapter: copyDispatcher == null
        ? null
        : RoutingHttpClientAdapter(
            core: CopyCoreAdapter(
              FfiHttpClientAdapter(copyDispatcher),
              ref.read(localCopyAccessProvider.notifier),
            ),
            server: ref.watch(copyServerAdapterProvider),
            onLocalWrite: () {
              if (ref.mounted) {
                ref.read(localWriteSignalProvider.notifier).signal();
              }
            },
            serverSessionVerified: () =>
                ref.mounted && ref.read(serverSessionVerifiedProvider),
          ),
    // FR-SE-19: a rejected token ends the session. No silent refresh, and no
    // replay of whatever was interrupted (FR-SE-20).
    onUnauthenticated: () =>
        unawaited(ref.read(sessionProvider.notifier).rejectedByApi()),
    // UC-52: a 402 anywhere has the subscription read again.
    // Not once this client has been replaced and its ref disposed.
    onPaymentRequired: () {
      if (ref.mounted) {
        ref.read(paymentRequiredSignalProvider.notifier).signal();
      }
    },
  ).create();
});

/// A `dio` on the instance's address that never reaches the in-process core
/// (sync's server side, FR-SY): the bearer token, `onUnauthenticated` and
/// `onPaymentRequired` as [dioProvider] has them.
final serverDioProvider = Provider<Dio>((ref) {
  final instance = ref.watch(instanceConfigProvider);

  return ApiClientFactory(
    baseUrl: instance.address,
    tokenStore: ref.watch(tokenStoreProvider),
    onUnauthenticated: () =>
        unawaited(ref.read(sessionProvider.notifier).rejectedByApi()),
    onPaymentRequired: () {
      if (ref.mounted) {
        ref.read(paymentRequiredSignalProvider.notifier).signal();
      }
    },
  ).create();
});
