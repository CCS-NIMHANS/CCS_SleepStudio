import 'dart:convert';

import 'package:ccs_sleep_studio/src/hypnogram_formats.dart';
import 'package:ccs_sleep_studio/src/models.dart';
import 'package:flutter_test/flutter_test.dart';

const night = [
  SleepStage.wake,
  SleepStage.n1,
  SleepStage.unknown,
  SleepStage.n2,
  SleepStage.n3,
  SleepStage.rem,
];

void main() {
  test('stage names and numbers', () {
    expect([' w ', 'S4', 'rem', '5', 'n2', 'MT', '7', ''].map(stageFromText), [
      SleepStage.wake,
      SleepStage.n3,
      SleepStage.rem,
      SleepStage.rem,
      SleepStage.n2,
      SleepStage.unknown,
      SleepStage.unknown,
      SleepStage.unknown,
    ]);
  });

  test('written files read back the same, with gaps kept as gaps', () {
    for (final table in [EpochTable.yasa, EpochTable.sleeptrip, EpochTable.vis]) {
      expect(table.read(table.write(night, 30)), night, reason: table.name);
    }
    expect(EpochTable.yasa.write(night, 30).split('\n')[2], 'Uns');
    expect(() => EpochTable.gssc.write(night, 30), throwsUnsupportedError);
  });

  test('files of other programs', () {
    expect(EpochTable.vis.read('* comment\r\n0\r\n2 x\r\n4\r\n8\r\n'),
        [SleepStage.wake, SleepStage.n2, SleepStage.n3, SleepStage.unknown]);
    expect(EpochTable.sleepyland.read('onset\tstage\n0\tW\n30\tR\n'), [SleepStage.wake, SleepStage.rem]);
    expect(EpochTable.gssc.read('Epoch,Start,Stage\n1,0,0\n2,30,4\n3,60,9\n'),
        [SleepStage.wake, SleepStage.rem, SleepStage.unknown]);
    expect(() => EpochTable.sleeptrip.read('epoch,start\n1,0\n'), throwsFormatException);
  });

  test('JSON keeps stages, confidence, probabilities and events', () {
    final text = encodeScoringJson(
      night,
      30,
      uncertain: [false, true, false, false, false, false],
      confidence: [0.9, null, null, null, null, null],
      probabilities: [
        {SleepStage.wake: 0.9, SleepStage.rem: 0.1},
        ...List.filled(5, const <SleepStage, double>{}),
      ],
      events: const [
        ScoredEvent(digit: 3, key: 'F3', label: 'Spindle', startSec: 95, endSec: 96, channel: 'C3', type: 'Quick'),
      ],
    );
    final data = decodeScoringJson(text);
    expect(data.stages, night);
    expect(data.confidence.take(3), [0.9, 0, null]);
    expect(data.probabilities.first, {SleepStage.wake: 0.9, SleepStage.rem: 0.1});
    final event = decodeScoringEvents(text).single;
    expect((event.label, event.channel, event.type, event.startSec), ('Spindle', 'C3', 'Quick', 95.0));
    // Field names that other programs rely on.
    final epoch = ((jsonDecode(text) as List).first as List)[1] as Map;
    expect(epoch.keys, containsAll(['epoch', 'start', 'end', 'stage', 'digit', 'confidence', 'channels', 'clean', 'source']));
    expect((epoch['stage'], epoch['digit'], epoch['end']), ('N1', -1, 60.0));
  });

  test('a night is cut or filled to the length of the recording', () {
    final data = HypnogramData(night);
    expect(data.fitted(2).stages.length, 2);
    expect(data.fitted(8).stages.skip(6), everyElement(SleepStage.unknown));
    expect(HypnogramData(const []).fitted(0).stages, [SleepStage.unknown]);
    expect(decodeScoringJson('{}').stages, isEmpty);
  });

  test('SleepTrip events', () {
    final events = decodeSleeptripEvents('event\tstart\tstop\tduration\tchannel\nspindle\t1.5\t2.5\t1\tC3\nso\t3\t2\t1\tC3\nso\t4\t5\t1\t\n');
    expect(events.map((e) => (e.label, e.digit, e.channel)), [('spindle', 1, 'C3'), ('so', 2, null)]);
    expect(() => decodeSleeptripEvents('a,b\n'), throwsFormatException);
  });
}
