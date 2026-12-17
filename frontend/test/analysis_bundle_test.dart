import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ccs_sleep_studio/src/analysis_bundle.dart';
import 'package:ccs_sleep_studio/src/analyse_options.dart';
import 'package:ccs_sleep_studio/src/marker_io.dart';
import 'package:ccs_sleep_studio/src/models.dart';
import 'package:ccs_sleep_studio/src/psg_report_data.dart';
import 'package:ccs_sleep_studio/src/regional_csv.dart';
import 'package:ccs_sleep_studio/src/rem_detection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Unified .ccsanalysis bundle', () {
    test('writes and incrementally updates sections without losing existing ones', () async {
      final temp = await Directory.systemTemp.createTemp('ccs_bundle_write_');
      try {
        final sep = Platform.pathSeparator;
        final edfPath = '${temp.path}${sep}AS_CNT_10_Night2.edf';
        await File(edfPath).writeAsString('');

        final bundlePath = await writeAnalysisSections(
          edfPath,
          {
            AnalysisSection.core: {'band_power': 1.23},
            AnalysisSection.spindles: {
              'Events': [
                {'Start': 10.0, 'End': 11.0, 'Channel': 'C3', 'Frequency': 13.5},
              ],
            },
          },
        );

        expect(bundlePath, '${temp.path}${sep}AS_CNT_10_Night2.ccsanalysis');
        expect(File(bundlePath).existsSync(), isTrue);

        // Update only CAP later: core and spindles must remain intact.
        await writeAnalysisSections(
          edfPath,
          {
            AnalysisSection.cap: {
              'summary': {'CAP_rate': 42.5},
              'a_phases': [],
              'sequences': [],
            },
          },
        );

        final bundle = await readAnalysisBundle(edfPath);
        expect(bundle, isNotNull);
        expect(bundle!['schema'], kAnalysisBundleSchema);
        expect(bundle['schema_version'], kAnalysisBundleSchemaVersion);
        final sections = bundle['sections'] as Map;
        expect((sections[AnalysisSection.core] as Map)['band_power'], 1.23);
        expect((sections[AnalysisSection.spindles] as Map)['Events'], hasLength(1));
        expect(((sections[AnalysisSection.cap] as Map)['summary'] as Map)['CAP_rate'], 42.5);

        expect(hasAnalysisSectionSync(edfPath, AnalysisSection.core), isTrue);
        expect(hasAnalysisSectionSync(edfPath, AnalysisSection.spindles), isTrue);
        expect(hasAnalysisSectionSync(edfPath, AnalysisSection.cap), isTrue);
        expect(hasAnalysisSectionSync(edfPath, AnalysisSection.plm), isFalse);
      } finally {
        await temp.delete(recursive: true);
      }
    });

    test('reads legacy folders seamlessly across all loaders without modifying files', () async {
      final temp = await Directory.systemTemp.createTemp('ccs_bundle_legacy_read_');
      try {
        final sep = Platform.pathSeparator;
        final edfPath = '${temp.path}${sep}night_old.edf';
        final stem = '${temp.path}${sep}night_old';
        await File(edfPath).writeAsString('');

        await File('${stem}_analyse_spindles.json').writeAsString(jsonEncode({
          'Events': [
            {'Start': 5.0, 'End': 6.0, 'Channel': 'C4', 'Frequency': 12.8},
          ],
        }));
        await File('${stem}_slow_waves.json').writeAsString(jsonEncode({
          'Events': [
            {'Start': 12.0, 'End': 13.2, 'Channel': 'F3', 'PTP': 95.0},
          ],
        }));
        await File('${stem}_rem.json').writeAsString(jsonEncode({
          'events': [
            {'start_sec': 30.0, 'duration_sec': 0.4, 'peak_amplitude_uv': 65.0},
          ],
        }));
        await File('${stem}_analyse_nlg.json').writeAsString(jsonEncode({
          'epoch_seconds': 30.0,
          'channels': {
            'C3': {
              'slow_wave': {
                'epoch_gain': [0.5, 0.7],
              },
            },
          },
        }));
        await File('$stem.ccsrespiratory').writeAsString(jsonEncode({
          'summary': {'AHI': 14.2},
          'flags': {'severity': 'Mild'},
        }));
        await File('${stem}_cap.json').writeAsString(jsonEncode({
          'summary': {'CAP_rate': 33.1},
          'a_phases': [],
          'sequences': [],
        }));

        final spindles = await loadAnalyseNidraSpindles(edfPath);
        expect(spindles, hasLength(1));
        expect(spindles.first.channel, 'C4');

        final slowWaves = await loadAnalyseNidraSlowWaves(edfPath);
        expect(slowWaves, hasLength(1));
        expect(slowWaves.first.channel, 'F3');

        final remEvents = await loadRemEvents(edfPath);
        expect(remEvents, hasLength(1));
        expect(remEvents.first.startSec, 30.0);

        final remReport = await loadRemReport(edfPath);
        expect(remReport, isNotNull);

        final nlg = await loadNlgOverlay(edfPath);
        expect(nlg, isNotNull);
        expect(nlg!.channels, ['C3']);
        expect(nlg.epochGain['slow_wave'], [0.5, 0.7]);

        final resp = await loadPsgReport(respiratoryReportPath(edfPath));
        expect(resp, isNotNull);
        expect((resp!['summary'] as Map)['AHI'], 14.2);

        final cap = await loadPsgReport(capReportPath(edfPath));
        expect(cap, isNotNull);
        expect((cap!['summary'] as Map)['CAP_rate'], 33.1);

        // Also test regional CSV compilation reading legacy companion files.
        final csvPath = '${stem}_analyse_regional.csv';
        await File(csvPath).writeAsString('Region,Sleep_Stage,Mean_Power\nFrontal,N2,10.5\n');
        final compiled = await compileRegionalCsvFiles([csvPath], appVersion: 'v1.0.0');
        expect(compiled, contains('CAP_rate'));
        expect(compiled, contains('33.100'));
        expect(compiled, contains('RESP_AHI'));
        expect(compiled, contains('14.200'));
      } finally {
        await temp.delete(recursive: true);
      }
    });

    test('auto-absorbs legacy duplicates into .ccsanalysis, verifies, and deletes obsolete files', () async {
      final temp = await Directory.systemTemp.createTemp('ccs_bundle_consolidate_');
      try {
        final sep = Platform.pathSeparator;
        final edfPath = '${temp.path}${sep}AS_CNT_10_Night2.edf';
        final stem = '${temp.path}${sep}AS_CNT_10_Night2';
        await File(edfPath).writeAsString('edf-bytes');

        // Intuitive/user files that MUST be preserved
        final keepConfig = File('$stem.ccsconfig')..writeAsStringSync('{"cfg":true}');
        final keepScoring = File('$stem.ccsscoring')..writeAsStringSync('[]');
        final keepAutoscore = File('${stem}_yasa_sleepgpt_scoring.json')..writeAsStringSync('[]');
        final keepCsv = File('${stem}_analyse_channel.csv')
          ..writeAsStringSync('Chan,Sleep_Stage,Power\nC3,N2,5.0\n');
        final keepPdf = File('$stem.report.pdf')..writeAsStringSync('%PDF');

        // All legacy / duplicate JSON sidecars to consolidate & delete
        final legacyFiles = <File>[
          File('${stem}_analyse_core.json')..writeAsStringSync(jsonEncode({'core': 1})),
          File('${stem}_analyse_pac.json')..writeAsStringSync(jsonEncode({'pac': 2})),
          File('${stem}_analyse_spindles.json')
            ..writeAsStringSync(jsonEncode({'Events': [{'Start': 1.0, 'End': 2.0}]})),
          File('${stem}_spindles.json')
            ..writeAsStringSync(jsonEncode({'Events': [{'Start': 1.0, 'End': 2.0}]})),
          File('$stem.ccsspindles')
            ..writeAsStringSync(jsonEncode({'Events': [{'Start': 1.0, 'End': 2.0}]})),
          File('${stem}_analyse_slow_waves.json')
            ..writeAsStringSync(jsonEncode({'Events': [{'Start': 3.0, 'End': 4.0}]})),
          File('${stem}_slow_waves.json')
            ..writeAsStringSync(jsonEncode({'Events': [{'Start': 3.0, 'End': 4.0}]})),
          File('$stem.ccsslowwaves')
            ..writeAsStringSync(jsonEncode({'Events': [{'Start': 3.0, 'End': 4.0}]})),
          File('${stem}_analyse_nlg.json')
            ..writeAsStringSync(jsonEncode({
              'epoch_seconds': 30,
              'channels': {
                'C3': {
                  'slow_wave': {'epoch_gain': [1.2, 1.4]},
                },
              },
            })),
          File('$stem.ccscap')..writeAsStringSync(jsonEncode({'summary': {'CAP_rate': 25.0}})),
          File('$stem.ccsrem')..writeAsStringSync(jsonEncode({'events': []})),
          File('${stem}_rem.json')..writeAsStringSync(jsonEncode({'events': []})),
          File('$stem.ccsrespiratory')..writeAsStringSync(jsonEncode({'summary': {'AHI': 6.0}})),
          File('$stem.ccsplm')..writeAsStringSync(jsonEncode({'summary': {'PLMS_index': 3.0}})),
        ];

        final bundlePath = await consolidateLegacySidecars(
          edfPath,
          deleteLegacyAfterVerify: true,
        );
        expect(bundlePath, '$stem.ccsanalysis');
        expect(File(bundlePath!).existsSync(), isTrue);

        // Every obsolete file should have been deleted after verification.
        for (final f in legacyFiles) {
          expect(f.existsSync(), isFalse, reason: '${f.path} should be deleted');
        }

        // User-facing files must remain untouched.
        expect(keepConfig.existsSync(), isTrue);
        expect(keepScoring.existsSync(), isTrue);
        expect(keepAutoscore.existsSync(), isTrue);
        expect(keepCsv.existsSync(), isTrue);
        expect(keepPdf.existsSync(), isTrue);

        // All sections should be readable from the unified bundle.
        final bundle = await readAnalysisBundle(edfPath);
        final sections = bundle!['sections'] as Map;
        expect(sections.keys.toSet(), AnalysisSection.all.toSet());

        // Verify regional CSV compilation reads CAP/RESP/PLM from .ccsanalysis.
        final compiled = await compileRegionalCsvFiles([keepCsv.path], appVersion: 'v1.0.0');
        expect(compiled, contains('CAP_rate'));
        expect(compiled, contains('25.000'));
        expect(compiled, contains('RESP_AHI'));
        expect(compiled, contains('6.000'));
        expect(compiled, contains('PLM_PLMS_index'));
        expect(compiled, contains('3.000'));

        // Verify NLG overlay loads from consolidated .ccsanalysis too.
        final nlgFromBundle = await loadNlgOverlay(edfPath);
        expect(nlgFromBundle, isNotNull);
        expect(nlgFromBundle!.epochGain['slow_wave'], [1.2, 1.4]);
        // Verify loadPsgReport redirects legacy paths to .ccsanalysis seamlessly.
        final capViaLegacyPath = await loadPsgReport('$stem.ccscap');
        expect((capViaLegacyPath!['summary'] as Map)['CAP_rate'], 25.0);

        // Verify materializeSectionTempFile extracts a single section cleanly.
        final tmpOutDir = await Directory.systemTemp.createTemp('ccs_mat_');
        try {
          final mat = await materializeSectionTempFile(
            edfPath,
            AnalysisSection.respiratory,
            tmpOutDir,
          );
          expect(mat, isNotNull);
          expect(mat!.existsSync(), isTrue);
          final decodedMat = jsonDecode(await mat.readAsString()) as Map;
          expect((decodedMat['summary'] as Map)['AHI'], 6.0);
        } finally {
          await tmpOutDir.delete(recursive: true);
        }
      } finally {
        await temp.delete(recursive: true);
      }
    });

    test('saveRemReport writes to .ccsanalysis and deletes legacy _rem.json/.ccsrem', () async {
      final temp = await Directory.systemTemp.createTemp('ccs_rem_bundle_');
      try {
        final sep = Platform.pathSeparator;
        final edfPath = '${temp.path}${sep}rec1.edf';
        final legacyRem = File('${temp.path}${sep}rec1_rem.json')
          ..writeAsStringSync(jsonEncode({'events': []}));
        final oldCcsRem = File('${temp.path}${sep}rec1.ccsrem')
          ..writeAsStringSync(jsonEncode({'events': []}));

        final report = RemDetector.detect(
          locSignal: List<double>.filled(3000, 0.0),
          rocSignal: List<double>.filled(3000, 0.0),
          sampleRateHz: 100.0,
          stages: const [SleepStage.rem],
          epochSeconds: 30,
          options: const RemDetectionOptions(),
        );

        final savedPath = await saveRemReport(edfPath, report);
        expect(savedPath, '${temp.path}${sep}rec1.ccsanalysis');
        expect(File(savedPath).existsSync(), isTrue);
        expect(legacyRem.existsSync(), isFalse);
        expect(oldCcsRem.existsSync(), isFalse);
        expect(await loadRemReport(edfPath), isNotNull);
      } finally {
        await temp.delete(recursive: true);
      }
    });
  });
}
