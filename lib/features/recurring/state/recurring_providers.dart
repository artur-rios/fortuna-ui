/// Recurring commitment state (UC-23).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/result/result.dart';
import '../../../core/session/session_teardown.dart';
import '../data/recurring_repository.dart';

/// The user's recurring commitments, as rules.
final recurringRulesProvider = FutureProvider<List<RecurringRule>>(
  retry: (retryCount, error) => null,
  (ref) async {
    ref.read(sessionTeardownProvider).register('recurringRules', () async {
      ref.invalidateSelf();
    });

    final result = await ref.read(recurringRepositoryProvider).list();

    return switch (result) {
      Success<List<RecurringRule>>(:final value) => value,
      Failure<List<RecurringRule>>(:final message) =>
        throw RecurringRulesUnavailable(message),
    };
  },
);

class RecurringRulesUnavailable implements Exception {
  const RecurringRulesUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Why a rule was refused in the form.
enum RecurringProblem {
  amountUnreadable,
  amountNotPositive,
  missingHolding,
  missingCategory,

  /// `AF-02`: only the frequencies the API recognizes are offered, so this is
  /// only ever "none chosen yet".
  missingFrequency,
  missingStart,

  /// `AF-01`.
  endBeforeStart,
}

extension RecurringProblemMessage on RecurringProblem {
  String get message => switch (this) {
    RecurringProblem.amountUnreadable =>
      'That amount could not be read. Enter a number.',
    RecurringProblem.amountNotPositive =>
      'The amount must be greater than zero.',
    RecurringProblem.missingHolding =>
      'Choose the account or card it is recorded on.',
    RecurringProblem.missingCategory => 'Choose a category.',
    RecurringProblem.missingFrequency => 'Choose how often it happens.',
    RecurringProblem.missingStart => 'Choose the date it starts on.',
    RecurringProblem.endBeforeStart =>
      'The end date cannot be before the start date.',
  };
}

/// What the form checks before anything is submitted (step 3).
abstract final class RecurringRules {
  static RecurringProblem? validate({
    required String amountText,
    required String? holdingId,
    required String? categoryId,
    required Frequency? frequency,
    required DateTime? startsOn,
    required DateTime? endsOn,
    required bool Function(String) isReadableAmount,
    required bool Function(String) isPositiveAmount,
  }) {
    if (!isReadableAmount(amountText)) {
      return RecurringProblem.amountUnreadable;
    }
    if (!isPositiveAmount(amountText)) {
      return RecurringProblem.amountNotPositive;
    }
    if (holdingId == null) return RecurringProblem.missingHolding;
    if (categoryId == null) return RecurringProblem.missingCategory;
    if (frequency == null) return RecurringProblem.missingFrequency;
    if (startsOn == null) return RecurringProblem.missingStart;
    // AF-01. The same day is allowed: a rule may fall once.
    if (endsOn != null && endsOn.isBefore(startsOn)) {
      return RecurringProblem.endBeforeStart;
    }
    return null;
  }
}

/// Changes to the rule set, re-reading the list after a confirmed change.
class RecurringActions {
  const RecurringActions(this._ref);

  final Ref _ref;

  Future<Result<void>> create(RecurringRuleDraft draft) =>
      _afterChange(() => _ref.read(recurringRepositoryProvider).create(draft));

  Future<Result<void>> update(String id, RecurringRuleDraft draft) =>
      _afterChange(
        () => _ref.read(recurringRepositoryProvider).update(id, draft),
      );

  Future<Result<void>> delete(String id) =>
      _afterChange(() => _ref.read(recurringRepositoryProvider).delete(id));

  Future<Result<void>> _afterChange(
    Future<Result<void>> Function() call,
  ) async {
    final result = await call();
    // A rule the API no longer has (AF-05) is as much a reason to re-read the
    // list as a change: the list is otherwise showing something that is gone.
    final gone = switch (result) {
      Failure<void>(kind: FailureKind.notFound) => true,
      _ => false,
    };
    if (result.isSuccess || gone) _ref.invalidate(recurringRulesProvider);
    return result;
  }
}

final recurringActionsProvider = Provider<RecurringActions>(
  RecurringActions.new,
);
