import 'dart:async';

import '../models/models.dart';

/// Web/non-IO stub for a loopback WebSocket test player.
class LanLoopbackPlayer {
  LanLoopbackPlayer._();

  Stream<Map<String, dynamic>> get messages => const Stream.empty();

  Future<void> sendChat(String text) {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> toggleReady({bool? isReady}) {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> startGame() {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> resetGame() {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> close() async {}
}

/// Web/non-IO stub for [LocalLanServer] so `flutter build web` compiles cleanly.
class LocalLanServer {
  final StreamController<LanRoomState> _stateController =
      StreamController<LanRoomState>.broadcast();

  LanRoomState _state = const LanRoomState(
    isSupported: false,
    isRunning: false,
    state: 'idle',
    error: 'このプラットフォーム（Web）では端末内LANルームサーバーを起動できません。iOS/Android/デスクトップアプリをご利用ください。',
  );

  bool get isSupported => false;

  bool get isRunning => false;

  LanRoomState get currentState => _state;

  Stream<LanRoomState> get stateStream => _stateController.stream;

  Future<LanRoomState> start({
    required String serverName,
    String hostName = 'Host',
    int port = 0,
  }) async {
    _state = _state.copyWith(serverName: serverName, isRunning: false);
    if (!_stateController.isClosed) {
      _stateController.add(_state);
    }
    return _state;
  }

  Future<void> stop() async {}

  Future<void> sendChat(String sender, String text) async {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> toggleReady(String playerId) async {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> startGame() async {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> resetGame() async {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  bool get whitelistEnabled => false;
  List<String> get whitelist => const [];

  void setWhitelistEnabled(bool enabled) {}
  void addWhitelist(String name) {}
  void removeWhitelist(String name) {}
  void renameRoom(String name) {}
  Future<bool> kickPlayer(String name) async => false;

  Future<LanLoopbackPlayer> connectLoopbackTestPlayer(String name) async {
    throw UnsupportedError('LANルームサーバーはWebプラットフォームでは利用できません。');
  }

  Future<void> dispose() async {
    await _stateController.close();
  }
}
