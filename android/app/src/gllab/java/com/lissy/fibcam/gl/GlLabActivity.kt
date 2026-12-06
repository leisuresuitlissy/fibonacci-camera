package com.lissy.fibcam.gl

import android.content.ContentValues
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.GLSurfaceView
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import android.view.Gravity
import android.view.Surface
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.activity.ComponentActivity
import com.lissy.fibcam.Art
import com.lissy.fibcam.ArtMode
import com.lissy.fibcam.Focus
import com.lissy.fibcam.Recipe
import java.io.File
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

/**
 * PROTOTYPE, separate app ("Crooked Light GL"). The back camera through OpenGL ES with Plastic or Tilt Shift at
 * their factory settings, a frame-rate readout, and a shutter that saves the original, the OpenGL render and,
 * on Android 13+, the current AGSL render of the same photo, so the two can be compared on the phone.
 *
 * CI hooks: `-e glLab compare` renders files/lab/spec.txt through both renderers; `-e glLab live:HOLGA`
 * opens on a Look and `-e glAuto shoot` takes a picture a few seconds later.
 */
class GlLabActivity : ComponentActivity() {
    private lateinit var glView: GLSurfaceView
    private lateinit var stats: TextView
    private val renderer = Renderer()
    private val glExec = Executor { glView.queueEvent(it) }
    private val saveExec = Executors.newSingleThreadExecutor()
    private var capture: ImageCapture? = null
    @Volatile private var mode = ArtMode.HOLGA
    private val seed = 0.37f
    private val labDir: File? get() = getExternalFilesDir("lab")

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        val lab = intent?.getStringExtra("glLab")
        if (lab == "compare") { runCompare(); }
        lab?.takeIf { it.startsWith("live:") }?.let { mode = runCatching { ArtMode.valueOf(it.removePrefix("live:")) }.getOrDefault(mode) }

        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        glView = GLSurfaceView(this).apply {
            setEGLContextClientVersion(3)
            setRenderer(renderer)
            renderMode = GLSurfaceView.RENDERMODE_WHEN_DIRTY
        }
        root.addView(glView, FrameLayout.LayoutParams(-1, -1))
        stats = TextView(this).apply {
            setTextColor(Color.WHITE); textSize = 12f; setBackgroundColor(0x99000000.toInt()); setPadding(24, 16, 24, 16)
            text = "OpenGL ES prototype · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})"
        }
        root.addView(stats, FrameLayout.LayoutParams(-1, -2, Gravity.TOP).apply { topMargin = 60 })
        val bar = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER; setPadding(8, 8, 8, 8) }
        fun btn(t: String, on: () -> Unit) = Button(this).apply { text = t; isAllCaps = false; setOnClickListener { on() } }.also { bar.addView(it) }
        btn("Off") { mode = ArtMode.OFF; glView.requestRender() }
        btn("Plastic") { mode = ArtMode.HOLGA; glView.requestRender() }
        btn("Tilt Shift") { mode = ArtMode.TILT_SHIFT; glView.requestRender() }
        btn("Shoot") { shoot() }
        root.addView(bar, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM).apply { bottomMargin = 80 })
        setContentView(root)

        if (checkSelfPermission(android.Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED)
            requestPermissions(arrayOf(android.Manifest.permission.CAMERA), 1)
        if (intent?.getStringExtra("glAuto") == "shoot") glView.postDelayed({ shoot() }, 9000)
    }

    override fun onRequestPermissionsResult(rc: Int, p: Array<String>, r: IntArray) {
        super.onRequestPermissionsResult(rc, p, r)
        if (r.firstOrNull() == PackageManager.PERMISSION_GRANTED) bindCamera()
    }
    override fun onResume() { super.onResume(); glView.onResume() }
    override fun onPause() { glView.onPause(); super.onPause() }

    private var cameraBound = false
    private var sensorRot = 90
    private fun bindCamera() {
        if (cameraBound || !renderer.ready || checkSelfPermission(android.Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) return
        cameraBound = true
        val f = ProcessCameraProvider.getInstance(this)
        f.addListener({
            val cp = f.get()
            val sel = ResolutionSelector.Builder().setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY).build()
            val preview = Preview.Builder().setResolutionSelector(sel).build()
            val cap = ImageCapture.Builder().setResolutionSelector(sel).setCaptureMode(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY).build()
            preview.setSurfaceProvider(glExec) { req -> renderer.provide(req) }
            cp.unbindAll()
            val cam = cp.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, preview, cap)
            sensorRot = cam.cameraInfo.sensorRotationDegrees
            capture = cap
        }, ContextCompat.getMainExecutor(this))
    }

    // ------------------------------------------------------------------ live viewfinder
    private inner class Renderer : GLSurfaceView.Renderer {
        @Volatile var ready = false
        private var looks: GlLooks? = null
        private var oes = 0
        private var st: SurfaceTexture? = null
        private var bufW = 0; private var bufH = 0
        private var info: SurfaceRequest.TransformationInfo? = null
        private var viewW = 1; private var viewH = 1
        private val stm = FloatArray(16); private val xf = FloatArray(16)
        private var frames = 0; private var workMs = 0.0; private var windowStart = 0L; private var lastLog = ""

        override fun onSurfaceCreated(gl: GL10?, c: EGLConfig?) {
            looks = GlLooks()
            val t = IntArray(1); GLES30.glGenTextures(1, t, 0); oes = t[0]
            GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oes)
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
            GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
            ready = true
            runOnUiThread { bindCamera() }
        }

        override fun onSurfaceChanged(gl: GL10?, w: Int, h: Int) { viewW = w; viewH = h }

        fun provide(req: SurfaceRequest) {
            st?.release()
            val tex = SurfaceTexture(oes).apply {
                setDefaultBufferSize(req.resolution.width, req.resolution.height)
                setOnFrameAvailableListener { glView.requestRender() }
            }
            st = tex; bufW = req.resolution.width; bufH = req.resolution.height
            val s = Surface(tex)
            req.setTransformationInfoListener(glExec) { info = it }
            req.provideSurface(s, glExec) { s.release() }
        }

        override fun onDrawFrame(gl: GL10?) {
            val lk = looks ?: return
            val tex = st ?: return
            val inf = info ?: return
            tex.updateTexImage(); tex.getTransformMatrix(stm)
            // With the camera transform in the SurfaceTexture (the usual case) its matrix already turns the sensor
            // upright for a portrait phone; otherwise apply CameraX's rotation ourselves.
            val camXf = inf.hasCameraTransform()
            val extra = if (camXf) 0 else inf.rotationDegrees
            val swap = (if (camXf) sensorRot else inf.rotationDegrees) % 180 == 90
            val upW = if (swap) bufH else bufW; val upH = if (swap) bufW else bufH
            // the live picture is processed at most 1080 × 1440 (about the viewfinder's own size in the app)
            val k = minOf(1f, 1440f / maxOf(upW, upH))
            val fw = (upW * k).toInt(); val fh = (upH * k).toInt()
            uprightToTexture(extra, xf)
            val t0 = SystemClock.elapsedRealtimeNanos()
            val m = mode
            val cam = lk.target("cam", fw, fh, mips = m == ArtMode.TILT_SHIFT)
            lk.camera(oes, xf, cam)
            val v = m.defaults
            val out = if (m == ArtMode.OFF) cam else lk.render(m, v, seed, Focus.resolve(m, v, false, null, null, null, fw.toFloat() / fh), cam)
            // fit the 3:4 picture into the view, like the app's viewfinder (FIT_CENTER)
            val s = minOf(viewW.toFloat() / fw, viewH.toFloat() / fh)
            val bw = fw * s; val bh = fh * s
            GLES30.glClearColor(0f, 0f, 0f, 1f)
            lk.blit(out, viewW, viewH, (viewW - bw) / 2f, (viewH - bh) / 2f, bw, bh)
            GLES30.glFinish()   // so the time below is the GPU work for this frame, not just command submission
            val t1 = SystemClock.elapsedRealtimeNanos()
            frames++; workMs += (t1 - t0) / 1e6
            if (windowStart == 0L) windowStart = t1
            if (t1 - windowStart > 2_000_000_000L) {
                val fps = frames * 1e9 / (t1 - windowStart)
                val line = "%s · %.1f fps · %.1f ms GPU/frame · %d×%d · camera %d×%d · API %d · %s".format(
                    if (m == ArtMode.HOLGA) "PLASTIC" else m.name, fps, workMs / frames, fw, fh, bufW, bufH, Build.VERSION.SDK_INT,
                    GLES30.glGetString(GLES30.GL_RENDERER))
                Log.i("GlLab", "LIVE $line")
                if (line != lastLog) { lastLog = line; runOnUiThread { stats.text = "OpenGL ES prototype\n$line" } }
                frames = 0; workMs = 0.0; windowStart = t1
            }
        }

        /** The camera-copy pass's matrix: output uv (y down, upright) → buffer → SurfaceTexture coordinates. */
        private fun uprightToTexture(rot: Int, out: FloatArray) {
            fun st(u: Float, v: Float): FloatArray {
                val (bx, by) = when (rot) { 90 -> v to 1f - u; 180 -> 1f - u to 1f - v; 270 -> 1f - v to u; else -> u to v }
                return floatArrayOf(bx, 1f - by)   // quad coordinates: t runs up
            }
            val o = st(0f, 0f); val ux = st(1f, 0f); val vy = st(0f, 1f)
            val a = floatArrayOf(
                ux[0] - o[0], ux[1] - o[1], 0f, 0f,
                vy[0] - o[0], vy[1] - o[1], 0f, 0f,
                0f, 0f, 1f, 0f,
                o[0], o[1], 0f, 1f)
            android.opengl.Matrix.multiplyMM(out, 0, stm, 0, a, 0)
        }
    }

    // ------------------------------------------------------------------ saved photo
    private fun shoot() {
        val cap = capture ?: run { Toast.makeText(this, "Camera not ready", Toast.LENGTH_SHORT).show(); return }
        val m = mode
        cap.takePicture(saveExec, object : ImageCapture.OnImageCapturedCallback() {
            override fun onCaptureSuccess(img: ImageProxy) {
                val rot = img.imageInfo.rotationDegrees
                var src = img.toBitmap()
                img.close()
                if (rot != 0) src = Bitmap.createBitmap(src, 0, 0, src.width, src.height, Matrix().apply { postRotate(rot.toFloat()) }, true)
                saveTrio(src, m)
            }
            override fun onError(e: ImageCaptureException) { toast("Capture failed: ${e.message}") }
        })
    }

    private fun saveTrio(src: Bitmap, m: ArtMode) {
        val name = "FIB_GL_" + java.text.SimpleDateFormat("yyyyMMdd_HHmmss", java.util.Locale.US).format(java.util.Date())
        val tag = if (m == ArtMode.HOLGA) "plastic" else m.fileTag
        runCatching {
            save(src, "${name}_original")
            var note = "original"
            if (m != ArtMode.OFF) {
                val v = m.defaults
                val mask = Focus.resolve(m, v, false, null, null, null, src.width.toFloat() / src.height)
                val t0 = SystemClock.elapsedRealtime()
                val gl = Art.finish(GlOffscreen.render(src, m, v, seed, mask), m)
                val glMs = SystemClock.elapsedRealtime() - t0
                save(gl, "${name}_${tag}_opengl"); note += " + OpenGL (${glMs} ms)"
                if (Build.VERSION.SDK_INT >= 33) {
                    val t1 = SystemClock.elapsedRealtime()
                    val ag = Art.finish(Art.render(src, Recipe(m, v, seed, false, mask)), m)
                    val agMs = SystemClock.elapsedRealtime() - t1
                    save(ag, "${name}_${tag}_agsl"); note += " + AGSL (${agMs} ms)"
                }
                Log.i("GlLab", "SHOT $m ${src.width}x${src.height} $note maxTex=${GlOffscreen.maxTexture}")
            }
            labDir?.let { File(it, "shot_${m.name}.done").writeText("$name ${src.width}x${src.height} $note") }
            toast("Saved $note")
        }.onFailure { Log.e("GlLab", "save failed", it); toast("Save failed: ${it.message}") }
    }

    private fun save(b: Bitmap, name: String) {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Crooked Light GL prototype")
        }
        val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: error("no destination")
        contentResolver.openOutputStream(uri).use { b.compress(Bitmap.CompressFormat.JPEG, 95, it!!) }
        // CI pulls these copies from the app's own folder
        labDir?.let { d -> File(d, "out").apply { mkdirs() }.let { File(it, "$name.jpg").outputStream().use { o -> b.compress(Bitmap.CompressFormat.JPEG, 95, o) } } }
    }

    private fun toast(s: String) = runOnUiThread { Toast.makeText(this, s, Toast.LENGTH_LONG).show() }

    // ------------------------------------------------------------------ CI: same image, same settings, both renderers
    /** Line format as the Look lab: `name|fixture|MODE|slot=percent,...` (slot 5 takes a variation index). */
    private fun runCompare() {
        val dir = labDir ?: return
        val spec = File(dir, "spec.txt").takeIf { it.exists() } ?: return
        Thread {
            val out = File(dir, "out").apply { mkdirs() }
            val log = StringBuilder()
            val cache = HashMap<String, Bitmap>()
            spec.readLines().filter { it.isNotBlank() && !it.startsWith("#") }.forEach { line ->
                val f = line.split("|")
                runCatching {
                    val m = ArtMode.valueOf(f[2])
                    val v = m.defaults
                    f.getOrNull(3)?.takeIf { it.isNotBlank() }?.split(",")?.forEach { kv ->
                        val (k, x) = kv.split("="); val i = k.toInt(); v[i] = if (i == 5) x.toFloat() else x.toFloat() / 100f
                    }
                    val src = cache.getOrPut(f[1]) { BitmapFactory.decodeFile(File(dir, f[1]).path).copy(Bitmap.Config.ARGB_8888, false) }
                    val mask = Focus.resolve(m, v, false, null, null, null, src.width.toFloat() / src.height)
                    GlOffscreen.render(src, m, v, seed, mask).recycle()   // warm-up (shader compile) so the timing is the render
                    val t0 = SystemClock.elapsedRealtime()
                    val gl = Art.finish(GlOffscreen.render(src, m, v, seed, mask), m)
                    val glMs = SystemClock.elapsedRealtime() - t0
                    File(out, "${f[0]}__gl.png").outputStream().use { gl.compress(Bitmap.CompressFormat.PNG, 100, it) }
                    var agMs = -1L
                    if (Build.VERSION.SDK_INT >= 33) {
                        Art.render(src, Recipe(m, v, seed, false, mask)).recycle()
                        val t1 = SystemClock.elapsedRealtime()
                        val ag = Art.finish(Art.render(src, Recipe(m, v, seed, false, mask)), m)
                        agMs = SystemClock.elapsedRealtime() - t1
                        File(out, "${f[0]}__agsl.png").outputStream().use { ag.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        ag.recycle()
                    }
                    log.append("${f[0]} ${src.width}x${src.height} -> ${gl.width}x${gl.height} gl=${glMs}ms agsl=${agMs}ms\n")
                    gl.recycle()
                }.onFailure { log.append("${f[0]} ERROR $it\n"); Log.e("GlLab", "compare ${f[0]}", it) }
            }
            File(out, "timing.txt").writeText("API ${Build.VERSION.SDK_INT} maxTex=${GlOffscreen.maxTexture}\n$log")
            File(dir, "done").writeText("ok")
        }.start()
    }
}
