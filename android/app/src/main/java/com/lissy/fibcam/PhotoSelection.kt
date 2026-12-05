package com.lissy.fibcam

/**
 * Which photos are ticked in the gallery grid, by MediaStore id, in the order they were ticked.
 * Plain Kotlin (no Android types) so it can be unit tested. Selecting never touches the photo itself.
 */
class PhotoSelection {
    private val ids = LinkedHashSet<Long>()

    val size: Int get() = ids.size
    val isEmpty: Boolean get() = ids.isEmpty()
    fun contains(id: Long) = id in ids
    /** The ticked ids, oldest tick first. */
    fun ids(): List<Long> = ids.toList()

    /** Tap: tick it, or untick it if it was ticked. Returns whether it is ticked now. */
    fun toggle(id: Long): Boolean = if (ids.remove(id)) false else { ids.add(id); true }
    fun clear() = ids.clear()

    /** After the gallery reloads: drop ticks for photos that are no longer there, keep the rest as they were. */
    fun keepOnly(present: Collection<Long>) { ids.retainAll(present.toSet()) }

    /** Which actions the bar offers for this many ticked photos. */
    enum class Bar { HIDDEN, SINGLE, MULTIPLE }
    val bar: Bar get() = when (ids.size) { 0 -> Bar.HIDDEN; 1 -> Bar.SINGLE; else -> Bar.MULTIPLE }

    companion object {
        /** The ids asked to be deleted that are still in the gallery afterwards. */
        fun notDeleted(asked: Collection<Long>, stillThere: Collection<Long>): List<Long> {
            val there = stillThere.toSet()
            return asked.filter { it in there }
        }
    }
}
