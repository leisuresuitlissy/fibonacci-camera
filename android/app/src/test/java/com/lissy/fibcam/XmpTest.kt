package com.lissy.fibcam

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class XmpTest {
    /** A tiny JPEG-shaped byte stream: SOI, an EXIF APP1, then image data the writer must leave alone. */
    private fun jpeg(vararg extra: ByteArray): ByteArray {
        val exif = seg(0xE1, "Exif\u0000\u0000II*\u0000".toByteArray(Charsets.ISO_8859_1))
        val data = byteArrayOf(0xFF.toByte(), 0xDA.toByte(), 0, 4, 1, 2, 9, 8, 7, 0xFF.toByte(), 0xD9.toByte())
        return byteArrayOf(0xFF.toByte(), 0xD8.toByte()) + exif + extra.fold(ByteArray(0)) { a, b -> a + b } + data
    }
    private fun seg(m: Int, body: ByteArray): ByteArray {
        val len = body.size + 2
        return byteArrayOf(0xFF.toByte(), m.toByte(), (len shr 8).toByte(), len.toByte()) + body
    }
    private fun xmp(packet: String) = seg(0xE1, "http://ns.adobe.com/xap/1.0/\u0000".toByteArray(Charsets.ISO_8859_1) + packet.toByteArray())
    private fun tail(b: ByteArray) = b.copyOfRange(b.size - 11, b.size)

    private val plasticThirds = Xmp.Capture("Plastic", "Thirds", null)

    @Test fun originalAndCopyShareTheCaptureButNotTheAppliedLook() {
        val src = jpeg()
        val orig = Xmp.write(src, plasticThirds.fields() + (Xmp.APPLIED_LOOK to Xmp.OFF))!!
        val copy = Xmp.write(src, plasticThirds.fields() + (Xmp.APPLIED_LOOK to "Plastic"))!!
        assertEquals(mapOf("CaptureLook" to "Plastic", "CaptureComposition" to "Thirds", "AppliedLook" to "Off"), Xmp.read(orig))
        assertEquals("Plastic", Xmp.read(copy)["AppliedLook"])
        assertArrayEquals(tail(src), tail(orig))                          // image data untouched
        assertTrue(String(orig, Charsets.ISO_8859_1).indexOf("Exif") < String(orig, Charsets.ISO_8859_1).indexOf("xap/1.0"))
    }

    @Test fun uiNamesNotInternalOnes() {
        assertEquals("Plastic", Xmp.lookName(ArtMode.HOLGA))
        assertEquals("Off", Xmp.lookName(ArtMode.OFF))
        assertEquals("Off", Xmp.guideName(Guide.OFF))
        assertEquals("Thirds", Xmp.guideName(Guide.THIRDS))
        assertEquals("Bottom right", Xmp.variantName(Guide.SPIRAL, 3, false))
        assertEquals("Diagonal B", Xmp.variantName(Guide.TRIANGLES, 0, true))
        assertNull(Xmp.variantName(Guide.THIRDS, 0, false))
    }

    @Test fun otherXmpIsKeptAndRetaggingReplacesOnlyOurs() {
        val other = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">" +
            "<rdf:Description rdf:about=\"\" xmlns:GCamera=\"http://ns.google.com/photos/1.0/camera/\" GCamera:MotionPhoto=\"1\"/></rdf:RDF></x:xmpmeta>"
        val once = Xmp.write(jpeg(xmp(other)), plasticThirds.fields() + (Xmp.APPLIED_LOOK to Xmp.OFF))!!
        val twice = Xmp.write(once, Xmp.Capture("Off", "Off", null).fields() + (Xmp.APPLIED_LOOK to Xmp.OFF))!!
        val s = String(twice, Charsets.UTF_8)
        assertTrue(s.contains("GCamera:MotionPhoto=\"1\""))
        assertEquals(1, Regex("<crookedlight:CaptureLook>").findAll(s).count())
        assertEquals("Off", Xmp.read(twice)["CaptureLook"])
        assertEquals(1, Regex("xap/1.0/").findAll(s).count())             // still one XMP packet
    }

    @Test fun notAJpegIsLeftAlone() {
        assertNull(Xmp.write(byteArrayOf(1, 2, 3, 4), plasticThirds.fields()))
    }
}
