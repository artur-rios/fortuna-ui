/// A [DocumentNavigator] that loads nothing and remembers what it was asked
/// to load, standing in for the browser's in a test (#157).
library;

import 'package:fortuna_ui/core/navigation/document_navigator.dart';

class FakeDocumentNavigator implements DocumentNavigator {
  /// Every location a new document was asked for, in order.
  final List<String> loaded = [];

  @override
  void replace(String location) => loaded.add(location);
}
