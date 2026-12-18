package com.cue.cue

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.exp
import kotlin.math.sqrt

/** One cancellable turn at a time. Never write mic samples to a file. */
class Rehearsal(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "cue/rehearsal")
    private val main = Handler(Looper.getMainLooper())
    private val voice = SupertonicOnnx(context)
    private val recordingLock = Any()
    private var recording: AudioRecord? = null
    private var pending: MethodChannel.Result? = null
    @Volatile private var generation = 0

    init {
        channel.setMethodCallHandler { call, result ->
            // Preparation and queries must not interrupt a listening or speaking turn.
            when (call.method) {
                "supports" -> {
                    result.success(call.arguments == "supertonic-onnx" && SupertonicOnnx.supported())
                    return@setMethodCallHandler
                }
                "modelDirectory" -> {
                    val dir = File(context.noBackupFilesDir, "voice-supertonic-w8")
                    if (dir.isDirectory || dir.mkdirs()) result.success(dir.absolutePath)
                    else result.error("storage", null, null)
                    return@setMethodCallHandler
                }
                "prepare" -> {
                    val text = call.argument<String>("text").orEmpty()
                    val selected = call.argument<String>("voice") ?: "M1"
                    voice.prepare(text, selected) { ok ->
                        if (ok) result.success(null) else result.error("unavailable", null, null)
                    }
                    return@setMethodCallHandler
                }
                "stop" -> {
                    stop()
                    result.success(null)
                    return@setMethodCallHandler
                }
                "speak", "listen" -> Unit
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            cancelTurn()
            val token = generation
            pending = result
            when (call.method) {
                "speak" -> {
                    val text = call.argument<String>("text").orEmpty()
                    val selected = call.argument<String>("voice") ?: "M1"
                    voice.play(text, selected) { ok -> finish(token, if (ok) null else "unavailable") }
                }
                "listen" -> listen(
                    token,
                    call.argument<Int>("silenceMs") ?: 1500,
                    call.argument<Number>("turnId"),
                )
            }
        }
    }

    @SuppressLint("MissingPermission") // Requested in the reading screen before a listening turn.
    private fun listen(token: Int, silence: Int, turnId: Number?) {
        Thread {
            var recorder: AudioRecord? = null
            var failure: String? = null
            try {
                val rate = 16000
                val inputChannel = AudioFormat.CHANNEL_IN_MONO
                val format = AudioFormat.ENCODING_PCM_16BIT
                val size = AudioRecord.getMinBufferSize(rate, inputChannel, format)
                require(size > 0)
                val input = AudioRecord(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    rate, inputChannel, format, maxOf(size, 4096),
                )
                recorder = input
                synchronized(recordingLock) {
                    check(generation == token)
                    input.startRecording()
                    check(input.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                    recording = input
                }

                val samples = ShortArray(480)
                var noise = 0.0025
                var stableFloor: Double? = null
                var candidateSum = 0.0
                var candidateSquares = 0.0
                var candidateDuration = 0.0
                var onsetMs = 0.0
                var resumedMs = 0.0
                var quietMs = 0.0
                var detected = false
                var nextSilenceCheck = 0L
                var silencedSince: Long? = null
                audio@ while (generation == token) {
                    val count = input.read(samples, 0, samples.size)
                    check(count > 0)
                    val now = SystemClock.elapsedRealtime()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && now >= nextSilenceCheck) {
                        nextSilenceCheck = now + 250
                        val silenced = try {
                            input.activeRecordingConfiguration?.isClientSilenced == true
                        } catch (_: Exception) {
                            false
                        }
                        if (silenced) {
                            if (silencedSince == null) silencedSince = now
                            if (now - silencedSince >= 500) {
                                failure = "microphone_silenced"
                                break
                            }
                        } else {
                            silencedSince = null
                        }
                    }
                    if (silencedSince != null) {
                        onsetMs = 0.0
                        resumedMs = 0.0
                        continue
                    }

                    // Short blocks make onset independent of read size and reject isolated clicks.
                    var offset = 0
                    while (offset < count) {
                        val length = minOf(rate / 100, count - offset)
                        var sum = 0.0
                        var squares = 0.0
                        var peakSquare = 0.0
                        for (i in offset until offset + length) {
                            val sample = samples[i].toDouble() / 32768
                            val square = sample * sample
                            sum += sample
                            squares += square
                            peakSquare = maxOf(peakSquare, square)
                        }
                        // Remove DC and the strongest single sample before estimating RMS.
                        val mean = sum / length
                        val rms = sqrt(maxOf(0.0, (squares - peakSquare) / length - mean * mean))
                        val durationMs = length * 1000.0 / rate
                        val threshold = stableFloor?.let { maxOf(0.006, minOf(0.035, it * 1.35)) }
                            ?: maxOf(0.006, minOf(0.035, noise * 2.5))
                        if (rms >= threshold) {
                            onsetMs = minOf(200.0, onsetMs + durationMs)
                            if (!detected) {
                                candidateSum += rms * durationMs
                                candidateSquares += rms * rms * durationMs
                                candidateDuration += durationMs
                                if (onsetMs >= 90.0) {
                                    val meanLevel = candidateSum / candidateDuration
                                    val variance = maxOf(0.0, candidateSquares / candidateDuration - meanLevel * meanLevel)
                                    val variation = sqrt(variance) / maxOf(meanLevel, 0.000001)
                                    // Quiet, very steady input is often a fan or room noise.
                                    val steadyNoise = meanLevel < 0.02 && variation < 0.10
                                    if (!steadyNoise) {
                                        detected = true
                                        resumedMs = 30.0
                                        if (turnId != null) {
                                            main.post {
                                                if (generation == token) {
                                                    channel.invokeMethod("voiceDetected", mapOf("turnId" to turnId))
                                                }
                                            }
                                        }
                                    } else if (onsetMs >= 180.0) {
                                        stableFloor = meanLevel
                                        onsetMs = 0.0
                                        candidateSum = 0.0
                                        candidateSquares = 0.0
                                        candidateDuration = 0.0
                                    }
                                }
                            }
                            if (detected) {
                                resumedMs += durationMs
                                if (resumedMs >= 30.0) quietMs = 0.0 else quietMs += durationMs
                            }
                        } else {
                            onsetMs = maxOf(0.0, onsetMs - durationMs * 2)
                            resumedMs = 0.0
                            if (detected) {
                                quietMs += durationMs
                            } else if (onsetMs == 0.0) {
                                candidateSum = 0.0
                                candidateSquares = 0.0
                                candidateDuration = 0.0
                                val weight = 1 - exp(-durationMs / 500)
                                noise = (noise + weight * (rms - noise)).coerceIn(0.0005, 0.014)
                                stableFloor = stableFloor?.let { if (rms < it) it + weight * (rms - it) else it }
                            }
                        }
                        if (detected && quietMs >= maxOf(1, silence)) break@audio
                        offset += length
                    }
                }
            } catch (_: Exception) {
                failure = "microphone"
            } finally {
                synchronized(recordingLock) {
                    if (recording === recorder) recording = null
                    try {
                        if (recorder?.recordingState == AudioRecord.RECORDSTATE_RECORDING) recorder?.stop()
                    } catch (_: IllegalStateException) { }
                    recorder?.release()
                }
                main.post { finish(token, failure) }
            }
        }.start()
    }

    private fun finish(token: Int, error: String? = null) {
        if (token != generation) return
        val reply = pending ?: return
        pending = null
        if (error == null) reply.success(null) else reply.error(error, null, null)
    }

    private fun cancelTurn() {
        generation++
        synchronized(recordingLock) {
            try { recording?.stop() } catch (_: IllegalStateException) { }
        }
        voice.stopPlayback()
        val reply = pending
        pending = null
        reply?.error("cancelled", null, null)
    }

    fun stop() {
        cancelTurn()
        voice.cancelPreparation()
    }

    fun close() {
        stop()
        channel.setMethodCallHandler(null)
        voice.close()
    }
}
