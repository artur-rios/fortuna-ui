/// Whether this installation has its local account (`UC-07 AF-04`).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/result/result.dart';
import '../data/local_account_repository.dart';

/// `true` or `false` as the core answers, or `null` when it cannot say — an
/// older core, or one that failed — in which case the sign-in offers both ways
/// in rather than guessing (#110).
///
/// Invalidated once an account is created, so the sign-in that follows asks
/// again.
final localAccountExistsProvider = FutureProvider.autoDispose<bool?>((
  ref,
) async {
  final result = await ref.watch(localAccountRepositoryProvider).exists();

  return switch (result) {
    Success<bool>(:final value) => value,
    Failure<bool>() => null,
  };
});
