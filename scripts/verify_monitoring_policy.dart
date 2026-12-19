import 'dart:math';
import 'dart:typed_data';
import 'package:safenetic_app/models/monitoring_policy.dart';
import 'package:safenetic_app/services/spectrogram_processor.dart';

void check(bool condition, String description) {
  if (!condition) throw StateError(description);
  print('PASS: $description');
}

void main() {
  const balanced = MonitoringPolicy();
  const travel =
      MonitoringPolicy(mode: SafetyMode.travelling, background: true);
  const hiking = MonitoringPolicy(mode: SafetyMode.hiking, background: true);
  const driving = MonitoringPolicy(mode: SafetyMode.driving, background: true);
  check(balanced.motionInterval.inMilliseconds == 500,
      'Foreground cadence unchanged');
  check(travel.motionInterval.inMilliseconds == 1500,
      'Travel uses longer routine background cadence');
  check(
      hiking.prioritizeMotion(
          gravityDeviation: 0, accelerationChange: 0, angularSpeed: 2.2),
      'Hiking prioritizes rapid orientation change');
  check(
      driving.prioritizeMotion(
          gravityDeviation: 0, accelerationChange: 4.2, angularSpeed: 0),
      'Driving prioritizes rapid acceleration change');
  check(
      !travel.prioritizeMotion(
          gravityDeviation: 0, accelerationChange: 2, angularSpeed: 0),
      'Ordinary movement follows normal cadence');
  check(travel.audioHopSamples(peak: 0.005, sampleRate: 16000) == 32000,
      'Quiet background windows are contiguous at two seconds');
  check(travel.audioHopSamples(peak: 0.1, sampleRate: 16000) == 16000,
      'Louder activity restores one-second overlap');
  check(
      const MonitoringPolicy(background: true, batterySaver: false)
              .audioHopSamples(peak: 0, sampleRate: 16000) ==
          16000,
      'Disabling saver restores full audio cadence');
  check(SafetyModeDetails.fromStorage('invalid') == SafetyMode.balanced,
      'Invalid saved mode falls back safely');

  final rng = Random(42);
  final samples = List<double>.generate(
      64000, (i) => 0.1 * sin(i * 0.047) + (rng.nextDouble() - 0.5) * 0.02);
  final cached = SpectrogramProcessor();
  cached.extract(samples.sublist(0, 32000), 0);
  final warm =
      Float32List.view(cached.extract(samples.sublist(16000, 48000), 16000)!);
  final cold = Float32List.view(
      SpectrogramProcessor().extract(samples.sublist(16000, 48000), 16000)!);
  check(cached.reusedFrames > 0,
      'Overlapping FFT and Mel frames reused (${cached.reusedFrames})');
  check(
      warm.length == 256 * 256 * 3 &&
          warm.length == cold.length &&
          List.generate(warm.length, (i) => warm[i] == cold[i])
              .every((same) => same),
      'Cached and fresh 256x256 RGB tensor values are identical');
  final gap =
      Float32List.view(cached.extract(samples.sublist(32000, 64000), 32000)!);
  check(gap.every((value) => value.isFinite && value >= 0 && value <= 1),
      'Output stays finite and normalized');
}
