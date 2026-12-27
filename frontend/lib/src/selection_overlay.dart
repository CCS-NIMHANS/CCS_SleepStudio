// Drawn on top of the signals: epoch borders, events, selections and
// measurements.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'models.dart';
import 'plot_helpers.dart';

String? _getClinicalDataTip(
  String chName,
  double durSec,
  double ptpUv, {
  double? meanVal,
}) {
  final upper = chName.toUpperCase();
  final isEeg = isEegLabel(chName);
  final isEog = detectChannelModality(chName) == ChannelModality.eog;
  final isEmg = detectChannelModality(chName) == ChannelModality.emg;
  final isResp = detectChannelModality(chName) == ChannelModality.respiratory;
  final isSpo2 = levelSignalKind(chName) == LevelSignalKind.spo2;

  // 1. SpO2 Desaturation
  if (isSpo2) {
    if (ptpUv >= 3.0) {
      return '💡 Desat candidate: ΔSpO₂ ≥ ${ptpUv.toStringAsFixed(1)}%';
    }
  }

  // 2. Respiratory (Flow / Effort)
  if (isResp ||
      upper.contains('FLOW') ||
      upper.contains('CANN') ||
      upper.contains('THOR') ||
      upper.contains('ABDO')) {
    if (durSec >= 10.0) {
      if (ptpUv <= 15.0) {
        return '💡 Apnea candidate: dur ≥ 10s (flow cessation ≥ 90%)';
      } else {
        return '💡 Hypopnea candidate: dur ≥ 10s (flow reduction ≥ 30%)';
      }
    }
  }

  // 3. EOG Eye Movements
  if (isEog ||
      upper.contains('LOC') ||
      upper.contains('ROC') ||
      upper.startsWith('E1') ||
      upper.startsWith('E2')) {
    if (durSec >= 0.2 && durSec <= 1.5 && ptpUv >= 20.0) {
      return '💡 REM candidate: ocular saccade (dur 0.2–1.5s)';
    }
  }

  // 4. Leg EMG / PLM
  if (isEmg &&
      (upper.contains('LAT') ||
          upper.contains('RAT') ||
          upper.contains('LEG') ||
          upper.contains('TIB'))) {
    if (durSec >= 0.5 && durSec <= 10.0 && ptpUv >= 8.0) {
      return '💡 PLM/LM candidate: dur 0.5–10s, burst ≥ 8µV';
    }
  }

  // 5. EEG events (Spindle, K-Complex, Slow Wave, Alpha)
  if (isEeg) {
    // K-Complex: prominent sharp biphasic wave >= 75 µV, dur >= 0.5s
    if (ptpUv >= 75.0 && durSec >= 0.5 && durSec <= 1.8) {
      return '💡 K-Complex / Slow Wave candidate (PTP ≥ 75 µV, dur ≥ 0.5s)';
    }
    // Sleep Spindle: duration 0.5 - 2.0s, amplitude 15-60 µV
    if (durSec >= 0.5 && durSec <= 2.0 && ptpUv >= 15.0 && ptpUv < 75.0) {
      return '💡 Spindle candidate: dur 0.5–2.0s, sigma 11–16 Hz';
    }
    // Alpha rhythm: 8-12 Hz
    if (durSec >= 1.0 &&
        ptpUv >= 10.0 &&
        (upper.contains('O1') ||
            upper.contains('O2') ||
            upper.contains('OZ'))) {
      return '💡 Alpha rhythm candidate (8–12 Hz posterior)';
    }
  }

  return null;
}

class SelectionOverlayPainter extends CustomPainter {
  SelectionOverlayPainter(
    this.viewport, {
    this.activeDragStartSec,
    this.activeDragEndSec,
    this.activeDragChannel,
    this.activeDragStartUv,
    this.activeDragEndUv,
    this.leftPad = kPanelLeftPad,
  });

  final EegViewport viewport;
  final double? activeDragStartSec;
  final double? activeDragEndSec;
  final int? activeDragChannel;
  final double? activeDragStartUv;
  final double? activeDragEndUv;
  final double leftPad;

  @override
  void paint(Canvas canvas, Size size) {
    // 30-s mode: 40 s shown (5 s before, the 30-s epoch, 5 s after) with
    // the context shaded. Wider review windows (60 / 120 / 300 s) mark the
    // epoch boundaries instead and outline the current (scored) epoch.
    final displayTotalSec = viewport.visibleDurationSeconds > 0
        ? viewport.visibleDurationSeconds
        : 40.0;
    final drawWidth = size.width - leftPad;
    final epochLen = viewport.epochSeconds.toDouble();
    final epochStart = viewport.currentEpoch * epochLen;
    double xAt(double sec) =>
        leftPad + ((sec - viewport.visibleStartSeconds) / displayTotalSec) * drawWidth;

    if (displayTotalSec <= 40.5) {
      final paint = Paint()..color = Colors.black.withOpacity(0.30);
      final l = xAt(epochStart).clamp(leftPad, size.width).toDouble();
      final r = xAt(epochStart + epochLen).clamp(leftPad, size.width).toDouble();
      canvas.drawRect(Rect.fromLTRB(leftPad, 0, l, size.height), paint);
      canvas.drawRect(Rect.fromLTRB(r, 0, size.width, size.height), paint);
    } else {
      final grid = Paint()
        ..color = Colors.black.withOpacity(0.35)
        ..strokeWidth = 1.0;
      final first = (viewport.visibleStartSeconds / epochLen).ceil();
      for (var k = first; k * epochLen <= viewport.visibleStartSeconds + displayTotalSec; k++) {
        final x = xAt(k * epochLen);
        drawDashes(
          canvas,
          Offset(x, 0),
          Offset(x, size.height),
          grid,
          dash: 3.0,
          gap: 3.0,
        );
      }
      final l = xAt(epochStart);
      final r = xAt(epochStart + epochLen);
      canvas.drawRect(
        Rect.fromLTRB(l, 0, r, size.height),
        Paint()..color = Colors.indigo.withOpacity(0.05),
      );
      canvas.drawRect(
        Rect.fromLTRB(l, 0, r, size.height),
        Paint()
          ..color = Colors.indigo.withOpacity(0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    final visibleStart = viewport.visibleStartSeconds;
    final visibleEnd = visibleStart + displayTotalSec;
    final badgeRowRight = <double>[leftPad, leftPad, leftPad];
    for (final event in viewport.scoredEvents) {
      if (isMarkerDisabled(event, viewport.disabledMarkerLabels)) continue;
      final rawStart = math.min(event.startSec, event.endSec);
      final rawEnd = math.max(event.startSec, event.endSec);

      if (rawEnd < visibleStart || rawStart > visibleEnd) continue;

      final start = math.max(rawStart, visibleStart);
      final end = math.min(rawEnd, visibleEnd);

      final x1 =
          leftPad + ((start - visibleStart) / displayTotalSec) * drawWidth;
      final x2 =
          leftPad + ((end - visibleStart) / displayTotalSec) * drawWidth;
      final color = markerFill(event.digit);

      if (event.isPointMarker || (x2 - x1).abs() < 2.0) {
        // Point marker line
        canvas.drawLine(
          Offset(x1, 0),
          Offset(x1, size.height),
          Paint()
            ..color = color.withOpacity(0.85)
            ..strokeWidth = 1.5,
        );
      } else {
        // Duration span interval
        canvas.drawRect(
          Rect.fromLTRB(x1, 0, x2, size.height),
          Paint()..color = color.withOpacity(0.18),
        );
        canvas.drawRect(
          Rect.fromLTRB(x1, 0, x2, size.height),
          Paint()
            ..color = color.withOpacity(0.75)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      }

      // Draw high-contrast badge pill at the top with event/marker label
      final labelSpan = TextSpan(
        text: ' ${event.label} ',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.5,
          fontWeight: FontWeight.bold,
        ),
      );
      final labelPainter = TextPainter(
        text: labelSpan,
        textDirection: TextDirection.ltr,
      )..layout();

      final double bgX = x1.clamp(
        leftPad,
        math.max(leftPad, size.width - labelPainter.width - 4),
      ).toDouble();

      // Find an available vertical row to avoid pill badges colliding
      var targetRow = 0;
      while (targetRow < badgeRowRight.length - 1 &&
          bgX < badgeRowRight[targetRow]) {
        targetRow++;
      }
      final badgeY = 2.0 + targetRow * (labelPainter.height + 3);
      badgeRowRight[targetRow] = bgX + labelPainter.width + 6;

      final bgRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(bgX, badgeY, labelPainter.width + 4, labelPainter.height + 2),
        const Radius.circular(3),
      );
      canvas.drawRRect(bgRect, Paint()..color = color.withOpacity(0.88));
      labelPainter.paint(canvas, Offset(bgX + 2, badgeY + 1));
    }
    _drawMeasurements(
      canvas,
      size,
      TimeSpan(start: visibleStart, seconds: displayTotalSec, left: leftPad, width: drawWidth),
    );
  }

  static const Color _measure = Color(0xFF5E35B1);

  /// The boxes drawn by the user. The one being drawn, or else the last one,
  /// also shows its mean, range and duration, and a hint for scoring.
  void _drawMeasurements(Canvas canvas, Size size, TimeSpan time) {
    final lanes = viewport.channelCount;
    if (lanes == 0) return;
    final boxes = [
      ...viewport.eventSelections,
      if ((activeDragStartSec, activeDragEndSec, activeDragChannel, activeDragStartUv, activeDragEndUv)
          case (final double from, final double to, final int channel, final double a, final double b))
        EventSelection(startSec: from, endSec: to, channel: channel, startUv: a, endUv: b, peakToPeakUv: 0),
    ];
    for (final box in boxes) {
      final lane = _Lane(size.height / lanes, box.channel, viewport.amplitudeRangeUv);
      final rect = Rect.fromPoints(
        Offset(time.x(box.startSec), lane.y(box.startUv)),
        Offset(time.x(box.endSec), lane.y(box.endUv)),
      );
      final detailed = identical(box, boxes.last);
      if (rect.width < 2) {
        _drawPoint(canvas, size, rect.center);
        continue;
      }
      canvas
        ..drawRect(rect, Paint()..color = _measure.withAlpha(36))
        ..drawRect(
          rect,
          Paint()
            ..color = _measure
            ..style = PaintingStyle.stroke,
        );
      final notes = <(String, Color)>[
        ('${_seconds(box).toStringAsFixed(2)} s', _measure),
        if (detailed && boxes.length > 1)
          (
            'Σ ${boxes.fold(0.0, (sum, b) => sum + _seconds(b)).toStringAsFixed(2)} s (${boxes.length} boxes)',
            const Color(0xFFAD4B00),
          ),
      ];
      if (detailed) {
        final name = box.channel >= 0 && box.channel < viewport.signalChannelLabels.length
            ? viewport.signalChannelLabels[box.channel]
            : '';
        final (range, mean) = _amplitude(box, lane, time);
        final saturation = levelSignalKind(name) == LevelSignalKind.spo2;
        String shown(double v) => saturation ? '${v.toStringAsFixed(1)}%' : formatChannelValue(name, v);
        _write(
          canvas,
          [
            if (mean != null) 'Mean ${shown(saturation ? mean.clamp(50.0, 100.0) : mean)}',
            '${saturation ? 'Δ' : 'Range'} ${shown(range)}',
          ].join('  ·  '),
          Offset(rect.center.dx, rect.top - 8),
          _measure,
        );
        final hint = _getClinicalDataTip(name, _seconds(box), range, meanVal: mean);
        if (hint != null) notes.add((hint, const Color(0xFF0277BD)));
      }
      for (final (i, (text, color)) in notes.indexed) {
        _write(canvas, text, Offset(rect.center.dx, rect.bottom + 8 + 14 * i), color);
      }
    }
  }

  static double _seconds(EventSelection box) => (box.endSec - box.startSec).abs();

  void _write(Canvas canvas, String text, Offset at, Color color) => drawLabel(
        canvas,
        text,
        at,
        style: TextStyle(color: color, fontSize: 11 * viewport.displayFontScale, fontWeight: FontWeight.w700),
        anchor: TextAnchor.centre,
      );

  void _drawPoint(Canvas canvas, Size size, Offset at) {
    canvas
      ..drawLine(
        Offset(at.dx, 0),
        Offset(at.dx, size.height),
        Paint()
          ..color = _measure
          ..strokeWidth = 1.6,
      )
      ..drawCircle(at, 4, Paint()..color = _measure);
    _write(canvas, 'Point marker', Offset(at.dx, math.max(14, at.dy - 14)), _measure);
  }

  /// Range and mean of the signal in [box]: measured values if the box has
  /// them, otherwise read from the trace on screen.
  (double range, double? mean) _amplitude(EventSelection box, _Lane lane, TimeSpan time) {
    var range = box.peakToPeakUv, mean = box.meanUv;
    if ((range <= 0 || mean == null) && box.channel >= 0 && box.channel < viewport.points.length) {
      final trace = viewport.points[box.channel];
      int index(double second) =>
          ((second - time.start) / time.seconds * (trace.length - 1)).round().clamp(0, math.max(0, trace.length - 1));
      final from = index(math.min(box.startSec, box.endSec)), to = index(math.max(box.startSec, box.endSec));
      if (to > from) {
        final panel = lane.height * viewport.channelCount;
        final values = [for (var i = from; i <= to; i++) lane.value(trace[i] * panel)];
        if (range <= 0) range = values.reduce(math.max) - values.reduce(math.min);
        mean ??= values.reduce((a, b) => a + b) / values.length;
      }
    }
    return (range > 0 ? range : (box.endUv - box.startUv).abs(), mean);
  }

  @override
  bool shouldRepaint(SelectionOverlayPainter old) =>
      old.leftPad != leftPad ||
      old.viewport.currentEpoch != viewport.currentEpoch ||
      old.viewport.visibleStartSeconds != viewport.visibleStartSeconds ||
      old.viewport.visibleDurationSeconds != viewport.visibleDurationSeconds ||
      old.viewport.selectionStartSec != viewport.selectionStartSec ||
      old.viewport.selectionEndSec != viewport.selectionEndSec ||
      old.viewport.selectionChannel != viewport.selectionChannel ||
      old.viewport.selectionStartUv != viewport.selectionStartUv ||
      old.viewport.selectionEndUv != viewport.selectionEndUv ||
      old.viewport.selectionPeakToPeakUv != viewport.selectionPeakToPeakUv ||
      !identical(old.viewport.eventSelections, viewport.eventSelections) ||
      !identical(old.viewport.scoredEvents, viewport.scoredEvents) ||
      old.activeDragStartSec != activeDragStartSec ||
      old.activeDragEndSec != activeDragEndSec ||
      old.activeDragChannel != activeDragChannel ||
      old.activeDragStartUv != activeDragStartUv ||
      old.activeDragEndUv != activeDragEndUv ||
      old.viewport.displayFontScale != viewport.displayFontScale;
}

/// Converts between microvolts and pixels in one channel's lane. The full
/// amplitude range fills 42% of the lane on each side of the middle.
class _Lane {
  const _Lane(this.height, this.channel, this.rangeUv);

  final double height, rangeUv;
  final int channel;

  double get _middle => (channel + 0.5) * height;
  double y(double uv) => _middle - uv / rangeUv * 0.42 * height;
  double value(double y) => (_middle - y) / (0.42 * height) * rangeUv;
}
