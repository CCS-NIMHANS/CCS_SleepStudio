// Shared drawing helpers and colours for the viewer panels.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'colour_scales.dart';
import 'models.dart';

/// Space for channel names and axis numbers left of the wide panels. The
/// click handling in app.dart uses the same value.
const double kPanelLeftPad = 90;

/// Space for the time axis below a panel.
const double kTimeAxisHeight = 18;

const Color kPanelBackground = Color(0xFFFAFAFA);
const Color _ink = Color(0xFF263238);

const TextStyle kAxisStyle = TextStyle(color: _ink, fontSize: 11, fontWeight: FontWeight.w500);

/// Stage colours: warm for wake and REM, blue that deepens from N1 to N3.
/// The order stays readable with common colour-vision deficiencies.
Color stageColor(SleepStage stage) => switch (stage) {
      SleepStage.wake => const Color(0xFFE6A23C),
      SleepStage.rem => const Color(0xFFC2496B),
      SleepStage.n1 => const Color(0xFF9CCBE8),
      SleepStage.n2 => const Color(0xFF3F87BF),
      SleepStage.n3 => const Color(0xFF16406B),
      SleepStage.inconclusive => const Color(0xFF6D6D6D),
      SleepStage.unknown => const Color(0xFFBDBDBD),
    };

/// Marker colours: 0 artefact, 1-12 the F keys, 13-25 respiratory, limb and
/// CAP events.
const List<Color> _markerColors = [
  Color(0x55E57373),
  Color(0x6442A5F5),
  Color(0x6426A69A),
  Color(0x64FFCA28),
  Color(0x647E57C2),
  Color(0x64EC407A),
  Color(0x648D6E63),
  Color(0x6426C6DA),
  Color(0x64FF7043),
  Color(0x649CCC65),
  Color(0x645C6BC0),
  Color(0x6478909C),
  Color(0x64AB47BC),
  Color(0x78C62828), // 13 obstructive apnoea
  Color(0x781565C0), // 14 central apnoea
  Color(0x786A1B9A), // 15 mixed apnoea
  Color(0x78EF6C00), // 16 hypopnoea
  Color(0x78F9A825), // 17 RERA
  Color(0x6E0097A7), // 18 desaturation
  Color(0x6E7CB342), // 19 leg movement
  Color(0x821B5E20), // 20 periodic leg movement
  Color(0x6E03A9F4), // 21 CAP A1
  Color(0x78FF9800), // 22 CAP A2
  Color(0x78E91E63), // 23 CAP A3
  Color(0x3C795548), // 24 CAP sequence
  Color(0x78FFC107), // 25 automatic arousal
];

/// See-through colour for event boxes.
Color markerFill(int digit) => _markerColors[digit.clamp(0, _markerColors.length - 1)];

/// The same colour, opaque.
Color markerColorForDigit(int digit) => markerFill(digit).withAlpha(255);

/// Where text sits relative to its anchor point.
enum TextAnchor { left, centre, right }

/// Draws one line (or wrapped block) of text, vertically centred on [at].
/// Returns the space it takes.
Size drawLabel(
  Canvas canvas,
  String text,
  Offset at, {
  TextStyle style = kAxisStyle,
  TextAnchor anchor = TextAnchor.left,
  double maxWidth = 260,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textAlign: anchor == TextAnchor.centre ? TextAlign.center : TextAlign.left,
  )..layout(maxWidth: maxWidth);
  final shift = switch (anchor) {
    TextAnchor.left => 0.0,
    TextAnchor.centre => painter.width / 2,
    TextAnchor.right => painter.width,
  };
  painter.paint(canvas, at - Offset(shift, painter.height / 2));
  return painter.size;
}

/// Text turned to read upwards, centred on [at].
void drawVerticalLabel(Canvas canvas, String text, Offset at, {TextStyle style = kAxisStyle}) {
  canvas
    ..save()
    ..translate(at.dx, at.dy)
    ..rotate(-math.pi / 2);
  drawLabel(canvas, text, Offset.zero, style: style, anchor: TextAnchor.centre);
  canvas.restore();
}

/// Text on a rounded light background, with its top right corner at [corner].
void drawBadge(Canvas canvas, String text, Offset corner) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: const TextStyle(color: _ink, fontSize: 10, fontWeight: FontWeight.w600)),
    textDirection: TextDirection.ltr,
  )..layout();
  final box = Rect.fromLTWH(corner.dx - painter.width - 10, corner.dy, painter.width + 10, painter.height + 4);
  canvas.drawRRect(
    RRect.fromRectAndRadius(box, const Radius.circular(4)),
    Paint()..color = const Color(0xE6FFFFFF),
  );
  painter.paint(canvas, box.topLeft + const Offset(5, 2));
}

/// Straight line in dashes.
void drawDashes(Canvas canvas, Offset from, Offset to, Paint paint, {double dash = 8, double gap = 4}) {
  final length = (to - from).distance;
  if (length <= 0) return;
  final along = (to - from) / length;
  for (var at = 0.0; at < length; at += dash + gap) {
    canvas.drawLine(from + along * at, from + along * math.min(at + dash, length), paint);
  }
}

/// Message in the middle of an empty panel.
void drawEmptyPanel(Canvas canvas, Size size, String message) {
  canvas.drawRect(Offset.zero & size, Paint()..color = kPanelBackground);
  drawLabel(
    canvas,
    message,
    size.center(Offset.zero),
    style: kAxisStyle.copyWith(color: Colors.black45),
    anchor: TextAnchor.centre,
    maxWidth: math.max(40, size.width - 20),
  );
}

/// Vertical key for a [scale] running from [low] to [high].
void drawScaleKey(Canvas canvas, Rect box, ColourScale scale, double low, double high) {
  canvas.drawRect(
    box,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [for (var i = 0; i < 256; i += 15) scale.table[i]],
      ).createShader(box),
  );
  final style = kAxisStyle.copyWith(fontSize: 10);
  drawLabel(canvas, high.toStringAsFixed(1), box.topRight + const Offset(3, 5), style: style);
  drawLabel(canvas, low.toStringAsFixed(1), box.bottomRight + const Offset(3, -5), style: style);
}

/// A stretch of recording time drawn across a horizontal span of a panel.
class TimeSpan {
  const TimeSpan({required this.start, required this.seconds, required this.left, required this.width});

  final double start, seconds; // recording time
  final double left, width; // pixels

  double get end => start + seconds;
  double x(double second) => left + (second - start) / seconds * width;
  bool shows(double second) => second >= start && second <= end;

  /// Time marks below the panel, at round intervals that leave at least
  /// 60 pixels between them.
  void drawAxis(Canvas canvas, double y, {String unit = 'Hours', DateTime? recordingStart}) {
    if (seconds <= 0 || width <= 0) return;
    final wanted = seconds * 60 / width;
    final every = const [
      1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 14400, 21600, 43200, 86400,
    ].firstWhere((step) => step >= wanted, orElse: () => 86400);
    final tick = Paint()..color = Colors.black38;
    for (var mark = (start / every).ceil(); mark * every < end; mark++) {
      if (mark == 0) continue;
      final second = mark * every;
      final at = x(second.toDouble());
      canvas.drawLine(Offset(at, y), Offset(at, y + 3), tick);
      drawLabel(
        canvas,
        timeLabel(second, unit, recordingStart),
        Offset(at, y + 10),
        style: kAxisStyle.copyWith(color: Colors.black54, fontSize: 10),
        anchor: TextAnchor.centre,
      );
    }
  }
}

/// [second] of the recording as text in the chosen [unit].
String timeLabel(int second, String unit, DateTime? recordingStart) {
  String two(int v) => v.toString().padLeft(2, '0');
  switch (unit) {
    case 'Clock time' when recordingStart != null:
      final t = recordingStart.add(Duration(seconds: second));
      return second % 60 == 0 ? '${two(t.hour)}:${two(t.minute)}' : '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    case 'Seconds':
      return '$second s';
    case 'Minutes':
      return second % 60 == 0 ? '${second ~/ 60} min' : '${(second / 60).toStringAsFixed(1)} min';
    default:
      final d = Duration(seconds: second);
      final parts = [
        if (d.inHours > 0) '${d.inHours} h',
        if (d.inMinutes % 60 > 0) '${d.inMinutes % 60} min',
        if (d.inSeconds % 60 > 0) '${d.inSeconds % 60} s',
      ];
      return parts.isEmpty ? '0' : parts.join(' ');
  }
}

/// Compact recording-time label for waveform x-axis ticks in the chosen [unit].
String waveformTimeLabel(int second, String unit, DateTime? recordingStart) {
  String two(int v) => v.toString().padLeft(2, '0');
  final sTotal = second < 0 ? 0 : second;
  switch (unit) {
    case 'Clock time':
      if (recordingStart != null) {
        final t = recordingStart.add(Duration(seconds: sTotal));
        return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
      }
      final h = sTotal ~/ 3600;
      final m = (sTotal % 3600) ~/ 60;
      final s = sTotal % 60;
      return '${two(h)}:${two(m)}:${two(s)}';
    case 'Seconds':
      return '$sTotal s';
    case 'Minutes':
      final m = sTotal ~/ 60;
      final s = sTotal % 60;
      return s == 0 ? '${m}m' : '${m}m ${two(s)}s';
    default:
      final h = sTotal ~/ 3600;
      final m = (sTotal % 3600) ~/ 60;
      final s = sTotal % 60;
      if (h > 0) {
        return s == 0 ? '${h}h ${two(m)}m' : '${h}h ${two(m)}m ${two(s)}s';
      }
      if (m > 0) {
        return s == 0 ? '${m}m' : '${m}m ${two(s)}s';
      }
      return '${s}s';
  }
}

/// Round numbers from [low] to [high], about [count] of them.
List<double> roundMarks(double low, double high, {int count = 5}) {
  if (!(high > low)) return [low];
  final rough = (high - low) / count;
  final unit = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
  final step = unit * [1, 2, 5, 10].firstWhere((m) => m * unit >= rough, orElse: () => 10);
  return [for (var i = (low / step).ceil(); i * step <= high + 1e-9; i++) i * step];
}

/// Name of the channel a panel shows.
String panelChannel(String label, List<String> names, int index, {required bool filtered}) {
  final name = label.isNotEmpty
      ? label
      : names.isEmpty
          ? ''
          : names[index.clamp(0, names.length - 1)];
  return filtered && name.isNotEmpty ? '$name, filtered' : name;
}
