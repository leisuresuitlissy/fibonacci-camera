package com.lissy.fibcam.gl

import android.graphics.Bitmap
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLExt
import android.opengl.GLES30
import android.opengl.GLUtils
import com.lissy.fibcam.ArtMode
import com.lissy.fibcam.FocusMask
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

/**
 * Crooked Light GL: saved photos, the editor's preview and its saved copies through [GlLooks]: a private GLES 3
 * context on its own thread, the photo in as a texture, the finished picture read back into a software bitmap
 * (the OpenGL counterpart of Art.render). Failures throw: a Look is never silently dropped.
 */
object GlOffscreen {
    private val thread = Executors.newSingleThreadExecutor { Thread(it, "gl-offscreen") }
    private var display = EGL14.EGL_NO_DISPLAY
    private var context = EGL14.EGL_NO_CONTEXT
    private var surface = EGL14.EGL_NO_SURFACE
    private var looks: GlLooks? = null
    var maxTexture = 0; private set

    /**
     * Blocks until the photo is rendered. Photos larger than the GPU's texture limit are scaled down to fit.
     * [fr]: the frame the Look is measured against (org x, y, width, height in [src] pixels), null = the whole picture.
     */
    fun render(src: Bitmap, mode: ArtMode, raw: FloatArray, seed: Float, m: FocusMask, fr: FloatArray? = null): Bitmap =
        try { thread.submit<Bitmap> { renderNow(src, mode, raw, seed, m, fr) }.get() }
        catch (e: java.util.concurrent.ExecutionException) { throw e.cause ?: e }

    private fun setup() {
        if (looks != null) return
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        val ver = IntArray(2); check(EGL14.eglInitialize(display, ver, 0, ver, 1))
        val cfg = arrayOfNulls<EGLConfig>(1); val n = IntArray(1)
        EGL14.eglChooseConfig(display, intArrayOf(
            EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8, EGL14.EGL_NONE), 0, cfg, 0, 1, n, 0)
        check(n[0] > 0) { "no GLES 3 config" }
        context = EGL14.eglCreateContext(display, cfg[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
        check(context != EGL14.EGL_NO_CONTEXT) { "no GLES 3 context" }
        surface = EGL14.eglCreatePbufferSurface(display, cfg[0], intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
        check(EGL14.eglMakeCurrent(display, surface, surface, context))
        val mx = IntArray(1); GLES30.glGetIntegerv(GLES30.GL_MAX_TEXTURE_SIZE, mx, 0); maxTexture = mx[0]
        looks = GlLooks()
    }

    private fun renderNow(src0: Bitmap, mode: ArtMode, raw: FloatArray, seed: Float, m: FocusMask, fr0: FloatArray?): Bitmap {
        setup()
        val lk = looks!!
        val longSide = maxOf(src0.width, src0.height)
        var k = 1f
        val src = if (longSide <= maxTexture) src0 else {
            k = maxTexture.toFloat() / longSide
            android.util.Log.w("CLGL", "photo ${src0.width}x${src0.height} is over the GPU limit $maxTexture: rendered at ${k}x")
            Bitmap.createScaledBitmap(src0, (src0.width * k).toInt(), (src0.height * k).toInt(), true)
        }
        val fr = fr0?.let { f -> FloatArray(4) { f[it] * k } }
        val w = src.width; val h = src.height
        val input = lk.target("photo", w, h, mips = mode == ArtMode.TILT_SHIFT)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, input.tex)
        GLUtils.texSubImage2D(GLES30.GL_TEXTURE_2D, 0, 0, 0, if (src.config == Bitmap.Config.ARGB_8888) src else src.copy(Bitmap.Config.ARGB_8888, false))
        val out = lk.render(mode, raw, seed, m, input, fr)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, out.fbo)
        GLES30.glPixelStorei(GLES30.GL_PACK_ALIGNMENT, 1)
        // Read back in strips: a direct buffer lives on the Java heap on Android, and a whole 12 MP frame
        // (48 MB) can exceed a small heap. Row 0 of the framebuffer is the top of the picture, so no flip.
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bmp)
        val rows = maxOf(1, minOf(h, (4 shl 20) / (w * 4)))
        val buf = ByteBuffer.allocateDirect(w * rows * 4).order(ByteOrder.nativeOrder())
        val strip = Bitmap.createBitmap(w, rows, Bitmap.Config.ARGB_8888)
        var y = 0
        while (y < h) {
            val n = minOf(rows, h - y)
            buf.rewind()
            GLES30.glReadPixels(0, y, w, n, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, buf)
            buf.rewind(); strip.copyPixelsFromBuffer(buf)
            canvas.drawBitmap(strip, android.graphics.Rect(0, 0, w, n), android.graphics.Rect(0, y, w, y + n), null)
            y += n
        }
        strip.recycle()
        val err = GLES30.glGetError(); check(err == GLES30.GL_NO_ERROR) { "GL error $err" }
        if (src !== src0) src.recycle()
        if (w.toLong() * h > 3_000_000L) lk.releaseTargets()   // full-size photos: keep the compiled programs, free the big textures
        return bmp
    }
}
