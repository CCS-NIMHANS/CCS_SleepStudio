import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ccs_sleep_studio/src/display_dsp.dart';
import 'package:ccs_sleep_studio/src/epoch_panels.dart';
import 'package:ccs_sleep_studio/src/iir_filters.dart';
import 'package:flutter_test/flutter_test.dart';

import 'display_dsp_reference.dart';

List<double> sine(double hz, double amplitude, double rate, double seconds) => List.generate(
      (rate * seconds).round(),
      (i) => amplitude * math.sin(2 * math.pi * hz * i / rate),
    );

void main() {
  test('Fourier transform and its inverse agree with the definition', () {
    final random = math.Random(1);
    const n = 32;
    final x = [for (var i = 0; i < n; i++) random.nextDouble()];
    final re = Float64List.fromList(x), im = Float64List(n);
    final plan = FourierPlan(n)..forward(re, im);
    for (final k in [0, 1, 7, 16, 31]) {
      var sumRe = 0.0, sumIm = 0.0;
      for (var i = 0; i < n; i++) {
        sumRe += x[i] * math.cos(2 * math.pi * k * i / n);
        sumIm -= x[i] * math.sin(2 * math.pi * k * i / n);
      }
      expect(re[k], closeTo(sumRe, 1e-12));
      expect(im[k], closeTo(sumIm, 1e-12));
    }
    plan.inverse(re, im);
    for (var i = 0; i < n; i++) {
      expect(re[i], closeTo(x[i], 1e-12));
    }
  });

  test('area under the spectrum is the power of the signal', () {
    final s = spectrumOf(sine(10, 20, 200, 30), 200);
    final width = s.frequencies[1] - s.frequencies[0];
    expect(s.density.reduce((a, b) => a + b) * width, closeTo(200, 2)); // amplitude^2 / 2
    final top = s.density.indexOf(s.density.reduce(math.max));
    expect(s.frequencies[top], closeTo(10, width));
  });

  test('night spectra have a row per epoch, also for the incomplete last one', () {
    final night = nightSpectra([...sine(2, 20, 100, 60), ...sine(12, 20, 100, 15)], 100, 30);
    expect(night.epochs.length, 3);
    final slow = night.bandMean(0.5, 4);
    expect(slow[0], greaterThan(100 * slow[2]));
  });

  test('wavelet and Welch densities are on the same scale', () {
    final random = math.Random(3);
    final noise = [for (var i = 0; i < 6000; i++) random.nextDouble() - 0.5];
    final welch = spectrumOf(noise, 100).between(5, 40).density;
    final wavelet = waveletDensity(noise, 100, frequencyGrid(5, 40, 20));
    double mean(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;
    expect(mean(wavelet.map(mean)) / mean(welch), closeTo(1, 0.1));
  });

  test('display scales', () {
    const baseline = NightBaseline([1, 1], [0.5, 0.5]);
    final power = [
      [10.0, 100.0],
      [10.0, 1000.0],
    ];
    expect(scaleForDisplay(power, PowerScale.log, baseline)[0][1], closeTo(2, 1e-12));
    expect(scaleForDisplay(power, PowerScale.decibelAboveNight, baseline)[0][1], closeTo(10, 1e-12));
    expect(scaleForDisplay(power, PowerScale.nightUnits, baseline)[1][1], closeTo(4, 1e-12));
    expect(PowerScale.parse('L2-Normalized Power'), PowerScale.log);
    expect(PowerScale.parse('dB (median baseline)'), PowerScale.decibelAboveNight);
  });

  test('1/f removal flattens a power law and keeps a peak', () {
    final points = [
      for (var hz = 1.0; hz <= 40; hz++) Offset(hz, 1000 / (hz * hz) * (hz == 13 ? 10 : 1)),
    ];
    final (curve, unit) = spectrumForDisplay(points, '1/f Removed');
    expect(unit, contains('1/f'));
    expect(curve.reduce((a, b) => a.dy > b.dy ? a : b).dx, 13);
    expect(curve.where((p) => p.dx != 13).map((p) => p.dy.abs()).reduce(math.max), lessThan(1));
  });

  test('1/f removal excludes low-pass filter roll-off from the fit', () {
    final sections = butterworth(FilterSide.keepBelow, 4, 35, 128);
    double powerGain(double hz) =>
        math.pow(sections.fold(1.0, (g, s) => g * s.gainAt(hz, 128)), 4).toDouble();
    final points = [
      for (var hz = 4.0; hz <= 45; hz++)
        Offset(hz, 1000 / (hz * hz) * (hz == 13 ? 10 : 1) * powerGain(hz)),
    ];
    final (curve, unit) = spectrumForDisplay(points, '1/f Removed', lpCutoff: 35.0);
    expect(unit, contains('1/f'));
    expect(curve.reduce((a, b) => a.dy > b.dy ? a : b).dx, 13);
    expect(
      curve
          .where((p) => p.dx <= 29 && p.dx != 13)
          .map((p) => p.dy.abs())
          .reduce(math.max),
      lessThan(1),
    );
  });

  test('1/f removal excludes notch filter dip from the fit', () {
    final points = [
      for (var hz = 4.0; hz <= 60; hz++)
        Offset(hz, 1000 / (hz * hz) * (hz >= 48 && hz <= 52 ? 1e-4 : 1)),
    ];
    final (curve, unit) = spectrumForDisplay(points, '1/f Removed', notchCutoff: 50.0);
    expect(unit, contains('1/f'));
    expect(
      curve
          .where((p) => (p.dx - 50).abs() > 3)
          .map((p) => p.dy.abs())
          .reduce(math.max),
      lessThan(0.5),
    );
  });

  test('two passes of a Butterworth filter are 3 dB down at the cut-off', () {
    for (final side in FilterSide.values) {
      for (final order in [1, 2, 3, 4, 5, 8]) {
        final sections = butterworth(side, order, 35, 250);
        double gain(double hz) =>
            math.pow(sections.fold(1.0, (g, s) => g * s.gainAt(hz, 250)), 2).toDouble();
        expect(gain(35), closeTo(math.sqrt1_2, 0.02), reason: '$side $order');
        expect(gain(side == FilterSide.keepBelow ? 0.001 : 124.9), closeTo(1, 1e-3));
      }
    }
  });

  test('the notch removes mains and keeps the rest', () {
    final clean = sine(10, 20, 250, 20);
    final mains = sine(50, 30, 250, 20);
    final out = zeroPhase([for (var i = 0; i < clean.length; i++) clean[i] + mains[i]], notch(50, 250));
    for (var i = 1250; i < 3750; i++) {
      expect(out[i], closeTo(clean[i], 0.2));
    }
  });

  test('a slow drift does not disturb the high-pass filter at the edges', () {
    final out = zeroPhase([for (var i = 0; i < 5000; i++) 50 + 0.001 * i], butterworth(FilterSide.keepAbove, 4, 0.3, 250));
    expect(out.map((v) => v.abs()).reduce(math.max), lessThan(1));
    expect(out.every((v) => v.isFinite), isTrue);
  });

  test('reference values from SciPy 1.18 (welch, sosfiltfilt)', () {
    // Signal: x[i] = sin(0.3 i) + 0.5 cos(1.1 i) + 0.01 i, 256 samples, 64 Hz.
    final x = [for (var i = 0; i < 256; i++) math.sin(0.3 * i) + 0.5 * math.cos(1.1 * i) + 0.01 * i];
    final density = spectrumOf(x, 64).density;
    for (final (i, v) in welchReference.indexed) {
      expect(density[i], closeTo(v, 1e-10));
    }
    final low = zeroPhase(x, butterworth(FilterSide.keepBelow, 4, 8, 64));
    for (final (i, v) in lowpassReference.indexed) {
      expect(low[100 + i], closeTo(v, 1e-6));
    }
  });

  test('dpssTapers are orthonormal', () {
    final tapers = dpssTapers(256, 4.0, 5);
    expect(tapers.length, 5);
    for (var i = 0; i < tapers.length; i++) {
      for (var j = i; j < tapers.length; j++) {
        var dot = 0.0;
        for (var k = 0; k < 256; k++) {
          dot += tapers[i][k] * tapers[j][k];
        }
        expect(dot, closeTo(i == j ? 1.0 : 0.0, 1e-6), reason: '($i, $j)');
      }
    }
  });

  test('multitaperSpectrumOf conserves power and locates sine peak', () {
    final s = multitaperSpectrumOf(sine(12, 20, 128, 16), 128, timeHalfBandwidth: 4.0);
    final width = s.frequencies[1] - s.frequencies[0];
    final area = s.density.reduce((a, b) => a + b) * width;
    expect(area, closeTo(200, 15)); // amplitude^2 / 2
    final peakIdx = s.density.indexOf(s.density.reduce(math.max));
    expect(s.frequencies[peakIdx], closeTo(12, 0.5));

    final random = math.Random(11);
    final noise = [for (var i = 0; i < 4096; i++) random.nextDouble() - 0.5];
    final welch = spectrumOf(noise, 128).between(5, 45).density;
    final mt = multitaperSpectrumOf(noise, 128).between(5, 45).density;
    double mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;
    expect(mean(mt) / mean(welch), closeTo(1.0, 0.15));
  });

  test('WelchEstimator supports custom window and overlap', () {
    final sig = sine(10, 10, 128, 30);
    final s = spectrumOf(sig, 128, segmentSeconds: 2, overlap: 0.75);
    final width = s.frequencies[1] - s.frequencies[0];
    expect(s.density.reduce((a, b) => a + b) * width, closeTo(50, 2));
    final peakIdx = s.density.indexOf(s.density.reduce(math.max));
    expect(s.frequencies[peakIdx], closeTo(10, width));
  });

  test('smoothSpectrum preserves peak frequency and reduces variance', () {
    final random = math.Random(7);
    final noisy = [
      for (var hz = 4.0; hz <= 40.0; hz += 0.25)
        Offset(hz, (hz == 13.0 ? 20.0 : 0.0) + (random.nextDouble() - 0.5) * 4.0),
    ];
    final smoothed = smoothSpectrum(noisy, 1.5);
    expect(smoothed.length, noisy.length);
    final peak = smoothed.reduce((a, b) => a.dy > b.dy ? a : b);
    expect(peak.dx, closeTo(13.0, 0.5));
    double variance(List<Offset> pts) {
      final tail = pts.where((p) => p.dx > 20).map((p) => p.dy).toList();
      final m = tail.reduce((a, b) => a + b) / tail.length;
      return tail.fold(0.0, (s, v) => s + (v - m) * (v - m)) / tail.length;
    }
    expect(variance(smoothed), lessThan(variance(noisy) * 0.4));
  });

  test('averageSpectra averages densities bin-by-bin', () {
    const a = PowerSpectrum([1, 2, 3], [10, 20, 30]);
    const b = PowerSpectrum([1, 2, 3], [30, 40, 50]);
    final avg = averageSpectra([a, b]);
    expect(avg.frequencies, [1, 2, 3]);
    expect(avg.density, [20, 30, 40]);
  });
}
