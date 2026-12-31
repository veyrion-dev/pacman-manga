package dev.ahmed.pacmanmanga

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Hosts the extension bridge plus the usual in-app updater
 * (ApkDiffPatch delta + verified full-APK fallback): installed-app
 * info, native patch, APK archive verification and the system
 * installer intent. Same pattern as Sahabti. Nothing installs
 * silently; the system installer always asks Ahmed to confirm.
 */
class MainActivity : FlutterActivity() {

    private val patchExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ExtensionBridge(applicationContext).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installedInfo" -> result.success(installedInfo())
                    "inspectApk" -> {
                        val path = call.argument<String>("path")
                        val info = path?.let { inspectApk(it) }
                        if (info == null) {
                            result.error("bad-apk", "Cannot read APK archive", null)
                        } else {
                            result.success(info)
                        }
                    }
                    "patchApk" -> {
                        val oldPath = call.argument<String>("oldApkPath") ?: ""
                        val patchPath = call.argument<String>("patchPath") ?: ""
                        val outPath = call.argument<String>("outPath") ?: ""
                        // Native patching is CPU/IO heavy: never on the UI thread.
                        patchExecutor.execute {
                            try {
                                val code = applyApkPatch(oldPath, patchPath, outPath)
                                runOnUiThread { result.success(code) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "patch-unavailable",
                                        e.message ?: "Native patch library unavailable",
                                        null,
                                    )
                                }
                            }
                        }
                    }
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < 26 ||
                            packageManager.canRequestPackageInstalls(),
                    )
                    "openInstallSettings" -> {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName"),
                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        try {
                            installApk(path)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("install-failed", e.message, null)
                        }
                    }
                    "freeBytes" -> {
                        val stat = StatFs(filesDir.absolutePath)
                        result.success(stat.availableBytes)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun certSha256(info: PackageInfo): String {
        val signatures = if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        val cert = signatures?.firstOrNull() ?: return ""
        val digest = MessageDigest.getInstance("SHA-256").digest(cert.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }

    private fun packageInfoMap(info: PackageInfo, sourceDir: String): Map<String, Any?> {
        val versionCode = if (Build.VERSION.SDK_INT >= 28) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        return mapOf(
            "packageName" to info.packageName,
            "versionCode" to versionCode,
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "sourceDir" to sourceDir,
            "certSha256" to certSha256(info),
        )
    }

    private fun signingFlags(): Int =
        if (Build.VERSION.SDK_INT >= 28) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }

    private fun installedInfo(): Map<String, Any?> {
        val info = packageManager.getPackageInfo(packageName, signingFlags())
        return packageInfoMap(info, applicationInfo.sourceDir)
    }

    private fun inspectApk(path: String): Map<String, Any?>? {
        val info = packageManager.getPackageArchiveInfo(path, signingFlags())
            ?: return null
        return packageInfoMap(info, path)
    }

    /**
     * Applies an ApkDiffPatch delta via com.github.sisong.ApkPatch
     * (libapkpatch.so, built from pinned source in CI). Looked up
     * reflectively so builds without the native library still compile
     * and run; the Dart side then falls back to the full APK download.
     */
    private fun applyApkPatch(oldPath: String, patchPath: String, outPath: String): Int {
        val clazz = Class.forName("com.github.sisong.ApkPatch")
        val method = clazz.getMethod(
            "patch",
            String::class.java,
            String::class.java,
            String::class.java,
            Long::class.javaPrimitiveType,
            String::class.java,
            Int::class.javaPrimitiveType,
        )
        val tempPath = File(cacheDir, "apkpatch-temp").absolutePath
        return method.invoke(
            null,
            oldPath,
            patchPath,
            outPath,
            64L * 1024 * 1024,
            tempPath,
            1,
        ) as Int
    }

    private fun installApk(path: String) {
        val file = File(path)
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    companion object {
        private const val UPDATE_CHANNEL = "dev.ahmed.pacmanmanga/update"
    }
}
