package com.vintagecam.android

import com.vintagecam.android.filters.analysis.QualityReview
import com.vintagecam.android.filters.color.ColorLut

import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.*
import org.junit.Test

class AdaptiveCubeTest {
    private fun identity(): ColorLut {
        val bytes = ByteBuffer.allocate(33*33*33*6).order(ByteOrder.LITTLE_ENDIAN)
        for (b in 0..32) for (g in 0..32) for (r in 0..32)
            for (v in intArrayOf(r,g,b)) bytes.putShort((v*65535/32).toShort())
        return ColorLut(bytes.array())
    }
    @Test fun weightsAreBoundedAndNeutralAtMiddle() {
        assertEquals(Triple(0,0,0), ColorLut.weights(0.5f, 0f))
        assertEquals(Triple(8,0,8), ColorLut.weights(0.1f, 0.4f))
        assertEquals(Triple(0,8,0), ColorLut.weights(0.95f, 0f))
    }
    @Test fun adaptationIsDeterministicAndInGamut() {
        val lut = identity().adapted(8,0,8, true)
        val out = FloatArray(3)
        lut.sample(0.2f, 0.5f, 0.8f, out)
        assertTrue(out.all { it in 0f..1f })
        val patch = FloatArray(3)
        lut.sample(0.25f, 0.5f, 0.75f, patch)
        assertArrayEquals(floatArrayOf(0.25598918f, 0.49885925f, 0.74172932f), patch, 0.00005f)
        val again = FloatArray(3)
        lut.sample(0.2f, 0.5f, 0.8f, again)
        assertArrayEquals(out, again, 0f)
    }
    @Test fun qualityDetectsNewClipping() {
        val m = QualityReview.metrics(intArrayOf(0xff000000.toInt(), 0xffffffff.toInt()), 2)
        assertEquals(1f, m.clipped, 0.001f)
    }
}
