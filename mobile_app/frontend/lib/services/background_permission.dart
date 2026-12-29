import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vehnway/core/constants/app_gradients.dart';

/// "Run in the background": stops Android pausing a trip to save battery.
class BackgroundPermission {
  BackgroundPermission._();

  /// Opens Android's prompt, or its settings list in the store build.
  static Future<PermissionStatus> request() async {
    if (appFlavor == 'prod') {
      // Play limits the one-tap prompt's permission, so the store
      // build opens the battery settings list.
      await FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();
    } else {
      // Android's own "Allow vehnWay to always run in the
      // background?" popup: one tap, nothing to find in a list.
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
    return Permission.ignoreBatteryOptimizations.status;
  }

  /// Before a drive: asks when it isn't allowed yet. The drive can still
  /// start without it, so nothing here ever stops one.
  static Future<void> askBeforeDrive(BuildContext context) async {
    if (!Platform.isAndroid) return;
    try {
      if (await Permission.ignoreBatteryOptimizations.isGranted ||
          !context.mounted) {
        return;
      }
      final allow = await showDialog<bool>(
        context: context,
        builder: (_) => const BackgroundPermissionDialog(),
      );
      if (allow == true) await request();
    } catch (_) {
      // Can't tell or can't ask on this phone: start the drive.
    }
  }
}

class BackgroundPermissionDialog extends StatelessWidget {
  const BackgroundPermissionDialog({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: AppColors.background,
    surfaceTintColor: Colors.transparent,
    title: Text(
      'Keep recording in the background',
      style: TextStyle(color: AppColors.text),
    ),
    content: Text(
      'Allow vehnWay to run in the background, so your phone doesn\'t stop '
      'the trip when the screen is off or you open another app.',
      style: TextStyle(color: AppColors.ink.withValues(alpha: 0.7)),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text(
          'Not now',
          style: TextStyle(color: AppColors.lightTeal),
        ),
      ),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
        ),
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Allow'),
      ),
    ],
  );
}
