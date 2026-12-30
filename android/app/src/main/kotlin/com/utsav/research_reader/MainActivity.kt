package com.utsav.research_reader

import android.content.Intent
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var mlKitGenAiBridge: MlKitGenAiBridge? = null
    private var liteRtLmBridge: LiteRtLmBridge? = null
    private var apkInstallerBridge: ApkInstallerBridge? = null
    private var secureTokenBridge: SecureTokenBridge? = null

    private var treeResult: MethodChannel.Result? = null
    private val watchExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()

    private fun scanTree(root: android.net.Uri): List<Map<String, Any?>> {
        val docs = mutableListOf<Map<String, Any?>>()
        val pending = java.util.ArrayDeque<String>()
        val seen = mutableSetOf<String>()
        pending.add(DocumentsContract.getTreeDocumentId(root))
        while (pending.isNotEmpty()) {
            val id = pending.removeFirst()
            if (!seen.add(id)) continue
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(root, id)
            val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
                Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED)
            val cursor = contentResolver.query(children, columns, null, null, null)
                ?: error("Folder unavailable")
            cursor.use {
                while (it.moveToNext()) {
                    val child = it.getString(0)
                    val name = it.getString(1) ?: continue
                    if (it.getString(2) == Document.MIME_TYPE_DIR) pending.add(child)
                    else if (name.endsWith(".pdf", true)) docs.add(mapOf(
                        "path" to DocumentsContract.buildDocumentUriUsingTree(root,child).toString(),
                        "name" to name, "size" to if (it.isNull(3)) null else it.getLong(3),
                        "modified" to if (it.isNull(4)) null else it.getLong(4)))
                }
            }
        }
        return docs
    }

    private fun watch(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        if (call.method == "pick") {
            if(treeResult != null) return result.error("busy","Picker already open",null)
            treeResult = result
            try {
                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION), 7131)
            } catch(e: Exception) { treeResult=null; result.error("picker",e.message,null) }
            return
        }
        watchExecutor.execute {
            try {
                val uri = android.net.Uri.parse(call.arguments as String)
                require(uri.scheme == "content")
                val data: Any = when(call.method) {
                    "list" -> scanTree(uri)
                    "hash" -> {
                        val digest=java.security.MessageDigest.getInstance("SHA-256")
                        requireNotNull(contentResolver.openInputStream(uri)).use { stream ->
                            val buf=ByteArray(65536)
                            while(true) {
                                val count=stream.read(buf)
                                if(count<0) break
                                digest.update(buf,0,count)
                            }
                        }
                        digest.digest().joinToString("") { "%02x".format(it) }
                    }
                    "read" -> requireNotNull(contentResolver.openInputStream(uri)).use { it.readBytes() }
                    else -> error("Unsupported operation")
                }
                result.success(data)
            } catch(e: Exception) { result.error("watch",e.message,null) }
        }
    }

    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        if(requestCode!=7131) { super.onActivityResult(requestCode,resultCode,data); return }
        val result=treeResult ?: return
        treeResult=null
        val uri=data?.data
        if(resultCode!=android.app.Activity.RESULT_OK || uri==null){result.success(null);return}
        try {
            contentResolver.takePersistableUriPermission(uri,Intent.FLAG_GRANT_READ_URI_PERMISSION)
            result.success(uri.toString())
        } catch(e: Exception){result.error("permission",e.message,null)}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger,"com.utsav.research_reader/watch").setMethodCallHandler(::watch)
        mlKitGenAiBridge = MlKitGenAiBridge(applicationContext).also { bridge ->
            MethodChannel(messenger, "com.utsav.research_reader/mlkit_genai")
                .setMethodCallHandler(bridge)
        }
        liteRtLmBridge = LiteRtLmBridge(applicationContext).also { bridge ->
            MethodChannel(messenger, "com.utsav.research_reader/litert_lm")
                .setMethodCallHandler(bridge)
        }
        apkInstallerBridge = ApkInstallerBridge(applicationContext).also { bridge ->
            MethodChannel(messenger, "com.utsav.research_reader/apk_installer")
                .setMethodCallHandler(bridge)
        }
        secureTokenBridge = SecureTokenBridge(applicationContext).also { bridge ->
            MethodChannel(messenger, "com.utsav.research_reader/secure_storage")
                .setMethodCallHandler(bridge)
        }
    }

    override fun onDestroy() {
        mlKitGenAiBridge?.dispose()
        mlKitGenAiBridge = null
        liteRtLmBridge?.dispose()
        liteRtLmBridge = null
        apkInstallerBridge = null
        secureTokenBridge = null
        watchExecutor.shutdown()
        super.onDestroy()
    }
}
