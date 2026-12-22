import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/features/billing/ui/return_page.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(WidgetTester tester, BillingReturnKind kind) =>
    tester.pumpWidget(MaterialApp(home: BillingReturnPage(kind)));

void main() {
  const texts = {
    BillingReturnKind.subscribed:
        'Payment received. Go back to Fortuna to continue.',
    BillingReturnKind.checkoutClosed:
        'The checkout was closed. Nothing was charged.',
    BillingReturnKind.done: 'You can go back to Fortuna now.',
  };

  for (final entry in texts.entries) {
    testWidgets('Given ${entry.key.name} '
        'When the return page is shown '
        'Then it says its text and offers no button', (tester) async {
      await _pump(tester, entry.key);

      expect(find.text(entry.value), findsOneWidget);
      expect(find.byType(ButtonStyleButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(InkWell), findsNothing);
    });
  }
}
