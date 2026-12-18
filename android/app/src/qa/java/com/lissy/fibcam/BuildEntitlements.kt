package com.lissy.fibcam

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import kotlin.math.roundToInt

/*
 * QA BUILD ONLY (src/qa). Crooked Light QA's simulated Free/Pro: no Google Play Billing, no payment details, no
 * real transactions. Release builds compile src/release instead, which has none of this.
 *
 * Simulated ownership (a purchase exists, and whether it has expired) is kept apart from the active entitlement,
 * so Restore purchase can be tested properly: Simulate Free leaves a purchase to restore; Reset simulated
 * purchases leaves nothing; Simulate expired leaves an expired one.
 */
object BuildEntitlements {
    fun create(ctx: Context): EntitlementProvider = SimulatedEntitlements(ctx)
}

private class SimulatedEntitlements(private val ctx: Context) : EntitlementProvider {
    private val prefs = ctx.getSharedPreferences("crooked_light_qa_entitlement", Context.MODE_PRIVATE)
    private val listeners = LinkedHashSet<() -> Unit>()
    private val main = Handler(Looper.getMainLooper())

    // first run of the freemium build: Free, nothing owned
    override val entitlement: Entitlement get() = if (prefs.getString("active", "FREE") == "PRO") Entitlement.PRO else Entitlement.FREE
    private val owned get() = prefs.getBoolean("owned", false)
    private val expired get() = prefs.getBoolean("expired", false)
    override val priceLabel get() = Pro.PLACEHOLDER_PRICE
    override val renewalLabel get() = Pro.PLACEHOLDER_RENEWAL
    override val allowPreviewScreenshots get() = prefs.getBoolean("allowPreviewScreenshots", false)

    private fun set(active: Entitlement, owned: Boolean = this.owned, expired: Boolean = this.expired) {
        val changed = active != entitlement
        prefs.edit().putString("active", active.name).putBoolean("owned", owned).putBoolean("expired", expired).commit()
        android.util.Log.i("CLPRO", "entitlement ${active.name} owned=$owned expired=$expired")
        if (changed) main.post { listeners.toList().forEach { it() } }
    }

    override fun addListener(l: () -> Unit) { listeners.add(l) }
    override fun removeListener(l: () -> Unit) { listeners.remove(l) }

    override fun purchase(activity: Activity, done: (PurchaseResult) -> Unit) {
        var answered = false
        fun answer(r: PurchaseResult) { if (answered) return; answered = true; done(r) }
        val dlg = qaDialog(activity, "QA · Simulated purchase",
            "Test build only. No payment is taken and Google Play isn’t contacted. Choose what the store would report.") { box, d ->
            box.addView(button(activity, "Simulate successful purchase", true) {
                set(Entitlement.PRO, owned = true, expired = false); answer(PurchaseResult.Success); d.dismiss() })
            box.addView(button(activity, "Simulate cancelled purchase", false) { answer(PurchaseResult.Cancelled); d.dismiss() })
            box.addView(button(activity, "Simulate failed purchase", false) {
                answer(PurchaseResult.Failed("Purchase failed. You weren’t charged. Try again.")); d.dismiss() })
        }
        dlg.setOnDismissListener { answer(PurchaseResult.Cancelled) }    // Back or outside = the user cancelled
    }

    override fun restore(activity: Activity, done: (RestoreResult) -> Unit) {
        when {
            owned && !expired -> { set(Entitlement.PRO); done(RestoreResult.RESTORED) }
            owned && expired -> { set(Entitlement.FREE); done(RestoreResult.EXPIRED) }
            else -> done(RestoreResult.NOTHING_TO_RESTORE)
        }
    }

    override fun testHook(value: String) {
        when (value.uppercase()) {
            "PRO" -> set(Entitlement.PRO, owned = true, expired = false)
            "FREE" -> set(Entitlement.FREE, owned = false, expired = false)
        }
    }

    // ---------------------------------------------------------------- hidden test controls (version number × 7)
    override val testTools: ((Activity) -> Unit) = { a -> showTools(a) }

    private fun status(): String = when {
        entitlement == Entitlement.PRO -> "Pro (simulated purchase active)"
        owned && expired -> "Free (simulated subscription expired)"
        owned -> "Free (a simulated purchase can be restored)"
        else -> "Free (no simulated purchase)"
    }

    private fun showTools(a: Activity) {
        val d = a.resources.displayMetrics.density
        fun px(v: Float) = (v * d).roundToInt()
        BottomSheet.show(a, "Crooked Light QA test access") { box, dlg ->
            val eyebrow = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
            eyebrow.addView(android.widget.ImageView(a).apply { setImageResource(R.drawable.ic_crown) }, LinearLayout.LayoutParams(px(18f), px(18f)))
            eyebrow.addView(text(a, "CROOKED LIGHT QA", 12f, T.AMBER, T.semibold).apply { letterSpacing = 0.08f }, LinearLayout.LayoutParams(-2, -2).apply { leftMargin = px(8f) })
            box.addView(eyebrow, LinearLayout.LayoutParams(-1, -2).apply { rightMargin = px(40f) })
            box.addView(text(a, "Test access", 26f, T.IVORY, T.semibold), LinearLayout.LayoutParams(-1, -2).apply { topMargin = px(12f) })
            val now = text(a, "", 14f, T.alpha(T.IVORY, 0.82f), T.regular).apply { accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE }
            box.addView(now, LinearLayout.LayoutParams(-1, -2).apply { topMargin = px(8f) })
            // Free / Pro / Expired, as in the mockup
            val seg = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; setPadding(px(3f), px(3f), px(3f), px(3f)); background = pill(T.CARBON, 26 * d, T.BORDER, px(1f).coerceAtLeast(1)) }
            val opts = listOf("Free" to "Simulate Free user", "Pro" to "Simulate Pro user", "Expired" to "Simulate expired subscription")
            val cells = opts.map { (n, desc) -> text(a, n, 15f, T.IVORY, T.medium).apply { gravity = Gravity.CENTER; contentDescription = desc; minHeight = px(44f) } }
            fun paint() {
                now.text = "Current: ${status()}"
                val sel = when { entitlement == Entitlement.PRO -> 1; owned && expired -> 2; else -> 0 }
                cells.forEachIndexed { i, c -> val on = i == sel
                    c.setTextColor(if (on) T.CARBON else T.IVORY); c.typeface = if (on) T.semibold else T.medium
                    c.background = if (on) pill(T.AMBER, 22 * d) else null; c.isSelected = on }
            }
            cells.forEachIndexed { i, c ->
                c.setOnClickListener {
                    when (i) {
                        0 -> set(Entitlement.FREE)
                        1 -> set(Entitlement.PRO, owned = true, expired = false)
                        else -> set(Entitlement.FREE, owned = true, expired = true)
                    }
                    paint(); toast(a, "QA: ${status()}")
                }
                seg.addView(c, LinearLayout.LayoutParams(0, px(44f), 1f))
            }
            box.addView(seg, LinearLayout.LayoutParams(-1, -2).apply { topMargin = px(18f) })
            box.addView(text(a, "Changes apply immediately. No real charges.", 13f, T.SUBTLE, T.regular).apply { gravity = Gravity.CENTER },
                LinearLayout.LayoutParams(-1, -2).apply { topMargin = px(12f); bottomMargin = px(10f) })
            fun row(t: String, act: () -> Unit) {
                box.addView(View(a).apply { setBackgroundColor(T.alpha(Color.WHITE, 0.12f)) }, LinearLayout.LayoutParams(-1, px(1f)))
                box.addView(text(a, t, 15f, T.IVORY, T.regular).apply { gravity = Gravity.CENTER_VERTICAL; minHeight = px(52f); setOnClickListener { act(); paint() } }, LinearLayout.LayoutParams(-1, -2))
            }
            row("Reset simulated purchases") { set(Entitlement.FREE, owned = false, expired = false); toast(a, "QA: simulated purchases cleared") }
            row("Reset freemium test state") {
                set(Entitlement.FREE, owned = false, expired = false)
                // the remembered "last free Look / guide" used when Pro ends; Looks' own settings are kept
                val p = ctx.getSharedPreferences("fibcam", Context.MODE_PRIVATE)
                p.edit().apply { for (k in p.all.keys) if (k.startsWith("fm:")) remove(k) }.apply()
                toast(a, "QA: freemium test state reset (Free, first run)")
            }
            // QA only: let Pro previews be captured (design reviews, marketing); off by default
            box.addView(View(a).apply { setBackgroundColor(T.alpha(Color.WHITE, 0.12f)) }, LinearLayout.LayoutParams(-1, px(1f)))
            val shots = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; minimumHeight = px(52f) }
            shots.addView(text(a, "Allow premium preview screenshots", 15f, T.IVORY, T.regular), LinearLayout.LayoutParams(0, -2, 1f))
            shots.addView(SwitchView(a).apply { checked = allowPreviewScreenshots; contentDescription = "Allow premium preview screenshots"
                onToggle = { v -> prefs.edit().putBoolean("allowPreviewScreenshots", v).apply(); toast(a, if (v) "QA: premium previews can be captured" else "QA: premium previews protected") } })
            box.addView(shots, LinearLayout.LayoutParams(-1, -2))
            box.addView(View(a).apply { setBackgroundColor(T.alpha(Color.WHITE, 0.12f)) }, LinearLayout.LayoutParams(-1, px(1f)))
            paint()
        }
    }

    // ---------------------------------------------------------------- bits
    private fun toast(a: Activity, s: String) = Toast.makeText(a, s, Toast.LENGTH_SHORT).show()

    private fun text(c: Context, s: String, sp: Float, color: Int, face: android.graphics.Typeface) = TextView(c).apply {
        text = s; setTextSize(TypedValue.COMPLEX_UNIT_SP, sp); setTextColor(color); typeface = face; includeFontPadding = false
    }

    private fun button(a: Activity, s: String, primary: Boolean, onClick: () -> Unit): TextView {
        val d = a.resources.displayMetrics.density
        return text(a, s, 14f, if (primary) T.CARBON else T.IVORY, T.medium).apply {
            gravity = Gravity.CENTER; setPadding((16 * d).toInt(), (12 * d).toInt(), (16 * d).toInt(), (12 * d).toInt()); minHeight = (48 * d).toInt()
            background = if (primary) pill(T.AMBER, 12 * d) else pill(T.CARBON, 12 * d, T.BORDER, (d).toInt().coerceAtLeast(1))
            layoutParams = LinearLayout.LayoutParams(-1, -2).apply { topMargin = (8 * d).toInt() }
            setOnClickListener { onClick() }
        }
    }

    /** The app's centred sheet style (as Reset camera settings), labelled QA so it can't be mistaken for a store prompt. */
    private fun qaDialog(a: Activity, title: String, body: String, build: (LinearLayout, Dialog) -> Unit): Dialog {
        val d = a.resources.displayMetrics.density
        val dlg = Dialog(a)
        dlg.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        dlg.setTitle(title)
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; setPadding((20 * d).toInt(), (20 * d).toInt(), (20 * d).toInt(), (16 * d).toInt())
            background = pill(T.GRAPHITE, 16 * d)
        }
        box.addView(text(a, title, 17f, T.AMBER, T.semibold))
        box.addView(text(a, body, 13f, T.SUBTLE, T.regular).apply { setPadding(0, (8 * d).toInt(), 0, (8 * d).toInt()); setLineSpacing(0f, 1.2f) })
        build(box, dlg)
        dlg.setContentView(box)
        dlg.window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        dlg.window?.setLayout((a.resources.displayMetrics.widthPixels * 0.9f).toInt(), ViewGroup.LayoutParams.WRAP_CONTENT)
        dlg.show()
        return dlg
    }
}
