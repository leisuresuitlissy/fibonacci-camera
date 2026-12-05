package com.lissy.fibcam

import android.content.ContentResolver
import android.net.Uri

/** [Xmp] on photos in MediaStore. Best effort: a photo that can't be read or tagged is left exactly as it was. */
object XmpFile {
    /** Crooked Light's fields in a saved photo (empty if none or unreadable). */
    fun read(cr: ContentResolver, uri: Uri): Map<String, String> =
        runCatching { cr.openInputStream(uri)?.use { Xmp.read(it.readBytes()) } }.getOrNull() ?: emptyMap()

    /** Adds the fields to a saved photo in place. The JPEG data itself is copied byte for byte, never re-encoded. */
    fun tag(cr: ContentResolver, uri: Uri, fields: Map<String, String>): Boolean = runCatching {
        val bytes = cr.openInputStream(uri)?.use { it.readBytes() } ?: return false
        val tagged = Xmp.write(bytes, fields) ?: return false
        // "rwt": truncate, so the new (longer) file never keeps a stale tail
        cr.openOutputStream(uri, "rwt")?.use { it.write(tagged) } ?: return false
        true
    }.getOrDefault(false)

    /** Encoded JPEG bytes with the fields added (the bytes unchanged if they can't be tagged). */
    fun tagBytes(jpeg: ByteArray, fields: Map<String, String>): ByteArray = Xmp.write(jpeg, fields) ?: jpeg
}
