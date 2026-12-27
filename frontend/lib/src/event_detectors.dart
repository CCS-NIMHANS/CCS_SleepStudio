// Quick, on-screen detection of sleep spindles and K-complexes.
//
// Rule-based detectors for marking events while reviewing one channel. They
// follow general definitions, not one particular program:
//  * Spindles: the three criteria of YASA (Vallat & Walker 2021, eLife
//    10:e70092; BSD-3-Clause, see THIRD_PARTY_NOTICES.md): share of sigma
//    power, correlation of the sigma-band with the broadband signal, and
//    sigma RMS. This is a compact version for one channel, not a full port.
//  * K-complexes: a negative sharp wave followed at once by a positive wave,
//    0.5 s or longer, standing out from the background (AASM manual).
// For quantitative analysis use the YASA detectors of AnalyseNidra.

import 'dart:math' as math;
import 'dart:typed_data';
import 'models.dart';

import 'iir_filters.dart';

/// A detected event in seconds from the start of the recording.
typedef DetectedEvent = (double start, double end);

class SpindleRules {
  const SpindleRules({
    this.lowHz = 11,
    this.highHz = 16,
    this.rmsThreshold = 1.5,
    this.minPeakToPeakUv = 0,
    this.minSeconds = 0.5,
    this.maxSeconds = 2,
    this.minSigmaShare = 0.15,
    this.minCorrelation = 0.65,
  });

  final double lowHz, highHz;

  /// Sigma RMS above its mean, in standard deviations.
  final double rmsThreshold;
  final double minPeakToPeakUv;
  final double minSeconds, maxSeconds;

  /// Least share of the 1-30 Hz power that lies in the spindle band.
  final double minSigmaShare;

  /// Least correlation between the sigma-band and the 1-30 Hz signal.
  final double minCorrelation;
}

class KComplexRules {
  const KComplexRules({
    this.minPeakToPeakUv = 75,
    this.minSeconds = 0.5,
    this.maxSeconds = 2,
    this.isolationSeconds = 1,
    this.prominence = 2,
  });

  final double minPeakToPeakUv;
  final double minSeconds, maxSeconds;

  /// Waves of similar size closer than this are slow-wave trains.
  final double isolationSeconds;

  /// Size relative to the typical slow activity in the surrounding 30 s.
  final double prominence;
}

/// Finds spindles. [use] marks the samples to analyse (for example N2 and N3);
/// thresholds are then set from those samples only.
List<DetectedEvent> findSpindles(
  List<double> signal,
  double rate, {
  SpindleRules rules = const SpindleRules(),
  bool Function(int sample)? use,
}) {
  if (signal.length < 2 * rate || rules.highHz >= rate / 2) return const [];
  final broad = _band(signal, rate, 1, math.min(30, 0.45 * rate));
  final sigma = _band(signal, rate, rules.lowHz, rules.highHz);
  final n = signal.length;

  final short = (0.3 * rate).round(), long = (0.8 * rate).round();
  final sigmaShort = _slidingMeanProduct(sigma, sigma, short);
  final broadShort = _slidingMeanProduct(broad, broad, short);
  final crossShort = _slidingMeanProduct(sigma, broad, short);
  final sigmaLong = _slidingMeanProduct(sigma, sigma, long);
  final broadLong = _slidingMeanProduct(broad, broad, long);

  final rms = Float64List.fromList([for (final p in sigmaShort) math.sqrt(math.max(0, p))]);
  final considered = [
    for (var i = 0; i < n; i += math.max(1, (0.1 * rate).round()))
      if (use == null || use(i)) rms[i],
  ]..sort();
  if (considered.length < 10) return const [];
  final (mean, sd) = _trimmedMeanSd(considered, 0.025);
  final level = mean + rules.rmsThreshold * sd;

  // How many criteria each sample meets, smoothed over 0.1 s.
  final met = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    var count = 0;
    if (use == null || use(i)) {
      if (sigmaLong[i] >= rules.minSigmaShare * broadLong[i]) count++;
      final scale = math.sqrt(math.max(0, sigmaShort[i] * broadShort[i]));
      if (scale > 0 && crossShort[i] / scale >= rules.minCorrelation) count++;
      if (rms[i] >= level) count++;
    }
    met[i + 1] = met[i] + count;
  }
  final reach = math.max(1, (0.05 * rate).round());
  bool inside(int i) {
    final from = math.max(0, i - reach), to = math.min(n, i + reach);
    return (met[to] - met[from]) / (to - from) > 2;
  }

  // Runs of samples, joined when less than 0.5 s apart.
  final runs = <(int, int)>[];
  for (var i = 0; i < n; i++) {
    if (!inside(i)) continue;
    if (runs.isNotEmpty && i - runs.last.$2 < 0.5 * rate) {
      runs.last = (runs.last.$1, i);
    } else {
      runs.add((i, i));
    }
  }
  return [
    for (final (from, to) in runs)
      if ((to - from) / rate >= rules.minSeconds &&
          (to - from) / rate <= rules.maxSeconds &&
          _range(sigma, from, to) >= rules.minPeakToPeakUv)
        (from / rate, to / rate),
  ];
}

List<DetectedEvent> findKComplexes(
  List<double> signal,
  double rate, {
  KComplexRules rules = const KComplexRules(),
}) {
  if (signal.length < 4 * rate) return const [];
  final slow = _band(signal, rate, 0.3, 5);
  final background = _slidingMeanProduct(slow, slow, (30 * rate).round());

  // Half-waves between zero crossings.
  final crossings = [
    for (var i = 1; i < slow.length; i++)
      if ((slow[i - 1] < 0) != (slow[i] < 0)) i,
  ];
  final waves = <({int from, int trough, int to, double height})>[];
  for (var c = 0; c + 2 < crossings.length; c++) {
    final (from, turn, to) = (crossings[c], crossings[c + 1], crossings[c + 2]);
    if (slow[from] >= 0) continue; // must begin with the negative part
    var trough = from, peak = turn;
    for (var i = from; i < turn; i++) {
      if (slow[i] < slow[trough]) trough = i;
    }
    for (var i = turn; i < to; i++) {
      if (slow[i] > slow[peak]) peak = i;
    }
    waves.add((from: from, trough: trough, to: to, height: slow[peak] - slow[trough]));
  }

  bool isLarge(({int from, int trough, int to, double height}) w) =>
      w.height >= rules.minPeakToPeakUv;

  final events = <DetectedEvent>[];
  for (var k = 0; k < waves.length; k++) {
    final w = waves[k];
    final seconds = (w.to - w.from) / rate;
    if (!isLarge(w) || seconds < rules.minSeconds || seconds > rules.maxSeconds) continue;
    // For a sine wave, peak-to-peak is 2.8 times the RMS.
    if (w.height < rules.prominence * 2.83 * math.sqrt(background[w.trough])) continue;
    final gap = rules.isolationSeconds * rate;
    final crowded = [
      if (k > 0) (waves[k - 1], w.from - waves[k - 1].to),
      if (k + 1 < waves.length) (waves[k + 1], waves[k + 1].from - w.to),
    ].any((n) => n.$2 < gap && n.$1.height > 0.8 * w.height);
    if (!crowded) events.add((w.from / rate, w.to / rate));
  }
  return events;
}

Float64List _band(List<double> x, double rate, double low, double high) => zeroPhase(x, [
      ...butterworth(FilterSide.keepAbove, 4, low, rate),
      ...butterworth(FilterSide.keepBelow, 4, high, rate),
    ]);

/// Mean of x*y in a centred window of [width] samples.
Float64List _slidingMeanProduct(Float64List x, Float64List y, int width) {
  final n = x.length;
  final reach = math.max(1, width ~/ 2);
  final cumulative = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    cumulative[i + 1] = cumulative[i] + x[i] * y[i];
  }
  final out = Float64List(n);
  for (var i = 0; i < n; i++) {
    final from = math.max(0, i - reach), to = math.min(n, i + reach + 1);
    out[i] = (cumulative[to] - cumulative[from]) / (to - from);
  }
  return out;
}

/// Mean and standard deviation of ascending values without the outer [cut]
/// share at each end.
(double, double) _trimmedMeanSd(List<double> sorted, double cut) {
  final drop = (cut * sorted.length).floor();
  final kept = sorted.sublist(drop, sorted.length - drop);
  final mean = kept.reduce((a, b) => a + b) / kept.length;
  final squares = kept.fold(0.0, (sum, v) => sum + (v - mean) * (v - mean));
  return (mean, math.sqrt(squares / math.max(1, kept.length - 1)));
}

double _range(Float64List x, int from, int to) {
  var low = x[from], high = x[from];
  for (var i = from; i < to; i++) {
    low = math.min(low, x[i]);
    high = math.max(high, x[i]);
  }
  return high - low;
}

/// Whether [event] was written by one of the app's detectors for [name]
/// ("Spindle", "SlowWave" or "K-Complex"), not placed or imported by a person.
///
/// Detectors add details in brackets, as in "K-Complex (C4)". Files from older
/// versions have only that label to go by, because they did not store the type.
bool isDetectedEvent(ScoredEvent event, String name) {
  final label = event.label.toLowerCase();
  final wanted = name.toLowerCase();
  if (!label.startsWith(wanted)) return false;
  final type = event.type.toLowerCase();
  if (type == 'k-complex detector' ||
      type.startsWith('quick detector') ||
      type.contains('analysenidra')) {
    return true;
  }
  return (type == 'event' || type == wanted) &&
      label.startsWith('$wanted (') &&
      label.endsWith(')');
}
