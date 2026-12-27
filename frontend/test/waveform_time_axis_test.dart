import 'package:ccs_sleep_studio/src/plot_helpers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('waveformTimeLabel', () {
    final start = DateTime(2026, 12, 27, 23, 0, 0);

    test('formats Seconds as elapsed recording seconds', () {
      expect(waveformTimeLabel(0, 'Seconds', start), '0 s');
      expect(waveformTimeLabel(-5, 'Seconds', start), '0 s');
      expect(waveformTimeLabel(420, 'Seconds', start), '420 s');
      expect(waveformTimeLabel(425, 'Seconds', start), '425 s');
      expect(waveformTimeLabel(450, 'Seconds', start), '450 s');
      expect(waveformTimeLabel(17070, 'Seconds', start), '17070 s');
      expect(waveformTimeLabel(17075, 'Seconds', start), '17075 s');
    });

    test('formats Minutes with compact minute/second notation', () {
      expect(waveformTimeLabel(0, 'Minutes', start), '0m');
      expect(waveformTimeLabel(420, 'Minutes', start), '7m');
      expect(waveformTimeLabel(425, 'Minutes', start), '7m 05s');
      expect(waveformTimeLabel(450, 'Minutes', start), '7m 30s');
      expect(waveformTimeLabel(17070, 'Minutes', start), '284m 30s');
      expect(waveformTimeLabel(17075, 'Minutes', start), '284m 35s');
    });

    test('formats Hours with compact h/m/s notation', () {
      expect(waveformTimeLabel(0, 'Hours', start), '0s');
      expect(waveformTimeLabel(420, 'Hours', start), '7m');
      expect(waveformTimeLabel(425, 'Hours', start), '7m 05s');
      expect(waveformTimeLabel(3600, 'Hours', start), '1h 00m');
      expect(waveformTimeLabel(17070, 'Hours', start), '4h 44m 30s');
      expect(waveformTimeLabel(17075, 'Hours', start), '4h 44m 35s');
    });

    test('formats Clock time using recordingStart with midnight rollover', () {
      expect(waveformTimeLabel(420, 'Clock time', start), '23:07:00');
      expect(waveformTimeLabel(425, 'Clock time', start), '23:07:05');
      expect(waveformTimeLabel(450, 'Clock time', start), '23:07:30');
      expect(waveformTimeLabel(17070, 'Clock time', start), '03:44:30');
      expect(waveformTimeLabel(17075, 'Clock time', start), '03:44:35');

      final nearMidnight = DateTime(2026, 12, 27, 23, 59, 50);
      expect(waveformTimeLabel(5, 'Clock time', nearMidnight), '23:59:55');
      expect(waveformTimeLabel(15, 'Clock time', nearMidnight), '00:00:05');
    });

    test('formats Clock time without recordingStart as elapsed HH:MM:SS', () {
      expect(waveformTimeLabel(0, 'Clock time', null), '00:00:00');
      expect(waveformTimeLabel(420, 'Clock time', null), '00:07:00');
      expect(waveformTimeLabel(425, 'Clock time', null), '00:07:05');
      expect(waveformTimeLabel(17075, 'Clock time', null), '04:44:35');
    });
  });
}
