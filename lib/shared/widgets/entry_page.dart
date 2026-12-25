/// The frame of the screens shown before, or outside, the signed-in
/// application: setup, the sign-ins, sign-up, the recovery pages, Moneta's
/// return pages and the not-found screen.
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
