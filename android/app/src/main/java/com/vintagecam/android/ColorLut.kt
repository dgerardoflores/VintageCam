package com.vintagecam.android

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.pow

/** Linear sRGB, red-fastest RGB16 cube. Matches the exported iOS cube layout. */
class ColorLut(bytes: ByteArray) {
    private val values = ShortArray(SIZE * SIZE * SIZE * 3)
    init {
        require(bytes.size == values.size * 2) { "Invalid LUT size" }
        ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(values)
    }

    fun sample(r: Float, g: Float, b: Float, out: FloatArray) {
        val x = r.coerceIn(0f, 1f) * (SIZE - 1)
        val y = g.coerceIn(0f, 1f) * (SIZE - 1)
        val z = b.coerceIn(0f, 1f) * (SIZE - 1)
        val xi = x.toInt().coerceAtMost(SIZE - 2)
        val yi = y.toInt().coerceAtMost(SIZE - 2)
        val zi = z.toInt().coerceAtMost(SIZE - 2)
        val fx = x - xi
        val fy = y - yi
        val fz = z - zi
        val base = (xi + SIZE * yi + SIZE * SIZE * zi) * 3
        for (channel in 0..2) {
            fun v(offset: Int) = (values[base + offset + channel].toInt() and 0xffff) / 65535f
            val a = v(0) * (1-fx) + v(3) * fx
            val c = v(SIZE*3) * (1-fx) + v(SIZE*3+3) * fx
            val d = v(SIZE*SIZE*3) * (1-fx) + v(SIZE*SIZE*3+3) * fx
            val e = v((SIZE*SIZE+SIZE)*3) * (1-fx) + v((SIZE*SIZE+SIZE)*3+3) * fx
            out[channel] = (a*(1-fy) + c*fy)*(1-fz) + (d*(1-fy) + e*fy)*fz
        }
    }

    companion object { const val SIZE = 33 }
}

object Srgb {
    val decode = FloatArray(256) {
        val x = it / 255f
        if (x <= 0.04045f) x / 12.92f else ((x + 0.055f) / 1.055f).pow(2.4f)
    }
    private val encoded = IntArray(16385) {
        val x = it / 16384f
        val v = if (x <= 0.0031308f) x * 12.92f else 1.055f * x.pow(1f/2.4f) - 0.055f
        (v * 255 + 0.5f).toInt().coerceIn(0, 255)
    }
    fun encode(x: Float): Int = encoded[(x.coerceIn(0f, 1f) * 16384 + 0.5f).toInt()]
}
