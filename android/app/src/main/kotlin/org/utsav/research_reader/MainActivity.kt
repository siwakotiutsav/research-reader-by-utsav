package org.utsav.research_reader

import android.content.Intent
import android.net.Uri
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private lateinit var channel: MethodChannel
    private val pending = mutableListOf<String>()
    private var listening = false

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "org.utsav.reader/import")
        channel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                listening = true
                result.success(pending.toList())
                pending.clear()
            } else result.notImplemented()
        }
        accept(intent)
    }

    override fun onNewIntent(value: Intent) {
        super.onNewIntent(value)
        setIntent(value)
        listening = true
        accept(value)
    }

    @Suppress("DEPRECATION")
    private fun accept(value: Intent?) {
        if (value == null || value.type != "application/pdf") return
        val sources = when (value.action) {
            Intent.ACTION_VIEW -> listOfNotNull(value.data)
            Intent.ACTION_SEND -> listOfNotNull(value.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> value.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> return
        }
        io.execute {
            val files = sources.filter { it.scheme == "content" }.mapNotNull { uri ->
                runCatching {
                    val src = contentResolver.openInputStream(uri) ?: return@runCatching null
                    src.use {
                        val file = File.createTempFile("shared-", ".pdf", cacheDir)
                        file.outputStream().use { out -> it.copyTo(out) }
                        file.absolutePath
                    }
                }.getOrNull()
            }
            runOnUiThread {
                if (listening) channel.invokeMethod("shared", files)
                else pending.addAll(files)
            }
        }
    }
    override fun onDestroy() {
        io.shutdown()
        super.onDestroy()
    }
}
