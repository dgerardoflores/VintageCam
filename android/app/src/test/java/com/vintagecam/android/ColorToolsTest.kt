package com.vintagecam.android

import com.vintagecam.android.filters.color.ColorMatch
import com.vintagecam.android.filters.color.ColorTools
import com.vintagecam.android.filters.color.ColorToolsProcessor

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ColorToolsTest {
    @Test fun neutralControlsPreserveLinearColor() {
        val rgb = floatArrayOf(0.2f, 0.4f, 0.7f)
        ColorToolsProcessor(ColorTools()).apply(rgb)
        assertArrayEquals(floatArrayOf(0.2f, 0.4f, 0.7f), rgb, 0.00001f)
    }

    @Test fun referenceAndCurveRemainBounded() {
        val rgb = floatArrayOf(0.1f, 0.3f, 0.8f)
        val controls = ColorTools(shadows = 1f, highlights = -1f,
            match = ColorMatch(listOf(1.4f, 1f, 0.7f), listOf(0.12f, 0f, -0.12f)))
        ColorToolsProcessor(controls).apply(rgb)
        assertTrue(rgb.all { it in 0f..1f })
        assertTrue(rgb[0] > 0.1f)
    }
}
