package com.vintagecam.android.filters.analysis

import androidx.core.graphics.scale

import android.graphics.Bitmap
import android.graphics.PointF
import android.media.FaceDetector
import kotlin.math.max
import kotlin.math.min

data class FaceRegion(val x: Float, val y: Float, val rx: Float, val ry: Float) {
    fun weight(px: Float, py: Float): Float {
        val d = ((px-x)/rx)*((px-x)/rx) + ((py-y)/ry)*((py-y)/ry)
        val t = ((1.35f-d)/0.55f).coerceIn(0f,1f)
        return t*t*(3-2*t)
    }
}

/** Conservative scene statistics from a small sRGB sample. No image leaves the device. */
data class SceneProfile(
    val scene: String = "General",
    val exposure: Float = 0f,
    val grainScale: Float = 1f,
    val medianLuma: Float = 0.5f,
    val meanWarmth: Float = 0f,
    val faces: List<FaceRegion> = emptyList()
) {
    val recommended: List<String> get() = when (scene) {
        "Luz baja" -> listOf("nightFlash", "originalVintage", "silverGrain")
        "Luz intensa" -> listOf("porcelain", "originalVintage", "golden35")
        "Verdes" -> listOf("golden35", "originalVintage", "silverGrain")
        else -> listOf("originalVintage", "golden35", "porcelain")
    }
}

object SceneAnalysis {
    private fun smooth(low: Float, high: Float, value: Float): Float {
        val t = ((value - low) / (high - low)).coerceIn(0f, 1f)
        return t*t*(3-2*t)
    }

    // The platform detector is optional. Unsupported devices keep the global analysis.
    fun faces(bitmap: Bitmap): List<FaceRegion> = try {
        val scale = min(1f, 320f / max(bitmap.width, bitmap.height))
        val width = max(2, (bitmap.width * scale).toInt() / 2 * 2)
        val height = max(2, (bitmap.height * scale).toInt())
        val resized = bitmap.scale(width, height, filter = true)
        val rgb = resized.copy(Bitmap.Config.RGB_565, false)
        if (resized !== bitmap) resized.recycle()
        if (rgb == null) emptyList() else try {
            val found = arrayOfNulls<FaceDetector.Face>(8)
            val count = FaceDetector(width, height, 8).findFaces(rgb, found)
            (0 until count).mapNotNull { i ->
                val face = found[i] ?: return@mapNotNull null
                if (face.confidence() < 0.5f) return@mapNotNull null
                val center = PointF()
                face.getMidPoint(center)
                val distance = face.eyesDistance()
                if (distance < 2) return@mapNotNull null
                FaceRegion(center.x/width, (center.y+distance*0.55f)/height,
                    distance*1.15f/width, distance*1.65f/height)
            }
        } finally { rgb.recycle() }
    } catch (_: RuntimeException) { emptyList() }

    fun cropFaces(scene: SceneProfile, width: Int, height: Int, ratio: Float?): SceneProfile {
        if (ratio == null || scene.faces.isEmpty()) return scene
        val cw = if (width.toFloat()/height > ratio) (height*ratio).toInt().coerceAtLeast(1) else width
        val ch = if (width.toFloat()/height > ratio) height else (width/ratio).toInt().coerceAtLeast(1)
        val left = (width-cw)/2f
        val top = (height-ch)/2f
        return scene.copy(faces = scene.faces.map {
            FaceRegion((it.x*width-left)/cw, (it.y*height-top)/ch, it.rx*width/cw, it.ry*height/ch)
        })
    }

    fun analyze(pixels: IntArray): SceneProfile {
        if (pixels.isEmpty()) return SceneProfile()
        val histogram = IntArray(256)
        var green = 0
        var warmth = 0.0
        for (p in pixels) {
            val r = (p ushr 16) and 255
            val g = (p ushr 8) and 255
            val b = p and 255
            histogram[((54*r + 183*g + 19*b) shr 8).coerceIn(0,255)]++
            if (g > max(r,b)*1.08f) green++
            warmth += (r-b)/255.0
        }
        var sum = 0
        val median = histogram.indices.first { sum += histogram[it]; sum * 2 >= pixels.size } / 255f
        val low = 1f - smooth(0.18f, 0.38f, median)
        val bright = smooth(0.62f, 0.85f, median)
        val foliage = smooth(0.08f, 0.35f, green.toFloat()/pixels.size)
        val scene = when {
            low > 0.65f -> "Luz baja"
            bright > 0.55f -> "Luz intensa"
            foliage > 0.55f -> "Verdes"
            else -> "General"
        }
        return SceneProfile(scene, 0.035f*low - 0.08f*bright, (1f - 0.75f*low).coerceIn(0.25f,1f), median, (warmth/pixels.size).toFloat())
    }
}
