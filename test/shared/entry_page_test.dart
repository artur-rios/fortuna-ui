/// The frame of the signed-out screens: Fortuna's brand above one centred
/// card, edge to edge on a phone.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/routes.dart';
import 'package:fortuna_ui/app/theme.dart';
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
    final brand = tester.getRect(find.text('Fortuna'));
    final card = tester.getRect(find.byType(BifrostPanel));
    expect(brand.bottom, lessThanOrEqualTo(card.top));
    expect(brand.center.dx, closeTo(card.center.dx, 0.01));
    semantics.dispose();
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
}
