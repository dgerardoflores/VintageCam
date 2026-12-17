package com.vintagecam.android

import android.graphics.Bitmap
import android.graphics.Color
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.*

data class HueBand(val hue: Float = 0f, val saturation: Float = 0f, val luminance: Float = 0f)
data class ColorTools(
    val shadows: Float = 0f, val midtones: Float = 0f, val highlights: Float = 0f,
    val bands: List<HueBand> = List(6) { HueBand() },
    val match: ColorMatch? = null
) {
    val active get() = this != ColorTools()
    fun json() = JSONObject().put("shadows", shadows.toDouble()).put("midtones", midtones.toDouble())
        .put("highlights", highlights.toDouble()).put("bands", JSONArray().also { a ->
            bands.forEach { a.put(JSONArray().put(it.hue.toDouble()).put(it.saturation.toDouble()).put(it.luminance.toDouble())) }
        }).put("match", match?.json())
    companion object {
        fun fromJson(j: JSONObject): ColorTools {
            val bands = j.optJSONArray("bands")
            return ColorTools(j.optDouble("shadows", 0.0).toFloat().coerceIn(-1f, 1f),
                j.optDouble("midtones", 0.0).toFloat().coerceIn(-1f, 1f),
                j.optDouble("highlights", 0.0).toFloat().coerceIn(-1f, 1f),
                List(6) { i -> bands?.optJSONArray(i)?.let {
                    HueBand(it.optDouble(0).toFloat().coerceIn(-1f, 1f), it.optDouble(1).toFloat().coerceIn(-1f, 1f),
                        it.optDouble(2).toFloat().coerceIn(-1f, 1f))
                } ?: HueBand() }, j.optJSONObject("match")?.let(ColorMatch::fromJson))
        }
    }
}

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

/** Applies editable tonal and six-sector HSL controls to linear RGB. One instance per render. */
class ColorToolsProcessor(private val tools: ColorTools) {
    private val hsv = FloatArray(3)
    private val hasBands = tools.bands.any { it != HueBand() }
    fun apply(rgb: FloatArray) {
        tools.match?.let { m -> for (c in 0..2) rgb[c] = (rgb[c]*m.gain[c]+m.offset[c]).coerceIn(0f, 1f) }
        if (hasBands) {
            Color.RGBToHSV(Srgb.encode(rgb[0]), Srgb.encode(rgb[1]), Srgb.encode(rgb[2]), hsv)
            val position = hsv[0]/60f
            var h = 0f; var s = 0f; var l = 0f; var weight = 0f
            for (i in 0..5) {
                val d = abs(position-i).let { min(it, 6f-it) }
                val w = max(0f, 1f-d)
                val band = tools.bands[i]
                h += w*band.hue; s += w*band.saturation; l += w*band.luminance; weight += w
            }
            if (weight > 0) {
                hsv[0] = ((hsv[0]+h/weight*30f)%360f+360f)%360f
                hsv[1] = (hsv[1]*(1f+s/weight)).coerceIn(0f, 1f)
                hsv[2] = (hsv[2]+l/weight*0.2f*hsv[1]).coerceIn(0f, 1f)
                val p = Color.HSVToColor(hsv)
                rgb[0] = Srgb.decode[Color.red(p)]; rgb[1] = Srgb.decode[Color.green(p)]; rgb[2] = Srgb.decode[Color.blue(p)]
            }
        }
        if (tools.shadows != 0f || tools.midtones != 0f || tools.highlights != 0f) {
            val y = (0.2126f*rgb[0]+0.7152f*rgb[1]+0.0722f*rgb[2]).coerceIn(0f, 1f)
            val shift = 0.16f*(tools.shadows*(1-y).pow(3) + tools.midtones*4*y*(1-y) + tools.highlights*y.pow(3))
            for (c in 0..2) rgb[c] = (rgb[c]+shift).coerceIn(0f, 1f)
        }
    }
}
