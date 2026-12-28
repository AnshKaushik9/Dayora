import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';

/// One attached picture at the width of its parent.
class NotePicture extends StatelessWidget {
  const NotePicture(
    this.file, {
    this.more = 0,
    this.maxHeight = 320,
    super.key,
  });
  final File file;

  /// Further pictures of the same note, shown as a small count.
  final int more;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget blank([Widget? child]) => Container(
      height: 120,
      color: p.inset,
      alignment: Alignment.center,
      child: child,
    );
    return Stack(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: LayoutBuilder(
            builder: (context, box) => Image.file(
              file,
              width: box.maxWidth,
              fit: BoxFit.cover,
              // Decoded at the size it is shown, not at camera size.
              cacheWidth:
                  (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                      .ceil()
                      .clamp(1, 4096),
              semanticLabel: more > 0
                  ? 'Attached pictures, ${more + 1}'
                  : 'Attached picture',
              frameBuilder: (_, child, frame, now) =>
                  frame == null && !now ? blank() : child,
              errorBuilder: (_, _, _) => blank(
                Icon(Icons.broken_image_outlined, color: p.body, size: 24),
              ),
            ),
          ),
        ),
        if (more > 0)
          Positioned(
            right: 8,
            bottom: 8,
            child: ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .65),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    '+$more',
                    style: Theme.of(context).textTheme.labelMedium!
                        .copyWith(color: Colors.white, letterSpacing: 0),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Shows one picture on the whole screen. It can be zoomed.
Future<void> openPicture(
  BuildContext context,
  File file,
) => Navigator.of(context, rootNavigator: true).push(
  PageRouteBuilder<void>(
    fullscreenDialog: true,
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (context, _, _) => Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            maxScale: 5,
            child: Image.file(
              file,
              fit: BoxFit.contain,
              cacheWidth: 2560,
              semanticLabel: 'Attached picture',
              errorBuilder: (_, _, _) => const Center(
                child: Icon(Icons.broken_image_outlined, color: Colors.white70),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: IconButton(
                tooltip: 'Close picture',
                onPressed: () => Navigator.pop(context),
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);
