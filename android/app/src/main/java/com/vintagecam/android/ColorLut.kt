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

    internal fun textureFloats(): java.nio.FloatBuffer {
        val buffer = ByteBuffer.allocateDirect(values.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        for (value in values) buffer.put((value.toInt() and 0xffff) / 65535f)
        buffer.flip()
        return buffer
    }

    /** Same bounded linear-sRGB output transform as AdaptiveCube on iOS. */
    fun adapted(d: Int, bright: Int, warm: Int, original: Boolean): ColorLut {
        if (d + bright + warm == 0) return this
        val strength = if (original) 0.25 else 0.65
        val sat = 1 + strength * (-0.08*d/8 - 0.05*warm/8 + 0.025*bright/8)
        val shiftAmount = strength * (0.006*bright/8 - 0.004*warm/8)
        val bytes = ByteBuffer.allocate(values.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (i in values.indices step 3) {
            fun channel(n: Int) = (values[i+n].toInt() and 0xffff) / 65535.0
            val r = channel(0); val g = channel(1); val b = channel(2)
            val y = (0.2126*r + 0.7152*g + 0.0722*b).coerceIn(0.0, 1.0)
            val shift = shiftAmount * 4*y*(1-y)
            val rr = y + (r-y)*sat + shift
            val gg = y + (g-y)*sat
            val bb = y + (b-y)*sat - shift
            var k = 1.0
            for (v in doubleArrayOf(rr, gg, bb)) {
                if (v > 1) k = minOf(k, (1-y)/maxOf(0.00001, v-y))
                if (v < 0) k = minOf(k, y/maxOf(0.00001, y-v))
            }
            for (v in doubleArrayOf(rr, gg, bb)) {
                val q = ((y+(v-y)*k).coerceIn(0.0, 1.0)*65535 + 0.5).toInt()
                bytes.putShort(q.toShort())
            }
        }
        return ColorLut(bytes.array())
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

    companion object {
        const val SIZE = 33
        fun weights(luma: Float, warmth: Float): Triple<Int, Int, Int> {
            fun smooth(a: Double, b: Double, x: Double): Double {
                val t = ((x-a)/(b-a)).coerceIn(0.0, 1.0)
                return t*t*(3-2*t)
            }
            return Triple(
                (((1-smooth(0.18, 0.38, luma.toDouble()))*8)+0.5).toInt(),
                (smooth(0.62, 0.85, luma.toDouble())*8+0.5).toInt(),
                (smooth(0.12, 0.28, warmth.toDouble())*8+0.5).toInt())
        }
    }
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
