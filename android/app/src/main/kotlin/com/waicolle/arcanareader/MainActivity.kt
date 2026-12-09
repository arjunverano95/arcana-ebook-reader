package com.waicolle.arcanareader

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Hosts Flutter and hands "Open with" files to Dart over a platform channel.
 *
 * Only an ACTION_VIEW intent with a content:// URI is handled. The file is
 * copied into the cache folder off the main thread, and Dart gets a map:
 * {path, name, mimeType, error}. `path` is null exactly when `error` is set.
 * Dart deletes the copy and its folder.
 */
class MainActivity : FlutterActivity() {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var pendingInitialIntent: Intent? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // A re-delivered intent is not imported again: not after the activity
        // was recreated, and not when it was started from Recents.
        val launchIntent = intent
        if (savedInstanceState == null &&
            launchIntent != null &&
            (launchIntent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0
        ) {
            pendingInitialIntent = launchIntent
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val openWith = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        openWith.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialFile" -> answerInitialFile(result)
                else -> result.notImplemented()
            }
        }
        channel = openWith
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (isOpenWith(intent)) {
            copyInBackground(intent) { map -> channel?.invokeMethod("openFile", map) }
        }
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }

    /** Answers Dart's getInitialFile once. Later calls get null. */
    private fun answerInitialFile(result: MethodChannel.Result) {
        val pending = pendingInitialIntent
        pendingInitialIntent = null
        if (pending == null || !isOpenWith(pending)) {
            result.success(null)
            return
        }
        copyInBackground(pending) { map -> result.success(map) }
    }

    private fun isOpenWith(intent: Intent): Boolean =
        intent.action == Intent.ACTION_VIEW && intent.data?.scheme == "content"

    /**
     * Copies the intent's file on the single-thread executor, so copies run in
     * arrival order, then calls [deliver] with the map on the main thread.
     */
    private fun copyInBackground(intent: Intent, deliver: (Map<String, Any?>) -> Unit) {
        val uri = intent.data ?: return
        val mimeType = intent.type
        Log.i(TAG, "VIEW mimeType=$mimeType")
        try {
            executor.execute {
                val map = copyToCache(uri, mimeType)
                mainHandler.post {
                    if (!isDestroyed) deliver(map)
                }
            }
        } catch (e: RejectedExecutionException) {
            Log.w(TAG, "The activity is closing, so the file was not copied")
        }
    }

    private fun copyToCache(uri: Uri, mimeType: String?): Map<String, Any?> {
        val safeName = safeNameFor(uri, mimeType)
        val target = File(cacheDir, "open_with/${System.nanoTime()}/$safeName")
        return try {
            target.parentFile?.mkdirs()
            val input = contentResolver.openInputStream(uri)
                ?: throw IOException("The file could not be opened")
            input.use { source ->
                target.outputStream().use { sink -> source.copyTo(sink) }
            }
            mapOf(
                "path" to target.absolutePath,
                "name" to safeName,
                "mimeType" to mimeType,
                "error" to null,
            )
        } catch (e: Exception) {
            target.delete()
            target.parentFile?.delete()
            mapOf(
                "path" to null,
                "name" to safeName,
                "mimeType" to mimeType,
                "error" to (e.message ?: e.javaClass.simpleName),
            )
        }
    }

    /**
     * The sender's file name with path separators replaced. A blank name, or
     * one that would step out of the folder, becomes "book" plus the extension
     * for [mimeType] when there is one.
     */
    private fun safeNameFor(uri: Uri, mimeType: String?): String {
        val displayName = try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column >= 0 && cursor.moveToFirst()) cursor.getString(column) else null
                }
        } catch (e: Exception) {
            null
        }
        val cleaned = displayName?.replace('/', '_')?.replace('\\', '_')?.trim().orEmpty()
        if (cleaned.isNotEmpty() && cleaned != "." && cleaned != "..") return cleaned
        val extension = mimeType?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
        return if (extension.isNullOrEmpty()) "book" else "book.$extension"
    }

    companion object {
        private const val CHANNEL = "com.waicolle.arcanareader/open_with"
        private const val TAG = "ArcanaOpenWith"
    }
}
