import 'dart:convert';
import 'dart:io';

import 'package:ccs_sleep_studio/src/detection_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PopOrderObserver extends NavigatorObserver {
  final events = <String>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) events.add('push_dialog');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) events.add('pop_dialog');
  }
}

void main() {
  testWidgets(
    'AnalyseNidraDetectionDialog pops itself before calling onRun so progress dialog stays visible',
    (tester) async {
      final observer = _PopOrderObserver();
      Map<String, dynamic>? receivedSettings;

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => AnalyseNidraDetectionDialog(
                      channelLabels: const ['F4-A1', 'F3-A2', 'C4-A1', 'C3-A2'],
                      hasStages: true,
                      onRun: (settings) {
                        receivedSettings = settings;
                        observer.events.add('on_run');
                        showDialog<void>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) => const AlertDialog(
                            content: Text('Detection progress visible'),
                          ),
                        );
                      },
                    ),
                  );
                },
                child: const Text('Open Detection'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Detection'));
      await tester.pumpAndSettle();

      expect(
        find.text('Sleep Event Detection (Spindles, Slow Waves & K-Complexes)'),
        findsOneWidget,
      );

      await tester.tap(find.text('Run Detection'));
      await tester.pumpAndSettle();

      expect(receivedSettings, isNotNull);
      expect(
        observer.events,
        equals(['push_dialog', 'pop_dialog', 'on_run', 'push_dialog']),
      );
      expect(
        find.text('Sleep Event Detection (Spindles, Slow Waves & K-Complexes)'),
        findsNothing,
      );
      expect(find.text('Detection progress visible'), findsOneWidget);
    },
  );

  test(
    'Process stdout/stderr stream draining with immediate asFuture does not hang on fast exit',
    () async {
      final proc = await Process.start(
        Platform.isWindows ? 'cmd' : 'echo',
        Platform.isWindows ? ['/c', 'echo', 'hello'] : ['hello'],
      );
      final lines = <String>[];
      final stderrBuffer = StringBuffer();
      final stdoutDone = const Utf8Decoder(allowMalformed: true)
          .bind(proc.stdout)
          .transform(const LineSplitter())
          .listen((line) {
            final trimmed = line.trim();
            if (trimmed.isNotEmpty) lines.add(trimmed);
          })
          .asFuture<void>();
      final stderrDone = const Utf8Decoder(allowMalformed: true)
          .bind(proc.stderr)
          .transform(const LineSplitter())
          .listen((line) {
            stderrBuffer.writeln(line);
          })
          .asFuture<void>();
      final exitCode = await proc.exitCode;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await Future.wait([stdoutDone, stderrDone]).timeout(
        const Duration(seconds: 2),
      );
      expect(exitCode, 0);
      expect(lines, ['hello']);
      expect(stderrBuffer.toString(), isEmpty);
    },
  );
}
