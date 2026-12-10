package com.lissy.fibcam.gl

import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.util.Log
import com.lissy.fibcam.Art
import com.lissy.fibcam.ArtMode
import com.lissy.fibcam.ArtShaders
import com.lissy.fibcam.FocusMask
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

/**
 * Crooked Light GL: every Look on OpenGL ES 3.0 (Android 10+), from the app's own Look source and values.
 * Must be used on a thread with a current GLES 3 context (the live view's GL thread, or [GlOffscreen]).
 *
 *  - Every Look but Tilt Shift: its AGSL body (Art.lookSource), ported by [GlslPort], in one pass, exactly as the
 *    Android 13+ path runs it as one RuntimeShader. Identical maths.
 *  - Tilt Shift: the same structure as TiltFx (five blur levels, each double the last, sharp picture on top, then
 *    TILT_GRADE), with GL's own miniature tuning (Lissy, 7 Dec): blur that grows linearly from the band's edge,
 *    a 1.5x larger radius and a punchier grade (see TILT_COMPOSE, radius, miniatureGrade). The one part that cannot be shared is the
 *    platform blur (RenderEffect.createBlurEffect, API 31+): here it is a separable Gaussian on a mip-mapped
 *    copy, with HWUI's radius-to-sigma rule (0.57735 × radius + 0.5).
 */
class GlLooks {
    class Target(val tex: Int, val fbo: Int, val w: Int, val h: Int, val mips: Boolean)

    private val progs = HashMap<String, Int>()
    private val targets = HashMap<String, Target>()
    private val vao = IntArray(1).also { GLES30.glGenVertexArrays(1, it, 0) }[0]

    fun program(key: String, frag: String): Int = progs.getOrPut(key) { link(GlslPort.VERT, frag, key) }

    /** A reusable render target, recreated only when its size changes (the live view reuses them every frame). */
    fun target(key: String, w: Int, h: Int, mips: Boolean = false): Target {
        targets[key]?.let { if (it.w == w && it.h == h && it.mips == mips) return it else free(it); targets.remove(key) }
        val t = IntArray(1); GLES30.glGenTextures(1, t, 0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, t[0])
        val levels = if (mips) 1 + floor(ln(max(w, h).toDouble()) / ln(2.0)).toInt() else 1
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, levels, GLES30.GL_RGBA8, w, h)
        params(mips)
        val f = IntArray(1); GLES30.glGenFramebuffers(1, f, 0)
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, f[0])
        GLES30.glFramebufferTexture2D(GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0, GLES30.GL_TEXTURE_2D, t[0], 0)
        check(GLES30.glCheckFramebufferStatus(GLES30.GL_FRAMEBUFFER) == GLES30.GL_FRAMEBUFFER_COMPLETE) { "framebuffer $key ${w}x$h" }
        return Target(t[0], f[0], w, h, mips).also { targets[key] = it }
    }

    fun releaseTargets() { targets.values.forEach { free(it) }; targets.clear() }

    fun release() {
        targets.values.forEach { free(it) }; targets.clear()
        progs.values.forEach { GLES30.glDeleteProgram(it) }; progs.clear()
    }

    /**
     * Runs [mode] over [src] (an upright picture, row 0 at the top) and returns the target holding the result.
     * [raw] are the slider values exactly as the app stores them; [m] the focus mask from Focus.resolve.
     * [fr]: the frame the Look is measured against (Art.setUniforms' org and res), in [src]'s pixels; null = all of it.
     */
    fun render(mode: ArtMode, raw: FloatArray, seed: Float, m: FocusMask, src: Target, fr: FloatArray? = null): Target {
        val w = src.w; val h = src.h
        val f = fr ?: floatArrayOf(0f, 0f, w.toFloat(), h.toFloat())
        return when (mode) {
            ArtMode.OFF -> src
            ArtMode.TILT_SHIFT -> tilt(raw, seed, m, src, f)
            else -> {
                val out = target("out", w, h)
                if (GlTune.needsMips(mode)) {   // Dream Lens reads wide, smooth glows from the mip levels
                    check(src.mips) { "${mode.name} needs a mip-mapped source" }
                    GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, src.tex); GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
                }
                pass(program(mode.name, GlslPort.fragment(GlTune.look(mode, Art.lookSource(mode)))), out) { p ->
                    lookUniforms(p, mode, raw, w, h, seed, m, f); bind(p, "content_tex", 0, src.tex)
                }
                out
            }
        }
    }

    private fun tilt(raw: FloatArray, seed: Float, m: FocusMask, src: Target, f: FloatArray): Target {
        val mode = ArtMode.TILT_SHIFT
        val w = src.w; val h = src.h
        // TiltFx.effect: the radius is a share of the frame's short side
        val r = radius(Art.eff(mode, raw), min(f[2], f[3]))
        val grade = program("TILT_GRADE_GL", GlslPort.fragment(miniatureGrade(GlTune.tilt(ArtShaders.TILT_GRADE))))
        val out = target("out", w, h)
        if (r < 1f) {   // TiltFx: no blur, just the grade
            pass(grade, out) { p -> lookUniforms(p, mode, raw, w, h, seed, m, f); bind(p, "content_tex", 0, src.tex) }
            return out
        }
        check(src.mips) { "Tilt Shift needs a mip-mapped source" }
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, src.tex)
        GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
        val gauss = program("GAUSS", GlslPort.GAUSS)
        val maxLod = floor(ln(max(w, h).toDouble()) / ln(2.0)).toInt()
        // Blur levels s0 × 2^k up to the full blur sMax (HWUI's radius-to-sigma rule), the first under a pixel, so
        // TILT_COMPOSE can give every pixel its own blur size by reading between the two nearest levels.
        val sMax = 0.57735f * r + 0.5f
        val n = (ceil(ln(sMax / 0.75) / ln(2.0)).toInt() + 1).coerceIn(2, 8)
        val s0 = sMax / (1 shl (n - 1))
        val levels = List(n) { i ->
            val sigma = s0 * (1 shl i)
            // work on a copy 2^lod smaller, keeping at least 2.5 px of sigma there
            val lod = max(0, min(maxLod - 2, floor(ln(sigma / 2.5) / ln(2.0)).toInt()))
            val lw = max(1, w shr lod); val lh = max(1, h shr lod)
            val s = sigma / (1 shl lod)
            val taps = min(48, ceil(3f * s).toInt())
            val tmp = target("blurH$i", lw, lh); val dst = target("blur$i", lw, lh)
            pass(gauss, tmp) { p ->
                bind(p, "src", 0, src.tex); u1(p, "lod", lod.toFloat()); u2(p, "dir", 1f / lw, 0f)
                u2(p, "outSize", lw.toFloat(), lh.toFloat()); u1(p, "sigma", s); GLES30.glUniform1i(loc(p, "taps"), taps)
            }
            pass(gauss, dst) { p ->
                bind(p, "src", 0, tmp.tex); u1(p, "lod", 0f); u2(p, "dir", 0f, 1f / lh)
                u2(p, "outSize", lw.toFloat(), lh.toFloat()); u1(p, "sigma", s); GLES30.glUniform1i(loc(p, "taps"), taps)
            }
            dst
        }
        val comp = target("comp", w, h)
        pass(program("TILT_COMPOSE", GlslPort.TILT_COMPOSE), comp) { p ->
            lookUniforms(p, mode, raw, w, h, seed, m, f); bind(p, "content_tex", 0, src.tex)
            for (i in 0 until 8) bind(p, "b$i", i + 1, levels[min(i, n - 1)].tex)
            GLES30.glUniform1i(loc(p, "nLv"), n); u1(p, "s0", s0); u1(p, "sMax", sMax)
        }
        pass(grade, out) { p -> lookUniforms(p, mode, raw, w, h, seed, m, f); bind(p, "content_tex", 0, comp.tex) }
        return out
    }

    /** Copies the camera's external texture into [dst], upright, through [xf] (see GlslPort.CAMERA). */
    fun camera(oes: Int, xf: FloatArray, dst: Target) {
        pass(program("CAMERA", GlslPort.CAMERA), dst) { p ->
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0); GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oes)
            GLES30.glUniform1i(loc(p, "cam"), 0)
            GLES30.glUniformMatrix4fv(loc(p, "xf"), 1, false, xf, 0)
            u2(p, "outSize", dst.w.toFloat(), dst.h.toFloat())
        }
    }

    /**
     * The live viewfinder's first pass: [CAMERA_GHOST]. [ghostTex] 0 = no first exposure; [gxf] maps output uv to its uv.
     */
    fun cameraGhost(oes: Int, xf: FloatArray, dst: Target, ghostTex: Int, gxf: FloatArray, blend: Int, strength: Float) {
        pass(program("CAMERA_GHOST", GlslPort.CAMERA_GHOST), dst) { p ->
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0); GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oes)
            GLES30.glUniform1i(loc(p, "cam"), 0)
            GLES30.glUniformMatrix4fv(loc(p, "xf"), 1, false, xf, 0)
            u2(p, "outSize", dst.w.toFloat(), dst.h.toFloat())
            // ghost always points at unit 1, even with no first exposure: left at its default (unit 0) it would share
            // the camera's unit with a different sampler type, which GLES 3 forbids. Strict drivers (e.g. Mali) then
            // refuse the draw and the viewfinder stays black.
            if (ghostTex != 0) bind(p, "ghost", 1, ghostTex) else GLES30.glUniform1i(loc(p, "ghost"), 1)
            GLES30.glUniform1i(loc(p, "ghostOn"), if (ghostTex != 0) 1 else 0)
            GLES30.glUniform4f(loc(p, "ghostXf"), gxf[0], gxf[1], gxf[2], gxf[3])
            GLES30.glUniform1i(loc(p, "blend"), blend)
            u1(p, "strength", strength)
        }
    }

    /** Draws [src] onto the current window surface, fitted into the box (window pixels, origin bottom left). */
    fun blit(src: Target, viewW: Int, viewH: Int, x: Float, y: Float, bw: Float, bh: Float) {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0)
        GLES30.glViewport(0, 0, viewW, viewH)
        val p = program("BLIT", GlslPort.BLIT)
        GLES30.glUseProgram(p)
        bind(p, "src", 0, src.tex)
        GLES30.glUniform4f(loc(p, "box"), x, y, bw, bh)
        draw()
    }

    // ---- uniforms, the same values Art.setUniforms gives the AGSL shaders
    private fun lookUniforms(p: Int, mode: ArtMode, raw: FloatArray, w: Int, h: Int, seed: Float, m: FocusMask, f: FloatArray) {
        val v = Art.eff(mode, raw)
        u2(p, "org", f[0], f[1]); u2(p, "res", f[2], f[3]); u2(p, "content_size", w.toFloat(), h.toFloat())
        u1(p, "amt", v.getOrElse(0) { 0f }); u1(p, "p1", v.getOrElse(1) { 0f })
        u1(p, "p2", v.getOrElse(2) { 0f }); u1(p, "p3", v.getOrElse(3) { 0f })
        u1(p, "seed", seed); u1(p, "lks", v.getOrElse(5) { 0f }); u1(p, "p4", v.getOrElse(6) { 0f }); u1(p, "vgn", v.getOrElse(8) { 0f })
        GLES30.glUniform4f(loc(p, "msk"), m.cx, m.cy, m.angle, m.type.toFloat())
        GLES30.glUniform3f(loc(p, "msz"), m.size, m.feather, m.strength)
    }

    private fun loc(p: Int, n: String) = GLES30.glGetUniformLocation(p, n)
    private fun u1(p: Int, n: String, a: Float) = GLES30.glUniform1f(loc(p, n), a)
    private fun u2(p: Int, n: String, a: Float, b: Float) = GLES30.glUniform2f(loc(p, n), a, b)
    private fun bind(p: Int, n: String, unit: Int, tex: Int) {
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit); GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tex)
        GLES30.glUniform1i(loc(p, n), unit)
    }

    private inline fun pass(prog: Int, dst: Target, setup: (Int) -> Unit) {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, dst.fbo)
        GLES30.glViewport(0, 0, dst.w, dst.h)
        GLES30.glUseProgram(prog)
        setup(prog)
        draw()
    }

    private fun draw() {
        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glBindVertexArray(vao)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 3)
    }

    private fun free(t: Target) {
        GLES30.glDeleteFramebuffers(1, intArrayOf(t.fbo), 0); GLES30.glDeleteTextures(1, intArrayOf(t.tex), 0)
    }

    companion object {
        private const val TAG = "CLGL"

        /** A mip-mapped texture for a picture, linear and clamped (the AGSL path's CLAMP tile mode). */
        fun params(mips: Boolean) {
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, if (mips) GLES30.GL_LINEAR_MIPMAP_LINEAR else GLES30.GL_LINEAR)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        }

        /**
         * TiltFx.radius with GL's miniature tuning: 16.5% of the short side at full Depth (the original: 11%), scaled
         * by Intensity the same way. Kept here so this path never loads the API 33 TiltFx class on Android 10–12.
         */
        fun radius(v: FloatArray, s: Float): Float {
            val a = v[0]
            val ramp = if (a < 0.5f) a * 2f else 1f + (a - 0.5f) * 0.5f
            return s * MINI_RADIUS * v.getOrElse(7) { 0f } * ramp
        }
        const val MINI_RADIUS = 0.165f

        /**
         * Tilt Shift's grade with GL's miniature tuning, on the original's TILT_GRADE source: crisper detail in the
         * band (0.4 -> 0.6), a stronger S-curve (0.15 -> 0.4) and more colour for muted tones (0.32 -> 0.7), all
         * still scaled by Intensity. Fails loudly if the original's grade ever changes shape.
         */
        fun miniatureGrade(src: String): String = listOf(
            "c = clamp(c + (c - local) * 0.4 * k * (1.0 - soft), 0.0, 1.0);" to "c = clamp(c + (c - local) * 0.6 * k * (1.0 - soft), 0.0, 1.0);",
            "return satur(scurve(c, 0.15 * k), 1.0 + 0.32 * k * (1.0 - sat));" to "return satur(scurve(c, 0.4 * k), 1.0 + 0.7 * k * (1.0 - sat));",
        ).fold(src) { acc, (a, b) -> require(a in acc) { "Tilt grade changed: $a" }; acc.replace(a, b) }

        fun link(vs: String, fs: String, name: String): Int {
            fun compile(type: Int, src: String): Int {
                val s = GLES30.glCreateShader(type)
                GLES30.glShaderSource(s, src); GLES30.glCompileShader(s)
                val ok = IntArray(1); GLES30.glGetShaderiv(s, GLES30.GL_COMPILE_STATUS, ok, 0)
                if (ok[0] == 0) { val log = GLES30.glGetShaderInfoLog(s); Log.e(TAG, "$name: $log"); error("shader $name: $log") }
                return s
            }
            val p = GLES30.glCreateProgram()
            GLES30.glAttachShader(p, compile(GLES30.GL_VERTEX_SHADER, vs))
            GLES30.glAttachShader(p, compile(GLES30.GL_FRAGMENT_SHADER, fs))
            GLES30.glLinkProgram(p)
            val ok = IntArray(1); GLES30.glGetProgramiv(p, GLES30.GL_LINK_STATUS, ok, 0)
            if (ok[0] == 0) { val log = GLES30.glGetProgramInfoLog(p); Log.e(TAG, "$name link: $log"); error("link $name: $log") }
            return p
        }
    }
}
