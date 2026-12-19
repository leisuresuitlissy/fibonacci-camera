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
 *  - Depth softening (19 Dec, microcontrast audit): every Look but Tilt Shift and Plastic reads its Depth blur (and
 *    Pinhole its softness) from the mip levels, no per-pixel speckle; Infrared, Redscale and Solarised's detail steps
 *    use the same smooth blur and stay out of the Depth-softened area; Redscale and Solarised blend from the softened
 *    picture. See [depth].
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
        ArtMode.OFF, ArtMode.TILT_SHIFT -> src
        ArtMode.HOLGA -> plastic(src)
        ArtMode.DREAM_LENS -> dream(depth(src))
        ArtMode.GRAINY_FILM -> swap(depth(src), GRAINY_OLD, GRAINY_NEW)
        ArtMode.PINHOLE -> swap(depth(src), PINHOLE_BLUR_OLD, PINHOLE_BLUR_NEW)
        ArtMode.INFRARED -> swap(depth(src), IR_DETAIL_OLD, IR_DETAIL_NEW)
        ArtMode.REDSCALE -> redscale(depth(src))
        ArtMode.SOLARISED -> solarised(depth(src))
        else -> depth(src)
    }

    /** Looks whose GL source reads the picture's mip levels (the input texture must be mip-mapped). */
    fun needsMips(mode: ArtMode) = mode != ArtMode.OFF

    /**
     * Depth softening (Lissy 19 Dec, microcontrast audit, fix A): every Look's Depth blur (focusAt) used a 25-tap disc
     * turned at random per pixel, read from the full-size picture. At viewfinder size its radius is ~8 px and the
     * leftover noise is small; on a 12 MP photo it reaches ~22 px and the noise is 30-40% of real fine detail (grass,
     * leaves), a gritty speckle seen only in saved photos. GL reads the same disc from a mip level matched to the
     * radius ([MIP_DISC], as Plastic and Dream Lens already do): same size and shape of blur, no speckle, viewfinder
     * and saved photo alike. Inside the sharp area (radius under 0.6 px) nothing changes. Not Tilt Shift or Plastic.
     */
    private fun depth(src: String): String {
        val s = swap(src, FOCUS_OLD, FOCUS_NEW)
        return swap(s, FOCUS_FN, MIP_DISC + FOCUS_FN)
    }
    private const val FOCUS_FN = "float3 focusAt(float2 p, float3 c) {"
    private const val FOCUS_OLD = "    return r < 0.6 ? c : blurAt(p, r);"
    private const val FOCUS_NEW = "    return r < 0.6 ? c : mipDisc(p, r, 0.0);"

    // Pinhole's softness and Depth share one blur (fix A): the same smooth mip disc.
    private const val PINHOLE_BLUR_OLD = "    float3 c = rr < 0.6 ? o.rgb : blurAt(p, rr);"
    private const val PINHOLE_BLUR_NEW = "    float3 c = rr < 0.6 ? o.rgb : mipDisc(p, rr, 0.0);"

    /**
     * Fix B: Infrared, Redscale and Solarised put fine detail back after their tone curves (picture minus a blur of
     * it). That blur was the jittered disc, so its noise was amplified into the picture, and it read the sharp
     * original, so crisp texture came back inside the Depth-softened area. Same radius and amount, now the smooth mip
     * disc, and faded out where Depth softens ([DEPTH_KEEP]: 1 in the sharp area, 0 where Depth is full).
     */
    private const val DEPTH_KEEP = "(msz.z > 0.001 ? 1.0 - maskSoft(p) : 1.0)"
    private const val IR_DETAIL_OLD = "    float det = l - luma(blurAt(p, min(res.x, res.y) * 0.006));"
    private const val IR_DETAIL_NEW = "    float det = (l - luma(mipDisc(p, min(res.x, res.y) * 0.006, 0.0))) * $DEPTH_KEEP;"

    /** Redscale: fix B (detail) and fix C (the Intensity blend's untreated side is the Depth-softened picture). */
    private fun redscale(src: String): String {
        var s = swap(src, "    float3 bl = blurAt(p, min(res.x, res.y) * 0.004);", "    float3 bl = mipDisc(p, min(res.x, res.y) * 0.004, 0.0);")
        s = swap(s, "    r += det * 0.6 * smoothstep(0.45, 0.9, L);", "    r += det * 0.6 * smoothstep(0.45, 0.9, L) * $DEPTH_KEEP;")
        return swap(s, "float4(mix(o.rgb, clamp(r, 0.0, 1.0), a), o.a)", "float4(mix(c, clamp(r, 0.0, 1.0), a), o.a)")
    }

    /** Solarised: fix B (detail through the fold) and fix C (the untreated side is the Depth-softened picture). */
    private fun solarised(src: String): String {
        var s = swap(src, "    float lb = luma(blurAt(p, min(res.x, res.y) * 0.003));", "    float lb = luma(mipDisc(p, min(res.x, res.y) * 0.003, 0.0));")
        s = swap(s, "    y += (l - lb) * (0.7 + 0.8 * p1) * fold;", "    y += (l - lb) * (0.7 + 0.8 * p1) * fold * $DEPTH_KEEP;")
        return swap(s, "    float3 base = mix(o.rgb, float3(luma(o.rgb)), smoothstep(0.0, 0.7, a));", "    float3 base = mix(c, float3(luma(c)), smoothstep(0.0, 0.7, a));")
    }

    private fun swap(src: String, a: String, b: String): String {
        require(a in src) { "Look source changed: $a" }
        return src.replace(a, b)
    }

    /**
     * Plastic (Lissy 19 Dec, texture review): the lens softness and Depth blur used a 25-tap disc with a random turn per
     * pixel, read from the full-size picture. At the edges the radius reaches ~16 px on a full-size photo, far wider than
     * the taps are apart, so fine texture (grass, leaves) came through as mottled, painterly blotches instead of an even
     * optical blur. GL reads the same disc from a mip level matched to the radius ([MIP_DISC], as Dream Lens does):
     * same size and shape of blur, smooth. Where the picture is sharp (radius under 0.6 px) nothing changes.
     */
    private fun plastic(src: String): String {
        var s = swap(src, PLASTIC_BLUR_OLD, PLASTIC_BLUR_NEW)
        s = swap(s, PLASTIC_FRINGE_OLD, PLASTIC_FRINGE_NEW)
        s = swap(s, PLASTIC_MIX_OLD, PLASTIC_MIX_NEW)
        val main = "half4 main(float2 p) {"
        require(s.indexOf(main) == s.lastIndexOf(main)) { "Plastic: more than one main" }
        return swap(s, main, MIP_DISC + main)
    }

    private const val PLASTIC_BLUR_OLD = """    float3 c = rr < 0.6 ? o.rgb : blurAt(p, rr);"""
    private const val PLASTIC_BLUR_NEW = """    float3 c = rr < 0.6 ? o.rgb : mipDisc(p, rr, 0.0);"""
    private const val PLASTIC_FRINGE_OLD = """        c.r = mix(c.r, blurAt(p + cd * ca, rr).r, 0.5);
        c.b = mix(c.b, blurAt(p - cd * ca, rr).b, 0.5);"""
    private const val PLASTIC_FRINGE_NEW = """        c.r = mix(c.r, mipDisc(p + cd * ca, rr, 0.0).r, 0.5);
        c.b = mix(c.b, mipDisc(p - cd * ca, rr, 0.0).b, 0.5);"""

    // The Intensity blend's untreated side was the original, sharp picture: at the default 50% about a third of the
    // full-size, camera-sharpened detail came back over the softened, graded picture, so the soft edges kept crisp,
    // etched texture under a haze. The untreated side is now the same softened picture (lens softness, Depth and
    // fringing, before the grade), reached by 25% Intensity, so 0 is still the untouched photo.
    private const val PLASTIC_MIX_OLD = """    float4 res4 = vignette(p, float4(mix(o.rgb, fx, a), o.a));"""
    private const val PLASTIC_MIX_NEW = """    float4 res4 = vignette(p, float4(mix(mix(o.rgb, c0, min(1.0, a * 4.0)), fx, a), o.a));"""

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
        val s = DREAM_BODY.replace(src) { DREAM_NEW }
        return if ("vec3 mipDisc(" in s) s else swap(s, main, MIP_DISC + main)   // already added with the Depth fix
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
