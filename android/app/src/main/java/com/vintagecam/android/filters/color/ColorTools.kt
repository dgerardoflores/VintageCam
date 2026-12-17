package com.vintagecam.android.filters.color

import org.json.JSONArray
import org.json.JSONObject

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
