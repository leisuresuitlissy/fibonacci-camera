package com.lissy.fibcam

import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Locale
import kotlin.math.roundToInt

/**
 * The Look tab's contextual controls (Figma "Look controls"): the look's adjustments as a scrolling row of
 * names across the full width with the active one in Amber, an optional row of choices (Holga's leaks,
 * Expired's colour shift), then one slider for the active adjustment. On the Depth tab of every Look that has a
 * focus region (Tilt Shift included), a Focus on guide row sits under the slider: a switch and a line that
 * says what it's doing right now.
 * When the space is shorter than the design's height the gaps tighten; nothing reflows sideways.
 */
class LookControls(ctx: Context) : FrameLayout(ctx) {
    var onSelect: ((Int) -> Unit)? = null
    var onChoice: ((Int) -> Unit)? = null
    var onReset: (() -> Unit)? = null
    /** The Focus on guide switch was flipped. */
    var onGuideToggle: ((Boolean) -> Unit)? = null

    /** Focus on guide's state: on, whether the current guide can be followed, and the line under the label. */
    data class GuideRow(val on: Boolean, val available: Boolean, val line: String)
    val slider = ValueSlider(ctx)
    /** The height this block may use (px); set by the screen layout. */
    var available = Int.MAX_VALUE

    private fun dp(v: Float) = context.dp(v)
    private fun dpi(v: Float) = dp(v).roundToInt()

    private val names = FadeScroller(ctx, dp(24f))
    private val namesRow = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private val divider = View(ctx).apply { setBackgroundColor(T.alpha(Color.WHITE, 0.14f)) }
    /** Reset all: this Look's sliders and choices back to their starting 50%. Dimmed when there's nothing to reset. */
    private val reset = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
        addView(ImageView(ctx).apply { setImageResource(R.drawable.ic_reset_ev) }, LinearLayout.LayoutParams(dpi(12f), dpi(12f)))
        addView(ctx.text("Reset all", 11f, T.IVORY, T.medium, caps = true), LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { leftMargin = dpi(5f) })
        background = android.graphics.drawable.InsetDrawable(pill(T.CARBON, dp(13f), T.IVORY, dpi(1f).coerceAtLeast(1)), 0, dpi(9f), 0, dpi(9f))
        setPadding(dpi(10f), 0, dpi(10f), 0)
        contentDescription = "Reset all settings for this Look"
    }
    private val choices = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private val value = ctx.text("", 12f, T.AMBER, T.medium, 0.08f).apply { gravity = Gravity.END or Gravity.CENTER_VERTICAL }
    private val empty = ctx.text("No Look applied", 11f, T.IVORY, T.medium).apply { gravity = Gravity.CENTER }

    // Focus on guide: a hairline, then link icon, label and state line on the left and the Settings switch on the right
    private val guideLine = View(ctx).apply { setBackgroundColor(T.alpha(Color.WHITE, 0.08f)) }
    private val guideIcon = ImageView(ctx).apply { setImageResource(R.drawable.ic_link) }
    private val guideLabel = ctx.text("Focus on guide", 11f, T.IVORY, T.medium, caps = true)
    private val guideState = ctx.text("", 11f, T.SUBTLE, T.regular).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
    private val guideSwitch = SwitchView(ctx).apply { contentDescription = "Focus on guide" }
    private val guideRow = FrameLayout(ctx).apply {
        val col = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_VERTICAL }
        val top = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        top.addView(guideIcon, LinearLayout.LayoutParams(dpi(12f), dpi(12f)))
        top.addView(guideLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { leftMargin = dpi(8f) })
        col.addView(top)
        col.addView(guideState, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { leftMargin = dpi(20f); topMargin = dpi(2f) })
        addView(col, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT).apply { rightMargin = dpi(52f) })
        addView(guideSwitch, LayoutParams(dpi(44f), dpi(44f), Gravity.END or Gravity.CENTER_VERTICAL))
    }
    private var guide: GuideRow? = null

    init {
        setBackgroundColor(T.CARBON)
        names.addView(namesRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))
        reset.setOnClickListener { onReset?.invoke() }
        addView(names); addView(divider); addView(reset); addView(choices); addView(slider); addView(value); addView(empty)
        guideSwitch.onToggle = { v -> onGuideToggle?.invoke(v) }
        addView(guideLine); addView(guideRow)
    }

    /** Focus on guide's state, or null where the Look has no focus region. Shown only on the Depth tab. */
    fun setGuide(g: GuideRow?) {
        guide = g
        if (g != null) {
            val c = if (g.on && g.available) T.AMBER else T.IVORY
            guideIcon.setColorFilter(c); guideLabel.setTextColor(c)
            guideState.text = g.line
            guideSwitch.checked = g.on && g.available
            guideSwitch.isEnabled = g.available
            guideRow.alpha = if (g.available) 1f else 0.4f
            guideSwitch.contentDescription = when { !g.available -> "Focus on guide, not available for this guide"; g.on -> "Focus on guide on"; else -> "Focus on guide off" }
        }
        place()
    }

    /** The row shows on the Depth tab only, for every Look with a focus region. */
    private fun guideShown(): Boolean {
        val c = mode.controls.getOrNull(active) ?: return false
        return guide != null && mode.follows && c.slot == mode.depthSlot && empty.visibility != VISIBLE
    }

    private var mode = ArtMode.OFF
    private var active = 0

    /**
     * Shows [mode]'s controls with control [active] selected. [locked] maps value slots the guide is setting
     * to the value it sets (shown dimmed). Rebuilds rows only when the look changes.
     */
    fun bind(mode: ArtMode, v: FloatArray, active: Int, locked: Map<Int, Float> = emptyMap()) {
        val rebuilt = mode != this.mode || namesRow.childCount == 0
        this.mode = mode; this.active = active
        val off = mode == ArtMode.OFF || mode.controls.isEmpty()
        empty.visibility = if (off) VISIBLE else GONE
        for (x in listOf(names, divider, reset, slider, value)) x.visibility = if (off) GONE else VISIBLE
        if (off) { choices.visibility = GONE; place(); return }

        if (rebuilt) {
            namesRow.removeAllViews()
            mode.controls.forEachIndexed { i, c ->
                namesRow.addView(context.text(c.label, 11f, T.IVORY, T.medium, caps = true).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    setOnClickListener { onSelect?.invoke(i) }
                }, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT).apply { if (i > 0) leftMargin = dpi(14f) })
            }
            names.scrollTo(0, 0)
        }
        for (i in 0 until namesRow.childCount) (namesRow.getChildAt(i) as TextView).apply { setTextColor(if (i == active) T.AMBER else T.IVORY); typeface = if (i == active) T.semibold else T.medium }
        namesRow.getChildAt(active)?.let { names.reveal(it, smooth = !rebuilt) }
        val d0 = mode.defaults
        val changed = d0.indices.any { !(mode == ArtMode.HOLGA && it == 5) && kotlin.math.abs(v.getOrElse(it) { d0[it] } - d0[it]) > 0.001f }
        reset.isEnabled = changed; reset.alpha = if (changed) 1f else 0.4f

        val c = mode.controls[active]
        val variation = v.getOrElse(5) { 0f }.roundToInt().coerceIn(0, (mode.variations.size - 1).coerceAtLeast(0))
        if (c.choices) {
            choices.visibility = VISIBLE
            choices.removeAllViews()
            mode.variations.forEachIndexed { i, name ->
                choices.addView(context.text(name, 11f, if (i == variation) T.AMBER else T.IVORY, if (i == variation) T.semibold else T.medium, caps = true).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    setOnClickListener { onChoice?.invoke(i) }
                }, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT).apply { if (i > 0) leftMargin = dpi(14f) })
            }
        } else choices.visibility = GONE

        if (c.slot < 0) { slider.visibility = GONE; value.visibility = GONE }
        else {
            // Leaks · Off: the amount has nothing to act on, so the slider dims and reads 0
            val dormant = c.choices && mode.variations.getOrNull(variation) == "OFF"
            val guided = locked[c.slot]
            slider.enabledLook = !dormant
            slider.locked = guided != null
            slider.value = guided ?: v[c.slot]
            value.alpha = if (dormant || guided != null) 0.4f else 1f
            setValue(if (dormant) 0f else guided ?: v[c.slot])
        }
        place()
    }

    /** The readout for the active control (degrees for Tilt Shift's angle). */
    fun setValue(f: Float) {
        val c = mode.controls.getOrNull(active) ?: return
        value.text = if (c.degrees) "${((f - 0.5f) * 90f).roundToInt()}°" else "${(f * 100).roundToInt()}"
    }

    private fun lp(v: View, x: Float, y: Float, w: Int, h: Int) {
        v.layoutParams = LayoutParams(w, h).apply { leftMargin = dpi(x); topMargin = dpi(y) }
    }

    /** Natural height in dp for the current control. */
    private fun natural(): Float {
        if (empty.visibility == VISIBLE) return 72f
        val hasChoices = choices.visibility == VISIBLE; val hasSlider = slider.visibility == VISIBLE
        return 4f + 32f + 6f + (if (hasChoices) 26f + (if (hasSlider) 6f else 0f) else 0f) + (if (hasSlider) 18f else 0f) + 12f +
            (if (guideShown()) GUIDE_ROW - 8f else 0f)   // the row's own touch area stands in for most of the bottom gap
    }

    private fun place() {
        val w = (width.takeIf { it > 0 } ?: (resources.displayMetrics.widthPixels - dpi(32f)))
        val wd = w / dp(1f)
        val showGuide = guideShown()
        guideLine.visibility = if (showGuide) VISIBLE else GONE
        guideRow.visibility = if (showGuide) VISIBLE else GONE
        if (empty.visibility == VISIBLE) { minimumHeight = 0; lp(empty, 0f, 0f, w, dpi(72f)); requestLayout(); return }
        val depthTab = 4f + 32f + 6f + 18f + 12f + GUIDE_ROW - 8f   // natural() on the Depth tab
        if (BuildConfig.GL_LOOKS) {
            // Crooked Light GL (Lissy, 7 Dec): every tab of every Look uses the Depth tab's layout. Tabs, Reset all and
            // the slider sit at the same heights on every tab; the space under the slider is kept for Focus on guide
            // and left empty where a tab has no switch. A Leaks / Colour shift row goes into that space (under the
            // slider, or in the slider's place when the tab has no slider), so nothing above it moves.
            val compact = dp(depthTab) > available
            val top = if (compact) 0f else 4f
            val gap = if (compact) 4f else 6f
            lp(names, 0f, top, dpi(wd - 121f), dpi(32f))
            lp(divider, wd - 111f, top + 7f, dpi(1f), dpi(18f))
            lp(reset, wd - 100f, top - 6f, dpi(100f), dpi(44f))
            val sliderY = top + 32f + gap
            lp(slider, 0f, sliderY, dpi(wd - 40f), dpi(18f))
            lp(value, wd - 30f, sliderY, dpi(30f), dpi(18f))
            val below = sliderY + 18f + (if (compact) 0f else 8f)
            if (choices.visibility == VISIBLE) {
                if (slider.visibility == VISIBLE) lp(choices, 0f, below + (if (compact) 2f else 9f), w, dpi(26f))
                else lp(choices, 0f, sliderY - 4f, w, dpi(26f))
            }
            if (showGuide) {
                guideState.visibility = if (compact) GONE else VISIBLE
                guideLine.visibility = if (compact) GONE else VISIBLE
                lp(guideLine, 0f, below, w, dpi(1f))
                lp(guideRow, 0f, below + (if (compact) 0f else 1f), w, dpi(if (compact) 30f else 44f))
            }
            // the panel keeps the Depth tab's height on every tab, so whatever sits under it never shifts
            minimumHeight = dpi(if (compact) 84f else depthTab)
            requestLayout(); return
        }
        val compact = dp(natural()) > available
        val top = if (compact) 0f else 4f
        val gap = if (compact) 4f else 6f
        lp(names, 0f, top, dpi(wd - 121f), dpi(32f))
        lp(divider, wd - 111f, top + 7f, dpi(1f), dpi(18f))
        lp(reset, wd - 100f, top - 6f, dpi(100f), dpi(44f))
        var y = top + 32f + gap
        if (choices.visibility == VISIBLE) { lp(choices, 0f, y, w, dpi(26f)); y += 26f + gap }
        lp(slider, 0f, y, dpi(wd - 40f), dpi(18f))
        lp(value, wd - 30f, y, dpi(30f), dpi(18f))
        if (showGuide) {
            // compact (short screens): no hairline and no state line, so the row still fits the smallest slot
            guideState.visibility = if (compact) GONE else VISIBLE
            guideLine.visibility = if (compact) GONE else VISIBLE
            y += 18f + (if (compact) 0f else 8f)
            lp(guideLine, 0f, y, w, dpi(1f))
            y += if (compact) 0f else 1f
            lp(guideRow, 0f, y, w, dpi(if (compact) 30f else 44f))
        }
        requestLayout()
    }

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) { super.onSizeChanged(w, h, ow, oh); if (w != ow) post { place() } }

    @Suppress("unused") private val locale = Locale.US

    private companion object {
        /** The Focus on guide row: 8dp gap, a 1dp hairline and a 44dp row (fits a Pixel's 124dp slot in full). */
        const val GUIDE_ROW = 53f
    }
}
