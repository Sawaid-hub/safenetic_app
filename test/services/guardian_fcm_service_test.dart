import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:safenetic_app/services/guardian_fcm_service.dart';

void main() {
  group('GuardianFcmService.decodeNotificationPayload', () {
    test('decodes structured JSON notification payload', () {
      final raw = jsonEncode({
        'sosId': 'sos-123',
        'userId': 'user-456',
        'userName': 'Alex',
        'alertType': 'fall',
        'latitude': '33.6844',
        'longitude': '73.0479',
      });

      final decoded = GuardianFcmService.decodeNotificationPayload(raw);

      expect(decoded['sosId'], 'sos-123');
      expect(decoded['userId'], 'user-456');
      expect(decoded['userName'], 'Alex');
      expect(decoded['alertType'], 'fall');
      expect(decoded['latitude'], '33.6844');
      expect(decoded['longitude'], '73.0479');
    });

    test('falls back to sosId map for legacy non-JSON string payloads', () {
      final decoded = GuardianFcmService.decodeNotificationPayload('sos-legacy');

      expect(decoded, {'sosId': 'sos-legacy'});
    });

    test('returns empty map for null or empty payloads', () {
      expect(GuardianFcmService.decodeNotificationPayload(null), isEmpty);
      expect(GuardianFcmService.decodeNotificationPayload(''), isEmpty);
    });
  });
}
