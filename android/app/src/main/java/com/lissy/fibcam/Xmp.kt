package com.lissy.fibcam

/**
 * What Crooked Light records inside each saved JPEG, as XMP in its own namespace, so it travels with the file
 * when it's copied or shared.
 *
 * Capture fields say what was selected when the shutter was pressed (the names the UI shows, "Off" when off).
 * They are the same on every file one press makes. The Composition is the guide used to frame the shot; it
 * doesn't mean guide lines are in the picture.
 *
 * AppliedLook says what Look is actually in this file's pixels: "Off" on the original, the Look on its
 * processed copy. ExportLook is only on Edit-a-copy exports: the Look that export applied.
 *
 * Any XMP a file already has is kept; only Crooked Light's own block is added or replaced.
 */
object Xmp {
    const val NS = "http://ns.lissy.fibcam/crookedlight/1.0/"
    const val PREFIX = "crookedlight"
    const val OFF = "Off"

    const val CAPTURE_LOOK = "CaptureLook"
    const val CAPTURE_COMPOSITION = "CaptureComposition"
    const val CAPTURE_COMPOSITION_VARIANT = "CaptureCompositionVariant"
    const val APPLIED_LOOK = "AppliedLook"
    const val EXPORT_LOOK = "ExportLook"
    private val CAPTURE_KEYS = listOf(CAPTURE_LOOK, CAPTURE_COMPOSITION, CAPTURE_COMPOSITION_VARIANT)

    /** The selections at the moment of the shutter press. */
    data class Capture(val look: String, val composition: String, val variant: String?) {
        fun fields(): Map<String, String> = buildMap {
            put(CAPTURE_LOOK, look); put(CAPTURE_COMPOSITION, composition)
            if (variant != null) put(CAPTURE_COMPOSITION_VARIANT, variant)
        }
    }

    /** The UI name of a Look, or "Off" for none. */
    fun lookName(m: ArtMode): String =
        if (m == ArtMode.OFF) OFF else Catalog.looks.firstOrNull { it.first == m }?.second ?: m.label

    /** The UI name of a guide, or "Off" for none. */
    fun guideName(g: Guide): String =
        if (g == Guide.OFF) OFF else Catalog.guides.firstOrNull { it.first == g }?.second ?: g.label

    /** The guide's selected variant as the UI names it (Spiral's corner, Triangle's diagonal), or null if it has none. */
    fun variantName(g: Guide, quadrant: Int, triFlip: Boolean): String? = when (g) {
        Guide.SPIRAL -> Catalog.variants(g).getOrNull(quadrant)?.first
        Guide.TRIANGLES -> Catalog.variants(g).getOrNull(if (triFlip) 1 else 0)?.first
        else -> null
    }

    /** Only the capture fields of what [read] found (an export carries these over; nothing is guessed). */
    fun captureOf(found: Map<String, String>): Map<String, String> = found.filterKeys { it in CAPTURE_KEYS }

    // ------------------------------------------------------------------ JPEG
    private const val XMP_ID = "http://ns.adobe.com/xap/1.0/\u0000"
    private val XMP_ID_BYTES = XMP_ID.toByteArray(Charsets.ISO_8859_1)
    private const val MAX_PACKET = 65535 - 2 - 29

    private class Seg(val marker: Int, val start: Int, val end: Int)   // start = the 0xFF, end exclusive

    /** The header segments before the image data (SOI excluded), or null if this isn't a JPEG we can walk. */
    private fun segments(j: ByteArray): List<Seg>? {
        if (j.size < 4 || j[0] != 0xFF.toByte() || j[1] != 0xD8.toByte()) return null
        val out = ArrayList<Seg>()
        var i = 2
        while (i + 4 <= j.size) {
            if (j[i] != 0xFF.toByte()) return null
            val m = j[i + 1].toInt() and 0xFF
            if (m == 0xFF) { i++; continue }                           // fill byte
            if (m == 0xDA || m == 0xD9) return out                     // image data starts: the header is done
            val len = ((j[i + 2].toInt() and 0xFF) shl 8) or (j[i + 3].toInt() and 0xFF)
            if (len < 2 || i + 2 + len > j.size) return null
            out += Seg(m, i, i + 2 + len)
            i += 2 + len
        }
        return null
    }

    private fun isXmp(j: ByteArray, s: Seg): Boolean {
        if (s.marker != 0xE1 || s.end - s.start - 4 < XMP_ID_BYTES.size) return false
        for (k in XMP_ID_BYTES.indices) if (j[s.start + 4 + k] != XMP_ID_BYTES[k]) return false
        return true
    }

    private fun packetOf(j: ByteArray, s: Seg) = String(j, s.start + 4 + XMP_ID_BYTES.size, s.end - s.start - 4 - XMP_ID_BYTES.size, Charsets.UTF_8)

    /** Crooked Light's fields in a JPEG's XMP (empty if it has none). */
    fun read(jpeg: ByteArray): Map<String, String> {
        val segs = segments(jpeg) ?: return emptyMap()
        val s = segs.firstOrNull { isXmp(jpeg, it) } ?: return emptyMap()
        return parse(packetOf(jpeg, s))
    }

    fun parse(packet: String): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        // elements (how this app writes them) and attributes (how other XMP tools may rewrite them)
        Regex("<$PREFIX:(\\w+)>([^<]*)</$PREFIX:\\1>").findAll(packet).forEach { out[it.groupValues[1]] = unescape(it.groupValues[2]) }
        Regex("\\s$PREFIX:(\\w+)=\"([^\"]*)\"").findAll(packet).forEach { out.putIfAbsent(it.groupValues[1], unescape(it.groupValues[2])) }
        return out
    }

    /**
     * The JPEG with Crooked Light's fields written into its XMP, every other byte kept (no re-encoding).
     * Null if the file can't be tagged safely, in which case it should be left as it is.
     */
    fun write(jpeg: ByteArray, fields: Map<String, String>): ByteArray? {
        val segs = segments(jpeg) ?: return null
        val old = segs.firstOrNull { isXmp(jpeg, it) }
        val block = description(fields)
        val packet = if (old == null) wrap(block) else merge(packetOf(jpeg, old), block) ?: return null
        val body = packet.toByteArray(Charsets.UTF_8)
        if (body.size > MAX_PACKET) return null
        val len = 2 + XMP_ID_BYTES.size + body.size
        val seg = ByteArray(2 + len).also {
            it[0] = 0xFF.toByte(); it[1] = 0xE1.toByte(); it[2] = (len shr 8).toByte(); it[3] = len.toByte()
            System.arraycopy(XMP_ID_BYTES, 0, it, 4, XMP_ID_BYTES.size)
            System.arraycopy(body, 0, it, 4 + XMP_ID_BYTES.size, body.size)
        }
        // replace the old packet in place; a new one goes after the leading APP0/APP1 (JFIF, EXIF), as XMP usually sits
        val (cutFrom, cutTo) = if (old != null) old.start to old.end else {
            var at = 2
            for (s in segs) { if (s.marker == 0xE0 || s.marker == 0xE1) at = s.end else break }
            at to at
        }
        val out = ByteArray(jpeg.size - (cutTo - cutFrom) + seg.size)
        System.arraycopy(jpeg, 0, out, 0, cutFrom)
        System.arraycopy(seg, 0, out, cutFrom, seg.size)
        System.arraycopy(jpeg, cutTo, out, cutFrom + seg.size, jpeg.size - cutTo)
        return out
    }

    private fun description(fields: Map<String, String>): String = buildString {
        append("<rdf:Description rdf:about=\"\" xmlns:$PREFIX=\"$NS\">")
        for ((k, v) in fields) append("<$PREFIX:$k>").append(escape(v)).append("</$PREFIX:$k>")
        append("</rdf:Description>")
    }

    private fun wrap(block: String) =
        "<?xpacket begin=\"﻿\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>" +
            "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">" +
            block + "</rdf:RDF></x:xmpmeta><?xpacket end=\"w\"?>"

    /** The existing packet with any earlier Crooked Light block swapped for the new one; null if it has no rdf:RDF to add to. */
    private fun merge(packet: String, block: String): String? {
        // take out only Crooked Light's own properties, wherever another tool may have moved them; then drop a
        // description that held nothing else (one that holds other properties stays)
        val cleaned = packet
            .replace(Regex("<$PREFIX:(\\w+)>[^<]*</$PREFIX:\\1>"), "")
            .replace(Regex("\\s$PREFIX:\\w+=\"[^\"]*\""), "")
            .replace(Regex("<rdf:Description rdf:about=\"\" xmlns:$PREFIX=\"${Regex.escape(NS)}\"\\s*(/>|>\\s*</rdf:Description>)"), "")
        val end = cleaned.lastIndexOf("</rdf:RDF>")
        if (end < 0) return null
        return cleaned.substring(0, end) + block + cleaned.substring(end)
    }

    private fun escape(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
    private fun unescape(s: String) = s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&amp;", "&")
}
