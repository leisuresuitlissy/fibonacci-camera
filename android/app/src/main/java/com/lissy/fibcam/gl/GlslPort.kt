package com.lissy.fibcam.gl

import com.lissy.fibcam.ArtShaders

/**
 * Crooked Light GL: turns the app's AGSL Look source (ArtShaders, untouched) into GLSL ES 3.00 at runtime, so the
 * OpenGL path runs the very same Look code and tuning as the Android 13+ path. Same idea as
 * tools/gen_metal.py, but simpler: GLSL functions can read uniforms directly, so the helpers need no rewiring.
 *
 * Coordinates: every pass renders into an offscreen texture whose row 0 is the top of the picture, so
 * gl_FragCoord.xy is exactly AGSL's local pixel position p (pixel centres at +0.5, y down).
 * `content.eval(p)` becomes a texture read at p / content_size (linear filtering, clamped at the edges), always
 * from the full-size level: the blur taps are jittered per pixel, so an automatic mip choice would read a
 * blurry low-resolution copy (it brightened Tilt Shift's local-contrast step by ~10 levels at Depth 0).
 */
object GlslPort {
    private val WORDS = listOf(
        "half4" to "vec4", "half3" to "vec3", "half2" to "vec2", "half" to "float",
        "float4x4" to "mat4", "float3x3" to "mat3", "float2x2" to "mat2",
        "float4" to "vec4", "float3" to "vec3", "float2" to "vec2",
        "int4" to "ivec4", "int3" to "ivec3", "int2" to "ivec2",
        "bool4" to "bvec4", "bool3" to "bvec3", "bool2" to "bvec2",
    )

    const val HEAD = "#version 300 es\nprecision highp float;\nprecision highp int;\n"

    /** The AGSL source of a Look body, as GLSL with `vec4 lookMain(vec2 p)` (no `main` of its own). */
    fun body(agsl: String, needMain: Boolean = true): String {
        var s = agsl.replace(
            "uniform shader content;",
            "uniform sampler2D content_tex;\nuniform vec2 content_size;\nvec4 content_eval(vec2 q) { return textureLod(content_tex, q / content_size, 0.0); }",
        )
        s = s.replace("content.eval(", "content_eval(")
        for ((a, b) in WORDS) s = Regex("\\b$a\\b").replace(s, b)
        s = Regex("\\bvec4\\s+main\\s*\\(\\s*vec2\\s+p\\s*\\)").replace(s, "vec4 lookMain(vec2 p)")
        require(!needMain || "lookMain" in s) { "no main(float2 p) in shader" }
        return s
    }

    /** A complete fragment shader: the ported Look, run at gl_FragCoord. */
    fun fragment(agsl: String): String = HEAD + body(agsl) + """

out vec4 fragColor;
void main() { fragColor = lookMain(gl_FragCoord.xy); }
"""

    /**
     * Tilt Shift, rebuilt against the Olympus PEN Diorama look (Lissy, 11 Dec). Two full-size passes around the blur
     * levels, in the order a camera does it: the miniature tone first, then the blur, so the blurred areas carry the
     * same rich colour as the sharp slice (see [GlLooks] for the pass order).
     *
     * TILT_TONE: crisp fine detail (a brightness-only unsharp mask at two small radii, capped so edges never ring), a
     * contrast curve with a small lift on brightness, and stronger colour that eases off before any channel clips. All
     * of it scales with Intensity (none at 0, full at 50%, a little more above), and every radius is a share of the
     * picture's short side, so the live view and the saved photo get the same look at their own sizes.
     */
    val TILT_TONE: String get() = HEAD + body(GlTune.tilt(ArtShaders.COMMON), needMain = false) + TONE

    const val TONE = """
float toneK() { return amt < 0.5 ? amt * 2.0 : 1.0 + (amt - 0.5) * 0.5; }
// a small, smooth local average: the centre and 8 taps on a ring of radius r, read from a matching mip level
vec3 localAvg(vec2 p, float r) {
    float lod = max(0.0, log2(max(r, 1.0) * 0.5));
    vec3 a = textureLod(content_tex, p / content_size, lod).rgb * 2.0;
    for (int i = 0; i < 8; i++) {
        float an = float(i) * 0.7853982;
        a += textureLod(content_tex, (p + vec2(cos(an), sin(an)) * r) / content_size, lod).rgb;
    }
    return a / 10.0;
}
out vec4 fragColor;
void main() {
    vec2 p = gl_FragCoord.xy;
    vec4 o = px(p);
    if (!inFrame(p)) { fragColor = o; return; }
    float k = toneK();
    float s = min(res.x, res.y);
    vec3 c = o.rgb;
    // crisp detail
    float y0 = luma(c);
    float d = (y0 - luma(localAvg(p, s * 0.0015))) * 0.64 + (y0 - luma(localAvg(p, s * 0.005))) * 0.36;
    c += clamp(d, -0.07, 0.07) * k;
    // tone: an S-curve and a small lift on brightness, added (not multiplied) so colours keep their strength
    float y = luma(c);
    float yc = clamp(y, 0.0, 1.0);
    float y2 = mix(yc, tcurve(pow(yc, 1.0 - 0.06 * min(k, 1.0)), 1.8), min(k, 1.0));
    y2 = mix(y2, tcurve(y2, 1.4), max(k - 1.0, 0.0) * 2.0);
    c += y2 - y;
    // colour: chroma up; the extra is softly limited by how far each colour can go before a channel clips
    y = luma(c);
    vec3 ch = c - y;
    vec3 lim = vec3(ch.r > 0.0 ? (1.0 - y) / ch.r : (ch.r < 0.0 ? y / -ch.r : 1e3),
                    ch.g > 0.0 ? (1.0 - y) / ch.g : (ch.g < 0.0 ? y / -ch.g : 1e3),
                    ch.b > 0.0 ? (1.0 - y) / ch.b : (ch.b < 0.0 ? y / -ch.b : 1e3));
    float room = max(min(lim.r, min(lim.g, lim.b)) - 1.0, 0.0);
    float extra = 0.6 * k;
    extra = extra <= 0.0 ? 0.0 : pow(pow(extra, -4.0) + pow(max(room, 1e-4), -4.0), -0.25);
    fragColor = vec4(clamp(y + ch * (1.0 + extra), 0.0, 1.0), o.a);
}
"""

    /**
     * TILT_COMPOSE, over the toned picture and up to eight blur levels of it (b0..b7, sigma s0 × 2^k, the last =
     * sMax): a depth of field like a lens focused on a tilted plane. Nothing is blurred inside the band; outside it the
     * blur grows steadily with distance (see [RAMP]), from zero at the band's edge (so there is no visible line) to the
     * full blur at the end of Feather. Each pixel reads between the two nearest levels, blended by variance so the
     * blur size is right between levels too. Then the shared vignette.
     */
    val TILT_COMPOSE: String get() = HEAD + body(GlTune.tilt(ArtShaders.COMMON), needMain = false) + RAMP + COMPOSE

    const val COMPOSE = """
uniform sampler2D b0; uniform sampler2D b1; uniform sampler2D b2; uniform sampler2D b3;
uniform sampler2D b4; uniform sampler2D b5; uniform sampler2D b6; uniform sampler2D b7;
uniform int nLv;      // blur levels in use (2..8)
uniform float s0;     // the first level's sigma, in pixels
uniform float sMax;   // the full blur's sigma, in pixels (the last level); 0 = no blur
out vec4 fragColor;
float blurSigma(vec2 p) {
    if (!(inFrame(p) && msk.w > 0.5) || sMax <= 0.0) return 0.0;
    vec2 d = (uvOf(p) - msk.xy) * vec2(res.x / res.y, 1.0);
    float u = clamp((abs(dot(d, vec2(-sin(msk.z), cos(msk.z)))) - msz.x) / bandFeather(), 0.0, 1.0);
    return sMax * ramp(u);
}
vec4 lv(int i, vec2 uv) {
    if (i <= 0) return texture(b0, uv);
    if (i == 1) return texture(b1, uv);
    if (i == 2) return texture(b2, uv);
    if (i == 3) return texture(b3, uv);
    if (i == 4) return texture(b4, uv);
    if (i == 5) return texture(b5, uv);
    if (i == 6) return texture(b6, uv);
    return texture(b7, uv);
}
void main() {
    vec2 p = gl_FragCoord.xy;
    vec2 uv = p / content_size;
    vec4 c = content_eval(p);
    if (!inFrame(p)) { fragColor = c; return; }
    float s = blurSigma(p);
    if (s > 0.0) {
        if (s < s0) c = mix(c, texture(b0, uv), s * s / (s0 * s0));
        else {
            float l = min(log2(s / s0), float(nLv - 1));
            int i = int(floor(l));
            if (i >= nLv - 1) c = lv(nLv - 1, uv);
            else {
                float si = s0 * exp2(float(i));
                c = mix(lv(i, uv), lv(i + 1, uv), clamp((s * s - si * si) / (3.0 * si * si), 0.0, 1.0));
            }
        }
    }
    fragColor = vignette(p, c);
}
"""

    /**
     * How the blur grows across the transition (u: 0 at the sharp band's edge, 1 at the end of Feather) as a share
     * of the full blur: close to a straight line, the way defocus grows away from a lens's plane of focus, starting
     * gently enough that the band has no visible edge.
     */
    const val RAMP = """
float ramp(float u) { return pow(u, 1.25); }
"""

    /**
     * One direction of a separable Gaussian, reading [src] at mip level [lod] (a box-filtered copy 2^lod smaller)
     * and writing a texture of that size. sigma is in the output's pixels.
     */
    const val GAUSS = HEAD + """
uniform sampler2D src;
uniform float lod;
uniform vec2 dir;       // one output pixel along the blur direction, in uv
uniform vec2 outSize;
uniform float sigma;
uniform int taps;
out vec4 fragColor;
void main() {
    vec2 uv = gl_FragCoord.xy / outSize;
    float w0 = 1.0;
    vec4 acc = textureLod(src, uv, lod);
    for (int i = 1; i <= 48; i++) {
        if (i > taps) break;
        float fi = float(i);
        float w = exp(-0.5 * fi * fi / (sigma * sigma));
        acc += (textureLod(src, uv + dir * fi, lod) + textureLod(src, uv - dir * fi, lod)) * w;
        w0 += 2.0 * w;
    }
    fragColor = acc / w0;
}
"""

    const val VERT = "#version 300 es\nvoid main() { vec2 q = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2)); gl_Position = vec4(q * 2.0 - 1.0, 0.0, 1.0); }\n"

    /**
     * The camera frame (external OES texture) into an upright picture with row 0 at the top. [xf] maps the
     * output's uv (y down) to the frame's texture coordinates: CameraX's rotation and crop, then the
     * SurfaceTexture's own matrix.
     */
    const val CAMERA = "#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\nprecision highp float;\n" + """
uniform samplerExternalOES cam;
uniform mat4 xf;
uniform vec2 outSize;
out vec4 fragColor;
void main() {
    vec2 uv = gl_FragCoord.xy / outSize;
    fragColor = vec4(texture(cam, (xf * vec4(uv, 0.0, 1.0)).xy).rgb, 1.0);
}
"""

    /**
     * The live viewfinder's first pass: the camera frame upright (as [CAMERA]) with the first exposure of a double
     * exposure laid over it exactly as the viewfinder's ImageView does it: scaled to cover the frame and centred
     * (CENTER_CROP), blended with Blend's mode at Blend's opacity. Skia's blend formulas against an opaque
     * picture all reduce to mix(base, f(top, base), opacity). blend: 0 Normal, 1 Screen, 2 Lighten, 3 Multiply.
     */
    const val CAMERA_GHOST = "#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\nprecision highp float;\n" + """
uniform samplerExternalOES cam;
uniform mat4 xf;
uniform vec2 outSize;
uniform sampler2D ghost;
uniform int ghostOn;
uniform vec4 ghostXf;   // output uv (y down) to the first exposure's uv: scale xy, offset zw
uniform int blend;
uniform float strength;
out vec4 fragColor;
void main() {
    vec2 uv = gl_FragCoord.xy / outSize;
    vec3 d = texture(cam, (xf * vec4(uv, 0.0, 1.0)).xy).rgb;
    if (ghostOn == 1) {
        vec3 s = texture(ghost, uv * ghostXf.xy + ghostXf.zw).rgb;
        vec3 f = blend == 1 ? s + d - s * d : (blend == 2 ? max(s, d) : (blend == 3 ? s * d : s));
        d = mix(d, f, strength);
    }
    fragColor = vec4(d, 1.0);
}
"""

    /** A finished picture onto the screen, fitted into [box] (x, y, w, h in window pixels, y up). */
    const val BLIT = HEAD + """
uniform sampler2D src;
uniform vec4 box;
out vec4 fragColor;
void main() {
    vec2 uv = (gl_FragCoord.xy - box.xy) / box.zw;
    if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) { fragColor = vec4(0.0, 0.0, 0.0, 1.0); return; }
    fragColor = vec4(texture(src, vec2(uv.x, 1.0 - uv.y)).rgb, 1.0);
}
"""
}
