package com.vintagecam.android

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.pow
import kotlin.math.roundToInt

/** CPU reference renderer. Preview and full-size export use the same color pipeline. */
class FilmRenderer(context: Context) {
    private val assets = context.applicationContext.assets
    private val cubes = mutableMapOf<String, ColorLut>()
    @Synchronized private fun importedCube(preset: ImportedPreset): ColorLut = cubes.getOrPut("import:" + preset.id) { preset.makeLut() }
    private val grainWeight = FloatArray(256) { i -> (0.25 + 0.75 * sin(Math.PI * i / 255)).toFloat() }

    @Synchronized private fun cube(id: String): ColorLut = cubes.getOrPut(id) {
        ColorLut(assets.open("luts/$id.rgb16").use { it.readBytes() })
    }

    fun render(input: Bitmap, style: FilmStyle, intensity: Float, grain: Float, exposure: Float = 0f,
               preset: ImportedPreset? = null, checkCancelled: () -> Unit = {}): Bitmap {
        if (((!style.hasLut && preset == null) || intensity <= 0f) && exposure == 0f) return input
        val lut = if (intensity <= 0f) null else if (preset != null) importedCube(preset) else if (style.hasLut) cube(style.id) else null
        val exposureScale = 2f.pow(exposure.coerceIn(-2f, 2f))
        val width = input.width
        val height = input.height
        val glow = if (lut != null && preset == null && style.halo > 0) highlights(input, style.threshold) else null
        val output = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val rows = IntArray(width * min(32, height))
        val color = FloatArray(3)
        val strength = intensity.coerceIn(0f, 1f)
        val grainAmount = (if (lut != null) preset?.let { it.grain / 100f * 0.065f } ?: style.grain else 0f) * grain.coerceIn(0f, 2f)
        for (start in 0 until height step 32) {
            checkCancelled()
            val count = min(32, height - start)
            input.getPixels(rows, 0, width, 0, start, width, count)
            for (y in 0 until count) {
                val glowY = if (glow != null) (start + y).toFloat() / height * glow.height else 0f
                for (x in 0 until width) {
                    val index = y * width + x
                    val p = rows[index]
                    val r = Srgb.decode[Color.red(p)]
                    val g = Srgb.decode[Color.green(p)]
                    val b = Srgb.decode[Color.blue(p)]
                    if (lut != null) lut.sample(r, g, b, color) else { color[0] = r; color[1] = g; color[2] = b }
                    if (glow != null) {
                        val h = glow.sample(x.toFloat() / width * glow.width, glowY) * style.halo
                        color[0] += (1 - color[0]) * h * 0.20f
                        color[1] += (1 - color[1]) * h * 0.055f
                        color[2] += (1 - color[2]) * h * 0.018f
                    }
                    val rr = Srgb.encode((r + (color[0] - r) * strength) * exposureScale)
                    val gg = Srgb.encode((g + (color[1] - g) * strength) * exposureScale)
                    val bb = Srgb.encode((b + (color[2] - b) * strength) * exposureScale)
                    val luma = ((rr * 54 + gg * 183 + bb * 19) shr 8).coerceIn(0, 255)
                    val noise = if (grainAmount > 0) {
                        var hash = x * 374761393 + (start + y) * 668265263
                        hash = (hash xor (hash ushr 13)) * 1274126177
                        hash = hash xor (hash ushr 16)
                        (((hash ushr 24) / 255f - 0.5f) * 2f * grainAmount * 255f *
                            grainWeight[luma] * strength * 0.45f).roundToInt()
                    } else 0
                    rows[index] = Color.argb(Color.alpha(p), (rr + noise).coerceIn(0, 255),
                        (gg + noise).coerceIn(0, 255), (bb + noise).coerceIn(0, 255))
                }
            }
            output.setPixels(rows, 0, width, 0, start, width, count)
        }
        return output
    }

    private class Glow(val width: Int, val height: Int, val data: FloatArray) {
        fun sample(x: Float, y: Float): Float {
            val xx = x.coerceIn(0f, (width-1).toFloat())
            val yy = y.coerceIn(0f, (height-1).toFloat())
            val x0 = xx.toInt(); val y0 = yy.toInt()
            val x1 = min(x0+1, width-1); val y1 = min(y0+1, height-1)
            val fx = xx-x0; val fy = yy-y0
            return (data[y0*width+x0]*(1-fx)+data[y0*width+x1]*fx)*(1-fy) +
                (data[y1*width+x0]*(1-fx)+data[y1*width+x1]*fx)*fy
        }
    }

    private fun highlights(input: Bitmap, threshold: Float): Glow {
        val scale = min(1f, 320f / max(input.width, input.height))
        val w = max(1, (input.width * scale).toInt())
        val h = max(1, (input.height * scale).toInt())
        val small = Bitmap.createScaledBitmap(input, w, h, true)
        val pixels = IntArray(w*h)
        small.getPixels(pixels, 0, w, 0, 0, w, h)
        val data = FloatArray(w*h) { i ->
            val p = pixels[i]
            max(0f, 0.229f*Srgb.decode[Color.red(p)] + 0.692f*Srgb.decode[Color.green(p)] +
                0.079f*Srgb.decode[Color.blue(p)] - threshold)
        }
        val radius = max(1, (min(w,h) * 0.006f).toInt())
        val temp = FloatArray(w*h)
        repeat(2) {
            for (y in 0 until h) for (x in 0 until w) {
                var sum = 0f
                for (dx in -radius..radius) sum += data[y*w+(x+dx).coerceIn(0,w-1)]
                temp[y*w+x] = sum / (2*radius+1)
            }
            for (y in 0 until h) for (x in 0 until w) {
                var sum = 0f
                for (dy in -radius..radius) sum += temp[(y+dy).coerceIn(0,h-1)*w+x]
                data[y*w+x] = sum / (2*radius+1)
            }
        }
        return Glow(w, h, data)
    }
}
