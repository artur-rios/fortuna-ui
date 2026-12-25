import 'dart:async';

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/navigation_shell.dart';
import 'package:fortuna_ui/core/network/paging.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/core/session/session_controller.dart';
import 'package:fortuna_ui/core/time/clock.dart';
import 'package:fortuna_ui/features/administration/ui/users_screen.dart';
import 'package:fortuna_ui/features/billing/data/billing_repository.dart';
import 'package:fortuna_ui/features/billing/domain/billing_users.dart';
import 'package:fortuna_ui/features/billing/domain/plans.dart';
import 'package:fortuna_ui/features/billing/domain/subscription.dart';
import 'package:fortuna_ui/features/preferences/state/preferences_controller.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/look_expectations.dart';

final _now = DateTime(2027, 1, 10, 9);
final _deletes = DateTime.utc(2027, 2, 9, 12);

const _offer = ServerOffer(paymentsEnabled: true, plans: []);

final _ana = UserSummary(
  id: 'u1',
  email: 'ana@example.com',
  displayName: 'Ana Lima',
  createdAt: DateTime.utc(2026, 11, 3, 12),
);

final _bo = UserSummary(
  id: 'u2',
  email: 'bo@example.com',
  displayName: 'Bo Chen',
  createdAt: DateTime.utc(2026, 12, 1, 12),
  subscription: const UserSubscription(
    plan: PlanId.sync,
    source: SubscriptionSource.grant,
    state: SubscriptionStateKind.active,
  ),
);

final _cy = UserSummary(
  id: 'u3',
  email: 'cy@example.com',
  displayName: 'Cy Dunn',
  createdAt: DateTime.utc(2026, 12, 2, 12),
  subscription: const UserSubscription(
    plan: PlanId.syncOpenFinance,
    source: SubscriptionSource.paid,
  ),
);

class _Repository implements BillingRepository {
  List<UserSummary> held = [_ana, _bo, _cy];
  Result<void> grantResult = const Success<void>(null);
  Result<DateTime?> removeResult = Success(_deletes);
  int reads = 0;
  String? unreadable;
  final List<(String, PlanId, DateTime?)> grants = [];
  final List<String> removals = [];

  @override
  Future<Result<PagedList<UserSummary>>> users({int page = 1}) async {
    reads++;
    if (unreadable case final message?) {
      return Failure(message: message, kind: FailureKind.unreachable);
    }
    return Success(
      PagedList(
        items: held,
        pageNumber: page,
        totalItems: held.length,
        totalPages: 1,
      ),
    );
  }

  @override
  Future<Result<void>> grant(
    String userId,
    PlanId plan,
    DateTime? until,
  ) async {
    grants.add((userId, plan, until));
    if (grantResult is Success<void>) {
      held = [
        for (final user in held)
          if (user.id == userId)
            UserSummary(
              id: user.id,
              email: user.email,
              displayName: user.displayName,
              createdAt: user.createdAt,
              subscription: UserSubscription(
                plan: plan,
                source: SubscriptionSource.grant,
                state: SubscriptionStateKind.active,
                endsAt: until,
              ),
            )
          else
            user,
      ];
    }
    return grantResult;
  }

  @override
  Future<Result<DateTime?>> removeGrant(String userId) async {
    removals.add(userId);
    return removeResult;
  }

  @override
  Future<Result<SubscriptionStatus>> subscription() =>
      throw UnimplementedError();

  @override
  Future<Result<ServerOffer>> offer() => throw UnimplementedError();

  @override
  Future<Result<PlanChange>> changePlan(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();

  @override
  Future<Result<DateTime>> cancel() => throw UnimplementedError();

  @override
  Future<Result<Uri>> customerArea() => throw UnimplementedError();

  @override
  Future<Result<Uri>> startCheckout(PlanId plan, BillingPeriod period) =>
      throw UnimplementedError();
}

class _Admin extends SessionController {
  @override
  SessionState build() => const SignedIn(
    role: Role.instanceAdministrator,
    mode: AppMode.connected,
    subjectReference: 'admin',
  );
}

Future<_Repository> _pump(
  WidgetTester tester, {
  bool paymentsOn = true,
  Widget? home,
  Future<void> Function()? offerWait,
  List<UserSummary>? held,
}) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final repository = _Repository();
  if (held != null) repository.held = held;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        billingRepositoryProvider.overrideWithValue(repository),
        offerProvider.overrideWith((ref) async {
          await offerWait?.call();
          return paymentsOn ? _offer : null;
        }),
        sessionProvider.overrideWith(_Admin.new),
        clockProvider.overrideWithValue(() => _now),
        platformLocalesProvider.overrideWithValue([const Locale('en', 'US')]),
      ],
      child: MaterialApp(home: home ?? const UsersScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  setUpAll(initializeDateFormatting);

  group('UsersScreen (UC-54)', () {
    testWidgets('GivenUsers_WhenListed_ThenNameEmailCreatedAndSubscription', (
      tester,
    ) async {
      await _pump(tester);

      expect(_text(tester, 'billing.users.u1.name'), 'Ana Lima');
      expect(_text(tester, 'billing.users.u1.email'), 'ana@example.com');
      expect(
        _text(tester, 'billing.users.u1.created'),
        contains('Nov 3, 2026'),
      );
      expect(_text(tester, 'billing.users.u1.subscription'), 'No subscription');
      expect(
        _text(tester, 'billing.users.u2.subscription'),
        allOf(contains('Sync'), contains('Granted'), contains('Active')),
      );
      // A state the app does not know is unknown, not "none".
      expect(
        _text(tester, 'billing.users.u3.subscription'),
        contains('unknown'),
      );
    });

    testWidgets('GivenUsers_WhenShown_ThenNoAmountAnywhere', (tester) async {
      await _pump(tester);

      expect(
        find.textContaining(RegExp(r'[$€£]|R\$|\d[.,]\d{2}\b')),
        findsNothing,
      );
    });

    testWidgets('GivenUser_WhenGrantedWithNoEnd_ThenGrantSentAndRowUpdated', (
      tester,
    ) async {
      final repository = await _pump(tester);

      await _tap(tester, 'billing.users.u1.grant');
      await _tap(tester, 'billing.users.grant.plan.syncOpenFinance');
      await _tap(tester, 'billing.users.grant.confirm');

      expect(repository.grants, [('u1', PlanId.syncOpenFinance, null)]);
      expect(
        find.byKey(const Key('billing.users.grant.confirm')),
        findsNothing,
      );
      expect(
        _text(tester, 'billing.users.u1.subscription'),
        allOf(contains('Sync + Open Finance'), contains('Granted')),
      );
    });

    testWidgets('GivenUser_WhenGrantedUntilADate_ThenTheDateIsSent', (
      tester,
    ) async {
      final repository = await _pump(tester);

      await _tap(tester, 'billing.users.u1.grant');
      await _tap(tester, 'billing.users.grant.noEnd');
      await _tap(tester, 'billing.users.grant.pickDate');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await _tap(tester, 'billing.users.grant.confirm');

      final until = repository.grants.single.$3!;
      expect(until.toLocal().year, 2027);
      expect(until.toLocal().month, 1);
      expect(until.toLocal().day, 11);
    });

    testWidgets(
      'GivenNoDateChosen_WhenEndDateIsOn_ThenGrantCannotBeConfirmed',
      (tester) async {
        final repository = await _pump(tester);

        await _tap(tester, 'billing.users.u1.grant');
        await _tap(tester, 'billing.users.grant.noEnd');
        await _tap(tester, 'billing.users.grant.confirm');

        expect(repository.grants, isEmpty);
        expect(
          find.byKey(const Key('billing.users.grant.confirm')),
          findsOneWidget,
        );
      },
    );

    testWidgets('GivenGrant_WhenRemoved_ThenConfirmationStatesThirtyDays', (
      tester,
    ) async {
      final repository = await _pump(tester);

      expect(find.byKey(const Key('billing.users.u1.remove')), findsNothing);
      expect(find.byKey(const Key('billing.users.u3.remove')), findsNothing);
      await _tap(tester, 'billing.users.u2.remove');

      expect(_text(tester, 'billing.users.remove.text'), contains('30 days'));
      expect(repository.removals, isEmpty);

      await _tap(tester, 'billing.users.remove.confirm');

      expect(repository.removals, ['u2']);
      expect(
        _text(tester, 'billing.users.notice'),
        allOf(contains('Bo Chen'), contains('Feb 9, 2027')),
      );
    });

    testWidgets('GivenEndedGrant_WhenListed_ThenNoRemoveGrant', (tester) async {
      final ended = UserSummary(
        id: 'u4',
        email: 'di@example.com',
        displayName: 'Di Reis',
        createdAt: DateTime.utc(2026, 12, 3, 12),
        subscription: const UserSubscription(
          plan: PlanId.sync,
          source: SubscriptionSource.grant,
          state: SubscriptionStateKind.ended,
        ),
      );
      await _pump(tester, held: [_bo, ended]);

      expect(find.byKey(const Key('billing.users.u2.remove')), findsOneWidget);
      expect(find.byKey(const Key('billing.users.u4.remove')), findsNothing);
      expect(find.byKey(const Key('billing.users.u4.grant')), findsOneWidget);
    });

    testWidgets('GivenLastUserOfPage_WhenGrantRemovedAndPageEmpties_Then'
        'NoticeShown', (tester) async {
      final repository = await _pump(tester, held: [_bo]);

      await _tap(tester, 'billing.users.u2.remove');
      repository.held = [];
      await _tap(tester, 'billing.users.remove.confirm');

      expect(find.text('There are no users.'), findsOneWidget);
      expect(
        _text(tester, 'billing.users.notice'),
        allOf(contains('Bo Chen'), contains('Feb 9, 2027')),
      );
    });

    testWidgets('GivenList_WhenOfferRefreshed_ThenListAndNoticeStay', (
      tester,
    ) async {
      Completer<void>? hold;
      await _pump(
        tester,
        offerWait: () => hold?.future ?? Future<void>.value(),
      );
      await _tap(tester, 'billing.users.u2.remove');
      await _tap(tester, 'billing.users.remove.confirm');
      expect(find.byKey(const Key('billing.users.notice')), findsOneWidget);

      // A resume, the hourly read or a coded refusal reads the offer again.
      hold = Completer<void>();
      ProviderScope.containerOf(tester.element(find.byType(UsersScreen)))
          .invalidate(offerProvider);
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('billing.users.u1.name')), findsOneWidget);
      expect(find.byKey(const Key('billing.users.notice')), findsOneWidget);

      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('billing.users.notice')), findsOneWidget);
    });

    testWidgets('GivenRemoveDialog_WhenCancelled_ThenNothingIsRemoved', (
      tester,
    ) async {
      final repository = await _pump(tester);

      await _tap(tester, 'billing.users.u2.remove');
      await _tap(tester, 'billing.users.remove.cancel');

      expect(repository.removals, isEmpty);
    });

    testWidgets('GivenLivePaid_WhenGranted_ThenApiRefusalShown', (
      tester,
    ) async {
      final repository = await _pump(tester);
      repository.grantResult = const Failure<void>(
        message: 'The user has a live paid subscription.',
        kind: FailureKind.conflict,
        code: 'paid-subscription-live',
      );

      await _tap(tester, 'billing.users.u3.grant');
      await _tap(tester, 'billing.users.grant.confirm');

      expect(
        _text(tester, 'billing.users.grant.error'),
        'The user has a live paid subscription.',
      );
      expect(
        find.byKey(const Key('billing.users.grant.confirm')),
        findsOneWidget,
      );
    });

    testWidgets('Given a refused grant '
        'When its reason is shown '
        'Then it is an error line: the icon in the error colour, the words '
        'in another', (tester) async {
      final repository = await _pump(tester);
      repository.grantResult = const Failure<void>(
        message: 'The user has a live paid subscription.',
        kind: FailureKind.conflict,
        code: 'paid-subscription-live',
      );

      await _tap(tester, 'billing.users.u3.grant');
      await _tap(tester, 'billing.users.grant.confirm');

      expectErrorLine(
        tester,
        find.byKey(const Key('billing.users.grant.error')),
      );
    });

    testWidgets('Given a refused removal '
        'When its reason is shown '
        'Then it is an error line: the icon in the error colour, the words '
        'in another', (tester) async {
      final repository = await _pump(tester);
      repository.removeResult = const Failure<DateTime?>(
        message: 'The grant has already ended.',
        kind: FailureKind.conflict,
      );

      await _tap(tester, 'billing.users.u2.remove');
      await _tap(tester, 'billing.users.remove.confirm');

      expect(
        _text(tester, 'billing.users.remove.error'),
        'The grant has already ended.',
      );
      expectErrorLine(
        tester,
        find.byKey(const Key('billing.users.remove.error')),
      );
    });

    testWidgets('Given a wide window '
        'When the users are listed '
        "Then each row's name starts on the page's keyline, as the title "
        'does', (tester) async {
      await _pump(tester);

      final name = find.byKey(const Key('billing.users.u1.name'));
      expect(tester.getTopLeft(name).dx, pageInsetAt(tester, name));
    });

    testWidgets('Given a row with both its buttons on a phone '
        'When the users are listed '
        'Then the buttons go under the text at the row\'s end, the text '
        'keeps the row\'s width, and a wider window puts them back beside it '
        'in the same widgets', (tester) async {
      await _pump(tester, held: [_bo]);
      final grant = find.byKey(const Key('billing.users.u2.grant'));
      final remove = find.byKey(const Key('billing.users.u2.remove'));
      final email = find.byKey(const Key('billing.users.u2.email'));
      final wide = tester.element(grant);
      // Beside the text on a wide window.
      expect(
        tester.getTopLeft(grant).dy,
        lessThan(tester.getBottomLeft(email).dy),
      );

      // A phone's window class; 420 wide, because the test's square glyphs
      // overflow the pager's own row at 360.
      tester.view.physicalSize = const Size(420, 3000);
      await tester.pumpAndSettle();

      expect(tester.element(grant), same(wide), reason: 'one tree');
      final subscription = find.byKey(
        const Key('billing.users.u2.subscription'),
      );
      expect(
        tester.getTopLeft(grant).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(subscription).dy),
      );
      expect(tester.getTopRight(remove).dx, 420 - pageInsetAt(tester, remove));
      final name = find.byKey(const Key('billing.users.u2.name'));
      expect(tester.getSize(name).width, greaterThan(200));
    });

    testWidgets('Given no users on the page '
        'When the screen says so '
        "Then it is Bifrost's empty state", (tester) async {
      await _pump(tester, held: []);

      expect(
        find.ancestor(
          of: find.text('There are no users.'),
          matching: find.byType(BifrostEmptyState),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given the users cannot be read '
        'When the screen says so '
        "Then it is Bifrost's error state, holding the reason and the keyed "
        'retry', (tester) async {
      final repository = _Repository()..unreadable = 'Offline.';
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            billingRepositoryProvider.overrideWithValue(repository),
            offerProvider.overrideWith((ref) async => _offer),
            sessionProvider.overrideWith(_Admin.new),
            clockProvider.overrideWithValue(() => _now),
            platformLocalesProvider.overrideWithValue([
              const Locale('en', 'US'),
            ]),
          ],
          child: const MaterialApp(home: UsersScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final state = find.byType(BifrostErrorState);
      expect(
        find.descendant(of: state, matching: find.text('Offline.')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: state,
          matching: find.byKey(const Key('billing.users.retry')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Given payments are off '
        'When the screen says there is nothing '
        "Then it is Bifrost's empty state", (tester) async {
      await _pump(tester, paymentsOn: false);

      expect(
        find.ancestor(
          of: find.text('Nothing to show here.'),
          matching: find.byType(BifrostEmptyState),
        ),
        findsOneWidget,
      );
    });

    testWidgets('GivenPaymentsOff_WhenShown_ThenNothingAndNoApiCall', (
      tester,
    ) async {
      final repository = await _pump(tester, paymentsOn: false);

      expect(find.text('Nothing to show here.'), findsOneWidget);
      expect(find.byKey(const Key('billing.users.u1.name')), findsNothing);
      expect(repository.reads, 0);
    });
  });

  group('Administrator navigation (FR-BL-18, AF-03)', () {
    test('GivenPaymentsOn_WhenAdministratorDestinations_ThenUsersListed', () {
      final labels = destinationsFor(
        Role.instanceAdministrator,
        paymentsEnabled: true,
      ).map((d) => d.label);

      expect(labels, contains('Users'));
    });

    test('GivenPaymentsOff_WhenAdministratorDestinations_ThenNoUsers', () {
      final labels = destinationsFor(Role.instanceAdministrator)
          .map((d) => d.label);

      expect(labels, isNot(contains('Users')));
    });

    testWidgets('GivenPaymentsOff_WhenAdminShellShown_ThenNoUsersDestination', (
      tester,
    ) async {
      Future<void> pump({required bool paymentsOn}) async {
        tester.view.physicalSize = const Size(1200, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              offerProvider.overrideWith((ref) => paymentsOn ? _offer : null),
              sessionProvider.overrideWith(_Admin.new),
            ],
            child: const MaterialApp(
              home: NavigationShell(location: '/admin', child: SizedBox()),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(paymentsOn: false);
      expect(find.text('Users'), findsNothing);

      await pump(paymentsOn: true);
      expect(find.text('Users'), findsOneWidget);
    });
  });
}
