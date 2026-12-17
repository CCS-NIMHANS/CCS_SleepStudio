import 'dart:convert';
import 'dart:io';

/// Schema identifier for unified `.ccsanalysis` sidecar bundles.
const String kAnalysisBundleSchema = 'ccs-analysis-v1';

/// Current schema version for `.ccsanalysis` files.
const int kAnalysisBundleSchemaVersion = 1;

/// Canonical section keys stored inside `<stem>.ccsanalysis` -> `sections`.
abstract final class AnalysisSection {
  static const String core = 'core';
  static const String pac = 'pac';
  static const String spindles = 'spindles';
  static const String slowWaves = 'slow_waves';
  static const String nlg = 'nlg';
  static const String cap = 'cap';
  static const String rem = 'rem';
  static const String respiratory = 'respiratory';
  static const String plm = 'plm';

  static const List<String> all = [
    core,
    pac,
    spindles,
    slowWaves,
    nlg,
    cap,
    rem,
    respiratory,
    plm,
  ];
}

/// Ordered legacy suffixes for each section (newest/streamlined first).
const Map<String, List<String>> kLegacySectionSuffixes = {
  AnalysisSection.core: ['_analyse_core.json', '.ccscore'],
  AnalysisSection.pac: ['_analyse_pac.json', '.ccspac'],
  AnalysisSection.spindles: [
    '.ccsspindles',
    '_analyse_spindles.json',
    '.spindles.json',
    '_spindles.json',
  ],
  AnalysisSection.slowWaves: [
    '.ccsslowwaves',
    '_analyse_slow_waves.json',
    '.slow_waves.json',
    '_slow_waves.json',
  ],
  AnalysisSection.nlg: ['_analyse_nlg.json', '.ccsnlg', '_nlg.json'],
  AnalysisSection.cap: ['.ccscap', '_cap.json'],
  AnalysisSection.rem: ['.ccsrem', '_rem.json'],
  AnalysisSection.respiratory: ['.ccsrespiratory', '_respiratory.json'],
  AnalysisSection.plm: ['.ccsplm', '_plm.json'],
};

/// Returns the [AnalysisSection] key matching a legacy sidecar [path], or `null`.
String? sectionForLegacyFilePath(String path) {
  final lower = path.toLowerCase();
  String? bestSection;
  var bestLen = 0;
  for (final entry in kLegacySectionSuffixes.entries) {
    for (final suffix in entry.value) {
      if (lower.endsWith(suffix) && suffix.length > bestLen) {
        bestLen = suffix.length;
        bestSection = entry.key;
      }
    }
  }
  return bestSection;
}

/// Strips the legacy sidecar suffix from [path] (returning the stem path without extension).
String? stripLegacySectionSuffix(String path) {
  final lower = path.toLowerCase();
  String? bestSuffix;
  for (final suffixes in kLegacySectionSuffixes.values) {
    for (final suffix in suffixes) {
      if (lower.endsWith(suffix) &&
          (bestSuffix == null || suffix.length > bestSuffix.length)) {
        bestSuffix = suffix;
      }
    }
  }
  if (bestSuffix == null) return null;
  return path.substring(0, path.length - bestSuffix.length);
}

/// Returns the filename stem (without directory or final extension) for [recordingPath].
String recordingStem(String recordingPath) {
  final name = recordingPath.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// Returns `<dir>/<stem>.ccsanalysis` for [recordingPath].
String analysisBundlePath(String recordingPath, {String? outputDir}) {
  final dir = (outputDir != null && outputDir.trim().isNotEmpty)
      ? outputDir.trim()
      : File(recordingPath).parent.path;
  final stem = recordingStem(recordingPath);
  return '$dir${Platform.pathSeparator}$stem.ccsanalysis';
}

List<String> _candidateStems(String stem) {
  final stems = <String>[stem];
  final cleanPattern = RegExp(
    r'(_stimclean|_clean|_cleaned|_preprocessed)$',
    caseSensitive: false,
  );
  if (cleanPattern.hasMatch(stem)) {
    final baseStem = stem.replaceAll(cleanPattern, '');
    if (baseStem.isNotEmpty && !stems.contains(baseStem)) {
      stems.add(baseStem);
    }
  }
  return stems;
}

List<String> _dedupDirs(String recordingPath, String? outputDir, List<String> extraDirs) {
  final dirs = <String>[];
  void addDir(String? dir) {
    if (dir == null) return;
    final trimmed = dir.trim();
    if (trimmed.isNotEmpty && !dirs.contains(trimmed)) {
      dirs.add(trimmed);
    }
  }

  addDir(outputDir);
  addDir(File(recordingPath).parent.path);
  for (final d in extraDirs) {
    addDir(d);
  }
  return dirs;
}

Map<String, dynamic>? _decodeBundleFileSync(File file) {
  if (!file.existsSync()) return null;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    }
  } catch (_) {}
  return null;
}

dynamic _decodeJsonFileSync(File file) {
  if (!file.existsSync()) return null;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is Map || decoded is List) return decoded;
  } catch (_) {}
  return null;
}

/// Synchronously reads `<stem>.ccsanalysis` if present and valid.
Map<String, dynamic>? readAnalysisBundleSync(
  String recordingPath, {
  String? outputDir,
}) {
  final path = analysisBundlePath(recordingPath, outputDir: outputDir);
  return _decodeBundleFileSync(File(path));
}

/// Reads `<stem>.ccsanalysis` if present and valid.
Future<Map<String, dynamic>?> readAnalysisBundle(
  String recordingPath, {
  String? outputDir,
}) async {
  return readAnalysisBundleSync(recordingPath, outputDir: outputDir);
}

/// Synchronously loads [section] for [recordingPath].
///
/// Checks `<stem>.ccsanalysis` first across [outputDir], the recording's
/// directory, and [extraDirs], then falls back to legacy `.ccs*` / `*.json`
/// sidecar files for backward compatibility.
dynamic loadAnalysisSectionSync(
  String recordingPath,
  String section, {
  String? outputDir,
  List<String> extraDirs = const [],
}) {
  final dirs = _dedupDirs(recordingPath, outputDir, extraDirs);
  final stems = _candidateStems(recordingStem(recordingPath));
  final sep = Platform.pathSeparator;

  // 1. Unified .ccsanalysis bundle
  for (final dir in dirs) {
    for (final st in stems) {
      final bundle = _decodeBundleFileSync(File('$dir$sep$st.ccsanalysis'));
      if (bundle == null) continue;
      final sections = bundle['sections'];
      if (sections is Map && sections[section] != null) {
        return sections[section];
      }
    }
  }

  // 2. Legacy sidecar fallback
  final suffixes = kLegacySectionSuffixes[section] ?? const [];
  for (final dir in dirs) {
    for (final st in stems) {
      for (final suffix in suffixes) {
        final decoded = _decodeJsonFileSync(File('$dir$sep$st$suffix'));
        if (decoded != null) return decoded;
      }
    }
  }

  return null;
}

/// Loads [section] for [recordingPath], checking `.ccsanalysis` first and
/// falling back to legacy sidecars.
Future<dynamic> loadAnalysisSection(
  String recordingPath,
  String section, {
  String? outputDir,
  List<String> extraDirs = const [],
}) async {
  return loadAnalysisSectionSync(
    recordingPath,
    section,
    outputDir: outputDir,
    extraDirs: extraDirs,
  );
}

/// Synchronously loads [section] as a JSON map, or `null` if missing/non-map.
Map<String, dynamic>? loadAnalysisSectionMapSync(
  String recordingPath,
  String section, {
  String? outputDir,
  List<String> extraDirs = const [],
}) {
  final data = loadAnalysisSectionSync(
    recordingPath,
    section,
    outputDir: outputDir,
    extraDirs: extraDirs,
  );
  if (data is Map<String, dynamic>) return data;
  if (data is Map) {
    return data.map((k, v) => MapEntry(k.toString(), v));
  }
  return null;
}

/// Loads [section] as a JSON map, or `null` if missing/non-map.
Future<Map<String, dynamic>?> loadAnalysisSectionMap(
  String recordingPath,
  String section, {
  String? outputDir,
  List<String> extraDirs = const [],
}) async {
  return loadAnalysisSectionMapSync(
    recordingPath,
    section,
    outputDir: outputDir,
    extraDirs: extraDirs,
  );
}

/// Returns `true` if [section] is present in `<stem>.ccsanalysis` or in any
/// legacy sidecar file for [recordingPath].
bool hasAnalysisSectionSync(
  String recordingPath,
  String section, {
  String? outputDir,
  List<String> extraDirs = const [],
}) {
  final dirs = _dedupDirs(recordingPath, outputDir, extraDirs);
  final stems = _candidateStems(recordingStem(recordingPath));
  final sep = Platform.pathSeparator;

  for (final dir in dirs) {
    for (final st in stems) {
      final bundle = _decodeBundleFileSync(File('$dir$sep$st.ccsanalysis'));
      if (bundle != null) {
        final sections = bundle['sections'];
        if (sections is Map && sections[section] != null) return true;
      }
    }
  }

  final suffixes = kLegacySectionSuffixes[section] ?? const [];
  for (final dir in dirs) {
    for (final st in stems) {
      for (final suffix in suffixes) {
        if (File('$dir$sep$st$suffix').existsSync()) return true;
      }
    }
  }

  return false;
}

/// Materializes [section] into a temporary JSON file inside [tempDir] for CLI
/// tools (like `analyse-nidra --plm` or `--cap`) that expect a single-section
/// JSON file path. Returns `null` if [section] is unavailable.
File? materializeSectionTempFileSync(
  String recordingPath,
  String section,
  Directory tempDir, {
  String? outputDir,
  List<String> extraDirs = const [],
}) {
  final data = loadAnalysisSectionMapSync(
    recordingPath,
    section,
    outputDir: outputDir,
    extraDirs: extraDirs,
  );
  if (data == null) return null;
  final stem = recordingStem(recordingPath);
  final out = File('${tempDir.path}${Platform.pathSeparator}${stem}_$section.json');
  out.writeAsStringSync(jsonEncode(data));
  return out;
}

/// Async wrapper around [materializeSectionTempFileSync].
Future<File?> materializeSectionTempFile(
  String recordingPath,
  String section,
  Directory tempDir, {
  String? outputDir,
  List<String> extraDirs = const [],
}) async {
  return materializeSectionTempFileSync(
    recordingPath,
    section,
    tempDir,
    outputDir: outputDir,
    extraDirs: extraDirs,
  );
}

/// Synchronously merges [updates] into `<stem>.ccsanalysis`, optionally absorbs
/// any existing legacy sidecar files for the recording, verifies the written
/// bundle on disk, and deletes obsolete legacy files only after verification.
String writeAnalysisSectionsSync(
  String recordingPath,
  Map<String, dynamic> updates, {
  String? outputDir,
  bool absorbLegacy = true,
  bool deleteLegacyAfterVerify = true,
  List<String> extraLegacyFilesToDelete = const [],
}) {
  final bundlePath = analysisBundlePath(recordingPath, outputDir: outputDir);
  final bundleFile = File(bundlePath);
  bundleFile.parent.createSync(recursive: true);

  final nowIso = DateTime.now().toUtc().toIso8601String();
  final recordingName = recordingPath.split(RegExp(r'[\\/]')).last;
  final stem = recordingStem(recordingPath);
  final sep = Platform.pathSeparator;

  final existingBundle = _decodeBundleFileSync(bundleFile);
  final sections = <String, dynamic>{};
  final sectionUpdatedAt = <String, String>{};

  if (existingBundle != null) {
    final rawSections = existingBundle['sections'];
    if (rawSections is Map) {
      for (final e in rawSections.entries) {
        if (e.value != null) {
          sections[e.key.toString()] = e.value;
        }
      }
    }
    final rawTimes = existingBundle['section_updated_at'];
    if (rawTimes is Map) {
      for (final e in rawTimes.entries) {
        if (e.value != null) {
          sectionUpdatedAt[e.key.toString()] = e.value.toString();
        }
      }
    }
  }

  final legacyFilesFound = <String>{
    for (final p in extraLegacyFilesToDelete)
      if (p.trim().isNotEmpty && p.trim() != '-') p.trim(),
  };

  if (absorbLegacy) {
    final scanDirs = _dedupDirs(recordingPath, outputDir, const []);
    for (final dir in scanDirs) {
      for (final sec in AnalysisSection.all) {
        final suffixes = kLegacySectionSuffixes[sec] ?? const [];
        for (final suffix in suffixes) {
          final candidate = File('$dir$sep$stem$suffix');
          if (!candidate.existsSync()) continue;
          legacyFilesFound.add(candidate.path);
          if (!updates.containsKey(sec) && !sections.containsKey(sec)) {
            final decoded = _decodeJsonFileSync(candidate);
            if (decoded != null) {
              sections[sec] = decoded;
              try {
                sectionUpdatedAt[sec] =
                    candidate.lastModifiedSync().toUtc().toIso8601String();
              } catch (_) {
                sectionUpdatedAt[sec] = nowIso;
              }
            }
          }
        }
      }
    }
  }

  for (final entry in updates.entries) {
    if (entry.value == null) continue;
    sections[entry.key] = entry.value;
    sectionUpdatedAt[entry.key] = nowIso;
  }

  final payload = <String, dynamic>{
    'schema': kAnalysisBundleSchema,
    'schema_version': kAnalysisBundleSchemaVersion,
    'recording': recordingName,
    'updated_at': nowIso,
    'section_updated_at': sectionUpdatedAt,
    'sections': sections,
  };

  final encoded = jsonEncode(payload);
  final tmpFile = File('$bundlePath.tmp');
  tmpFile.writeAsStringSync(encoded);

  // Verify the temp file before replacing the target bundle or deleting legacy files.
  final verified = _decodeBundleFileSync(tmpFile);
  if (verified == null ||
      verified['schema'] != kAnalysisBundleSchema ||
      verified['sections'] is! Map) {
    try {
      if (tmpFile.existsSync()) tmpFile.deleteSync();
    } catch (_) {}
    throw StateError('Verification failed while writing $bundlePath');
  }
  final verifiedSections = verified['sections'] as Map;
  for (final key in sections.keys) {
    if (verifiedSections[key] == null) {
      try {
        if (tmpFile.existsSync()) tmpFile.deleteSync();
      } catch (_) {}
      throw StateError(
        'Verification failed: section "$key" missing from $bundlePath',
      );
    }
  }

  // Atomically replace target file.
  try {
    tmpFile.renameSync(bundlePath);
  } catch (_) {
    if (bundleFile.existsSync()) {
      bundleFile.deleteSync();
    }
    try {
      tmpFile.renameSync(bundlePath);
    } catch (_) {
      tmpFile.copySync(bundlePath);
      try {
        if (tmpFile.existsSync()) tmpFile.deleteSync();
      } catch (_) {}
    }
  }

  if (!bundleFile.existsSync() || bundleFile.lengthSync() == 0) {
    throw StateError('Verified bundle file missing or empty at $bundlePath');
  }
  if (tmpFile.existsSync()) {
    try {
      tmpFile.deleteSync();
    } catch (_) {}
  }

  // Delete obsolete legacy files only after verified write.
  if (deleteLegacyAfterVerify) {
    for (final legacyPath in legacyFilesFound) {
      if (legacyPath == bundlePath) continue;
      final f = File(legacyPath);
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  }

  return bundlePath;
}

/// Async wrapper around [writeAnalysisSectionsSync].
Future<String> writeAnalysisSections(
  String recordingPath,
  Map<String, dynamic> updates, {
  String? outputDir,
  bool absorbLegacy = true,
  bool deleteLegacyAfterVerify = true,
  List<String> extraLegacyFilesToDelete = const [],
}) async {
  return writeAnalysisSectionsSync(
    recordingPath,
    updates,
    outputDir: outputDir,
    absorbLegacy: absorbLegacy,
    deleteLegacyAfterVerify: deleteLegacyAfterVerify,
    extraLegacyFilesToDelete: extraLegacyFilesToDelete,
  );
}

/// Synchronously consolidates any freshly written section files and existing
/// legacy sidecars for [recordingPath] into `<stem>.ccsanalysis`, returning the
/// bundle path or `null` if nothing existed to consolidate.
String? consolidateLegacySidecarsSync(
  String recordingPath, {
  String? outputDir,
  Map<String, String> freshSectionFiles = const {},
  bool deleteLegacyAfterVerify = true,
}) {
  final updates = <String, dynamic>{};
  final extraDelete = <String>[];

  for (final entry in freshSectionFiles.entries) {
    final p = entry.value.trim();
    if (p.isEmpty || p == '-') continue;
    final f = File(p);
    if (!f.existsSync()) continue;
    extraDelete.add(p);
    final decoded = _decodeJsonFileSync(f);
    if (decoded != null) {
      updates[entry.key] = decoded;
    }
  }

  var hasAnyLegacy = extraDelete.isNotEmpty;
  if (!hasAnyLegacy) {
    final scanDirs = _dedupDirs(recordingPath, outputDir, const []);
    final stem = recordingStem(recordingPath);
    final sep = Platform.pathSeparator;
    outer:
    for (final dir in scanDirs) {
      for (final sec in AnalysisSection.all) {
        final suffixes = kLegacySectionSuffixes[sec] ?? const [];
        for (final suffix in suffixes) {
          if (File('$dir$sep$stem$suffix').existsSync()) {
            hasAnyLegacy = true;
            break outer;
          }
        }
      }
    }
  }

  if (updates.isEmpty && !hasAnyLegacy) {
    return null;
  }

  return writeAnalysisSectionsSync(
    recordingPath,
    updates,
    outputDir: outputDir,
    absorbLegacy: true,
    deleteLegacyAfterVerify: deleteLegacyAfterVerify,
    extraLegacyFilesToDelete: extraDelete,
  );
}

/// Async wrapper around [consolidateLegacySidecarsSync].
Future<String?> consolidateLegacySidecars(
  String recordingPath, {
  String? outputDir,
  Map<String, String> freshSectionFiles = const {},
  bool deleteLegacyAfterVerify = true,
}) async {
  return consolidateLegacySidecarsSync(
    recordingPath,
    outputDir: outputDir,
    freshSectionFiles: freshSectionFiles,
    deleteLegacyAfterVerify: deleteLegacyAfterVerify,
  );
}
