// Recursive filters for the displayed signal.
//
// Butterworth sections from the analogue prototype and the bilinear transform
// (Oppenheim & Schafer, Discrete-Time Signal Processing, ch. 7). The notch is
// the standard second-order notch with a chosen -3 dB width.

import 'dart:math' as math;
import 'dart:typed_data';

/// y[n] = b0 x[n] + b1 x[n-1] + b2 x[n-2] - a1 y[n-1] - a2 y[n-2]
class BiquadSection {
  const BiquadSection(this.b0, this.b1, this.b2, this.a1, this.a2);

  final double b0, b1, b2, a1, a2;

  bool get isFinite => [b0, b1, b2, a1, a2].every((c) => c.isFinite);

  /// Magnitude of the response at [hz].
  double gainAt(double hz, double rate) {
    final w = 2 * math.pi * hz / rate;
    double magnitude(double c0, double c1, double c2) {
      final re = c0 + c1 * math.cos(w) + c2 * math.cos(2 * w);
      final im = c1 * math.sin(w) + c2 * math.sin(2 * w);
      return math.sqrt(re * re + im * im);
    }

    return magnitude(b0, b1, b2) / magnitude(1, a1, a2);
  }
}

enum FilterSide { keepBelow, keepAbove }

/// Butterworth low-pass or high-pass of [order] for use forwards and
/// backwards: the two passes together are 3 dB down at [cutoff].
List<BiquadSection> butterworth(FilterSide side, int order, double cutoff, double rate) {
  // Analogue corner that maps to the cut-off. Two passes square the response,
  // so the corner is moved until the total is -3 dB.
  final atCutoff = math.tan(math.pi * math.min(cutoff, 0.499 * rate) / rate);
  final shift = math.pow(math.sqrt2 - 1, 1 / (2 * order)).toDouble();
  final k = side == FilterSide.keepBelow ? atCutoff / shift : atCutoff * shift;
  final low = side == FilterSide.keepBelow;

  final sections = <BiquadSection>[
    for (var pair = 0; pair < order ~/ 2; pair++)
      () {
        // Damping of this conjugate pole pair on the unit circle.
        final damping = 2 * math.sin(math.pi * (2 * pair + 1) / (2 * order));
        final norm = 1 + damping * k + k * k;
        final edge = (low ? k * k : 1.0) / norm;
        return BiquadSection(
          edge,
          low ? 2 * edge : -2 * edge,
          edge,
          2 * (k * k - 1) / norm,
          (1 - damping * k + k * k) / norm,
        );
      }(),
  ];
  if (order.isOdd) {
    final edge = (low ? k : 1.0) / (1 + k);
    sections.add(BiquadSection(edge, low ? edge : -edge, 0, (k - 1) / (k + 1), 0));
  }
  return sections;
}

/// Removes a narrow band around [centre]; [width] is its total width in Hz.
/// [repeats] identical sections make it deeper.
List<BiquadSection> notch(double centre, double rate, {double width = 2, int repeats = 1}) {
  final c = math.cos(2 * math.pi * centre / rate);
  final spread = math.tan(math.pi * width / rate);
  final g = 1 / (1 + spread);
  return List.filled(repeats, BiquadSection(g, -2 * g * c, g, -2 * g * c, 2 * g - 1));
}

/// Applies [sections] forwards and backwards, so waveforms are not delayed.
Float64List zeroPhase(List<double> samples, List<BiquadSection> sections) {
  final n = samples.length;
  if (n < 2 || sections.isEmpty) return Float64List.fromList(samples);
  // Mirror both ends through the end point to soften the start-up transient.
  final pad = math.min(n - 1, 12 * sections.length);
  final work = Float64List(n + 2 * pad);
  for (var i = 0; i < work.length; i++) {
    final j = i - pad;
    work[i] = j < 0
        ? 2 * samples.first - samples[-j]
        : j >= n
            ? 2 * samples.last - samples[2 * (n - 1) - j]
            : samples[j].toDouble();
  }
  for (final backwards in const [false, true]) {
    for (final s in sections) {
      _pass(work, s, backwards);
    }
  }
  return Float64List.sublistView(work, pad, pad + n);
}

void _pass(Float64List x, BiquadSection s, bool backwards) {
  final last = x.length - 1;
  final start = x[backwards ? last : 0];
  final dc = (s.b0 + s.b1 + s.b2) / (1 + s.a1 + s.a2);
  // Memory as if the first value had been there for ever.
  var x1 = start, x2 = start, y1 = dc * start, y2 = dc * start;
  for (var i = 0; i <= last; i++) {
    final at = backwards ? last - i : i;
    final x0 = x[at];
    final y0 = s.b0 * x0 + s.b1 * x1 + s.b2 * x2 - s.a1 * y1 - s.a2 * y2;
    x2 = x1;
    x1 = x0;
    y2 = y1;
    y1 = y0;
    x[at] = y0;
  }
}
