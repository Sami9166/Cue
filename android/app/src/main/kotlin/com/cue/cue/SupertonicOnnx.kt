package com.cue.cue

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.io.File
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.text.Normalizer
import java.util.Random
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.ceil
import org.json.JSONArray
import org.json.JSONObject

/** Runs the downloaded Supertonic ONNX graphs on a single cancellable worker. */
class SupertonicOnnx(context: Context) {
    companion object {
        private const val RATE = 44100
        private const val STEPS = 8
        private const val SPEED = 1.05f
        private const val MAX_PREPARE_TEXT = 8192
        private val VOICES = setOf("M1", "F1", "M2", "F2", "M3", "F3")

        fun supported(): Boolean {
            if (Build.SUPPORTED_ABIS.none { it == "arm64-v8a" || it == "x86_64" }) return false
            return try {
                OrtEnvironment.getEnvironment()
                true
            } catch (_: LinkageError) {
                false
            } catch (_: Exception) {
                false
            }
        }
    }

    private val root = File(context.noBackupFilesDir, "voice-supertonic-w8")
    private val worker = Executors.newSingleThreadExecutor()
    private val audioWriter = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val generation = AtomicInteger()
    private val outputLock = Any()
    private var track: AudioTrack? = null
    @Volatile private var closed = false
    private data class Phrase(val text: String, val voice: String)
    private data class Prepared(val phrase: Phrase, val chunk: String, val samples: FloatArray)
    private class Preparation(
        val phrase: Phrase,
        val ticket: Int,
        val callbacks: MutableList<(Boolean) -> Unit>,
    )
    private val preparationLock = Any()
    private val preparationGeneration = AtomicInteger()
    // At most one first chunk is retained. Playback consumes it only for an exact match.
    private var prepared: Prepared? = null
    private var preparation: Preparation? = null
    // These are accessed only on the worker.
    private var models: Models? = null

    private class Models(
        val duration: OrtSession,
        val encoder: OrtSession,
        val vector: OrtSession,
        val vocoder: OrtSession,
        val index: IntArray,
        val baseChunk: Int,
        val compression: Int,
        val latentDim: Int,
    ) : AutoCloseable {
        override fun close() {
            duration.close()
            encoder.close()
            vector.close()
            vocoder.close()
        }
    }

    private val env get() = OrtEnvironment.getEnvironment()

    private fun load(): Models {
        models?.let { return it }
        val dir = File(root, "onnx")
        val config = JSONObject(File(dir, "tts.json").readText())
        val ae = config.getJSONObject("ae")
        val ttl = config.getJSONObject("ttl")
        require(ae.getInt("sample_rate") == RATE)
        val base = ae.getInt("base_chunk_size")
        val compression = ttl.getInt("chunk_compress_factor")
        val dimension = ttl.getInt("latent_dim")
        require(base > 0 && compression > 0 && dimension > 0)
        val indexJson = JSONArray(File(dir, "unicode_indexer.json").readText())
        require(indexJson.length() == 65536)
        val index = IntArray(indexJson.length()) { indexJson.getInt(it) }
        val opened = mutableListOf<OrtSession>()
        try {
            OrtSession.SessionOptions().use { options ->
                options.setIntraOpNumThreads(4)
                options.setInterOpNumThreads(1)
                for (name in listOf("duration_predictor", "text_encoder", "vector_estimator", "vocoder")) {
                    opened.add(env.createSession(File(dir, name + ".onnx").absolutePath, options))
                }
            }
            return Models(opened[0], opened[1], opened[2], opened[3], index, base, compression, dimension)
                .also { models = it }
        } catch (error: Throwable) {
            opened.forEach { it.close() }
            throw error
        }
    }

    private fun floats(data: FloatArray, vararg shape: Long): OnnxTensor =
        OnnxTensor.createTensor(env, FloatBuffer.wrap(data), shape)

    private fun styleTensor(style: JSONObject, name: String): OnnxTensor {
        val value = style.getJSONObject(name)
        val dims = value.getJSONArray("dims")
        val shape = LongArray(dims.length()) { dims.getLong(it) }
        val size = shape.fold(1L) { a, b -> Math.multiplyExact(a, b) }
        require(size in 1..1_000_000 && shape[0] == 1L)
        val data = FloatArray(size.toInt())
        var pos = 0
        fun flatten(node: JSONArray) {
            for (i in 0 until node.length()) {
                when (val item = node.get(i)) {
                    is JSONArray -> flatten(item)
                    is Number -> {
                        require(pos < data.size)
                        data[pos++] = item.toFloat()
                    }
                    else -> error("Invalid voice style")
                }
            }
        }
        flatten(value.getJSONArray("data"))
        require(pos == data.size)
        return OnnxTensor.createTensor(env, FloatBuffer.wrap(data), shape)
    }

    private fun preprocess(raw: String): String {
        val normalized = Normalizer.normalize(raw, Normalizer.Form.NFKD)
        val cleaned = StringBuilder()
        var i = 0
        while (i < normalized.length) {
            val cp = Character.codePointAt(normalized, i)
            i += Character.charCount(cp)
            val emoji = cp in 0x1F600..0x1F64F || cp in 0x1F300..0x1F5FF ||
                cp in 0x1F680..0x1F6FF || cp in 0x1F700..0x1F77F ||
                cp in 0x1F780..0x1F7FF || cp in 0x1F800..0x1F8FF ||
                cp in 0x1F900..0x1F9FF || cp in 0x1FA00..0x1FA6F ||
                cp in 0x1FA70..0x1FAFF || cp in 0x2600..0x26FF ||
                cp in 0x2700..0x27BF || cp in 0x1F1E6..0x1F1FF
            if (!emoji && cp <= 0xFFFF) cleaned.append(cp.toChar())
        }
        var text = cleaned.toString()
        val replacements = mapOf(
            "–" to "-", "‑" to "-", "—" to "-", "_" to " ",
            "“" to "\"", "”" to "\"", "‘" to "'", "’" to "'", "´" to "'", "\u0060" to "'",
            "[" to " ", "]" to " ", "|" to " ", "/" to " ", "#" to " ",
            "→" to " ", "←" to " ", "♥" to "", "☆" to "", "♡" to "", "©" to "", "\\" to "",
            "@" to " at ", "e.g.," to "for example, ", "i.e.," to "that is, ",
        )
        for ((from, to) in replacements) text = text.replace(from, to)
        text = text.replace(Regex("\\s+"), " ").trim()
            .replace(Regex(" ([,.!?;:'])"), "$1")
        while (text.contains("\"\"")) text = text.replace("\"\"", "\"")
        while (text.contains("''")) text = text.replace("''", "'")
        if (text.isNotEmpty() && text.last() !in ".!?;:,'\")]}…。」』】〉》›»") text += "."
        return "<ko>" + text + "</ko>"
    }

    // Keep each model invocation short, including inputs without sentence punctuation.
    private fun chunks(text: String): List<String> {
        val result = mutableListOf<String>()
        var rest = text.trim()
        while (rest.length > 120) {
            var end = (119 downTo 39).firstOrNull { rest[it] in ".!?。！？" }
                ?.plus(1) ?: rest.lastIndexOf(' ', 120)
            if (end < 40) end = 120
            if (Character.isHighSurrogate(rest[end - 1])) end--
            result.add(rest.substring(0, end).trim())
            rest = rest.substring(end).trim()
        }
        if (rest.isNotEmpty()) result.add(rest)
        return result
    }

    private fun synthesize(
        text: String, style: JSONObject, m: Models, cancelled: () -> Boolean,
    ): FloatArray {
        check(!cancelled())
        val input = preprocess(text)
        require(input.length > 9)
        val ids = LongArray(input.length) { m.index[input[it].code].toLong() }
        val mask = FloatArray(ids.size) { 1f }
        OnnxTensor.createTensor(env, LongBuffer.wrap(ids), longArrayOf(1, ids.size.toLong())).use { textIds ->
            floats(mask, 1, 1, ids.size.toLong()).use { textMask ->
                styleTensor(style, "style_dp").use { styleDp ->
                    styleTensor(style, "style_ttl").use { styleTtl ->
                        val duration = m.duration.run(mapOf(
                            "text_ids" to textIds, "style_dp" to styleDp, "text_mask" to textMask,
                        )).use { (it[0] as OnnxTensor).floatBuffer.get() / SPEED }
                        require(duration.isFinite() && duration > 0f && duration <= 60f)
                        val chunk = m.baseChunk * m.compression
                        val sampleCount = (duration * RATE).toInt()
                        val latentLength = ceil(sampleCount.toDouble() / chunk).toInt()
                        require(latentLength > 0)
                        val latentDim = m.latentDim * m.compression
                        val random = Random(42)
                        val noise = FloatArray(latentDim * latentLength) { random.nextGaussian().toFloat() }
                        m.encoder.run(mapOf(
                            "text_ids" to textIds, "style_ttl" to styleTtl, "text_mask" to textMask,
                        )).use { embedding ->
                            floats(FloatArray(latentLength) { 1f }, 1, 1, latentLength.toLong()).use { latentMask ->
                                floats(floatArrayOf(STEPS.toFloat()), 1).use { totalSteps ->
                                    var latent = floats(noise, 1, latentDim.toLong(), latentLength.toLong())
                                    var owner: OrtSession.Result? = null
                                    try {
                                        for (step in 0 until STEPS) {
                                            check(!cancelled())
                                            floats(floatArrayOf(step.toFloat()), 1).use { current ->
                                                val next = m.vector.run(mapOf(
                                                    "noisy_latent" to latent,
                                                    "text_emb" to (embedding[0] as OnnxTensor),
                                                    "style_ttl" to styleTtl,
                                                    "text_mask" to textMask,
                                                    "latent_mask" to latentMask,
                                                    "current_step" to current,
                                                    "total_step" to totalSteps,
                                                ))
                                                owner?.close() ?: latent.close()
                                                owner = next
                                                latent = next[0] as OnnxTensor
                                            }
                                        }
                                        check(!cancelled())
                                        return m.vocoder.run(mapOf("latent" to latent)).use { result ->
                                            val wave = (result[0] as OnnxTensor).floatBuffer
                                            val count = minOf(sampleCount, wave.remaining())
                                            require(count > 0)
                                            FloatArray(count).also { wave.get(it) }
                                        }
                                    } finally {
                                        owner?.close() ?: latent.close()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private fun valid(text: String, voice: String) = text.isNotBlank() && voice in VOICES

    private fun complete(callbacks: List<(Boolean) -> Unit>, ok: Boolean) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            callbacks.forEach { it(ok) }
        } else {
            main.post { callbacks.forEach { it(ok) } }
        }
    }

    /** Prepare the first chunk without changing the current playback or microphone turn. */
    fun prepare(text: String, voice: String, done: (Boolean) -> Unit) {
        if (closed || !valid(text, voice) || text.length > MAX_PREPARE_TEXT) {
            done(false)
            return
        }
        val phrase = Phrase(text, voice)
        val request: Preparation
        val displaced: List<(Boolean) -> Unit>
        synchronized(preparationLock) {
            if (prepared?.phrase == phrase) {
                done(true)
                return
            }
            val active = preparation
            if (active?.phrase == phrase) {
                active.callbacks.add(done)
                return
            }
            displaced = active?.callbacks?.toList() ?: emptyList()
            prepared = null
            request = Preparation(phrase, preparationGeneration.incrementAndGet(), mutableListOf(done))
            preparation = request
        }
        complete(displaced, false)
        worker.execute {
            var chunk: String? = null
            var samples: FloatArray? = null
            val cancelled = { preparationGeneration.get() != request.ticket }
            try {
                check(!cancelled())
                val first = chunks(text).firstOrNull() ?: error("Empty phrase")
                chunk = first
                val m = load()
                check(!cancelled())
                val style = JSONObject(File(root, "voice_styles/" + voice + ".json").readText())
                samples = synthesize(first, style, m, cancelled)
                check(!cancelled())
            } catch (_: Exception) {
                samples = null
            } catch (_: LinkageError) {
                samples = null
            } catch (_: OutOfMemoryError) {
                samples = null
            }
            val callbacks: List<(Boolean) -> Unit>
            val ready: Boolean
            synchronized(preparationLock) {
                if (preparation !== request) return@execute
                ready = !cancelled() && chunk != null && samples != null
                if (ready) prepared = Prepared(phrase, chunk!!, samples!!)
                preparation = null
                callbacks = request.callbacks.toList()
            }
            main.post {
                val current = ready && preparationGeneration.get() == request.ticket
                callbacks.forEach { it(current) }
            }
        }
    }

    /** Cancel pending preparation and discard the cached chunk on an explicit stop. */
    fun cancelPreparation() {
        val callbacks = synchronized(preparationLock) {
            preparationGeneration.incrementAndGet()
            prepared = null
            val active = preparation
            preparation = null
            active?.callbacks?.toList() ?: emptyList()
        }
        complete(callbacks, false)
    }

    fun play(text: String, voice: String, done: (Boolean) -> Unit) {
        stopPlayback()
        if (closed || !valid(text, voice)) {
            done(false)
            return
        }
        val ticket = generation.get()
        worker.execute {
            var output: AudioTrack? = null
            var ok = false
            try {
                if (generation.get() != ticket) return@execute
                val m = load()
                val style = JSONObject(File(root, "voice_styles/" + voice + ".json").readText())
                if (generation.get() != ticket) return@execute
                val minBuffer = AudioTrack.getMinBufferSize(
                    RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_FLOAT,
                )
                check(minBuffer > 0)
                val speaker = AudioTrack.Builder()
                    .setAudioAttributes(AudioAttributes.Builder()
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .setUsage(AudioAttributes.USAGE_MEDIA).build())
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                        .setEncoding(AudioFormat.ENCODING_PCM_FLOAT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(maxOf(RATE, minBuffer)).build()
                output = speaker
                synchronized(outputLock) {
                    if (generation.get() != ticket) return@execute
                    track = speaker
                    speaker.play()
                }
                val phrase = Phrase(text, voice)
                val cached = synchronized(preparationLock) {
                    prepared?.takeIf { it.phrase == phrase }?.also { prepared = null }
                }
                val cancelled = { generation.get() != ticket }
                var written = 0
                // Keep one write in flight while the model prepares the next chunk.
                var pending: java.util.concurrent.Future<Int>? = null
                try {
                    for ((index, chunk) in chunks(text).withIndex()) {
                        if (cancelled()) return@execute
                        val samples = if (index == 0 && cached != null && cached.chunk == chunk) cached.samples
                            else synthesize(chunk, style, m, cancelled)
                        written += pending?.get() ?: 0
                        if (cancelled()) return@execute
                        pending = audioWriter.submit<Int> {
                            var offset = 0
                            while (offset < samples.size && !cancelled()) {
                                val count = speaker.write(
                                    samples, offset, minOf(2048, samples.size - offset), AudioTrack.WRITE_BLOCKING,
                                )
                                check(count > 0)
                                offset += count
                            }
                            offset
                        }
                    }
                } finally {
                    // Do not release the track while another thread is writing to it.
                    written += pending?.get() ?: 0
                }
                val deadline = SystemClock.elapsedRealtime() + 5000
                while (generation.get() == ticket && speaker.playbackHeadPosition < written &&
                    SystemClock.elapsedRealtime() < deadline) Thread.sleep(10)
                ok = written > 0 && speaker.playbackHeadPosition >= written
            } catch (_: Exception) {
                ok = false
            } catch (_: LinkageError) {
                ok = false
            } catch (_: OutOfMemoryError) {
                ok = false
            } finally {
                synchronized(outputLock) {
                    if (track === output) track = null
                    output?.release()
                }
                main.post { if (!closed && generation.get() == ticket) done(ok) }
            }
        }
    }

    fun stopPlayback() {
        generation.incrementAndGet()
        synchronized(outputLock) {
            track?.let { output ->
                try { output.pause(); output.flush() } catch (_: IllegalStateException) { }
            }
            track = null
        }
    }

    fun close() {
        if (closed) return
        closed = true
        stopPlayback()
        cancelPreparation()
        worker.execute { audioWriter.shutdown(); models?.close(); models = null }
        worker.shutdown()
    }
}
