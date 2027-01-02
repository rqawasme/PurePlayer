package com.pureplayer.media

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileNotFoundException

/**
 * Serves `content://<app>.artwork/<songId>/<albumId>` as a JPEG.
 *
 * Both segments must be numbers, so there is no path for a caller to tamper
 * with. Thumbnails are kept in the cache directory, which Android may clear.
 */
class ArtworkProvider : ContentProvider() {

    override fun onCreate(): Boolean = true

    override fun getType(uri: Uri): String = "image/jpeg"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Read only")
        val context = context ?: throw FileNotFoundException("Not ready")
        val songId = uri.pathSegments.getOrNull(0)?.toLongOrNull()
            ?: throw FileNotFoundException("No song id")
        val albumId = uri.pathSegments.getOrNull(1)?.toLongOrNull()

        val directory = File(context.cacheDir, "car_artwork").apply { mkdirs() }
        val file = File(directory, "$songId.jpg")
        if (!file.exists()) {
            val bytes = Artwork.load(context, songId, albumId, SIZE)
                ?: throw FileNotFoundException("No artwork")
            // Several covers load at once, so write aside and rename into place.
            val partial = File.createTempFile("art", null, directory)
            partial.writeBytes(bytes)
            partial.renameTo(file)
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    private companion object {
        const val SIZE = 512
    }
}
