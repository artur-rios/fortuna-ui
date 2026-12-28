/// Where a band across the top of the window, above the shell, starts its
/// content.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:material_ui/material_ui.dart';

/// The start of a band's content: on a phone the page's inset, as the
/// screen's title below it; from the wide layout up the shell's own outer
/// padding ([BifrostSizes.panelGap]), where its floating panels start, so
/// that the band lines up with the sidebar under it rather than with
/// nothing.
double bandInset(BuildContext context) =>
    context.bifrostWindowClass == BifrostWindowClass.compact
    ? context.bifrostPageInset
    : BifrostSizes.panelGap;
