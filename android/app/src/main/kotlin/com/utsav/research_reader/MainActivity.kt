package com.utsav.research_reader

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var mlKitGenAiBridge: MlKitGenAiBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val bridge = MlKitGenAiBridge(applicationContext)
        mlKitGenAiBridge = bridge
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.utsav.research_reader/mlkit_genai",
        ).setMethodCallHandler(bridge)
    }

    override fun onDestroy() {
        mlKitGenAiBridge?.dispose()
        mlKitGenAiBridge = null
        super.onDestroy()
    }
}
