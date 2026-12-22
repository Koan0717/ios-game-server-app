import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'device_file_bridge_stub.dart' show PickedDeviceFile, SharedFolderFile;

export 'device_file_bridge_stub.dart' show PickedDeviceFile, SharedFolderFile;

/// Cross-platform bridge exposing iOS Files app (`Documents/`), Android SAF (`ACTION_OPEN_DOCUMENT`
/// + `Android/data/.../GameForge/`), Windows file dialog, and desktop shared folders.
class DeviceFileBridge {
  static const MethodChannel _channel =
      MethodChannel('dev.koan0717.gameforge/files');

  static const List<String> categories = [
    'mods',
    'resourcepacks',
    'datapacks',
    'behavior_packs',
    'resource_packs',
    'worlds',
  ];

  static String get platformLabel {
    if (Platform.isIOS) return 'iOS「ファイル」アプリ';
    if (Platform.isAndroid) return 'Android「ファイル」アプリ';
    if (Platform.isWindows) return 'Windows エクスプローラー';
    return 'ローカルフォルダ';
  }

  static String _desktopSharedRoot() {
    final sep = Platform.pathSeparator;
    final root = Platform.isWindows
        ? r'C:\GameForgeServers\_shared'
        : '${Platform.environment['HOME'] ?? '/tmp'}${sep}GameForgeShared';
    for (final cat in categories) {
      Directory('$root$sep$cat').createSync(recursive: true);
    }
    return root;
  }

  /// Ensures the shared category subdirectories exist and returns the path for [category].
  static Future<String> getSharedDirectory({String category = ''}) async {
    if (Platform.isIOS || Platform.isAndroid) {
      try {
        final path = await _channel.invokeMethod<String>(
          'getSharedDirectory',
          {'category': category},
        );
        return path ?? '';
      } catch (_) {
        return '';
      }
    }
    try {
      final root = _desktopSharedRoot();
      if (category.isEmpty) return root;
      final dir = Directory('$root${Platform.pathSeparator}$category');
      dir.createSync(recursive: true);
      return dir.path;
    } catch (_) {
      return '';
    }
  }

  /// Opens the native OS document picker and returns the chosen file bytes, or null if cancelled.
  static Future<PickedDeviceFile?> pickFile({
    List<String> allowedExtensions = const [],
  }) async {
    if (Platform.isIOS || Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'pickFile',
          {'extensions': allowedExtensions},
        );
        if (raw == null) return null;
        final name = (raw['name'] ?? '').toString().trim();
        final bytesObj = raw['bytes'];
        Uint8List bytes;
        if (bytesObj is Uint8List) {
          bytes = bytesObj;
        } else if (bytesObj is List) {
          bytes = Uint8List.fromList(bytesObj.cast<int>());
        } else if (bytesObj is String) {
          bytes = base64Decode(bytesObj);
        } else {
          return null;
        }
        return PickedDeviceFile(
          name: name.isEmpty ? 'upload.bin' : name,
          sizeBytes: bytes.length,
          bytes: bytes,
        );
      } catch (_) {
        return null;
      }
    }

    if (Platform.isWindows) {
      try {
        final filter = allowedExtensions.isEmpty
            ? 'All Files (*.*)|*.*'
            : 'Allowed (${allowedExtensions.map((e) => "*.$e").join(";")})|${allowedExtensions.map((e) => "*.$e").join(";")}|All Files (*.*)|*.*';
        final script =
            'Add-Type -AssemblyName System.Windows.Forms; '
            '\$d = New-Object System.Windows.Forms.OpenFileDialog; '
            '\$d.Filter = "$filter"; '
            'if (\$d.ShowDialog() -eq "OK") { Write-Output \$d.FileName }';
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-STA',
          '-Command',
          script,
        ]);
        if (res.exitCode != 0) return null;
        final pickedPath = res.stdout.toString().trim();
        if (pickedPath.isEmpty) return null;
        return await readSharedFile(pickedPath);
      } catch (_) {
        return null;
      }
    }

    return null;
  }

  /// Lists files placed inside the OS-exposed GameForge shared folder for [category].
  static Future<List<SharedFolderFile>> listSharedFiles({
    required String category,
  }) async {
    if (Platform.isIOS || Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<List<dynamic>>(
          'listSharedFiles',
          {'category': category},
        );
        if (raw == null) return const [];
        return raw.whereType<Map<dynamic, dynamic>>().map((item) {
          final ms = (item['modifiedMs'] is num)
              ? (item['modifiedMs'] as num).toInt()
              : DateTime.now().millisecondsSinceEpoch;
          return SharedFolderFile(
            name: (item['name'] ?? '').toString(),
            path: (item['path'] ?? '').toString(),
            sizeBytes: (item['size'] is num) ? (item['size'] as num).toInt() : 0,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
          );
        }).where((f) => f.name.isNotEmpty && f.path.isNotEmpty).toList();
      } catch (_) {
        return const [];
      }
    }

    try {
      final root = _desktopSharedRoot();
      final dirPath = category.isEmpty
          ? root
          : '$root${Platform.pathSeparator}$category';
      final dir = Directory(dirPath);
      if (!dir.existsSync()) return const [];
      final out = <SharedFolderFile>[];
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final stat = entity.statSync();
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : entity.path;
        if (name.startsWith('.')) continue;
        out.add(
          SharedFolderFile(
            name: name,
            path: entity.path,
            sizeBytes: stat.size,
            modifiedAt: stat.modified.toUtc(),
          ),
        );
      }
      out.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Reads a file from the shared folder into memory (capped at 50MB).
  static Future<PickedDeviceFile?> readSharedFile(String path) async {
    if (path.trim().isEmpty) return null;
    if (Platform.isIOS || Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'readSharedFile',
          {'path': path},
        );
        if (raw == null) return null;
        final name = (raw['name'] ?? '').toString().trim();
        final bytesObj = raw['bytes'];
        if (bytesObj is Uint8List) {
          return PickedDeviceFile(
            name: name.isEmpty ? 'upload.bin' : name,
            sizeBytes: bytesObj.length,
            bytes: bytesObj,
          );
        }
        if (bytesObj is List) {
          final bytes = Uint8List.fromList(bytesObj.cast<int>());
          return PickedDeviceFile(
            name: name.isEmpty ? 'upload.bin' : name,
            sizeBytes: bytes.length,
            bytes: bytes,
          );
        }
        return null;
      } catch (_) {
        return null;
      }
    }

    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final size = f.lengthSync();
      if (size > 50 * 1024 * 1024) return null;
      final bytes = f.readAsBytesSync();
      final name = f.uri.pathSegments.isNotEmpty
          ? f.uri.pathSegments.last
          : f.path.split(Platform.pathSeparator).last;
      return PickedDeviceFile(
        name: name,
        sizeBytes: bytes.length,
        bytes: bytes,
      );
    } catch (_) {
      return null;
    }
  }
}
