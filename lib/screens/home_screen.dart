import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:location/location.dart' as loc;
import 'package:provider/provider.dart';
import 'package:safenetic_app/providers/settings_provider.dart';
import 'package:safenetic_app/services/database_service.dart';
import 'package:safenetic_app/services/ml_service.dart';
import 'package:safenetic_app/models/user_model.dart';
import 'package:safenetic_app/models/guardian_model.dart';
import 'package:safenetic_app/models/device_model.dart';
import 'package:safenetic_app/constants/app_routes.dart';
import 'package:safenetic_app/services/location_service.dart';
import 'package:safenetic_app/services/ble_service.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safenetic_app/models/monitoring_policy.dart';
import 'package:safenetic_app/services/background_service.dart';
import 'package:safenetic_app/constants/app_colors.dart';
import 'package:safenetic_app/constants/app_constants.dart';
import 'package:safenetic_app/constants/app_text_styles.dart';
import 'package:safenetic_app/widgets/dashboard/status_card.dart';
import 'package:safenetic_app/widgets/dashboard/sos_button.dart';

class _LocationViewState {
  const _LocationViewState(this.location, this.address);

  final loc.LocationData? location;
  final String address;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  User? user;
  late DatabaseService _dbService;

  // Local state for SOS logic (updated via streams)
  List<GuardianModel> _latestGuardians = [];
  double _sosDelay = 10.0;
  UserModel? _currentUserData;

  // Animations
  late AnimationController _staggerController;

  StreamSubscription? _userDataSubscription;
  StreamSubscription? _emergencySubscription;
  StreamSubscription? _backgroundStatusSubscription;
  final _background = BackgroundServiceManager();
  Future<void> _monitoringQueue = Future.value();
  bool _foreground = true;
  bool _backgroundActive = false;
  bool _changingOwner = false;
  bool _localMotion = false;
  bool _localNoise = false;
  bool _backgroundMotion = false;
  bool _backgroundNoise = false;
  Map<String, dynamic>? _pendingSignal;
  late Stream<List<GuardianModel>> _guardiansStream;
  late Stream<List<DeviceModel>> _devicesStream;
  bool _sosInProgress = false;
  bool _locationStarting = false;
  bool _locationActive = true;

  // Fall Detection
  final MLService _mlService = MLService();
  SettingsProvider? _settings;
  bool _isFallDetected = false;
  Timer? _fallAlertTimer;
  int _fallCountdown = 10;

  // BLE wearable
  StreamSubscription? _bleSubscription;

  // Live location
  loc.LocationData? _currentLocation;
  final ValueNotifier<_LocationViewState> _locationView =
      ValueNotifier(const _LocationViewState(null, 'Getting location...'));
  DateTime? _lastMapCameraUpdate;
  StreamSubscription<loc.LocationData>? _locationSubscription;
  GoogleMapController? _mapController;

  // Dark map style
  static const String _darkMapStyle = '''[
    {"elementType":"geometry","stylers":[{"color":"#242f3e"}]},
    {"elementType":"labels.text.stroke","stylers":[{"color":"#242f3e"}]},
    {"elementType":"labels.text.fill","stylers":[{"color":"#746855"}]},
    {"featureType":"administrative.locality","elementType":"labels.text.fill","stylers":[{"color":"#d59563"}]},
    {"featureType":"poi","elementType":"labels.text.fill","stylers":[{"color":"#d59563"}]},
    {"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#263c3f"}]},
    {"featureType":"poi.park","elementType":"labels.text.fill","stylers":[{"color":"#6b9a76"}]},
    {"featureType":"road","elementType":"geometry","stylers":[{"color":"#38414e"}]},
    {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#212a37"}]},
    {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#9ca5b3"}]},
    {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#746855"}]},
    {"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#1f2835"}]},
    {"featureType":"road.highway","elementType":"labels.text.fill","stylers":[{"color":"#f3d19c"}]},
    {"featureType":"transit","elementType":"geometry","stylers":[{"color":"#2f3948"}]},
    {"featureType":"transit.station","elementType":"labels.text.fill","stylers":[{"color":"#d59563"}]},
    {"featureType":"water","elementType":"geometry","stylers":[{"color":"#17263c"}]},
    {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#515c6d"}]},
    {"featureType":"water","elementType":"labels.text.stroke","stylers":[{"color":"#17263c"}]}
  ]''';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    user = FirebaseAuth.instance.currentUser;

    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );

    if (user == null) {
      return;
    }

    _dbService = DatabaseService(uid: user!.uid);
    _guardiansStream = _dbService.guardians;
    _devicesStream = _dbService.devices;

    _userDataSubscription = _dbService.userData.listen((userData) {
      if (mounted) {
        setState(() {
          _currentUserData = userData;
          _sosDelay = userData.sosDelay;
        });
      }
    });

    _settings = context.read<SettingsProvider>();
    _initFallDetection();
    _subscribeBleWearable();
    _startLocationUpdates();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _staggerController.forward();
    });
  }

  Future<void> _startLocationUpdates() async {
    if (_locationStarting ||
        _locationSubscription != null ||
        !_locationActive ||
        !mounted ||
        user == null) return;
    _locationStarting = true;
    try {
      final locationService = LocationService();
      final hasPermission = await locationService.checkLocationPermission();
      if (!hasPermission) {
        if (mounted) {
          _locationView.value =
              const _LocationViewState(null, 'Location denied');
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content:
                  Text('Location permission is required for emergency alerts.'),
              backgroundColor: AppColors.error,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      if (!mounted || !_locationActive) return;
      // Get initial location
      final initial = await locationService.getCurrentLocation();
      if (!mounted || !_locationActive) return;
      if (initial != null) {
        _publishLocation(initial, moveCamera: true);
      }

      // Listen for updates
      final location = loc.Location();
      await location.changeSettings(
        accuracy: loc.LocationAccuracy.high,
        interval: 15000,
        distanceFilter: 25,
      );
      if (!mounted || !_locationActive) return;
      _locationSubscription = location.onLocationChanged.listen((locData) {
        if (mounted && _locationActive) {
          _publishLocation(locData);
        }
      }, onError: (Object error) {
        debugPrint('Location stream error: $error');
      });
    } catch (e) {
      debugPrint('Location updates error: $e');
    } finally {
      _locationStarting = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _locationActive = true;
      _startLocationUpdates();
      _applyDetectionSettings();
      unawaited(_reviewPendingDetection());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _foreground = false;
      _locationActive = false;
      _applyDetectionSettings();
      _locationSubscription?.cancel();
      _locationSubscription = null;
    }
  }

  void _publishLocation(loc.LocationData location, {bool moveCamera = false}) {
    if (location.latitude == null || location.longitude == null) return;
    _currentLocation = location;
    _locationView.value = _LocationViewState(
      location,
      '${location.latitude?.toStringAsFixed(4)}, ${location.longitude?.toStringAsFixed(4)}',
    );

    final now = DateTime.now();
    final shouldMoveCamera = moveCamera ||
        _lastMapCameraUpdate == null ||
        now.difference(_lastMapCameraUpdate!) >= const Duration(seconds: 15);
    final latitude = location.latitude;
    final longitude = location.longitude;
    if (shouldMoveCamera &&
        _mapController != null &&
        latitude != null &&
        longitude != null) {
      _lastMapCameraUpdate = now;
      _mapController!.moveCamera(
        CameraUpdate.newLatLng(LatLng(latitude, longitude)),
      );
    }
  }

  void _subscribeBleWearable() {
    _bleSubscription = BleService.instance.sensorData.listen((data) {
      if (data['type'] == 'accelerometer') {
        final x = (data['x'] as num).toDouble();
        final y = (data['y'] as num).toDouble();
        final z = (data['z'] as num).toDouble();
        if (_backgroundActive) {
          _background.forwardWearable(x, y, z);
        } else {
          _mlService.injectExternalAccelerometer(x, y, z);
        }
      }
    });
  }

  Future<void> _initFallDetection() async {
    try {
      await _settings?.ready;
      if (!mounted) return;
      _emergencySubscription = _background.events.listen((event) {
        if (!mounted ||
            event == null ||
            event['owner'] != user?.uid ||
            _settings?.backgroundMonitoringEnabled != true) return;
        if (!_foreground) {
          // The service displays a local review notification while minimized.
          _pendingSignal = event;
          return;
        }
        _handleDetection(event);
      });
      _backgroundStatusSubscription = _background.status.listen((event) {
        if (!mounted || _changingOwner || event?['running'] != false) return;
        _backgroundActive = false;
        setState(() {});
        if (_foreground) _applyDetectionSettings();
      });
      _settings?.addListener(_applyDetectionSettings);
      _applyDetectionSettings();
      if (_foreground) unawaited(_reviewPendingDetection());
    } catch (error) {
      debugPrint('Detection init error: $error');
    }
  }

  void _handleDetection(Map<String, dynamic> event) {
    final confidence = (event['confidence'] as num?)?.toDouble();
    if (event['type'] == 'motion' && _settings?.fallDetectionEnabled == true) {
      _onFallDetected(confidence ?? 0.85);
    } else if (event['type'] == 'noise' &&
        _settings?.noiseDetectionEnabled == true) {
      _onDistressDetected(confidence ?? 0.90);
    }
  }

  Future<void> _reviewPendingDetection() async {
    if (!_foreground ||
        !mounted ||
        _settings?.backgroundMonitoringEnabled != true) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (!mounted ||
        !_foreground ||
        _settings?.backgroundMonitoringEnabled != true) return;
    final type = prefs.getString('background_pending_detection');
    final timestamp = prefs.getInt('background_pending_detection_time');
    final owner = prefs.getString('background_pending_detection_owner');
    final signal = _pendingSignal ??
        (type == null || timestamp == null
            ? null
            : <String, dynamic>{
                'type': type,
                'timestamp': timestamp,
                'owner': owner
              });
    _pendingSignal = null;
    await prefs.remove('background_pending_detection');
    await prefs.remove('background_pending_detection_time');
    await prefs.remove('background_pending_detection_owner');
    if (!mounted ||
        !_foreground ||
        signal == null ||
        signal['owner'] != user?.uid) return;
    final time = signal['timestamp'] as int?;
    if (time != null &&
        DateTime.now().millisecondsSinceEpoch - time >= 0 &&
        DateTime.now().millisecondsSinceEpoch - time < 120000) {
      _handleDetection(signal);
    }
  }

  void _applyDetectionSettings() {
    _monitoringQueue = _monitoringQueue
        .then((_) => _syncDetectionSettings())
        .catchError((Object error, StackTrace stack) {
      debugPrint('Monitoring handoff failed: $error');
      if (mounted) setState(() {});
    });
  }

  Future<void> _stopLocalMonitoring() async {
    if (_mlService.isMonitoring) _mlService.stopMonitoring();
    _localMotion = false;
    _localNoise = false;
    await _mlService.audioIdle;
  }

  Future<void> _syncDetectionSettings() async {
    final settings = _settings;
    if (!mounted || settings == null || user == null) return;
    final motion = settings.fallDetectionEnabled;
    final noise = settings.noiseDetectionEnabled;
    final wantsBackground =
        settings.backgroundMonitoringEnabled && (motion || noise);
    final policy = MonitoringPolicy(
        mode: settings.safetyMode,
        background: !_foreground,
        batterySaver: settings.backgroundBatterySaver);
    _changingOwner = true;
    try {
      if (_backgroundActive &&
          wantsBackground &&
          _backgroundMotion == motion &&
          _backgroundNoise == noise &&
          await _background.isRunning()) {
        await _stopLocalMonitoring();
        _background.updatePolicy(
            mode: policy.mode,
            batterySaver: policy.batterySaver,
            foreground: _foreground);
        return;
      }
      // A detector restart is only necessary when its ownership or enabled
      // modalities change. Profile switches update cadence in place.
      if (_backgroundActive || await _background.isRunning()) {
        if (!await _background.stopService(clearPending: !wantsBackground)) {
          // Do not open a second recorder while a worker is shutting down.
          await _stopLocalMonitoring();
          return;
        }
        _backgroundActive = false;
      }
      if (!mounted) return;
      if (wantsBackground && _foreground) {
        await _stopLocalMonitoring();
        await _mlService.dispose();
        if (!mounted || !_foreground) return;
        bool started = false;
        try {
          started = await _background.startService(
              motionEnabled: motion, noiseEnabled: noise, ownerId: user!.uid);
        } catch (error) {
          debugPrint('Background service start failed: $error');
        }
        if (!mounted) {
          await _background.stopService();
          return;
        }
        if (started) {
          _backgroundActive = true;
          _backgroundMotion = motion;
          _backgroundNoise = noise;
          _background.updatePolicy(
              mode: policy.mode,
              batterySaver: policy.batterySaver,
              foreground: _foreground);
          return;
        }
        if (!await _background.stopService()) return;
        await settings.setBackgroundMonitoringEnabled(false);
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Background detection could not start. Check microphone and notification permissions.')));
      }
      if (!mounted || !_foreground || (!motion && !noise)) {
        await _stopLocalMonitoring();
        return;
      }
      if (_mlService.isMonitoring &&
          _localMotion == motion &&
          _localNoise == noise) {
        _mlService.updatePolicy(policy);
        return;
      }
      await _stopLocalMonitoring();
      await _mlService.initialize();
      if (!mounted || !_foreground) return;
      _mlService.startMonitoring(
          policy: policy,
          motionEnabled: motion,
          noiseEnabled: noise,
          onMotion: (anomaly, confidence) {
            if (anomaly && mounted && _foreground) _onFallDetected(confidence);
          },
          onNoise: (distress, confidence) {
            if (distress && mounted && _foreground)
              _onDistressDetected(confidence);
          });
      await _mlService.audioIdle;
      if (!mounted) return;
      _localMotion = motion;
      _localNoise = noise;
    } finally {
      _changingOwner = false;
      if (mounted) setState(() {});
    }
  }

  void _onFallDetected(double confidence) {
    if (_isFallDetected || _sosInProgress) return;
    setState(() {
      _isFallDetected = true;
      _fallCountdown = _sosDelay.toInt();
    });
    final mode = _settings?.safetyMode ?? SafetyMode.balanced;
    _showFallDetectedDialog(
        alertType: mode == SafetyMode.driving || mode == SafetyMode.travelling
            ? 'motion'
            : 'fall');
  }

  void _onDistressDetected(double confidence) {
    if (_isFallDetected || _sosInProgress) return;
    setState(() {
      _isFallDetected = true;
      _fallCountdown = _sosDelay.toInt();
    });
    _showFallDetectedDialog(alertType: 'distress');
  }

  void _showFallDetectedDialog({String alertType = 'fall'}) {
    final mode = _settings?.safetyMode ?? SafetyMode.balanced;
    final title = switch (alertType) {
      'fall' => mode == SafetyMode.hiking
          ? 'Possible hiking fall'
          : 'Possible fall detected',
      'motion' => mode == SafetyMode.driving
          ? 'Unusual driving motion'
          : 'Unusual travel motion',
      _ => 'Distress sound detected',
    };
    final description = switch (alertType) {
      'fall' =>
        'Motion suggests a possible fall. Emergency alert will be sent unless cancelled.',
      'motion' =>
        'Unexpected motion was detected. This is not a confirmed collision. Emergency alert will be sent unless cancelled.',
      _ =>
        'A distress sound was detected. Emergency alert will be sent unless cancelled.',
    };
    var countdownStarted = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!countdownStarted) {
            countdownStarted = true;
            _fallAlertTimer?.cancel();
            final initialSeconds = _fallCountdown;
            _fallAlertTimer =
                Timer.periodic(const Duration(seconds: 1), (timer) {
              if (!mounted || !dialogContext.mounted) {
                timer.cancel();
                return;
              }
              final remaining = initialSeconds - timer.tick;
              if (remaining <= 0) {
                timer.cancel();
                Navigator.of(dialogContext).pop();
                _triggerAutoSOS(alertType: alertType);
              } else {
                setDialogState(() => _fallCountdown = remaining);
              }
            });
          }

          return PopScope(
            canPop: false,
            child: AlertDialog(
              backgroundColor: const Color(0xFF2C2C2C),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
              title: Row(
                children: [
                  const Icon(Icons.warning_rounded,
                      color: Colors.redAccent, size: 32),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(title,
                          style: const TextStyle(color: Colors.white))),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(description, style: const TextStyle(color: Colors.grey)),
                  const SizedBox(height: 24),
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 100,
                        height: 100,
                        child: CircularProgressIndicator(
                          value: _sosDelay > 0
                              ? (_fallCountdown / _sosDelay).clamp(0.0, 1.0)
                              : 0.0,
                          strokeWidth: 8,
                          backgroundColor: Colors.grey[800],
                          valueColor: const AlwaysStoppedAnimation<Color>(
                              Colors.redAccent),
                        ),
                      ),
                      Text('$_fallCountdown',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 36,
                              fontWeight: FontWeight.bold)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text('Tap "I\'m OK" to cancel',
                      style: TextStyle(color: Colors.grey, fontSize: 12)),
                ],
              ),
              actions: [
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      _cancelFallAlert();
                      Navigator.of(dialogContext).pop();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.greenAccent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('I\'m OK - Cancel Alert',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _cancelFallAlert() {
    _fallAlertTimer?.cancel();
    _fallAlertTimer = null;
    setState(() {
      _isFallDetected = false;
      _fallCountdown = _sosDelay.toInt();
    });
  }

  void _triggerAutoSOS({String alertType = 'fall'}) {
    _fallAlertTimer?.cancel();
    setState(() => _isFallDetected = false);
    _startSosSequence(alertType: alertType);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings?.removeListener(_applyDetectionSettings);
    _staggerController.dispose();
    _fallAlertTimer?.cancel();
    _mlService.dispose();
    _userDataSubscription?.cancel();
    _emergencySubscription?.cancel();
    _backgroundStatusSubscription?.cancel();
    unawaited(_background.stopService());
    _bleSubscription?.cancel();
    _locationSubscription?.cancel();
    _locationView.dispose();
    super.dispose();
  }

  Future<void> _openSettings() async {
    if (user == null) return;
    context.push(AppRoutes.settings);
  }

  Future<void> _openProfile() async {
    if (user == null || _currentUserData == null) return;
    final result =
        await context.push<Map<String, dynamic>>(AppRoutes.profile, extra: {
      'name': _currentUserData!.name,
      'phone': _currentUserData!.phone,
    });

    if (result != null) {
      await _dbService.updateUserData(_currentUserData!.copyWith(
        name: result['name'],
        phone: result['phone'],
      ));
    }
  }

  Future<void> _shareLocationViaWhatsApp() async {
    double lat;
    double lng;

    if (_currentLocation?.latitude != null &&
        _currentLocation?.longitude != null) {
      lat = _currentLocation!.latitude!;
      lng = _currentLocation!.longitude!;
    } else {
      // Fallback: try quick fetch
      final locationService = LocationService();
      final loc = await locationService.getCurrentLocation();
      if (loc?.latitude == null || loc?.longitude == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location unavailable')),
        );
        return;
      }
      lat = loc!.latitude!;
      lng = loc.longitude!;
    }

    final mapsLink = 'https://maps.google.com/?q=$lat,$lng';
    final message =
        Uri.encodeComponent('My live location via SafeNetic:\n$mapsLink');

    if (_latestGuardians.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No guardians to share with')),
      );
      return;
    }

    // Show guardian picker
    if (!mounted) return;
    final guardian = await showModalBottomSheet<GuardianModel>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _glassBottomSheet(
        title: 'Share Location With',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: _latestGuardians
              .map((g) => _glassListTile(
                    leading: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF25D366).withAlpha(25),
                        border: Border.all(
                            color: const Color(0xFF25D366).withAlpha(60)),
                      ),
                      child: Center(
                        child: Text(
                            g.name.isEmpty ? '?' : g.name[0].toUpperCase(),
                            style: const TextStyle(
                                color: Color(0xFF25D366),
                                fontWeight: FontWeight.w700,
                                fontSize: 16)),
                      ),
                    ),
                    title: g.name,
                    subtitle: g.phone,
                    trailing: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF25D366).withAlpha(20),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.send,
                          color: Color(0xFF25D366), size: 18),
                    ),
                    onTap: () => Navigator.pop(ctx, g),
                  ))
              .toList(),
        ),
      ),
    );

    if (guardian == null || !mounted) return;

    // Clean phone number (remove non-digits except +)
    String phone = guardian.phone.replaceAll(RegExp(r'[^\d+]'), '');

    // First, if it starts with '00', treat it as '+'
    if (phone.startsWith('00')) {
      phone = '+${phone.substring(2)}';
    }

    // If no country code, assume Pakistan (+92)
    if (!phone.startsWith('+')) {
      if (phone.startsWith('0')) {
        phone = '+92${phone.substring(1)}';
      } else if (phone.startsWith('92') && phone.length == 12) {
        phone = '+$phone';
      } else {
        phone = '+92$phone';
      }
    }

    // Send location via SMS (silent text)
    // Remove '+' for SMS format
    phone = phone.replaceAll('+', '');

    final smsUrl = Uri.parse('sms:$phone?body=$message');
    if (await canLaunchUrl(smsUrl)) {
      await launchUrl(smsUrl, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open SMS app')),
        );
      }
    }
  }

  Future<void> _startSosSequence({String alertType = 'manual'}) async {
    if (!mounted || _sosInProgress) return;
    _sosInProgress = true;

    final guardianMaps = _latestGuardians.map((g) => g.toMap()).toList();

    try {
      await context.push(AppRoutes.alertSent, extra: {
        'sosDelaySeconds': alertType == 'manual' ? _sosDelay : 0.0,
        'guardians': guardianMaps,
        'alertType': alertType,
        'userName': _currentUserData?.name ?? 'User',
        'locationData': _currentLocation,
      });
    } finally {
      _sosInProgress = false;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // STAGGERED ANIMATION HELPER
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _staggered(int index, Widget child) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final start = (index * 0.07).clamp(0.0, 0.65);
    final end = (start + 0.35).clamp(0.0, 1.0);
    final slide = _staggerController
        .drive(
            CurveTween(curve: Interval(start, end, curve: Curves.easeOutCubic)))
        .drive(Tween<Offset>(begin: const Offset(0, 0.12), end: Offset.zero));
    final fade = _staggerController
        .drive(CurveTween(curve: Interval(start, end, curve: Curves.easeOut)));
    return SlideTransition(
        position: slide, child: FadeTransition(opacity: fade, child: child));
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // GLASSMORPHISM COMPONENTS
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _glassCard({required Widget child, Color? accentColor}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withAlpha(15),
            Colors.white.withAlpha(8),
          ],
        ),
        borderRadius: BorderRadius.circular(AppConstants.radiusLarge),
        border: Border.all(
          color: (accentColor ?? Colors.white).withAlpha(20),
          width: 1,
        ),
      ),
      child: child,
    );
  }

  Widget _glowingIcon(IconData ic, {Color? color}) {
    final c = color ?? AppColors.primary;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: c.withAlpha(25),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withAlpha(40)),
        boxShadow: [
          BoxShadow(color: c.withAlpha(20), blurRadius: 12, spreadRadius: 1),
        ],
      ),
      child: Icon(ic, color: c, size: 18),
    );
  }

  Widget _sectionLabel(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 10, left: 4),
        child: Text(t.toUpperCase(),
            style: AppTextStyles.overline.copyWith(
              color: AppColors.textHint,
              letterSpacing: 2.0,
              fontSize: 11,
            )),
      );

  Widget _glassPill({
    required String label,
    IconData? icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: color.withAlpha(20),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withAlpha(50)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, color: color, size: 14),
                const SizedBox(width: 6),
              ],
              Text(label,
                  style: AppTextStyles.buttonSmall
                      .copyWith(color: color, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _glassIconButton({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppConstants.radiusSmall),
        onTap: () {
          HapticFeedback.lightImpact();
          onPressed();
        },
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Colors.white.withAlpha(10),
            borderRadius: BorderRadius.circular(AppConstants.radiusSmall),
            border: Border.all(color: Colors.white.withAlpha(15)),
          ),
          child: Icon(icon, color: AppColors.textPrimary, size: 20),
        ),
      ),
    );
  }

  Widget _glassBottomSheet({required String title, required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.surfaceLight,
            AppColors.surface,
          ],
        ),
        borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppConstants.radiusXLarge)),
        border: Border.all(color: Colors.white.withAlpha(15)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(30),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(title, style: AppTextStyles.h3),
            const SizedBox(height: 16),
            child,
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _glassListTile({
    required Widget leading,
    required String title,
    required String subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(8),
              borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
              border: Border.all(color: Colors.white.withAlpha(10)),
            ),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: AppTextStyles.bodyLarge),
                      Text(subtitle, style: AppTextStyles.bodySmall),
                    ],
                  ),
                ),
                if (trailing != null) trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    if (user == null) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body:
            Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.background,
        extendBodyBehindAppBar: true,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: ClipRRect(
            child: SizedBox(
              child: AppBar(
                backgroundColor: AppColors.background,
                elevation: 0,
                leading: Padding(
                  padding: const EdgeInsets.all(4),
                  child: _glassIconButton(
                    icon: Icons.person_rounded,
                    onPressed: _openProfile,
                  ),
                ),
                centerTitle: true,
                title: const Text('SafeNetic', style: AppTextStyles.h2),
                actions: [
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: _glassIconButton(
                      icon: Icons.settings_outlined,
                      onPressed: _openSettings,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                  height:
                      kToolbarHeight + MediaQuery.of(context).padding.top + 16),

              // Status Card
              _staggered(
                  0,
                  RepaintBoundary(
                    child: StatusCard(
                      isMonitoring: _backgroundActive ||
                          (_mlService.isMonitoring &&
                              (_localMotion || _mlService.isNoiseMonitoring)),
                      monitoringLabel:
                          '${_settings?.safetyMode.label ?? "Balanced"} · ${_backgroundActive ? "Background detection" : "While app is open"}',
                    ),
                  )),
              const SizedBox(height: 32),

              // SOS Button
              _staggered(
                  1,
                  RepaintBoundary(
                    child: Center(
                      child: SosButton(
                        onTap: _startSosSequence,
                      ),
                    ),
                  )),
              _staggered(
                  2,
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Press for immediate emergency alert',
                        style: AppTextStyles.bodySmall,
                      ),
                    ),
                  )),
              const SizedBox(height: 32),

              // Guardians Section
              _staggered(3, _sectionLabel('Guardians')),
              _staggered(4, _buildGuardiansSection()),
              const SizedBox(height: 28),

              // Live Location
              _staggered(5, _sectionLabel('Live Location')),
              _staggered(6, _buildLiveLocationSection()),
              const SizedBox(height: 28),

              // Connected Devices
              _staggered(7, _sectionLabel('Connected Devices')),
              _staggered(8, _buildDevicesSection()),
              const SizedBox(height: 20),

              // Bottom Tip
              _staggered(9, _buildBottomTip()),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // GUARDIANS SECTION
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildGuardiansSection() {
    return StreamBuilder<List<GuardianModel>>(
      stream: _guardiansStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text("Error loading guardians",
              style: TextStyle(color: Colors.red));
        }

        if (snapshot.hasData) _latestGuardians = snapshot.data!;
        final guardians = snapshot.data ?? [];

        return _glassCard(
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      _glowingIcon(Icons.shield_rounded),
                      const SizedBox(width: 12),
                      const Text("Trusted Contacts", style: AppTextStyles.h3),
                    ],
                  ),
                  _glassPill(
                    label: 'Add',
                    icon: Icons.add_rounded,
                    color: AppColors.primary,
                    onTap: () => _showGuardianDialog(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (guardians.isEmpty)
                _emptyState(
                  icon: Icons.people_outline_rounded,
                  title: 'No trusted contacts configured',
                  subtitle:
                      'Add people who should be notified during an emergency.',
                )
              else
                ...guardians.map((g) => _buildGuardianTile(g)),
            ],
          ),
        );
      },
    );
  }

  Widget _emptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Icon(icon, size: 36, color: AppColors.textHint.withAlpha(80)),
          const SizedBox(height: 10),
          Text(title, style: AppTextStyles.bodyMedium),
          const SizedBox(height: 4),
          Text(subtitle,
              textAlign: TextAlign.center,
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }

  Widget _buildGuardianTile(GuardianModel guardian) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
          onTap: () => _showGuardianDialog(existing: guardian),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(6),
              borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
              border: Border.all(color: Colors.white.withAlpha(8)),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.primary.withAlpha(20),
                    border: Border.all(
                        color: AppColors.primary.withAlpha(40), width: 1.5),
                  ),
                  child: Center(
                    child: Text(
                      guardian.name.isNotEmpty
                          ? guardian.name[0].toUpperCase()
                          : '?',
                      style: AppTextStyles.bodyLarge.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(guardian.name, style: AppTextStyles.bodyLarge),
                      Text('${guardian.relationship} • ${guardian.phone}',
                          style: AppTextStyles.bodySmall),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    _dbService.deleteGuardian(guardian.id);
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppColors.error.withAlpha(15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.close_rounded,
                        color: AppColors.error, size: 14),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // LIVE LOCATION SECTION
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildLiveLocationSection() {
    return ValueListenableBuilder<_LocationViewState>(
      valueListenable: _locationView,
      builder: (context, locationView, child) {
        final lat = locationView.location?.latitude;
        final lng = locationView.location?.longitude;
        return _glassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _glowingIcon(Icons.location_on_rounded,
                      color: AppColors.info),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(locationView.address,
                            style: AppTextStyles.bodyMedium
                                .copyWith(color: AppColors.textPrimary)),
                        Text(
                            lat != null && lng != null
                                ? 'Live location'
                                : 'Waiting for location',
                            style: AppTextStyles.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (lat != null && lng != null)
                RepaintBoundary(
                  child: ClipRRect(
                    borderRadius:
                        BorderRadius.circular(AppConstants.radiusMedium),
                    child: Container(
                      height: 150,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white.withAlpha(10)),
                        borderRadius:
                            BorderRadius.circular(AppConstants.radiusMedium),
                      ),
                      child: GoogleMap(
                        initialCameraPosition: CameraPosition(
                          target: LatLng(lat, lng),
                          zoom: 15,
                        ),
                        style: _darkMapStyle,
                        onMapCreated: (controller) {
                          _mapController = controller;
                        },
                        markers: {
                          Marker(
                            markerId: const MarkerId('me'),
                            position: LatLng(lat, lng),
                            icon: BitmapDescriptor.defaultMarkerWithHue(
                                BitmapDescriptor.hueAzure),
                          ),
                        },
                        myLocationEnabled: false,
                        zoomControlsEnabled: false,
                        mapToolbarEnabled: false,
                        compassEnabled: false,
                        scrollGesturesEnabled: false,
                        rotateGesturesEnabled: false,
                        tiltGesturesEnabled: false,
                        zoomGesturesEnabled: false,
                        liteModeEnabled: true,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _glassPill(
                    label: 'Refresh',
                    icon: Icons.refresh_rounded,
                    color: AppColors.success,
                    onTap: () async {
                      final locationService = LocationService();
                      final loc = await locationService.getCurrentLocation();
                      if (loc != null && mounted) {
                        _publishLocation(loc, moveCamera: true);
                      }
                    },
                  ),
                  const SizedBox(width: 12),
                  _glassPill(
                    label: 'Share via WhatsApp',
                    icon: Icons.share_rounded,
                    color: const Color(0xFF25D366),
                    onTap: _shareLocationViaWhatsApp,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // CONNECTED DEVICES SECTION
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildDevicesSection() {
    return StreamBuilder<List<DeviceModel>>(
      stream: _devicesStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const SizedBox();
        final devices = snapshot.data ?? [];

        return _glassCard(
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      _glowingIcon(Icons.watch_rounded, color: AppColors.info),
                      const SizedBox(width: 12),
                      const Text("Devices", style: AppTextStyles.h3),
                    ],
                  ),
                  _glassPill(
                    label: 'Pair',
                    icon: Icons.bluetooth_searching_rounded,
                    color: AppColors.info,
                    onTap: _openBleScanSheet,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (devices.isEmpty)
                _emptyState(
                  icon: Icons.bluetooth_disabled_rounded,
                  title: 'No wearable devices connected',
                  subtitle: 'Pair a smartwatch for enhanced fall detection.',
                )
              else
                ...devices.map((d) => _buildDeviceTile(d)),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openBleScanSheet() async {
    final ble = BleService.instance;
    await ble.startScan(force: true);
    if (!mounted) {
      await ble.stopScan();
      return;
    }
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: SizedBox(
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              decoration: BoxDecoration(
                color: const Color(0xFF202A3A),
                border: Border.all(color: Colors.white.withAlpha(35)),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: StreamBuilder<List<ScanResult>>(
                stream: ble.scanResults,
                builder: (context, snapshot) {
                  final devices = snapshot.data ?? [];
                  return Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      const Expanded(
                          child: Text('Nearby Bluetooth devices',
                              style: AppTextStyles.h3)),
                      IconButton(
                          onPressed: () {
                            ble.stopScan();
                            Navigator.pop(sheetContext);
                          },
                          icon: const Icon(Icons.close)),
                    ]),
                    if (devices.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(30),
                          child: CircularProgressIndicator())
                    else
                      ...devices.map((result) => ListTile(
                            leading:
                                const Icon(Icons.watch, color: AppColors.info),
                            title: Text(result.device.platformName),
                            subtitle: Text('Signal ${result.rssi} dBm'),
                            trailing: TextButton(
                              onPressed: () async {
                                await ble.stopScan();
                                final connected =
                                    await ble.connect(result.device);
                                if (connected) {
                                  final remoteId = result.device.remoteId.str;
                                  final saved = await _dbService.devices.first;
                                  if (!saved.any((device) =>
                                      device.macAddress == remoteId)) {
                                    await _dbService.addDevice(DeviceModel(
                                        id: '',
                                        name: result.device.platformName,
                                        type: 'Smart Watch',
                                        macAddress: remoteId,
                                        isConnected: true));
                                  }
                                }
                                if (sheetContext.mounted)
                                  Navigator.pop(sheetContext);
                                if (mounted)
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text(connected
                                              ? 'Paired with ${result.device.platformName}'
                                              : 'Could not pair with device')));
                              },
                              child: const Text('Pair'),
                            ),
                          )),
                  ]);
                },
              ),
            ),
          ),
        ),
      );
    } finally {
      await ble.stopScan();
    }
  }

  Widget _buildDeviceTile(DeviceModel device) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white.withAlpha(6),
          borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
          border: Border.all(color: Colors.white.withAlpha(8)),
        ),
        child: Row(
          children: [
            _glowingIcon(Icons.bluetooth_connected_rounded,
                color: AppColors.info),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(device.name, style: AppTextStyles.bodyLarge),
                  Row(
                    children: [
                      Text(device.type, style: AppTextStyles.bodySmall),
                      const SizedBox(width: 8),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.success.withAlpha(80),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text("Connected",
                          style: AppTextStyles.bodySmall
                              .copyWith(color: AppColors.success)),
                    ],
                  ),
                ],
              ),
            ),
            InkWell(
              onTap: () {
                HapticFeedback.lightImpact();
                _dbService.deleteDevice(device.id);
              },
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.error.withAlpha(15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.close_rounded,
                    color: AppColors.error, size: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // BOTTOM TIP
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildBottomTip() {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppConstants.spacing16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.success.withAlpha(12),
        borderRadius: BorderRadius.circular(AppConstants.radiusMedium),
        border: Border.all(color: AppColors.success.withAlpha(30)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppColors.success.withAlpha(20),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.check_circle_rounded,
                color: AppColors.success.withAlpha(200), size: 18),
          ),
          const SizedBox(width: AppConstants.spacing12),
          Expanded(
            child: Text(
              'Keep your phone charged and GPS enabled for the most accurate protection.',
              style: AppTextStyles.bodySmall
                  .copyWith(color: AppColors.success, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // DIALOGS (preserved, styled)
  // ═══════════════════════════════════════════════════════════════════════════

  void _showGuardianDialog({GuardianModel? existing}) {
    final nameController = TextEditingController(text: existing?.name ?? "");
    final phoneController = TextEditingController(text: existing?.phone ?? "");
    final relationController =
        TextEditingController(text: existing?.relationship ?? "");

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(existing == null ? "Add Guardian" : "Edit Guardian"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildDialogTextField(
                    controller: nameController,
                    label: "Name",
                    icon: Icons.person),
                const SizedBox(height: 15),
                _buildDialogTextField(
                    controller: phoneController,
                    label: "Phone",
                    icon: Icons.phone,
                    keyboardType: TextInputType.phone),
                const SizedBox(height: 15),
                _buildDialogTextField(
                    controller: relationController,
                    label: "Relationship",
                    icon: Icons.favorite),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
            TextButton(
              onPressed: () async {
                if (nameController.text.isNotEmpty && user != null) {
                  final newGuardian = GuardianModel(
                    id: existing?.id ?? '',
                    name: nameController.text,
                    phone: phoneController.text,
                    relationship: relationController.text.isEmpty
                        ? "Contact"
                        : relationController.text,
                  );
                  await _dbService.addGuardian(newGuardian);
                  if (context.mounted) context.pop();
                }
              },
              child: Text(existing == null ? "Add" : "Save"),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDialogTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
      ),
    );
  }
}
