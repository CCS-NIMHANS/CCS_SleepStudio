import 'dart:math' as math;

import 'package:ccs_sleep_studio/src/event_detection_dialog.dart';
import 'package:ccs_sleep_studio/src/event_detectors.dart';
import 'package:ccs_sleep_studio/src/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const rate = 200.0;

/// Five minutes of background: slow activity and noise.
List<double> background() {
  final random = math.Random(42);
  return List.generate(
    (300 * rate).round(),
    (i) => 10 * math.sin(2 * math.pi * i / rate) + 8 * (random.nextDouble() - 0.5),
  );
}

/// Adds [wave] (time in s from 0 to 1) to [signal] over [from], [from]+[seconds].
void add(List<double> signal, double from, double seconds, double Function(double share) wave) {
  final first = (from * rate).round(), count = (seconds * rate).round();
  for (var i = 0; i < count; i++) {
    signal[first + i] += wave(i / count);
  }
}

void main() {
  test('finds spindles where they are, and nothing else', () {
    final signal = background();
    for (final (at, hz) in [(60.0, 12.5), (120.0, 13.0), (200.0, 14.0)]) {
      add(signal, at, 1.2, (s) => 25 * math.sin(math.pi * s) * math.sin(2 * math.pi * hz * 1.2 * s));
    }
    final found = findSpindles(signal, rate);
    expect(found.length, 3);
    for (final (event, at) in [(found[0], 60), (found[1], 120), (found[2], 200)]) {
      expect(event.$1, inInclusiveRange(at - 0.2, at + 0.5));
      expect(event.$2, inInclusiveRange(at + 0.7, at + 1.4));
    }
  });

  test('respects the samples to use and the size limit', () {
    final signal = background();
    add(signal, 60, 1.2, (s) => 25 * math.sin(math.pi * s) * math.sin(2 * math.pi * 15.6 * s));
    expect(findSpindles(signal, rate, use: (i) => i > 100 * rate), isEmpty);
    expect(findSpindles(signal, rate, rules: const SpindleRules(minPeakToPeakUv: 100)), isEmpty);
    expect(findSpindles(const [1, 2, 3], rate), isEmpty);
  });

  test('finds an isolated K-complex but not a train of slow waves', () {
    final random = math.Random(5);
    final signal = [for (var i = 0; i < 300 * rate; i++) 6 * (random.nextDouble() - 0.5)];
    double kComplex(double s) => s < 0.4 ? -90 * math.sin(math.pi * s / 0.4) : 60 * math.sin(math.pi * (s - 0.4) / 0.6);
    add(signal, 50, 1, kComplex);
    for (var wave = 0; wave < 12; wave++) {
      add(signal, 150.0 + wave, 1, kComplex);
    }
    final found = findKComplexes(signal, rate);
    expect(found.where((e) => e.$1 > 49 && e.$2 < 52).length, 1);
    expect(found.where((e) => e.$1 > 151 && e.$2 < 161), isEmpty);
  });

  testWidgets('the dialog returns the chosen settings', (tester) async {
    tester.view
      ..physicalSize = const Size(1200, 1000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DetectionRequest? request;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => request = await askForDetection(
              context,
              kind: DetectorKind.spindle,
              channels: const ['EOG L', 'C4-M1'],
              scored: true,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Shortest'), '9');
    await tester.tap(find.text('Find'));
    await tester.pumpAndSettle();
    expect(request, isNull); // out of range: the dialog stays open
    await tester.enterText(find.widgetWithText(TextField, 'Shortest'), '0.4');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'N3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find'));
    await tester.pumpAndSettle();
    expect(request!.channel, 'C4-M1');
    expect(request!.digit, 3);
    expect(request!.stages, {SleepStage.n2});
    expect(request!.spindle.minSeconds, 0.4);
  });
}
