package com.utsav.research_reader

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Launches a downloaded APK update via Android FileProvider with
 * REQUEST_INSTALL_PACKAGES permission verification.
 */
class ApkInstallerBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "installApk") {
            result.notImplemented()
            return
        }
        val filePath = call.argument<String>("filePath")
        if (filePath.isNullOrBlank()) {
            result.success(mapOf("ok" to false, "message" to "Missing APK file path."))
            return
        }
        val apkFile = File(filePath)
        if (!apkFile.exists()) {
            result.success(mapOf("ok" to false, "message" to "APK file not found at $filePath"))
            return
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !context.packageManager.canRequestPackageInstalls()
            ) {
                val permIntent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(permIntent)
                result.success(
                    mapOf(
                        "ok" to false,
                        "needsPermission" to true,
                        "message" to "Please allow 'Install unknown apps' for Research Reader, then tap Download & Install again.",
                    ),
                )
                return
            }

            val authority = "${context.packageName}.fileprovider"
            val contentUri = FileProvider.getUriForFile(context, authority, apkFile)
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(installIntent)
            result.success(
                mapOf(
                    "ok" to true,
                    "uri" to contentUri.toString(),
                    "message" to "Android installer opened for ${apkFile.name}.",
                ),
            )
        } catch (e: Throwable) {
            result.success(
                mapOf(
                    "ok" to false,
                    "message" to "Failed to launch Android APK installer: ${e.localizedMessage ?: e}",
                ),
            )
        }
    }
}
