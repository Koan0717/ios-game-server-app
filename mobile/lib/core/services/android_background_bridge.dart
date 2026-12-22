import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Immutable capability and live hardware telemetry snapshot for on-device hosting.
class DeviceServerCapabilities {
  const DeviceServerCapabilities({
    required this.isAndroid,
    this.isIos = false,
    required this.supportsForegroundService,
    required this.sdkInt,
    required this.abi,
    required this.model,
    required this.totalMemoryMb,
    required this.availMemoryMb,
    this.cpuCores = 0,
    this.cpuPercent = 0.0,
    this.cpuFreqMhz = 0,
    this.cpuTempC,
    this.batteryTempC,
    this.thermalState = 'nominal',
    this.batteryLevel = -1,
    this.isCharging = false,
    this.storageTotalGb = 0.0,
    this.storageFreeGb = 0.0,
    required this.isIgnoringBatteryOptimizations,
    required this.foregroundRunning,
    this.keepAwakeEnabled = false,
  });

  final bool isAndroid;
  final bool isIos;
  final bool supportsForegroundService;
  final int sdkInt;
  final String abi;
  final String model;
  final int totalMemoryMb;
  final int availMemoryMb;
  final int cpuCores;
  final double cpuPercent;
  final int cpuFreqMhz;
  final double? cpuTempC;
  final double? batteryTempC;
  final String thermalState; // 'nominal' | 'fair' | 'serious' | 'critical'
  final int batteryLevel; // -1 if unknown
  final bool isCharging;
  final double storageTotalGb;
  final double storageFreeGb;
  final bool isIgnoringBatteryOptimizations;
  final bool foregroundRunning;
  final bool keepAwakeEnabled;

  int get usedMemoryMb =>
      (totalMemoryMb - availMemoryMb).clamp(0, totalMemoryMb);

  double get memoryUsageRatio =>
      totalMemoryMb > 0 ? (usedMemoryMb / totalMemoryMb).clamp(0.0, 1.0) : 0.0;

  double get storageUsedGb =>
      (storageTotalGb - storageFreeGb).clamp(0.0, storageTotalGb);

  double get storageUsageRatio => storageTotalGb > 0
      ? (storageUsedGb / storageTotalGb).clamp(0.0, 1.0)
      : 0.0;

  String get thermalLabel {
    switch (thermalState) {
      case 'fair':
        return 'やや上昇';
      case 'serious':
        return '高温';
      case 'critical':
        return '危険';
      default:
        return '正常';
    }
  }

  bool get isHot =>
      thermalState == 'serious' ||
      thermalState == 'critical' ||
      (cpuTempC != null && cpuTempC! >= 45.0) ||
      (batteryTempC != null && batteryTempC! >= 42.0);

  String get memorySummary {
    if (totalMemoryMb <= 0) return '取得不可';
    final availGb = (availMemoryMb / 1024).toStringAsFixed(1);
    final totalGb = (totalMemoryMb / 1024).toStringAsFixed(1);
    return '$availGb / $totalGb GB 空き';
  }

  DeviceServerCapabilities copyWith({
    bool? isAndroid,
    bool? isIos,
    bool? supportsForegroundService,
    int? sdkInt,
    String? abi,
    String? model,
    int? totalMemoryMb,
    int? availMemoryMb,
    int? cpuCores,
    double? cpuPercent,
    int? cpuFreqMhz,
    double? cpuTempC,
    double? batteryTempC,
    String? thermalState,
    int? batteryLevel,
    bool? isCharging,
    double? storageTotalGb,
    double? storageFreeGb,
    bool? isIgnoringBatteryOptimizations,
    bool? foregroundRunning,
    bool? keepAwakeEnabled,
  }) {
    return DeviceServerCapabilities(
      isAndroid: isAndroid ?? this.isAndroid,
      isIos: isIos ?? this.isIos,
      supportsForegroundService:
          supportsForegroundService ?? this.supportsForegroundService,
      sdkInt: sdkInt ?? this.sdkInt,
      abi: abi ?? this.abi,
      model: model ?? this.model,
      totalMemoryMb: totalMemoryMb ?? this.totalMemoryMb,
      availMemoryMb: availMemoryMb ?? this.availMemoryMb,
      cpuCores: cpuCores ?? this.cpuCores,
      cpuPercent: cpuPercent ?? this.cpuPercent,
      cpuFreqMhz: cpuFreqMhz ?? this.cpuFreqMhz,
      cpuTempC: cpuTempC ?? this.cpuTempC,
      batteryTempC: batteryTempC ?? this.batteryTempC,
      thermalState: thermalState ?? this.thermalState,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      isCharging: isCharging ?? this.isCharging,
      storageTotalGb: storageTotalGb ?? this.storageTotalGb,
      storageFreeGb: storageFreeGb ?? this.storageFreeGb,
      isIgnoringBatteryOptimizations:
          isIgnoringBatteryOptimizations ?? this.isIgnoringBatteryOptimizations,
      foregroundRunning: foregroundRunning ?? this.foregroundRunning,
      keepAwakeEnabled: keepAwakeEnabled ?? this.keepAwakeEnabled,
    );
  }

  factory DeviceServerCapabilities.fallback() {
    final isAndroidPlatform =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final isIosPlatform =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    return DeviceServerCapabilities(
      isAndroid: isAndroidPlatform,
      isIos: isIosPlatform,
      supportsForegroundService: isAndroidPlatform || isIosPlatform,
      sdkInt: 0,
      abi: kIsWeb ? 'web' : (isIosPlatform ? 'arm64' : 'unknown'),
      model: kIsWeb
          ? 'Web Browser'
          : (isIosPlatform ? 'iOS' : defaultTargetPlatform.name),
      totalMemoryMb: 0,
      availMemoryMb: 0,
      isIgnoringBatteryOptimizations: !isAndroidPlatform,
      foregroundRunning: false,
    );
  }

  factory DeviceServerCapabilities.fromMap(Map<dynamic, dynamic> map) {
    final isAndroid = map['isAndroid'] == true;
    final isIos = map['isIos'] == true;
    return DeviceServerCapabilities(
      isAndroid: isAndroid,
      isIos: isIos,
      supportsForegroundService: isAndroid || isIos,
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
      abi: (map['abi'] as String?) ?? 'unknown',
      model: (map['model'] as String?) ?? (isIos ? 'iOS' : 'Android'),
      totalMemoryMb: (map['totalMemoryMb'] as num?)?.toInt() ?? 0,
      availMemoryMb: (map['availMemoryMb'] as num?)?.toInt() ?? 0,
      cpuCores: (map['cpuCores'] as num?)?.toInt() ?? 0,
      cpuPercent: (map['cpuPercent'] as num?)?.toDouble() ?? 0.0,
      cpuFreqMhz: (map['cpuFreqMhz'] as num?)?.toInt() ?? 0,
      cpuTempC: (map['cpuTempC'] as num?)?.toDouble(),
      batteryTempC: (map['batteryTempC'] as num?)?.toDouble(),
      thermalState: (map['thermalState'] as String?) ?? 'nominal',
      batteryLevel: (map['batteryLevel'] as num?)?.toInt() ?? -1,
      isCharging: map['isCharging'] == true,
      storageTotalGb: (map['storageTotalGb'] as num?)?.toDouble() ?? 0.0,
      storageFreeGb: (map['storageFreeGb'] as num?)?.toDouble() ?? 0.0,
      isIgnoringBatteryOptimizations:
          map['isIgnoringBatteryOptimizations'] == true,
      foregroundRunning: map['foregroundRunning'] == true,
      keepAwakeEnabled: map['keepAwakeEnabled'] == true,
    );
  }
}

/// Android notification permission state (POST_NOTIFICATIONS, API 33+).
enum NotificationPermission {
  /// Notifications can be shown (or not applicable on this platform).
  granted,

  /// Not granted yet; the system dialog can still be shown.
  denied,

  /// Denied and the system dialog will not appear again: send the user to settings.
  permanentlyDenied,

  /// Disabled in system settings (e.g. API < 33 or channel-wide off).
  blocked;

  static NotificationPermission parse(String? raw) {
    switch (raw) {
      case 'denied':
        return NotificationPermission.denied;
      case 'permanentlyDenied':
        return NotificationPermission.permanentlyDenied;
      case 'blocked':
        return NotificationPermission.blocked;
      default:
        return NotificationPermission.granted;
    }
  }

  bool get isGranted => this == NotificationPermission.granted;

  /// True when only the system settings screen can fix it.
  bool get needsSettings =>
      this == NotificationPermission.permanentlyDenied ||
      this == NotificationPermission.blocked;
}

/// Safe bridge to the native Android & iOS device server / telemetry channel.
class AndroidBackgroundBridge {
  static const MethodChannel _channel = MethodChannel(
    'dev.koan0717.gameforge/android_server',
  );

  static bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get _isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<DeviceServerCapabilities> getCapabilities() async {
    if (!_isMobileNative) {
      return DeviceServerCapabilities.fallback();
    }
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getDeviceInfo',
      );
      if (result == null) return DeviceServerCapabilities.fallback();
      return DeviceServerCapabilities.fromMap(result);
    } on MissingPluginException {
      return DeviceServerCapabilities.fallback();
    } catch (_) {
      return DeviceServerCapabilities.fallback();
    }
  }

  static Future<bool> startForegroundService({
    required String title,
    required String text,
  }) async {
    if (!_isMobileNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('startForegroundService', {
        'title': title,
        'text': text,
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Requests the notification permission (if it can still be asked for) and
  /// then starts the foreground service. The service is started even when the
  /// permission is refused (the server keeps running; only the notification is
  /// hidden), so callers should not block server start on this.
  static Future<bool> startForegroundServiceWithPermission({
    required String title,
    required String text,
  }) async {
    await requestNotificationPermission();
    return startForegroundService(title: title, text: text);
  }

  static Future<void> updateNotification({
    required String title,
    required String text,
  }) async {
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('updateNotification', {
        'title': title,
        'text': text,
      });
    } on MissingPluginException {
      // No-op in tests or non-Android targets.
    } catch (_) {}
  }

  static Future<void> stopForegroundService() async {
    if (!_isMobileNative) return;
    try {
      await _channel.invokeMethod<bool>('stopForegroundService');
    } on MissingPluginException {
      // No-op.
    } catch (_) {}
  }

  static Future<bool> setKeepAwake(bool enabled) async {
    if (!_isMobileNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setKeepAwake', {
        'enabled': enabled,
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openBatteryOptimizationSettings() async {
    if (!_isAndroidNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openBatteryOptimizationSettings',
      );
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<NotificationPermission> getNotificationPermission() async {
    if (!_isAndroidNative) return NotificationPermission.granted;
    try {
      final raw = await _channel.invokeMethod<String>(
        'getNotificationPermission',
      );
      return NotificationPermission.parse(raw);
    } on MissingPluginException {
      return NotificationPermission.granted;
    } catch (_) {
      return NotificationPermission.granted;
    }
  }

  /// Shows the system permission dialog when it can still be shown and returns
  /// the resulting state. Never throws.
  static Future<NotificationPermission> requestNotificationPermission() async {
    if (!_isAndroidNative) return NotificationPermission.granted;
    try {
      final raw = await _channel.invokeMethod<String>(
        'requestNotificationPermission',
      );
      return NotificationPermission.parse(raw);
    } on MissingPluginException {
      return NotificationPermission.granted;
    } catch (_) {
      return getNotificationPermission();
    }
  }

  static Future<bool> openNotificationSettings() async {
    if (!_isAndroidNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openNotificationSettings');
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
