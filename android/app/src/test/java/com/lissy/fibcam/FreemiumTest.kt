package com.lissy.fibcam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Free and Pro (Lissy, 18 Dec 2026): the carousel order and the feature assignments, exactly as specified. */
class FreemiumTest {
    @Test fun lookOrder() {
        assertEquals(listOf(ArtMode.OFF, ArtMode.HOLGA, ArtMode.GRAINY_FILM, ArtMode.TILT_SHIFT, ArtMode.DREAM_LENS, ArtMode.PINHOLE,
            ArtMode.CROSS_PROCESS, ArtMode.CYANOTYPE, ArtMode.KINO, ArtMode.INFRARED, ArtMode.EXPIRED, ArtMode.REDSCALE,
            ArtMode.INSTANT, ArtMode.SOLARISED, ArtMode.BLEACH_BYPASS), Catalog.looks.map { it.first })
        // order only: every Look keeps its name and its own artwork
        assertEquals(ArtMode.values().toSet(), Catalog.looks.map { it.first }.toSet())
        assertEquals("Tilt shift", Catalog.looks.first { it.first == ArtMode.TILT_SHIFT }.second)
        assertEquals(R.drawable.look_tilt_shift, Catalog.looks.first { it.first == ArtMode.TILT_SHIFT }.third)
        assertEquals(R.drawable.look_holga, Catalog.looks.first { it.first == ArtMode.HOLGA }.third)
    }

    @Test fun freeAndProLooks() {
        val free = setOf(ArtMode.OFF, ArtMode.HOLGA, ArtMode.GRAINY_FILM, ArtMode.DREAM_LENS, ArtMode.CYANOTYPE)
        for (m in ArtMode.values()) assertEquals(m.name, m !in free, Pro.isProLook(m))
        assertEquals(10, ArtMode.values().count { Pro.isProLook(it) })
    }

    @Test fun freeAndProGuides() {
        for (g in listOf(Guide.OFF, Guide.THIRDS, Guide.PHI_GRID, Guide.SPIRAL, Guide.DIAGONALS, Guide.CENTRE, Guide.MARKS)) assertFalse(g.name, Pro.isProGuide(g))
        assertTrue(Pro.isProGuide(Guide.TRIANGLES)); assertTrue(Pro.isProGuide(Guide.DYNAMIC))
    }

    @Test fun headings() {
        assertEquals("Unlock Tilt shift", Pro.heading(Pro.lookFeature(ArtMode.TILT_SHIFT)))
        assertEquals("Unlock Cross process", Pro.heading(Pro.lookFeature(ArtMode.CROSS_PROCESS)))
        assertEquals("Unlock Triangle", Pro.heading(Pro.guideFeature(Guide.TRIANGLES)))
        assertEquals("Unlock Double Exposure", Pro.heading(ProFeature.DoubleExposure))
        assertEquals("Unlock Crooked Light Pro", Pro.heading(ProFeature.All))
    }
}
