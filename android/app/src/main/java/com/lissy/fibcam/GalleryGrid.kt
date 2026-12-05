package com.lissy.fibcam

import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.LruCache
import android.util.Size
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.AbsListView
import android.widget.BaseAdapter
import android.widget.FrameLayout
import android.widget.GridView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * The gallery behind the picture-plus button: every photo the app can see, newest first, in a grid.
 * Tap ticks a photo, tap again unticks it. Share / Edit / Delete act on the ticked photos, using the same
 * icons, labels and order as the single-photo viewer. The grid only reads: ticking never imports, copies
 * or files anything. What it can see is whatever MediaStore lists for this app's current photo access.
 */
class GalleryGrid(
    ctx: Context,
    private val insetTop: Int,
    private val insetBottom: Int,
    private val onShare: (List<Uri>) -> Unit,
    private val onEdit: (Uri) -> Unit,
    private val onDelete: (List<Uri>) -> Unit,
    private val onClose: () -> Unit,
    canAskForMore: Boolean,
    private val onAskForMore: () -> Unit,
) : FrameLayout(ctx) {

    class Item(val id: Long, val uri: Uri)

    private var items: List<Item> = emptyList()
    val selection = PhotoSelection()

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newFixedThreadPool(2)
    private val queryIo = Executors.newSingleThreadExecutor()
    private val cache = object : LruCache<Long, Bitmap>((Runtime.getRuntime().maxMemory() / 16).toInt()) {
        override fun sizeOf(key: Long, value: Bitmap) = value.byteCount
    }
    private var loaded = false
    private var askable = canAskForMore

    private fun dpf(v: Float) = context.dp(v)
    private fun dpi(v: Float) = dpf(v).roundToInt()
    private val match = ViewGroup.LayoutParams.MATCH_PARENT
    private val wrap = ViewGroup.LayoutParams.WRAP_CONTENT

    private val topIcon: ImageView
    private val title: TextView
    private val grid: GridView
    private val empty: TextView
    private val bar: LinearLayout
    private val editAction: View
    private val barH: Int
    private val more: TextView

    init {
        setBackgroundColor(Color.BLACK); isClickable = true
        barH = insetBottom + dpi(88f)

        val cols = 3
        val gap = dpi(2f)
        grid = GridView(ctx).apply {
            numColumns = cols; horizontalSpacing = gap; verticalSpacing = gap
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            selector = android.graphics.drawable.ColorDrawable(Color.TRANSPARENT)
            clipToPadding = false
            setPadding(0, 0, 0, insetBottom)
            adapter = Adapter()
            setOnItemClickListener { _, _, pos, _ -> items.getOrNull(pos)?.let { tap(it) } }
        }
        addView(grid, FrameLayout.LayoutParams(match, match).apply { topMargin = insetTop + dpi(56f) })

        empty = context.text("No photos to show", 14f, T.SUBTLE, T.regular).apply { gravity = Gravity.CENTER; visibility = View.GONE }
        addView(empty, FrameLayout.LayoutParams(wrap, wrap, Gravity.CENTER))

        topIcon = ImageView(ctx).apply {
            setImageResource(R.drawable.ic_back); scaleType = ImageView.ScaleType.CENTER; contentDescription = "Back to camera"
            setOnClickListener { if (!selection.isEmpty) { selection.clear(); refresh() } else onClose() }
        }
        addView(topIcon, FrameLayout.LayoutParams(dpi(48f), dpi(48f)).apply { topMargin = insetTop + dpi(4f); leftMargin = dpi(6f) })
        title = context.text("Select photos", 16f, T.IVORY, T.medium)
        addView(title, FrameLayout.LayoutParams(wrap, dpi(48f)).apply { topMargin = insetTop + dpi(4f); leftMargin = dpi(60f) }.also { title.gravity = Gravity.CENTER_VERTICAL })

        // without full photo access: Android's own prompt again, to allow all photos or pick more
        more = context.text("Choose photos", 14f, T.AMBER, T.medium).apply {
            gravity = Gravity.CENTER_VERTICAL; setPadding(dpi(12f), 0, dpi(16f), 0); contentDescription = "Choose which photos Crooked Light can see"
            setOnClickListener { onAskForMore() }
            visibility = if (canAskForMore) View.VISIBLE else View.GONE
        }
        addView(more, FrameLayout.LayoutParams(wrap, dpi(48f), Gravity.END).apply { topMargin = insetTop + dpi(4f) })

        // the action bar: built exactly like the viewer's (Share, Edit, Delete; 24dp icon, 12dp label)
        bar = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; setBackgroundColor(T.CARBON); isClickable = true }
        fun action(icon: Int, name: String, act: () -> Unit) = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER; contentDescription = name
            addView(ImageView(context).apply { setImageResource(icon) }, LinearLayout.LayoutParams(dpi(24f), dpi(24f)))
            addView(context.text(name, 12f, T.IVORY, T.medium), LinearLayout.LayoutParams(wrap, wrap).apply { topMargin = dpi(6f) })
            setOnClickListener { if (isEnabled) act() }
        }
        bar.addView(action(R.drawable.ic_share, "Share") { onShare(selectedUris()) }, LinearLayout.LayoutParams(0, match, 1f))
        editAction = action(R.drawable.ic_edit, "Edit") { selectedUris().singleOrNull()?.let(onEdit) }
        bar.addView(editAction, LinearLayout.LayoutParams(0, match, 1f))
        bar.addView(action(R.drawable.ic_delete, "Delete") { onDelete(selectedUris()) }, LinearLayout.LayoutParams(0, match, 1f))
        addView(bar, FrameLayout.LayoutParams(match, barH, Gravity.BOTTOM).also { bar.setPadding(0, 0, 0, insetBottom) })

        refresh()
    }

    fun setCanAskForMore(on: Boolean) { askable = on; refresh() }

    /** The ticked photos, in the order they appear in the grid (newest first). */
    fun selectedUris(): List<Uri> = items.filter { selection.contains(it.id) }.map { it.uri }
    fun idOf(uri: Uri): Long? = items.firstOrNull { it.uri == uri }?.id ?: runCatching { ContentUris.parseId(uri) }.getOrNull()

    /** Back: an active selection is cleared first; returns false when there was nothing to clear. */
    fun backPressed(): Boolean {
        if (selection.isEmpty) return false
        selection.clear(); refresh(); return true
    }

    /** Re-reads the gallery. Ticks survive for photos that are still there. [then] gets the ids now present. */
    fun reload(then: ((Set<Long>) -> Unit)? = null) {
        queryIo.execute {
            val found = query(context)
            main.post {
                items = found; loaded = true
                selection.keepOnly(found.map { it.id })
                (grid.adapter as BaseAdapter).notifyDataSetChanged()
                refresh()
                then?.invoke(found.mapTo(HashSet()) { it.id })
            }
        }
    }

    private fun tap(item: Item) { selection.toggle(item.id); refresh() }

    private fun refresh() {
        val n = selection.size
        title.text = if (n == 0) "Select photos" else "$n selected"
        topIcon.setImageResource(if (n == 0) R.drawable.ic_back else R.drawable.ic_close)
        topIcon.contentDescription = if (n == 0) "Back to camera" else "Clear selection"
        more.visibility = if (askable && n == 0) View.VISIBLE else View.GONE
        bar.visibility = if (selection.bar == PhotoSelection.Bar.HIDDEN) View.GONE else View.VISIBLE
        val single = selection.bar == PhotoSelection.Bar.SINGLE
        editAction.isEnabled = single
        editAction.alpha = if (single) 1f else 0.38f
        editAction.contentDescription = if (single) "Edit" else "Edit, select one photo to edit"
        grid.setPadding(0, 0, 0, if (n == 0) insetBottom else barH)
        empty.visibility = if (loaded && items.isEmpty()) View.VISIBLE else View.GONE
        for (i in 0 until grid.childCount) (grid.getChildAt(i) as? Tile)?.invalidate()
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        io.shutdownNow(); queryIo.shutdownNow(); cache.evictAll()
    }

    private inner class Adapter : BaseAdapter() {
        override fun getCount() = items.size
        override fun getItem(p: Int) = items[p]
        override fun getItemId(p: Int) = items[p].id
        override fun hasStableIds() = true
        override fun getView(p: Int, convert: View?, parent: ViewGroup): View {
            val t = (convert as? Tile) ?: Tile(context).apply { layoutParams = AbsListView.LayoutParams(match, wrap) }
            t.bind(items[p])
            return t
        }
    }

    /** One square thumbnail. Ticked: inset, Amber ring and an Amber check; while selecting, the rest show an empty circle. */
    private inner class Tile(ctx: Context) : View(ctx) {
        var item: Item? = null
        private var bmp: Bitmap? = null
        private val img = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = dpf(2f); color = T.AMBER }
        private val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = T.AMBER }
        private val tick = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = dpf(2f); color = T.CARBON; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
        private val hollow = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = dpf(1.5f); color = T.alpha(T.IVORY, 0.9f); setShadowLayer(dpf(2f), 0f, 0f, T.alpha(Color.BLACK, 0.6f)) }
        private val tint = Paint().apply { color = T.GRAPHITE }
        private val m = Matrix()
        private val r = RectF()
        private val p = Path()

        init { setLayerType(View.LAYER_TYPE_SOFTWARE, null) }      // for the circle's shadow

        override fun onMeasure(w: Int, h: Int) { val s = View.MeasureSpec.getSize(w); setMeasuredDimension(s, s) }

        fun bind(photo: Item) {
            if (item?.id == photo.id && bmp != null) return
            item = photo; bmp = cache.get(photo.id); contentDescription = "Photo"
            invalidate()
            if (bmp != null) return
            val want = photo.id
            val px = max(1, (resources.displayMetrics.widthPixels / 3))
            try {
                io.execute {
                    val b = cache.get(want) ?: runCatching { context.contentResolver.loadThumbnail(photo.uri, Size(px, px), null) }.getOrNull()?.also { b -> cache.put(want, b) }
                    main.post { if (item?.id == want) { bmp = b; invalidate() } }
                }
            } catch (_: java.util.concurrent.RejectedExecutionException) { }
        }

        override fun onDraw(c: Canvas) {
            val it = item ?: return
            val on = selection.contains(it.id)
            val w = width.toFloat(); val h = height.toFloat()
            val inset = if (on) dpf(10f) else 0f
            r.set(inset, inset, w - inset, h - inset)
            val b = bmp
            if (b == null) c.drawRect(r, tint) else {
                val k = max(r.width() / b.width, r.height() / b.height)
                m.setScale(k, k); m.postTranslate(r.centerX() - b.width * k / 2f, r.centerY() - b.height * k / 2f)
                img.shader = BitmapShader(b, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(m) }
                val rad = if (on) dpf(8f) else 0f
                c.drawRoundRect(r, rad, rad, img)
            }
            contentDescription = if (on) "Photo, selected" else "Photo"
            if (on) {
                c.drawRoundRect(r, dpf(8f), dpf(8f), ring)
                val cx = dpf(18f); val cy = dpf(18f); val rr = dpf(11f)
                c.drawCircle(cx, cy, rr, dot)
                p.reset(); p.moveTo(cx - dpf(5f), cy); p.lineTo(cx - dpf(1.5f), cy + dpf(3.5f)); p.lineTo(cx + dpf(5f), cy - dpf(3.5f))
                c.drawPath(p, tick)
            } else if (!selection.isEmpty) {
                c.drawCircle(dpf(18f), dpf(18f), dpf(10f), hollow)
            }
        }
    }

    companion object {
        /** Every image MediaStore lists for this app, newest first. Without photo access that is just the app's own. */
        fun query(ctx: Context): List<Item> {
            val base = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val out = ArrayList<Item>()
            runCatching {
                ctx.contentResolver.query(base, arrayOf(MediaStore.MediaColumns._ID), null, null,
                    "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC")?.use { c ->
                    val col = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                    while (c.moveToNext()) { val id = c.getLong(col); out.add(Item(id, ContentUris.withAppendedId(base, id))) }
                }
            }
            return out
        }
    }
}
