package com.fezze.justus

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var pendingInstallResult: MethodChannel.Result? = null
    private var versionCodeBeforeInstall: Long = -1L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.fezze.justus/apk_installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasInstallPermission" -> result.success(hasInstallPermission())
                    "openInstallPermissionSettings" -> result.success(openInstallPermissionSettings())
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_APK", "Missing APK path", null)
                        } else {
                            installApk(path, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun hasInstallPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            Settings.Secure.getInt(contentResolver, Settings.Secure.INSTALL_NON_MARKET_APPS, 0) == 1
        }
    }

    private fun openInstallPermissionSettings(): Boolean {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        return try {
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun installApk(path: String, result: MethodChannel.Result) {
        if (!hasInstallPermission()) {
            result.error("PERMISSION_REQUIRED", "Install permission is required", null)
            return
        }
        try {
            val allowedDir = File(cacheDir, "apk_downloads").canonicalFile
            val apk = File(path).canonicalFile
            if (!apk.isFile || !apk.path.startsWith(allowedDir.path + File.separator)) {
                result.error("INVALID_APK", "APK is not a verified download", null)
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val before = currentVersionCode()
            startActivity(intent)
            versionCodeBeforeInstall = before
            pendingInstallResult = result
        } catch (e: ActivityNotFoundException) {
            result.error("NO_INSTALLER", "No package installer available", null)
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_APK", e.message, null)
        } catch (e: Exception) {
            result.error("INSTALL_FAILED", e.message, null)
        }
    }

    override fun onResume() {
        super.onResume()
        val pending = pendingInstallResult ?: return
        pendingInstallResult = null
        if (currentVersionCode() > versionCodeBeforeInstall) {
            pending.success(true)
        } else {
            pending.error("INSTALL_CANCELLED", "Update installation was not completed", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun currentVersionCode(): Long {
        val info = packageManager.getPackageInfo(packageName, 0)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
    }
}
