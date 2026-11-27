package app.pdfreader.pdf_reader

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "pdfreader/intent"
    private var channel: MethodChannel? = null
    private var pendingUri: Uri? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) pendingUri = uriFromIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialFile" -> {
                    val uri = pendingUri
                    pendingUri = null
                    if (uri == null) {
                        result.success(null)
                    } else {
                        Thread {
                            val path = copyToCache(uri)
                            runOnUiThread { result.success(path) }
                        }.start()
                    }
                }
                "hasAllFilesAccess" -> result.success(hasAllFilesAccess())
                "requestAllFilesAccess" -> {
                    requestAllFilesAccess()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val uri = uriFromIntent(intent) ?: return
        Thread {
            val path = copyToCache(uri)
            if (path != null) runOnUiThread { channel?.invokeMethod("openFile", path) }
        }.start()
    }

    private fun uriFromIntent(intent: Intent?): Uri? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
                }
            }
            else -> null
        }
    }

    /** Returns a real file path for the received file (copies content:// files into the app cache). */
    private fun copyToCache(uri: Uri): String? {
        try {
            if (uri.scheme == "file") {
                val p = uri.path
                if (p != null && File(p).canRead()) return p
            }
            var name: String? = null
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) name = c.getString(idx)
                }
            }
            var fileName = (name ?: uri.lastPathSegment ?: "document").replace(Regex("[\\\\/:*?\"<>|]"), "_")
            if (!fileName.contains('.')) {
                val ext = when (contentResolver.getType(uri)) {
                    "application/vnd.openxmlformats-officedocument.wordprocessingml.document" -> ".docx"
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" -> ".xlsx"
                    "application/vnd.openxmlformats-officedocument.presentationml.presentation" -> ".pptx"
                    else -> ".pdf"
                }
                fileName += ext
            }
            val dir = File(cacheDir, "opened")
            dir.mkdirs()
            val out = File(dir, fileName)
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { output -> input.copyTo(output) }
            } ?: return null
            return out.absolutePath
        } catch (e: Exception) {
            return null
        }
    }

    private fun hasAllFilesAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= 30) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestAllFilesAccess() {
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                val i = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
                i.data = Uri.parse("package:$packageName")
                startActivity(i)
            } catch (e: Exception) {
                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE), 1001)
        }
    }
}
