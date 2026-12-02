import 'package:flutter_test/flutter_test.dart';
import 'package:fortuna_ui/app/entry_location.dart';
import 'package:fortuna_ui/app/routes.dart';

void main() {
  group('The address the application was opened at', () {
    test('Given an emailed link '
        'When it is taken '
        'Then it is the link, path and query alike', () {
      final entry = EntryLocation.opened('/verify-email?token=abc');

      expect(entry.take(), '/verify-email?token=abc');
    });

    test('Given an address with no path '
        'When it is taken '
        'Then its path is home', () {
      expect(EntryLocation.opened('').take(), Routes.home);
      expect(
        EntryLocation.opened('?code=ABCD-1234').take(),
        '/?code=ABCD-1234',
      );
    });

    test('Given the address already taken '
        'When it is taken again '
        'Then it is home: a link\'s token or code is handed over once and '
        'not kept', () {
      final entry = EntryLocation.opened('/sign-up?code=ABCD-1234');

      entry.take();

      expect(entry.take(), Routes.home);
    });
  });
}
