import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/drivers/light_driver.dart';
import 'package:lumis/core/drivers/wiz_driver.dart';
import 'package:lumis/core/models/color.dart';
import 'package:lumis/core/models/device.dart';

void main() {
  const lamp = LightDevice(
    id: 'wiz_test',
    name: 'Test WiZ Lamp',
    roomId: 'desk',
    protocol: LightProtocol.wiz,
    host: '192.168.1.52',
    port: 38899,
  );

  group('WizDriver', () {
    test('builds expected setPilot payload and clamps dimming', () {
      final payload = WizDriver.buildSetPilotPayload(
        const LightCommand(
          power: true,
          brightness: 255,
          color: RgbColor(12, 34, 56),
        ),
      );

      expect(payload['method'], 'setPilot');
      expect(payload['params'], {
        'state': true,
        'dimming': 100,
        'r': 12,
        'g': 34,
        'b': 56,
      });
    });

    test('serializes concurrent commands per device (max=1)', () async {
      var active = 0;
      var maxActive = 0;
      final driver = WizDriver(
        transport: (host, port, payload, timeout) async {
          active++;
          if (active > maxActive) maxActive = active;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          active--;
          return {
            'result': {'success': true},
          };
        },
      );

      await Future.wait([
        driver.applyCommand(lamp, const LightCommand(power: true)),
        driver.applyCommand(lamp, const LightCommand(brightness: 180)),
        driver.applyCommand(lamp, const LightCommand(brightness: 90)),
      ]);

      expect(maxActive, 1);
    });

    test('maps TimeoutException to ReachabilityStatus.timeout', () async {
      final driver = WizDriver(
        transport: (host, port, payload, timeout) async {
          expect(timeout.inMilliseconds, inInclusiveRange(500, 1000));
          throw TimeoutException('no reply');
        },
      );

      final result = await driver.fetchState(
        lamp,
        timeout: const Duration(milliseconds: 100),
      );
      expect(result.ok, isFalse);
      expect(result.reachability, ReachabilityStatus.timeout);
    });
  });
}
