// Signal processing for the viewer panels (spectra, night spectrogram,
// time-frequency map).
//
// Everything here is written from the published definitions:
//  * Welch PD (1967) IEEE Trans Audio Electroacoust 15:70-73 (averaged
//    periodogram), one-sided density in uV^2/Hz, Hann taper.
//  * Cohen MX (2019) NeuroImage 199:81-86 (Morlet wavelets defined by their
//    full width at half maximum in time).
// Quantitative analysis does not use this file; it is done by `analyse-nidra`.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// Fast Fourier transform of one fixed power-of-two length.
///
/// Uses the Stockham autosort scheme, so no bit reversal is needed. A plan
/// keeps its twiddle factors and scratch space and can be reused.
class FourierPlan {
  FourierPlan(this.length)
      : assert(length > 0 && (length & (length - 1)) == 0),
        _cos = Float64List(math.max(1, length ~/ 2)),
        _sin = Float64List(math.max(1, length ~/ 2)),
        _scratchRe = Float64List(length),
        _scratchIm = Float64List(length) {
    for (var k = 0; k < _cos.length; k++) {
      final angle = 2 * math.pi * k / length;
      _cos[k] = math.cos(angle);
      _sin[k] = math.sin(angle);
    }
  }

  final int length;
  final Float64List _cos, _sin, _scratchRe, _scratchIm;

  /// Smallest power of two that holds [samples].
  static int lengthFor(int samples) => samples <= 1 ? 1 : 1 << (samples - 1).bitLength;

  void forward(Float64List re, Float64List im) => _run(re, im, -1);

  /// Inverse transform, including the 1/N factor.
  void inverse(Float64List re, Float64List im) {
    _run(re, im, 1);
    for (var i = 0; i < length; i++) {
      re[i] /= length;
      im[i] /= length;
    }
  }

  void _run(Float64List re, Float64List im, int direction) {
    var fromRe = re, fromIm = im, toRe = _scratchRe, toIm = _scratchIm;
    var groups = length ~/ 2; // butterflies per twiddle factor block
    var stride = 1;
    while (groups >= 1) {
      for (var g = 0; g < groups; g++) {
        final wr = _cos[g * stride];
        final wi = direction * _sin[g * stride];
        for (var s = 0; s < stride; s++) {
          final a = s + stride * g;
          final b = a + stride * groups;
          final sumRe = fromRe[a] + fromRe[b];
          final sumIm = fromIm[a] + fromIm[b];
          final diffRe = fromRe[a] - fromRe[b];
          final diffIm = fromIm[a] - fromIm[b];
          final out = s + stride * 2 * g;
          toRe[out] = sumRe;
          toIm[out] = sumIm;
          toRe[out + stride] = diffRe * wr - diffIm * wi;
          toIm[out + stride] = diffRe * wi + diffIm * wr;
        }
      }
      final swapRe = fromRe, swapIm = fromIm;
      fromRe = toRe;
      fromIm = toIm;
      toRe = swapRe;
      toIm = swapIm;
      groups ~/= 2;
      stride *= 2;
    }
    if (!identical(fromRe, re)) {
      re.setAll(0, fromRe);
      im.setAll(0, fromIm);
    }
  }
}

/// One-sided power spectral density.
class PowerSpectrum {
  const PowerSpectrum(this.frequencies, this.density);

  final List<double> frequencies; // Hz
  final List<double> density; // uV^2/Hz

  /// The part of the spectrum from [low] to [high] Hz, both included.
  PowerSpectrum between(double low, double high) {
    final keep = [
      for (var i = 0; i < math.min(frequencies.length, density.length); i++)
        if (frequencies[i] >= low && frequencies[i] <= high) i,
    ];
    return PowerSpectrum(
      [for (final i in keep) frequencies[i]],
      [for (final i in keep) density[i]],
    );
  }
}

/// Averaged-periodogram estimator with fixed segment settings.
class WelchEstimator {
  WelchEstimator._(this.rate, this._segment, this._plan, this._overlap)
      : _taper = Float64List(_segment) {
    var energy = 0.0;
    for (var i = 0; i < _segment; i++) {
      final s = math.sin(math.pi * i / _segment);
      _taper[i] = s * s;
      energy += _taper[i] * _taper[i];
    }
    _scale = energy > 0 ? 2 / (rate * energy) : 0;
  }

  /// [segmentSeconds]-long segments with fractional [overlap] (0 to 0.9).
  /// Recordings shorter than one segment ([available] samples) use a single
  /// shorter segment.
  factory WelchEstimator(
    double rate,
    int available, {
    double segmentSeconds = 4,
    double overlap = 0.5,
  }) {
    final wanted = math.max(4, (segmentSeconds * rate).round());
    final segment = math.max(4, math.min(wanted, available));
    return WelchEstimator._(
      rate,
      segment,
      FourierPlan(FourierPlan.lengthFor(segment)),
      overlap.clamp(0.0, 0.9),
    );
  }

  final double rate;
  final int _segment;
  final FourierPlan _plan;
  final double _overlap;
  final Float64List _taper;
  late final double _scale;

  int get bins => _plan.length ~/ 2 + 1;

  Float64List get frequencies => Float64List.fromList([
        for (var k = 0; k < bins; k++) k * rate / _plan.length,
      ]);

  /// Density of samples [from] (included) to [to] (excluded).
  Float64List density(List<double> samples, int from, int to) {
    final total = Float64List(bins);
    final re = Float64List(_plan.length), im = Float64List(_plan.length);
    final hop = math.max(1, ((1.0 - _overlap) * _segment).round());
    var used = 0;
    for (var at = from; at == from || at + _segment <= to; at += hop) {
      final count = math.min(_segment, to - at);
      if (count <= 0) break;
      var level = 0.0;
      for (var i = 0; i < count; i++) {
        level += samples[at + i];
      }
      level /= count;
      re.fillRange(0, re.length, 0);
      im.fillRange(0, im.length, 0);
      for (var i = 0; i < count; i++) {
        re[i] = (samples[at + i] - level) * _taper[i];
      }
      _plan.forward(re, im);
      for (var k = 0; k < bins; k++) {
        total[k] += re[k] * re[k] + im[k] * im[k];
      }
      used++;
    }
    if (used == 0) return total;
    for (var k = 0; k < bins; k++) {
      // 0 Hz and the Nyquist bin have no mirror image.
      final mirrored = k == 0 || k == bins - 1 ? 0.5 : 1.0;
      total[k] *= _scale * mirrored / used;
    }
    return total;
  }
}

/// Spectrum of a short stretch of signal using Welch's method.
PowerSpectrum spectrumOf(
  List<double> samples,
  double rate, {
  double segmentSeconds = 4,
  double overlap = 0.5,
}) {
  if (samples.isEmpty || rate <= 0) return const PowerSpectrum([], []);
  final welch = WelchEstimator(
    rate,
    samples.length,
    segmentSeconds: segmentSeconds,
    overlap: overlap,
  );
  return PowerSpectrum(welch.frequencies, welch.density(samples, 0, samples.length));
}

final Map<(int, int, int), List<Float64List>> _dpssCache = {};

/// Computes the first [k] discrete prolate spheroidal sequences (Slepian
/// tapers) of [length] with time-half-bandwidth product [nw], using
/// Grünbaum's symmetric tridiagonal matrix.
List<Float64List> dpssTapers(int length, double nw, int k) {
  final n = length;
  final int count = k.clamp(1, math.max(1, n)).toInt();
  if (n < 2) {
    return [Float64List.fromList(List.filled(math.max(0, n), 1.0))];
  }
  final key = (n, (nw * 100).round(), count);
  final cached = _dpssCache[key];
  if (cached != null) return cached;

  final w = (nw / n).clamp(1e-6, 0.49);
  final cos2piW = math.cos(2 * math.pi * w);
  final half = (n - 1) / 2.0;
  final diag = Float64List(n);
  final off = Float64List(n); // off[i] = e_{i-1,i} for i >= 1
  for (var i = 0; i < n; i++) {
    final c = half - i;
    diag[i] = c * c * cos2piW;
    if (i > 0) off[i] = i * (n - i) / 2.0;
  }

  // Gershgorin bounds for the largest eigenvalues.
  var gMin = diag[0] - (n > 1 ? off[1].abs() : 0.0);
  var gMax = diag[0] + (n > 1 ? off[1].abs() : 0.0);
  for (var i = 1; i < n; i++) {
    final r = off[i].abs() + (i + 1 < n ? off[i + 1].abs() : 0.0);
    gMin = math.min(gMin, diag[i] - r);
    gMax = math.max(gMax, diag[i] + r);
  }
  final span = math.max(1.0, gMax - gMin);
  gMin -= 1e-6 * span;
  gMax += 1e-6 * span;

  // Number of eigenvalues strictly greater than x via Sturm ratio recursion.
  int countAbove(double x) {
    var above = 0;
    var q = diag[0] - x;
    if (q > 0) above++;
    for (var i = 1; i < n; i++) {
      final denom = q.abs() < 1e-30 ? (q < 0 ? -1e-30 : 1e-30) : q;
      q = (diag[i] - x) - (off[i] * off[i]) / denom;
      if (q > 0) above++;
    }
    return above;
  }

  // Thomas-algorithm solve for (T - mu*I) y = b.
  final cStar = Float64List(n);
  final dStar = Float64List(n);
  void thomasSolve(double mu, Float64List rhs, Float64List out) {
    var diag0 = diag[0] - mu;
    if (diag0.abs() < 1e-18) diag0 = diag0 < 0 ? -1e-18 : 1e-18;
    cStar[0] = n > 1 ? off[1] / diag0 : 0.0;
    dStar[0] = rhs[0] / diag0;
    for (var i = 1; i < n; i++) {
      var m = (diag[i] - mu) - off[i] * cStar[i - 1];
      if (m.abs() < 1e-18) m = m < 0 ? -1e-18 : 1e-18;
      cStar[i] = i + 1 < n ? off[i + 1] / m : 0.0;
      dStar[i] = (rhs[i] - off[i] * dStar[i - 1]) / m;
    }
    out[n - 1] = dStar[n - 1];
    for (var i = n - 2; i >= 0; i--) {
      out[i] = dStar[i] - cStar[i] * out[i + 1];
    }
  }

  final tapers = <Float64List>[];
  final tmp = Float64List(n);
  for (var idx = 0; idx < count; idx++) {
    // Bisection for the idx-th largest eigenvalue (1-indexed: idx + 1).
    var lo = gMin, hi = gMax;
    for (var iter = 0; iter < 60; iter++) {
      final mid = 0.5 * (lo + hi);
      if (countAbove(mid) >= idx + 1) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final lambda = 0.5 * (lo + hi);

    // Deterministic starting vector matching expected parity.
    final v = Float64List(n);
    for (var i = 0; i < n; i++) {
      final t = (i + 0.5) / n;
      v[i] = idx.isEven ? math.sin(math.pi * (idx + 1) * t) : math.cos(math.pi * idx * t);
    }

    for (var iter = 0; iter < 3; iter++) {
      thomasSolve(lambda, v, tmp);
      // Modified Gram-Schmidt against previous tapers.
      for (final prev in tapers) {
        var dot = 0.0;
        for (var i = 0; i < n; i++) {
          dot += tmp[i] * prev[i];
        }
        for (var i = 0; i < n; i++) {
          tmp[i] -= dot * prev[i];
        }
      }
      var normSq = 0.0;
      for (var i = 0; i < n; i++) {
        normSq += tmp[i] * tmp[i];
      }
      final norm = normSq > 0 ? math.sqrt(normSq) : 1.0;
      for (var i = 0; i < n; i++) {
        v[i] = tmp[i] / norm;
      }
    }
    // Canonical sign: positive sum for even tapers, positive first half for odd.
    var signSum = 0.0;
    if (idx.isEven) {
      for (var i = 0; i < n; i++) {
        signSum += v[i];
      }
    } else {
      for (var i = 0; i < n ~/ 2; i++) {
        signSum += v[i];
      }
    }
    if (signSum < 0) {
      for (var i = 0; i < n; i++) {
        v[i] = -v[i];
      }
    }
    tapers.add(v);
  }

  if (_dpssCache.length >= 16) {
    _dpssCache.remove(_dpssCache.keys.first);
  }
  _dpssCache[key] = tapers;
  return tapers;
}

/// One-sided Thomson multitaper power spectral density (uV^2/Hz).
PowerSpectrum multitaperSpectrumOf(
  List<double> samples,
  double rate, {
  double timeHalfBandwidth = 4.0,
  int tapers = 0,
}) {
  if (samples.length < 4 || rate <= 0) return const PowerSpectrum([], []);
  final nw = timeHalfBandwidth.clamp(1.0, 12.0);
  final int k = tapers > 0
      ? tapers.clamp(1, math.max(1, (2 * nw).floor())).toInt()
      : math.max(1, (2 * nw).floor() - 1);
  const maxSegLen = 16384;
  final segLen = math.min(samples.length, maxSegLen);
  final nfft = FourierPlan.lengthFor(segLen);
  final plan = FourierPlan(nfft);
  final bins = nfft ~/ 2 + 1;
  final slepian = dpssTapers(segLen, nw, k);
  final total = Float64List(bins);
  final re = Float64List(nfft), im = Float64List(nfft);
  final hop = math.max(1, segLen ~/ 2);
  var used = 0;
  for (var at = 0; at == 0 || at + segLen <= samples.length; at += hop) {
    final count = math.min(segLen, samples.length - at);
    if (count < 4) break;
    var mean = 0.0;
    for (var i = 0; i < count; i++) {
      mean += samples[at + i];
    }
    mean /= count;
    for (final h in slepian) {
      re.fillRange(0, nfft, 0);
      im.fillRange(0, nfft, 0);
      for (var i = 0; i < count; i++) {
        re[i] = (samples[at + i] - mean) * h[i];
      }
      plan.forward(re, im);
      for (var b = 0; b < bins; b++) {
        total[b] += re[b] * re[b] + im[b] * im[b];
      }
    }
    used++;
    if (samples.length <= maxSegLen) break;
  }
  if (used == 0) return const PowerSpectrum([], []);
  final scale = 2.0 / (rate * slepian.length * used);
  for (var b = 0; b < bins; b++) {
    final mirrored = b == 0 || b == bins - 1 ? 0.5 : 1.0;
    total[b] *= scale * mirrored;
  }
  return PowerSpectrum(
    Float64List.fromList([for (var b = 0; b < bins; b++) b * rate / nfft]),
    total,
  );
}

/// Averages multiple spectra bin-by-bin.
PowerSpectrum averageSpectra(List<PowerSpectrum> spectra) {
  final valid = [
    for (final s in spectra)
      if (s.frequencies.isNotEmpty && s.density.isNotEmpty) s,
  ];
  if (valid.isEmpty) return const PowerSpectrum([], []);
  if (valid.length == 1) return valid.first;
  final bins = valid.map((s) => math.min(s.frequencies.length, s.density.length)).reduce(math.min);
  final mean = Float64List(bins);
  for (final s in valid) {
    for (var i = 0; i < bins; i++) {
      mean[i] += s.density[i];
    }
  }
  for (var i = 0; i < bins; i++) {
    mean[i] /= valid.length;
  }
  return PowerSpectrum(valid.first.frequencies.sublist(0, bins), mean);
}

/// Smooths a `(Hz, value)` curve with a Gaussian kernel of full width at half
/// maximum [fwhmHz].
List<Offset> smoothSpectrum(List<Offset> points, double fwhmHz) {
  if (fwhmHz <= 0 || points.length < 3) return points;
  final sigma = fwhmHz / 2.354820045;
  final radius = 3.0 * sigma;
  final invTwoSigmaSq = 1.0 / (2.0 * sigma * sigma);
  final out = List<Offset>.filled(points.length, Offset.zero);
  for (var i = 0; i < points.length; i++) {
    final hz = points[i].dx;
    var sumW = 0.0;
    var sumY = 0.0;
    for (var j = i; j >= 0; j--) {
      final d = hz - points[j].dx;
      if (d > radius) break;
      final w = math.exp(-d * d * invTwoSigmaSq);
      sumW += w;
      sumY += w * points[j].dy;
    }
    for (var j = i + 1; j < points.length; j++) {
      final d = points[j].dx - hz;
      if (d > radius) break;
      final w = math.exp(-d * d * invTwoSigmaSq);
      sumW += w;
      sumY += w * points[j].dy;
    }
    out[i] = Offset(hz, sumW > 0 ? sumY / sumW : points[i].dy);
  }
  return out;
}

/// Spectra of all epochs of a night; `epochs[e][k]` belongs to `frequencies[k]`.
class NightSpectra {
  const NightSpectra(this.frequencies, this.epochs);

  final List<double> frequencies;
  final List<List<double>> epochs;

  /// Mean density of every epoch between [low] and [high] Hz.
  List<double> bandMean(double low, double high) {
    final inBand = [
      for (var k = 0; k < frequencies.length; k++)
        if (frequencies[k] >= low && frequencies[k] <= high) k,
    ];
    return [
      for (final row in epochs)
        inBand.isEmpty
            ? 0.0
            : inBand.fold(0.0, (sum, k) => sum + row[k]) / inBand.length,
    ];
  }
}

NightSpectra nightSpectra(List<double> samples, double rate, int epochSeconds) {
  final perEpoch = (epochSeconds * rate).round();
  if (samples.isEmpty || perEpoch < 4) return const NightSpectra([], []);
  final welch = WelchEstimator(rate, math.min(perEpoch, samples.length));
  return NightSpectra(welch.frequencies, [
    for (var from = 0; from < samples.length; from += perEpoch)
      welch.density(samples, from, math.min(samples.length, from + perEpoch)),
  ]);
}

/// [count] frequencies from [low] to [high], evenly spaced in Hz or, with
/// [logarithmic], in octaves.
List<double> frequencyGrid(double low, double high, int count, {bool logarithmic = false}) {
  if (count < 2) return [low];
  final octaves = logarithmic ? math.log(high / low) : 0.0;
  return List.generate(count, (i) {
    final along = i / (count - 1);
    if (i == count - 1) return high;
    return logarithmic ? low * math.exp(octaves * along) : low + (high - low) * along;
  });
}

/// Typical level (median) and spread (interquartile range) of log10 density
/// across the night, for each display frequency.
class NightBaseline {
  const NightBaseline(this.median, this.spread);

  /// Neutral baseline: level 0, spread 1.
  NightBaseline.none(int count)
      : median = List.filled(count, 0.0),
        spread = List.filled(count, 1.0);

  final List<double> median;
  final List<double> spread;
}

const double _tiny = 1e-12;
double _log10(double v) => math.log(math.max(v, _tiny)) / math.ln10;

NightBaseline nightBaseline(NightSpectra night, List<double> grid) {
  final known = night.frequencies;
  if (night.epochs.isEmpty || known.length < 2) return NightBaseline.none(grid.length);
  final spacing = known[1] - known[0];
  final median = <double>[], spread = <double>[];
  for (final hz in grid) {
    final along = (hz / spacing).clamp(0.0, known.length - 1.0);
    final below = math.min(along.floor(), known.length - 2);
    final weight = along - below;
    final levels = [
      for (final row in night.epochs)
        (1 - weight) * _log10(row[below]) + weight * _log10(row[below + 1]),
    ]..sort();
    median.add(quantileOfSorted(levels, 0.5));
    spread.add(math.max(
      quantileOfSorted(levels, 0.75) - quantileOfSorted(levels, 0.25),
      1e-6,
    ));
  }
  return NightBaseline(median, spread);
}

/// Quantile of ascending [sorted] values with linear interpolation.
double quantileOfSorted(List<double> sorted, double q) {
  if (sorted.isEmpty) return 0;
  final along = q.clamp(0.0, 1.0) * (sorted.length - 1);
  final below = along.floor();
  final above = math.min(below + 1, sorted.length - 1);
  return sorted[below] + (along - below) * (sorted[above] - sorted[below]);
}

/// Duration (s) at half maximum of the wavelet at [hz]: 1.2 s at 1 Hz, about
/// 0.35 s at 12 Hz (a third of a typical spindle), 0.19 s at 40 Hz.
double waveletWidthSeconds(double hz) => 1.2 / math.sqrt(hz);

/// Time-frequency power density (uV^2/Hz) of [samples], one row per entry of
/// [grid] and one column per sample.
///
/// Rows are on the same scale as [nightSpectra]: noise with a flat density S
/// has a mean of S in every row.
List<List<double>> waveletDensity(List<double> samples, double rate, List<double> grid) {
  final n = samples.length;
  if (n == 0) return [for (final _ in grid) const <double>[]];
  final plan = FourierPlan(FourierPlan.lengthFor(n));
  final size = plan.length;
  final mean = samples.reduce((a, b) => a + b) / n;
  final spectrumRe = Float64List(size), spectrumIm = Float64List(size);
  for (var i = 0; i < n; i++) {
    spectrumRe[i] = samples[i] - mean;
  }
  plan.forward(spectrumRe, spectrumIm);

  final rows = <List<double>>[];
  final re = Float64List(size), im = Float64List(size);
  final binHz = rate / size;
  for (final centre in grid) {
    re.fillRange(0, size, 0);
    im.fillRange(0, size, 0);
    // exp(-4 ln2 t^2 / w^2) in time is exp(-(pi w f)^2 / (4 ln2)) in frequency.
    final sharpness = math.pow(math.pi * waveletWidthSeconds(centre), 2) / (4 * math.ln2);
    var bandwidth = 0.0; // integral of the squared response, Hz
    for (var k = 1; k < size ~/ 2; k++) {
      final off = k * binHz - centre;
      final response = math.exp(-sharpness * off * off);
      if (response < 1e-9) continue;
      bandwidth += response * response * binHz;
      re[k] = 2 * response * spectrumRe[k]; // positive side only: analytic signal
      im[k] = 2 * response * spectrumIm[k];
    }
    plan.inverse(re, im);
    final toDensity = bandwidth > 0 ? 1 / (2 * bandwidth) : 0.0;
    final row = Float64List(n);
    for (var i = 0; i < n; i++) {
      row[i] = (re[i] * re[i] + im[i] * im[i]) * toDensity;
    }
    rows.add(row);
  }
  return rows;
}

/// How time-frequency power is shown.
enum PowerScale {
  /// log10 of the density.
  log,

  /// Decibels above the night's median at the same frequency.
  decibelAboveNight,

  /// Distance from the night's median in interquartile ranges.
  nightUnits;

  /// Reads the text stored in configuration files.
  static PowerScale parse(String stored) {
    final text = stored.toLowerCase();
    if (text.startsWith('db')) return decibelAboveNight;
    if (text.startsWith('z')) return nightUnits;
    return log;
  }
}

List<List<double>> scaleForDisplay(
  List<List<double>> density,
  PowerScale scale,
  NightBaseline baseline,
) {
  return [
    for (var row = 0; row < density.length; row++)
      () {
        final level = row < baseline.median.length ? baseline.median[row] : 0.0;
        final spread = row < baseline.spread.length ? baseline.spread[row] : 1.0;
        final (offset, gain) = switch (scale) {
          PowerScale.log => (0.0, 1.0),
          PowerScale.decibelAboveNight => (level, 10.0),
          PowerScale.nightUnits => (level, 1 / spread),
        };
        return [for (final v in density[row]) (_log10(v) - offset) * gain];
      }(),
  ];
}

/// Centred running median over [width] values (made odd); the window shrinks
/// at both ends.
List<double> runningMedian(List<double> values, int width) {
  final reach = width ~/ 2;
  if (reach < 1) return List.of(values);
  return [
    for (var i = 0; i < values.length; i++)
      quantileOfSorted(
        values.sublist(math.max(0, i - reach), math.min(values.length, i + reach + 1))..sort(),
        0.5,
      ),
  ];
}
