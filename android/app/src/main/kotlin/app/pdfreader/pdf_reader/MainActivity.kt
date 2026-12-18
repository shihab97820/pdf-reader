package app.pdfreader.pdf_reader

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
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
                "defaultPdfApp" -> result.success(defaultPdfApp())
                "openAppSettings" -> {
                    try {
                        val i = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        i.data = Uri.parse("package:" + (call.arguments as String))
                        startActivity(i)
                    } catch (e: Exception) {}
                    result.success(null)
                }
                "viewWithSystem" -> {
                    // Opens a test PDF through Android, so the system asks "Open with ... Just once / Always".
                    try {
                        val uri = Uri.parse("content://$packageName.docprovider/" + Uri.encode(call.arguments as String))
                        val i = Intent(Intent.ACTION_VIEW)
                        i.setDataAndType(uri, "application/pdf")
                        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                    } catch (e: Exception) {}
                    result.success(null)
                }
                "viewCached" -> {
                    // Opens a file from the app cache ("opened" folder) with the phone's own viewer.
                    try {
                        val args = call.arguments as Map<*, *>
                        val uri = Uri.parse("content://$packageName.docprovider/" + Uri.encode(args["name"] as String))
                        val i = Intent(Intent.ACTION_VIEW)
                        i.setDataAndType(uri, args["mime"] as String)
                        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(Intent.createChooser(i, "Open with").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (e: Exception) {}
                    result.success(null)
                }
                "installApk" -> {
                    // Opens Android's installer for a downloaded update (kept in the cache "opened" folder).
                    if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                        result.success("needPermission")
                    } else {
                        try {
                            val uri = Uri.parse("content://$packageName.docprovider/" + Uri.encode(call.arguments as String))
                            val i = Intent(Intent.ACTION_VIEW)
                            i.setDataAndType(uri, "application/vnd.android.package-archive")
                            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                            result.success("ok")
                        } catch (e: Exception) {
                            result.success("error")
                        }
                    }
                }
                "openInstallSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= 26) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        }
                    } catch (e: Exception) {}
                    result.success(null)
                }
                "saveToDownloads" -> {
                    val args = call.arguments as Map<*, *>
                    val name = args["name"] as String
                    val mime = args["mime"] as String
                    val bytes = args["bytes"] as ByteArray
                    if (Build.VERSION.SDK_INT < 29 &&
                        checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 1002)
                        result.error("permission", "Storage permission needed", null)
                    } else {
                        Thread {
                            try {
                                val saved = saveToDownloads(name, mime, bytes)
                                runOnUiThread { result.success(saved) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("save", e.message, null) }
                            }
                        }.start()
                    }
                }
                "requestAllFilesAccess" -> {
                    requestAllFilesAccess()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Writes a file into the phone's public Downloads folder. Returns its final name. */
    private fun saveToDownloads(name: String, mime: String, bytes: ByteArray): Map<String, String> {
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues()
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            values.put(MediaStore.MediaColumns.MIME_TYPE, mime)
            values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            values.put(MediaStore.MediaColumns.IS_PENDING, 1)
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create the file")
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("Could not write the file")
            val done = ContentValues()
            done.put(MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, done, null, null)
            var finalName = name
            contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) finalName = c.getString(0) ?: name
            }
            return mapOf("name" to finalName, "uri" to uri.toString())
        }
        @Suppress("DEPRECATION")
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        dir.mkdirs()
        val base = name.substringBeforeLast('.')
        val ext = if (name.contains('.')) "." + name.substringAfterLast('.') else ""
        var f = File(dir, name)
        var i = 1
        while (f.exists()) {
            f = File(dir, "$base ($i)$ext")
            i++
        }
        f.writeBytes(bytes)
        return mapOf("name" to f.name, "uri" to Uri.fromFile(f).toString())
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

    /** Which app opens PDFs now: {isUs} or {label, package} of another default app, or empty when Android asks. */
    private fun defaultPdfApp(): Map<String, Any?> {
        val i = Intent(Intent.ACTION_VIEW)
        i.setDataAndType(Uri.parse("content://$packageName.docprovider/test.pdf"), "application/pdf")
        val info = packageManager.resolveActivity(i, PackageManager.MATCH_DEFAULT_ONLY) ?: return emptyMap()
        val pkg = info.activityInfo?.packageName ?: return emptyMap()
        if (pkg == packageName) return mapOf("isUs" to true)
        // "android" (or a resolver/chooser) means no default is set yet.
        if (pkg == "android" || info.activityInfo.name.contains("Resolver")) return emptyMap()
        val label = try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
        } catch (e: Exception) { pkg }
        return mapOf("label" to label, "package" to pkg)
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
            // Our own test file: already in the cache, don't copy it onto itself.
            if (uri.authority == "$packageName.docprovider") {
                val own = File(File(cacheDir, "opened"), uri.lastPathSegment ?: "")
                if (own.exists()) return own.absolutePath
            }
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
