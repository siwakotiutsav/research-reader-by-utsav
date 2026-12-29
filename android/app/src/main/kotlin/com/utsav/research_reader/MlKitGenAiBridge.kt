package com.utsav.research_reader

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.common.util.concurrent.FutureCallback
import com.google.common.util.concurrent.Futures
import com.google.mlkit.genai.common.DownloadCallback
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.rewriting.Rewriter
import com.google.mlkit.genai.rewriting.RewriterOptions
import com.google.mlkit.genai.rewriting.Rewriting
import com.google.mlkit.genai.rewriting.RewritingRequest
import com.google.mlkit.genai.rewriting.RewritingResult
import com.google.mlkit.genai.summarization.Summarization
import com.google.mlkit.genai.summarization.SummarizationRequest
import com.google.mlkit.genai.summarization.SummarizationResult
import com.google.mlkit.genai.summarization.Summarizer
import com.google.mlkit.genai.summarization.SummarizerOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Native Android bridge to Google ML Kit GenAI APIs (Summarization & Rewriting)
 * backed by system AICore / Gemini Nano. Zero LLM weights are bundled in the APK.
 *
 * Strictly bounds prompt length well below 1,024 tokens and catches BUSY / quota /
 * unavailable GenAiException errors gracefully so narration never blocks.
 */
class MlKitGenAiBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val bgExecutor = Executors.newSingleThreadExecutor()

    private var summarizer: Summarizer? = null
    private var rewriter: Rewriter? = null

    private fun getOrCreateSummarizer(): Summarizer {
        summarizer?.let { return it }
        val options = SummarizerOptions.builder(context)
            .setInputType(SummarizerOptions.InputType.ARTICLE)
            .setOutputType(SummarizerOptions.OutputType.ONE_BULLET)
            .setLanguage(SummarizerOptions.Language.ENGLISH)
            .build()
        return Summarization.getClient(options).also { summarizer = it }
    }

    private fun getOrCreateRewriter(): Rewriter {
        rewriter?.let { return it }
        val options = RewriterOptions.builder(context)
            .setOutputType(RewriterOptions.OutputType.REPHRASE)
            .setLanguage(RewriterOptions.Language.ENGLISH)
            .build()
        return Rewriting.getClient(options).also { rewriter = it }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkStatus" -> handleCheckStatus(result)
            "downloadFeature" -> handleDownloadFeature(result)
            "warmup" -> handleWarmup(result)
            "summarize" -> {
                val text = call.argument<String>("text") ?: ""
                handleSummarize(text, result)
            }
            "rewrite" -> {
                val text = call.argument<String>("text") ?: ""
                handleRewrite(text, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun mapStatusCode(code: Int): String = when (code) {
        FeatureStatus.AVAILABLE -> "available"
        FeatureStatus.DOWNLOADABLE -> "downloadable"
        FeatureStatus.DOWNLOADING -> "downloading"
        else -> "unavailable"
    }

    private fun handleCheckStatus(result: MethodChannel.Result) {
        try {
            val client = getOrCreateSummarizer()
            Futures.addCallback(
                client.checkFeatureStatus(),
                object : FutureCallback<Int> {
                    override fun onSuccess(status: Int?) {
                        val mapped = mapStatusCode(status ?: FeatureStatus.UNAVAILABLE)
                        postSuccess(result, mapOf("status" to mapped))
                    }

                    override fun onFailure(t: Throwable) {
                        postSuccess(
                            result,
                            mapOf(
                                "status" to "unavailable",
                                "error" to (t.localizedMessage ?: t.toString()),
                            ),
                        )
                    }
                },
                bgExecutor,
            )
        } catch (e: Throwable) {
            postSuccess(
                result,
                mapOf(
                    "status" to "unavailable",
                    "error" to (e.localizedMessage ?: e.toString()),
                ),
            )
        }
    }

    private fun handleWarmup(result: MethodChannel.Result) {
        try {
            val sumClient = getOrCreateSummarizer()
            getOrCreateRewriter()
            Futures.addCallback(
                sumClient.checkFeatureStatus(),
                object : FutureCallback<Int> {
                    override fun onSuccess(status: Int?) {
                        postSuccess(
                            result,
                            mapOf(
                                "ok" to (status == FeatureStatus.AVAILABLE),
                                "status" to mapStatusCode(status ?: FeatureStatus.UNAVAILABLE),
                            ),
                        )
                    }

                    override fun onFailure(t: Throwable) {
                        postSuccess(result, mapOf("ok" to false, "status" to "unavailable"))
                    }
                },
                bgExecutor,
            )
        } catch (_: Throwable) {
            postSuccess(result, mapOf("ok" to false, "status" to "unavailable"))
        }
    }

    private fun handleDownloadFeature(result: MethodChannel.Result) {
        var replied = false
        fun replyOnce(payload: Map<String, Any?>) {
            if (!replied) {
                replied = true
                postSuccess(result, payload)
            }
        }
        try {
            val sumClient = getOrCreateSummarizer()
            sumClient.downloadFeature(
                object : DownloadCallback {
                    override fun onDownloadStarted(bytesToDownload: Long) {}
                    override fun onDownloadProgress(totalBytesDownloaded: Long) {}
                    override fun onDownloadCompleted() {
                        // Also trigger rewriter adapter download best-effort
                        try {
                            getOrCreateRewriter().downloadFeature(
                                object : DownloadCallback {
                                    override fun onDownloadStarted(bytesToDownload: Long) {}
                                    override fun onDownloadProgress(totalBytesDownloaded: Long) {}
                                    override fun onDownloadCompleted() {}
                                    override fun onDownloadFailed(e: GenAiException) {}
                                },
                            )
                        } catch (_: Throwable) {}
                        replyOnce(mapOf("ok" to true, "status" to "available"))
                    }

                    override fun onDownloadFailed(e: GenAiException) {
                        replyOnce(
                            mapOf(
                                "ok" to false,
                                "status" to "unavailable",
                                "errorCode" to e.errorCode,
                                "error" to (e.localizedMessage ?: e.toString()),
                            ),
                        )
                    }
                },
            )
        } catch (e: Throwable) {
            replyOnce(
                mapOf(
                    "ok" to false,
                    "status" to "unavailable",
                    "error" to (e.localizedMessage ?: e.toString()),
                ),
            )
        }
    }

    private fun handleSummarize(rawText: String, result: MethodChannel.Result) {
        val safeText = rawText.trim().take(2400)
        if (safeText.isEmpty()) {
            postSuccess(result, mapOf("ok" to false, "error" to "Empty input"))
            return
        }
        try {
            val request = SummarizationRequest.builder(safeText).build()
            Futures.addCallback(
                getOrCreateSummarizer().runInference(request),
                object : FutureCallback<SummarizationResult> {
                    override fun onSuccess(res: SummarizationResult?) {
                        val summary = res?.summary?.trim().orEmpty()
                        if (summary.isNotEmpty()) {
                            postSuccess(result, mapOf("ok" to true, "text" to summary))
                        } else {
                            postSuccess(result, mapOf("ok" to false, "error" to "Empty summary"))
                        }
                    }

                    override fun onFailure(t: Throwable) {
                        postSuccess(result, formatGenAiError(t))
                    }
                },
                bgExecutor,
            )
        } catch (e: Throwable) {
            postSuccess(result, formatGenAiError(e))
        }
    }

    private fun handleRewrite(rawText: String, result: MethodChannel.Result) {
        val safeText = rawText.trim().take(2000)
        if (safeText.isEmpty()) {
            postSuccess(result, mapOf("ok" to false, "error" to "Empty input"))
            return
        }
        try {
            val request = RewritingRequest.builder(safeText).build()
            Futures.addCallback(
                getOrCreateRewriter().runInference(request),
                object : FutureCallback<RewritingResult> {
                    override fun onSuccess(res: RewritingResult?) {
                        val text = res?.results?.firstOrNull()?.text?.trim().orEmpty()
                        if (text.isNotEmpty()) {
                            postSuccess(result, mapOf("ok" to true, "text" to text))
                        } else {
                            postSuccess(result, mapOf("ok" to false, "error" to "Empty rewrite"))
                        }
                    }

                    override fun onFailure(t: Throwable) {
                        postSuccess(result, formatGenAiError(t))
                    }
                },
                bgExecutor,
            )
        } catch (e: Throwable) {
            postSuccess(result, formatGenAiError(e))
        }
    }

    private fun formatGenAiError(t: Throwable): Map<String, Any?> {
        if (t is GenAiException) {
            val code = t.errorCode
            val msg = t.localizedMessage ?: "GenAiException($code)"
            val busy = code == GenAiException.ErrorCode.BUSY ||
                msg.contains("BUSY", ignoreCase = true) ||
                msg.contains("QUOTA", ignoreCase = true) ||
                msg.contains("BACKGROUND", ignoreCase = true)
            return mapOf(
                "ok" to false,
                "busy" to busy,
                "errorCode" to code,
                "error" to msg,
            )
        }
        return mapOf(
            "ok" to false,
            "busy" to false,
            "error" to (t.localizedMessage ?: t.toString()),
        )
    }

    private fun postSuccess(result: MethodChannel.Result, payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                result.success(payload)
            } catch (_: Throwable) {}
        }
    }

    fun dispose() {
        try {
            summarizer?.close()
        } catch (_: Throwable) {}
        try {
            rewriter?.close()
        } catch (_: Throwable) {}
        summarizer = null
        rewriter = null
        bgExecutor.shutdownNow()
    }
}
