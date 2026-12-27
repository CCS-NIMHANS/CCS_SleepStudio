import 'dart:math' as math;

import 'package:ccs_sleep_studio/src/eeg_backend.dart';
import 'package:ccs_sleep_studio/src/display_dsp.dart';
import 'package:flutter_test/flutter_test.dart';

/// Needs the Rust library (`cargo build --release` in bridge/); without it
/// the application uses the Dart code and there is nothing to compare.
void main() {
  final available = EegBackend().isNativeAvailable;

  double worst(List<List<double>> a, List<List<double>> b) {
    var error = 0.0, size = 0.0;
    for (var r = 0; r < a.length; r++) {
      for (var c = 0; c < a[r].length; c++) {
        error = math.max(error, (a[r][c] - b[r][c]).abs());
        size = math.max(size, b[r][c].abs());
      }
    }
    return error / size;
  }

  test('the Rust and Dart versions give the same spectra', () {
    final random = math.Random(9);
    const rate = 200.0;
    final x = [
      for (var i = 0; i < 75 * rate; i++) 20 * math.sin(i * 0.3) + 10 * (random.nextDouble() - 0.5),
    ];
    final here = nightSpectra(x, rate, 30), native = nightSpectraForTest(x, rate, 30);
    expect(native.frequencies.length, here.frequencies.length);
    expect(native.epochs.length, 3);
    expect(worst(native.epochs, here.epochs), lessThan(1e-5));

    final grid = frequencyGrid(0.5, 45, 30);
    final part = x.sublist(0, 6000);
    expect(worst(waveletDensityForTest(part, rate, grid), waveletDensity(part, rate, grid)), lessThan(1e-5));
  }, skip: available ? false : 'Rust library not built');
}
