/// The administrator's user list (UC-54, FR-BL-18).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/paging.dart';
import '../../../core/result/result.dart';
import '../../billing/data/billing_repository.dart';
import '../../billing/domain/billing_users.dart';

/// The page of users being shown.
final usersPageProvider =
    NotifierProvider.autoDispose<UsersPageController, int>(
      UsersPageController.new,
    );

class UsersPageController extends Notifier<int> {
  @override
  int build() => 1;

  void goTo(int pageNumber) => state = pageNumber < 1 ? 1 : pageNumber;
}

/// The page of users, with their subscriptions.
final usersProvider = FutureProvider.autoDispose<PagedList<UserSummary>>(
  retry: (retryCount, error) => null,
  (ref) async {
    final page = ref.watch(usersPageProvider);
    final result = await ref.read(billingRepositoryProvider).users(page: page);

    return switch (result) {
      Success<PagedList<UserSummary>>(:final value) => value,
      Failure<PagedList<UserSummary>>(:final message) => throw UsersUnavailable(
        message,
      ),
    };
  },
);

class UsersUnavailable implements Exception {
  const UsersUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}
