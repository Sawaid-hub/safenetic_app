import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safenetic_app/models/monitoring_policy.dart';
import 'battery_optimization_service.dart';
import 'ml_service.dart';

class BackgroundServiceManager {
  static final BackgroundServiceManager _instance =
      BackgroundServiceManager._internal();
  factory BackgroundServiceManager() => _instance;
  BackgroundServiceManager._internal();

  final FlutterBackgroundService _service = FlutterBackgroundService();
  Stream<Map<String, dynamic>?> get events => _service.on('onEmergencyEvent');
  Stream<Map<String, dynamic>?> get status => _service.on('monitoringStatus');

  Future<void> initialize() async {
    const channel = AndroidNotificationChannel(
      'safenetic_bg_service',
      'SafeNetic Background Detection',
      description: 'Indicates when background detection is running',
      importance: Importance.low,
    );
    final notifications = FlutterLocalNotificationsPlugin();
    await notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
    await _configure(noiseEnabled: false);
    // Older versions allowed automatic boot start. Reclaim ownership on
    // launch so no legacy worker keeps recording alongside the dashboard.
    await stopService(clearPending: false);
  }

  Future<void> _configure({required bool noiseEnabled}) async {
    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: onStart,
        autoStart: false,
        autoStartOnBoot: false,
        isForegroundMode: true,
        foregroundServiceTypes: [
          AndroidForegroundType.specialUse,
          if (noiseEnabled) AndroidForegroundType.microphone
        ],
        notificationChannelId: 'safenetic_bg_service',
        initialNotificationTitle: 'SafeNetic detection',
        initialNotificationContent: 'Starting background monitoring…',
        foregroundServiceNotificationId: 888,
      ),
      iosConfiguration: IosConfiguration(
          autoStart: false,
          onForeground: onStart,
          onBackground: onIosBackground),
    );
  }

  /// Called only while the UI is visible, after local monitoring is stopped.
  Future<bool> startService(
      {required bool motionEnabled,
      required bool noiseEnabled,
      required String ownerId}) async {
    if (defaultTargetPlatform != TargetPlatform.android ||
        (!motionEnabled && !noiseEnabled)) return false;
    if (noiseEnabled && !await Permission.microphone.isGranted) {
      if (!await Permission.microphone.request().isGranted) return false;
    }
    if (!await Permission.notification.isGranted &&
        !await Permission.notification.request().isGranted) return false;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed)
      return false;
    if (await _service.isRunning() && !await stopService()) return false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('background_monitoring_owner', ownerId);
    await _configure(noiseEnabled: noiseEnabled);
    // Register before starting to avoid losing the ready event.
    final completer = Completer<bool>();
    final subscription = status.listen((event) {
      if (event != null && !completer.isCompleted)
        completer.complete(event['running'] == true);
    });
    try {
      if (!await _service.startService()) return false;
      return await completer.future
          .timeout(const Duration(seconds: 12), onTimeout: () => false);
    } finally {
      await subscription.cancel();
    }
  }

  Future<bool> isRunning() => _service.isRunning();

  Future<bool> stopService({bool clearPending = true}) async {
    if (await _service.isRunning()) {
      _service.invoke('stopService', {'clearPending': clearPending});
      // Bounded handoff; never start another recorder until this one is gone.
      for (var i = 0; i < 25; i++) {
        if (!await _service.isRunning()) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (await _service.isRunning()) return false;
    }
    if (clearPending) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('background_pending_detection');
      await prefs.remove('background_pending_detection_time');
      await prefs.remove('background_pending_detection_owner');
      await prefs.remove('background_monitoring_owner');
      await FlutterLocalNotificationsPlugin().cancel(id: 889);
    }
    return true;
  }

  void updatePolicy(
      {required SafetyMode mode,
      required bool batterySaver,
      required bool foreground}) {
    _service.invoke('monitoringPolicy', {
      'mode': mode.name,
      'batterySaver': batterySaver,
      'foreground': foreground
    });
  }

  void forwardWearable(double x, double y, double z) {
    _service.invoke('wearableMotion', {'x': x, 'y': y, 'z': z});
  }
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  final ml = MLService();
  final battery = BatteryOptimizationService();
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final notifications = FlutterLocalNotificationsPlugin();
  final subscriptions = <StreamSubscription<dynamic>>[];
  bool stopping = false;
  // Until the main isolate confirms visibility, use the conservative
  // background policy and review notifications.
  bool foreground = false;
  bool saver = prefs.getBool('background_battery_saver') ?? true;
  SafetyMode mode =
      SafetyModeDetails.fromStorage(prefs.getString('safety_mode'));
  final motionEnabled = prefs.getBool('ai_fall_detection_enabled') ?? true;
  final noiseEnabled = prefs.getBool('noise_detection_enabled') ?? true;
  final ownerId = prefs.getString('background_monitoring_owner');
  DateTime? lastSignal;
  MonitoringPolicy getPolicy() => MonitoringPolicy(
      mode: mode,
      background: !foreground,
      batterySaver: saver,
      lowBattery: battery.isLowPowerMode);
  Future<void> stop({bool clearPending = true}) async {
    if (stopping) return;
    stopping = true;
    battery.dispose();
    for (final sub in subscriptions) {
      await sub.cancel();
    }
    try {
      await ml.dispose();
      if (clearPending) {
        await prefs.remove('background_pending_detection');
        await prefs.remove('background_pending_detection_time');
        await prefs.remove('background_pending_detection_owner');
        await notifications.cancel(id: 889);
      }
    } finally {
      service.invoke('monitoringStatus', {'running': false});
      service.stopSelf();
    }
  }

  subscriptions.add(service
      .on('stopService')
      .listen((event) => stop(clearPending: event?['clearPending'] != false)));
  if (ownerId == null ||
      prefs.getBool('background_monitoring_enabled') != true ||
      (!motionEnabled && !noiseEnabled)) {
    await stop();
    return;
  }
  subscriptions.add(service.on('monitoringPolicy').listen((event) {
    if (event == null || stopping) return;
    mode = SafetyModeDetails.fromStorage(event['mode'] as String?);
    saver = event['batterySaver'] == true;
    foreground = event['foreground'] == true;
    ml.updatePolicy(getPolicy());
    if (service is AndroidServiceInstance) {
      service.setForegroundNotificationInfo(
          title: 'SafeNetic detection',
          content:
              '${mode.label} · ${getPolicy().economical ? "Battery saver" : "Monitoring"}');
    }
  }));
  subscriptions.add(service.on('wearableMotion').listen((event) {
    if (event == null || stopping) return;
    final x = event['x'], y = event['y'], z = event['z'];
    if (x is num && y is num && z is num)
      ml.injectExternalAccelerometer(x.toDouble(), y.toDouble(), z.toDouble());
  }));
  battery.addListener(() => ml.updatePolicy(getPolicy()));
  try {
    await notifications.initialize(
        settings: const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    await ml.initialize();
    if (stopping) return;
    Future<void> signal(String type, double confidence) async {
      if (stopping) return;
      final now = DateTime.now();
      if (lastSignal != null &&
          now.difference(lastSignal!) < const Duration(seconds: 15)) return;
      lastSignal = now;
      if (!foreground) {
        // Store a bounded-lived signal before notification delivery. The UI
        // owns the existing cancellable SOS flow; the worker does not silently
        // send an unconfirmed emergency from a separate isolate.
        await prefs.setString('background_pending_detection', type);
        await prefs.setInt(
            'background_pending_detection_time', now.millisecondsSinceEpoch);
        await prefs.setString('background_pending_detection_owner', ownerId);
        if (stopping) return;
        await notifications.show(
            id: 889,
            title: 'Possible emergency detected',
            body:
                '${mode.label}: ${type == "motion" ? "unusual movement" : "distress sound"}. Open SafeNetic to review and send an SOS.',
            notificationDetails: const NotificationDetails(
                android: AndroidNotificationDetails(
                    'safenetic_detection_review', 'Safety detection review',
                    importance: Importance.high, priority: Priority.high)));
      }
      if (!stopping)
        service.invoke('onEmergencyEvent', {
          'type': type,
          'confidence': confidence,
          'owner': ownerId,
          'timestamp': now.millisecondsSinceEpoch
        });
    }

    ml.startMonitoring(
        policy: getPolicy(),
        allowPermissionPrompt: false,
        motionEnabled: motionEnabled,
        noiseEnabled: noiseEnabled,
        onMotion: (anomaly, confidence) {
          if (anomaly)
            unawaited(signal('motion', confidence).catchError((Object error) {
              debugPrint('Background signal failed: $error');
            }));
        },
        onNoise: (distress, confidence) {
          if (distress)
            unawaited(signal('noise', confidence).catchError((Object error) {
              debugPrint('Background signal failed: $error');
            }));
        });
    if (service is AndroidServiceInstance) {
      service.setForegroundNotificationInfo(
          title: 'SafeNetic detection', content: '${mode.label} · Monitoring');
    }
    // A permission grant alone does not prove that the native recorder
    // started. Do not report a successful handoff if the enabled microphone
    // could not be opened by this foreground service.
    await ml.audioIdle;
    if (stopping) return;
    if (noiseEnabled && !ml.isNoiseMonitoring) {
      await stop(clearPending: false);
      return;
    }
    service.invoke('monitoringStatus', {'running': true});
  } catch (error) {
    debugPrint('Background monitoring failed: $error');
    await stop(clearPending: false);
  }
}

@pragma('vm:entry-point')
Future<bool> onIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}
