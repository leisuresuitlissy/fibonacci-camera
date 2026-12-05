package com.lissy.fibcam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhotoSelectionTest {
    @Test fun tapTicksAndTapAgainUnticks() {
        val s = PhotoSelection()
        assertTrue(s.toggle(7)); assertTrue(s.contains(7)); assertEquals(1, s.size)
        assertFalse(s.toggle(7)); assertFalse(s.contains(7)); assertTrue(s.isEmpty)
    }

    @Test fun barFollowsTheCount() {
        val s = PhotoSelection()
        assertEquals(PhotoSelection.Bar.HIDDEN, s.bar)
        s.toggle(1); assertEquals(PhotoSelection.Bar.SINGLE, s.bar)
        s.toggle(3); assertEquals(PhotoSelection.Bar.MULTIPLE, s.bar)
        s.toggle(1); assertEquals(PhotoSelection.Bar.SINGLE, s.bar)
        s.clear(); assertEquals(PhotoSelection.Bar.HIDDEN, s.bar)
    }

    @Test fun nonAdjacentTicksAreExactlyWhatsSelected() {
        val s = PhotoSelection()
        s.toggle(30); s.toggle(10)
        assertEquals(listOf(30L, 10L), s.ids())
    }

    @Test fun reloadKeepsTicksForPhotosStillThere() {
        val s = PhotoSelection()
        s.toggle(1); s.toggle(2); s.toggle(3)
        s.keepOnly(listOf(2, 3, 4))
        assertEquals(listOf(2L, 3L), s.ids())
    }

    @Test fun notDeletedListsSurvivorsOnly() {
        assertEquals(listOf(2L), PhotoSelection.notDeleted(listOf(1L, 2L), setOf(2L, 3L)))
        assertEquals(emptyList<Long>(), PhotoSelection.notDeleted(listOf(1L, 2L), setOf(3L)))
    }
}
