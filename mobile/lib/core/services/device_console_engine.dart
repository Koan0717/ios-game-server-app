import '../models/models.dart';

/// Immutable state for the interactive on-device console.
class DeviceConsoleState {
  const DeviceConsoleState({
    this.logs = const [],
    this.history = const [],
  });

  final List<ConsoleLogEntry> logs;
  final List<String> history;

  DeviceConsoleState copyWith({
    List<ConsoleLogEntry>? logs,
    List<String>? history,
  }) {
    return DeviceConsoleState(
      logs: logs ?? this.logs,
      history: history ?? this.history,
    );
  }
}

/// Pure helper that creates timestamped [ConsoleLogEntry] items for the device console.
class DeviceConsoleLogBuilder {
  int _seq = 1;

  ConsoleLogEntry entry(String level, String message) {
    final now = DateTime.now().toUtc();
    return ConsoleLogEntry(
      id: 'dlog_${now.microsecondsSinceEpoch}_${_seq++}',
      timestamp: now,
      level: level,
      message: message,
    );
  }

  List<ConsoleLogEntry> initialBanner() => [
        entry('system', 'GameForge 端末サーバー コンソールが起動しました'),
        entry('info', '利用可能なコマンドを確認するには "help" を入力してください'),
      ];
}
