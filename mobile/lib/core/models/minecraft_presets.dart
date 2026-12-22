/// Pure-Dart presets and script generators for Minecraft Java version selection,
/// MOD loaders (Forge, NeoForge, Fabric, Paper, Purpur, Spigot, Quilt), JVM RAM tuning,
/// Android Termux setup, and Windows native `start.bat` launching.
enum MinecraftModLoader {
  paper('PAPER', 'Paper', false, '軽量・プラグイン対応（おすすめ）'),
  vanilla('VANILLA', 'Vanilla', false, '公式バニラサーバー'),
  forge('FORGE', 'Forge', true, '定番 MOD ローダー（1.12.2〜最新）'),
  neoforge('NEOFORGE', 'NeoForge', true, '新世代 MOD ローダー（1.20.4〜最新）'),
  fabric('FABRIC', 'Fabric', true, '軽量・高速 MOD ローダー'),
  purpur('PURPUR', 'Purpur', false, 'Paper 派生・高機能設定対応'),
  spigot('SPIGOT', 'Spigot', false, '定番プラグインサーバー'),
  quilt('QUILT', 'Quilt', true, 'Fabric 互換 MOD ローダー');

  const MinecraftModLoader(
    this.envValue,
    this.displayName,
    this.supportsMods,
    this.description,
  );

  final String envValue;
  final String displayName;
  final bool supportsMods;
  final String description;

  static MinecraftModLoader fromEnv(String? value) {
    final norm = (value ?? '').trim().toUpperCase();
    for (final item in MinecraftModLoader.values) {
      if (item.envValue == norm) return item;
    }
    return MinecraftModLoader.paper;
  }
}

enum JavaRuntimeVersion {
  java21('21', 'java21', 'Java 21', 'openjdk-21', 'EclipseAdoptium.Temurin.21.JDK'),
  java17('17', 'java17', 'Java 17', 'openjdk-17', 'EclipseAdoptium.Temurin.17.JDK'),
  java11('11', 'java11', 'Java 11', 'openjdk-11', 'EclipseAdoptium.Temurin.11.JDK'),
  java8('8', 'java8', 'Java 8', 'openjdk-8', 'EclipseAdoptium.Temurin.8.JDK');

  const JavaRuntimeVersion(
    this.majorVersion,
    this.dockerTag,
    this.label,
    this.termuxPackage,
    this.wingetId,
  );

  final String majorVersion;
  final String dockerTag;
  final String label;
  final String termuxPackage;
  final String wingetId;

  static JavaRuntimeVersion fromMajor(String? value) {
    final norm = (value ?? '').trim();
    for (final item in JavaRuntimeVersion.values) {
      if (item.majorVersion == norm || item.dockerTag == norm.toLowerCase()) {
        return item;
      }
    }
    return JavaRuntimeVersion.java21;
  }
}

const List<String> kMinecraftVersionPresets = [
  '1.21.4',
  '1.21.1',
  '1.20.4',
  '1.20.1',
  '1.19.2',
  '1.18.2',
  '1.16.5',
  '1.12.2',
];

/// Returns the recommended Java major version for a given Minecraft Java version.
JavaRuntimeVersion recommendedJavaForMcVersion(String mcVersion) {
  final v = mcVersion.trim().toUpperCase();
  if (v.isEmpty || v == 'LATEST') return JavaRuntimeVersion.java21;
  if (v.startsWith('1.21') || v.startsWith('1.20.5') || v.startsWith('1.20.6')) {
    return JavaRuntimeVersion.java21;
  }
  if (v.startsWith('1.17') ||
      v.startsWith('1.18') ||
      v.startsWith('1.19') ||
      v.startsWith('1.20')) {
    return JavaRuntimeVersion.java17;
  }
  if (v.startsWith('1.16')) {
    return JavaRuntimeVersion.java11;
  }
  return JavaRuntimeVersion.java8;
}

/// Builds JVM heap + optional Aikar G1GC flags suitable for `user_jvm_args.txt`.
List<String> buildJvmArgs({
  required int minMb,
  required int maxMb,
  required bool useAikar,
}) {
  final safeMax = maxMb < 512 ? 512 : maxMb;
  final safeMin = minMb.clamp(256, safeMax);
  final args = <String>[
    '-Xms${safeMin}M',
    '-Xmx${safeMax}M',
  ];
  if (useAikar) {
    args.addAll(const [
      '-XX:+UseG1GC',
      '-XX:+ParallelRefProcEnabled',
      '-XX:MaxGCPauseMillis=200',
      '-XX:+UnlockExperimentalVMOptions',
      '-XX:+DisableExplicitGC',
      '-XX:+AlwaysPreTouch',
      '-XX:G1NewSizePercent=30',
      '-XX:G1MaxNewSizePercent=40',
      '-XX:G1HeapRegionSize=8M',
      '-XX:G1ReservePercent=20',
      '-XX:G1HeapWastePercent=5',
      '-XX:G1MixedGCCountTarget=4',
      '-XX:InitiatingHeapOccupancyPercent=15',
      '-XX:G1MixedGCLiveThresholdPercent=90',
      '-XX:G1RSetUpdatingPauseTimePercent=5',
      '-XX:SurvivorRatio=32',
      '-XX:+PerfDisableSharedMem',
      '-XX:MaxTenuringThreshold=1',
    ]);
  }
  return args;
}

/// Generates a tailored Termux / proot-Ubuntu setup script for Android MOD/Java hosting.
String buildTermuxModScript({
  required MinecraftModLoader loader,
  required JavaRuntimeVersion javaVersion,
  required String mcVersion,
  required int minMb,
  required int maxMb,
  String loaderVersion = '',
}) {
  final ver = mcVersion.trim().isEmpty ? '1.21.4' : mcVersion.trim();
  final safeMax = maxMb < 512 ? 512 : maxMb;
  final safeMin = minMb.clamp(256, safeMax);
  final lv = loaderVersion.trim().isEmpty ? '<バージョン>' : loaderVersion.trim();

  final buf = StringBuffer();
  buf.writeln('# GameForge Android (Termux) — ${loader.displayName} $ver (${javaVersion.label})');
  buf.writeln('pkg update && pkg install ${javaVersion.termuxPackage} tmux curl -y');
  buf.writeln('# ※ Java 8/11 が Termux 標準に無い場合は proot-distro ubuntu 内で openjdk-${javaVersion.majorVersion}-jdk を利用');
  buf.writeln('mkdir -p ~/mc-${loader.envValue.toLowerCase()} && cd ~/mc-${loader.envValue.toLowerCase()}');
  buf.writeln('mkdir -p mods');
  buf.writeln('echo "eula=true" > eula.txt');
  buf.writeln('cat <<EOF > user_jvm_args.txt');
  buf.writeln('-Xms${safeMin}M');
  buf.writeln('-Xmx${safeMax}M');
  buf.writeln('-XX:+UseG1GC');
  buf.writeln('EOF');
  buf.writeln();

  switch (loader) {
    case MinecraftModLoader.forge:
      buf.writeln('# Forge $ver (loader: $lv) インストーラーを配置して実行:');
      buf.writeln('# java -jar forge-$ver-$lv-installer.jar --installServer');
      buf.writeln('tmux new -s mc "sh ./run.sh nogui"');
      break;
    case MinecraftModLoader.neoforge:
      buf.writeln('# NeoForge $ver (loader: $lv) インストーラーを配置して実行:');
      buf.writeln('# java -jar neoforge-$lv-installer.jar --installServer');
      buf.writeln('tmux new -s mc "sh ./run.sh nogui"');
      break;
    case MinecraftModLoader.fabric:
      buf.writeln('# Fabric Server ($ver) を起動:');
      buf.writeln('# curl -fsSL -o fabric-server.jar "https://meta.fabricmc.net/v2/versions/loader/$ver/latest/latest/server/jar"');
      buf.writeln('tmux new -s mc "java @user_jvm_args.txt -jar fabric-server.jar nogui"');
      break;
    case MinecraftModLoader.quilt:
      buf.writeln('# Quilt Server インストーラーを配置して実行後:');
      buf.writeln('tmux new -s mc "java @user_jvm_args.txt -jar quilt-server-launch.jar nogui"');
      break;
    case MinecraftModLoader.paper:
    case MinecraftModLoader.purpur:
    case MinecraftModLoader.spigot:
    case MinecraftModLoader.vanilla:
      buf.writeln('# ${loader.displayName} $ver の server.jar を配置して起動:');
      buf.writeln('tmux new -s mc "java @user_jvm_args.txt -jar server.jar nogui"');
      break;
  }
  buf.writeln();
  buf.writeln('# 外部公開 (ポート開放不要): playit エージェントを起動して発行アドレスを GameForge に登録');
  return buf.toString();
}

/// Generates a Windows batch launcher supporting Forge/NeoForge `win_args.txt` and standard jars.
String buildWindowsStartBat({
  required MinecraftModLoader loader,
  required JavaRuntimeVersion javaVersion,
  required String mcVersion,
  required int minMb,
  required int maxMb,
  String javaPath = 'java',
}) {
  final ver = mcVersion.trim().isEmpty ? '1.21.4' : mcVersion.trim();
  final jp = javaPath.trim().isEmpty ? 'java' : javaPath.trim();
  final buf = StringBuffer();
  buf.writeln('@echo off');
  buf.writeln('chcp 65001 >nul');
  buf.writeln('title GameForge ${loader.displayName} $ver (${javaVersion.label} / ${minMb}M-${maxMb}M)');
  buf.writeln('set JAVA_CMD=$jp');
  buf.writeln('if exist run.bat (');
  buf.writeln('  call run.bat nogui');
  buf.writeln('  goto :eof');
  buf.writeln(')');
  if (loader == MinecraftModLoader.forge || loader == MinecraftModLoader.neoforge) {
    buf.writeln('for /f "delims=" %%F in (\'dir /b /s libraries\\*\\win_args.txt 2^>nul\') do (');
    buf.writeln('  "%JAVA_CMD%" @user_jvm_args.txt @"%%F" nogui');
    buf.writeln('  goto :eof');
    buf.writeln(')');
  }
  buf.writeln('"%JAVA_CMD%" @user_jvm_args.txt -jar server.jar nogui');
  return buf.toString();
}
