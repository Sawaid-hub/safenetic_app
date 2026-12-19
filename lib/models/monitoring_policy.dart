/// Monitoring profiles tune work scheduling, not the trained ML thresholds.
/// They do not diagnose a vehicle crash or recognize a specific activity.
enum SafetyMode { balanced, travelling, hiking, driving }

extension SafetyModeDetails on SafetyMode {
  String get label => switch (this) {
        SafetyMode.balanced => 'Balanced',
        SafetyMode.travelling => 'Travelling',
        SafetyMode.hiking => 'Hiking',
        SafetyMode.driving => 'Driving',
      };

  String get description => switch (this) {
        SafetyMode.balanced => 'Everyday motion and distress sound monitoring.',
        SafetyMode.travelling =>
          'Efficient monitoring during long journeys, with faster checks for sudden movement.',
        SafetyMode.hiking =>
          'Prioritizes sudden movement and changes in orientation.',
        SafetyMode.driving =>
          'Prioritizes strong changes in acceleration; not a validated crash detector.',
      };

  static SafetyMode fromStorage(String? value) => SafetyMode.values.firstWhere(
        (mode) => mode.name == value,
        orElse: () => SafetyMode.balanced,
      );
}

/// Pure scheduling policy shared by both monitoring isolates.
class MonitoringPolicy {
  const MonitoringPolicy({
    this.mode = SafetyMode.balanced,
    this.background = false,
    this.batterySaver = true,
    this.lowBattery = false,
  });

  final SafetyMode mode;
  final bool background;
  final bool batterySaver;
  final bool lowBattery;

  bool get economical => batterySaver && (background || lowBattery);

  Duration get motionInterval {
    if (!economical) return const Duration(milliseconds: 500);
    return switch (mode) {
      SafetyMode.balanced => const Duration(milliseconds: 1000),
      SafetyMode.travelling => const Duration(milliseconds: 1500),
      SafetyMode.hiking => const Duration(milliseconds: 750),
      SafetyMode.driving => const Duration(milliseconds: 750),
    };
  }

  /// Mode-specific prioritization only. No signal alone is an SOS trigger.
  /// Values are in m/s² and rad/s, as reported by the device sensors.
  bool prioritizeMotion(
      {required double gravityDeviation,
      required double accelerationChange,
      required double angularSpeed}) {
    return switch (mode) {
      SafetyMode.balanced => gravityDeviation >= 6 || accelerationChange >= 7,
      SafetyMode.travelling => gravityDeviation >= 7 || accelerationChange >= 8,
      SafetyMode.hiking =>
        gravityDeviation >= 4 || accelerationChange >= 5 || angularSpeed >= 2,
      SafetyMode.driving => gravityDeviation >= 5 || accelerationChange >= 4,
    };
  }

  /// 2-second windows are contiguous in quiet power-saving conditions;
  /// louder audio keeps the original 50% overlap. The microphone and
  /// amplitude fallback are never duty-cycled while noise detection is on.
  int audioHopSamples({required double peak, required int sampleRate}) {
    if (!economical) return sampleRate;
    final activityThreshold = switch (mode) {
      SafetyMode.hiking => 0.015,
      SafetyMode.driving => 0.035,
      _ => 0.025,
    };
    return peak >= activityThreshold ? sampleRate : sampleRate * 2;
  }
}
