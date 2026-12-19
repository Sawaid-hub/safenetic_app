import 'dart:async';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';

class BatteryOptimizationService extends ChangeNotifier {
  static final BatteryOptimizationService _instance =
      BatteryOptimizationService._internal();

  factory BatteryOptimizationService() => _instance;

  static BatteryOptimizationService get instance => _instance;

  BatteryOptimizationService._internal() {
    _init();
  }

  final Battery _battery = Battery();
  int _batteryLevel = 100;
  bool _isLowPowerMode = false;
  StreamSubscription<BatteryState>? _batteryStateSubscription;
  Timer? _pollTimer;
  bool _disposed = false;

  int get batteryLevel => _batteryLevel;
  bool get isLowPowerMode => _isLowPowerMode;

  // Power threshold to trigger low power mode
  static const int _lowPowerThreshold = 20;

  Future<void> _init() async {
    try {
      await _refreshBattery();
      if (_disposed) return;

      _batteryStateSubscription =
          _battery.onBatteryStateChanged.listen((state) async {
        // Specifically, check percentage to react.
        await _refreshBattery();
      });

      // Fallback timer to check every 5 minutes in case state hasn't changed
      // (sometimes discharging state doesn't trigger continuous events)
      _pollTimer =
          Timer.periodic(const Duration(minutes: 5), (_) => _refreshBattery());
    } catch (e) {
      if (kDebugMode) {
        print("Error initializing BatteryOptimizationService: $e");
      }
    }
  }

  Future<void> _refreshBattery() async {
    try {
      final level = await _battery.batteryLevel;
      if (_disposed) return;
      _batteryLevel = level;
      _updatePowerMode();
    } catch (error) {
      debugPrint('Battery status unavailable: $error');
    }
  }

  void _updatePowerMode() {
    final bool newMode = _batteryLevel <= _lowPowerThreshold;
    if (_isLowPowerMode != newMode) {
      _isLowPowerMode = newMode;
      if (kDebugMode) {
        print(
            "Battery Mode Changed: isLowPowerMode = $_isLowPowerMode (Battery: $_batteryLevel%)");
      }
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _batteryStateSubscription?.cancel();
    super.dispose();
  }
}
