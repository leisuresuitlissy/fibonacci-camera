package com.lissy.fibcam

/**
 * Which files in the photo folder are shots, for paging through them in the viewer. Plain Kotlin, so it is
 * tested on the JVM.
 *
 * Every press of the shutter saves FIB_yyyyMMdd_HHmmss, and may add one copy of it: FIB_…_<look> for a
 * Look, FIB_…_double[_<look>] for a double exposure. Those belong together as one shot. Copies made later in
 * Edit a copy end in their own _HHmmss and aren't shots, and nor is anything without the FIB_ name.
 */
object Shots {
    /** One file in the folder: its MediaStore id and display name. */
    data class File(val id: Long, val name: String)

    /**
     * One shot as the viewer shows it: [shown] is its Look or double copy if it has one, otherwise the shot
     * itself; [original] is the unfiltered shot (null if Settings › Save original copy removed it).
     */
    data class Shot(val shown: Long, val original: Long?, val double: Boolean) {
        /** What Edit opens: the original, so its Look comes back; a double exposure opens as itself. */
        val editTarget: Long get() = if (double) shown else original ?: shown
        /** What Delete removes: the photo and its unfiltered original. A double's originals are kept. */
        val deleteTargets: List<Long> get() = if (double) listOf(shown) else listOfNotNull(shown, original).distinct()
    }

    private val SHOT = Regex("""(FIB_\d{8}_\d{6}(?: \(\d+\))?)(?:_(.+))?""")
    private val EDIT_COPY = Regex(""".*_\d{6}(?: \(\d+\))?""")

    /** Newest first, by the capture time in the name. */
    fun group(files: List<File>): List<Shot> {
        class Acc(val key: String) { var original = -1L; var copy = -1L; var double = false }
        val byKey = HashMap<String, Acc>()
        for (f in files) {
            val m = SHOT.matchEntire(f.name.substringBeforeLast('.')) ?: continue
            val tail = m.groupValues[2]
            if (tail.isNotEmpty() && EDIT_COPY.matches(tail)) continue
            val a = byKey.getOrPut(m.groupValues[1]) { Acc(m.groupValues[1]) }
            if (tail.isEmpty()) { if (f.id > a.original) a.original = f.id }
            else if (f.id > a.copy) { a.copy = f.id; a.double = tail == "double" || tail.startsWith("double_") }
        }
        return byKey.values
            .sortedWith(compareByDescending<Acc> { it.key.take(19) }.thenByDescending { maxOf(it.original, it.copy) })
            .map { a -> Shot(if (a.copy >= 0) a.copy else a.original, a.original.takeIf { it >= 0 }, a.copy >= 0 && a.double) }
    }
}
