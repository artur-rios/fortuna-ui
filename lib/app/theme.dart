/// Fortuna's themes, light and dark: Bifrost's, in Fortuna's accent.
///
/// Both are given rather than only one: `NFR-16` requires the application to
/// render legibly under either. The design system builds each from its own
/// tokens, so neither is derived from the other; it returns the same instance
/// for the same accent, so building them on every call is free.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:material_ui/material_ui.dart';

abstract final class FortunaTheme {
  static ThemeData light() =>
      BifrostTheme.light(accent: BifrostAccents.fortuna);

  static ThemeData dark() => BifrostTheme.dark(accent: BifrostAccents.fortuna);
}
