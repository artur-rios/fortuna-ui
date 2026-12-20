/// An [ExternalPageOpener] that opens nothing and remembers what it was
/// asked, standing in for the browser in a test.
library;

import 'package:fortuna_ui/core/navigation/external_page_opener.dart';

class FakeExternalPageOpener implements ExternalPageOpener {
  /// Every address opened, in order.
  final List<Uri> opened = [];

  /// How many pending pages were abandoned.
  int abandoned = 0;

  /// How many times [begin] was called.
  int begun = 0;

  /// What [PendingExternalPage.open] answers.
  bool accepts = true;

  @override
  PendingExternalPage begin() {
    begun++;
    return _FakePending(this);
  }
}

class _FakePending implements PendingExternalPage {
  _FakePending(this._owner);

  final FakeExternalPageOpener _owner;

  @override
  Future<bool> open(Uri address) async {
    if (!isAllowedExternalAddress(address) || !_owner.accepts) return false;
    _owner.opened.add(address);
    return true;
  }

  @override
  void abandon() => _owner.abandoned++;
}
