/// The frame of the screens shown before, or outside, the signed-in
/// application: setup, the sign-ins, sign-up, the recovery pages, Moneta's
/// return pages and the not-found screen, and the bar of those that have one.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

/// Fortuna's brand above one centred card that holds [child], at most
/// [BifrostSizes.formMax] wide, on the ground the signed-in shell floats its
/// panels on. On a phone the card runs edge to edge on the page.
///
/// The body of a screen's own `Scaffold`: an app bar, where the screen has
/// one, stays the screen's.
class EntryPage extends StatelessWidget {
  const EntryPage({required this.child, this.title, super.key});

  final Widget child;

  /// The page's heading, at the top of the card, announced as a heading. A
  /// `Text` without a style of its own takes the heading's.
  final Widget? title;

  @override
  Widget build(BuildContext context) {
    final compact = context.bifrostWindowClass == BifrostWindowClass.compact;
    final inset = context.bifrostPageInset;
    final colors = BifrostColors.of(context);
    final title = this.title;

    // The same widgets in every window, so that a form keeps what was typed
    // in it when the window crosses from a phone's width to a desktop's.
    return ColoredBox(
      color: compact ? colors.background : colors.ground,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : inset,
              vertical: inset,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: BifrostSizes.formMax),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Center(child: FortunaBrand()),
                  const SizedBox(height: BifrostSpace.s24),
                  BifrostPanel(
                    floating: !compact,
                    child: Padding(
                      padding: EdgeInsets.all(inset),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (title != null) ...[
                            Semantics(
                              header: true,
                              child: DefaultTextStyle.merge(
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall,
                                textAlign: TextAlign.center,
                                child: title,
                              ),
                            ),
                            const SizedBox(height: BifrostSpace.s8),
                          ],
                          child,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The app bar of a screen framed by [EntryPage], with [title], and
/// [leading], [actions] and [automaticallyImplyLeading] as an [AppBar] takes
/// them.
///
/// Where the frame floats its card on the ground, the bar is painted that
/// ground and stays flat when the page scrolls under it, so the page reads
/// as one ground with the back button and the title above the card; the
/// status bar's icons follow, as the [AppBar] draws them for its colour. In a
/// compact window, where the frame runs edge to edge, it is the theme's bar.
AppBar entryPageBar(
  BuildContext context, {
  required Widget title,
  Widget? leading,
  List<Widget>? actions,
  bool automaticallyImplyLeading = true,
}) {
  if (context.bifrostWindowClass == BifrostWindowClass.compact) {
    return AppBar(
      title: title,
      leading: leading,
      actions: actions,
      automaticallyImplyLeading: automaticallyImplyLeading,
    );
  }

  final ground = BifrostColors.of(context).ground;
  return AppBar(
    title: title,
    leading: leading,
    actions: actions,
    automaticallyImplyLeading: automaticallyImplyLeading,
    backgroundColor: ground,
    surfaceTintColor: ground,
    elevation: 0,
    scrolledUnderElevation: 0,
  );
}
