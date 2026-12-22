/// Plans, the subscription and the administrator's grants (FR-BL-*).
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fortuna_api_client/api.dart' as api;

import '../../../core/network/api_client.dart';
import '../../../core/network/paging.dart';
import '../../../core/result/result.dart';
import '../domain/billing_users.dart';
import '../domain/plans.dart';
import '../domain/subscription.dart';
import 'plans_source.dart';

abstract interface class BillingRepository {
  /// What the instance offers; the plans' instance in local mode.
  Future<Result<ServerOffer>> offer();

  Future<Result<SubscriptionStatus>> subscription();

  /// The hosted checkout page to open.
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period);

  Future<Result<PlanChange>> changePlan(PlanId plan, BillingPeriod period);

  /// Cancels at the end of the period; answers the date the plan ends.
  Future<Result<DateTime>> cancel();

  /// Moneta's customer area.
  Future<Result<Uri>> customerArea();

  Future<Result<PagedList<UserSummary>>> users({int page = 1});

  /// Grants [plan] until [until], or with no end when [until] is null.
  Future<Result<void>> grant(String userId, PlanId plan, DateTime? until);

  /// Removes a grant; answers when the server deletes the user's data, or
  /// null when it does not say.
  Future<Result<DateTime?>> removeGrant(String userId);
}

class HttpBillingRepository implements BillingRepository {
  HttpBillingRepository(this._server, this._subscription, this._users);

  factory HttpBillingRepository.fromDio(Dio dio) => HttpBillingRepository(
    api.ServerClient(dio),
    api.SubscriptionClient(dio),
    api.UsersClient(dio),
  );

  final api.ServerClient _server;
  final api.SubscriptionClient _subscription;
  final api.UsersClient _users;

  @override
  Future<Result<ServerOffer>> offer() => _run(() async {
    final output = (await _server.getApiServer()).data;
    if (output == null) return _unreadable();
    return Success(
      ServerOffer(
        paymentsEnabled: output.paymentsEnabled ?? false,
        localCopies: output.localCopies ?? false,
        plans: [
          for (final offer in output.plans ?? const <api.PlanOffer>[])
            ?_offer(offer),
        ],
      ),
    );
  });

  @override
  Future<Result<SubscriptionStatus>> subscription() => _run(() async {
    final output = (await _subscription.getApiSubscription()).data;
    if (output == null) return _unreadable();
    return Success(
      SubscriptionStatus(
        admitsServer: output.admitsServer ?? false,
        holdsData: output.holdsData ?? false,
        cancelsAtPeriodEnd: output.cancelsAtPeriodEnd ?? false,
        connections: output.connections ?? 0,
        attachmentBytes: output.attachmentBytes ?? 0,
        connectionsAllowed: output.connectionsAllowed,
        attachmentBytesAllowed: output.attachmentBytesAllowed,
        plan: _plan(output.plan),
        period: _period(output.period),
        source: _source(output.source),
        state: _state(output.state),
        currentPeriodEndsAt: output.currentPeriodEndsAt,
        dataDeletesAt: output.dataDeletesAt,
        scheduledChange: switch (output.scheduledChange) {
          final change? => ScheduledChange(
            plan: _plan(change.plan),
            period: _period(change.period),
            at: change.at,
          ),
          null => null,
        },
      ),
    );
  });

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) =>
      _run(() async {
        final output = (await _subscription.postApiSubscriptionCheckout(
          body: api.StartCheckoutCommand(
            plan: _apiPlan(plan),
            period: _apiPeriod(period),
          ),
        )).data;
        return _uri(output?.checkoutUrl);
      });

  @override
  Future<Result<PlanChange>> changePlan(PlanId plan, BillingPeriod period) =>
      _run(() async {
        final output = (await _subscription.postApiSubscriptionChange(
          body: api.ChangePlanCommand(
            plan: _apiPlan(plan),
            period: _apiPeriod(period),
          ),
        )).data;
        if (output == null) return _unreadable();
        return Success(
          PlanChange(appliesNow: output.applies == 'now', at: output.at),
        );
      });

  @override
  Future<Result<DateTime>> cancel() => _run(() async {
    final endsAt =
        (await _subscription.postApiSubscriptionCancellation()).data?.endsAt;
    return endsAt == null ? _unreadable() : Success(endsAt);
  });

  @override
  Future<Result<Uri>> customerArea() => _run(() async {
    final output = (await _subscription.postApiSubscriptionPortal()).data;
    return _uri(output?.url);
  });

  @override
  Future<Result<PagedList<UserSummary>>> users({int page = 1}) =>
      _run(() async {
        final answer = await _users.getApiUsers(
          pageNumber: page,
          pageSize: browsePageSize,
        );
        final count = answer.data?.length ?? 0;
        return Success(
          PagedList(
            items: [
              for (final user in answer.data ?? const <api.UserSummaryOutput>[])
                UserSummary(
                  id: user.id ?? '',
                  email: user.email ?? '',
                  displayName: user.displayName ?? '',
                  createdAt: user.createdAt,
                  subscription: switch (user.subscription) {
                    final subscription? => UserSubscription(
                      plan: _plan(subscription.plan),
                      source: _source(subscription.source),
                      state: _state(subscription.state),
                      endsAt: subscription.endsAt,
                      dataDeletesAt: subscription.dataDeletesAt,
                    ),
                    null => null,
                  },
                ),
            ],
            pageNumber: answer.pageNumber ?? page,
            totalItems: answer.totalItems ?? count,
            totalPages: answer.totalPages ?? 1,
          ),
        );
      });

  @override
  Future<Result<void>> grant(String userId, PlanId plan, DateTime? until) =>
      _run<void>(() async {
        await _users.putApiUsersByIdGrant(
          id: userId,
          body: api.GrantPlanCommand(plan: _apiPlan(plan), until: until),
        );
        return const Success<void>(null);
      });

  @override
  Future<Result<DateTime?>> removeGrant(String userId) => _run(() async {
    final output = (await _users.deleteApiUsersByIdGrant(id: userId)).data;
    return Success(output?.dataDeletesAt);
  });

  Future<Result<T>> _run<T>(Future<Result<T>> Function() call) async {
    try {
      return await call();
    } on DioException catch (exception) {
      return failureFromDioException<T>(exception);
    } on Object catch (error, stackTrace) {
      return failureFromUnreadableAnswer<T>(error, stackTrace);
    }
  }

  Failure<T> _unreadable<T>() => const Failure(
    message: 'The instance sent an answer this application cannot read.',
    kind: FailureKind.serverError,
  );

  Result<Uri> _uri(String? text) {
    final uri = text == null ? null : Uri.tryParse(text);
    // Only an absolute https address with a host is ever opened.
    if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) {
      return _unreadable();
    }
    return Success(uri);
  }

  PlanOffer? _offer(api.PlanOffer offer) {
    final plan = _plan(offer.plan);
    if (plan == null) return null;
    final prices = <BillingPeriod, List<PlanPrice>>{};
    for (final price in offer.prices ?? const <api.PlanPrice>[]) {
      final period = _period(price.period);
      if (period == null) continue;
      prices[period] = [
        for (final amount in price.amounts ?? const <api.PriceAmount>[])
          if (amount.amount != null && amount.currencyCode != null)
            PlanPrice(
              minorUnits: amount.amount!,
              currencyCode: amount.currencyCode!,
            ),
      ];
    }
    return PlanOffer(
      plan: plan,
      attachmentBytes: offer.attachmentBytes ?? 0,
      connections: offer.connections ?? 0,
      prices: prices,
    );
  }

  PlanId? _plan(api.Plan? plan) => switch (plan) {
    api.PlanKnown(value: api.PlanValue.sync2) => PlanId.sync,
    api.PlanKnown(value: api.PlanValue.syncOpenFinance) =>
      PlanId.syncOpenFinance,
    _ => null,
  };

  api.Plan _apiPlan(PlanId plan) => switch (plan) {
    PlanId.sync => api.Plan.sync2,
    PlanId.syncOpenFinance => api.Plan.syncOpenFinance,
  };

  BillingPeriod? _period(api.BillingPeriod? period) => switch (period) {
    api.BillingPeriodKnown(value: api.BillingPeriodValue.monthly) =>
      BillingPeriod.monthly,
    api.BillingPeriodKnown(value: api.BillingPeriodValue.yearly) =>
      BillingPeriod.yearly,
    _ => null,
  };

  api.BillingPeriod _apiPeriod(BillingPeriod period) => switch (period) {
    BillingPeriod.monthly => api.BillingPeriod.monthly,
    BillingPeriod.yearly => api.BillingPeriod.yearly,
  };

  SubscriptionSource? _source(api.SubscriptionSource? source) =>
      switch (source) {
        api.SubscriptionSourceKnown(value: api.SubscriptionSourceValue.paid) =>
          SubscriptionSource.paid,
        api.SubscriptionSourceKnown(value: api.SubscriptionSourceValue.grant) =>
          SubscriptionSource.grant,
        _ => null,
      };

  SubscriptionStateKind? _state(api.SubscriptionState? state) =>
      switch (state) {
        api.SubscriptionStateKnown(value: api.SubscriptionStateValue.active) =>
          SubscriptionStateKind.active,
        api.SubscriptionStateKnown(value: api.SubscriptionStateValue.pastDue) =>
          SubscriptionStateKind.pastDue,
        api.SubscriptionStateKnown(
          value: api.SubscriptionStateValue.suspended,
        ) =>
          SubscriptionStateKind.suspended,
        api.SubscriptionStateKnown(value: api.SubscriptionStateValue.ended) =>
          SubscriptionStateKind.ended,
        _ => null,
      };
}

final billingRepositoryProvider = Provider<BillingRepository>(
  (ref) => HttpBillingRepository.fromDio(ref.watch(dioProvider)),
);

/// What the plans' instance offers; `null` when there is none or it cannot be
/// reached, which every screen treats as payments off (FR-BL-02, BR-43).
final offerProvider = FutureProvider<ServerOffer?>((ref) async {
  final dio = ref.watch(plansDioProvider);
  if (dio == null) return null;
  final result = await HttpBillingRepository.fromDio(dio).offer();
  return result.valueOrNull;
});
