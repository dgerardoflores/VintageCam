package com.vintagecam.android

import com.vintagecam.android.filters.color.ColorLut
import com.vintagecam.android.filters.color.Srgb
import com.vintagecam.android.filters.profiles.FilmCatalog

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

class ColorLutTest {
    @Test fun identityCubeInterpolatesInRedFastestOrder() {
        val n = ColorLut.SIZE
        val bytes = ByteBuffer.allocate(n*n*n*6).order(ByteOrder.LITTLE_ENDIAN)
        for (b in 0 until n) for (g in 0 until n) for (r in 0 until n)
            for (v in listOf(r, g, b)) bytes.putShort((v * 65535 / (n-1)).toShort())
        val result = FloatArray(3)
        ColorLut(bytes.array()).sample(0.23f, 0.68f, 1f, result)
        assertArrayEquals(floatArrayOf(0.23f, 0.68f, 1f), result, 0.0001f)
    }

    @Test fun everyStyleHasAnAsset() {
        val dir = File("src/main/assets/luts")
        for (style in FilmCatalog.styles.filter { it.hasLut }) {
            val file = File(dir, "${style.id}.rgb16")
            assertTrue("Missing ${style.id}", file.isFile)
            assertEquals(33L*33*33*6, file.length())
        }
    }

    @Test fun srgbRoundTrip() {
        for (i in 0..255) assertEquals(i, Srgb.encode(Srgb.decode[i]))
    }
}
