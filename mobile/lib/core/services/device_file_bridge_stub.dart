/// File picked directly from iOS Files app, Android SAF Document Picker, or PC dialog.
class PickedDeviceFile {
  const PickedDeviceFile({
    required this.name,
    required this.sizeBytes,
    required this.bytes,
  });

  final String name;
  final int sizeBytes;
  final List<int> bytes;
}

/// File discovered inside the GameForge shared folder exposed to iOS/Android Files apps.
class SharedFolderFile {
  const SharedFolderFile({
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.modifiedAt,
  });

  final String name;
  final String path;
  final int sizeBytes;
  final DateTime modifiedAt;
}

/// Web stub implementation of [DeviceFileBridge].
class DeviceFileBridge {
  static const List<String> categories = [
    'mods',
    'resourcepacks',
    'datapacks',
    'behavior_packs',
    'resource_packs',
    'worlds',
  ];

  static String get platformLabel => 'Web ブラウザ';

  static Future<String> getSharedDirectory({String category = ''}) async => '';

  static Future<PickedDeviceFile?> pickFile({
    List<String> allowedExtensions = const [],
  }) async =>
      null;

  static Future<List<SharedFolderFile>> listSharedFiles({
    required String category,
  }) async =>
      const [];

  static Future<PickedDeviceFile?> readSharedFile(String path) async => null;
}
