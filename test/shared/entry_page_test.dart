/// The frame of the signed-out screens: Fortuna's brand above one centred
/// card, edge to edge on a phone.
library;

import 'dart:math' show max, min;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/app/theme.dart';
import 'package:fortuna_ui/core/session/session.dart';
import 'package:fortuna_ui/shared/widgets/brand.dart';
import 'package:fortuna_ui/shared/widgets/entry_page.dart';
import 'package:material_ui/material_ui.dart';

import '../app/router_test.dart' show pumpApp;

void _useWindow(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pumpFrame(WidgetTester tester, Size size, EntryPage page) {
  _useWindow(tester, size);
  return tester.pumpWidget(
    MaterialApp(
      theme: FortunaTheme.light(),
      home: Scaffold(body: page),
    ),
  );
}

final _email = find.byKey(const Key('signIn.email'));

void main() {
  testWidgets('Given the sign-in in a desktop window '
      'When it is drawn '
      'Then its first field has the same room to its left and to its right, '
      'on a card no wider than a form', (tester) async {
    _useWindow(tester, const Size(1440, 900));
    await pumpApp(tester, at: Routes.signIn);

    final field = tester.getRect(_email);
    final card = tester.getRect(
      find.ancestor(of: _email, matching: find.byType(BifrostPanel)),
    );

    expect(field.left, closeTo(1440 - field.right, 0.01));
    expect(card.width, lessThanOrEqualTo(BifrostSizes.formMax));
    expect(field.left - card.left, BifrostSizes.pageInsetExpanded);
    expect(
      tester.widget<BifrostPanel>(find.byType(BifrostPanel)).floating,
      isTrue,
    );
  });

  testWidgets('Given the sign-in in a phone-wide window '
      'When it is drawn '
      'Then its card runs edge to edge and its fields keep the page inset', (
    tester,
  ) async {
    _useWindow(tester, const Size(360, 760));
    await pumpApp(tester, at: Routes.signIn);

    final field = tester.getRect(_email);
    final card = tester.getRect(
      find.ancestor(of: _email, matching: find.byType(BifrostPanel)),
    );

    expect(card.left, 0);
    expect(card.right, 360);
    expect(
      tester.widget<BifrostPanel>(find.byType(BifrostPanel)).floating,
      isFalse,
    );
    expect(field.left, BifrostSizes.pageInsetCompact);
    expect(field.right, 360 - BifrostSizes.pageInsetCompact);
  });

  testWidgets('Given a page with a title '
      'When it is drawn '
      'Then the brand stands above the card and the title is a heading for '
      'screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpFrame(
      tester,
      const Size(1440, 900),
      const EntryPage(title: Text('Sign in'), child: Text('The form')),
    );

    expect(
      tester.getSemantics(find.text('Sign in')),
      isSemantics(label: 'Sign in', isHeader: true),
    );
    // The brand is the mark and the name: the two together are centred.
    final brand = tester.getRect(find.byType(FortunaBrand));
    final card = tester.getRect(find.byType(BifrostPanel));
    expect(brand.bottom, lessThanOrEqualTo(card.top));
    expect(brand.center.dx, closeTo(card.center.dx, 0.01));
    semantics.dispose();
  });

  testWidgets('Given the sign-in in a phone-wide and in a desktop window '
      'When it is drawn '
      "Then the brand above the card draws Fortuna's mark at 32 px before "
      'the name', (tester) async {
    for (final size in const [Size(360, 760), Size(1440, 900)]) {
      _useWindow(tester, size);
      await pumpApp(tester, at: Routes.signIn);

      final mark = find.descendant(
        of: find.byType(FortunaBrand),
        matching: find.byKey(const Key('brand.mark')),
      );
      final at = '${size.width.round()}';
      expect(mark, findsOneWidget, reason: at);
      expect(tester.widget<Image>(mark).image, fortunaMark, reason: at);
      expect(
        tester.getSize(mark),
        const Size.square(BifrostSpace.s32),
        reason: at,
      );
      expect(
        tester.getRect(mark).right,
        lessThan(tester.getRect(find.byKey(const Key('brand.name'))).left),
        reason: at,
      );
      expect(
        tester.getRect(mark).bottom,
        lessThanOrEqualTo(tester.getRect(_email).top),
        reason: at,
      );
    }
  });

  testWidgets('Given a window that crosses from a phone to a desktop '
      'When the frame is drawn again '
      'Then what was typed in it is kept', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pumpFrame(
      tester,
      const Size(360, 760),
      EntryPage(child: TextField(controller: controller)),
    );
    final state = tester.state(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'ana@example.com');

    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();

    expect(tester.state(find.byType(TextField)), same(state));
    expect(find.text('ana@example.com'), findsOneWidget);
  });

  group('The bar over the frame', () {
    const owner = SignedIn(
      role: Role.accountOwner,
      mode: AppMode.connected,
      subjectReference: 'owner',
    );

    /// The not-found screen, the frame under a bar of the screen's own, in
    /// the whole application [width] wide, in [brightness].
    Future<void> openNotFound(
      WidgetTester tester,
      double width,
      Brightness brightness,
    ) async {
      _useWindow(tester, Size(width, 900));
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await pumpApp(
        tester,
        session: owner,
        at: '/reports/2026/annual-summary',
        wholeApp: true,
      );
    }

    final bar = find.byType(AppBar);

    Color paintedBehind(WidgetTester tester) => tester
        .widget<Material>(
          find.descendant(of: bar, matching: find.byType(Material)).first,
        )
        .color!;

    Color titleColour(WidgetTester tester) => tester
        .renderObject<RenderParagraph>(
          find.descendant(of: bar, matching: find.text('Not found')),
        )
        .text
        .style!
        .color!;

    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
    }

    for (final brightness in Brightness.values) {
      testWidgets('Given a desktop window in the ${brightness.name} theme '
          'When a screen with a bar of its own is framed '
          "Then the bar is painted the frame's ground, flat, its title "
          'readable on it and the status bar icons drawn for it', (
        tester,
      ) async {
        await openNotFound(tester, 1440, brightness);
        final colors = BifrostColors.of(tester.element(find.byType(EntryPage)));

        expect(paintedBehind(tester), colors.ground);
        expect(
          contrast(titleColour(tester), colors.ground),
          greaterThanOrEqualTo(4.5),
        );
        final appBar = tester.widget<AppBar>(bar);
        expect(appBar.elevation, 0);
        expect(appBar.scrolledUnderElevation, 0);
        final overlay = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find
              .descendant(
                of: bar,
                matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
              )
              .first,
        );
        expect(
          overlay.value.statusBarIconBrightness,
          brightness == Brightness.light ? Brightness.dark : Brightness.light,
        );
      });

      testWidgets('Given a desktop window in the ${brightness.name} theme '
          'When a screen with a bar of its own is framed '
          "Then the colour the bar paints, with any tint its elevation adds, "
          "is the frame's ground", (tester) async {
        await openNotFound(tester, 1440, brightness);
        final colors = BifrostColors.of(tester.element(find.byType(EntryPage)));
        final material = tester.widget<Material>(
          find.descendant(of: bar, matching: find.byType(Material)).first,
        );

        expect(material.elevation, 0);
        expect(
          ElevationOverlay.applySurfaceTint(
            material.color!,
            material.surfaceTintColor,
            material.elevation,
          ),
          colors.ground,
        );
      });
    }

    testWidgets('Given a phone-wide window '
        'When a screen with a bar of its own is framed '
        "Then the bar is the screen's own colour, as the frame runs edge to "
        'edge', (tester) async {
      await openNotFound(tester, 360, Brightness.light);
      final colors = BifrostColors.of(tester.element(find.byType(EntryPage)));

      expect(paintedBehind(tester), colors.background);
      expect(
        tester
            .widget<ColoredBox>(
              find
                  .descendant(
                    of: find.byType(EntryPage),
                    matching: find.byType(ColoredBox),
                  )
                  .first,
            )
            .color,
        colors.background,
      );
    });
  });

  testWidgets('Given a phone-wide window '
      'When the not-found screen wraps its heading '
      'Then each line of the heading is centred, as the rest of its column '
      'is', (tester) async {
    _useWindow(tester, const Size(360, 760));
    await pumpApp(
      tester,
      session: const SignedIn(
        role: Role.accountOwner,
        mode: AppMode.connected,
        subjectReference: 'owner',
      ),
      at: '/reports/2026/annual-summary',
      wholeApp: true,
    );

    final heading = tester.renderObject<RenderParagraph>(
      find.textContaining('No screen at'),
    );
    final text = heading.text.toPlainText();
    final lines = <double, Rect>{};
    for (final box in heading.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    )) {
      final rect = box.toRect();
      lines.update(
        rect.top,
        (line) => line.expandToInclude(rect),
        ifAbsent: () => rect,
      );
    }

    expect(lines.length, greaterThan(1), reason: 'the heading wraps');
    for (final line in lines.values) {
      expect(
        line.left,
        moreOrLessEquals(heading.size.width - line.right, epsilon: 1),
        reason: '$line in a heading ${heading.size.width} wide',
      );
    }
  });
}
