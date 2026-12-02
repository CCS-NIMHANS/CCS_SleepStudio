import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:ccs_sleep_studio/src/cardiac_analysis.dart';
import 'package:ccs_sleep_studio/src/models.dart';

void main() {
  group('AasmCardiacAnalyzer and Arrhythmia Analysis', () {
    test('detects normal sinus rhythm without arrhythmias', () {
      const sampleRate = 200.0;
      // 60 beats at 1.0 s interval (60 bpm)
      final ecg = <double>[];
      for (var b = 0; b < 60; b++) {
        // 200 samples per beat
        for (var i = 0; i < 200; i++) {
          final t = i / sampleRate;
          // Simulated QRS spike around 50 ms
          if (i == 50) {
            ecg.add(1.5);
          } else if (i == 48 || i == 52) {
            ecg.add(-0.3);
          } else {
            ecg.add(0.02 * math.sin(2 * math.pi * 1.0 * t));
          }
        }
      }

      final result = AasmCardiacAnalyzer.analyze(
        ecgSamples: ecg,
        sampleRate: sampleRate,
        includeArrhythmias: true,
        channelName: 'ECG',
      );

      expect(result.totalBeats, greaterThanOrEqualTo(50));
      expect(result.overallMeanHr, closeTo(60.0, 5.0));
      expect(result.asystoleEvents, isEmpty);
      expect(result.bradycardiaEvents, isEmpty);
      expect(result.tachycardiaEvents, isEmpty);
      expect(result.arrhythmiaEvents, isEmpty);
    });

    test('detects asystole and premature ventricular beats (PVCs)', () {
      const sampleRate = 200.0;
      final ecg = <double>[];

      // 10 normal beats at 1s interval (200 samples)
      for (var b = 0; b < 10; b++) {
        for (var i = 0; i < 200; i++) {
          ecg.add(i == 50 ? 1.5 : (i == 48 || i == 52 ? -0.3 : 0.0));
        }
      }

      // 1 premature beat at 500 ms (100 samples) with compensatory pause (300 samples)
      // Premature wide beat (PVC)
      for (var i = 0; i < 100; i++) {
        // Wide QRS: spike spanning multiple samples
        if (i >= 40 && i <= 65) {
          ecg.add(1.2 * math.sin((i - 40) / 25.0 * math.pi));
        } else {
          ecg.add(0.0);
        }
      }
      for (var i = 0; i < 300; i++) {
        ecg.add(0.0);
      }

      // 10 more normal beats
      for (var b = 0; b < 10; b++) {
        for (var i = 0; i < 200; i++) {
          ecg.add(i == 50 ? 1.5 : (i == 48 || i == 52 ? -0.3 : 0.0));
        }
      }

      // Asystole pause: 4.0 seconds flat (800 samples)
      for (var i = 0; i < 800; i++) {
        ecg.add(0.0);
      }

      // 5 trailing beats
      for (var b = 0; b < 5; b++) {
        for (var i = 0; i < 200; i++) {
          ecg.add(i == 50 ? 1.5 : (i == 48 || i == 52 ? -0.3 : 0.0));
        }
      }

      final result = AasmCardiacAnalyzer.analyze(
        ecgSamples: ecg,
        sampleRate: sampleRate,
        asystoleThresholdSec: 3.0,
        includeArrhythmias: true,
        channelName: 'ECG',
      );

      expect(result.asystoleEvents.length, greaterThanOrEqualTo(1));
      expect(result.longestPauseSec, greaterThanOrEqualTo(3.5));
      expect(result.allEvents, isNotEmpty);
    });
  });

  group('Adaptive R-peak detection and ectopic classification', () {
    const fs = 250.0;

    // Builds an ECG from beat times (s) and per-beat shape (narrow/wide).
    List<double> synth(List<double> beatTimes, List<bool> wide,
        {double seconds = 0, List<List<double>> bursts = const []}) {
      final n = ((seconds > 0 ? seconds : beatTimes.last + 2) * fs).round();
      final x = List<double>.filled(n, 0.0);
      for (var i = 0; i < n; i++) {
        x[i] = 0.03 * math.sin(2 * math.pi * 0.25 * i / fs);
      }
      for (var b = 0; b < beatTimes.length; b++) {
        final c = beatTimes[b] * fs;
        final sigma = wide[b] ? 0.030 * fs : 0.010 * fs;
        final amp = wide[b] ? -2.2 : 1.2;
        for (var i = math.max(0, (c - 6 * sigma).round());
            i < math.min(n, (c + 6 * sigma).round());
            i++) {
          final d = (i - c) / sigma;
          x[i] += amp * math.exp(-0.5 * d * d);
          // T wave
          final dt = (i - (c + 0.28 * fs)) / (0.04 * fs);
          x[i] += (wide[b] ? -0.2 : 0.25) * math.exp(-0.5 * dt * dt);
        }
      }
      for (final bu in bursts) {
        for (var i = (bu[0] * fs).round(); i < (bu[1] * fs).round() && i < n; i++) {
          x[i] += bu[2] * math.sin(2 * math.pi * 20 * i / fs);
        }
      }
      return x;
    }

    test('premature narrow beat with sinus shape is a PAC, not a PVC', () {
      final t = <double>[];
      var cur = 1.0;
      for (var k = 0; k < 60; k++) {
        t.add(cur);
        cur += (k == 30) ? 0.6 : 1.0; // one early, non-compensated beat
      }
      final ecg = synth(t, List<bool>.filled(t.length, false));
      final r = AasmCardiacAnalyzer.analyze(
          ecgSamples: ecg, sampleRate: fs, channelName: 'ECG');
      expect(r.pacEvents.length, 1);
      expect(r.pvcEvents, isEmpty);
    });

    test('premature wide inverted beat is a PVC, not a PAC', () {
      final t = <double>[];
      final w = <bool>[];
      var cur = 1.0;
      for (var k = 0; k < 60; k++) {
        t.add(cur);
        w.add(k == 31);
        cur += (k == 30) ? 0.55 : (k == 31 ? 1.45 : 1.0); // compensatory pause
      }
      final ecg = synth(t, w);
      final r = AasmCardiacAnalyzer.analyze(
          ecgSamples: ecg, sampleRate: fs, channelName: 'ECG');
      expect(r.pvcEvents.length, 1);
      expect(r.pacEvents, isEmpty);
    });

    test('T waves are not counted as extra beats', () {
      final t = [for (var k = 0; k < 80; k++) 1.0 + 0.8 * k];
      final ecg = synth(t, List<bool>.filled(t.length, false));
      final peaks = AasmCardiacAnalyzer.detectRPeaks(ecg, fs);
      expect((peaks.length - 80).abs() <= 1, true);
    });

    test('detector re-acquires after a high-amplitude artefact burst', () {
      final t = [for (var k = 0; k < 100; k++) 1.0 + 0.8 * k];
      final ecg = synth(t, List<bool>.filled(t.length, false),
          bursts: [
            [30.0, 34.0, 12.0]
          ]);
      final peaks = AasmCardiacAnalyzer.detectRPeaks(ecg, fs);
      // beats after the burst (t > 36 s) must still be found
      final late = peaks.where((p) => p / fs > 36.0).length;
      final expected = t.where((x) => x > 36.0).length;
      expect(late >= expected - 2, true);
    });

    test('asystole pause of >= 3 s is reported', () {
      final t = <double>[];
      var cur = 1.0;
      for (var k = 0; k < 40; k++) {
        t.add(cur);
        cur += (k == 20) ? 3.6 : 0.9;
      }
      final ecg = synth(t, List<bool>.filled(t.length, false));
      final r = AasmCardiacAnalyzer.analyze(
          ecgSamples: ecg, sampleRate: fs, channelName: 'ECG');
      expect(r.asystoleEvents.length, 1);
    });
  });
}
