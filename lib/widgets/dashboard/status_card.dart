import 'package:flutter/material.dart';

import 'package:safenetic_app/constants/app_colors.dart';
import 'package:safenetic_app/constants/app_constants.dart';
import 'package:safenetic_app/constants/app_text_styles.dart';

/// Glass-inspired status card with a static shield and glow.
class StatusCard extends StatelessWidget {
  const StatusCard(
      {super.key,
      required this.isMonitoring,
      this.monitoringLabel = 'Automatic detection enabled'});

  final bool isMonitoring;
  final String monitoringLabel;

  @override
  Widget build(BuildContext context) {
    final statusColor = isMonitoring ? AppColors.success : AppColors.warning;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 32),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.primary.withAlpha(40),
            AppColors.primaryDark.withAlpha(20),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppConstants.radiusXLarge),
        border: Border.all(
          color: AppColors.primary.withAlpha(50),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withAlpha(12),
            blurRadius: 18,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        children: [
          // Static shield with glow
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [AppColors.primary, AppColors.primaryDark],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withAlpha(80),
                  blurRadius: 20,
                  spreadRadius: 4,
                ),
              ],
            ),
            child:
                const Icon(Icons.shield_rounded, color: Colors.white, size: 34),
          ),
          const SizedBox(height: AppConstants.spacing16),
          Text(
            isMonitoring ? 'Protection active' : 'Monitoring inactive',
            style: AppTextStyles.h2.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: statusColor,
                  boxShadow: [
                    BoxShadow(
                      color: statusColor.withAlpha(100),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(
                isMonitoring ? monitoringLabel : 'Manual SOS remains available',
                style: AppTextStyles.bodyMedium
                    .copyWith(color: Colors.white.withAlpha(180)),
              )),
            ],
          ),
        ],
      ),
    );
  }
}
