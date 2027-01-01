package com.pureplayer.media

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import java.io.ByteArrayOutputStream

/** Loads cover thumbnails, for the app's own UI and for [ArtworkProvider]. */
internal object Artwork {
    private const val JPEG_QUALITY = 85
    private val LEGACY_ALBUM_ART: Uri = Uri.parse("content://media/external/audio/albumart")

    /**
     * Returns JPEG bytes for a track's album art, or `null` when it has none.
     *
     * A missing thumbnail is an ordinary outcome, not an error, so every failure
     * path here collapses to `null` and lets the UI show its placeholder.
     */
    fun load(context: Context, songId: Long, albumId: Long?, size: Int): ByteArray? {
        val bitmap = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val songUri = ContentUris.withAppendedId(audioCollection, songId)
                context.contentResolver.loadThumbnail(songUri, Size(size, size), null)
            } else {
                legacyAlbumArt(context, albumId)
            }
        } catch (_: Throwable) {
            null
        } ?: return null

        return ByteArrayOutputStream().use { stream ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, stream)
            stream.toByteArray()
        }
    }

    /** Pre-API-29 devices expose album art through a dedicated content path. */
    private fun legacyAlbumArt(context: Context, albumId: Long?): Bitmap? {
        if (albumId == null) return null
        val artUri = ContentUris.withAppendedId(LEGACY_ALBUM_ART, albumId)
        return context.contentResolver.openInputStream(artUri)?.use(BitmapFactory::decodeStream)
    }
}

internal val audioCollection: Uri
    get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
    } else {
        @Suppress("DEPRECATION")
        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
    }
