package com.example.local_diffusion

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.os.Environment
import android.content.Intent
import android.provider.Settings
import android.os.Build
import android.os.Bundle
import java.util.concurrent.Executors

class MainActivity: FlutterActivity() {
    private val generationChannel = "local_diffusion/generation_service"
    private val megaBackupChannel = "local_diffusion/mega_backup"
    private val platformInfoChannel = "local_diffusion/platform_info"

    private external fun nativeEnumerateNnapiDevices(): String
    private external fun nativeBenchmarkNnapiConv2d(): String
    private external fun nativeBenchmarkNnapiDiffusionBlocks(): String
    private val nnapiBenchmarkExecutor = Executors.newSingleThreadExecutor()

    companion object {
        init {
            System.loadLibrary("nnapi_probe")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, platformInfoChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "androidApiLevel" -> result.success(Build.VERSION.SDK_INT)
                    "nnapiDevices" -> {
                        try {
                            result.success(nativeEnumerateNnapiDevices())
                        } catch (error: Throwable) {
                            result.error(
                                "NNAPI_PROBE_FAILED",
                                error.message ?: error.javaClass.simpleName,
                                null
                            )
                        }
                    }
                    "nnapiConv2dBenchmark" -> {
                        nnapiBenchmarkExecutor.execute {
                            try {
                                val report = nativeBenchmarkNnapiConv2d()
                                runOnUiThread { result.success(report) }
                            } catch (error: Throwable) {
                                runOnUiThread {
                                    result.error(
                                        "NNAPI_BENCHMARK_FAILED",
                                        error.message ?: error.javaClass.simpleName,
                                        null
                                    )
                                }
                            }
                        }
                    }
                    "nnapiDiffusionBlockSuite" -> {
                        nnapiBenchmarkExecutor.execute {
                            try {
                                val report = nativeBenchmarkNnapiDiffusionBlocks()
                                runOnUiThread { result.success(report) }
                            } catch (error: Throwable) {
                                runOnUiThread {
                                    result.error(
                                        "NNAPI_BLOCK_SUITE_FAILED",
                                        error.message ?: error.javaClass.simpleName,
                                        null
                                    )
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, generationChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        try {
                            val serviceIntent = Intent(
                                this,
                                GenerationForegroundService::class.java
                            ).apply {
                                action = GenerationForegroundService.ACTION_START
                            }

                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(serviceIntent)
                            } else {
                                startService(serviceIntent)
                            }
                            result.success(true)
                        } catch (error: Exception) {
                            result.error(
                                "GENERATION_SERVICE_START_FAILED",
                                error.message ?: "Could not start generation service",
                                null
                            )
                        }
                    }

                    "stop" -> {
                        try {
                            stopService(
                                Intent(this, GenerationForegroundService::class.java)
                            )
                            result.success(true)
                        } catch (error: Exception) {
                            result.error(
                                "GENERATION_SERVICE_STOP_FAILED",
                                error.message ?: "Could not stop generation service",
                                null
                            )
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, megaBackupChannel)
            .setMethodCallHandler { call, result ->
                val appContext = applicationContext
                when (call.method) {
                    "getState" -> result.success(MegaCloudBackupManager.getState(appContext))
                    "login" -> {
                        val email = call.argument<String>("email").orEmpty()
                        val password = call.argument<String>("password").orEmpty()
                        MegaCloudBackupManager.login(appContext, email, password) { success, message ->
                            result.success(mapOf("success" to success, "message" to message))
                        }
                    }
                    "logout" -> MegaCloudBackupManager.logout(appContext) { success, message ->
                        result.success(mapOf("success" to success, "message" to message))
                    }
                    "setBackupEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val saved = MegaCloudBackupManager.setBackupEnabled(appContext, enabled)
                        result.success(mapOf(
                            "success" to saved,
                            "message" to if (saved) null else "Sign in to MEGA before enabling cloud backup."
                        ))
                    }
                    "setWifiOnly" -> {
                        MegaCloudBackupManager.setWifiOnly(
                            appContext,
                            call.argument<Boolean>("enabled") ?: true
                        )
                        result.success(true)
                    }
                    "setAllowMobileData" -> {
                        MegaCloudBackupManager.setAllowMobileData(
                            appContext,
                            call.argument<Boolean>("enabled") ?: false
                        )
                        result.success(true)
                    }
                    "enqueueImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("fileName").orEmpty()
                        val id = call.argument<String>("itemId").orEmpty()
                        if (bytes == null) {
                            result.success(mapOf("queued" to false, "reason" to "No image data was supplied."))
                        } else {
                            result.success(MegaCloudBackupManager.enqueueImage(appContext, bytes, name, id))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            if (!Environment.isExternalStorageManager()) {
                val intent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                startActivity(intent)
            }
        }
    }
}
