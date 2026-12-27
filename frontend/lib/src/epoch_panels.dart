// Panels for the epoch on screen: signals, power spectrum, wavelet map.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'colour_scales.dart';
import 'display_dsp.dart' show smoothSpectrum;
import 'models.dart';
import 'plot_helpers.dart';

/// Power spectrum of the current epoch or selection.
class EpochSpectrumPainter extends CustomPainter {
  EpochSpectrumPainter(this.viewport);

  final EegViewport viewport;

  @override
  void paint(Canvas canvas, Size size) {
    final low = viewport.periodogramFreqMin, high = viewport.periodogramFreqMax;
    final points = [
      for (var i = 0; i < math.min(viewport.periodogramFreqs.length, viewport.currentEpochPeriodogram.length); i++)
        if (viewport.periodogramFreqs[i] >= low && viewport.periodogramFreqs[i] <= high)
          Offset(viewport.periodogramFreqs[i], viewport.currentEpochPeriodogram[i]),
    ];
    if (points.length < 2) {
      drawEmptyPanel(canvas, size, 'Power spectrum');
      return;
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = kPanelBackground);
    final (curve, unit) = spectrumForDisplay(
      points,
      viewport.periodogramDisplayMode,
      hpCutoff: viewport.periodogramHpCutoff,
      lpCutoff: viewport.periodogramLpCutoff,
      notchCutoff: viewport.periodogramNotchCutoff,
      smoothingHz: viewport.periodogramSmoothingHz,
    );
    final plot = Rect.fromLTRB(38, 18, size.width - 8, size.height - 28);
    if (plot.width < 20 || plot.height < 20) return;

    final hasFilter = viewport.periodogramHpCutoff != null ||
        viewport.periodogramLpCutoff != null ||
        viewport.periodogramNotchCutoff != null;
    final rangeSource = viewport.periodogramDisplayMode != 'Raw Power' && hasFilter
        ? () {
            final inBand = [
              for (final p in curve)
                if (isInSpectrumPassband(
                  p.dx,
                  hpCutoff: viewport.periodogramHpCutoff,
                  lpCutoff: viewport.periodogramLpCutoff,
                  notchCutoff: viewport.periodogramNotchCutoff,
                ))
                  p,
            ];
            return inBand.length >= 2 ? inBand : curve;
          }()
        : curve;
    var bottom = rangeSource.map((p) => p.dy).reduce(math.min);
    var top = rangeSource.map((p) => p.dy).reduce(math.max);
    if (top - bottom < 1e-12) top = bottom + 1;
    final pad = (top - bottom) * 0.05;
    bottom -= pad;
    top += pad;
    Offset place(Offset p) => Offset(
          plot.left + (p.dx - low) / math.max(high - low, 1e-9) * plot.width,
          plot.bottom - (p.dy - bottom) / (top - bottom) * plot.height,
        );

    final grid = Paint()..color = const Color(0x12000000);
    final small = kAxisStyle.copyWith(fontSize: 9.5, color: Colors.black54);
    for (final hz in roundMarks(low, high, count: math.max(2, plot.width ~/ 32))) {
      final x = place(Offset(hz, bottom)).dx;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), grid);
      drawLabel(canvas, hz.toStringAsFixed(hz % 1 == 0 ? 0 : 1), Offset(x, plot.bottom + 8),
          style: small, anchor: TextAnchor.centre);
    }
    for (final v in roundMarks(bottom, top, count: 3)) {
      final y = place(Offset(low, v)).dy;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      drawLabel(canvas, _compact(v), Offset(plot.left - 4, y), style: small, anchor: TextAnchor.right);
    }
    if (viewport.periodogramDisplayMode == '1/f Removed' && bottom < 0 && top > 0) {
      final y0 = place(Offset(low, 0)).dy;
      drawDashes(
        canvas,
        Offset(plot.left, y0),
        Offset(plot.right, y0),
        Paint()
          ..color = const Color(0x40000000)
          ..strokeWidth = 0.8,
        dash: 4,
        gap: 3,
      );
    }
    canvas
      ..save()
      ..clipRect(plot);
    canvas.drawPath(
      Path()..addPolygon([for (final p in curve) place(p)], false),
      Paint()
        ..color = const Color(0xFF16406B)
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke,
    );
    canvas.restore();
    drawLabel(canvas, 'Hz', Offset(plot.right, size.height - 7), style: small, anchor: TextAnchor.right);
    drawVerticalLabel(canvas, unit, Offset(7, plot.center.dy), style: small);
    drawBadge(
      canvas,
      panelChannel(
        viewport.periodogramChannelLabel,
        viewport.signalChannelLabels,
        viewport.periodogramChannelIndex,
        filtered: viewport.periodogramFiltered,
      ),
      Offset(size.width - 4, 1),
    );
  }

  static String _compact(double v) =>
      v == 0 ? '0' : (v.abs() >= 10000 || v.abs() < 0.01 ? v.toStringAsExponential(0) : _trim(v.toStringAsFixed(2)));
  static String _trim(String s) => s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;

  @override
  bool shouldRepaint(EpochSpectrumPainter old) => !identical(old.viewport, viewport);
}

/// Whether [hz] lies inside the flat passband of any active display filters.
bool isInSpectrumPassband(
  double hz, {
  double? hpCutoff,
  double? lpCutoff,
  double? notchCutoff,
}) {
  if (hpCutoff != null && hpCutoff > 0 && hz < 1.5 * hpCutoff) return false;
  if (lpCutoff != null && lpCutoff > 0 && hz > 0.85 * lpCutoff) return false;
  if (notchCutoff != null && notchCutoff > 0 && (hz - notchCutoff).abs() <= 3.0) {
    return false;
  }
  return true;
}

/// The curve to draw and its unit. Points are (Hz, density).
///
/// With "1/f Removed" the straight line that fits log power against log
/// frequency best is subtracted, so peaks such as spindles stand out.
/// When display filter cutoffs are provided, the fit is restricted to the
/// flat passband so filter roll-off and notch dips do not tilt the slope.
/// When [smoothingHz] is positive, a Gaussian kernel of that FWHM is applied
/// to the display curve.
(List<Offset>, String) spectrumForDisplay(
  List<Offset> points,
  String mode, {
  double? hpCutoff,
  double? lpCutoff,
  double? notchCutoff,
  double smoothingHz = 0.0,
}) {
  double decibel(double v) => 10 * math.log(math.max(v, 1e-12)) / math.ln10;
  if (mode == 'Raw Power') {
    return (smoothingHz > 0 ? smoothSpectrum(points, smoothingHz) : points, 'µV²/Hz');
  }
  final inDecibel = [
    for (final p in points)
      if (mode == 'dB' || p.dx > 0) Offset(p.dx, decibel(p.dy)),
  ];
  if (mode == 'dB' || inDecibel.length < 3) {
    return (smoothingHz > 0 ? smoothSpectrum(inDecibel, smoothingHz) : inDecibel, 'dB');
  }
  final passband = [
    for (final p in inDecibel)
      if (isInSpectrumPassband(
        p.dx,
        hpCutoff: hpCutoff,
        lpCutoff: lpCutoff,
        notchCutoff: notchCutoff,
      ))
        p,
  ];
  final fitPoints = passband.length >= 3 ? passband : inDecibel;
  final x = [for (final p in fitPoints) math.log(p.dx)];
  final meanX = x.reduce((a, b) => a + b) / x.length;
  final meanY = fitPoints.fold(0.0, (s, p) => s + p.dy) / fitPoints.length;
  var covariance = 0.0, variance = 0.0;
  for (var i = 0; i < x.length; i++) {
    covariance += (x[i] - meanX) * (fitPoints[i].dy - meanY);
    variance += (x[i] - meanX) * (x[i] - meanX);
  }
  final slope = variance > 0 ? covariance / variance : 0.0;
  final residual = [
    for (final p in inDecibel)
      Offset(p.dx, p.dy - meanY - slope * (math.log(p.dx) - meanX)),
  ];
  return (
    smoothingHz > 0 ? smoothSpectrum(residual, smoothingHz) : residual,
    'dB above 1/f',
  );
}

/// Wavelet map under the signals, on the same time axis.
class WaveletPainter extends CustomPainter {
  WaveletPainter(this.viewport);

  final EegViewport viewport;

  @override
  void paint(Canvas canvas, Size size) {
    final image = viewport.tfImage;
    final grid = viewport.tfFreqs;
    if (image == null || grid.length < 2 || viewport.tfPower.isEmpty) {
      drawEmptyPanel(canvas, size, 'Time-frequency map');
      return;
    }
    final plot = Rect.fromLTRB(kPanelLeftPad, 0, size.width, size.height - kTimeAxisHeight);
    if (plot.width <= 0 || plot.height <= 0) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    paintImage(canvas: canvas, rect: plot, image: image, fit: BoxFit.fill, filterQuality: FilterQuality.low);

    final time = TimeSpan(
      start: viewport.visibleStartSeconds,
      seconds: math.max(viewport.visibleDurationSeconds, 1e-6),
      left: plot.left,
      width: plot.width,
    );
    // Fade the seconds before and after the epoch.
    final from = viewport.currentEpoch * viewport.epochSeconds.toDouble();
    final epoch = Rect.fromLTRB(
      time.x(from).clamp(plot.left, plot.right),
      plot.top,
      time.x(from + viewport.epochSeconds).clamp(plot.left, plot.right),
      plot.bottom,
    );
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(plot), Path()..addRect(epoch)),
      Paint()..color = const Color(0x73FFFFFF),
    );

    // Image rows are evenly spaced in grid order, whatever the spacing in Hz.
    final line = Paint()
      ..color = const Color(0x40000000)
      ..strokeWidth = 0.6;
    for (final hz in roundMarks(grid.first, grid.last, count: math.max(2, plot.height ~/ 26))) {
      final above = grid.indexWhere((g) => g >= hz - 1e-9);
      if (above < 0 || hz <= 0) continue;
      final row = above == 0 ? 0.0 : above - (grid[above] - hz) / (grid[above] - grid[above - 1]);
      final y = plot.bottom - (row + 0.5) / grid.length * plot.height;
      drawDashes(canvas, Offset(plot.left, y), Offset(plot.right, y), line, dash: 4);
      drawLabel(canvas, '${hz % 1 == 0 ? hz.toInt() : hz} Hz', Offset(plot.left - 6, y), anchor: TextAnchor.right);
    }
    time.drawAxis(
      canvas,
      plot.bottom,
      unit: viewport.eegPanelTimeUnit,
      recordingStart: viewport.recordingStartTime,
    );
    drawBadge(
      canvas,
      panelChannel(
        viewport.tfChannelLabel,
        viewport.signalChannelLabels,
        viewport.tfChannelIndex,
        filtered: viewport.tfFiltered,
      ),
      plot.topRight + const Offset(-52, 4),
    );
    final key = Rect.fromLTWH(plot.right - 40, plot.height * 0.1, 8, plot.height * 0.8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(key.left - 4, key.top - 4, plot.right - 2, key.bottom + 4),
          const Radius.circular(4)),
      Paint()..color = const Color(0xD9FFFFFF),
    );
    drawScaleKey(canvas, key, divergingScale, viewport.tfPowerMin, viewport.tfPowerMax);
  }

  @override
  bool shouldRepaint(WaveletPainter old) => !identical(old.viewport, viewport);
}

const Map<String, Color> _guideColors = {
  'Light Grey': Color(0xFFD5D5D5),
  'Dark Grey': Color(0xFF8A8A8A),
  'Red': Color(0xFFE05252),
  'Blue': Color(0xFF4A86E0),
  'Green': Color(0xFF2FA57A),
  'Orange': Color(0xFFE8963A),
};

const Map<String, Color> _traceColors = {
  'Black': Color(0xFF111111),
  'Blue': Color(0xFF1D5FD0),
  'Green': Color(0xFF1B8A4B),
  'Magenta': Color(0xFFB5259F),
  'Orange': Color(0xFFD9620F),
  'Cyan': Color(0xFF0A849F),
};

/// The signals of the window on screen, one lane per channel.
class SignalPainter extends CustomPainter {
  SignalPainter(this.viewport, {this.drawChannelLabels = true, this.leftPad = kPanelLeftPad});

  final EegViewport viewport;
  final bool drawChannelLabels;
  final double leftPad;

  double get _windowSeconds => viewport.visibleDurationSeconds > 0 ? viewport.visibleDurationSeconds : 40;

  @override
  void paint(Canvas canvas, Size size) {
    final names = viewport.signalChannelLabels;
    if (names.isEmpty || viewport.points.isEmpty) {
      drawEmptyPanel(canvas, size, 'No signal data');
      return;
    }
    final plot = Rect.fromLTRB(leftPad, 0, size.width, size.height);
    final lane = size.height / names.length;
    final time = TimeSpan(
      start: viewport.visibleStartSeconds,
      seconds: _windowSeconds,
      left: plot.left,
      width: plot.width,
    );
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    if (viewport.currentStage != SleepStage.unknown) _stageMarks(canvas, plot, time);
    _secondLines(canvas, plot, time);
    _guides(canvas, plot, lane, names.length);
    canvas
      ..save()
      ..clipRect(plot);
    for (var c = 0; c < math.min(names.length, viewport.points.length); c++) {
      final trace = viewport.points[c]; // height as a share of the panel
      if (trace.length < 2) continue;
      _trace(canvas, plot, trace, c);
      if (levelSignalKind(names[c]) == LevelSignalKind.spo2) {
        _saturationValues(canvas, plot, time, trace, laneMiddle: (c + 0.5) * lane, laneHeight: lane);
      }
    }
    canvas.restore();
    if (drawChannelLabels) {
      final style = kAxisStyle.copyWith(
        fontSize: 12 * viewport.displayFontScale,
        fontWeight: FontWeight.w700,
      );
      for (var c = 0; c < names.length; c++) {
        drawLabel(canvas, names[c], Offset(8, (c + 0.5) * lane), style: style, maxWidth: math.max(20, leftPad - 12));
      }
    }
  }

  /// Large faint stage name, and a coloured strip with the name over the epoch.
  void _stageMarks(Canvas canvas, Rect plot, TimeSpan time) {
    final stage = viewport.currentStage;
    final color = stageColor(stage);
    final scale = viewport.displayFontScale;
    if (viewport.showStageWatermark) {
      drawLabel(
        canvas,
        stage.label.toUpperCase(),
        plot.center,
        style: TextStyle(fontSize: 64 * scale, fontWeight: FontWeight.w900, color: color.withAlpha(24)),
        anchor: TextAnchor.centre,
        maxWidth: plot.width,
      );
    }
    if (!viewport.showStageRibbon || stage == SleepStage.inconclusive) return;
    final from = viewport.currentEpoch * viewport.epochSeconds.toDouble();
    final left = time.x(from).clamp(plot.left, plot.right);
    final right = time.x(from + viewport.epochSeconds).clamp(plot.left, plot.right);
    if (right - left < 20) return;
    canvas.drawRect(Rect.fromLTRB(left, 0, right, 3), Paint()..color = color);
    final text = TextPainter(
      text: TextSpan(
        text: stage == SleepStage.wake ? 'Wake' : 'Stage ${stage.label}',
        style: TextStyle(
          fontSize: 9.5 * scale,
          fontWeight: FontWeight.w700,
          color: color.computeLuminance() > 0.4 ? Colors.black87 : Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final tab = Rect.fromLTWH(left + 4, 3, text.width + 10, text.height + 3);
    canvas.drawRRect(
      RRect.fromRectAndCorners(tab, bottomLeft: const Radius.circular(4), bottomRight: const Radius.circular(4)),
      Paint()..color = color,
    );
    text.paint(canvas, tab.topLeft + const Offset(5, 1));
  }

  /// A line per second (when grid is enabled), stronger and numbered at
  /// collision-free intervals using the selected time unit. In windows longer
  /// than an epoch the epoch borders are drawn by the overlay.
  void _secondLines(Canvas canvas, Rect plot, TimeSpan time) {
    final wide = _windowSeconds > 40.5;
    final fine = Paint()..color = const Color(0x0A000000);
    final strong = Paint()..color = const Color(0x1F000000);
    final style = TextStyle(
      fontSize: 8.5 * viewport.displayFontScale,
      color: Colors.black45,
      fontWeight: FontWeight.w600,
    );
    final labelStep = const [5, 10, 15, 30, 60, 120, 300, 600].firstWhere(
      (step) => (step / time.seconds) * plot.width >= 64.0,
      orElse: () => 600,
    );
    final gridStep = wide ? math.max(5, labelStep) : 5;
    final drawFine = plot.width / _windowSeconds >= 4.0;
    for (var s = time.start.ceil(); s <= time.end.floor(); s++) {
      final x = time.x(s.toDouble());
      if (viewport.showTimeGrid) {
        if (s % gridStep == 0) {
          if (!(wide && s % viewport.epochSeconds == 0)) {
            drawDashes(canvas, Offset(x, plot.top), Offset(x, plot.bottom), strong, dash: 4, gap: 3);
          }
        } else if (drawFine) {
          canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), fine);
        }
      }
      if (s >= 0 && s % labelStep == 0 && x >= plot.left + 18 && x <= plot.right - 18) {
        final text = waveformTimeLabel(
          s,
          viewport.eegPanelTimeUnit,
          viewport.recordingStartTime,
        );
        drawLabel(canvas, text, Offset(x, plot.bottom - 8), style: style, anchor: TextAnchor.centre);
      }
    }
  }

  /// Zero line and the two reference amplitudes of each lane.
  void _guides(Canvas canvas, Rect plot, double lane, int lanes) {
    final paint = Paint()
      ..color = _guideColors[viewport.referenceLineColor] ?? _guideColors['Light Grey']!
      ..strokeWidth = viewport.referenceLineThickness;
    final reference = viewport.referenceAmplitudeLineUv;
    // The full range fills 84% of a lane (see the point generation in
    // eeg_backend.dart).
    final offset = 0.42 * lane * reference / math.max(viewport.amplitudeRangeUv, 1e-6);
    for (var c = 0; c < lanes; c++) {
      final middle = (c + 0.5) * lane;
      for (final y in [middle - offset, middle, middle + offset]) {
        drawDashes(canvas, Offset(plot.left, y), Offset(plot.right, y), paint);
      }
    }
    final style = kAxisStyle.copyWith(fontSize: 10, color: Colors.black54);
    final value = reference.toStringAsFixed(reference % 1 == 0 ? 0 : 1);
    for (final (text, y) in [('+$value', lane / 2 - offset), ('0', lane / 2), ('−$value', lane / 2 + offset)]) {
      drawLabel(canvas, text, Offset(plot.left - 4, y), style: style, anchor: TextAnchor.right);
    }
  }

  void _trace(Canvas canvas, Rect plot, Float32List trace, int channel) {
    final step = plot.width / (trace.length - 1);
    final line = Float32List(2 * trace.length);
    for (var i = 0; i < trace.length; i++) {
      line[2 * i] = plot.left + i * step;
      line[2 * i + 1] = trace[i] * plot.height;
    }
    final colors = viewport.signalChannelColors;
    canvas.drawRawPoints(
      ui.PointMode.polygon,
      line,
      Paint()
        ..color = _traceColors[channel < colors.length ? colors[channel] : 'Black'] ?? _traceColors['Black']!
        ..strokeWidth = 0.8,
    );
  }

  /// Oxygen saturation in numbers every five seconds. The lane shows 85% in
  /// the middle and 15% per 0.45 lane heights.
  void _saturationValues(
    Canvas canvas,
    Rect plot,
    TimeSpan time,
    Float32List trace, {
    required double laneMiddle,
    required double laneHeight,
  }) {
    const color = Color(0xFF0369A1);
    for (var mark = (time.start / 5).ceil(); mark * 5 < time.end; mark++) {
      final share = (mark * 5 - time.start) / time.seconds;
      final y = trace[(share * (trace.length - 1)).round()] * plot.height;
      final percent = (85 + (laneMiddle - y) / (0.45 * laneHeight) * 15).clamp(50, 100).round();
      final at = Offset(plot.left + share * plot.width, y);
      canvas.drawCircle(at, 2.5, Paint()..color = color);
      drawLabel(
        canvas,
        '$percent%',
        Offset(at.dx, math.max(8, y - 8)),
        style: TextStyle(fontSize: 8.5 * viewport.displayFontScale, fontWeight: FontWeight.w700, color: color),
        anchor: TextAnchor.centre,
      );
    }
  }

  @override
  bool shouldRepaint(SignalPainter old) =>
      old.leftPad != leftPad || old.drawChannelLabels != drawChannelLabels || !identical(old.viewport, viewport);
}
