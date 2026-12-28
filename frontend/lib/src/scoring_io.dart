// Opening, finding and saving scoring files. The text formats themselves are
// in hypnogram_formats.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'models.dart';

import 'eeg_backend.dart';
import 'hypnogram_formats.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Auto-save after every change
// ─────────────────────────────────────────────────────────────────────────────

/// Writes the scoring next to the recording.
/// If [activePath] is null (demo mode), no file is written.
/// [events] is required on purpose: leaving it out would erase the saved markers.
Future<void> autoSaveScoring(
  String? activePath,
  List<SleepStage> stages,
  int epochSeconds, {
  required List<ScoredEvent> events,
  List<bool>? stagesUncertain,
  List<double?>? stagesConfidence,
  List<Map<SleepStage, double>>? stageProbabilities,
}) async {
  if (activePath == null) return;
  final jsonPath = _jsonPathForEdf(activePath);
  try {
    await _writeJsonScoring(
      jsonPath,
      stages,
      epochSeconds,
      activePath,
      events: events,
      stagesUncertain: stagesUncertain,
      stagesConfidence: stagesConfidence,
      stageProbabilities: stageProbabilities,
    );
  } catch (_) {
    // Auto-save failure is non-fatal
  }
}

Future<void> writeMappedScoringJson(
  String path,
  List<SleepStage> stages, {
  int epochSeconds = 30,
  String? sourcePath,
  List<ScoredEvent> events = const [],
  List<bool>? stagesUncertain,
  List<double?>? stagesConfidence,
  List<Map<SleepStage, double>>? stageProbabilities,
}) {
  return _writeJsonScoring(
    path,
    stages,
    epochSeconds,
    sourcePath ?? path,
    events: events,
    stagesUncertain: stagesUncertain,
    stagesConfidence: stagesConfidence,
    stageProbabilities: stageProbabilities,
  );
}

/// Load scoring from the JSON file that lives next to the EDF or in [extraDirectories].
Future<ScoringLoadResult?> tryLoadAutoScoring(
  String activePath,
  int epochCount, {
  List<String> extraDirectories = const [],
  String? explicitScoringPath,
}) async {
  final paths = <String>[
    if (explicitScoringPath != null &&
        explicitScoringPath.isNotEmpty &&
        File(explicitScoringPath).existsSync())
      explicitScoringPath,
    ..._autoScoringCandidatePaths(activePath, extraDirectories: extraDirectories),
  ];
  ScoringLoadResult? primary;
  for (final path in paths) {
    try {
      primary = await loadScoringFile(path, epochCount: epochCount);
      if (primary != null && primary.stages.any((s) => s.isScored)) {
        break;
      }
    } catch (_) {
      // Keep looking for another sidecar.
    }
  }
  if (primary == null) return null;

  if (_hasStageProbabilities(primary) && _hasConfidence(primary)) {
    return primary;
  }

  for (final path in paths.skip(1)) {
    try {
      final supplemental = await loadScoringFile(path, epochCount: epochCount);
      if (supplemental != null &&
          (_hasStageProbabilities(supplemental) || _hasConfidence(supplemental))) {
        return _mergeScoringMetadata(primary, supplemental);
      }
    } catch (_) {
      // Probability sidecars are optional.
    }
  }

  return primary;
}

List<String> _autoScoringCandidatePaths(
  String activePath, {
  List<String> extraDirectories = const [],
}) {
  final file = File(activePath);
  final filename = file.uri.pathSegments.isNotEmpty
      ? file.uri.pathSegments.last
      : activePath.split(Platform.pathSeparator).last;
  final dotIdx = filename.lastIndexOf('.');
  final rawStem = dotIdx >= 0 ? filename.substring(0, dotIdx) : filename;
  final cleanRegex = RegExp(
    r'(_clean|_stimclean|_cleaned|_preprocessed)$',
    caseSensitive: false,
  );
  final baseStem = rawStem.replaceAll(cleanRegex, '');
  final stems = <String>[
    rawStem,
    if (baseStem != rawStem && baseStem.isNotEmpty) baseStem,
  ];

  final dirs = <Directory>[
    file.parent,
    for (final d in extraDirectories)
      if (d.isNotEmpty) Directory(d),
    if (file.parent.parent.path != file.parent.path) file.parent.parent,
  ];

  final candidates = <String>[];
  void add(String path) {
    if (File(path).existsSync() && !candidates.contains(path)) {
      candidates.add(path);
    }
  }

  for (final directory in dirs) {
    if (!directory.existsSync()) continue;
    for (final stem in stems) {
      final basePath = '${directory.path}${Platform.pathSeparator}$stem';
      add('$basePath.ccsscoring');
      add('${basePath}_scoring.json');
      add('$basePath.json');
    }

    final extraFiles = directory.listSync(followLinks: false).whereType<File>().toList();
    for (final fileEntry in extraFiles) {
      final p = fileEntry.path.toLowerCase();
      if (p.endsWith('.esrc') || p.endsWith('.esedb')) {
        add(fileEntry.path);
      }
    }

    for (final stem in stems) {
      final modelSidecars = extraFiles
          .where((entry) => _isAutoscoreSidecarForStem(entry.path, stem))
          .toList()
        ..sort((a, b) {
          final bModified = b.statSync().modified;
          final aModified = a.statSync().modified;
          return bModified.compareTo(aModified);
        });
      for (final sidecar in modelSidecars) {
        add(sidecar.path);
      }
    }
  }

  return candidates;
}

bool _isAutoscoreSidecarForStem(String path, String stem) {
  final name = path.split(Platform.pathSeparator).last;
  final lower = name.toLowerCase();
  final stemLower = stem.toLowerCase();
  if (!lower.startsWith('${stemLower}_') && !lower.startsWith('$stemLower.')) {
    return false;
  }
  if (!lower.endsWith('.json') && !lower.endsWith('.ccsscoring')) {
    return false;
  }
  final suffix = lower.substring(stemLower.length);
  return RegExp(
    r'^[._](yasa|gssc|tinysleepnet|seqsleepnet|sleeptransformer|usleep|luna|dreamento|sleepeegpy)(?:_sleepgpt)?(?:_scoring)?\.(?:json|ccsscoring)$',
  ).hasMatch(suffix);
}

Future<List<ScoredEvent>> tryLoadAutoEvents(
  String activePath, {
  List<String> extraDirectories = const [],
  String? explicitScoringPath,
}) async {
  final candidates = <String>[
    if (explicitScoringPath != null && explicitScoringPath.trim().isNotEmpty)
      explicitScoringPath.trim(),
    ..._autoScoringCandidatePaths(
      activePath,
      extraDirectories: extraDirectories,
    ),
  ];
  for (final jsonPath in candidates) {
    final file = File(jsonPath);
    if (!file.existsSync()) continue;
    try {
      final events = decodeScoringEvents(await file.readAsString());
      if (events.isNotEmpty) return events;
    } catch (_) {}
  }
  return const [];
}

/// Load config from the sidecar file next to the EDF (auto-loaded on open).
/// Checks `<stem>.ccsconfig` first, falling back to legacy `<stem>.config.json` and `<stem>_config.json`.
Future<AppConfig?> tryLoadAutoConfig(String activePath) async {
  final dotIdx = activePath.lastIndexOf('.');
  final base = dotIdx >= 0 ? activePath.substring(0, dotIdx) : activePath;

  final candidatePaths = [
    '$base.ccsconfig',
    '$base.config.json',
    '${base}_config.json',
  ];

  File? file;
  for (final path in candidatePaths) {
    final f = File(path);
    if (f.existsSync()) {
      file = f;
      break;
    }
  }

  if (file == null) {
    // Filesystem might not have synced yet — retry once after a brief delay
    await Future.delayed(const Duration(milliseconds: 50));
    for (final path in candidatePaths) {
      final f = File(path);
      if (f.existsSync()) {
        file = f;
        break;
      }
    }
  }

  if (file == null) return null;

  try {
    final content = await file.readAsString();
    if (content.trim().isEmpty) {
      // ignore: avoid_print
      print('[CCS Sleep Studio] Config file exists but is empty: ${file.path}');
      return null;
    }
    final json = jsonDecode(content);
    if (json is Map<String, dynamic>) {
      // ignore: avoid_print
      print('[CCS Sleep Studio] Loaded config (Map format) from: ${file.path}');
      return AppConfig.fromJson(json);
    }
    // ignore: avoid_print
    print('[CCS Sleep Studio] Loaded config (list format) from: ${file.path}');
    return AppConfig.fromPythonJson(json, const []);
  } catch (e, stack) {
    // Config load error is non-fatal — log in debug so issues are visible
    // ignore: avoid_print
    print('[CCS Sleep Studio] Config load error (${file.path}): $e');
    // ignore: avoid_print
    print('[CCS Sleep Studio] Stack: $stack');
  }
  return null;
}

/// Save config next to the EDF file as `<stem>.ccsconfig`.
/// If a legacy `<stem>.config.json` already existed, keep it updated as well for 100% backward compatibility.
Future<void> saveAutoConfig(String activePath, AppConfig config) async {
  final dotIdx = activePath.lastIndexOf('.');
  final base = dotIdx >= 0 ? activePath.substring(0, dotIdx) : activePath;
  final configPath = '$base.ccsconfig';
  try {
    final file = File(configPath);
    final json = jsonEncode(config.toPythonJson());
    await file.writeAsString(json);

    // If an existing legacy file is present, update it as well
    final legacyFile = File('$base.config.json');
    if (legacyFile.existsSync()) {
      await legacyFile.writeAsString(json);
    }
  } catch (e) {
    // Non-fatal
  }
}

String _jsonPathForEdf(String edfPath) {
  final dotIdx = edfPath.lastIndexOf('.');
  final base = dotIdx >= 0 ? edfPath.substring(0, dotIdx) : edfPath;
  // Save to the file that is read when the recording is opened: .ccsscoring
  // first, then a legacy _scoring.json.
  final current = '$base.ccsscoring';
  final legacy = '${base}_scoring.json';
  return !File(current).existsSync() && File(legacy).existsSync() ? legacy : current;
}

// ─────────────────────────────────────────────────────────────────────────────
// JSON scoring
// ─────────────────────────────────────────────────────────────────────────────

Future<void> _writeJsonScoring(
  String path,
  List<SleepStage> stages,
  int epochSeconds,
  String edfPath, {
  List<ScoredEvent> events = const [],
  List<bool>? stagesUncertain,
  List<double?>? stagesConfidence,
  List<Map<SleepStage, double>>? stageProbabilities,
}) async {
  final text = encodeScoringJson(
    stages,
    epochSeconds,
    events: events,
    uncertain: stagesUncertain,
    confidence: stagesConfidence,
    probabilities: stageProbabilities,
  );
  // Every key press saves. Two saves of one file must not run at the same time,
  // or their contents mix and the file cannot be read any more.
  final before = _saving[path];
  final done = Completer<void>();
  _saving[path] = done.future;
  try {
    await before;
    await File(path).writeAsString(text);
  } finally {
    done.complete();
    if (identical(_saving[path], done.future)) _saving.remove(path);
  }
}

/// The last save of each scoring file that has not finished yet.
final Map<String, Future<void>> _saving = {};

ScoringLoadResult _resultOf(HypnogramData data, int epochCount) {
  final night = data.fitted(epochCount);
  return ScoringLoadResult(
    night.stages,
    [for (final c in night.confidence) c == 0],
    stagesConfidence: night.confidence,
    stageProbabilities: night.probabilities,
  );
}

Future<ScoringLoadResult> _loadJsonScoring(String path, int epochCount) async =>
    _resultOf(decodeScoringJson(await File(path).readAsString()), epochCount);

bool _hasConfidence(ScoringLoadResult result) {
  return result.stagesConfidence.any((value) => value != null);
}

bool _hasStageProbabilities(ScoringLoadResult result) {
  return result.stageProbabilities.any((entry) => entry.isNotEmpty);
}

ScoringLoadResult _mergeScoringMetadata(
  ScoringLoadResult primary,
  ScoringLoadResult supplemental,
) {
  final confidence = _hasConfidence(primary)
      ? primary.stagesConfidence
      : supplemental.stagesConfidence;
  final probabilities = _hasStageProbabilities(primary)
      ? primary.stageProbabilities
      : supplemental.stageProbabilities;

  return ScoringLoadResult(
    primary.stages,
    primary.stagesUncertain,
    stagesConfidence: confidence,
    stageProbabilities: probabilities,
    sourceFormat: primary.sourceFormat,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Import dialog — pick file and parse
// ─────────────────────────────────────────────────────────────────────────────

/// Show a file picker and import a scoring file. Returns the parsed stages list,
/// or null if cancelled or failed. [onStatus] is called with status messages.
Future<ScoringLoadResult?> importScoringDialog(
  int epochCount,
  String filetype, {
  required void Function(String) onStatus,
}) async {
  String dialogTitle;
  List<String> extensions;
  switch (filetype) {
    case 'scoringhero':
      dialogTitle = 'Load ScoringHero scoring (.json)';
      extensions = ['json'];
    case 'yasa':
      dialogTitle = 'Import YASA stages (.txt)';
      extensions = ['txt'];
    case 'sleeptrip':
      dialogTitle = 'Import SleepTrip stages (.csv)';
      extensions = ['csv'];
    case 'vis':
      dialogTitle = 'Import Zurich stages (.vis)';
      extensions = ['vis'];
    case 'sleepyland':
      dialogTitle = 'Import Sleepyland stages (.annot)';
      extensions = ['annot'];
    case 'gssc':
      dialogTitle = 'Import GSSC stages (.csv)';
      extensions = ['csv'];
    case 'edf_anno':
      dialogTitle = 'Load EDF+ Annotations (.edf)';
      extensions = ['edf'];
    case 'esrc':
      dialogTitle = 'Load REMlogic / EMBLA scoring (.esrc, .esedb)';
      extensions = ['esrc', 'esedb'];
    default:
      dialogTitle = 'Load scoring file';
      extensions = ['json', 'txt', 'csv', 'vis', 'annot', 'edf', 'esrc', 'esedb'];
  }

  final result = await FilePicker.pickFiles(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: extensions,
  );
  final path = result?.files.single.path;
  if (path == null) {
    onStatus('Import cancelled');
    return null;
  }

  try {
    final detection = filetype == 'any'
        ? await detectScoringFormat(path)
        : ScoringFormatDetection(
            parserType: filetype,
            displayName: _displayNameForScoringType(filetype),
          );
    final parsed = await _parseScoringFile(
      path,
      detection.parserType,
      epochCount,
    );
    final loadResult = ScoringLoadResult(
      parsed.stages,
      parsed.stagesUncertain,
      stagesConfidence: parsed.stagesConfidence,
      stageProbabilities: parsed.stageProbabilities,
      sourceFormat: detection.displayName,
    );
    onStatus(
      'Detected ${detection.displayName}; loaded ${_basename(path)} — '
      '${loadResult.stages.where((s) => s.isScored).length}/'
      '${loadResult.stages.length} epochs scored',
    );
    return loadResult;
  } catch (e) {
    onStatus('Failed to load scoring: $e');
    return null;
  }
}

Future<ScoringLoadResult?> loadScoringFile(
  String path, {
  int epochCount = 0,
  void Function(String msg)? onStatus,
}) async {
  try {
    final detection = await detectScoringFormat(path);
    final parsed = await _parseScoringFile(
      path,
      detection.parserType,
      epochCount,
    );
    return ScoringLoadResult(
      parsed.stages,
      parsed.stagesUncertain,
      stagesConfidence: parsed.stagesConfidence,
      stageProbabilities: parsed.stageProbabilities,
      sourceFormat: detection.displayName,
    );
  } catch (e) {
    onStatus?.call('Failed to load scoring: $e');
    return null;
  }
}

class ScoringFormatDetection {
  const ScoringFormatDetection({
    required this.parserType,
    required this.displayName,
  });

  final String parserType;
  final String displayName;
}

Future<ScoringFormatDetection> detectScoringFormat(String path) async {
  final lower = path.toLowerCase();
  if (lower.endsWith('.edf')) {
    return const ScoringFormatDetection(
      parserType: 'edf_anno',
      displayName: 'EDF+ annotations',
    );
  }
  if (lower.endsWith('.esrc')) {
    return const ScoringFormatDetection(
      parserType: 'esrc',
      displayName: 'REMlogic / EMBLA ESRC XML',
    );
  }
  if (lower.endsWith('.esedb')) {
    return const ScoringFormatDetection(
      parserType: 'esrc',
      displayName: 'REMlogic / EMBLA ESEDB',
    );
  }
  if (lower.endsWith('.vis')) {
    return const ScoringFormatDetection(
      parserType: 'vis',
      displayName: 'Zurich VIS',
    );
  }
  if (lower.endsWith('.annot')) {
    return const ScoringFormatDetection(
      parserType: 'sleepyland',
      displayName: 'Sleepyland annotation',
    );
  }
  if (lower.endsWith('.ccsscoring') || lower.endsWith('.json')) {
    return const ScoringFormatDetection(
      parserType: 'scoringhero',
      displayName: 'ScoringHero JSON / CCSSCORING',
    );
  }

  final preview = await _readTextPreview(path);
  final previewLower = preview.toLowerCase();
  if (lower.endsWith('.txt')) {
    if (previewLower.contains('signal id: schlafprofil') ||
        previewLower.contains('events list:')) {
      return const ScoringFormatDetection(
        parserType: 'yasa',
        displayName: 'Somnomedics text',
      );
    }
    if (RegExp(r'sleep stage\s+', caseSensitive: false).hasMatch(preview) &&
        preview.contains(',')) {
      return const ScoringFormatDetection(
        parserType: 'yasa',
        displayName: 'Polyman text',
      );
    }
    return const ScoringFormatDetection(
      parserType: 'yasa',
      displayName: 'YASA stage list',
    );
  }
  if (lower.endsWith('.csv')) {
    final firstLine = preview
        .split(RegExp(r'\r?\n'))
        .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '')
        .toLowerCase();
    final headers = firstLine.split(',').map((value) => value.trim()).toList();
    if (headers.isNotEmpty &&
        headers.first == 'epoch' &&
        headers.indexOf('stage') == 2) {
      return const ScoringFormatDetection(
        parserType: 'gssc',
        displayName: 'GSSC CSV',
      );
    }
    return const ScoringFormatDetection(
      parserType: 'sleeptrip',
      displayName: 'Sleeptrip CSV',
    );
  }

  throw FormatException(
    'Could not detect scoring format for ${_basename(path)}.',
  );
}

Future<String> _readTextPreview(String path) async {
  final file = File(path);
  final length = await file.length();
  final end = length.clamp(0, 65536).toInt();
  final bytes = await file
      .openRead(0, end)
      .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk));
  return utf8.decode(bytes, allowMalformed: true);
}

String _displayNameForScoringType(String filetype) {
  return switch (filetype) {
    'scoringhero' => 'ScoringHero JSON',
    'edf_anno' => 'EDF+ annotations',
    'yasa' => 'YASA-compatible text',
    'sleeptrip' => 'Sleeptrip CSV',
    'vis' => 'Zurich VIS',
    'sleepyland' => 'Sleepyland annotation',
    'gssc' => 'GSSC CSV',
    _ => filetype,
  };
}

Future<ScoringLoadResult> _parseScoringFile(
  String path,
  String filetype,
  int epochCount,
) async {
  final table = EpochTable.values.asNameMap()[filetype];
  if (table == EpochTable.yasa) {
    // Three kinds of .txt share this choice in the menu.
    final lines = const LineSplitter().convert(await File(path).readAsString()).map((l) => l.trim()).toList();
    if (lines.any((l) => l.startsWith('Signal ID:') || l.startsWith('Events list:'))) {
      return _resultOf(HypnogramData(_loadSomnomedicsTxtScoring(lines, epochCount)), epochCount);
    }
    if (lines.any((l) => l.toLowerCase().contains('sleep stage '))) {
      return _resultOf(HypnogramData(_loadPolymanTxtScoring(lines, epochCount)), epochCount);
    }
  }
  if (table != null) {
    return _resultOf(HypnogramData(table.read(await File(path).readAsString())), epochCount);
  }
  return switch (filetype) {
    'scoringhero' => _loadJsonScoring(path, epochCount),
    'edf_anno' => _loadEdfAnnotationsScoring(path, epochCount),
    'esrc' => _resultOf(HypnogramData(await _loadEmblaEsrcScoring(path, epochCount)), epochCount),
    _ => throw UnsupportedError('Unknown scoring format: $filetype'),
  };
}

List<SleepStage> _loadSomnomedicsTxtScoring(
  List<String> lines,
  int epochCount,
) {
  if (epochCount <= 0) {
    epochCount = math.max(1, lines.length);
  }
  final stages = List.filled(epochCount, SleepStage.unknown);
  var epoch = 0;
  for (final line in lines) {
    if (epochCount > 0 && epoch >= epochCount) break;
    final separator = line.lastIndexOf(';');
    if (separator < 0) continue;
    final timeText = line.substring(0, separator).trim();
    if (!RegExp(r'^\d{1,2}:\d{2}:\d{2}').hasMatch(timeText)) continue;
    stages[epoch++] = stageFromText(line.substring(separator + 1));
  }
  return (epoch > 0 && epoch < epochCount) ? stages.sublist(0, epoch) : stages;
}

List<SleepStage> _loadPolymanTxtScoring(
  List<String> nonSpaceLines,
  int epochCount,
) {
  if (epochCount <= 0) {
    int maxEp = 0;
    for (final line in nonSpaceLines) {
      final parts = line.split(',');
      if (parts.length >= 4) {
        final onsetSec = double.tryParse(parts[2].trim());
        final durationSec = double.tryParse(parts[3].trim());
        if (onsetSec != null && durationSec != null) {
          final endEpoch = ((onsetSec + durationSec) / 30.0).ceil();
          if (endEpoch > maxEp) maxEp = endEpoch;
        }
      }
    }
    epochCount = math.max(1, maxEp > 0 ? maxEp : nonSpaceLines.length);
  }
  final stages = List.filled(epochCount, SleepStage.unknown);
  for (final line in nonSpaceLines) {
    if (line.isEmpty) continue;
    // Skip header line
    if (line.toLowerCase().startsWith('date,') ||
        line.toLowerCase().startsWith('time,') ||
        line.toLowerCase().startsWith('recording')) {
      continue;
    }

    final parts = line.split(',');
    if (parts.length < 5) continue;

    final onsetSec = double.tryParse(parts[2].trim());
    final durationSec = double.tryParse(parts[3].trim());
    final anno = parts[4].trim();

    if (onsetSec == null || durationSec == null) continue;

    if (anno.toLowerCase().startsWith('sleep stage ')) {
      final stageChar = anno.substring('sleep stage '.length).trim();
      final stage = stageFromText(stageChar);
      if (stage != SleepStage.unknown) {
        final startEpoch = (onsetSec / 30.0).floor();
        final endEpoch = ((onsetSec + durationSec) / 30.0).ceil();
        for (var e = startEpoch; e < endEpoch && e < epochCount; e++) {
          if (e >= 0 && e < epochCount) {
            stages[e] = stage;
          }
        }
      }
    }
  }
  return stages;
}

Future<ScoringLoadResult> _loadEdfAnnotationsScoring(
  String path,
  int epochCount,
) async {
  final bytes = await File(path).readAsBytes();
  if (bytes.length < 256) {
    throw const FormatException('EDF header is shorter than 256 bytes.');
  }

  int intAt(int offset, int width) =>
      int.parse(ascii.decode(bytes.sublist(offset, offset + width)).trim());
  double doubleAt(int offset, int width) => double.parse(
    ascii
        .decode(bytes.sublist(offset, offset + width))
        .trim()
        .replaceAll(',', '.'),
  );

  final headerBytes = intAt(184, 8);
  final dataRecordCount = intAt(236, 8);
  final signalCount = intAt(252, 4);

  var offset = 256;
  final labels = [
    for (var index = 0; index < signalCount; index++)
      ascii
          .decode(bytes.sublist(offset + index * 16, offset + (index + 1) * 16))
          .trim()
          .toLowerCase(),
  ];
  offset += signalCount * 16;
  offset += signalCount * 80; // transducer
  offset += signalCount * 8; // physical dimension
  offset += signalCount * 8; // physical min
  offset += signalCount * 8; // physical max
  offset += signalCount * 8; // digital min
  offset += signalCount * 8; // digital max
  offset += signalCount * 80; // prefiltering

  final samplesPerRecord = [
    for (var index = 0; index < signalCount; index++)
      int.parse(
        ascii
            .decode(bytes.sublist(offset + index * 8, offset + (index + 1) * 8))
            .trim(),
      ),
  ];

  final annoChannels = <int>[];
  for (var i = 0; i < signalCount; i++) {
    if (labels[i].contains('annotation') ||
        labels[i].contains('status') ||
        labels[i].contains('marker')) {
      annoChannels.add(i);
    }
  }
  if (annoChannels.isEmpty) {
    throw const FormatException('No annotation channel found in EDF file.');
  }

  final annotationBytes = BytesBuilder();
  final data = ByteData.sublistView(bytes);
  var cursor = headerBytes;

  for (var record = 0; record < dataRecordCount; record++) {
    for (var channel = 0; channel < signalCount; channel++) {
      final samplesInRecord = samplesPerRecord[channel];
      if (cursor + samplesInRecord * 2 > bytes.length) {
        break;
      }
      if (annoChannels.contains(channel)) {
        for (var sample = 0; sample < samplesInRecord; sample++) {
          final intVal = data.getInt16(cursor, Endian.little);
          annotationBytes.addByte(intVal & 0xFF);
          annotationBytes.addByte((intVal >> 8) & 0xFF);
          cursor += 2;
        }
      } else {
        cursor += samplesInRecord * 2;
      }
    }
  }

  final decoded = ascii.decode(annotationBytes.toBytes(), allowInvalid: true);
  final tals = decoded.split('\x00');

  if (epochCount <= 0) {
    int maxEp = 0;
    for (final tal in tals) {
      if (tal.trim().isEmpty || !tal.contains('\x14')) continue;
      final parts = tal.split('\x14');
      if (parts.isEmpty) continue;
      final timePart = parts[0];
      double onset = 0.0;
      double duration = 0.0;
      if (timePart.contains('\x15')) {
        final subParts = timePart.split('\x15');
        onset = double.tryParse(subParts[0]) ?? 0.0;
        duration = double.tryParse(subParts[1]) ?? 0.0;
      } else {
        onset = double.tryParse(timePart) ?? 0.0;
      }
      final dur = duration > 0 ? duration : 30.0;
      final endEpoch = ((onset + dur) / 30.0).ceil();
      if (endEpoch > maxEp) maxEp = endEpoch;
    }
    epochCount = math.max(1, maxEp);
  }

  final stages = List.filled(epochCount, SleepStage.unknown);
  final stagesUncertain = List.filled(epochCount, false);
  final stagesConfidence = List<double?>.filled(epochCount, null);

  for (final tal in tals) {
    if (tal.trim().isEmpty) continue;
    if (!tal.contains('\x14')) continue;

    final parts = tal.split('\x14');
    if (parts.isEmpty) continue;

    final timePart = parts[0];
    double onset = 0.0;
    double duration = 0.0;
    if (timePart.contains('\x15')) {
      final subParts = timePart.split('\x15');
      onset = double.tryParse(subParts[0]) ?? 0.0;
      duration = double.tryParse(subParts[1]) ?? 0.0;
    } else {
      onset = double.tryParse(timePart) ?? 0.0;
    }

    for (var i = 1; i < parts.length; i++) {
      final anno = parts[i].trim();
      if (anno.isEmpty) continue;

      if (anno.toLowerCase().startsWith('sleep stage ')) {
        final stageChar = anno.substring('sleep stage '.length).trim();
        final stage = stageFromText(stageChar);
        if (stage != SleepStage.unknown) {
          final dur = duration > 0 ? duration : 30.0;
          final startEpoch = (onset / 30.0).floor();
          final endEpoch = ((onset + dur) / 30.0).ceil();
          for (var e = startEpoch; e < endEpoch && e < epochCount; e++) {
            if (e >= 0 && e < epochCount) {
              stages[e] = stage;
            }
          }
        }
      }
    }
  }

  return ScoringLoadResult(
    stages,
    stagesUncertain,
    stagesConfidence: stagesConfidence,
  );
}

Future<List<SleepStage>> _loadEmblaEsrcScoring(
  String path,
  int epochCount,
) async {
  if (path.toLowerCase().endsWith('.esedb')) {
    final nativeRecords = EegBackend.loadEsedbNative(path);
    if (nativeRecords != null && nativeRecords.isNotEmpty) {
      if (epochCount <= 0) {
        final maxStart = nativeRecords.map((e) => e.startSec).fold(0, math.max);
        epochCount = math.max(1, (maxStart / 30).ceil() + 1);
      }
      final stages = List.filled(epochCount, SleepStage.unknown);
      for (var i = 0; i < nativeRecords.length; i++) {
        final cur = nativeRecords[i];
        final stage = stageFromText(cur.stage);
        final epStart = cur.startSec ~/ 30;
        final epEnd = i + 1 < nativeRecords.length
            ? (nativeRecords[i + 1].startSec ~/ 30)
            : epochCount;
        for (var ep = epStart; ep < epEnd && ep < epochCount; ep++) {
          if (ep >= 0) stages[ep] = stage;
        }
      }
      return stages;
    }
  }

  final bytes = await File(path).readAsBytes();
  String text;
  try {
    text = utf8.decode(bytes);
  } catch (_) {
    text = String.fromCharCodes(bytes);
  }

  final parsedStages = <({int startSec, SleepStage stage})>[];

  final stageMatches = RegExp(
    r'<Stage[^>]*Type="([^"]+)"[^>]*Start="([^"]+)"',
    caseSensitive: false,
  ).allMatches(text);

  for (final m in stageMatches) {
    final typeStr = m.group(1) ?? '';
    final startStr = m.group(2) ?? '0';
    final startSec = (double.tryParse(startStr) ?? 0.0).toInt();
    final stage = stageFromText(typeStr);
    parsedStages.add((startSec: startSec, stage: stage));
  }

  if (parsedStages.isEmpty) {
    final sleepTagMatches = RegExp(
      r'SLEEP-(S0|S1|S2|S3|S4|REM|WAK|WAKE)',
      caseSensitive: false,
    ).allMatches(text);
    var curSec = 0;
    for (final m in sleepTagMatches) {
      final tag = m.group(0) ?? '';
      final stage = stageFromText(tag.replaceAll('SLEEP-', ''));
      parsedStages.add((startSec: curSec, stage: stage));
      curSec += 30;
    }
  }

  if (epochCount <= 0) {
    if (parsedStages.isNotEmpty) {
      final maxStart = parsedStages.map((e) => e.startSec).fold(0, math.max);
      epochCount = math.max(1, (maxStart / 30).ceil() + 1);
    } else {
      epochCount = 1;
    }
  }

  final stages = List.filled(epochCount, SleepStage.unknown);
  for (var i = 0; i < parsedStages.length; i++) {
    final cur = parsedStages[i];
    final epStart = cur.startSec ~/ 30;
    final epEnd = i + 1 < parsedStages.length
        ? (parsedStages[i + 1].startSec ~/ 30)
        : epochCount;

    for (var ep = epStart; ep < epEnd && ep < epochCount; ep++) {
      if (ep >= 0) stages[ep] = cur.stage;
    }
  }

  return stages;
}

// ─────────────────────────────────────────────────────────────────────────────
// Export dialog — choose format and write file
// ─────────────────────────────────────────────────────────────────────────────

Future<void> exportScoringDialog(
  List<SleepStage> stages,
  int epochSeconds,
  String? activePath, {
  List<ScoredEvent> events = const [],
  List<bool>? stagesUncertain,
  List<double?>? stagesConfidence,
  List<Map<SleepStage, double>>? stageProbabilities,
  required void Function(String) onStatus,
}) async {
  String? defaultName;
  if (activePath != null) {
    final base = activePath.split(Platform.pathSeparator).last;
    final dot = base.lastIndexOf('.');
    final name = dot >= 0 ? base.substring(0, dot) : base;
    defaultName = '$name.ccsscoring';
  } else {
    defaultName = 'scoring.ccsscoring';
  }

  String? savePath = await FilePicker.saveFile(
    dialogTitle: 'Save scoring as',
    fileName: defaultName,
    type: FileType.any,
  );
  if (savePath == null) {
    onStatus('Save cancelled');
    return;
  }

  if (!savePath.contains('.')) {
    savePath = '$savePath.ccsscoring';
  } else if (savePath.toLowerCase().endsWith('.json') &&
      !savePath.toLowerCase().endsWith('_scoring.json') &&
      !savePath.toLowerCase().endsWith('.scoring.json')) {
    savePath = '${savePath.substring(0, savePath.length - 5)}_scoring.json';
  }

  // Determine format from extension
  String filetype = 'scoringhero';
  if (savePath.toLowerCase().endsWith('.txt')) {
    filetype = 'yasa';
  } else if (savePath.toLowerCase().endsWith('.csv')) {
    filetype = 'sleeptrip';
  } else if (savePath.toLowerCase().endsWith('.vis')) {
    filetype = 'vis';
  } else {
    filetype = 'scoringhero';
  }

  try {
    await _writeScoringFile(
      savePath,
      stages,
      epochSeconds,
      filetype,
      activePath,
      events,
      stagesUncertain: stagesUncertain,
      stagesConfidence: stagesConfidence,
      stageProbabilities: stageProbabilities,
    );
    onStatus('Saved scoring to ${_basename(savePath)}');
  } catch (e) {
    onStatus('Failed to save: $e');
  }
}

Future<void> _writeScoringFile(
  String path,
  List<SleepStage> stages,
  int epochSeconds,
  String filetype,
  String? activePath,
  List<ScoredEvent> events, {
  List<bool>? stagesUncertain,
  List<double?>? stagesConfidence,
  List<Map<SleepStage, double>>? stageProbabilities,
}) async {
  final table = EpochTable.values.asNameMap()[filetype];
  if (table != null) {
    await File(path).writeAsString(table.write(stages, epochSeconds));
    return;
  }
  await _writeJsonScoring(
    path,
    stages,
    epochSeconds,
    activePath ?? path,
    events: events,
    stagesUncertain: stagesUncertain,
    stagesConfidence: stagesConfidence,
    stageProbabilities: stageProbabilities,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers
// ─────────────────────────────────────────────────────────────────────────────

String _basename(String path) {
  final sep = Platform.pathSeparator;
  return path.split(sep).last;
}

class ScoringLoadResult {
  final List<SleepStage> stages;
  final List<bool> stagesUncertain;
  final List<double?> stagesConfidence;
  final List<Map<SleepStage, double>> stageProbabilities;
  final String sourceFormat;
  ScoringLoadResult(
    this.stages,
    this.stagesUncertain, {
    this.stagesConfidence = const [],
    this.stageProbabilities = const [],
    this.sourceFormat = '',
  });
}

Future<ScoringLoadResult> loadScoringFileDirectly(
  String path,
  String filetype,
  int epochCount,
) {
  return _parseScoringFile(path, filetype, epochCount);
}
