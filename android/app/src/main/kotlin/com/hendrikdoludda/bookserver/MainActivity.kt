package com.hendrikdoludda.bookserver

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// audio_service keeps the Flutter engine, so an audiobook plays on once the activity is gone.
class MainActivity : AudioServiceActivity() {
    private var audioFocus: MethodChannel? = null
    private var focusRequest: AudioFocusRequest? = null

    private val audioManager: AudioManager
        get() = getSystemService(Context.AUDIO_SERVICE) as AudioManager

    // libmpv plays its sound without asking Android for the audio focus, so the player asks here
    // and pauses when another app takes it.
    private val onFocusChange = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS ||
            change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
        ) {
            audioFocus?.invokeMethod("lost", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioFocus = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "bookserver/audio_focus",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "request" -> {
                        requestFocus()
                        result.success(null)
                    }
                    "abandon" -> {
                        abandonFocus()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        audioFocus?.setMethodCallHandler(null)
        audioFocus = null
        abandonFocus()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestFocus() {
        abandonFocus()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                .setOnAudioFocusChangeListener(onFocusChange)
                .build()
            focusRequest = request
            audioManager.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                onFocusChange,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN,
            )
        }
    }

    private fun abandonFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            focusRequest = null
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(onFocusChange)
        }
    }
}
