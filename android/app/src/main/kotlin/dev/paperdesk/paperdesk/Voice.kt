package dev.paperdesk.paperdesk

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import kotlin.concurrent.thread

/// The microphone and the voice of Android (lib/ai/voice/mic.dart and mouth.dart).
class Voice(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "paperdesk/voice")
    private var asked: MethodChannel.Result? = null
    private var recorder: AudioRecord? = null
    private var speaker: TextToSpeech? = null
    private var speaks = false
    private val waiting = mutableListOf<() -> Unit>()
    private val told = mutableMapOf<String, MethodChannel.Result>()
    private var count = 0

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> listen(result)
                "deaf" -> { deaf(); result.success(null) }
                "say" -> say(call.arguments as String, result)
                "hush" -> { waiting.clear(); speaker?.stop(); quiet(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun listen(result: MethodChannel.Result) {
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) return record(result)
        asked?.error("denied", null, null)
        asked = result
        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), ASK)
    }

    fun answered(request: Int, results: IntArray) {
        if (request != ASK) return
        val result = asked ?: return
        asked = null
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) record(result) else result.error("denied", null, null)
    }

    @SuppressLint("MissingPermission")
    private fun record(result: MethodChannel.Result) {
        deaf()
        val least = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val mic = try {
            AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, RATE))
        } catch (e: Exception) { null }
        if (mic == null || mic.state != AudioRecord.STATE_INITIALIZED) {
            mic?.release()
            return result.error("none", null, null)
        }
        recorder = mic
        mic.startRecording()
        thread {
            val piece = ShortArray(RATE / 10)
            while (recorder === mic) {
                val n = mic.read(piece, 0, piece.size)
                if (n < 0) {
                    activity.runOnUiThread { if (recorder === mic) { deaf(); channel.invokeMethod("gone", null) } }
                    break
                }
                val sound = FloatArray(n) { piece[it] / 32768f }
                activity.runOnUiThread { if (recorder === mic) channel.invokeMethod("sound", sound) }
            }
            mic.release()
        }
        result.success(null)
    }

    /// The thread above frees it.
    fun deaf() {
        val mic = recorder ?: return
        recorder = null
        try { mic.stop() } catch (e: IllegalStateException) { }
    }

    private fun say(text: String, result: MethodChannel.Result) {
        val go = {
            val name = "${count++}"
            told[name] = result
            if (speaker!!.speak(text, TextToSpeech.QUEUE_ADD, Bundle(), name) != TextToSpeech.SUCCESS) over(name)
        }
        if (speaks) return go()
        waiting += go
        if (speaker != null) return
        speaker = TextToSpeech(activity.applicationContext) { state ->
            activity.runOnUiThread {
                speaks = state == TextToSpeech.SUCCESS
                if (speaks && speaker!!.voice?.locale?.language != "en") speaker!!.language = Locale.US
                if (!speaks) speaker = null
                val all = waiting.toList()
                waiting.clear()
                if (speaks) all.forEach { it() } else result.error("none", "This device has no voice", null)
            }
        }.also {
            it.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(name: String) {}
                override fun onDone(name: String) = over(name)
                @Deprecated("Deprecated in Java")
                override fun onError(name: String) = over(name)
                override fun onStop(name: String, interrupted: Boolean) = over(name)
            })
        }
    }

    private fun over(name: String) { activity.runOnUiThread { told.remove(name)?.success(null) } }

    private fun quiet() {
        val all = told.values.toList()
        told.clear()
        all.forEach { it.success(null) }
    }

    fun close() {
        deaf()
        speaker?.shutdown()
        speaker = null
        speaks = false
    }

    private companion object {
        const val ASK = 4712
        const val RATE = 16000
    }
}
