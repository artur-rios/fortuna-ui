/// Where the plans are read from (FR-BL-01).
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/instance_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/session/session.dart';

/// The `dio` of the plans' instance: the configured instance in connected and
/// self-hosted modes; in local mode the build's default instance, without the
/// token, or `null` when the build names none.
final plansDioProvider = Provider<Dio?>((ref) {
  final instance = ref.watch(instanceConfigProvider);
  if (instance.mode != AppMode.local) return ref.watch(dioProvider);

  final config = ref.watch(appConfigProvider);
  if (!config.hasDefaultInstance) return null;
  // A plain dio, for the read-only `GET /api/server` alone: the device has no
  // account on that instance in local mode, so it sends no token.
  return Dio(
    BaseOptions(
      baseUrl: config.apiBaseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      headers: const {'Accept': 'application/json'},
    ),
  );
});
