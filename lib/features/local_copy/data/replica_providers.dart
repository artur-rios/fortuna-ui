/// The app's way to the core's replica routes (contract section 4).
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/copy_transport.dart';
import '../../../core/network/ffi_transport.dart';
import '../../../core/network/local_copy_access.dart';
import '../../../core/storage/token_store.dart';
import 'replica_repository.dart';

/// A `dio` that only reaches the copy's core, with the copy's own session.
///
/// It never holds back for a refresh: the refresh itself ends through it.
/// Its token store is empty, because [CopyCoreAdapter] sets `Authorization`.
final replicaDioProvider = Provider<Dio>((ref) {
  final dispatcher = ref.watch(coreDispatcherProvider);
  return ApiClientFactory(
    baseUrl: 'core://fortuna/',
    tokenStore: InMemoryTokenStore(),
    adapter: dispatcher == null
        ? _NoCore()
        : CopyCoreAdapter(
            FfiHttpClientAdapter(dispatcher),
            ref.read(localCopyAccessProvider.notifier),
            gateRefresh: false,
          ),
  ).create();
});

/// A `dio` for the one replica route that needs no session: `forget`, for a
/// copy whose device key is lost, so that no token can be had.
final replicaTokenlessDioProvider = Provider<Dio>((ref) {
  final dispatcher = ref.watch(coreDispatcherProvider);
  return ApiClientFactory(
    baseUrl: 'core://fortuna/',
    tokenStore: InMemoryTokenStore(),
    adapter: dispatcher == null ? _NoCore() : FfiHttpClientAdapter(dispatcher),
  ).create();
});

final replicaRepositoryProvider = Provider<ReplicaRepository>(
  (ref) => HttpReplicaRepository.fromDio(
    ref.watch(replicaDioProvider),
    tokenless: ref.watch(replicaTokenlessDioProvider),
  ),
);

/// Where there is no core to reach.
class _NoCore implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => coreRefusal(503, copyCouldNotBeOpened);

  @override
  void close({bool force = false}) {}
}
