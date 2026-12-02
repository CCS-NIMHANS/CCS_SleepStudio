import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ccs_sleep_studio/src/model_packs_dialog.dart';

Map<String, dynamic> _sampleStatusJson() => {
  'packs_dir': '/tmp/ccs_model_packs',
  'bundled': ['yasa'],
  'packs': [
    {
      'id': 'gssc',
      'name': 'GSSC (Greifswald Sleep Stage Classifier)',
      'algorithm': 'gssc',
      'licence': 'AGPL-3.0',
      'licence_url': 'https://github.com/jshanna100/gssc/blob/master/LICENSE',
      'upstream': 'https://github.com/jshanna100/gssc',
      'citation': 'Hanna J, Floel A (2023)',
      'terms': 'Weights remain under AGPL-3.0.',
      'commercial_use': false,
      'experimental': false,
      'installed': false,
      'available_in_this_build': true,
      'availability': 'hosted',
      'size_bytes': 84967644,
    },
    {
      'id': 'tinysleepnet',
      'name': 'TinySleepNet',
      'algorithm': 'tinysleepnet',
      'licence': 'Apache-2.0 (non-commercial)',
      'licence_url': 'https://github.com/akaraspt/tinysleepnet',
      'upstream': 'https://github.com/akaraspt/tinysleepnet',
      'citation': 'Supratak A, Guo Y (2020)',
      'terms': 'Academic, non-commercial research use only.',
      'commercial_use': false,
      'experimental': false,
      'installed': true,
      'available_in_this_build': true,
      'availability': 'pending_permission',
      'size_bytes': 18432281,
    },
    {
      'id': 'seqsleepnet',
      'name': 'SeqSleepNet (PhysioEx checkpoint)',
      'algorithm': 'seqsleepnet',
      'licence': 'Not stated for weights',
      'licence_url': 'https://github.com/pquochuy/SeqSleepNet',
      'upstream': 'https://github.com/guidogagl/physioex',
      'citation': 'Phan H et al. (2019)',
      'terms': 'Academic, non-commercial research use only.',
      'commercial_use': false,
      'experimental': false,
      'installed': false,
      'available_in_this_build': true,
      'availability': 'pending_permission',
      'size_bytes': 881510,
    },
    {
      'id': 'pops',
      'name': 'Luna POPS (s2 model)',
      'algorithm': 'luna',
      'licence': 'GPL-3.0',
      'licence_url': 'https://github.com/remnrem/luna-base/blob/master/LICENSE.txt',
      'upstream': 'https://zzz.nyspi.org/luna/',
      'citation': 'Purcell S et al. (2024)',
      'terms': 'GPL-3.0 only.',
      'commercial_use': true,
      'experimental': false,
      'installed': false,
      'available_in_this_build': false,
      'availability': 'hosted',
      'size_bytes': 18110060,
    },
  ],
};

void main() {
  test('ModelPacksStatus.fromJson parses bundled, dir, and packs', () {
    final status = ModelPacksStatus.fromJson(_sampleStatusJson());
    expect(status.packsDir, '/tmp/ccs_model_packs');
    expect(status.bundled, ['yasa']);
    expect(status.packs, hasLength(4));

    final gssc = status.packs[0];
    expect(gssc.id, 'gssc');
    expect(gssc.installed, isFalse);
    expect(gssc.commercialUse, isFalse);
    expect(gssc.availableInThisBuild, isTrue);
    expect(gssc.isHosted, isTrue);
    expect(gssc.formattedSize, '85.0 MB');

    final seq = status.packs[2];
    expect(seq.id, 'seqsleepnet');
    expect(seq.isHosted, isFalse);
    expect(seq.availability, 'pending_permission');

    final pops = status.packs[3];
    expect(pops.availableInThisBuild, isFalse);
    expect(pops.commercialUse, isTrue);
    expect(pops.isHosted, isTrue);

    final omitted = ModelPackInfo.fromJson({'id': 'x'});
    expect(omitted.availability, 'pending_permission');
    expect(omitted.isHosted, isFalse);
  });

  testWidgets(
    'ModelPacksDialog gates installation behind licence acceptance checkbox',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final installedCalls = <String>[];
      var isGsscInstalled = false;

      Future<ModelPacksStatus> fakeLoad() async {
        final json = _sampleStatusJson();
        final packs = json['packs'] as List<dynamic>;
        (packs[0] as Map<String, dynamic>)['installed'] = isGsscInstalled;
        return ModelPacksStatus.fromJson(json);
      }

      Future<void> fakeInstall(
        String id, {
        void Function(String line)? onProgress,
      }) async {
        installedCalls.add(id);
        onProgress?.call('fetch   gssc/gssc_gru.onnx');
        isGsscInstalled = true;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ModelPacksDialog(
              loadStatus: fakeLoad,
              onInstallPack: fakeInstall,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bundled: YASA (always available)'), findsOneWidget);
      expect(find.text('/tmp/ccs_model_packs'), findsOneWidget);
      expect(find.text('Install…'), findsOneWidget);

      await tester.tap(find.text('Install…'));
      await tester.pumpAndSettle();

      expect(
        find.text('Accept Licence — GSSC (Greifswald Sleep Stage Classifier)'),
        findsOneWidget,
      );

      final acceptButtonFinder = find.widgetWithText(
        FilledButton,
        'Accept & Download',
      );
      expect(tester.widget<FilledButton>(acceptButtonFinder).onPressed, isNull);

      await tester.tap(
        find.byType(CheckboxListTile),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<FilledButton>(acceptButtonFinder).onPressed,
        isNotNull,
      );

      await tester.tap(acceptButtonFinder);
      await tester.pumpAndSettle();

      expect(installedCalls, ['gssc']);
      // After reload, both GSSC and TinySleepNet show as Installed.
      expect(find.text('Install…'), findsNothing);

      final scrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;

      await tester.scrollUntilVisible(
        find.text('Not yet available'),
        200,
        scrollable: scrollable,
      );
      expect(find.text('Awaiting author permission'), findsAtLeastNWidgets(1));
      final pendingBtn = find.widgetWithText(
        OutlinedButton,
        'Not yet available',
      );
      expect(pendingBtn, findsOneWidget);
      expect(tester.widget<OutlinedButton>(pendingBtn).onPressed, isNull);

      await tester.scrollUntilVisible(
        find.text('Unavailable in MIT build'),
        200,
        scrollable: scrollable,
      );
      expect(find.text('Unavailable in MIT build'), findsOneWidget);
    },
  );
}
