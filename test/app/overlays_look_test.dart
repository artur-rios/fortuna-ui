/// The bands the app draws across the top of the window, over every screen:
/// the backup reminder, the subscription's notice, the core's problem, the
/// copy's status line, and a data move's two bands (an unknown move up, and
/// a move's outcome once back in local mode). Each is drawn at a phone's
/// width and a desktop's, in both themes, and looked at for what it must
/// keep: words and action labels that read on its ground, content that
/// starts where the shell's does, a phone's bottom bar left free, and its
/// action wired as before. The first four are drawn in the real app; the
/// move's bands over a rig of the move, as the move's own tests draw them.
library;

import 'dart:math' show max, min;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/router.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/bindings/core_dispatcher.dart';
import 'package:fortuna_ui/core/network/api_client.dart';
import 'package:fortuna_ui/core/result/result.dart';
import 'package:fortuna_ui/features/billing/data/data_import_repository.dart';
import 'package:fortuna_ui/features/billing/state/subscription_watch.dart';
import 'package:fortuna_ui/features/billing/ui/data_move_screens.dart';
import 'package:fortuna_ui/features/data_safety/state/backup_reminder_state.dart';
import 'package:fortuna_ui/features/local_copy/state/sync_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../features/billing/support/data_move_rig.dart';
import '../support/app_fixtures.dart';

const _phone = Size(360, 760);
const _desktop = Size(1440, 900);

/// A band: what puts it up, the key of its words, and its action.
class _Band {
  const _Band(
    this.name, {
    required this.words,
    this.overrides = const <Override>[],
    this.after,
    this.action,
    this.acted,
    this.drawn,
  });

  final String name;

  /// The key of the band's words.
  final String words;
  final List<Override> overrides;

  /// Puts the band up once the app is drawn, for a band that state shows.
  final void Function(ProviderContainer container)? after;

  /// The key of the band's action, when the band has one to look at.
  final String? action;

  /// Checks what the action did once tapped.
  final void Function(WidgetTester tester, ProviderContainer container)? acted;

  /// Draws the band outside the app, for a band whose state the fixtures
  /// cannot reach; such a band has no shell, and so no bottom bar, under it.
  final Future<ProviderContainer> Function(WidgetTester tester)? drawn;
}

/// [home] over [rig], in Fortuna's theme.
Future<ProviderContainer> _pumpMove(
  WidgetTester tester,
  DataMoveRig rig,
  Widget home,
) async {
  addTearDown(rig.container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: rig.container,
      child: MaterialApp(
        theme: FortunaTheme.light(),
        darkTheme: FortunaTheme.dark(),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return rig.container;
}

const _screens = Scaffold(body: Text('screens'));

final _bands = <_Band>[
  _Band(
    'backup reminder',
    words: 'backup.reminder',
    overrides: <Override>[
      backupReminderProvider.overrideWith(DueBackupReminder.new),
    ],
    action: 'backup.save',
    acted: (tester, container) => expect(
      container
          .read(routerProvider)
          .routerDelegate
          .currentConfiguration
          .uri
          .path,
      Routes.privacy,
    ),
  ),
  _Band(
    "subscription's notice",
    words: 'billing.notice.overdue',
    overrides: <Override>[
      subscriptionWatchProvider.overrideWith(
        (ref) async => const SubscriptionWatch(
          SubscriptionNoticeKind.suspended,
          null,
          'owner',
        ),
      ),
    ],
  ),
  _Band(
    "core's problem",
    words: 'core.openElsewhere',
    overrides: <Override>[
      coreProblemProvider.overrideWith(
        (ref) => Stream.value(CoreUnavailableKind.openElsewhere),
      ),
    ],
  ),
  _Band(
    "copy's status line",
    words: 'localCopy.statusText',
    after: (container) => container
        .read(freshCopyFailureProvider.notifier)
        .show('The fresh copy could not be made.', subject: 'owner'),
    action: 'localCopy.freshCopyFailure.dismiss',
    acted: (tester, container) =>
        expect(find.byKey(const Key('localCopy.statusLine')), findsNothing),
  ),
  _Band(
    "move up's unknown end",
    words: 'billing.move.pendingNotice',
    drawn: (tester) async {
      final rig = DataMoveRig();
      final container = await _pumpMove(
        tester,
        rig,
        const LocalDataGate(child: _screens),
      );
      rig.serverImports.result = importOutcomeUnknown(
        'No answer.',
        jobId: 'job-1',
      );
      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
      await tester.pumpAndSettle();
      return container;
    },
  ),
  _Band(
    "move's outcome",
    words: 'billing.move.outcomeNotice',
    drawn: (tester) async {
      final rig = DataMoveRig();
      final container = await _pumpMove(
        tester,
        rig,
        const DataMoveOutcomeNotice(child: _screens),
      );
      rig.serverImports.result = const Failure(
        message: 'The archive needs more storage than your plan has.',
        kind: FailureKind.tooLarge,
      );
      await rig.controller.moveUp(name: 'Ana', password: 'correct horse');
      await tester.pumpAndSettle();
      return container;
    },
    action: 'billing.move.outcomeDismiss',
    acted: (tester, container) => expect(
      find.byKey(const Key('billing.move.outcomeNotice')),
      findsNothing,
    ),
  ),
];

double _contrast(Color a, Color b) {
  final (l1, l2) = (a.computeLuminance(), b.computeLuminance());
  return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05);
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _Band band,
  Size window,
  Brightness brightness,
) async {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  if (band.drawn case final drawn?) {
    tester.view
      ..physicalSize = window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return drawn(tester);
  }
  final container = fixtureContainer(
    repositories: fixtureRepositories(),
    overrides: band.overrides,
  );
  addTearDown(container.dispose);
  await pumpFixtureApp(
    tester,
    container,
    // A screen of short rows, which the test's wide glyphs fit at 360.
    at: Routes.settings,
    session: owner,
    size: window,
  );
  if (band.after case final after?) {
    after(container);
    await tester.pumpAndSettle();
  }
  return container;
}

void main() {
  for (final band in _bands) {
    for (final brightness in Brightness.values) {
      for (final window in [_phone, _desktop]) {
        final size = '${window.width.round()} by ${window.height.round()}';
        testWidgets('Given the ${band.name} in the ${brightness.name} theme '
            'When it is drawn in a $size window '
            'Then its words read on its ground, its content starts where the '
            "shell's does, and a phone's bottom bar stays free", (
          tester,
        ) async {
          await _pump(tester, band, window, brightness);

          final words = find.byKey(Key(band.words));
          expect(words, findsOneWidget);
          final ground = find
              .ancestor(of: words, matching: find.byType(Material))
              .first;
          final fill = tester.widget<Material>(ground).color!;
          final colour = tester.widget<Text>(words).style!.color!;
          expect(_contrast(colour, fill), greaterThanOrEqualTo(4.5));

          // And each action's label, in the colour its button gives it.
          final labels = find.descendant(
            of: find.descendant(
              of: ground,
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
            matching: find.byType(Text),
          );
          expect(labels, findsWidgets, reason: 'every band has an action');
          for (final label in labels.evaluate()) {
            final text = (label.widget as Text).data;
            final colour = DefaultTextStyle.of(label).style.color!;
            expect(
              _contrast(colour, fill),
              greaterThanOrEqualTo(4.5),
              reason: 'the label "$text"',
            );
          }

          // The band's first glyph: from the wide layout up where the
          // shell's panels start, on a phone where the title does.
          final icon = find
              .descendant(of: ground, matching: find.byType(Icon))
              .first;
          expect(
            tester.getTopLeft(icon).dx,
            window == _desktop
                ? BifrostSizes.panelGap
                : BifrostSizes.pageInsetCompact,
          );
          // The band runs the window's width.
          expect(tester.getSize(ground).width, window.width);

          if (window == _phone && band.drawn == null) {
            final destinations = find.byType(NavigationDestination);
            expect(destinations, findsWidgets);
            final band = tester.getRect(ground);
            for (final element in destinations.evaluate()) {
              final destination = find.byElementPredicate((e) => e == element);
              expect(band.overlaps(tester.getRect(destination)), isFalse);
              expect(destination.hitTestable(), findsOneWidget);
            }
          }
        });
      }
    }

    if (band.action case final action?) {
      testWidgets('Given the ${band.name} '
          'When its action is tapped '
          'Then it does what it did before the restyle', (tester) async {
        final container = await _pump(tester, band, _phone, Brightness.light);

        await tester.tap(find.byKey(Key(action)));
        await tester.pumpAndSettle();

        band.acted!(tester, container);
      });
    }
  }

  testWidgets("Given the subscription's notice of an overdue payment "
      'When it is drawn '
      'Then its Pay now keeps its key and its handler', (tester) async {
    await _pump(tester, _bands[1], _phone, Brightness.light);

    final payNow = find.byKey(const Key('billing.notice.payNow'));
    expect(payNow.hitTestable(), findsOneWidget);
    expect(tester.widget<TextButton>(payNow).onPressed, isNotNull);
  });

  testWidgets("Given the core's problem "
      'When Try again is tapped '
      'Then the band goes until the core reports again', (tester) async {
    await _pump(tester, _bands[2], _phone, Brightness.light);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('core.openElsewhere')), findsNothing);
  });
}
