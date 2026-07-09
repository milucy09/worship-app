package com.example.worship_team_chords

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val channelName = "worship_team_chords/offline_chord_analyzer"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            if (call.method != "analyze") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val audioPath = call.argument<String>("audioPath") ?: ""
            val songUid = call.argument<String>("songUid") ?: ""
            val key = call.argument<String>("key") ?: "D"
            val bpm = call.argument<Int>("bpm") ?: 72
            val beatsPerBar = call.argument<Int>("beatsPerBar") ?: 4

            if (audioPath.isBlank()) {
                result.error(
                    "NO_AUDIO_PATH",
                    "No audio path was provided.",
                    null
                )
                return@setMethodCallHandler
            }

            val mainHandler = Handler(Looper.getMainLooper())

            thread {
                try {
                    val analyzer = OfflineChordAnalyzer(applicationContext)

                    val response = analyzer.analyze(
                        audioPath = audioPath,
                        songUid = songUid,
                        key = key,
                        bpm = bpm,
                        beatsPerBar = beatsPerBar
                    )

                    mainHandler.post {
                        result.success(response)
                    }
                } catch (error: Throwable) {
                    mainHandler.post {
                        result.error(
                            "OFFLINE_ANALYZER_FAILED",
                            error.message ?: "Offline chord analyzer failed.",
                            error.stackTraceToString()
                        )
                    }
                }
            }
        }
    }
}