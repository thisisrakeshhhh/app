import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

/// Status of a single device GPS fetch attempt.
enum DeviceLocationStatus {
  ok,
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  unavailable,
}

class DeviceLocationResult {
  final DeviceLocationStatus status;
  final Position? position;
  final String? message;

  const DeviceLocationResult({
    required this.status,
    this.position,
    this.message,
  });

  bool get isOk => status == DeviceLocationStatus.ok && position != null;
}

/// Centralized GPS permission & fetch helper.
/// - If GPS/Location is ON and permission is granted, never asks the user anything.
/// - If GPS/Location is OFF or permission is denied, prompts at most ONCE per session.
/// - Uses lastKnownPosition fast-path + realistic 10s medium-accuracy timeout for Android 10 devices.
class DeviceLocationHelper {
  static bool _permissionRequestedThisSession = false;
  static bool _servicePromptedThisSession = false;

  /// Reset one-time session prompt flags (used in tests only).
  @visibleForTesting
  static void resetSessionPromptsForTesting() {
    _permissionRequestedThisSession = false;
    _servicePromptedThisSession = false;
  }

  /// Checks GPS once per session for field roles:
  /// - If Location Services is ON and permission is already granted: does nothing (never asks).
  /// - If Location Services is OFF: shows a single rationale dialog offering to open Location Settings.
  /// - If permission is denied: asks once with system prompt.
  static Future<void> promptOnceIfNeeded(BuildContext context) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (_servicePromptedThisSession || !context.mounted) return;
        _servicePromptedThisSession = true;
        final openSettings = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Enable Location (GPS)'),
            content: const Text(
              'Turn on Location to capture shop GPS pins and share live route progress while on shift. You will only be asked once.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Not Now'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Turn On'),
              ),
            ],
          ),
        );
        if (openSettings == true) {
          await Geolocator.openLocationSettings();
        }
        return;
      }

      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
        return;
      }
      if (permission == LocationPermission.deniedForever || _permissionRequestedThisSession) {
        return;
      }
      _permissionRequestedThisSession = true;
      await Geolocator.requestPermission();
    } catch (_) {
      // Never block app UI if location check fails.
    }
  }

  /// Ensures location service is ON and permission is granted without re-prompting when already active.
  static Future<DeviceLocationResult> ensureReady({bool allowPrompt = true}) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return const DeviceLocationResult(
          status: DeviceLocationStatus.serviceDisabled,
          message: 'Device GPS/Location is turned off. Please enable Location in phone settings.',
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
        return const DeviceLocationResult(status: DeviceLocationStatus.ok);
      }

      if (permission == LocationPermission.deniedForever) {
        return const DeviceLocationResult(
          status: DeviceLocationStatus.permissionDeniedForever,
          message: 'Location permission is permanently denied. Enable it in App Settings.',
        );
      }

      if (permission == LocationPermission.denied) {
        if (!allowPrompt || _permissionRequestedThisSession) {
          return const DeviceLocationResult(
            status: DeviceLocationStatus.permissionDenied,
            message: 'Location permission is required to capture GPS coordinates.',
          );
        }
        _permissionRequestedThisSession = true;
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.deniedForever) {
          return const DeviceLocationResult(
            status: DeviceLocationStatus.permissionDeniedForever,
            message: 'Location permission is permanently denied. Enable it in App Settings.',
          );
        }
        if (permission == LocationPermission.denied) {
          return const DeviceLocationResult(
            status: DeviceLocationStatus.permissionDenied,
            message: 'Location permission was denied.',
          );
        }
      }

      return const DeviceLocationResult(status: DeviceLocationStatus.ok);
    } catch (_) {
      return const DeviceLocationResult(
        status: DeviceLocationStatus.unavailable,
        message: 'Could not check device location status.',
      );
    }
  }

  /// Fetches the best available real GPS position cleanly without spamming permission dialogs.
  static Future<DeviceLocationResult> fetchCurrentPosition({
    bool allowPrompt = true,
    bool preferFresh = false,
  }) async {
    final ready = await ensureReady(allowPrompt: allowPrompt);
    if (ready.status != DeviceLocationStatus.ok) {
      return ready;
    }

    Position? pos;
    if (!preferFresh) {
      try {
        pos = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }

    if (pos == null) {
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        );
      } catch (_) {}
    }

    if (pos == null) {
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 8),
          ),
        );
      } catch (_) {}
    }

    if (pos == null && preferFresh) {
      try {
        pos = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }

    if (pos == null) {
      return const DeviceLocationResult(
        status: DeviceLocationStatus.unavailable,
        message: 'Could not get a GPS fix yet. Try again near a window or outdoors.',
      );
    }

    return DeviceLocationResult(status: DeviceLocationStatus.ok, position: pos);
  }
}
