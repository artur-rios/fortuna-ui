/// Recurring commitments (UC-23).
///
/// A rule is not a movement. It is read and written here as a rule, with its
/// schedule; the transactions it has already produced are ordinary
/// transactions, read where every other transaction is (step 5).
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fortuna_api_client/api.dart' as api;
import 'package:meta/meta.dart';

import '../../../core/format/money.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/date_only_fields.dart';
import '../../../core/network/paging.dart';
import '../../../core/result/result.dart';
import '../../transactions/data/transaction_repository.dart' show Direction;

/// How often a rule produces a transaction.
///
/// Only the frequencies the API recognizes (`AF-02`), read from the generated
/// `RecurrenceFrequencyKnown` members.
enum Frequency {
  weekly(1, 'Weekly', 'Every week'),
  monthly(2, 'Monthly', 'Every month'),
  quarterly(3, 'Quarterly', 'Every three months'),
  yearly(4, 'Yearly', 'Every year');

  const Frequency(this.wire, this.label, this.schedule);

  final int wire;
  final String label;

  /// How the schedule reads on a rule.
  final String schedule;

  /// `null` for a frequency this client does not know, rather than a wrong
  /// one: the editor then asks for one of those it offers.
  static Frequency? from(api.RecurrenceFrequency? frequency) =>
      switch (frequency) {
        api.RecurrenceFrequencyKnown(:final value) => switch (value) {
          api.RecurrenceFrequencyValue.weekly => Frequency.weekly,
          api.RecurrenceFrequencyValue.monthly => Frequency.monthly,
          api.RecurrenceFrequencyValue.quarterly => Frequency.quarterly,
          api.RecurrenceFrequencyValue.yearly => Frequency.yearly,
        },
        _ => null,
      };

  api.RecurrenceFrequency get asApi => api.RecurrenceFrequency.fromJson(wire);
}

/// A rule that generates transactions on a schedule.
@immutable
class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.amount,
    required this.direction,
    required this.categoryId,
    required this.frequency,
    required this.startsOn,
    this.financialAccountId,
    this.creditCardId,
    this.endsOn,
    this.description,
    this.counterpartyName,
    this.lastMaterializedOn,
    this.nextOccurrences = const [],
  });

  final String id;

  /// In the currency of the account or card it is recorded on.
  final Money amount;
  final Direction direction;
  final String categoryId;

  /// Exactly one of the two is set.
  final String? financialAccountId;
  final String? creditCardId;

  final Frequency? frequency;
  final DateTime startsOn;
  final DateTime? endsOn;
  final String? description;
  final String? counterpartyName;

  /// The last date the rule produced a transaction for, if any.
  final DateTime? lastMaterializedOn;

  /// The dates the API says the rule falls on next.
  final List<DateTime> nextOccurrences;
}

/// What the form submits, for a new rule or in place of an existing one.
@immutable
class RecurringRuleDraft {
  const RecurringRuleDraft({
    required this.amount,
    required this.direction,
    required this.categoryId,
    required this.frequency,
    required this.startsOn,
    this.financialAccountId,
    this.creditCardId,
    this.endsOn,
    this.description,
    this.counterparty,
  });

  /// The exact decimal, serialized. Never a number on the wire.
  final String amount;
  final Direction direction;
  final String categoryId;
  final String? financialAccountId;
  final String? creditCardId;
  final Frequency frequency;
  final DateTime startsOn;
  final DateTime? endsOn;
  final String? description;
  final String? counterparty;
}

abstract interface class RecurringRepository {
  Future<Result<List<RecurringRule>>> list();
  Future<Result<void>> create(RecurringRuleDraft draft);
  Future<Result<void>> update(String id, RecurringRuleDraft draft);
  Future<Result<void>> delete(String id);
}

class HttpRecurringRepository implements RecurringRepository {
  HttpRecurringRepository(this._client);

  factory HttpRecurringRepository.fromDio(Dio dio) =>
      HttpRecurringRepository(api.RecurringTransactionsClient(dio));

  final api.RecurringTransactionsClient _client;

  @override
  Future<Result<List<RecurringRule>>> list() => _guard(() async {
    final rules = await readEveryPage((pageNumber, pageSize) async {
      final page = await _client.getApiRecurringTransactions(
        pageNumber: pageNumber,
        pageSize: pageSize,
      );
      return (
        items: page.data ?? const <api.RecurringTransactionOutput>[],
        totalPages: page.totalPages,
      );
    });
    return [for (final rule in rules) _from(rule)];
  });

  @override
  Future<Result<void>> create(RecurringRuleDraft draft) => _guard(() async {
    await _client.postApiRecurringTransactions(
      body: api.DefineRecurringTransactionCommand(
        amount: draft.amount,
        direction: draft.direction.asApi,
        categoryId: draft.categoryId,
        financialAccountId: draft.financialAccountId,
        creditCardId: draft.creditCardId,
        frequency: draft.frequency.asApi,
        startsOn: wireDate(draft.startsOn),
        endsOn: wireDateOrNull(draft.endsOn),
        description: draft.description,
        counterparty: draft.counterparty,
      ),
    );
  });

  @override
  Future<Result<void>> update(String id, RecurringRuleDraft draft) =>
      _guard(() async {
        // The API replaces the rule whole: what the draft leaves out goes as
        // an explicit null (`explicitNullRequestFields`), so clearing an end
        // date or moving the rule to the other kind of holding sticks.
        await _client.putApiRecurringTransactionsById(
          id: id,
          body: api.UpdateRecurringTransactionCommand(
            amount: draft.amount,
            direction: draft.direction.asApi,
            categoryId: draft.categoryId,
            financialAccountId: draft.financialAccountId,
            creditCardId: draft.creditCardId,
            frequency: draft.frequency.asApi,
            startsOn: wireDate(draft.startsOn),
            endsOn: wireDateOrNull(draft.endsOn),
            description: draft.description,
            counterparty: draft.counterparty,
          ),
        );
      });

  @override
  Future<Result<void>> delete(String id) =>
      _guard(() => _client.deleteApiRecurringTransactionsById(id: id));

  /// AF-05 among the rest: a rule that is gone and one that is someone else's
  /// are the API's one not-found answer, passed on as it worded it.
  static Future<Result<T>> _guard<T>(Future<T> Function() call) async {
    try {
      return Success(await call());
    } on DioException catch (exception) {
      return failureFromDioException<T>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<T>(error, stackTrace);
    }
  }

  static RecurringRule _from(api.RecurringTransactionOutput output) {
    final currency = output.currencyCode ?? '';
    return RecurringRule(
      id: output.id ?? '',
      amount: Money.parse(output.amount ?? '0', currency),
      direction: Direction.from(output.direction),
      categoryId: output.categoryId ?? '',
      financialAccountId: output.financialAccountId,
      creditCardId: output.creditCardId,
      frequency: Frequency.from(output.frequency),
      startsOn: dateFromWire(output.startsOn) ?? DateTime(1970),
      endsOn: dateFromWire(output.endsOn),
      description: output.description,
      counterpartyName: output.counterpartyName,
      lastMaterializedOn: dateFromWire(output.lastMaterializedOn),
      nextOccurrences: [
        for (final date in output.nextOccurrences ?? const <String>[])
          ?dateFromWire(date),
      ],
    );
  }
}

final recurringRepositoryProvider = Provider<RecurringRepository>(
  (ref) => HttpRecurringRepository.fromDio(ref.watch(dioProvider)),
);
