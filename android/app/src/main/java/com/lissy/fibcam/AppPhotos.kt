package com.lissy.fibcam

/**
 * Which gallery files are Crooked Light's own, for the default gallery grid. Plain Kotlin so it can be unit tested.
 *
 * A folder alone isn't enough, since other apps can write into it. A file counts only when it sits in one of the
 * app's folders AND carries a mark only this app writes:
 *  - camera shots, Look copies and double exposures are named FIB_yyyyMMdd_HHmmss…;
 *  - Edit a copy names its saves "<original name>_[double_]<crop>[_<look>]_HHmmss.jpg", whatever the original was;
 *  - Android lists the app as the file's owner (anything saved since this install);
 *  - the EXIF Software tag says Crooked Light (edited copies since 22 Nov).
 */
object AppPhotos {
    /**
     * Where the app has saved: the current folder and the older ones, which stay where they are.
     * GL / Play build: Pictures/Crooked Light (new), Crooked Light GL and Crooked Light GL prototype (older builds).
     */
    val FOLDERS = listOf(BuildConfig.LEGACY_PHOTO_DIR2, BuildConfig.LEGACY_PHOTO_DIR, BuildConfig.PHOTO_DIR).distinct()
    /** Folder names Lissy has seen app photos in. Nothing in the app's history writes them, so they still need a mark. */
    val OTHER_FOLDER_NAMES = if (BuildConfig.GL_LOOKS) emptyList() else listOf("Crooked_Light_Updated", "Crooked_Light_Photo_Selections")

    private val editName = Regex("""^.+_(double_)?(phi|original|\d+x\d+)(_[a-z0-9-]+)?_\d{6}\.jpe?g$""", RegexOption.IGNORE_CASE)

    fun inAppFolder(relativePath: String?): Boolean {
        val p = relativePath?.trim('/') ?: return false
        return p in FOLDERS || p.substringAfterLast('/') in OTHER_FOLDER_NAMES
    }

    /** The cheap marks, from MediaStore columns alone. */
    fun hasNameMark(name: String?): Boolean = name != null && (name.startsWith("FIB_") || editName.matches(name))

    fun isSoftwareMark(software: String?): Boolean =
        software != null && (software.startsWith("Crooked Light") || software.startsWith("Fibonacci"))

    /**
     * The MediaStore selection for the gallery grid: the app's folders, plus any folder named in [others].
     * Crooked Light GL has no other folder names, so the clause must not end in a dangling OR (that made the
     * query fail and the GL gallery come up empty).
     */
    fun gallerySelection(column: String, others: List<String> = OTHER_FOLDER_NAMES): String =
        (listOf("$column IN (${FOLDERS.joinToString(", ") { "?" }})") + others.map { "$column LIKE ?" }).joinToString(" OR ")

    fun isAppPhoto(relativePath: String?, name: String?, ownedByApp: Boolean, software: () -> String? = { null }): Boolean =
        inAppFolder(relativePath) && (hasNameMark(name) || ownedByApp || isSoftwareMark(software()))
}
