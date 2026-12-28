// Expectations about how a screen draws something, shared by the screens'
// own tests: an error line, a row on the page's keyline.
//
// Not a `_test.dart` file: the test bundles do not run it as a suite.
import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// [words] are an error line: the error's icon in its colour beside them,
/// and the words themselves drawn in another colour, so that the error does
/// not rest on colour alone.
void expectErrorLine(WidgetTester tester, Finder words) {
  final line = find.ancestor(of: words, matching: find.byType(Row)).first;
  final icon = tester.widget<Icon>(
    find.descendant(of: line, matching: find.byType(Icon)).first,
  );
  final colors = BifrostColors.of(tester.element(words));

  expect(icon.icon, Icons.error_outline);
  expect(icon.color, colors.error);
  expect(_drawnColour(tester, words), isNot(colors.error));
}

/// [words] are drawn in the text colour.
void expectInTextColour(WidgetTester tester, Finder words) => expect(
  _drawnColour(tester, words),
  BifrostColors.of(tester.element(words)).text,
);

Color? _drawnColour(WidgetTester tester, Finder words) => tester
    .renderObject<RenderParagraph>(
      find.descendant(of: words, matching: find.byType(RichText)).first,
    )
    .text
    .style
    ?.color;

/// The page's inset where [inside] is drawn: where its content's keyline is,
/// for a screen pumped at the window's left edge.
double pageInsetAt(WidgetTester tester, Finder inside) =>
    tester.element(inside).bifrostPageInset;
