package com.utsav.research_reader

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Native Android MethodChannel bridge for Google AI Edge LiteRT-LM
 * (Gemma3-1B-IT quantized `.litertlm` / `.tflite`) on non-AICore Android
 * devices such as Samsung Galaxy Tab S10 FE.
 *
 * - Never bundles LLM weights in the APK; models live on-demand inside
 *   `context.filesDir/litert_models/`.
 * - Runs initialization and inference on a dedicated background thread pool.
 * - Auto-detects GPU vs. XNNPACK CPU backend safely.
 */
class LiteRtLmBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newSingleThreadExecutor()

    @Volatile
    private var engine: Engine? = null

    @Volatile
    private var activeBackendName: String = "uninitialized"

    @Volatile
    private var loadedModelPath: String? = null

    @Volatile
    private var lastError: String? = null

    private fun modelsDir(): File {
        val dir = File(context.filesDir, "litert_models")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun defaultModelFile(): File = File(modelsDir(), DEFAULT_MODEL_FILENAME)

    private fun findInstalledModelFile(): File? {
        val preferred = defaultModelFile()
        if (preferred.exists() && preferred.length() > 10_000_000L) return preferred
        val candidates = modelsDir().listFiles { f ->
            f.isFile &&
                (f.name.endsWith(".litertlm", ignoreCase = true) ||
                    f.name.endsWith(".task", ignoreCase = true) ||
                    f.name.endsWith(".tflite", ignoreCase = true)) &&
                f.length() > 10_000_000L
        }
        return candidates?.maxByOrNull { it.length() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> handleGetStatus(result)
            "getModelDir" -> result.success(modelsDir().absolutePath)
            "initialize" -> {
                val customPath = call.argument<String>("modelPath")
                handleInitialize(customPath, result)
            }
            "generate" -> {
                val prompt = call.argument<String>("prompt") ?: ""
                handleGenerate(prompt, result)
            }
            "deleteModel" -> handleDeleteModel(result)
            else -> result.notImplemented()
        }
    }

    private fun handleGetStatus(result: MethodChannel.Result) {
        val file = findInstalledModelFile()
        result.success(
            mapOf(
                "installed" to (file != null),
                "modelPath" to (file?.absolutePath ?: defaultModelFile().absolutePath),
                "modelName" to (file?.name ?: DEFAULT_MODEL_FILENAME),
                "sizeBytes" to (file?.length() ?: 0L),
                "initialized" to (engine != null),
                "backend" to activeBackendName,
                "error" to lastError,
            ),
        )
    }

    private fun handleInitialize(customPath: String?, result: MethodChannel.Result) {
        workerExecutor.execute {
            try {
                val file = if (!customPath.isNullOrBlank()) File(customPath) else findInstalledModelFile()
                if (file == null || !file.exists()) {
                    lastError = "Gemma 3 1B model file not downloaded yet."
                    postSuccess(
                        result,
                        mapOf(
                            "ok" to false,
                            "installed" to false,
                            "backend" to "none",
                            "error" to lastError,
                        ),
                    )
                    return@execute
                }

                if (engine != null && loadedModelPath == file.absolutePath) {
                    postSuccess(
                        result,
                        mapOf(
                            "ok" to true,
                            "installed" to true,
                            "backend" to activeBackendName,
                            "modelPath" to file.absolutePath,
                        ),
                    )
                    return@execute
                }

                closeEngineLocked()

                // Auto-detect GPU backend first, falling back cleanly to XNNPACK CPU
                var initializedEngine: Engine? = null
                var chosenBackend = "XNNPACK CPU"
                var gpuFailure: String? = null

                try {
                    val gpuEngine = Engine(
                        EngineConfig(
                            modelPath = file.absolutePath,
                            backend = Backend.GPU(),
                        ),
                    )
                    gpuEngine.initialize()
                    initializedEngine = gpuEngine
                    chosenBackend = "GPU"
                } catch (e: Throwable) {
                    gpuFailure = e.localizedMessage
                }

                if (initializedEngine == null) {
                    val cpuEngine = Engine(
                        EngineConfig(
                            modelPath = file.absolutePath,
                            backend = Backend.CPU(),
                        ),
                    )
                    cpuEngine.initialize()
                    initializedEngine = cpuEngine
                    chosenBackend = "XNNPACK CPU"
                }

                engine = initializedEngine
                loadedModelPath = file.absolutePath
                activeBackendName = chosenBackend
                lastError = null

                postSuccess(
                    result,
                    mapOf(
                        "ok" to true,
                        "installed" to true,
                        "backend" to chosenBackend,
                        "gpuFallbackNote" to gpuFailure,
                        "modelPath" to file.absolutePath,
                    ),
                )
            } catch (t: Throwable) {
                closeEngineLocked()
                lastError = t.localizedMessage ?: t.toString()
                postSuccess(
                    result,
                    mapOf(
                        "ok" to false,
                        "installed" to (findInstalledModelFile() != null),
                        "backend" to "error",
                        "error" to lastError,
                    ),
                )
            }
        }
    }

    private fun handleGenerate(prompt: String, result: MethodChannel.Result) {
        if (prompt.isBlank()) {
            result.success(mapOf("ok" to false, "error" to "Empty prompt"))
            return
        }
        workerExecutor.execute {
            try {
                if (engine == null) {
                    val file = findInstalledModelFile()
                    if (file == null) {
                        postSuccess(
                            result,
                            mapOf("ok" to false, "error" to "LiteRT-LM model not installed"),
                        )
                        return@execute
                    }
                    // Lazy init with CPU fallback
                    val loaded = try {
                        Engine(EngineConfig(modelPath = file.absolutePath, backend = Backend.GPU())).also {
                            it.initialize()
                            activeBackendName = "GPU"
                        }
                    } catch (_: Throwable) {
                        Engine(EngineConfig(modelPath = file.absolutePath, backend = Backend.CPU())).also {
                            it.initialize()
                            activeBackendName = "XNNPACK CPU"
                        }
                    }
                    engine = loaded
                    loadedModelPath = file.absolutePath
                }

                val currentEngine = engine
                if (currentEngine == null) {
                    postSuccess(result, mapOf("ok" to false, "error" to "Engine not initialized"))
                    return@execute
                }

                val bounded = if (prompt.length > 1800) prompt.substring(0, 1800) else prompt
                val output = currentEngine.createConversation().use { conversation ->
                    conversation.sendMessage(bounded).toString()
                }
                val cleaned = output.trim()
                postSuccess(
                    result,
                    mapOf(
                        "ok" to cleaned.isNotEmpty(),
                        "text" to cleaned,
                        "backend" to activeBackendName,
                    ),
                )
            } catch (t: Throwable) {
                lastError = t.localizedMessage ?: t.toString()
                postSuccess(
                    result,
                    mapOf(
                        "ok" to false,
                        "error" to lastError,
                        "backend" to activeBackendName,
                    ),
                )
            }
        }
    }

    private fun handleDeleteModel(result: MethodChannel.Result) {
        workerExecutor.execute {
            closeEngineLocked()
            val dir = modelsDir()
            dir.listFiles()?.forEach { it.delete() }
            lastError = null
            postSuccess(result, mapOf("ok" to true))
        }
    }

    private fun closeEngineLocked() {
        try {
            engine?.close()
        } catch (_: Throwable) {}
        engine = null
        loadedModelPath = null
        activeBackendName = "uninitialized"
    }

    private fun postSuccess(result: MethodChannel.Result, payload: Any?) {
        mainHandler.post { result.success(payload) }
    }

    fun dispose() {
        workerExecutor.execute { closeEngineLocked() }
        workerExecutor.shutdown()
    }

    companion object {
        const val DEFAULT_MODEL_FILENAME = "gemma3-1b-it-int4.litertlm"
    }
}
