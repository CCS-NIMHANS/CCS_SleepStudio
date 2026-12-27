// Text formats for hypnograms.
//
// The layouts are those of the programs named below, so that files can be
// exchanged with them. This file only converts text; scoring_io.dart opens and
// saves the files.

import 'dart:convert';

import 'models.dart';

/// Stages of a night, one entry per epoch, with what else the file holds.
class HypnogramData {
  HypnogramData(this.stages, {List<double?>? confidence, List<Map<SleepStage, double>>? probabilities})
      : confidence = confidence ?? List.filled(stages.length, null),
        probabilities = probabilities ?? List.filled(stages.length, const {});

  final List<SleepStage> stages;

  /// 0 marks an epoch the scorer was unsure about.
  final List<double?> confidence;
  final List<Map<SleepStage, double>> probabilities;

  /// Exactly [epochs] entries, cut or filled with unscored epochs. With
  /// [epochs] below 1 the length stays (but is at least one epoch).
  HypnogramData fitted(int epochs) {
    final length = epochs > 0 ? epochs : (stages.isEmpty ? 1 : stages.length);
    T at<T>(List<T> list, int i, T other) => i < list.length ? list[i] : other;
    return HypnogramData(
      List.generate(length, (i) => at(stages, i, SleepStage.unknown)),
      confidence: List.generate(length, (i) => at(confidence, i, null)),
      probabilities: List.generate(length, (i) => at(probabilities, i, const {})),
    );
  }
}

const Map<String, SleepStage> _stageNames = {
  'W': SleepStage.wake,
  'WAKE': SleepStage.wake,
  'N1': SleepStage.n1,
  'S1': SleepStage.n1,
  'N2': SleepStage.n2,
  'S2': SleepStage.n2,
  'N3': SleepStage.n3,
  'S3': SleepStage.n3,
  'N4': SleepStage.n3,
  'S4': SleepStage.n3,
  'R': SleepStage.rem,
  'REM': SleepStage.rem,
};

/// Rechtschaffen & Kales numbers; stages 3 and 4 are N3.
const Map<int, SleepStage> _kalesNumbers = {
  0: SleepStage.wake,
  1: SleepStage.n1,
  2: SleepStage.n2,
  3: SleepStage.n3,
  4: SleepStage.n3,
  5: SleepStage.rem,
};

/// Reads a stage name (W, N2, S3, REM, ...) or an R&K number.
SleepStage stageFromText(String text) {
  final name = text.trim().toUpperCase();
  return _stageNames[name] ?? _kalesNumbers[int.tryParse(name)] ?? SleepStage.unknown;
}

/// A text format with one epoch per line.
enum EpochTable {
  /// YASA: only the stage name. Empty lines are unscored epochs.
  yasa,

  /// SleepTrip: comma-separated with a header; the column is called "stage".
  sleeptrip,

  /// Zurich .vis: an R&K number at the start of the line; other lines are
  /// comments.
  vis,

  /// Sleepyland .annot: tab-separated with a header; stage in column two.
  sleepyland,

  /// GSSC: epoch, start and stage number (0 to 3 and 4 for REM), with header.
  gssc;

  List<SleepStage> read(String text) {
    final lines = [for (final line in const LineSplitter().convert(text)) line.trim()];
    switch (this) {
      case EpochTable.yasa:
        final from = lines.indexWhere((l) => l.isNotEmpty);
        if (from < 0) return const [];
        return [for (final l in lines.sublist(from, lines.lastIndexWhere((l) => l.isNotEmpty) + 1)) stageFromText(l)];
      case EpochTable.sleeptrip:
        final header = lines.isEmpty ? const <String>[] : _cells(lines.first.toLowerCase(), ',');
        final column = header.indexOf('stage');
        if (column < 0) throw const FormatException('The first line has no column called "stage".');
        return [for (final row in _rows(lines.skip(1), ',', column + 1)) stageFromText(row[column])];
      case EpochTable.vis:
        return [
          for (final l in lines)
            if (RegExp(r'^\d+').stringMatch(l) case final String number)
              _kalesNumbers[int.parse(number)] ?? SleepStage.unknown,
        ];
      case EpochTable.sleepyland:
        return [for (final row in _rows(lines.skip(1), '\t', 2)) stageFromText(row[1])];
      case EpochTable.gssc:
        const numbers = [SleepStage.wake, SleepStage.n1, SleepStage.n2, SleepStage.n3, SleepStage.rem];
        return [
          for (final row in _rows(lines.skip(1), ',', 3))
            if (int.tryParse(row[2]) case final int n) numbers.elementAtOrNull(n) ?? SleepStage.unknown,
        ];
    }
  }

  /// Text of [stages] in this format. Unscored epochs keep their place and are
  /// never written as a stage.
  String write(List<SleepStage> stages, int epochSeconds) {
    switch (this) {
      case EpochTable.yasa:
        return stages.map((s) => _shortName(s) ?? 'Uns').join('\n');
      case EpochTable.vis:
        const numbers = {
          SleepStage.wake: 0,
          SleepStage.n1: 1,
          SleepStage.n2: 2,
          SleepStage.n3: 3,
          SleepStage.rem: 5,
        };
        return stages.map((s) => numbers[s] ?? 8).join('\n');
      case EpochTable.sleeptrip:
        return [
          'epoch,start,end,stage',
          for (final (i, s) in stages.indexed) '${i + 1},${i * epochSeconds},${(i + 1) * epochSeconds},${s.label}',
          '',
        ].join('\n');
      case EpochTable.sleepyland || EpochTable.gssc:
        throw UnsupportedError('Files in this format can be read but not written.');
    }
  }
}

List<String> _cells(String line, String separator) => [for (final c in line.split(separator)) c.trim()];

/// Non-empty lines with at least [columns] cells.
Iterable<List<String>> _rows(Iterable<String> lines, String separator, int columns) =>
    lines.where((l) => l.isNotEmpty).map((l) => _cells(l, separator)).where((cells) => cells.length >= columns);

/// W, N1, N2, N3 or R; null for anything else.
String? _shortName(SleepStage stage) => switch (stage) {
      SleepStage.unknown || SleepStage.inconclusive => null,
      SleepStage.rem => 'R',
      _ => stage.shortLabel,
    };

// ── JSON ────────────────────────────────────────────────────────────────────
//
// [[one object per epoch], [one object per event]]. The field names are those
// used by ScoringHero, so scorings can be exchanged; "probabilities",
// "channel" and "type" are additions that other readers ignore.

String encodeScoringJson(
  List<SleepStage> stages,
  int epochSeconds, {
  List<ScoredEvent> events = const [],
  List<bool>? uncertain,
  List<double?>? confidence,
  List<Map<SleepStage, double>>? probabilities,
}) {
  Map<String, Object?> epoch(int i) {
    final stage = stages[i];
    final sure = confidence?.elementAtOrNull(i) ?? ((uncertain?.elementAtOrNull(i) ?? false) ? 0.0 : null);
    final shares = {
      for (final MapEntry(key: s, value: p) in (probabilities?.elementAtOrNull(i) ?? const {}).entries)
        if (_shortName(s) case final String name) name: p,
    };
    return {
      'epoch': i + 1,
      'start': (i * epochSeconds).toDouble(),
      'end': ((i + 1) * epochSeconds).toDouble(),
      'stage': stage.isScored ? stage.label : null,
      'digit': stage.isScored ? stage.code : null,
      'confidence': sure,
      if (shares.isNotEmpty) 'probabilities': shares,
      'channels': const <String>[],
      'clean': 1,
      'source': stage.isScored ? 'human' : null,
    };
  }

  return const JsonEncoder.withIndent('  ').convert([
    List.generate(stages.length, epoch),
    [
      for (final (i, e) in events.indexed)
        {
          'key': e.key,
          'event': e.label,
          'digit': e.digit,
          'counter': i,
          'epoch': stages.isEmpty ? const <int>[] : e.epochs(epochSeconds, stages.length),
          'start': e.startSec,
          'end': e.endSec,
          if (e.channel != null) 'channel': e.channel,
          if (e.type != 'Event') 'type': e.type,
        },
    ],
  ]);
}

/// Splits a scoring file into its epoch and event objects. Files that hold
/// only the epochs are accepted.
(List<Map<String, dynamic>> epochs, List<Map<String, dynamic>> events) _sections(String text) {
  final root = jsonDecode(text);
  List<Map<String, dynamic>> objects(Object? list) =>
      list is List ? list.whereType<Map<String, dynamic>>().toList() : const [];
  if (root is List && root.isNotEmpty && root.first is List) {
    return (objects(root.first), objects(root.elementAtOrNull(1)));
  }
  return (objects(root), const []);
}

HypnogramData decodeScoringJson(String text) {
  final byNumber = <int, Map<String, dynamic>>{
    for (final e in _sections(text).$1)
      if (e['epoch'] case final num n when n >= 1) n.toInt(): e,
  };
  final length = byNumber.keys.fold(0, (a, b) => a > b ? a : b);
  final epochs = List.generate(length, (i) => byNumber[i + 1] ?? const <String, dynamic>{});
  return HypnogramData(
    [for (final e in epochs) SleepStage.fromLabel(e['stage'] as String?)],
    confidence: [for (final e in epochs) (e['confidence'] as num?)?.toDouble()],
    probabilities: [for (final e in epochs) _shares(e['probabilities'])],
  );
}

Map<SleepStage, double> _shares(Object? stored) {
  if (stored is! Map) return const {};
  return {
    for (final MapEntry(:key, :value) in stored.entries)
      if ((stageFromText('$key'), double.tryParse('$value')) case (final s, final double p)
          when s != SleepStage.unknown)
        s: p.clamp(0.0, 1.0),
  };
}

List<ScoredEvent> decodeScoringEvents(String text) {
  return [
    for (final e in _sections(text).$2)
      if ((e['start'], e['end']) case (final num start, final num end) when end > start)
        () {
          final digit = (e['digit'] as num? ?? 0).toInt();
          return ScoredEvent(
            digit: digit,
            key: e['key'] as String? ?? (digit == 0 ? 'A' : 'F$digit'),
            label: e['event'] as String? ?? (digit == 0 ? 'Artifact' : 'Event $digit'),
            startSec: start.toDouble(),
            endSec: end.toDouble(),
            channel: e['channel'] as String?,
            type: e['type'] as String? ?? 'Event',
          );
        }(),
  ];
}

/// Event list exported by SleepTrip: a header with "event", "start" and
/// "stop" (or "end"), separated by tabs or commas. Each event name gets its
/// own marker number.
List<ScoredEvent> decodeSleeptripEvents(String text) {
  final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) throw const FormatException('The file is empty.');
  final separator = lines.first.contains('\t') ? '\t' : ',';
  final header = _cells(lines.first.toLowerCase(), separator);
  final [name, start, stop, channel] = [
    header.indexOf('event'),
    header.indexOf('start'),
    header.indexWhere((h) => h == 'stop' || h == 'end'),
    header.indexOf('channel'),
  ];
  if (name < 0 || start < 0 || stop < 0) {
    throw const FormatException('The first line must name the columns event, start and stop.');
  }
  final digits = <String, int>{};
  return [
    for (final row in _rows(lines.skip(1), separator, [name, start, stop].reduce((a, b) => a > b ? a : b) + 1))
      if ((double.tryParse(row[start]), double.tryParse(row[stop])) case (final double from, final double to)
          when to > from && row[name].isNotEmpty)
        () {
          final digit = digits.putIfAbsent(row[name], () => digits.length % 12 + 1);
          return ScoredEvent(
            digit: digit,
            key: 'F$digit',
            label: row[name],
            startSec: from,
            endSec: to,
            channel: switch (channel < 0 ? '' : row.elementAtOrNull(channel) ?? '') { '' => null, final c => c },
          );
        }(),
  ];
}
