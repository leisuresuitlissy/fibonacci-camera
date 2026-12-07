package com.lissy.fibcam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppPhotosTest {
    private val old = "Pictures/Fibonacci Camera/"
    private val new = "Pictures/Crooked Light/"

    @Test fun shotsAndLookCopiesInEitherFolder() {
        assertTrue(AppPhotos.isAppPhoto(old, "FIB_20261114_133502.jpg", false))
        assertTrue(AppPhotos.isAppPhoto(new, "FIB_20261205_101500_holga.jpg", false))
        assertTrue(AppPhotos.isAppPhoto(old, "FIB_20261205_101500_double_tilt-shift.jpg", false))
    }

    @Test fun editCopiesOfAnyOriginal() {
        assertTrue(AppPhotos.isAppPhoto(old, "FIB_20261114_133502_phi_133640.jpg", false))
        assertTrue(AppPhotos.isAppPhoto(old, "PXL_20261101_090000123_4x5_kino_101112.jpg", false))
        assertTrue(AppPhotos.isAppPhoto(old, "IMG_1234_double_original_101112.jpg", false))
    }

    @Test fun anUnmarkedFileInTheFolderIsNotTheApps() {
        assertFalse(AppPhotos.isAppPhoto(old, "PXL_20261101_090000123.jpg", false))
        assertFalse(AppPhotos.isAppPhoto(old, "Screenshot_20261101.png", false))
    }

    @Test fun ownershipOrSoftwareTagCountsInsideTheFolder() {
        assertTrue(AppPhotos.isAppPhoto(new, "whatever.jpg", true))
        assertTrue(AppPhotos.isAppPhoto(old, "whatever.jpg", false) { "Crooked Light · Edit a copy" })
        assertFalse(AppPhotos.isAppPhoto(old, "whatever.jpg", false) { "Snapseed" })
    }

    @Test fun marksOutsideTheAppFoldersDontCount() {
        assertFalse(AppPhotos.isAppPhoto("DCIM/Camera/", "FIB_20261114_133502.jpg", true))
        assertFalse(AppPhotos.isAppPhoto(null, "FIB_20261114_133502.jpg", false))
    }

    @Test fun theOtherFolderNamesStillNeedAMark() {
        assertTrue(AppPhotos.isAppPhoto("Pictures/Crooked_Light_Updated/", "FIB_20261120_120000.jpg", false))
        assertFalse(AppPhotos.isAppPhoto("Pictures/Crooked_Light_Photo_Selections/", "IMG_0001.jpg", false))
    }

    @Test fun gallerySelectionHasNoDanglingOrWithoutOtherFolders() {
        assertEquals("relative_path IN (?, ?)", AppPhotos.gallerySelection("relative_path", emptyList()))
    }

    @Test fun gallerySelectionAddsOneLikePerOtherFolder() {
        assertEquals("relative_path IN (?, ?) OR relative_path LIKE ? OR relative_path LIKE ?",
            AppPhotos.gallerySelection("relative_path", listOf("a", "b")))
    }
}
