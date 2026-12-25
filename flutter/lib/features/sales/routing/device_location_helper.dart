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
/// - Never calls requestPermission() when permission is already granted (always / whileInUse).
/// - Avoids nagging the user repeatedly within the same app session if denied.
/// - Uses lastKnownPosition fast-path + realistic 10s medium-accuracy timeout for Android 10 devices.
class DeviceLocationHelper {
  static bool _permissionRequestedThisSession = false;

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
