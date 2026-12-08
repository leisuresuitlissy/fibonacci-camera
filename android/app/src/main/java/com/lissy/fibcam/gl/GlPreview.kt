package com.lissy.fibcam.gl

import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.GLUtils
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import androidx.camera.core.CameraEffect
import androidx.camera.core.SurfaceOutput
import androidx.camera.core.SurfaceProcessor
import androidx.camera.core.SurfaceRequest
import com.lissy.fibcam.ArtMode
import com.lissy.fibcam.FocusMask
import java.util.concurrent.Executor

/**
 * Crooked Light GL: the viewfinder's Look on OpenGL ES, as a CameraX preview effect. On Android 13+ the original
 * app puts the Look on the camera layer as a RenderEffect (AGSL); here CameraX hands every preview frame to this
 * processor, which draws it upright (CameraX's crop, rotation and mirroring), lays the first exposure of a double
 * exposure over it, runs the Look through [GlLooks] and hands the result on to PreviewView. PreviewView, the
 * guides, the focus overlays and every control are untouched: they see the same 3:4 frame as before.
 *
 * Coordinates match the RenderEffect path: the output is exactly the viewfinder's frame (overlay.frame), so the
 * Look is measured against the whole output (org 0, res = its size) and the focus mask is in the same frame uv.
 */
class GlPreview(private val onError: (String) -> Unit, private val onLookError: (ArtMode, String) -> Unit) : SurfaceProcessor {
    /** What the viewfinder shows right now, set from the UI thread. */
    class Params(val mode: ArtMode, val raw: FloatArray, val seed: Float, val mask: FocusMask,
                 val ghost: Bitmap?, val blend: Int, val strength: Float,
                 /** The viewfinder frame's size on screen (px): the RenderEffect path runs the Look at exactly this size. */
                 val frameW: Int = 0, val frameH: Int = 0)

    @Volatile var params = Params(ArtMode.OFF, FloatArray(9), 0f, FocusMask(), null, 0, 0f)
        set(v) { field = v; handler.post { if (lastFrameNs != 0L) draw(redraw = true) } }

    private val thread = HandlerThread("gl-preview").apply { start() }
    private val handler = Handler(thread.looper)
    val executor = Executor { handler.post(it) }

    private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var context: EGLContext = EGL14.EGL_NO_CONTEXT
    private var config: EGLConfig? = null
    private var pbuffer: EGLSurface = EGL14.EGL_NO_SURFACE
    private var looks: GlLooks? = null
    private var oes = 0
    private var input: SurfaceTexture? = null
    private var output: SurfaceOutput? = null
    private var window: EGLSurface = EGL14.EGL_NO_SURFACE
    private var outW = 0; private var outH = 0
    private var ghostTex = 0; private var ghostOf: Bitmap? = null
    private val stm = FloatArray(16); private val upd = FloatArray(16); private val xf = FloatArray(16)
    private var lastFrameNs = 0L
    private var failed = false
    private val brokenLooks = HashSet<ArtMode>()
    private var frames = 0; private var workMs = 0.0; private var windowStart = 0L

    fun effect(): CameraEffect = Effect(this)
    private class Effect(p: GlPreview) : CameraEffect(PREVIEW, p.executor, p, { e -> Log.e(TAG, "effect", e) })

    // ---------------------------------------------------------------- CameraX
    override fun onInputSurface(request: SurfaceRequest) {
        if (!setup()) { request.willNotProvideSurface(); return }
        input?.release()
        val st = SurfaceTexture(oes).apply {
            setDefaultBufferSize(request.resolution.width, request.resolution.height)
            setOnFrameAvailableListener({ draw(redraw = false) }, handler)
        }
        input = st
        val s = Surface(st)
        request.provideSurface(s, executor) {
            s.release()
            if (input === st) { st.release(); input = null }
        }
    }

    override fun onOutputSurface(surfaceOutput: SurfaceOutput) {
        if (!setup()) { surfaceOutput.close(); return }
        dropWindow()
        output?.close()
        val surface = surfaceOutput.getSurface(executor) { ev ->
            if (output === ev.surfaceOutput) { dropWindow(); output = null }
            ev.surfaceOutput.close()
        }
        output = surfaceOutput
        outW = surfaceOutput.size.width; outH = surfaceOutput.size.height
        window = EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
        if (window == EGL14.EGL_NO_SURFACE) fail("eglCreateWindowSurface 0x" + Integer.toHexString(EGL14.eglGetError()))
        Log.i(TAG, "output ${outW}x$outH")
    }

    fun release() = handler.post {
        dropWindow(); output?.close(); output = null
        input?.release(); input = null
        if (display != EGL14.EGL_NO_DISPLAY) {
            EGL14.eglMakeCurrent(display, pbuffer, pbuffer, context)
            looks?.release(); looks = null
            if (ghostTex != 0) GLES30.glDeleteTextures(1, intArrayOf(ghostTex), 0)
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(display, pbuffer); EGL14.eglDestroyContext(display, context)
            EGL14.eglTerminate(display)
        }
        display = EGL14.EGL_NO_DISPLAY
        thread.quitSafely()
    }

    // ---------------------------------------------------------------- GL
    private fun setup(): Boolean {
        if (looks != null) return true
        if (failed) return false
        return runCatching {
            display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val ver = IntArray(2); check(EGL14.eglInitialize(display, ver, 0, ver, 1)) { "eglInitialize" }
            val cfg = arrayOfNulls<EGLConfig>(1); val n = IntArray(1)
            EGL14.eglChooseConfig(display, intArrayOf(
                EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
                EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
                EGL_RECORDABLE_ANDROID, 1, EGL14.EGL_NONE), 0, cfg, 0, 1, n, 0)
            check(n[0] > 0) { "no GLES 3 config" }
            config = cfg[0]
            context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
            check(context != EGL14.EGL_NO_CONTEXT) { "no GLES 3 context" }
            pbuffer = EGL14.eglCreatePbufferSurface(display, config, intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0)
            check(EGL14.eglMakeCurrent(display, pbuffer, pbuffer, context)) { "eglMakeCurrent" }
            val t = IntArray(1); GLES30.glGenTextures(1, t, 0); oes = t[0]
            GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oes)
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
            looks = GlLooks()
            Log.i(TAG, "GL ready: " + GLES30.glGetString(GLES30.GL_RENDERER) + " · " + GLES30.glGetString(GLES30.GL_VERSION))
            true
        }.getOrElse { fail("setup: ${it.message}"); false }
    }

    private fun dropWindow() {
        if (window != EGL14.EGL_NO_SURFACE) {
            EGL14.eglMakeCurrent(display, pbuffer, pbuffer, context)
            EGL14.eglDestroySurface(display, window)
            window = EGL14.EGL_NO_SURFACE
        }
    }

    /**
     * One frame. [redraw]: the settings changed, so the last camera frame is drawn again with them (a paused or
     * slow camera still shows a slider's change at once, as the RenderEffect path does).
     */
    private fun draw(redraw: Boolean) {
        val lk = looks ?: return
        val st = input ?: return
        val out = output
        // No screen surface yet (PreviewView hands it over after the camera has started) or not any more: the camera
        // frame is still taken off the input and dropped. Leaving it there fills the camera's few buffers, the camera
        // stops sending preview frames, and the viewfinder stays black even once the screen surface arrives.
        if (out == null || window == EGL14.EGL_NO_SURFACE || outW <= 0 || outH <= 0) { if (!redraw) runCatching { EGL14.eglMakeCurrent(display, pbuffer, pbuffer, context); st.updateTexImage() }; return }
        try {
            check(EGL14.eglMakeCurrent(display, window, window, context)) { "eglMakeCurrent window" }
            if (!redraw) { st.updateTexImage(); lastFrameNs = st.timestamp }
            if (lastFrameNs == 0L) return
            st.getTransformMatrix(stm)
            out.updateTransformMatrix(upd, stm)
            uprightToTexture(upd, xf)
            val p = params
            val t0 = SystemClock.elapsedRealtimeNanos()
            // The Look is worked out at the viewfinder frame's size on screen, as the original's RenderEffect runs it
            // there (grain, softness and blur are sized from that frame); before the first layout, at most 1440 px.
            val k = minOf(1f, 1440f / maxOf(outW, outH))
            val fw = if (p.frameW > 0 && p.frameH > 0) p.frameW else maxOf(1, (outW * k).toInt())
            val fh = if (p.frameW > 0 && p.frameH > 0) p.frameH else maxOf(1, (outH * k).toInt())
            val cam = lk.target("cam", fw, fh, mips = p.mode == ArtMode.TILT_SHIFT)
            val g = p.ghost?.takeIf { !it.isRecycled }
            lk.cameraGhost(oes, xf, cam, if (g != null) ghostTexture(g) else 0, coverXf(g, fw, fh), p.blend, p.strength)
            val res = if (p.mode == ArtMode.OFF || p.mode in brokenLooks) cam else try {
                lk.render(p.mode, p.raw, p.seed, p.mask, cam)
            } catch (e: Throwable) {
                // never a silent fallback: logged, reported to the UI once, and the plain picture shown meanwhile
                brokenLooks += p.mode
                Log.e(TAG, "LOOK FAILED ${p.mode.name}: ${e.message}")
                onLookError(p.mode, e.message ?: "")
                cam
            }
            GLES30.glClearColor(0f, 0f, 0f, 1f)
            lk.blit(res, outW, outH, 0f, 0f, outW.toFloat(), outH.toFloat())
            if (!redraw) EGLExt.eglPresentationTimeANDROID(display, window, lastFrameNs)
            EGL14.eglSwapBuffers(display, window)
            stats(p.mode, (SystemClock.elapsedRealtimeNanos() - t0) / 1e6, fw, fh)
        } catch (e: Throwable) {
            fail("frame: ${e.message}")
        }
    }

    private fun stats(m: ArtMode, ms: Double, fw: Int, fh: Int) {
        val now = SystemClock.elapsedRealtimeNanos()
        frames++; workMs += ms
        if (windowStart == 0L) windowStart = now
        if (now - windowStart > 3_000_000_000L) {
            Log.i(TAG, "LIVE %s · %.1f fps · %.1f ms CPU-side/frame · %dx%d of %dx%d".format(m.name, frames * 1e9 / (now - windowStart), workMs / frames, fw, fh, outW, outH))
            frames = 0; workMs = 0.0; windowStart = now
        }
    }

    private fun ghostTexture(b: Bitmap): Int {
        if (ghostOf === b && ghostTex != 0) return ghostTex
        if (ghostTex == 0) { val t = IntArray(1); GLES30.glGenTextures(1, t, 0); ghostTex = t[0] }
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, ghostTex)
        GlLooks.params(false)
        GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, if (b.config == Bitmap.Config.ARGB_8888) b else b.copy(Bitmap.Config.ARGB_8888, false), 0)
        ghostOf = b
        return ghostTex
    }

    /** Exposure.coverOnto / CENTER_CROP: output uv to the first exposure's uv, scaled to cover and centred. */
    private fun coverXf(g: Bitmap?, w: Int, h: Int): FloatArray {
        if (g == null) return floatArrayOf(1f, 1f, 0f, 0f)
        val s = maxOf(w.toFloat() / g.width, h.toFloat() / g.height)
        val sx = w / (s * g.width); val sy = h / (s * g.height)
        return floatArrayOf(sx, sy, 0.5f - 0.5f * sx, 0.5f - 0.5f * sy)
    }

    /** Output uv (y down) → the matrix CameraX gives (which already crops, rotates and mirrors) → texture coordinates. */
    private fun uprightToTexture(m: FloatArray, out: FloatArray) {
        val flip = floatArrayOf(1f, 0f, 0f, 0f, 0f, -1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 1f, 0f, 1f)
        android.opengl.Matrix.multiplyMM(out, 0, m, 0, flip, 0)
    }

    private fun fail(msg: String) {
        Log.e(TAG, "LIVE FAILED $msg")
        if (!failed) { failed = true; onError(msg) }
    }

    companion object {
        private const val TAG = "CLGL"
        private const val EGL_RECORDABLE_ANDROID = 0x3142
    }
}
