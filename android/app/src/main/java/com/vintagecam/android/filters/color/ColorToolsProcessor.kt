package com.vintagecam.android.filters.color

import android.graphics.Color
import kotlin.math.*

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
