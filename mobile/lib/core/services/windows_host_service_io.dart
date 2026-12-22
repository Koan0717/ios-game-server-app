import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/host_pairing.dart';
import '../models/minecraft_presets.dart';
import 'windows_host_service_stub.dart'
    show WindowsLocalServerConfig, WindowsSystemInfo;

export 'windows_host_service_stub.dart'
    show
        WindowsLocalServerConfig,
        WindowsLocalServerState,
        WindowsSystemInfo;

/// Real IO implementation of [WindowsHostService] for Windows Desktop (and Linux/macOS testing).
class WindowsHostService {
  final StreamController<String> _logController =
      StreamController<String>.broadcast();
  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;

  Stream<String> get logs => _logController.stream;
  bool get isRunning => _process != null;
  int? get pid => _process?.pid;

  void _log(String line) {
    if (!_logController.isClosed) {
      _logController.add(line);
    }
  }

  Future<WindowsSystemInfo> inspectSystem() async {
    final isWin = Platform.isWindows;
    final cores = Platform.numberOfProcessors;
    var totalMb = 16384;
    var freeMb = 8192;

    if (isWin) {
      try {
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          r'$os = Get-CimInstance Win32_OperatingSystem; Write-Output "$([int]($os.TotalVisibleMemorySize/1024)),$([int]($os.FreePhysicalMemory/1024))"',
        ]);
        if (res.exitCode == 0) {
          final parts = res.stdout.toString().trim().split(',');
          if (parts.length == 2) {
            totalMb = int.tryParse(parts[0].trim()) ?? totalMb;
            freeMb = int.tryParse(parts[1].trim()) ?? freeMb;
          }
        }
      } catch (_) {}
    } else if (Platform.isLinux) {
      try {
        final meminfo = await File('/proc/meminfo').readAsString();
        for (final line in meminfo.split('\n')) {
          final parts = line.trim().split(RegExp(r'\s+'));
          if (parts.length >= 2) {
            final kb = int.tryParse(parts[1]);
            if (kb == null) continue;
            if (parts[0] == 'MemTotal:') totalMb = kb ~/ 1024;
            if (parts[0] == 'MemAvailable:') freeMb = kb ~/ 1024;
          }
        }
      } catch (_) {}
    }

    final javas = await _detectJavas(isWin);
    final defaultRoot = isWin
        ? r'C:\GameForgeServers'
        : '${Platform.environment['HOME'] ?? '/tmp'}/GameForgeServers';

    var hostname = '';
    final lanIps = <String>[];
    var tailscaleIp = '';
    try {
      hostname = Platform.localHostname;
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address.trim();
          if (HostPairingPayload.isTailscaleIpv4(ip)) {
            if (tailscaleIp.isEmpty) tailscaleIp = ip;
          } else if (HostPairingPayload.isPrivateIpv4(ip)) {
            if (!lanIps.contains(ip)) lanIps.add(ip);
          }
        }
      }
    } catch (_) {}

    return WindowsSystemInfo(
      osName: '${Platform.operatingSystem} (${Platform.operatingSystemVersion.split('\n').first})',
      cpuCores: cores,
      totalMemoryMb: totalMb,
      freeMemoryMb: freeMb,
      detectedJavas: javas,
      hostname: hostname,
      lanIps: lanIps,
      tailscaleIp: tailscaleIp,
      defaultServerRoot: defaultRoot,
      isWindows: isWin,
      supportsLocalFiles: true,
    );
  }

  Future<List<String>> _detectJavas(bool isWin) async {
    final found = <String>[];
    final seen = <String>{};
    void add(String s) {
      final t = s.trim();
      if (t.isNotEmpty && seen.add(t)) found.add(t);
    }

    try {
      final res = await Process.run('java', ['-version']);
      final combined = '${res.stderr}\n${res.stdout}'.trim();
      if (combined.isNotEmpty) {
        add(combined.split('\n').first);
      }
    } catch (_) {}

    final roots = isWin
        ? const [
            r'C:\Program Files\Eclipse Adoptium',
            r'C:\Program Files\Java',
            r'C:\Program Files\Microsoft',
            r'C:\Program Files\Zulu',
          ]
        : const [
            '/usr/lib/jvm',
            '/Library/Java/JavaVirtualMachines',
          ];

    for (final root in roots) {
      try {
        final dir = Directory(root);
        if (!await dir.exists()) continue;
        await for (final entity in dir.list()) {
          if (entity is Directory) {
            add(entity.path);
          }
        }
      } catch (_) {}
    }
    return found;
  }

  Future<String> prepareWorkspace(WindowsLocalServerConfig cfg) async {
    final dir = Directory(cfg.serverDir);
    final modsDir = Directory('${cfg.serverDir}${Platform.pathSeparator}mods');
    await dir.create(recursive: true);
    await modsDir.create(recursive: true);

    final sep = Platform.pathSeparator;
    final safeMax = cfg.memoryMaxMb < 512 ? 512 : cfg.memoryMaxMb;
    final safeMin = cfg.memoryMinMb.clamp(256, safeMax);

    // 1. eula.txt
    await File('${dir.path}${sep}eula.txt').writeAsString('eula=true\n');

    // 2. server.properties
    final props = <String>[
      'motd=${cfg.serverName}',
      'server-port=${cfg.port}',
      'max-players=${cfg.maxPlayers}',
      'gamemode=survival',
      'difficulty=normal',
      'pvp=true',
      'white-list=false',
      'online-mode=true',
    ].join('\n');
    await File('${dir.path}${sep}server.properties').writeAsString('$props\n');

    // 3. user_jvm_args.txt
    final jvmArgs = buildJvmArgs(
      minMb: safeMin,
      maxMb: safeMax,
      useAikar: cfg.useAikarFlags,
    );
    await File('${dir.path}${sep}user_jvm_args.txt').writeAsString(
      '# Generated by GameForge Windows Server Studio\n${jvmArgs.join('\n')}\n',
    );

    // 4. start.bat
    final bat = buildWindowsStartBat(
      loader: cfg.modLoader,
      javaVersion: cfg.javaVersion,
      mcVersion: cfg.mcVersion,
      minMb: safeMin,
      maxMb: safeMax,
      javaPath: cfg.javaPath,
    );
    await File('${dir.path}${sep}start.bat').writeAsString(bat);

    // 5. gameforge-server.json
    final manifest = <String, dynamic>{
      'serverName': cfg.serverName,
      'modLoader': cfg.modLoader.envValue,
      'mcVersion': cfg.mcVersion,
      'javaVersion': cfg.javaVersion.majorVersion,
      'loaderVersion': cfg.loaderVersion,
      'modrinthSlugs': cfg.modrinthSlugs,
      'port': cfg.port,
      'maxPlayers': cfg.maxPlayers,
      'memoryMinMb': safeMin,
      'memoryMaxMb': safeMax,
      'cpuCoresLimit': cfg.cpuCoresLimit,
      'useAikarFlags': cfg.useAikarFlags,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    await File('${dir.path}${sep}gameforge-server.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert(manifest),
    );

    _log(
      '[構成生成完了] ${dir.path} (${cfg.modLoader.displayName} ${cfg.mcVersion} / ${cfg.javaVersion.label} / ${safeMin}M〜${safeMax}M)',
    );
    return dir.path;
  }

  Future<bool> startLocalServer(WindowsLocalServerConfig cfg) async {
    await stopLocalServer();
    final path = await prepareWorkspace(cfg);
    final sep = Platform.pathSeparator;
    final hasRunBat = await File('$path${sep}run.bat').exists();
    final hasJar = await File('$path${sep}server.jar').exists();

    if (!hasRunBat && !hasJar) {
      _log(
        '[案内] server.jar または ${cfg.modLoader.displayName} 用 run.bat がまだありません。',
      );
      _log(
        '  1) Java が未導入なら PowerShell で: winget install ${cfg.javaVersion.wingetId}',
      );
      _log(
        '  2) $path に ${cfg.modLoader.displayName} ${cfg.mcVersion} の jar / インストーラーを配置してください。',
      );
      _log('  3) 配置後「ローカル起動」または生成済み start.bat を実行できます。');
      return false;
    }

    try {
      final Process proc;
      if (Platform.isWindows) {
        proc = await Process.start(
          'cmd',
          ['/C', 'start.bat'],
          workingDirectory: path,
        );
      } else {
        proc = await Process.start(
          cfg.javaPath.isEmpty ? 'java' : cfg.javaPath,
          ['@user_jvm_args.txt', '-jar', 'server.jar', 'nogui'],
          workingDirectory: path,
        );
      }
      _process = proc;
      _log('[起動] プロセス開始 (PID=${proc.pid})');
      _stdoutSub = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_log);
      _stderrSub = proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _log('[WARN] $line'));
      unawaited(
        proc.exitCode.then((code) {
          _log('[終了] プロセスが終了しました (exit=$code)');
          if (_process == proc) {
            _process = null;
          }
        }),
      );
      return true;
    } catch (e) {
      _log('[エラー] 起動失敗: $e');
      return false;
    }
  }

  Future<void> sendCommand(String command) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return;
    _log('> $trimmed');
    final proc = _process;
    if (proc == null) {
      _log('[注意] 起動中のローカルプロセスがありません');
      return;
    }
    try {
      proc.stdin.writeln(trimmed);
      await proc.stdin.flush();
    } catch (e) {
      _log('[エラー] コマンド送信失敗: $trimmed ($e)');
    }
  }

  Future<void> stopLocalServer() async {
    final proc = _process;
    if (proc == null) return;
    try {
      proc.stdin.writeln('stop');
      await proc.stdin.flush();
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 500));
    proc.kill();
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    _process = null;
  }

  Future<void> dispose() async {
    await stopLocalServer();
    await _logController.close();
  }
}
