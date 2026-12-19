import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safenetic_app/providers/settings_provider.dart';
import 'package:safenetic_app/models/monitoring_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('saved detection preferences are available before monitoring starts',
      () async {
    SharedPreferences.setMockInitialValues({
      'ai_fall_detection_enabled': false,
      'noise_detection_enabled': false,
    });
    final settings = SettingsProvider();
    await settings.ready;
    expect(settings.fallDetectionEnabled, isFalse);
    expect(settings.noiseDetectionEnabled, isFalse);
    settings.dispose();
  });

  test('changing fall detection persists preference and notifies listeners',
      () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider();
    await settings.ready;
    var notifications = 0;
    settings.addListener(() => notifications++);
    await settings.setFallDetectionEnabled(false);
    expect(settings.fallDetectionEnabled, isFalse);
    expect(notifications, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('ai_fall_detection_enabled'), isFalse);
    settings.dispose();
  });
  test('background monitoring is opt-in and saver is enabled by default',
      () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider();
    await settings.ready;
    expect(settings.backgroundMonitoringEnabled, isFalse);
    expect(settings.backgroundBatterySaver, isTrue);
    expect(settings.safetyMode, SafetyMode.balanced);
    await settings.setBackgroundMonitoringEnabled(true);
    await settings.setBackgroundBatterySaver(false);
    await settings.setSafetyMode(SafetyMode.hiking);
    final reloaded = SettingsProvider();
    await reloaded.ready;
    expect(reloaded.backgroundMonitoringEnabled, isTrue);
    expect(reloaded.backgroundBatterySaver, isFalse);
    expect(reloaded.safetyMode, SafetyMode.hiking);
    settings.dispose();
    reloaded.dispose();
  });
}
