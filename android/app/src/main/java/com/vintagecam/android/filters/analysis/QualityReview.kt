package com.vintagecam.android.filters.analysis

import androidx.core.graphics.scale

import android.graphics.Bitmap
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Technical checks on a small sample. Thresholds are conservative heuristics. */
object QualityReview {
    data class Metrics(val clipped: Float, val saturation: Float, val detail: Float)
    fun metrics(pixels: IntArray, width: Int): Metrics {
        if (pixels.isEmpty() || width <= 0 || pixels.size % width != 0) return Metrics(0f, 0f, 0f)
        var clipped = 0
        var saturation = 0f
        var detail = 0f
        var edges = 0
        val luma = FloatArray(pixels.size)
        for (i in pixels.indices) {
            val p = pixels[i]
            val r = ((p ushr 16) and 255)/255f
            val g = ((p ushr 8) and 255)/255f
            val b = (p and 255)/255f
            val hi = max(r, max(g,b)); val lo = min(r, min(g,b))
            if (hi >= 254f/255 || hi <= 1f/255) clipped++
            saturation += if (hi > 0) (hi-lo)/hi else 0f
            luma[i] = 0.2126f*r + 0.7152f*g + 0.0722f*b
        }
        for (i in pixels.indices) {
            if (i % width > 0) { detail += abs(luma[i]-luma[i-1]); edges++ }
            if (i >= width) { detail += abs(luma[i]-luma[i-width]); edges++ }
        }
        return Metrics(clipped.toFloat()/pixels.size, saturation/pixels.size, detail/max(1, edges))
    }
    private fun sample(bitmap: Bitmap): Metrics {
        val w = min(96, bitmap.width); val h = min(96, bitmap.height)
        val small = bitmap.scale(w, h, filter = true)
        val pixels = IntArray(w*h)
        small.getPixels(pixels, 0, w, 0, 0, w, h)
        if (small !== bitmap) small.recycle()
        return metrics(pixels, w)
    }
    fun problems(original: Bitmap, candidate: Bitmap): List<String> {
        val a = sample(original); val b = sample(candidate)
        return buildList {
            if (b.clipped-a.clipped > 0.04f) add("Recorte de color")
            if (b.saturation-a.saturation > 0.22f) add("Saturación elevada")
            if (a.detail > 0.012f && b.detail < a.detail*0.70f) add("Pérdida de detalle")
        }
    }
}
