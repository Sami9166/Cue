package com.cue.cue

import android.content.Context
import android.os.Handler
import android.os.Looper
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.FloatBuffer
import java.util.concurrent.Executors

/** Local PP-OCRv5 inference. Sessions are owned by the serial worker. */
class PaddleOcr(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val sessions = mutableMapOf<String, OrtSession>()

    private fun session(model: String): OrtSession = sessions.getOrPut(model) {
        require(model == "det" || model == "rec")
        val env = OrtEnvironment.getEnvironment()
        val bytes = context.assets.open("flutter_assets/assets/ocr/$model.onnx").use { it.readBytes() }
        OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(2)
            options.setInterOpNumThreads(1)
            env.createSession(bytes, options)
        }
    }

    fun handle(call: MethodCall, reply: MethodChannel.Result) {
        if (call.method != "run") { reply.notImplemented(); return }
        val model = call.argument<String>("model")
        val input = call.argument<FloatArray>("input")
        val dimensions = call.argument<List<Number>>("shape")
        if (model == null || input == null || dimensions == null || dimensions.size != 4) {
            reply.error("paddle_args", null, null); return
        }
        val shape = dimensions.map { it.toLong() }.toLongArray()
        worker.execute {
            try {
                require(shape.all { it > 0 } && shape.fold(1L) { a, b -> Math.multiplyExact(a, b) } == input.size.toLong())
                val env = OrtEnvironment.getEnvironment()
                val response = OnnxTensor.createTensor(env, FloatBuffer.wrap(input), shape).use { tensor ->
                    session(model).run(mapOf("x" to tensor)).use { result ->
                        val output = result[0] as OnnxTensor
                        val dims = output.info.shape
                        val buffer = output.floatBuffer
                        if (model == "det") {
                            val values = FloatArray(buffer.remaining())
                            buffer.get(values)
                            mapOf("shape" to dims.map { it.toInt() }, "values" to values)
                        } else {
                            require(dims.size == 3 && dims[0] == 1L)
                            val classes = dims[2].toInt()
                            val steps = dims[1].toInt()
                            require(classes > 0 && steps > 0 && buffer.remaining() == classes * steps)
                            val logits = FloatArray(buffer.remaining())
                            buffer.get(logits)
                            val tokens = IntArray(steps)
                            val scores = FloatArray(steps)
                            for (t in 0 until steps) {
                                val offset = t * classes
                                var best = 0
                                for (c in 1 until classes) if (logits[offset + c] > logits[offset + best]) best = c
                                tokens[t] = best
                                scores[t] = logits[offset + best]
                            }
                            mapOf("tokens" to tokens, "scores" to scores)
                        }
                    }
                }
                main.post { reply.success(response) }
            } catch (e: Exception) {
                main.post { reply.error("paddle_error", e.message, null) }
            } catch (e: LinkageError) {
                main.post { reply.error("paddle_error", e.message, null) }
            }
        }
    }

    fun close() {
        worker.execute { sessions.values.forEach { it.close() }; sessions.clear() }
        worker.shutdown()
    }
}
