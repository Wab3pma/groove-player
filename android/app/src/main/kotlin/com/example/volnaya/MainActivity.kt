package com.example.volnaya

import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    companion object {
        private val executor = Executors.newFixedThreadPool(3)
        private val mainHandler = Handler(Looper.getMainLooper())
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val appContext = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "volnaya/ytdlp").setMethodCallHandler { call, result ->
            val value = call.argument<String>("value")
            if (value == null || call.method !in listOf("search", "resolve", "download", "radio")) {
                result.notImplemented()
            } else {
                val directory = call.argument<String>("directory") ?: ""
                val start = call.argument<Int>("start") ?: 1
                val pageSize = call.argument<Int>("pageSize") ?: 20
                val client = call.argument<String>("client") ?: ""
                executor.execute {
                    try {
                        // Import both bridges under the same lock: another worker must
                        // not access a module while its first import is in progress.
                        val module = synchronized(Python::class.java) {
                            if (!Python.isStarted()) Python.start(AndroidPlatform(appContext))
                            Python.getInstance().getModule(
                                if (call.method == "radio") "radio_service" else "volnaya_ytdlp_bridge"
                            )
                        }
                        val response = if (call.method == "radio") {
                            module.callAttr("run_json", value).toString()
                        } else {
                            module.callAttr("execute", call.method, value, directory, start, pageSize, client).toString()
                        }
                        mainHandler.post { result.success(response) }
                    } catch (error: Exception) {
                        mainHandler.post { result.error("YTDLP_ERROR", error.message ?: error.toString(), null) }
                    }
                }
            }
        }
    }
}
