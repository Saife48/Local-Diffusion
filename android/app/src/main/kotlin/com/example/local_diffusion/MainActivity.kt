package com.example.local_diffusion

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.os.Environment
import android.content.Intent
import android.provider.Settings
import android.os.Build
import android.os.Bundle

class MainActivity: FlutterActivity() {
    private val generationChannel = "local_diffusion/generation_service"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
