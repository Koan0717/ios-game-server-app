package dev.koan0717.gameforge_app

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "dev.koan0717.gameforge/android_server"
    }

    private var lastCpuTotal: Long = 0L
    private var lastCpuIdle: Long = 0L
    private var keepAwakeEnabled: Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> {
                        result.success(readDeviceInfo())
                    }
                    "setKeepAwake" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            try {
                                if (enabled) {
                                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                                } else {
                                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                                }
                                keepAwakeEnabled = enabled
                                result.success(true)
                            } catch (e: Throwable) {
                                result.error("KEEP_AWAKE_ERROR", e.message, null)
                            }
                        }
                    }
                    "startForegroundService" -> {
                        val title = call.argument<String>("title") ?: "GameForge サーバー稼働中"
                        val text = call.argument<String>("text") ?: "バックグラウンドで接続待機中です"
                        val intent = Intent(this, GameServerForegroundService::class.java).apply {
                            action = GameServerForegroundService.ACTION_START
                            putExtra(GameServerForegroundService.EXTRA_TITLE, title)
                            putExtra(GameServerForegroundService.EXTRA_TEXT, text)
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("SERVICE_ERROR", e.message, null)
                        }
                    }
                    "updateNotification" -> {
                        if (GameServerForegroundService.isRunning) {
                            val title = call.argument<String>("title") ?: "GameForge サーバー稼働中"
                            val text = call.argument<String>("text") ?: "バックグラウンドで接続待機中です"
                            val intent = Intent(this, GameServerForegroundService::class.java).apply {
                                action = GameServerForegroundService.ACTION_UPDATE
                                putExtra(GameServerForegroundService.EXTRA_TITLE, title)
                                putExtra(GameServerForegroundService.EXTRA_TEXT, text)
                            }
                            try {
                                startService(intent)
                            } catch (_: Throwable) {}
                        }
                        result.success(true)
                    }
                    "stopForegroundService" -> {
                        val intent = Intent(this, GameServerForegroundService::class.java).apply {
                            action = GameServerForegroundService.ACTION_STOP
                        }
                        try {
                            stopService(intent)
                        } catch (_: Throwable) {}
                        result.success(true)
                    }
                    "openBatteryOptimizationSettings" -> {
                        try {
                            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                            } else {
                                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Throwable) {
                            try {
                                val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                    data = Uri.parse("package:$packageName")
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(fallback)
                                result.success(true)
                            } catch (e: Throwable) {
                                result.error("SETTINGS_ERROR", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun readDeviceInfo(): Map<String, Any?> {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        am.getMemoryInfo(memInfo)

        val totalMb = (memInfo.totalMem / (1024L * 1024L)).toInt()
        val availMb = (memInfo.availMem / (1024L * 1024L)).toInt()

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val ignoringBattery = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm.isIgnoringBatteryOptimizations(packageName)
        } else {
            true
        }

        val thermalState = readThermalState(pm)
        val cpuCores = Runtime.getRuntime().availableProcessors()
        val cpuPercent = readCpuPercent()
        val cpuFreqMhz = readCpuFreqMhz()
        val cpuTempC = readCpuTempC()
        val (batteryTempC, batteryLevel, isCharging) = readBatteryInfo()
        val (storageTotalGb, storageFreeGb) = readStorageGb()

        val abi = if (Build.SUPPORTED_ABIS.isNotEmpty()) Build.SUPPORTED_ABIS[0] else "unknown"
        return mapOf(
            "isAndroid" to true,
            "isIos" to false,
            "sdkInt" to Build.VERSION.SDK_INT,
            "abi" to abi,
            "model" to Build.MODEL,
            "totalMemoryMb" to totalMb,
            "availMemoryMb" to availMb,
            "cpuCores" to cpuCores,
            "cpuPercent" to cpuPercent,
            "cpuFreqMhz" to cpuFreqMhz,
            "cpuTempC" to cpuTempC,
            "batteryTempC" to batteryTempC,
            "batteryLevel" to batteryLevel,
            "isCharging" to isCharging,
            "thermalState" to thermalState,
            "storageTotalGb" to storageTotalGb,
            "storageFreeGb" to storageFreeGb,
            "isIgnoringBatteryOptimizations" to ignoringBattery,
            "foregroundRunning" to GameServerForegroundService.isRunning,
            "keepAwakeEnabled" to keepAwakeEnabled,
        )
    }

    private fun readThermalState(pm: PowerManager): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return when (pm.currentThermalStatus) {
                PowerManager.THERMAL_STATUS_NONE -> "nominal"
                PowerManager.THERMAL_STATUS_LIGHT -> "fair"
                PowerManager.THERMAL_STATUS_MODERATE,
                PowerManager.THERMAL_STATUS_SEVERE -> "serious"
                PowerManager.THERMAL_STATUS_CRITICAL,
                PowerManager.THERMAL_STATUS_EMERGENCY,
                PowerManager.THERMAL_STATUS_SHUTDOWN -> "critical"
                else -> "nominal"
            }
        }
        return "nominal"
    }

    private fun readCpuPercent(): Double {
        return try {
            val line = File("/proc/stat").bufferedReader().use { it.readLine() } ?: return 0.0
            if (!line.startsWith("cpu ")) return 0.0
            val parts = line.trim().split(Regex("\\s+")).drop(1).mapNotNull { it.toLongOrNull() }
            if (parts.size < 4) return 0.0
            val idle = parts[3] + (parts.getOrNull(4) ?: 0L)
            val total = parts.sum()
            val pct = if (lastCpuTotal > 0L && total > lastCpuTotal) {
                val deltaTotal = (total - lastCpuTotal).toDouble()
                val deltaIdle = (idle - lastCpuIdle).coerceAtLeast(0L).toDouble()
                (((deltaTotal - deltaIdle) / deltaTotal) * 100.0).coerceIn(0.0, 100.0)
            } else {
                0.0
            }
            lastCpuTotal = total
            lastCpuIdle = idle
            pct
        } catch (_: Throwable) {
            0.0
        }
    }

    private fun readCpuFreqMhz(): Int {
        return try {
            val raw = File("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq").readText().trim()
            val khz = raw.toLongOrNull() ?: return 0
            (khz / 1000L).toInt()
        } catch (_: Throwable) {
            0
        }
    }

    private fun readCpuTempC(): Double? {
        try {
            for (i in 0..20) {
                val zoneDir = File("/sys/class/thermal/thermal_zone$i")
                if (!zoneDir.exists()) continue
                val typeFile = File(zoneDir, "type")
                val tempFile = File(zoneDir, "temp")
                if (!typeFile.canRead() || !tempFile.canRead()) continue
                val type = typeFile.readText().trim().lowercase()
                if (type.contains("cpu") || type.contains("soc") || type.contains("tsens") || type.contains("mtktscpu")) {
                    val rawVal = tempFile.readText().trim().toDoubleOrNull() ?: continue
                    val celsius = if (rawVal > 1000.0) rawVal / 1000.0 else if (rawVal > 200.0) rawVal / 10.0 else rawVal
                    if (celsius in 1.0..120.0) {
                        return Math.round(celsius * 10.0) / 10.0
                    }
                }
            }
        } catch (_: Throwable) {}
        return null
    }

    private fun readBatteryInfo(): Triple<Double?, Int, Boolean> {
        return try {
            val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            if (batteryIntent == null) {
                Triple(null, -1, false)
            } else {
                val tempTenths = batteryIntent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -1)
                val tempC = if (tempTenths > 0) Math.round((tempTenths / 10.0) * 10.0) / 10.0 else null
                val level = batteryIntent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                val scale = batteryIntent.getIntExtra(BatteryManager.EXTRA_SCALE, 100).coerceAtLeast(1)
                val pct = if (level >= 0) ((level * 100) / scale).coerceIn(0, 100) else -1
                val status = batteryIntent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
                    status == BatteryManager.BATTERY_STATUS_FULL
                Triple(tempC, pct, charging)
            }
        } catch (_: Throwable) {
            Triple(null, -1, false)
        }
    }

    private fun readStorageGb(): Pair<Double, Double> {
        return try {
            val stat = StatFs(filesDir.absolutePath)
            val gb = 1024.0 * 1024.0 * 1024.0
            val total = Math.round((stat.totalBytes / gb) * 10.0) / 10.0
            val free = Math.round((stat.availableBytes / gb) * 10.0) / 10.0
            Pair(total, free)
        } catch (_: Throwable) {
            Pair(0.0, 0.0)
        }
    }
}
