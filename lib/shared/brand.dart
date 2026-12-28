import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';

class DayoraWordmark extends StatelessWidget {
  const DayoraWordmark({super.key, this.width = 140, this.inverse = false});

  final double width;
  final bool inverse;
  static const asset = 'android/app/src/main/res/drawable-nodpi/dayora_v4.png';

  static Widget _part(Color color, bool sun) => ClipRect(
    child: Align(
      alignment: sun ? Alignment.topLeft : Alignment.topRight,
      widthFactor: sun ? .24 : .76,
      child: Image.asset(
        asset,
        width: 1600,
        height: 441,
        fit: BoxFit.fill,
        color: color,
        excludeFromSemantics: true,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: 'Dayora',
      image: true,
      child: SizedBox(
        width: width,
        child: AspectRatio(
          aspectRatio: 1600 / 441,
          child: FittedBox(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _part(inverse ? Colors.white : palette.brand, true),
                _part(inverse ? Colors.white : palette.ink, false),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
