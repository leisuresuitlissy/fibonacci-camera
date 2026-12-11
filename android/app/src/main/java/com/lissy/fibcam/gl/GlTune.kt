package com.lissy.fibcam.gl

import com.lissy.fibcam.ArtMode
import com.lissy.fibcam.ArtShaders

/**
 * Crooked Light (GL) feedback fixes, Lissy 10 Dec. Applied on top of the shared Look source, for the GL app only:
 *
 *  - Tilt Shift: a narrower sharp slice, a Feather measured as a fixed share of the picture's short side (so it no
 *    longer depends on Width or Focus) and a per-pixel blur that grows from the band's edge. Rebuilt 11 Dec against
 *    the Olympus PEN Diorama look: tone before blur, a steady depth-of-field ramp, a smaller full blur ([tiltSigma]);
 *    see [GlslPort.TILT_TONE] and [GlslPort.TILT_COMPOSE].
 *  - Dream Lens: Intensity now drives Softness as well as Glow (0 = untreated), and the glow is wide and smooth,
 *    read from the picture's mip levels.
 *  - Grainy Film: Saturation 0 is true black and white at normal intensity: the untreated side of the Intensity
 *    blend is drained of colour too, so the original's colour can no longer leak back in.
 *
 * Each swap fails loudly if the shared source it edits ever changes shape.
 */
object GlTune {
    /** Tilt Shift's sharp half-width, in frame heights, from the Width slider's effective value (0..1). */
    fun tiltHalfWidth(w: Float): Float = 0.004f + 0.21f * Math.pow(w.toDouble(), 1.4).toFloat()

    /** Tilt Shift's transition length (band edge to full blur) as a share of the short side, from Feather (0..1). */
    fun tiltFeatherShort(f: Float): Float = 0.05f + 0.55f * Math.pow(f.toDouble(), 1.3).toFloat()

    /**
     * Tilt Shift's full blur (Gaussian sigma, in pixels) on a frame whose short side is [short]: 2.2% of it at the
     * default Depth and 50% Intensity, scaled by Depth (none at 0, double at 100) and by Intensity (none at 0, full
     * from 50%, +25% at 100%). From [v], the effective values (Art.eff).
     */
    fun tiltSigma(v: FloatArray, short: Float): Float {
        val a = v[0]
        val ramp = if (a < 0.5f) a * 2f else 1f + (a - 0.5f) * 0.5f
        return short * TILT_SIGMA * (v.getOrElse(7) { 0f } / 0.5f) * ramp
    }
    const val TILT_SIGMA = 0.022f

    private val BAND_FEATHER = Regex("float bandFeather\\(\\) \\{.*?\\n\\}", RegexOption.DOT_MATCHES_ALL)

    /** GL's band feather: [tiltFeatherShort] in frame heights (the shaders' unit). */
    private const val GL_BAND_FEATHER = "float bandFeather() { return (0.05 + 0.55 * pow(msz.y, 1.3)) * min(res.x, res.y) / res.y; }"

    /** Tilt Shift sources (grade, compose) with GL's band feather. */
    fun tilt(src: String): String {
        require(BAND_FEATHER.containsMatchIn(src)) { "bandFeather changed shape" }
        return BAND_FEATHER.replace(src, GL_BAND_FEATHER)
    }

    /** A Look's AGSL source with GL's fixes (the GL path ports this, see [GlLooks.render]). */
    fun look(mode: ArtMode, src: String): String = when (mode) {
        ArtMode.DREAM_LENS -> dream(src)
        ArtMode.GRAINY_FILM -> swap(src, GRAINY_OLD, GRAINY_NEW)
        else -> src
    }

    /** Looks whose GL source reads the picture's mip levels (the input texture must be mip-mapped). */
    fun needsMips(mode: ArtMode) = mode == ArtMode.TILT_SHIFT || mode == ArtMode.DREAM_LENS

    private fun swap(src: String, a: String, b: String): String {
        require(a in src) { "Look source changed: $a" }
        return src.replace(a, b)
    }

    private const val GRAINY_OLD = "    return half4(vignette(p, float4(mix(o.rgb, film, pow(a, 0.7)), o.a)));"
    private const val GRAINY_NEW = """    // GL fix: the untreated side of the blend carries the same saturation, so at Saturation 0 nothing of the
    // original's colour comes back (it used to return 38% of it at the default 50% Intensity).
    float3 orig = mix(float3(luma(o.rgb)), o.rgb, mix(1.0, smoothstep(0.0, 1.0, p3), min(1.0, a * 4.0)));
    return half4(vignette(p, float4(mix(orig, film, pow(a, 0.7)), o.a)));"""

    private val DREAM_BODY = Regex("float a = 1\\.0 - pow\\(1\\.0 - amt, 1\\.4\\);.*?return half4\\(vignette\\(p, float4\\(clamp\\(c, 0\\.0, 1\\.0\\), o\\.a\\)\\)\\);", RegexOption.DOT_MATCHES_ALL)

    private fun dream(src: String): String {
        require(DREAM_BODY.containsMatchIn(src)) { "Dream Lens changed shape" }
        val main = "half4 main(float2 p) {"
        require(src.indexOf(main) == src.lastIndexOf(main)) { "Dream Lens: more than one main" }
        return swap(DREAM_BODY.replace(src) { DREAM_NEW }, main, MIP_DISC + main)
    }

    private val DREAM_NEW = """// Intensity: 0 untreated, clearly diffused by 50%, the full glow at 100%
    float a = 1.0 - pow(1.0 - amt, 1.6);
    float s = min(res.x, res.y);
    float3 base = focusAt(p, o.rgb);
    if (a <= 0.0001) return half4(vignette(p, float4(base, o.a)));
    // Softness (p2), scaled by Intensity: a lighten blend of a soft copy, so light spreads into darker
    // surroundings while dark edges (a doorframe) keep their line; then a little overall relaxing.
    float3 soft = mipDisc(p, s * (0.006 + 0.02 * p2), 0.0);
    float3 c = mix(base, max(base, soft), clamp(p2 * 1.5 * a, 0.0, 0.85));
    c = mix(c, soft, 0.22 * p2 * a);
    // Glow (p1), scaled by Intensity: a near and a far halo out of the bright areas (a window), threshold
    // easing down as Intensity rises, held back where it lands on what is already pale.
    float thr = 0.62 - 0.14 * a;
    float3 halo = mipDisc(p, s * (0.025 + 0.035 * p1), thr) * 0.65 + mipDisc(p, s * (0.07 + 0.09 * p1), thr) * 0.65;
    float room = 1.0 - luma(c);
    c = screen(c, halo * (0.45 + 1.6 * p1) * a * (0.35 + 0.65 * room));
    // the bright areas themselves bloom a little brighter
    c = screen(c, max(c - 0.7, 0.0) * 1.2 * p1 * a);
    c = mix(c, c * 0.97 + 0.012, a);
    c = satur(c, 1.0 - 0.06 * a);
    return half4(vignette(p, float4(clamp(c, 0.0, 1.0), o.a)));"""

    /**
     * GLSL helper for Dream Lens, added after the ported COMMON block: a 24-tap disc of radius r read from a mip level
     * whose texels are about the tap spacing, so even a wide glow is smooth (no per-pixel jitter, no noise).
     * thr > 0: only light above the threshold (smooth over 0.22) counts.
     */
    const val MIP_DISC = """
vec3 mipDisc(vec2 p, float r, float thr) {
    float lod = max(0.0, log2(max(r, 1.0) * 0.3));
    vec3 acc = vec3(0.0);
    float wsum = 0.0;
    for (int i = 0; i < 24; i++) {
        float fi = float(i);
        float an = fi * 2.3999632;
        float k = sqrt((fi + 0.5) / 24.0);
        vec3 s = textureLod(content_tex, (p + vec2(cos(an), sin(an)) * r * k) / content_size, lod).rgb;
        acc += thr > 0.0 ? s * smoothstep(thr, thr + 0.22, luma(s)) : s;
        wsum += 1.0;
    }
    return acc / wsum;
}
"""
}
