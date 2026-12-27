// Zurich .r09 recordings: 16-bit little-endian samples, nine signals
// interleaved, 128 Hz, no header.

import 'dart:io';
import 'dart:typed_data';

import 'models.dart';

/// Signals in display order with their position in each group of nine samples.
const List<(String, int)> _signals = [
  ('F3-A2', 3),
  ('F4-A1', 4),
  ('C3-A2', 5),
  ('C4-A1', 6),
  ('O1-A2', 7),
  ('O2-A1', 8),
  ('EOG1', 1),
  ('EOG2', 2),
  ('EMG', 0),
];

LoadedEeg loadR09(String path) {
  final data = ByteData.sublistView(File(path).readAsBytesSync());
  final frameBytes = 2 * _signals.length;
  final frames = data.lengthInBytes ~/ frameBytes;
  return LoadedEeg(
    sampleRateHz: 128,
    channelLabels: [for (final (name, _) in _signals) name],
    channelSamples: [
      for (final (_, position) in _signals)
        Float64List.fromList([
          for (var frame = 0; frame < frames; frame++)
            data.getInt16(frame * frameBytes + 2 * position, Endian.little).toDouble(),
        ]),
    ],
    sourceDescription: path,
  );
}
