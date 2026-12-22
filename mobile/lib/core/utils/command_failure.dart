import '../models/models.dart';
import '../services/game_server_repository.dart';

/// Human readable reason for a failed console command. For backend calls the
/// HTTP status code plays the role of an exit code and the server's error text
/// the role of stderr (e.g. `HTTP 409: server is not running`).
String describeCommandFailure(Object error) {
  if (error is ApiException) {
    final message = error.message.trim();
    if (error.statusCode > 0) {
      return 'HTTP ${error.statusCode}: ${message.isEmpty ? '（詳細なし）' : message}';
    }
    return message.isEmpty ? '通信エラー' : message;
  }
  final text = error.toString().trim();
  return text.isEmpty ? '不明なエラー' : text;
}

/// Console entry shown in the log when [command] could not be executed, so the
/// failure stays visible after the snack bar disappears.
ConsoleLogEntry commandFailureEntry(
  String command,
  Object error, {
  DateTime? now,
}) {
  final at = (now ?? DateTime.now()).toUtc();
  return ConsoleLogEntry(
    id: 'local-failure-${at.microsecondsSinceEpoch}',
    timestamp: at,
    level: 'error',
    message: 'コマンド失敗: $command\n  原因: ${describeCommandFailure(error)}',
  );
}
