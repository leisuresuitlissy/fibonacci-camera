package com.lissy.fibcam

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import kotlin.math.abs
import kotlin.math.min

/**
 * The viewer's photo, one page per shot. The photo follows a sideways drag and settles into place on
 * release. Page 0 is the newest shot; dragging right to left moves to older ones. No wrapping: at either end
 * the photo gives a little and springs back.
 *
 * It keeps three image views (the page before, this one, the page after) and passes them along as you
 * swipe, so a photo you've just seen doesn't need decoding again.
 */
class PhotoPager(context: Context) : FrameLayout(context) {
    var count = 0; private set
    var index = 0; private set
    /** Fill [view] with page [page]; called whenever a view is given a new page. */
    var bind: (view: ImageView, page: Int) -> Unit = { _, _ -> }
    /** Called after the pager settles on a different page. */
    var onPageChanged: (Int) -> Unit = {}

    private val views = ArrayList<ImageView>()
    private val pages = IntArray(3) { -1 }       // which page each of views[0..2] is showing
    private var offset = 0f                      // how far the pages are dragged, px; > 0 is towards newer
    private val gap = 24f * resources.displayMetrics.density
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val minFling = ViewConfiguration.get(context).scaledMinimumFlingVelocity * 4f
    private var velocity: VelocityTracker? = null
    private var downX = 0f
    private var downY = 0f
    private var startOffset = 0f
    private var dragging = false
    private var settle: ValueAnimator? = null

    init {
        repeat(3) {
            val v = ImageView(context).apply { scaleType = ImageView.ScaleType.FIT_CENTER; contentDescription = "Photo" }
            views.add(v); addView(v, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        }
    }

    /** Shows [n] pages, at page [at]. Every view is filled again. */
    fun setPages(n: Int, at: Int) {
        settle?.cancel(); settle = null
        count = n; index = if (n == 0) 0 else at.coerceIn(0, n - 1); offset = 0f
        pages.fill(-1)
        rebind(); place()
    }

    private val step get() = width + gap

    private fun rebind() {
        for (k in 0..2) {
            val p = index - 1 + k
            val inRange = p in 0 until count
            if (pages[k] != p || !inRange) {
                pages[k] = if (inRange) p else -1
                if (inRange) bind(views[k], p) else { views[k].setImageDrawable(null); views[k].tag = null }
            }
        }
    }

    private fun place() {
        for (k in 0..2) {
            views[k].translationX = (k - 1) * step + offset
            views[k].visibility = if (pages[k] >= 0) View.VISIBLE else View.INVISIBLE
        }
    }

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) { super.onSizeChanged(w, h, ow, oh); place() }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (count == 0) return false
        val vt = velocity ?: VelocityTracker.obtain().also { velocity = it }
        vt.addMovement(e)
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                settle?.let { it.removeAllListeners(); it.cancel() }; settle = null   // catch a settling photo mid-way
                downX = e.x; downY = e.y; startOffset = offset; dragging = abs(offset) > 0.5f
                if (dragging) parent?.requestDisallowInterceptTouchEvent(true)
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = e.x - downX
                if (!dragging && abs(dx) > slop && abs(dx) > abs(e.y - downY)) {
                    dragging = true; downX += if (dx > 0) slop else -slop
                    parent?.requestDisallowInterceptTouchEvent(true)
                }
                if (dragging) { offset = limit(startOffset + (e.x - downX)); place() }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                vt.computeCurrentVelocity(1000)
                val vx = if (e.actionMasked == MotionEvent.ACTION_UP) vt.xVelocity else 0f
                vt.recycle(); velocity = null
                if (dragging || abs(offset) > 0.5f) release(vx)
                dragging = false
            }
        }
        return true
    }

    /** The photo follows the finger, except past either end, where it only gives a little. */
    private fun limit(raw: Float): Float {
        val atNewest = index == 0 && raw > 0
        val atOldest = index == count - 1 && raw < 0
        val o = if (atNewest || atOldest) raw * 0.25f else raw
        return o.coerceIn(-step, step)
    }

    private fun release(vx: Float) {
        val canOlder = index < count - 1
        val canNewer = index > 0
        val target = when {
            canOlder && offset < 0 && (offset < -step * 0.35f || vx < -minFling) -> -step
            canNewer && offset > 0 && (offset > step * 0.35f || vx > minFling) -> step
            else -> 0f
        }
        val from = offset
        val dur = (120 + 200 * min(1f, abs(target - from) / step)).toLong()
        settle = ValueAnimator.ofFloat(from, target).apply {
            duration = dur
            interpolator = DecelerateInterpolator(1.6f)
            addUpdateListener { offset = it.animatedValue as Float; place() }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: Animator) {
                    settle = null
                    offset = 0f
                    if (target != 0f) turn(if (target < 0) 1 else -1) else place()
                }
            })
            start()
        }
    }

    /** Moves one page (+1 older, -1 newer), passing the views along so the photos already shown stay. */
    private fun turn(dir: Int) {
        index += dir
        if (dir > 0) {
            views.add(views.removeAt(0))
            val p0 = pages[0]; pages[0] = pages[1]; pages[1] = pages[2]; pages[2] = p0
        } else {
            views.add(0, views.removeAt(2))
            val p2 = pages[2]; pages[2] = pages[1]; pages[1] = pages[0]; pages[0] = p2
        }
        rebind(); place()
        onPageChanged(index)
    }
}
