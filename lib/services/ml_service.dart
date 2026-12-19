import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import 'audio_service.dart';
import 'package:safenetic_app/models/monitoring_policy.dart';

/// ML Service for motion detection and noise detection inference.
///
/// Uses TFLite models from assets/models/:
/// - motion_detection.tflite  – 1D CNN, input [1, 128, 6], output [1, 1] sigmoid
/// - noise_detection.tflite   – MobileNetV2, input [1, 256, 256, 3], output [1, 1] sigmoid
///
/// The noise model runs on mel-spectrogram images extracted from microphone audio
/// by AudioService (256×256 grayscale replicated to 3 RGB channels).
class MLService {
  static final MLService _instance = MLService._internal();
  factory MLService() => _instance;
  MLService._internal();

  bool _isInitialized = false;
  Future<void>? _initializing;
  Future<void>? _disposing;
  bool _isMonitoring = false;
  bool _motionEnabled = false;
  final _results = StreamController<DetectionResult>.broadcast();
  Stream<DetectionResult> get results => _results.stream;
  Future<void> _audioOperation = Future.value();
  int _monitoringGeneration = 0;

  /// Whether TFLite loaded successfully (false = stub/heuristic mode)
  bool _tfliteReady = false;

  // TFLite interpreters
  Interpreter? _motionInterpreter;
  Interpreter? _noiseInterpreter;
  IsolateInterpreter? _motionIsolateInterpreter;
  IsolateInterpreter? _noiseIsolateInterpreter;
  bool _motionInferenceInFlight = false;
  bool _noiseInferenceInFlight = false;

  // Motion detection parameters
  static const int motionWindowSize = 128;
  static const int motionFeatures = 6; // ax, ay, az, gx, gy, gz
  final List<List<double>> _sensorBuffer = [];

  // Detection callbacks
  Function(bool isAnomaly, double confidence)? onMotionDetection;
  Function(bool isDistress, double confidence)? onNoiseDetection;

  // Sensor subscriptions
  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroscopeSubscription;

  // Current sensor values
  double _ax = 0, _ay = 0, _az = 0;
  double _gx = 0, _gy = 0, _gz = 0;

  MonitoringPolicy _policy = const MonitoringPolicy();
  final Stopwatch _motionClock = Stopwatch();
  Duration? _lastMotionInference;
  double _accelerationChange = 0;

  // Audio service for noise detection
  final AudioService _audioService = AudioService();

  // Cooldown to prevent rapid-fire noise alerts
  DateTime? _lastNoiseAlertTime;
  static const Duration _noiseAlertCooldown = Duration(seconds: 10);

  // =========================================================================
  // INITIALIZATION
  // =========================================================================

  /// Initialize the ML models.
  /// Tries to load TFLite models; falls back to heuristic mode on failure.
  Future<void> initialize() async {
    await _disposing;
    if (_isInitialized) return;
    final pending = _initializing;
    if (pending != null) return pending;
    final future = _initialize();
    _initializing = future;
    try {
      await future;
    } finally {
      _initializing = null;
    }
  }

  Future<void> _initialize() async {
    try {
      _motionInterpreter = await Interpreter.fromAsset(
        'models/motion_detection.tflite',
      );
      _motionIsolateInterpreter = await IsolateInterpreter.create(
        address: _motionInterpreter!.address,
        debugName: 'SafeNeticMotionInference',
      );
      if (kDebugMode) print('✅ Motion detection model loaded');

      try {
        _noiseInterpreter = await Interpreter.fromAsset(
          'models/noise_detection.tflite',
        );
        _noiseIsolateInterpreter = await IsolateInterpreter.create(
          address: _noiseInterpreter!.address,
          debugName: 'SafeNeticNoiseInference',
        );
        if (kDebugMode) print('✅ Noise detection model loaded');
      } catch (e) {
        await _noiseIsolateInterpreter?.close();
        _noiseIsolateInterpreter = null;
        _noiseInterpreter?.close();
        _noiseInterpreter = null;
        if (kDebugMode) print('⚠️  Noise model load failed (non-critical): $e');
      }

      _tfliteReady = true;
      if (kDebugMode) print('ML Service initialized (TFLite mode)');
    } catch (e) {
      if (kDebugMode) {
        print('⚠️  TFLite load failed, using heuristic fallback: $e');
      }
      _tfliteReady = false;
    }

    _isInitialized = true;
  }

  /// Check if service is initialized
  bool get isInitialized => _isInitialized;

  /// Check if TFLite models are active (vs heuristic fallback)
  bool get isTfliteReady => _tfliteReady;

  /// Check if monitoring is active
  bool get isMonitoring => _isMonitoring;
  bool get isNoiseMonitoring => _isMonitoring && _audioService.isListening;

  // =========================================================================
  // MONITORING
  // =========================================================================

  /// Start monitoring sensors and running inference
  void startMonitoring({
    Function(bool isAnomaly, double confidence)? onMotion,
    Function(bool isDistress, double confidence)? onNoise,
    MonitoringPolicy policy = const MonitoringPolicy(),
    bool allowPermissionPrompt = true,
    bool noiseEnabled = true,
    bool motionEnabled = true,
  }) {
    if (!_isInitialized) {
      throw StateError('MLService not initialized. Call initialize() first.');
    }

    if (_isMonitoring) return;

    onMotionDetection = onMotion;
    onNoiseDetection = onNoise;
    if (!motionEnabled && !noiseEnabled) return;
    _isMonitoring = true;
    _motionEnabled = motionEnabled;
    updatePolicy(policy);
    _motionClock
      ..reset()
      ..start();
    _lastMotionInference = null;
    final generation = ++_monitoringGeneration;

    if (motionEnabled) {
      // Subscribe to accelerometer
      _accelerometerSubscription = accelerometerEventStream().listen((event) {
        _accelerationChange = sqrt(pow(event.x - _ax, 2) +
            pow(event.y - _ay, 2) +
            pow(event.z - _az, 2));
        _ax = event.x;
        _ay = event.y;
        _az = event.z;
        _addSensorReading();
        _maybeRunMotionInference();
      });

      // Subscribe to gyroscope
      _gyroscopeSubscription = gyroscopeEventStream().listen((event) {
        _gx = event.x;
        _gy = event.y;
        _gz = event.z;
      });

      // Inference is scheduled only after a fresh sensor reading.
    }

    // Start audio listening for noise detection
    // ALWAYS start audio when noiseEnabled — even if TFLite model not loaded.
    // The dB amplitude fallback fires via AudioService.onDistressByAmplitude.
    if (noiseEnabled) {
      _audioOperation = _audioOperation.then((_) async {
        if (!_isMonitoring || generation != _monitoringGeneration) return;
        try {
          _audioService.onDistressByAmplitude = (rms) {
            if (!_isMonitoring || generation != _monitoringGeneration) return;
            final now = DateTime.now();
            if (_lastNoiseAlertTime != null &&
                now.difference(_lastNoiseAlertTime!) < _noiseAlertCooldown)
              return;
            _lastNoiseAlertTime = now;
            _emitNoise(true, ((rms + 1.0) / 1.0).clamp(0.0, 1.0));
          };
          await _audioService.startListening(
            allowPermissionPrompt: allowPermissionPrompt,
            shouldExtractFeatures: () =>
                !_noiseInferenceInFlight &&
                _isMonitoring &&
                generation == _monitoringGeneration,
            onFeatures: _noiseInterpreter != null
                ? (spectrogramData) => _runTFLiteNoiseDetection(spectrogramData)
                : null,
          );
        } catch (error) {
          debugPrint('Audio monitoring could not start: $error');
        }
      });
    }

    if (kDebugMode) {
      print(
          'ML monitoring started (${_tfliteReady ? "TFLite" : "heuristic"} mode)');
    }
  }

  /// Changes scheduling without restarting sensor or microphone subscriptions.
  void updatePolicy(MonitoringPolicy policy) {
    _policy = policy;
    _audioService.updatePolicy(policy);
  }

  void _maybeRunMotionInference() {
    if (!_isMonitoring ||
        !_motionEnabled ||
        _motionInferenceInFlight ||
        _sensorBuffer.length < motionWindowSize) return;
    final now = _motionClock.elapsed;
    final last = _lastMotionInference;
    final priority = _policy.prioritizeMotion(
      gravityDeviation: (_calculateAccelerationMagnitude() - 9.81).abs(),
      accelerationChange: _accelerationChange,
      angularSpeed: sqrt(_gx * _gx + _gy * _gy + _gz * _gz),
    );
    final interval =
        priority ? const Duration(milliseconds: 500) : _policy.motionInterval;
    if (last != null && now - last < interval) return;
    _lastMotionInference = now;
    _runInference();
  }

  /// Wait for local microphone recorder to release before starting another isolate.
  Future<void> get audioIdle => _audioOperation;

  /// Stop monitoring
  void stopMonitoring() {
    _isMonitoring = false;
    _motionEnabled = false;
    _monitoringGeneration++;
    onMotionDetection = null;
    onNoiseDetection = null;

    _accelerometerSubscription?.cancel();
    _accelerometerSubscription = null;

    _gyroscopeSubscription?.cancel();
    _gyroscopeSubscription = null;

    _motionClock.stop();
    _lastMotionInference = null;

    _sensorBuffer.clear();

    // Stop audio listening
    _audioOperation =
        _audioOperation.then((_) => _audioService.stopListening());

    if (kDebugMode) print('ML monitoring stopped');
  }

  // =========================================================================
  // SENSOR BUFFERING
  // =========================================================================

  /// Add current sensor reading to buffer
  void _addSensorReading() {
    _sensorBuffer.add([_ax, _ay, _az, _gx, _gy, _gz]);

    // Amortized trim: only trim when buffer exceeds 2x window size
    // This avoids O(n) removeAt(0) on every single sensor reading
    if (_sensorBuffer.length > motionWindowSize * 2) {
      _sensorBuffer.removeRange(0, _sensorBuffer.length - motionWindowSize);
    }
  }

  /// Inject accelerometer data from external source (e.g. BLE wearable).
  /// Gyroscope values default to 0 since most wearables only send accelerometer.
  void injectExternalAccelerometer(double x, double y, double z) {
    if (!_isMonitoring || !_motionEnabled) return;
    _accelerationChange =
        sqrt(pow(x - _ax, 2) + pow(y - _ay, 2) + pow(z - _az, 2));
    _ax = x;
    _ay = y;
    _az = z;
    _addSensorReading();
    _maybeRunMotionInference();
  }

  // =========================================================================
  // INFERENCE
  // =========================================================================

  /// Run inference on buffered data
  void _runInference() {
    if (!_isMonitoring || !_isInitialized) return;

    if (_sensorBuffer.length >= motionWindowSize) {
      if (_tfliteReady && _motionInterpreter != null) {
        _runTFLiteMotionDetection();
      } else {
        _runPlaceholderMotionDetection();
      }
    }
  }

  /// Run real TFLite motion detection inference
  Future<void> _runTFLiteMotionDetection() async {
    final isolateInterpreter = _motionIsolateInterpreter;
    if (_motionInferenceInFlight || isolateInterpreter == null) return;
    _motionInferenceInFlight = true;
    final generation = _monitoringGeneration;
    try {
      // Take the most recent window from the buffer
      final start = _sensorBuffer.length - motionWindowSize;
      final input = Float32List(motionWindowSize * motionFeatures);
      for (var t = 0; t < motionWindowSize; t++) {
        for (var f = 0; f < motionFeatures; f++) {
          input[t * motionFeatures + f] = _sensorBuffer[start + t][f];
        }
      }

      // Output tensor: shape [1, 1] (sigmoid)
      final output = List.generate(1, (_) => List.filled(1, 0.0));

      // Run inference
      await isolateInterpreter.run(input.buffer, output);

      if (!_isMonitoring || generation != _monitoringGeneration) return;

      final score = output[0][0];
      final isAnomaly = score > 0.85;

      _emitMotion(isAnomaly, score);
    } catch (e) {
      if (kDebugMode) print('TFLite motion inference error: $e');
      if (_isMonitoring && generation == _monitoringGeneration) {
        _runPlaceholderMotionDetection();
      }
    } finally {
      _motionInferenceInFlight = false;
    }
  }

  /// Run TFLite noise detection on mel-spectrogram image from AudioService.
  /// Input shape: [1, 256, 256, 3] (MobileNetV2 expects RGB).
  Future<void> _runTFLiteNoiseDetection(
    ByteBuffer spectrogramData,
  ) async {
    final isolateInterpreter = _noiseIsolateInterpreter;
    if (!_isMonitoring ||
        isolateInterpreter == null ||
        _noiseInferenceInFlight) {
      return;
    }
    _noiseInferenceInFlight = true;
    final generation = _monitoringGeneration;

    try {
      final output = List.generate(1, (_) => List.filled(1, 0.0));
      // The Float32 byte buffer already matches the fixed model input shape.
      await isolateInterpreter.run(spectrogramData, output);

      if (!_isMonitoring || generation != _monitoringGeneration) return;

      final score = output[0][0];
      // Higher threshold to reduce false positives
      final isDistress = score > 0.90;

      if (isDistress) {
        // Cooldown check
        final now = DateTime.now();
        if (_lastNoiseAlertTime != null &&
            now.difference(_lastNoiseAlertTime!) < _noiseAlertCooldown) {
          return;
        }
        _lastNoiseAlertTime = now;
      }

      _emitNoise(isDistress, score);
    } catch (e) {
      if (kDebugMode) print('TFLite noise inference error: $e');
    } finally {
      _noiseInferenceInFlight = false;
    }
  }

  /// Placeholder motion detection using simple threshold-based heuristic
  /// Used as fallback when TFLite fails to load
  void _runPlaceholderMotionDetection() {
    final magnitude = _calculateAccelerationMagnitude();

    // Simple fall detection heuristic:
    // - Normal activity: magnitude ~9.8 m/s² (gravity)
    // - Potential fall: sudden increase >25 m/s² (severe impact) or <3 m/s² (freefall)
    final isAnomaly = magnitude > 25.0 || magnitude < 3.0;
    final confidence = isAnomaly ? 0.7 : 0.3;

    _emitMotion(isAnomaly, confidence);
  }

  void _emitMotion(bool isAnomaly, double confidence) {
    onMotionDetection?.call(isAnomaly, confidence);
    if (_results.hasListener)
      _results.add(DetectionResult(
          timestamp: DateTime.now(),
          type: DetectionType.motion,
          isAnomaly: isAnomaly,
          confidence: confidence));
  }

  void _emitNoise(bool isDistress, double confidence) {
    onNoiseDetection?.call(isDistress, confidence);
    if (_results.hasListener)
      _results.add(DetectionResult(
          timestamp: DateTime.now(),
          type: DetectionType.noise,
          isAnomaly: isDistress,
          confidence: confidence));
  }

  // =========================================================================
  // UTILITIES
  // =========================================================================

  /// Calculate current acceleration magnitude
  double _calculateAccelerationMagnitude() {
    return sqrt(_ax * _ax + _ay * _ay + _az * _az);
  }

  /// Get current sensor buffer for debugging
  List<List<double>> get sensorBuffer => List.unmodifiable(_sensorBuffer);

  /// Get buffer fill percentage
  double get bufferFillPercentage =>
      (_sensorBuffer.length / motionWindowSize).clamp(0.0, 1.0);

  List<double>? get latestSensorReading =>
      _sensorBuffer.isEmpty ? null : List.unmodifiable(_sensorBuffer.last);

  /// Current acceleration magnitude
  double get currentMagnitude => _calculateAccelerationMagnitude();

  /// Dispose of resources
  Future<void> dispose() async {
    final pending = _disposing;
    if (pending != null) return pending;
    final future = _dispose();
    _disposing = future;
    try {
      await future;
    } finally {
      _disposing = null;
    }
  }

  Future<void> _dispose() async {
    stopMonitoring();
    await _initializing;
    await _audioOperation;
    await _audioService.dispose();
    await _motionIsolateInterpreter?.close();
    await _noiseIsolateInterpreter?.close();
    _motionIsolateInterpreter = null;
    _noiseIsolateInterpreter = null;
    _motionInterpreter?.close();
    _noiseInterpreter?.close();
    _motionInterpreter = null;
    _noiseInterpreter = null;
    _tfliteReady = false;
    _isInitialized = false;
  }
}

/// Detection result model
class DetectionResult {
  final DateTime timestamp;
  final DetectionType type;
  final bool isAnomaly;
  final double confidence;
  final Map<String, dynamic>? metadata;

  DetectionResult({
    required this.timestamp,
    required this.type,
    required this.isAnomaly,
    required this.confidence,
    this.metadata,
  });

  @override
  String toString() {
    return 'DetectionResult(type: $type, isAnomaly: $isAnomaly, confidence: ${confidence.toStringAsFixed(2)})';
  }
}

/// Type of detection
enum DetectionType {
  motion,
  noise,
}
