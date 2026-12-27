// Settings for the quick spindle and K-complex detectors.

import 'package:flutter/material.dart';

import 'event_detectors.dart';
import 'models.dart';

enum DetectorKind {
  spindle('Sleep spindles', 'Spindle', 'Ctrl+Shift+S', 3),
  kComplex('K-complexes', 'K-complex', 'Ctrl+K', 1);

  const DetectorKind(this.title, this.eventLabel, this.shortcut, this.defaultDigit);

  final String title;
  final String eventLabel;
  final String shortcut;
  final int defaultDigit;

  /// Stored in the scoring file as the origin of the event.
  String get source => 'Quick detector: $eventLabel';
}

/// What the user asked for.
class DetectionRequest {
  const DetectionRequest({
    required this.kind,
    required this.channel,
    required this.digit,
    required this.stages,
    this.spindle = const SpindleRules(),
    this.kComplex = const KComplexRules(),
  });

  final DetectorKind kind;
  final String channel;

  /// 1 to 12 for F1 to F12, 0 for artefact.
  final int digit;

  /// Stages to search; empty means the whole recording.
  final Set<SleepStage> stages;
  final SpindleRules spindle;
  final KComplexRules kComplex;
}

/// One number the user can change.
class _Setting {
  _Setting(this.name, this.unit, this.help, double value, {required this.min, required this.max})
      : text = TextEditingController(text: _short(value));

  final String name, unit, help;
  final double min, max;
  final TextEditingController text;

  double? get value {
    final v = double.tryParse(text.text.trim());
    return v != null && v >= min && v <= max ? v : null;
  }

  static String _short(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';
}

/// Returns a [DetectionRequest], or null when cancelled.
Future<DetectionRequest?> askForDetection(
  BuildContext context, {
  required DetectorKind kind,
  required List<String> channels,
  required bool scored,
}) {
  return showDialog<DetectionRequest>(
    context: context,
    builder: (_) => EventDetectionDialog(kind: kind, channels: channels, scored: scored),
  );
}

class EventDetectionDialog extends StatefulWidget {
  const EventDetectionDialog({
    super.key,
    required this.kind,
    required this.channels,
    required this.scored,
  });

  final DetectorKind kind;
  final List<String> channels;

  /// Whether the recording has a hypnogram.
  final bool scored;

  @override
  State<EventDetectionDialog> createState() => _EventDetectionDialogState();
}

class _EventDetectionDialogState extends State<EventDetectionDialog> {
  static const _searchable = [
    SleepStage.wake,
    SleepStage.n1,
    SleepStage.n2,
    SleepStage.n3,
    SleepStage.rem,
  ];

  late String? _channel = _likelyChannel(widget.channels);
  late int _digit = widget.kind.defaultDigit;
  late final Set<SleepStage> _stages = {
    if (widget.scored) ...{SleepStage.n2, SleepStage.n3},
  };
  late final Map<String, _Setting> _settings = switch (widget.kind) {
    DetectorKind.spindle => _spindleSettings(),
    DetectorKind.kComplex => _kComplexSettings(),
  };

  static Map<String, _Setting> _spindleSettings() {
    const d = SpindleRules();
    return {
      'low': _Setting('Band from', 'Hz', 'Lower edge of the spindle band.', d.lowHz, min: 8, max: 15),
      'high': _Setting('Band to', 'Hz', 'Upper edge of the spindle band.', d.highHz, min: 11, max: 20),
      'rms': _Setting('Threshold', 'SD',
          'How far sigma activity must rise above its mean. Higher finds fewer events.', d.rmsThreshold,
          min: 0, max: 10),
      'size': _Setting('Smallest size', 'µV',
          'Least peak-to-peak size in the spindle band. 0 switches this off.', d.minPeakToPeakUv,
          min: 0, max: 500),
      'short': _Setting('Shortest', 's', 'AASM: at least 0.5 s.', d.minSeconds, min: 0.1, max: 3),
      'long': _Setting('Longest', 's', 'Longer events are ignored.', d.maxSeconds, min: 0.5, max: 10),
    };
  }

  static Map<String, _Setting> _kComplexSettings() {
    const d = KComplexRules();
    return {
      'size': _Setting('Smallest size', 'µV',
          'Least height from the negative to the positive peak.', d.minPeakToPeakUv,
          min: 10, max: 1000),
      'stand': _Setting('Prominence', '×',
          'Size compared with the usual slow activity around it. Higher finds fewer events.', d.prominence,
          min: 0, max: 10),
      'short': _Setting('Shortest', 's', 'AASM: at least 0.5 s.', d.minSeconds, min: 0.1, max: 3),
      'long': _Setting('Longest', 's', 'Longer events are ignored.', d.maxSeconds, min: 0.5, max: 5),
      'alone': _Setting('Free interval', 's',
          'Waves of similar size closer than this are taken as slow waves, not K-complexes.',
          d.isolationSeconds,
          min: 0, max: 10),
    };
  }

  /// Prefers a central or frontal EEG channel.
  static String? _likelyChannel(List<String> channels) {
    for (final site in const ['C4', 'C3', 'CZ', 'F4', 'F3', 'FZ']) {
      for (final c in channels) {
        if (c.toUpperCase().contains(site)) return c;
      }
    }
    return channels.isEmpty ? null : channels.first;
  }

  @override
  void dispose() {
    for (final s in _settings.values) {
      s.text.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final wrong = _settings.values.where((s) => s.value == null).firstOrNull;
    if (_channel == null || wrong != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(wrong == null
            ? 'Choose a channel.'
            : '${wrong.name} must be between ${wrong.min} and ${wrong.max} ${wrong.unit}.'),
      ));
      setState(() {});
      return;
    }
    double of(String key) => _settings[key]!.value!;
    Navigator.of(context).pop(DetectionRequest(
      kind: widget.kind,
      channel: _channel!,
      digit: _digit,
      stages: Set.of(_stages),
      spindle: widget.kind == DetectorKind.spindle
          ? SpindleRules(
              lowHz: of('low'),
              highHz: of('high'),
              rmsThreshold: of('rms'),
              minPeakToPeakUv: of('size'),
              minSeconds: of('short'),
              maxSeconds: of('long'),
            )
          : const SpindleRules(),
      kComplex: widget.kind == DetectorKind.kComplex
          ? KComplexRules(
              minPeakToPeakUv: of('size'),
              prominence: of('stand'),
              minSeconds: of('short'),
              maxSeconds: of('long'),
              isolationSeconds: of('alone'),
            )
          : const KComplexRules(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final about = switch (widget.kind) {
      DetectorKind.spindle =>
        'Marks spindles on one channel for review, using the criteria of YASA. '
            'For analysis and publication use AnalyseNidra.',
      DetectorKind.kComplex =>
        'Experimental. Marks isolated negative-positive slow waves on one channel. '
            'It has not been validated: check every event.',
    };
    return AlertDialog(
      title: Text('Find ${widget.kind.title.toLowerCase()}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(about, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    initialValue: _channel,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Channel', isDense: true),
                    items: [
                      for (final c in widget.channels.toSet())
                        DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (c) => setState(() => _channel = c),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _digit,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Save as', isDense: true),
                    items: [
                      for (var d = 1; d <= 12; d++) DropdownMenuItem(value: d, child: Text('F$d')),
                      const DropdownMenuItem(value: 0, child: Text('Artefact')),
                    ],
                    onChanged: (d) => setState(() => _digit = d ?? _digit),
                  ),
                ),
              ]),
              const SizedBox(height: 16),
              if (widget.scored) ...[
                Text('Search in', style: Theme.of(context).textTheme.labelLarge),
                Wrap(spacing: 6, children: [
                  for (final s in _searchable)
                    FilterChip(
                      label: Text(s.label),
                      selected: _stages.contains(s),
                      onSelected: (on) => setState(() => on ? _stages.add(s) : _stages.remove(s)),
                    ),
                ]),
                if (_stages.isEmpty) const Text('No stage chosen: the whole recording is searched.'),
              ] else
                const Text('No hypnogram: the whole recording is searched.'),
              const SizedBox(height: 16),
              Wrap(spacing: 16, runSpacing: 12, children: [
                for (final s in _settings.values)
                  SizedBox(
                    width: 136,
                    child: Tooltip(
                      message: s.help,
                      child: TextField(
                        controller: s.text,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: s.name,
                          suffixText: s.unit,
                          isDense: true,
                          errorText: s.value == null ? '${_Setting._short(s.min)} to ${_Setting._short(s.max)}' : null,
                        ),
                      ),
                    ),
                  ),
              ]),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Find')),
      ],
    );
  }
}
