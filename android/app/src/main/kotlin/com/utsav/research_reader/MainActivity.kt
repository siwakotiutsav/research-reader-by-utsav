package com.utsav.research_reader

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var mlKitGenAiBridge: MlKitGenAiBridge? = null
    private var liteRtLmBridge: LiteRtLmBridge? = null
    private var apkInstallerBridge: ApkInstallerBridge? = null
    private var secureTokenBridge: SecureTokenBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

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
        super.onDestroy()
    }
}
