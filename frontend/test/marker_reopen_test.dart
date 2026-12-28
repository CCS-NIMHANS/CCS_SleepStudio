import 'dart:convert';
import 'dart:io';

import 'package:ccs_sleep_studio/src/event_detectors.dart';
import 'package:ccs_sleep_studio/src/marker_io.dart';
import 'package:ccs_sleep_studio/src/models.dart';
import 'package:ccs_sleep_studio/src/scoring_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// Markers must survive saving and reopening a recording in the viewer.
void main() {
  late Directory folder;
  late String recording;
  final stages = List.filled(20, SleepStage.n2);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('ccs_markers_');
    recording = '${folder.path}/night.edf';
  });
  tearDown(() => folder.deleteSync(recursive: true));

  (int, String, String, double, double, String?, String) facts(ScoredEvent e) =>
      (e.digit, e.key, e.label, e.startSec, e.endSec, e.channel, e.type);

  Future<void> save(List<ScoredEvent> events) => autoSaveScoring(recording, stages, 30, events: events);

  const byHand = [
    ScoredEvent(digit: 0, key: 'A', label: 'Artifact', startSec: 0, endSec: 4),
    ScoredEvent(digit: 1, key: 'F1', label: 'Arousal', startSec: 100, endSec: 105),
    ScoredEvent(digit: 11, key: 'F11', label: 'K-Complex', startSec: 120, endSec: 121, channel: 'C4'),
    ScoredEvent(digit: 1, key: 'F1', label: 'Arousal', startSec: 210, endSec: 210),
    ScoredEvent(digit: 11, key: 'F11', label: 'K-Complex', startSec: 220, endSec: 220),
  ];

  test('markers placed by hand survive two detections, saving and reopening', () async {
    List<ScoredEvent> detect(List<ScoredEvent> current) => mergeScoredEvents([
      for (final e in current)
        if (!isDetectedEvent(e, 'K-Complex')) e,
      const ScoredEvent(
        digit: 1, key: 'F1', label: 'K-Complex (C4)', startSec: 104.5, endSec: 105.5,
        channel: 'C4', type: 'K-Complex Detector',
      ),
    ]);

    var events = detect(detect(byHand));
    expect(events, hasLength(byHand.length + 1));
    // Reopen and save again several times: nothing may drift.
    for (var round = 0; round < 3; round++) {
      await save(events);
      final reopened = await tryLoadAllMarkers(recording);
      expect(reopened.map(facts).toSet(), events.map(facts).toSet(), reason: 'viewer, round $round');
      expect(reopened, hasLength(events.length));
      final report = await tryLoadAutoEvents(recording);
      expect(report.map(facts).toSet(), events.map(facts).toSet(), reason: 'report, round $round');
      events = detect(reopened);
    }
  });

  test('markers with the same name and start are all kept', () async {
    const events = [
      ScoredEvent(digit: 6, key: 'F6', label: 'Desaturation', startSec: 50, endSec: 60),
      ScoredEvent(digit: 6, key: 'F6', label: 'Desaturation', startSec: 50, endSec: 70, channel: 'SpO2'),
    ];
    await save(events);
    expect(await tryLoadAllMarkers(recording), hasLength(2));
  });

  test('files with the other field names are read', () async {
    File('${folder.path}/night_events.json').writeAsStringSync(jsonEncode({
      'events': [for (final e in byHand) e.toJson()],
    }));
    expect((await tryLoadAllMarkers(recording)).map(facts).toSet(), byHand.map(facts).toSet());
  });

  test('epochs are not mistaken for markers', () async {
    File('${folder.path}/night.json').writeAsStringSync(jsonEncode([
      {'epoch': 1, 'start': 0, 'end': 30, 'stage': 'N2', 'digit': 2},
      {'epoch': 2, 'start': 30, 'end': 60, 'stage': null, 'digit': null},
    ]));
    expect(await tryLoadAllMarkers(recording), isEmpty);
  });

  test('imported markers get a number, saved ones keep theirs', () async {
    await save(byHand);
    File('${folder.path}/night.csv').writeAsStringSync('onset,duration,description\n300,2,Arousal\n310,2,Lights off\n');
    final events = await tryLoadAllMarkers(recording);
    expect(events, hasLength(byHand.length + 2));
    expect(events.map(facts), containsAll(byHand.map(facts)));
    expect(events.firstWhere((e) => e.startSec == 300).digit, 1);
  });

  test('a point marker on an epoch border has an epoch', () {
    expect(byHand[3].epochs(30, 20), [7]);
  });

  test('a new analysis replaces its own detections and nothing else', () async {
    ScoredEvent spindle(double at) => ScoredEvent(
      digit: 8, key: 'F8', label: 'Spindle (C4 13.0Hz)', startSec: at, endSec: at + 1,
      channel: 'C4', type: 'AnalyseNidra Spindle',
    );
    const own = ScoredEvent(digit: 10, key: 'F10', label: 'Spindle', startSec: 400, endSec: 401);
    await save([...byHand, own, spindle(300), spindle(320)]);
    final results = File('${folder.path}/night_analyse_spindles.json');
    Future<List<double>> spindlesAfter(Set<String> redetected) async => [
      for (final e in await tryLoadAllMarkers(recording, redetected: redetected))
        if (e.label.startsWith('Spindle')) e.startSec,
    ];

    // No new results: keep what is saved.
    expect(await spindlesAfter({'Spindle'}), [300, 320, 400]);
    results.writeAsStringSync(jsonEncode({
      'Events': [
        {'Start': 300.2, 'End': 301.2, 'Channel': 'C4', 'Frequency': 13.0},
        {'Start': 340, 'End': 341, 'Channel': 'C4', 'Frequency': 13.0},
      ],
    }));
    // Opening the recording does not double a saved detection.
    expect(await spindlesAfter({}), [300, 320, 340, 400]);
    // After a new analysis its results count.
    expect(await spindlesAfter({'Spindle'}), [300.2, 340, 400]);
    final all = await tryLoadAllMarkers(recording, redetected: {'Spindle', 'SlowWave'});
    expect(all.map(facts), containsAll(byHand.map(facts)));
  });

  test('a night with many detections opens quickly', () async {
    final many = [
      for (var i = 0; i < 6000; i++)
        ScoredEvent(
          digit: 7, key: 'F7', label: 'SlowWave (C4 ${80 + i % 50}µV)', startSec: i * 4.0, endSec: i * 4.0 + 1,
          channel: 'C4', type: 'AnalyseNidra SlowWave',
        ),
    ];
    await save(many);
    File('${folder.path}/night_analyse_slow_waves.json').writeAsStringSync(jsonEncode({
      'Events': [for (final e in many) {'Start': e.startSec, 'End': e.endSec, 'Channel': 'C4', 'PTP': 80}],
    }));
    final watch = Stopwatch()..start();
    expect(await tryLoadAllMarkers(recording), hasLength(6000));
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
