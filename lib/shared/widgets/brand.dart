/// Fortuna's brand: its mark and its name, at the top of the sidebar and
/// above the signed-out screens.
library;

import 'package:bifrost_ui/bifrost_ui.dart';
import 'package:material_ui/material_ui.dart';

/// Fortuna's mark, once its images are in the application.
///
/// They are rendered from Bifrost's logo set and declared under `assets/brand/`
/// (`mark.png`, with its 2.0x and 3.0x variants); until then there is no mark,
/// and the brand is the name alone. Then this becomes
/// `AssetImage('assets/brand/mark.png')`.
const ImageProvider? fortunaMark = null;

/// The largest text scale the name is drawn at: the one the sidebar's own
/// labels are clamped at.
const double _nameMaxScale = 1.3;

/// The mark, then the name.
class FortunaBrand extends StatelessWidget {
  const FortunaBrand({this.mark = fortunaMark, super.key});

  /// The mark's image; null draws the name alone.
  final ImageProvider? mark;

  @override
  Widget build(BuildContext context) {
    final mark = this.mark;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mark != null) ...[
          Image(
            key: const Key('brand.mark'),
            image: mark,
            width: BifrostSpace.s32,
            height: BifrostSpace.s32,
            // The name says it.
            excludeFromSemantics: true,
          ),
          const SizedBox(width: BifrostSpace.s12),
        ],
        // The name is part of the logo: it grows with the text up to the
        // factor the sidebar's labels stop at, and ends in an ellipsis rather
        // than overflowing beyond it.
        Flexible(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: _nameMaxScale,
            child: Text(
              'Fortuna',
              key: const Key('brand.name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      ],
    );
  }
}
