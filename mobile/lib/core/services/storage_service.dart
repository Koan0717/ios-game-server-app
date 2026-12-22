import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'external_endpoint_monitor.dart';

/// Persists app mode, auth session, custom hosts, active host, and default Auto-Sleep settings.
class StorageService {
  StorageService(this._prefs) : _memory = null;

  /// In-memory fallback for widget tests or environments without initialized preferences.
  StorageService.inMemory() : _prefs = null, _memory = <String, String>{};

  static Future<StorageService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService(prefs);
  }

  final SharedPreferences? _prefs;
  final Map<String, String>? _memory;

  static const String _keyAppMode = 'gf_app_mode';
  static const String _keyToken = 'gf_jwt_token';
  static const String _keyUser = 'gf_user_profile';
  static const String _keyCustomHosts = 'gf_custom_hosts';
  static const String _keyActiveHostId = 'gf_active_host_id';
  static const String _keyActiveBaseUrl = 'gf_active_base_url';
  static const String _keyDefaultAutoSleep = 'gf_default_auto_sleep';
  static const String _keyExternalEndpoints = 'gf_external_endpoints';

  String? _getString(String key) => _prefs != null ? _prefs.getString(key) : _memory![key];

  Future<void> _setString(String key, String value) async {
    if (_prefs != null) {
      await _prefs.setString(key, value);
    } else {
      _memory![key] = value;
    }
  }

  Future<void> _remove(String key) async {
    if (_prefs != null) {
      await _prefs.remove(key);
    } else {
      _memory!.remove(key);
    }
  }

  AppMode getAppMode() => AppMode.fromString(_getString(_keyAppMode));

  Future<void> setAppMode(AppMode mode) =>
      _setString(_keyAppMode, mode.storageValue);

  String? getToken() {
    final token = _getString(_keyToken);
    return (token != null && token.isNotEmpty) ? token : null;
  }

  Future<void> setToken(String? token) {
    if (token == null || token.isEmpty) {
      return _remove(_keyToken);
    }
    return _setString(_keyToken, token);
  }

  UserProfile? getUserProfile() {
    final raw = _getString(_keyUser);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return UserProfile.fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {}
    return null;
  }

  Future<void> setUserProfile(UserProfile? user) {
    if (user == null) {
      return _remove(_keyUser);
    }
    return _setString(_keyUser, jsonEncode(user.toJson()));
  }

  Future<void> clearAuth() async {
    await _remove(_keyToken);
    await _remove(_keyUser);
  }

  List<HostNode> getCustomHosts() {
    final raw = _getString(_keyCustomHosts);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => HostNode.fromJson(e.cast<String, dynamic>()))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> setCustomHosts(List<HostNode> hosts) {
    final encoded = jsonEncode(hosts.map((e) => e.toJson()).toList());
    return _setString(_keyCustomHosts, encoded);
  }

  String? getActiveHostId() {
    final id = _getString(_keyActiveHostId);
    return (id != null && id.isNotEmpty) ? id : null;
  }

  Future<void> setActiveHostId(String? hostId) {
    if (hostId == null || hostId.isEmpty) {
      return _remove(_keyActiveHostId);
    }
    return _setString(_keyActiveHostId, hostId);
  }

  String getActiveBaseUrl({String fallback = 'http://127.0.0.1:8080'}) {
    final raw = _getString(_keyActiveBaseUrl);
    return (raw != null && raw.isNotEmpty) ? raw : fallback;
  }

  Future<void> setActiveBaseUrl(String baseUrl) =>
      _setString(_keyActiveBaseUrl, baseUrl);

  AutoSleepConfig getDefaultAutoSleep() {
    final raw = _getString(_keyDefaultAutoSleep);
    if (raw == null || raw.isEmpty) {
      return const AutoSleepConfig(
        enabled: true,
        idleMinutes: 30,
        scheduleEnabled: false,
        sleepStartHour: 2,
        sleepEndHour: 7,
      );
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return AutoSleepConfig.fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {}
    return const AutoSleepConfig();
  }

  Future<void> setDefaultAutoSleep(AutoSleepConfig config) =>
      _setString(_keyDefaultAutoSleep, jsonEncode(config.toJson()));

  List<ExternalEndpoint> getExternalEndpoints() {
    final raw = _getString(_keyExternalEndpoints);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => ExternalEndpoint.fromJson(e.cast<String, dynamic>()))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> setExternalEndpoints(List<ExternalEndpoint> items) {
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    return _setString(_keyExternalEndpoints, encoded);
  }
}
