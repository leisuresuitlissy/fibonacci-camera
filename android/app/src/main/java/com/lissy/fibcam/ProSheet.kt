package com.lissy.fibcam

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import kotlin.math.roundToInt

/**
 * A bottom sheet in Crooked Light's style: Graphite surface, rounded top corners, a small drag handle, a close X,
 * a light scrim. It closes with the X, a swipe down, a tap outside or Back, all through the same dismiss.
 * Its height follows its content (capped, then it scrolls, so large text never hides an action).
 */
object BottomSheet {
    fun show(a: Activity, title: String, secure: Boolean = false, build: (LinearLayout, Dialog) -> Unit): Dialog {
        val d = a.dp(1f)
        val dlg = Dialog(a)
        dlg.requestWindowFeature(Window.FEATURE_NO_TITLE)
        dlg.setTitle(title)                                    // what TalkBack reads as the window appears
        val frame = SheetFrame(a, dlg)
        val surface = FrameLayout(a).apply {
            background = GradientDrawable().apply { setColor(T.GRAPHITE); cornerRadii = floatArrayOf(20 * d, 20 * d, 20 * d, 20 * d, 0f, 0f, 0f, 0f) }
        }
        val column = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        // drag handle
        column.addView(View(a).apply { background = pill(T.BORDER, 2 * d); importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO },
            LinearLayout.LayoutParams((36 * d).roundToInt(), (4 * d).roundToInt()).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = (10 * d).roundToInt() })
        val scroll = ScrollView(a).apply { isVerticalScrollBarEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER }
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding((24 * d).roundToInt(), (30 * d).roundToInt(), (24 * d).roundToInt(), (20 * d).roundToInt()) }
        scroll.addView(body)
        column.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        surface.addView(column, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        // close X, top right, over the content's first line (the eyebrow leaves room for it)
        surface.addView(ImageView(a).apply {
            setImageResource(R.drawable.ic_close); scaleType = ImageView.ScaleType.CENTER; contentDescription = "Close"
            setOnClickListener { dlg.cancel() }
        }, FrameLayout.LayoutParams((48 * d).roundToInt(), (48 * d).roundToInt(), Gravity.END or Gravity.TOP).apply { topMargin = (20 * d).roundToInt(); rightMargin = (12 * d).roundToInt() })
        frame.scroll = scroll
        frame.addView(surface, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM))
        build(body, dlg)
        dlg.setContentView(frame)
        dlg.setCanceledOnTouchOutside(true)
        dlg.window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            setGravity(Gravity.BOTTOM)
            addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND); setDimAmount(0.28f)   // light scrim: the preview stays clear
            setWindowAnimations(android.R.style.Animation_InputMethod)
            WindowCompat.setDecorFitsSystemWindows(this, false)
            // the sheet's surface runs down behind the navigation bar (its actions stay above it, see the insets below)
            addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS)
            navigationBarColor = Color.TRANSPARENT
        }
        // keep the actions above the navigation bar however the window is laid out
        ViewCompat.setOnApplyWindowInsetsListener(surface) { v, ins ->
            val b = ins.getInsets(WindowInsetsCompat.Type.navigationBars() or WindowInsetsCompat.Type.displayCutout()).bottom
            v.setPadding(0, 0, 0, b); ins
        }
        Pro.protect(dlg.window, secure)                        // the sheet's own window, before it is ever drawn
        dlg.show()
        return dlg
    }

    /** Holds the sheet; a downward drag that starts while the content is at its top slides the sheet away. */
    @SuppressLint("ViewConstructor", "ClickableViewAccessibility")
    private class SheetFrame(ctx: Context, val dlg: Dialog) : FrameLayout(ctx) {
        var scroll: ScrollView? = null
        private val slop = ViewConfiguration.get(ctx).scaledTouchSlop
        private var y0 = 0f
        private var dragging = false
        private var vel: android.view.VelocityTracker? = null

        override fun onMeasure(w: Int, h: Int) {
            // never taller than 90% of the screen: past that, the content scrolls
            val cap = (resources.displayMetrics.heightPixels * 0.9f).roundToInt()
            super.onMeasure(w, MeasureSpec.makeMeasureSpec(minOf(cap, MeasureSpec.getSize(h).takeIf { it > 0 } ?: cap), MeasureSpec.AT_MOST))
        }

        override fun onInterceptTouchEvent(e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { y0 = e.rawY; dragging = false }
                MotionEvent.ACTION_MOVE -> if (!dragging && e.rawY - y0 > slop && scroll?.canScrollVertically(-1) != true) { dragging = true; return true }
            }
            return false
        }

        override fun onTouchEvent(e: MotionEvent): Boolean {
            val child = getChildAt(0) ?: return false
            if (vel == null) vel = android.view.VelocityTracker.obtain()
            vel?.addMovement(e)
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { y0 = e.rawY; return true }
                MotionEvent.ACTION_MOVE -> { child.translationY = (e.rawY - y0).coerceAtLeast(0f); return true }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    vel?.computeCurrentVelocity(1000); val vy = vel?.yVelocity ?: 0f
                    vel?.recycle(); vel = null; dragging = false
                    if (child.translationY > child.height * 0.25f || vy > 1800f) {
                        child.animate().translationY(child.height.toFloat()).setDuration(160).withEndAction { dlg.cancel() }.start()
                    } else child.animate().translationY(0f).setDuration(160).start()
                    return true
                }
            }
            return true
        }
    }
}

/**
 * The upgrade sheet (Lissy's mockup, right-hand screen, without Back to camera / Switch to Original / the pill /
 * the padlock): eyebrow, "Unlock <feature>", what Pro includes, Go Pro, the renewal line, Restore purchase.
 * [closed] runs once, whichever way it closes: true after a purchase or restore made Pro active.
 */
class UpgradeSheet(private val a: Activity, private val feature: ProFeature, private val secure: Boolean = false, private val closed: (Boolean) -> Unit) {
    private var unlocked = false
    private lateinit var dlg: Dialog
    private lateinit var error: LinearLayout
    private lateinit var errorText: TextView
    private var busy = false
    private val d = a.dp(1f)
    private fun px(v: Float) = (v * d).roundToInt()
    private fun label(s: String, sp: Float, color: Int, face: android.graphics.Typeface) = TextView(a).apply {
        text = s; setTextSize(TypedValue.COMPLEX_UNIT_SP, sp); setTextColor(color); typeface = face; includeFontPadding = false
    }

    fun show(): UpgradeSheet {
        val heading = Pro.heading(feature)
        dlg = BottomSheet.show(a, heading, secure) { box, _ ->
            val eyebrow = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
            eyebrow.addView(ImageView(a).apply { setImageResource(R.drawable.ic_crown); importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }, LinearLayout.LayoutParams(px(18f), px(18f)))
            eyebrow.addView(label("CROOKED LIGHT PRO", 12f, T.AMBER, T.semibold).apply { letterSpacing = 0.08f }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { leftMargin = px(8f) })
            box.addView(eyebrow, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { rightMargin = px(40f) })
            val h = label(heading, 26f, T.IVORY, T.semibold).apply { setLineSpacing(0f, 1.1f) }
            ViewCompat.setAccessibilityHeading(h, true)
            box.addView(h, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = px(12f) })
            box.addView(label("Get all 14 Looks, Double Exposure and every composition guide.", 15f, T.alpha(T.IVORY, 0.82f), T.regular).apply { setLineSpacing(0f, 1.25f) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = px(10f) })
            // a purchase or restore that didn't go through: one short line, dismissible
            error = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; visibility = View.GONE
                background = pill(T.CARBON, 12 * d, T.BORDER, px(1f).coerceAtLeast(1)); setPadding(px(14f), px(4f), px(4f), px(4f))
            }
            errorText = label("", 13f, T.IVORY, T.regular).apply { accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE }
            error.addView(errorText, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            error.addView(ImageView(a).apply { setImageResource(R.drawable.ic_close); scaleType = ImageView.ScaleType.CENTER; contentDescription = "Dismiss message"
                setOnClickListener { error.visibility = View.GONE } }, LinearLayout.LayoutParams(px(40f), px(40f)))
            box.addView(error, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = px(16f) })
            val buy = label("Go Pro · ${Pro.source.priceLabel}", 16f, T.CARBON, T.semibold).apply {
                gravity = Gravity.CENTER; minHeight = px(52f); setPadding(px(16f), px(14f), px(16f), px(14f))
                background = pill(T.AMBER, 12 * d)
                contentDescription = "Go Pro, ${Pro.source.priceLabel.replace("/", " per ")}"
                setOnClickListener { buy() }
            }
            box.addView(buy, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = px(22f) })
            box.addView(label(Pro.source.renewalLabel, 13f, T.SUBTLE, T.regular).apply { gravity = Gravity.CENTER },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = px(10f) })
            box.addView(label("Restore purchase", 14f, T.IVORY, T.medium).apply {
                gravity = Gravity.CENTER; minHeight = px(44f); paintFlags = paintFlags or Paint.UNDERLINE_TEXT_FLAG
                setOnClickListener { restore() }
                accessibilityDelegate = object : View.AccessibilityDelegate() {
                    override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) { super.onInitializeAccessibilityNodeInfo(host, info); info.className = android.widget.Button::class.java.name }
                }
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = px(10f) })
            // accessibility focus moves into the sheet, onto its heading
            h.postDelayed({ h.performAccessibilityAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS, null) }, 350)
        }
        dlg.setOnDismissListener { closed(unlocked) }
        return this
    }

    fun dismiss() { if (::dlg.isInitialized && dlg.isShowing) dlg.dismiss() }

    private fun fail(msg: String) { errorText.text = msg; error.visibility = View.VISIBLE }

    private fun buy() {
        if (busy) return
        busy = true; error.visibility = View.GONE
        Pro.source.purchase(a) { r ->
            busy = false
            when (r) {
                is PurchaseResult.Success -> unlock()
                is PurchaseResult.Cancelled -> {}                       // back on the sheet, preview untouched
                is PurchaseResult.Failed -> fail(r.message)
            }
        }
    }

    private fun restore() {
        if (busy) return
        busy = true; error.visibility = View.GONE
        Pro.source.restore(a) { r ->
            busy = false
            when (r) {
                RestoreResult.RESTORED -> unlock()
                RestoreResult.NOTHING_TO_RESTORE -> fail("No Crooked Light Pro purchase found to restore.")
                RestoreResult.EXPIRED -> fail("Your Crooked Light Pro subscription has expired.")
                RestoreResult.FAILED -> fail("Couldn’t restore right now. Try again.")
            }
        }
    }

    private fun unlock() {
        if (!Pro.isPro) return
        unlocked = true
        Toast.makeText(a, "Crooked Light Pro unlocked", Toast.LENGTH_SHORT).show()
        dlg.dismiss()
    }
}

/** A short, plain row of text for sheets (sp, follows the system text size). */
internal fun Context.sheetText(s: String, sp: Float, color: Int, face: android.graphics.Typeface = T.regular) = TextView(this).apply {
    text = s; setTextSize(TypedValue.COMPLEX_UNIT_SP, sp); setTextColor(color); typeface = face; includeFontPadding = false
}
