package com.vintagecam.android.filters.color

import kotlin.math.pow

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
