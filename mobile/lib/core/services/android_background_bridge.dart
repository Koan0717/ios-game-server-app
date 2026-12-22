import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Immutable capability and runtime snapshot for on-device server hosting.
class DeviceServerCapabilities {
  const DeviceServerCapabilities({
    required this.isAndroid,
    required this.supportsForegroundService,
    required this.sdkInt,
    required this.abi,
    required this.model,
    required this.totalMemoryMb,
    required this.availMemoryMb,
    required this.isIgnoringBatteryOptimizations,
    required this.foregroundRunning,
  });

  final bool isAndroid;
  final bool supportsForegroundService;
  final int sdkInt;
  final String abi;
  final String model;
  final int totalMemoryMb;
  final int availMemoryMb;
  final bool isIgnoringBatteryOptimizations;
  final bool foregroundRunning;

  factory DeviceServerCapabilities.fallback() {
    final isAndroidPlatform =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return DeviceServerCapabilities(
      isAndroid: isAndroidPlatform,
      supportsForegroundService: isAndroidPlatform,
      sdkInt: 0,
      abi: kIsWeb ? 'web' : 'unknown',
      model: kIsWeb
          ? 'Web Browser'
          : (defaultTargetPlatform == TargetPlatform.iOS
              ? 'iOS'
              : defaultTargetPlatform.name),
      totalMemoryMb: 0,
      availMemoryMb: 0,
      isIgnoringBatteryOptimizations: !isAndroidPlatform,
      foregroundRunning: false,
    );
  }

  factory DeviceServerCapabilities.fromMap(Map<dynamic, dynamic> map) {
    final isAndroid = map['isAndroid'] == true;
    return DeviceServerCapabilities(
      isAndroid: isAndroid,
      supportsForegroundService: isAndroid,
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
      abi: (map['abi'] as String?) ?? 'unknown',
      model: (map['model'] as String?) ?? 'Android',
      totalMemoryMb: (map['totalMemoryMb'] as num?)?.toInt() ?? 0,
      availMemoryMb: (map['availMemoryMb'] as num?)?.toInt() ?? 0,
      isIgnoringBatteryOptimizations:
          map['isIgnoringBatteryOptimizations'] == true,
      foregroundRunning: map['foregroundRunning'] == true,
    );
  }

  String get memorySummary {
    if (totalMemoryMb <= 0) return '取得不可';
    final availGb = (availMemoryMb / 1024).toStringAsFixed(1);
    final totalGb = (totalMemoryMb / 1024).toStringAsFixed(1);
    return '$availGb / $totalGb GB 空き';
  }
}

/// Safe bridge to the native Android foreground service & device info channel.
class AndroidBackgroundBridge {
  static const MethodChannel _channel = MethodChannel(
    'dev.koan0717.gameforge/android_server',
  );

  static bool get _isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<DeviceServerCapabilities> getCapabilities() async {
    if (!_isAndroidNative) {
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
    if (!_isAndroidNative) return false;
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
    if (!_isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('stopForegroundService');
    } on MissingPluginException {
      // No-op.
    } catch (_) {}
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
}
