import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Full-screen emergency alert that mimics earthquake/tornado warning UI.
///
/// Shows over everything (even lock screen) with a red gradient, alarm icon,
/// and continuous vibration until the user acknowledges.
class SosIncomingAlertScreen extends StatefulWidget {
  final String userName;
  final String alertType;
  final String? sosId;
  final String? userId;
  final String? latitude;
  final String? longitude;

  const SosIncomingAlertScreen({
    super.key,
    required this.userName,
    required this.alertType,
    this.sosId,
    this.userId,
    this.latitude,
    this.longitude,
  });

  @override
  State<SosIncomingAlertScreen> createState() => _SosIncomingAlertScreenState();
}

class _SosIncomingAlertScreenState extends State<SosIncomingAlertScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _slideController;
  Timer? _vibrationTimer;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    // Slide-up entrance
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..forward();

    // Start continuous vibration pattern using HapticFeedback
    _startVibration();
  }

  void _startVibration() {
    // Trigger heavy haptic feedback repeatedly to simulate alarm vibration
    if (_vibrationTimer != null) return;
    HapticFeedback.heavyImpact();
    _vibrationTimer = Timer.periodic(const Duration(milliseconds: 800), (_) {
      HapticFeedback.heavyImpact();
    });
  }

  void _stopVibration() {
    _vibrationTimer?.cancel();
    _vibrationTimer = null;
  }

  @override
  void dispose() {
    _stopVibration();
    WidgetsBinding.instance.removeObserver(this);
    _slideController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startVibration();
    } else if (state != AppLifecycleState.inactive) {
      _stopVibration();
    }
  }

  String get _alertTitle {
    switch (widget.alertType) {
      case 'fall':
        return '⚠️ FALL DETECTED';
      case 'noise':
      case 'distress':
        return '🔊 DISTRESS NOISE';
      case 'motion':
        return '📳 MOTION ANOMALY';
      default:
        return '🆘 EMERGENCY SOS';
    }
  }

  String get _alertDescription {
    switch (widget.alertType) {
      case 'fall':
        return '${widget.userName} may have fallen and needs help.';
      case 'noise':
      case 'distress':
        return 'Distress sounds detected from ${widget.userName}.';
      case 'motion':
        return 'Unusual motion pattern detected from ${widget.userName}.';
      default:
        return '${widget.userName} has triggered an emergency SOS alert.';
    }
  }

  IconData get _alertIcon {
    switch (widget.alertType) {
      case 'fall':
        return Icons.personal_injury_rounded;
      case 'noise':
      case 'distress':
        return Icons.record_voice_over_rounded;
      case 'motion':
        return Icons.directions_run_rounded;
      default:
        return Icons.warning_amber_rounded;
    }
  }

  void _dismiss() {
    _stopVibration();
    Navigator.of(context).pop();
  }

  Future<void> _openMap() async {
    _stopVibration();

    if (widget.latitude != null && widget.longitude != null) {
      final url = Uri.parse(
          'https://www.google.com/maps/search/?api=1&query=${widget.latitude},${widget.longitude}');
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      }
    }

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          body: Container(
            width: double.infinity,
            height: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFB71C1C), Color(0xFF1A0000)],
              ),
            ),
            child: SafeArea(
              child: SlideTransition(
                position: MediaQuery.disableAnimationsOf(context)
                    ? const AlwaysStoppedAnimation(Offset.zero)
                    : _slideController
                        .drive(CurveTween(curve: Curves.easeOutCubic))
                        .drive(Tween<Offset>(
                            begin: const Offset(0, 0.3), end: Offset.zero)),
                child: FadeTransition(
                  opacity: MediaQuery.disableAnimationsOf(context)
                      ? const AlwaysStoppedAnimation(1.0)
                      : _slideController,
                  child: LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(minHeight: constraints.maxHeight),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const SizedBox(height: 16),

                            // Emergency header bar
                            _emergencyHeaderBar(),

                            const SizedBox(height: 24),

                            // Alarm icon
                            _alarmIcon(),

                            const SizedBox(height: 32),

                            // Alert title
                            Text(
                              _alertTitle,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2.0,
                              ),
                              textAlign: TextAlign.center,
                            ),

                            const SizedBox(height: 16),

                            // Alert description
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 40),
                              child: Text(
                                _alertDescription,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(220),
                                  fontSize: 17,
                                  fontWeight: FontWeight.w400,
                                  height: 1.5,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),

                            const SizedBox(height: 12),

                            // Timestamp
                            Text(
                              _formattedTime(),
                              style: TextStyle(
                                color: Colors.white.withAlpha(150),
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),

                            const SizedBox(height: 30),

                            // Action buttons
                            _actionButtons(),

                            const SizedBox(height: 40),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emergencyHeaderBar() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(25),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withAlpha(40)),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.cell_tower_rounded, color: Colors.white, size: 18),
          SizedBox(width: 8),
          Text(
            'EMERGENCY ALERT',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 3.0,
            ),
          ),
          SizedBox(width: 8),
          Icon(Icons.cell_tower_rounded, color: Colors.white, size: 18),
        ],
      ),
    );
  }

  Widget _alarmIcon() {
    return Container(
      width: 120,
      height: 120,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withAlpha(30),
        border: Border.all(color: Colors.white.withAlpha(80), width: 3),
        boxShadow: [
          BoxShadow(
              color: Colors.red.withAlpha(100), blurRadius: 24, spreadRadius: 6)
        ],
      ),
      child: Icon(_alertIcon, color: Colors.white, size: 56),
    );
  }

  Widget _actionButtons() {
    final hasLocation = widget.latitude != null &&
        widget.latitude!.isNotEmpty &&
        widget.longitude != null &&
        widget.longitude!.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          // View Location button (if available)
          if (hasLocation) ...[
            SizedBox(
              width: double.infinity,
              height: 56,
              child: ElevatedButton.icon(
                onPressed: _openMap,
                icon: const Icon(Icons.location_on_rounded, size: 22),
                label: const Text(
                  'VIEW LOCATION',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFFB71C1C),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  elevation: 8,
                  shadowColor: Colors.black54,
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Dismiss button
          SizedBox(
            width: double.infinity,
            height: 56,
            child: OutlinedButton(
              onPressed: _dismiss,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(
                  color: Colors.white.withAlpha(100),
                  width: 2,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: const Text(
                'ACKNOWLEDGE',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formattedTime() {
    final now = DateTime.now();
    final hour = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final amPm = now.hour >= 12 ? 'PM' : 'AM';
    final minute = now.minute.toString().padLeft(2, '0');
    return '$hour:$minute $amPm';
  }
}
