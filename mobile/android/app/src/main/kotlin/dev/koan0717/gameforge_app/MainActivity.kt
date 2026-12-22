package dev.koan0717.gameforge_app

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "dev.koan0717.gameforge/android_server"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> {
                        result.success(readDeviceInfo())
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

    private fun readDeviceInfo(): Map<String, Any> {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        am.getMemoryInfo(memInfo)

        val totalMb = (memInfo.totalMem / (1024L * 1024L)).toInt()
        val availMb = (memInfo.availMem / (1024L * 1024L)).toInt()

        val ignoringBattery = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            pm.isIgnoringBatteryOptimizations(packageName)
        } else {
            true
        }

        val abi = if (Build.SUPPORTED_ABIS.isNotEmpty()) Build.SUPPORTED_ABIS[0] else "unknown"
        return mapOf(
            "isAndroid" to true,
            "sdkInt" to Build.VERSION.SDK_INT,
            "abi" to abi,
            "model" to Build.MODEL,
            "totalMemoryMb" to totalMb,
            "availMemoryMb" to availMb,
            "isIgnoringBatteryOptimizations" to ignoringBattery,
            "foregroundRunning" to GameServerForegroundService.isRunning,
        )
    }
}
