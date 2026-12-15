import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ccs_sleep_studio/src/batch_helpers.dart';

String _p(String a, String b) => '$a${Platform.pathSeparator}$b';

void main() {
  late Directory root;
  late Directory recDir;
  late Directory scoringDir;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ccs_batch_scoring_match_');
    recDir = Directory(_p(root.path, 'recordings'))..createSync();
    scoringDir = Directory(_p(root.path, 'scorings'))..createSync();
  });

  tearDown(() async {
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  test('matches _scored.edf in custom folder with explicit .edf postfix', () {
    final eeg = File(_p(recDir.path, 'CNT_MID_NC_Nap-005-1_D_FA7311Q5_1-1+.edf'))
      ..writeAsStringSync('edf');
    final scored = File(
      _p(scoringDir.path, 'CNT_MID_NC_Nap-005-1_D_FA7311Q5_1-1+_scored.edf'),
    )..writeAsStringSync('edf+');

    final found = findBatchScoringForRecording(
      eegPath: eeg.path,
      postfix: '_scored.edf',
      customFolder: scoringDir.path,
    );
    expect(found, scored.path);
  });

  test('matches _scored.edf with postfix without extension', () {
    final eeg = File(_p(recDir.path, 'subj01.edf'))..writeAsStringSync('edf');
    final scored = File(_p(scoringDir.path, 'subj01_scored.edf'))
      ..writeAsStringSync('edf+');

    final found = findBatchScoringForRecording(
      eegPath: eeg.path,
      postfix: '_scored',
      customFolder: scoringDir.path,
    );
    expect(found, scored.path);
  });

  test('matches all supported non-JSON scoring extensions', () {
    for (final ext in ['txt', 'csv', 'vis', 'annot', 'esrc', 'esedb', 'ccsscoring', 'json']) {
      final sub = Directory(_p(root.path, 'case_$ext'))..createSync();
      final eeg = File(_p(sub.path, 'night1.edf'))..writeAsStringSync('edf');
      final scoring = File(_p(sub.path, 'night1_scoring.$ext'))
        ..writeAsStringSync('scoring');

      final found = findBatchScoringForRecording(eegPath: eeg.path);
      expect(found, scoring.path, reason: 'Failed for .$ext');
    }
  });

  test('never matches the raw recording, cleaned EDF, or sibling EEG', () {
    final eeg = File(_p(recDir.path, 'subjA.edf'))..writeAsStringSync('edf');
    File(_p(recDir.path, 'subjA_clean.edf')).writeAsStringSync('clean');
    File(_p(recDir.path, 'subjA_stimclean.edf')).writeAsStringSync('clean');
    File(_p(recDir.path, 'subjA_night2.edf')).writeAsStringSync('sibling');

    expect(findBatchScoringForRecording(eegPath: eeg.path), isEmpty);

    final hypno = File(_p(recDir.path, 'subjA-Hypnogram.edf'))
      ..writeAsStringSync('hypno');
    expect(findBatchScoringForRecording(eegPath: eeg.path), hypno.path);
  });

  test('skips analysis JSON artifacts when scanning directory', () {
    final eeg = File(_p(recDir.path, 'subjB.edf'))..writeAsStringSync('edf');
    File(_p(recDir.path, 'subjB_config.json')).writeAsStringSync('{}');
    File(_p(recDir.path, 'subjB_analyse_core.json')).writeAsStringSync('{}');
    File(_p(recDir.path, 'subjB_respiratory.json')).writeAsStringSync('{}');
    File(_p(recDir.path, 'subjB_plm.json')).writeAsStringSync('{}');
    File(_p(recDir.path, 'subjB_cap.json')).writeAsStringSync('{}');

    expect(findBatchScoringForRecording(eegPath: eeg.path), isEmpty);
  });

  test('matches base stem when recording is preprocessed', () {
    final cleanEeg = File(_p(recDir.path, 'subjC_clean.edf'))
      ..writeAsStringSync('clean');
    final scored = File(_p(scoringDir.path, 'subjC_scored.edf'))
      ..writeAsStringSync('edf+');

    final found = findBatchScoringForRecording(
      eegPath: cleanEeg.path,
      postfix: '_scored.edf',
      customFolder: scoringDir.path,
    );
    expect(found, scored.path);
  });

  test('matches even when input eegPath uses forward slashes', () {
    final eeg = File(_p(recDir.path, 'subjD.edf'))..writeAsStringSync('edf');
    final scored = File(_p(scoringDir.path, 'subjD_scored.edf'))
      ..writeAsStringSync('edf+');

    final forwardEegPath = eeg.path.replaceAll(r'\', '/');
    final found = findBatchScoringForRecording(
      eegPath: forwardEegPath,
      postfix: '_scored.edf',
      customFolder: scoringDir.path.replaceAll(r'\', '/'),
    );
    expect(
      found.replaceAll(r'\', '/'),
      scored.path.replaceAll(r'\', '/'),
    );
  });
}
