package com.pureplayer.media

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Reads the device's audio library straight from `MediaStore`, and owns the
 * runtime permission that gates it.
 *
 * Both halves are deliberately hand-rolled rather than taken from packages:
 * `on_audio_query`'s Android module has been unmaintained since 2023 and does
 * not build against this project's Android Gradle Plugin, and
 * `permission_handler_android` 14 forces `compileSdk = 37` on the whole app for
 * what amounts to three calls. Everything used here is framework API available
 * since API 23, well below this app's `minSdk` of 24, so no dependency can pin
 * an SDK level again.
 *
 * Content-resolver work runs on a background executor; results are posted back
 * on the main looper because Flutter's [MethodChannel.Result] is not
 * thread-safe. The permission calls stay on the main thread — they touch the
 * [Activity].
 *
 * The activity comes and goes, and is absent altogether when Android Auto or a
 * headset button starts the app. Everything except asking for permission,
 * sharing and picking documents works without one.
 */
class MediaStorePlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    PluginRegistry.RequestPermissionsResultListener,
    PluginRegistry.ActivityResultListener {

    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var changes: EventChannel
    private lateinit var executor: ExecutorService
    private var activityBinding: ActivityPluginBinding? = null
    private val activity: Activity? get() = activityBinding?.activity
    private val mainHandler = Handler(Looper.getMainLooper())

    /** Held between [requestPermission] and the system dialog's callback. */
    private var pendingPermissionResult: MethodChannel.Result? = null

    /** Held between opening the system file picker and its answer. */
    private var pendingDocument: PendingDocument? = null

    /** Live while Dart is listening for library changes. */
    private var observer: ContentObserver? = null

    /** [bytes] is what to save, or null when a file is being opened. */
    private class PendingDocument(val result: MethodChannel.Result, val bytes: ByteArray?)

    private val preferences: SharedPreferences
        get() = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)

    // -------------------------------------------------------------- lifecycle

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        executor = Executors.newSingleThreadExecutor()
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        changes = EventChannel(binding.binaryMessenger, CHANGES_CHANNEL)
        changes.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        changes.setStreamHandler(null)
        onCancel(null)
        pendingPermissionResult = null
        pendingDocument = null
        executor.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    // ---------------------------------------------------------------- changes

    /** Tells Dart whenever the device's audio index changes. */
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        observer = object : ContentObserver(mainHandler) {
            override fun onChange(selfChange: Boolean) = events.success(null)
        }.also {
            context.contentResolver.registerContentObserver(audioCollection, true, it)
        }
    }

    override fun onCancel(arguments: Any?) {
        observer?.let(context.contentResolver::unregisterContentObserver)
        observer = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sdkInt" -> result.success(Build.VERSION.SDK_INT)
            "permissionStatus" -> result.success(permissionStatus())
            "requestPermission" -> requestPermission(result)
            "openAppSettings" -> result.success(openAppSettings())
            "queryTracks" -> runAsync(result) { queryTracks() }
            "queryArtwork" -> {
                val songId = (call.argument<Number>("songId"))?.toLong()
                val albumId = (call.argument<Number>("albumId"))?.toLong()
                val size = call.argument<Number>("size")?.toInt() ?: DEFAULT_ART_SIZE
                if (songId == null) {
                    result.error("bad_args", "songId is required", null)
                } else {
                    runAsync(result) { Artwork.load(context, songId, albumId, size) }
                }
            }
            "shareTrack" -> {
                val songId = call.argument<Number>("songId")?.toLong()
                if (songId == null) {
                    result.error("bad_args", "songId is required", null)
                } else {
                    result.success(shareTrack(songId, call.argument<String>("title")))
                }
            }
            "saveDocument" -> pickDocument(
                Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .setType(call.argument<String>("mimeType"))
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")),
                PendingDocument(result, call.argument<ByteArray>("bytes") ?: ByteArray(0)),
            )
            "openDocument" -> pickDocument(
                // Playlist files carry all sorts of types, so offer everything.
                Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*"),
                PendingDocument(result, null),
            )
            else -> result.notImplemented()
        }
    }

    /** Runs [work] off the main thread and delivers the outcome back on it. */
    private fun <T> runAsync(result: MethodChannel.Result, work: () -> T) {
        executor.execute {
            try {
                val value = work()
                mainHandler.post { result.success(value) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("media_store_error", error.message, null)
                }
            }
        }
    }

    // ------------------------------------------------------------ permission

    /**
     * Android 13+ replaced blanket storage access with a scoped audio
     * permission; older releases only understand the legacy one.
     */
    private val audioPermission: String
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun isGranted(): Boolean =
        context.checkSelfPermission(audioPermission) == PackageManager.PERMISSION_GRANTED

    /**
     * One of `granted`, `denied` or `permanentlyDenied`.
     *
     * `shouldShowRequestPermissionRationale` also returns false *before* the
     * first ever request, so it cannot identify a permanent denial on its own —
     * hence the persisted "we have asked at least once" flag.
     */
    private fun permissionStatus(): String {
        if (isGranted()) return GRANTED
        val hasAsked = preferences.getBoolean(KEY_HAS_REQUESTED, false)
        // Without an activity there is no way to tell, and nothing to ask with.
        val activity = activity ?: return DENIED
        val canAskAgain = activity.shouldShowRequestPermissionRationale(audioPermission)
        return if (hasAsked && !canAskAgain) PERMANENTLY_DENIED else DENIED
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (isGranted()) {
            result.success(GRANTED)
            return
        }
        if (pendingPermissionResult != null) {
            result.error("permission_pending", "A permission request is already in progress", null)
            return
        }

        val activity = activity
        if (activity == null) {
            result.success(DENIED)
            return
        }

        pendingPermissionResult = result
        preferences.edit().putBoolean(KEY_HAS_REQUESTED, true).apply()
        activity.requestPermissions(arrayOf(audioPermission), PERMISSION_REQUEST_CODE)
    }

    /** Called once the system dialog has been answered. */
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        val result = pendingPermissionResult ?: return true
        pendingPermissionResult = null
        result.success(permissionStatus())
        return true
    }

    /** Opens this app's system settings page, for a permanently denied grant. */
    private fun openAppSettings(): Boolean = try {
        context.startActivity(
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", context.packageName, null),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        true
    } catch (_: Throwable) {
        false
    }

    // ------------------------------------------------------------------ share

    /**
     * Opens the system share sheet for one track.
     *
     * Hands over the `content://` URI with a temporary read grant rather than a
     * file path, which other apps are not allowed to open. Returns false when
     * the track is no longer indexed or nothing can receive it.
     */
    private fun shareTrack(songId: Long, title: String?): Boolean = try {
        val uri = ContentUris.withAppendedId(audioCollection, songId)
        val type = context.contentResolver.getType(uri)
        val activity = activity
        if (type == null || activity == null) {
            false
        } else {
            val send = Intent(Intent.ACTION_SEND).apply {
                this.type = type
                putExtra(Intent.EXTRA_STREAM, uri)
                if (title != null) putExtra(Intent.EXTRA_TITLE, title)
                // The read grant only reaches the chosen app through clipData.
                clipData = ClipData.newRawUri(title, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(Intent.createChooser(send, null))
            true
        }
    } catch (_: Throwable) {
        false
    }

    // -------------------------------------------------------------- documents

    /**
     * Opens the system file picker. Going through it means no storage permission
     * is needed: the user grants access to the one file they choose.
     */
    private fun pickDocument(intent: Intent, document: PendingDocument) {
        val activity = activity
        if (activity == null || pendingDocument != null) {
            document.result.error("unavailable", "The file picker cannot be opened now", null)
            return
        }
        pendingDocument = document
        try {
            activity.startActivityForResult(
                intent.addCategory(Intent.CATEGORY_OPENABLE),
                DOCUMENT_REQUEST_CODE,
            )
        } catch (error: Throwable) {
            pendingDocument = null
            document.result.error("unavailable", error.message, null)
        }
    }

    /**
     * Saving answers true, opening answers the file's name and bytes, and
     * backing out of either answers null.
     */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != DOCUMENT_REQUEST_CODE) return false
        val document = pendingDocument ?: return true
        pendingDocument = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            document.result.success(null)
            return true
        }
        runAsync<Any?>(document.result) {
            if (document.bytes != null) {
                // "wt" truncates, in case an existing longer file was chosen.
                val output = context.contentResolver.openOutputStream(uri, "wt")
                    ?: throw IOException("The file could not be written")
                output.use { it.write(document.bytes) }
                true
            } else {
                val input = context.contentResolver.openInputStream(uri)
                    ?: throw IOException("The file could not be read")
                mapOf("name" to displayName(uri), "bytes" to input.use(::readLimited))
            }
        }
        return true
    }

    /** Guards against someone picking a film instead of a playlist. */
    private fun readLimited(input: InputStream): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return output.toByteArray()
            output.write(buffer, 0, count)
            if (output.size() > MAX_DOCUMENT_BYTES) throw IOException("The file is too large")
        }
    }

    private fun displayName(uri: Uri): String? = context.contentResolver.query(
        uri,
        arrayOf(OpenableColumns.DISPLAY_NAME),
        null,
        null,
        null,
    )?.use { if (it.moveToFirst()) it.getString(0) else null }

    // ---------------------------------------------------------------- library

    private fun queryTracks(): List<Map<String, Any?>> {
        // Genre and album artist only became ordinary columns in API 30.
        val hasTagColumns = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        val legacyGenres = if (hasTagColumns) emptyMap() else queryLegacyGenres()

        val projection = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.DATE_ADDED,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.TRACK,
        )
        if (hasTagColumns) {
            projection += MediaStore.Audio.Media.GENRE
            projection += MediaStore.Audio.Media.ALBUM_ARTIST
        }

        // Only formats the player can decode, so that nothing is listed that
        // would fail when tapped. The MIME type is the main check; the extension
        // catches files the indexer typed loosely. LIKE ignores ASCII case.
        val typeClauses =
            List(MIME_TYPES.size) { "${MediaStore.Audio.Media.MIME_TYPE} = ?" } +
                List(EXTENSIONS.size) { "${MediaStore.Audio.Media.DATA} LIKE ?" }
        val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0 AND " +
            typeClauses.joinToString(" OR ", "(", ")")
        val selectionArgs = (MIME_TYPES + EXTENSIONS.map { "%.$it" }).toTypedArray()

        val tracks = mutableListOf<Map<String, Any?>>()
        context.contentResolver.query(
            audioCollection,
            projection.toTypedArray(),
            selection,
            selectionArgs,
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC",
        )?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val titleColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artistColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val albumColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val albumIdColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
            val durationColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val dataColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
            val dateColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
            val sizeColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)

            val trackColumn = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK)
            val genreColumn =
                if (hasTagColumns) cursor.getColumnIndex(MediaStore.Audio.Media.GENRE) else -1
            val albumArtistColumn =
                if (hasTagColumns) cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ARTIST) else -1

            while (cursor.moveToNext()) {
                val id = cursor.getLong(idColumn)
                val path = cursor.getString(dataColumn) ?: continue
                tracks += mapOf(
                    "id" to id,
                    "title" to cursor.getString(titleColumn),
                    "artist" to cursor.getString(artistColumn),
                    "album" to cursor.getString(albumColumn),
                    "albumId" to cursor.getLong(albumIdColumn),
                    "durationMs" to cursor.getLong(durationColumn),
                    "path" to path,
                    "dateAdded" to cursor.getLong(dateColumn),
                    "size" to cursor.getLong(sizeColumn),
                    "trackNumber" to cursor.getInt(trackColumn),
                    "genre" to
                        if (genreColumn >= 0) cursor.getString(genreColumn) else legacyGenres[id],
                    "albumArtist" to
                        if (albumArtistColumn >= 0) cursor.getString(albumArtistColumn) else null,
                )
            }
        }
        return tracks
    }

    /**
     * Track id to genre name for API 29 and below, where genres live in a table
     * of their own. A failure only costs the genre tab, never the library.
     */
    @Suppress("DEPRECATION")
    private fun queryLegacyGenres(): Map<Long, String> {
        val genres = mutableMapOf<Long, String>()
        try {
            context.contentResolver.query(
                MediaStore.Audio.Genres.EXTERNAL_CONTENT_URI,
                arrayOf(MediaStore.Audio.Genres._ID, MediaStore.Audio.Genres.NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val name = cursor.getString(1) ?: continue
                    context.contentResolver.query(
                        MediaStore.Audio.Genres.Members.getContentUri("external", cursor.getLong(0)),
                        arrayOf(MediaStore.Audio.Genres.Members.AUDIO_ID),
                        null,
                        null,
                        null,
                    )?.use { members ->
                        while (members.moveToNext()) genres[members.getLong(0)] = name
                    }
                }
            }
        } catch (_: Throwable) {
            // Keep whatever was read before the failure.
        }
        return genres
    }

    private companion object {
        const val CHANNEL = "com.pureplayer.app/media_store"
        const val CHANGES_CHANNEL = "com.pureplayer.app/media_changes"
        const val DEFAULT_ART_SIZE = 256
        const val MAX_DOCUMENT_BYTES = 32 * 1024 * 1024

        val MIME_TYPES = listOf(
            "audio/mpeg",
            "audio/mp3",
            "audio/flac",
            "audio/x-flac",
            "audio/mp4",
            "audio/x-m4a",
            "audio/m4a",
            "audio/aac",
            "audio/aac-adts",
            "audio/ogg",
            "application/ogg",
            "audio/vorbis",
            "audio/opus",
            "audio/wav",
            "audio/x-wav",
        )
        val EXTENSIONS =
            listOf("mp3", "flac", "m4a", "aac", "ogg", "oga", "opus", "wav")

        const val PREFERENCES = "pureplayer_permissions"
        const val KEY_HAS_REQUESTED = "has_requested_audio_permission"
        const val PERMISSION_REQUEST_CODE = 4711
        const val DOCUMENT_REQUEST_CODE = 4712

        const val GRANTED = "granted"
        const val DENIED = "denied"
        const val PERMANENTLY_DENIED = "permanentlyDenied"
    }
}
