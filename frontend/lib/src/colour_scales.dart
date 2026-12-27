// Colour scales for the heat-map panels.
//
// * [sequentialScale]: cividis (Nunez, Anderton & Renslow, PLoS ONE 2018,
//   13:e0199239), readable with colour-vision deficiency. Sampled from
//   Matplotlib, which releases the colour data under CC0.
// * [divergingScale]: RdYlBu by Cynthia Brewer (ColorBrewer 2.0, Apache-2.0),
//   reversed so that blue is below and red above the reference.

import 'dart:ui' show Color;

const List<int> _cividisStops = [
  0x00224e, 0x00285b, 0x002e6a, 0x053371, 0x1a386f, 0x273e6e, 0x32436d, 0x3b496c,
  0x434e6c, 0x4b546c, 0x535a6d, 0x5a5f6e, 0x61656f, 0x686a71, 0x6f7073, 0x767676,
  0x7d7c78, 0x848279, 0x8c8878, 0x938e78, 0x9b9476, 0xa39a74, 0xaba072, 0xb4a76f,
  0xbcae6c, 0xc4b468, 0xcdbb63, 0xd5c25e, 0xdec958, 0xe7d150, 0xf0d846, 0xf9e03a,
  0xfee838,
];

const List<int> _blueYellowRedStops = [
  0x313695, 0x36479e, 0x3d5ba7, 0x436fb1, 0x4f81ba, 0x5e93c3, 0x6da4cc, 0x7db4d5,
  0x8ec2dc, 0x9fd0e4, 0xb0dcea, 0xc1e4ef, 0xd1ecf4, 0xe1f3f6, 0xebf7e4, 0xf5fbd2,
  0xfeffc0, 0xfff6b1, 0xfeeca2, 0xfee294, 0xfed485, 0xfdc576, 0xfdb567, 0xfba35c,
  0xf98e52, 0xf67a49, 0xf16640, 0xe75337, 0xde402e, 0xd42d27, 0xc41e27, 0xb50f26,
  0xa50026,
];

/// A colour scale with a 256-step lookup table.
class ColourScale {
  ColourScale._(List<int> stops)
      : table = List.unmodifiable([
          for (var step = 0; step < 256; step++) _between(stops, step / 255),
        ]);

  final List<Color> table;

  /// Colour at [position], where 0 is the low end and 1 the high end.
  Color at(double position) {
    if (position.isNaN) return table.first;
    return table[(position.clamp(0.0, 1.0) * 255).round()];
  }

  static Color _between(List<int> stops, double position) {
    final along = position * (stops.length - 1);
    final left = along.floor().clamp(0, stops.length - 2);
    return Color.lerp(
      Color(0xFF000000 | stops[left]),
      Color(0xFF000000 | stops[left + 1]),
      along - left,
    )!;
  }
}

final ColourScale sequentialScale = ColourScale._(_cividisStops);
final ColourScale divergingScale = ColourScale._(_blueYellowRedStops);
