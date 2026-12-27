// Whole-night panels: spectrogram and hypnogram.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'analyse_options.dart';
import 'colour_scales.dart';
import 'display_dsp.dart' show runningMedian;
import 'models.dart';
import 'plot_helpers.dart';

class NightSpectrogramPainter extends CustomPainter {
  NightSpectrogramPainter(this.viewport);

  final EegViewport viewport;

  /// Right margin for the colour key; app.dart uses it for clicks.
  static const double rightPad = 38;

  @override
  void paint(Canvas canvas, Size size) {
    final image = viewport.spectrogramImage;
    final epochs = viewport.spectrogramPower.length;
    if (epochs == 0) {
      drawEmptyPanel(
        canvas,
        size,
        viewport.totalDurationSeconds > 0 && viewport.channelLabels.isNotEmpty
            ? 'Spectrogram is off. Press "spectrogram" in the toolbar to compute it.'
            : 'Open a recording to see its spectrogram.',
      );
      return;
    }
    final plot = Rect.fromLTRB(kPanelLeftPad, 0, size.width - rightPad, size.height - kTimeAxisHeight);
    if (plot.width <= 0 || plot.height <= 0) return;
    if (image != null) {
      paintImage(canvas: canvas, rect: plot, image: image, fit: BoxFit.fill, filterQuality: FilterQuality.low);
    } else {
      canvas.drawRect(plot, Paint()..color = sequentialScale.table.first);
    }

    final low = math.min(viewport.spectrogramFreqMin, viewport.spectrogramFreqMax);
    final high = math.max(viewport.spectrogramFreqMin, viewport.spectrogramFreqMax);
    for (final hz in roundMarks(low, high, count: math.max(2, plot.height ~/ 24))) {
      final y = plot.bottom - (hz - low) / math.max(high - low, 1e-6) * plot.height;
      drawLabel(
        canvas,
        '${hz % 1 == 0 ? hz.toInt() : hz} Hz',
        Offset(plot.left - 6, y.clamp(plot.top + 6, plot.bottom - 4)),
        anchor: TextAnchor.right,
      );
    }

    TimeSpan(start: 0, seconds: viewport.totalDurationSeconds, left: plot.left, width: plot.width)
        .drawAxis(canvas, plot.bottom, unit: viewport.eegPanelTimeUnit, recordingStart: viewport.recordingStartTime);

    // The epoch on screen, framed so that it shows on dark and light colours.
    final epochWidth = plot.width / epochs;
    final here = Rect.fromLTWH(
      plot.left + viewport.currentEpoch * epochWidth,
      plot.top,
      math.max(2, epochWidth),
      plot.height,
    );
    canvas
      ..drawRect(here.inflate(1), Paint()..color = Colors.black54)
      ..drawRect(here, Paint()..color = Colors.white);

    drawBadge(
      canvas,
      panelChannel(
        viewport.spectrogramChannelLabel,
        viewport.channelLabels,
        viewport.spectrogramChannelIndex,
        filtered: viewport.spectrogramFiltered,
      ),
      plot.topRight + const Offset(-4, 4),
    );
    drawScaleKey(
      canvas,
      Rect.fromLTWH(plot.right + 6, plot.height * 0.1, 7, plot.height * 0.8),
      sequentialScale,
      viewport.spectrogramPowerMin,
      viewport.spectrogramPowerMax,
    );
  }

  @override
  bool shouldRepaint(NightSpectrogramPainter old) => !identical(old.viewport, viewport);
}

/// Hypnogram with rows for events, W, REM, N1, N2 and N3, and an optional
/// curve (slow-wave activity, NeuroLoopGain or stage probability) over the
/// stage rows.
class HypnogramPainter extends CustomPainter {
  HypnogramPainter(
    this.viewport, {
    this.swaKernelSize = 1,
    this.comparisonStages,
    this.nlgOverlay,
    this.startEpoch,
    this.endEpoch,
    this.showMicroEvents = true,
  });

  final EegViewport viewport;

  /// Width in epochs of the running median of slow-wave activity.
  final int swaKernelSize;
  final List<SleepStage>? comparisonStages;
  final NlgOverlayData? nlgOverlay;
  final int? startEpoch, endEpoch;
  final bool showMicroEvents;

  /// Left margin; app.dart uses it for clicks.
  static const double leftPad = 48;

  static const List<SleepStage> _rows = [
    SleepStage.wake,
    SleepStage.rem,
    SleepStage.n1,
    SleepStage.n2,
    SleepStage.n3,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (viewport.stages.isEmpty) {
      drawEmptyPanel(canvas, size, '');
      return;
    }
    _HypnogramDrawing(this, canvas, size).draw();
  }

  @override
  bool shouldRepaint(HypnogramPainter old) =>
      !identical(old.viewport, viewport) ||
      !identical(old.nlgOverlay, nlgOverlay) ||
      !identical(old.comparisonStages, comparisonStages) ||
      old.swaKernelSize != swaKernelSize ||
      old.showMicroEvents != showMicroEvents ||
      old.startEpoch != startEpoch ||
      old.endEpoch != endEpoch;
}

class _HypnogramDrawing {
  _HypnogramDrawing(this.settings, this.canvas, this.size)
      : view = settings.viewport,
        first = settings.startEpoch ?? 0,
        last = math.max(
          (settings.startEpoch ?? 0) + 1,
          settings.endEpoch ?? settings.viewport.stages.length,
        );

  final HypnogramPainter settings;
  final Canvas canvas;
  final Size size;
  final EegViewport view;

  /// Epochs on screen: [first] to [last] - 1.
  final int first, last;

  late final Rect plot = Rect.fromLTRB(HypnogramPainter.leftPad, 0, size.width, size.height - kTimeAxisHeight);
  late final double rowHeight = plot.height / (HypnogramPainter._rows.length + 1.2);
  late final double eventRow = 1.2 * rowHeight;
  late final double epochWidth = plot.width / (last - first);
  late final TimeSpan time = TimeSpan(
    start: first * view.epochSeconds.toDouble(),
    seconds: (last - first) * view.epochSeconds.toDouble(),
    left: plot.left,
    width: plot.width,
  );

  double _epochX(num epoch) => plot.left + (epoch - first) * epochWidth;
  double _rowTop(int row) => plot.top + eventRow + row * rowHeight;

  /// Height of a value from 0 to 1 on the curve area, which spans the stage rows.
  double _curveY(double share) => plot.bottom - share.clamp(0.0, 1.0) * (plot.height - eventRow);

  void draw() {
    if (plot.width <= 0 || plot.height <= 0) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = kPanelBackground);
    _rowsAndNames();
    _disagreements();
    canvas
      ..save()
      ..clipRect(plot);
    _stages();
    _curve();
    _events();
    _lights();
    _here();
    canvas.restore();
    time.drawAxis(canvas, plot.bottom, unit: view.eegPanelTimeUnit, recordingStart: view.recordingStartTime);
  }

  void _rowsAndNames() {
    final style = kAxisStyle.copyWith(fontSize: math.min(11, rowHeight * 0.9));
    drawLabel(canvas, 'Events', Offset(plot.left - 5, eventRow / 2), style: style, anchor: TextAnchor.right);
    for (final (row, stage) in HypnogramPainter._rows.indexed) {
      final top = _rowTop(row);
      if (row.isEven) {
        canvas.drawRect(
          Rect.fromLTRB(plot.left, top, plot.right, top + rowHeight),
          Paint()..color = const Color(0x0A000000),
        );
      }
      drawLabel(
        canvas,
        stage.shortLabel,
        Offset(plot.left - 5, top + rowHeight / 2),
        style: style,
        anchor: TextAnchor.right,
      );
    }
  }

  /// One bar per run of equal stages, joined by thin lines.
  void _stages() {
    final joint = Paint()
      ..color = const Color(0xFF90A4AE)
      ..strokeWidth = 1;
    double? previousY;
    for (var from = first; from < math.min(last, view.stages.length);) {
      final stage = view.stages[from];
      var to = from + 1;
      while (to < math.min(last, view.stages.length) && view.stages[to] == stage) {
        to++;
      }
      final row = HypnogramPainter._rows.indexOf(stage);
      if (row >= 0) {
        final middle = _rowTop(row) + rowHeight / 2;
        if (previousY != null) {
          canvas.drawLine(Offset(_epochX(from), previousY), Offset(_epochX(from), middle), joint);
        }
        canvas.drawRect(
          Rect.fromLTRB(_epochX(from), middle - 0.36 * rowHeight, _epochX(to), middle + 0.36 * rowHeight),
          Paint()..color = stageColor(stage),
        );
        previousY = middle;
      } else {
        previousY = null;
        if (stage == SleepStage.inconclusive) {
          canvas.drawRect(
            Rect.fromLTRB(_epochX(from), _rowTop(0), _epochX(to), plot.bottom),
            Paint()..color = stageColor(stage).withAlpha(40),
          );
        }
      }
      from = to;
    }
    // Epochs marked as uncertain: an orange bar above the stage.
    final doubt = Paint()..color = const Color(0xFFF57C00);
    for (var e = first; e < math.min(last, view.stagesUncertain.length); e++) {
      if (!view.stagesUncertain[e]) continue;
      final row = HypnogramPainter._rows.indexOf(view.stages[e]);
      final top = _rowTop(math.max(0, row));
      canvas.drawRect(Rect.fromLTWH(_epochX(e), top, math.max(1.5, epochWidth), 0.14 * rowHeight + 1), doubt);
    }
  }

  void _disagreements() {
    final other = settings.comparisonStages;
    if (other == null) return;
    final shade = Paint()..color = const Color(0x14D32F2F);
    final mark = Paint()..color = const Color(0xFFD32F2F);
    for (var e = first; e < [last, view.stages.length, other.length].reduce(math.min); e++) {
      final (mine, theirs) = (view.stages[e], other[e]);
      if (mine == theirs || !mine.isScored || !theirs.isScored) continue;
      canvas
        ..drawRect(Rect.fromLTWH(_epochX(e), 0, epochWidth, plot.height), shade)
        ..drawRect(Rect.fromLTWH(_epochX(e), plot.bottom - 3, math.max(1, epochWidth), 3), mark);
    }
  }

  void _curve() {
    switch (view.hypnogramOverlayMode) {
      case 'Off':
        break;
      case 'NeuroLoopGain':
        _loopGain();
      case 'Sleep-stage probability':
        _probability();
      default:
        _slowWaveActivity();
    }
  }

  /// Draws values per epoch as a line that breaks at missing values.
  bool _line(double? Function(int epoch) valueAt, int count, Paint paint) {
    final path = Path();
    var pen = false, any = false;
    for (var e = first; e < math.min(last, count); e++) {
      final v = valueAt(e);
      if (v == null || !v.isFinite) {
        pen = false;
        continue;
      }
      final at = Offset(_epochX(e + 0.5), _curveY(v));
      pen ? path.lineTo(at.dx, at.dy) : path.moveTo(at.dx, at.dy);
      pen = any = true;
    }
    if (any) canvas.drawPath(path, paint);
    return any;
  }

  static Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;

  /// What the curve shows, in the wake row so that it leaves the events free.
  void _note(String text, {Color color = Colors.black54}) => drawLabel(
        canvas,
        text,
        Offset(size.width - 8, eventRow + math.min(9, rowHeight / 2)),
        style: kAxisStyle.copyWith(fontSize: 10, color: color, backgroundColor: const Color(0xCCFAFAFA)),
        anchor: TextAnchor.right,
        maxWidth: 420,
      );

  void _slowWaveActivity() {
    final swa = view.swaPerEpoch;
    if (swa.isEmpty) {
      if (view.totalDurationSeconds > 0) _note('Slow-wave activity unavailable for this recording.');
      return;
    }
    final smooth = runningMedian(swa, settings.swaKernelSize);
    // 99th percentile, so that a few artefacts do not flatten the curve.
    final ranked = [...smooth]..sort();
    final top = ranked[(0.99 * (ranked.length - 1)).round()];
    if (top <= 0) return;
    _line((e) => smooth[e] / top, smooth.length, _stroke(const Color(0xB3000000), 1.3));
    _note('0.5–4 Hz power, full scale ${top.toStringAsFixed(top < 10 ? 1 : 0)} µV²/Hz');
  }

  /// NeuroLoopGain per epoch, averaged over the analysed channels and over
  /// three epochs.
  void _loopGain() {
    final data = settings.nlgOverlay;
    if (data == null || data.isEmpty) {
      _note('NeuroLoopGain: run AnalyseNidra with NeuroLoopGain selected.');
      return;
    }
    final highest = data.epochGain.values.expand((s) => s).nonNulls.fold(0.0, math.max);
    final percent = highest > 15;
    final scale = percent ? 100.0 : math.max(2.0, (highest * 1.15).ceilToDouble());
    final guide = Paint()..color = const Color(0x1A000000);
    for (final mark in percent ? const [0.0, 50.0, 100.0] : {0.0, 1.0, scale}) {
      final y = _curveY(mark / scale);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), guide);
      drawLabel(
        canvas,
        percent ? '${mark.toInt()}%' : (mark == 1 ? '1.0 (loop)' : mark.toStringAsFixed(1)),
        Offset(plot.right - 3, y - 6),
        style: kAxisStyle.copyWith(fontSize: 8.5, color: Colors.black54),
        anchor: TextAnchor.right,
      );
    }
    const names = {'slow_wave': 'Slow-wave gain', 'sigma': 'Sigma gain', 'alpha': 'Alpha gain'};
    var right = size.width - 40;
    for (final band in {...names.keys, ...data.epochGain.keys}) {
      final series = data.epochGain[band];
      if (series == null) continue;
      _line(
        (e) {
          if (series[e] == null) return null;
          final near = series.sublist(math.max(0, e - 1), math.min(series.length, e + 2)).nonNulls;
          return near.reduce((a, b) => a + b) / near.length / scale;
        },
        series.length,
        _stroke(nlgBandColor(band), 1.5),
      );
      right -= 12 +
          drawLabel(
            canvas,
            names[band] ?? '$band gain',
            Offset(right, eventRow + math.min(9, rowHeight / 2)),
            style: kAxisStyle.copyWith(fontSize: 10, color: nlgBandColor(band)),
            anchor: TextAnchor.right,
          ).width;
    }
  }

  void _probability() {
    final wanted = view.hypnogramProbabilityStage.toUpperCase();
    final stage = HypnogramPainter._rows.firstWhere(
      (s) => s.label.toUpperCase() == wanted || s.shortLabel == wanted || (wanted == 'R' && s == SleepStage.rem),
      orElse: () => SleepStage.n2,
    );
    final given = view.stageProbabilities;
    final shown = _line((e) => given[e][stage], given.length, _stroke(stageColor(stage), 2));
    _note(
      shown ? 'Probability of ${stage.label}, 0 to 100%' : 'This scoring has no stage probabilities.',
      color: shown ? stageColor(stage) : Colors.black54,
    );
  }

  /// Events in up to four lanes. Long events come first; spindles, slow
  /// waves and other short events go below them.
  void _events() {
    final shown = [
      for (final e in view.scoredEvents)
        if (!isMarkerDisabled(e, view.disabledMarkerLabels))
          (event: e, from: math.min(e.startSec, e.endSec), to: math.max(e.startSec, e.endSec)),
    ].where((e) => e.to >= time.start && e.from <= time.end).toList()
      ..sort((a, b) => a.from.compareTo(b.from));
    bool isLong(({ScoredEvent event, double from, double to}) e) => e.to - e.from >= 15;
    bool isWave(ScoredEvent e) =>
        e.digit == 7 || e.digit == 8 || e.label.startsWith('SlowWave') || e.label.startsWith('Spindle');
    final ordered = [
      ...shown.where(isLong),
      ...shown.where((e) => !isLong(e) && (settings.showMicroEvents || !isWave(e.event))),
    ];
    if (ordered.isEmpty) return;

    final longLanes = <double>[], shortLanes = <double>[]; // time at which each lane is free
    final placed = [
      for (final e in ordered)
        () {
          final lanes = isLong(e) ? longLanes : shortLanes;
          var lane = lanes.indexWhere((free) => free <= e.from);
          if (lane < 0) {
            lane = lanes.length;
            lanes.add(0);
          }
          lanes[lane] = e.to;
          return (item: e, lane: lane);
        }(),
    ];
    final lanes = (longLanes.length + shortLanes.length).clamp(1, 4);
    final height = (eventRow - 4) / lanes;
    for (final (:item, :lane) in placed) {
      final row = math.min(lanes - 1, isLong(item) ? lane : longLanes.length + lane);
      final left = time.x(math.max(item.from, time.start));
      canvas.drawRRect(
        RRect.fromLTRBR(
          left,
          2 + row * height,
          math.max(left + 2.5, time.x(math.min(item.to, time.end))),
          2 + (row + 1) * height - (lanes > 1 ? 1 : 0),
          const Radius.circular(1.5),
        ),
        Paint()..color = markerColorForDigit(item.event.digit),
      );
    }
  }

  void _lights() {
    final total = view.totalDurationSeconds;
    if (total <= 0) return;
    for (final (name, second, color) in [
      ('Lights off', view.lightsOffSeconds ?? 0, Colors.deepPurple),
      ('Lights on', view.lightsOnSeconds ?? total, Colors.teal),
    ]) {
      final at = second.clamp(0.0, total).toDouble();
      if (!time.shows(at)) continue;
      final x = time.x(at);
      drawDashes(canvas, Offset(x, 0), Offset(x, plot.bottom), _stroke(color, 2), dash: 6);
      // Top triangular drag handle (kept clear of the Expand button on the far right).
      if (x < plot.right - 68) {
        final tri = Path()
          ..moveTo(x - 5, plot.top)
          ..lineTo(x + 5, plot.top)
          ..lineTo(x, plot.top + 8)
          ..close();
        canvas.drawPath(tri, Paint()..color = color);
      }
      // Bottom rounded draggable pill badge.
      final text = TextPainter(
        text: TextSpan(
          text: name,
          style: kAxisStyle.copyWith(fontSize: 9.5, fontWeight: FontWeight.w700, color: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pillW = text.width + 10;
      final pillH = text.height + 4;
      final nearRight = x > plot.right - pillW - 6;
      final double pillLeft = (nearRight ? x - pillW - 3 : x + 3)
          .clamp(plot.left, math.max(plot.left, plot.right - pillW))
          .toDouble();
      final pill = RRect.fromRectAndRadius(
        Rect.fromLTWH(pillLeft, plot.bottom - pillH - 2, pillW, pillH),
        const Radius.circular(4),
      );
      canvas
        ..drawRRect(pill, Paint()..color = const Color(0xEAFFFFFF))
        ..drawRRect(pill, Paint()..color = color.withAlpha(150)..style = PaintingStyle.stroke..strokeWidth = 1);
      text.paint(canvas, Offset(pillLeft + 5, plot.bottom - pillH));
    }
  }

  void _here() {
    final epoch = view.currentEpoch;
    if (epoch < first || epoch >= last) return;
    canvas.drawRect(
      Rect.fromLTWH(_epochX(epoch), 0, math.max(1.5, epochWidth), plot.height),
      Paint()..color = const Color(0x99000000),
    );
  }
}
