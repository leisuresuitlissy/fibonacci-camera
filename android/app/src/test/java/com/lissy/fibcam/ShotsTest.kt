package com.lissy.fibcam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShotsTest {
    private fun f(id: Long, name: String) = Shots.File(id, name)

    @Test fun newestFirstByCaptureTime() {
        val shots = Shots.group(listOf(
            f(5, "FIB_20261120_090000.jpg"),
            f(9, "FIB_20261205_101500.jpg"),
            f(7, "FIB_20261201_235959.jpg")))
        assertEquals(listOf(9L, 7L, 5L), shots.map { it.shown })
    }

    @Test fun aLookCopyIsShownAndItsOriginalGoesWithIt() {
        val s = Shots.group(listOf(f(1, "FIB_20261205_101500.jpg"), f(2, "FIB_20261205_101500_plastic.jpg"))).single()
        assertEquals(2L, s.shown); assertEquals(1L, s.original)
        assertEquals(1L, s.editTarget); assertEquals(listOf(2L, 1L), s.deleteTargets)
    }

    @Test fun aPlainShotIsItsOwnEverything() {
        val s = Shots.group(listOf(f(3, "FIB_20261205_101500.jpg"))).single()
        assertEquals(3L, s.shown); assertEquals(3L, s.editTarget); assertEquals(listOf(3L), s.deleteTargets)
    }

    @Test fun aLookCopyWithoutItsOriginal() {   // Settings › Save original copy off
        val s = Shots.group(listOf(f(4, "FIB_20261205_101500_tilt-shift.jpg"))).single()
        assertEquals(4L, s.shown); assertNull(s.original); assertEquals(4L, s.editTarget); assertEquals(listOf(4L), s.deleteTargets)
    }

    @Test fun aDoubleOpensAndDeletesAsItself() {
        val s = Shots.group(listOf(f(1, "FIB_20261205_101500.jpg"), f(2, "FIB_20261205_101500_double_kino.jpg"))).single()
        assertEquals(2L, s.shown); assertEquals(2L, s.editTarget); assertEquals(listOf(2L), s.deleteTargets)
    }

    @Test fun editCopiesAndOtherPhotosAreNotShots() {
        val shots = Shots.group(listOf(
            f(1, "FIB_20261205_101500.jpg"),
            f(2, "FIB_20261205_101500_phi_102233.jpg"),
            f(3, "FIB_20261205_101500_double_4x5_plastic_102301.jpg"),
            f(4, "PXL_20261205_101500123.jpg"),
            f(5, "PXL_20261205_101500123_1x1_103000.jpg")))
        assertEquals(listOf(1L), shots.map { it.shown })
    }

    @Test fun twoShotsInTheSameSecondStaySeparate() {
        val shots = Shots.group(listOf(f(1, "FIB_20261205_101500.jpg"), f(2, "FIB_20261205_101500 (1).jpg")))
        assertEquals(listOf(2L, 1L), shots.map { it.shown })
    }
}
