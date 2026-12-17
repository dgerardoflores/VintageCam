package com.vintagecam.android.filters.color

import android.graphics.Bitmap
import android.graphics.Color
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.sqrt

data class ColorMatch(val gain: List<Float>, val offset: List<Float>) {
    fun json() = JSONObject().put("gain", JSONArray(gain)).put("offset", JSONArray(offset))
    companion object {
        fun fromJson(j: JSONObject): ColorMatch? = try {
            fun values(key: String, low: Float, high: Float) = List(3) {
                j.getJSONArray(key).getDouble(it).toFloat().also { v -> require(v.isFinite()) }.coerceIn(low, high)
            }
            ColorMatch(values("gain", 0.7f, 1.4f), values("offset", -0.12f, 0.12f))
        } catch (_: Exception) { null }

        /** Bounded per-channel moments in linear sRGB. Reference pixels never leave the device. */
        fun estimate(source: Bitmap, reference: Bitmap): ColorMatch {
            fun moments(bitmap: Bitmap): Pair<FloatArray, FloatArray> {
                val small = Bitmap.createScaledBitmap(bitmap, 64, 64, true)
                val pixels = IntArray(4096)
                small.getPixels(pixels, 0, 64, 0, 0, 64, 64)
                if (small !== bitmap) small.recycle()
                val sum = FloatArray(3); val squares = FloatArray(3)
                for (p in pixels) {
                    val v = intArrayOf(Color.red(p), Color.green(p), Color.blue(p))
                    for (c in 0..2) { val x = Srgb.decode[v[c]]; sum[c] += x; squares[c] += x*x }
                }
                val mean = FloatArray(3) { sum[it]/pixels.size }
                return mean to FloatArray(3) { sqrt(max(0f, squares[it]/pixels.size - mean[it]*mean[it])) }
            }
            val (a, sdA) = moments(source); val (b, sdB) = moments(reference)
            val gain = List(3) { if (sdA[it] < 0.015f) 1f else (sdB[it]/sdA[it]).coerceIn(0.7f, 1.4f) }
            return ColorMatch(gain, List(3) { (b[it]-a[it]*gain[it]).coerceIn(-0.12f, 0.12f) })
        }
    }
}
