package com.vintagecam.android.filters.rendering

import com.vintagecam.android.filters.analysis.SceneProfile
import com.vintagecam.android.filters.color.ColorLut
import com.vintagecam.android.filters.color.ColorTools
import com.vintagecam.android.filters.color.ColorToolsProcessor
import com.vintagecam.android.filters.color.Srgb
import com.vintagecam.android.filters.presets.ImportedPreset
import com.vintagecam.android.filters.profiles.FilmStyle

import androidx.core.graphics.createBitmap

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** CPU reference renderer. Preview and full-size export use the same color pipeline. */
class FilmRenderer(context: Context) {
    private val luts = FilmLutStore(context)

    fun render(input: Bitmap, style: FilmStyle, intensity: Float, grain: Float, exposure: Float = 0f,
               preset: ImportedPreset? = null, scene: SceneProfile? = null, tools: ColorTools = ColorTools(), checkCancelled: () -> Unit = {}): Bitmap {
        if (((!style.hasLut && preset == null) || intensity <= 0f) && exposure == 0f && !tools.active) return input
        val lut = if (intensity <= 0f) null else if (preset != null) luts.importedCube(preset) else if (style.hasLut && scene != null && style.id in setOf(
            "polaroid600", "golden35", "nightFlash", "nightCity", "chrome80", "cinemaTeal"
        )) luts.adaptiveCube(style.id, scene) else if (style.hasLut) luts.cube(style.id) else null
        val adapt = lut != null && preset == null && scene != null && style.id != "originalVintage"
        val protectSkin = adapt && scene!!.faces.isNotEmpty() && style.id != "silverGrain" && style.id != "silverMono" && style.id != "noir"
        val exposureScale = 2f.pow((exposure + if (adapt) scene!!.exposure else 0f).coerceIn(-2f, 2f))
        val gpuColor = if (lut != null) GpuColorCube.apply(input, lut) else null
        val width = input.width
        val height = input.height
        val glow = if (lut != null && preset == null && style.halo > 0) FilmOptics.highlights(input, style.threshold, style.haloRadius) else null
        val output = createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val rows = IntArray(width * min(32, height))
        val mappedRows = if (gpuColor != null) IntArray(width * min(32, height)) else null
        val color = FloatArray(3)
        val toolProcessor = if (tools.active) ColorToolsProcessor(tools) else null
        val strength = intensity.coerceIn(0f, 1f)
        val grainAmount = (if (lut != null) preset?.let { it.grain / 100f * 0.065f } ?: style.grain else 0f) * grain.coerceIn(0f, 2f) * (if (adapt) scene!!.grainScale else 1f)
        try {
            for (start in 0 until height step 32) {
                checkCancelled()
                val count = min(32, height - start)
                input.getPixels(rows, 0, width, 0, start, width, count)
                if (gpuColor != null && mappedRows != null) gpuColor.getPixels(mappedRows, 0, width, 0, start, width, count)
                for (y in 0 until count) {
                    val glowY = if (glow != null) (start + y).toFloat() / height * glow.height else 0f
                    for (x in 0 until width) {
                        val index = y * width + x
                        val p = rows[index]
                        val r = Srgb.decode[Color.red(p)]
                        val g = Srgb.decode[Color.green(p)]
                        val b = Srgb.decode[Color.blue(p)]
                        if (mappedRows != null) {
                            val mapped = mappedRows[index]
                            color[0] = Srgb.decode[Color.red(mapped)]
                            color[1] = Srgb.decode[Color.green(mapped)]
                            color[2] = Srgb.decode[Color.blue(mapped)]
                        } else if (lut != null) lut.sample(r, g, b, color) else {
                            color[0] = r; color[1] = g; color[2] = b
                        }
                        if (glow != null) {
                            val h = glow.sample(x.toFloat() / width * glow.width, glowY) * style.halo
                            color[0] += (1 - color[0]) * h * 0.20f
                            color[1] += (1 - color[1]) * h * 0.055f
                            color[2] += (1 - color[2]) * h * 0.018f
                        }
                        if (protectSkin) {
                            val red = Color.red(p) / 255f
                            val green = Color.green(p) / 255f
                            val blue = Color.blue(p) / 255f
                            val skin = ramp(red-blue, 0.035f, 0.20f) * ramp(red-green, 0.01f, 0.12f) *
                                (1f-ramp(red, 0.90f, 1f))
                            val px = (x + 0.5f)/width
                            val py = (start + y + 0.5f)/height
                            var faceWeight = 0f
                            for (face in scene!!.faces) faceWeight = max(faceWeight, face.weight(px, py))
                            val keep = 0.10f * skin * faceWeight
                            color[0] += (r-color[0])*keep
                            color[1] += (g-color[1])*keep
                            color[2] += (b-color[2])*keep
                        }
                        if (toolProcessor != null) {
                            color[0] = (r + (color[0]-r)*strength)*exposureScale
                            color[1] = (g + (color[1]-g)*strength)*exposureScale
                            color[2] = (b + (color[2]-b)*strength)*exposureScale
                            toolProcessor.apply(color)
                        }
                        val rr = Srgb.encode(if (toolProcessor != null) color[0] else (r + (color[0] - r) * strength) * exposureScale)
                        val gg = Srgb.encode(if (toolProcessor != null) color[1] else (g + (color[1] - g) * strength) * exposureScale)
                        val bb = Srgb.encode(if (toolProcessor != null) color[2] else (b + (color[2] - b) * strength) * exposureScale)
                        val luma = ((rr * 54 + gg * 183 + bb * 19) shr 8).coerceIn(0, 255)
                        val noise = if (grainAmount > 0) {
                            FilmOptics.grain(x, start+y, width, height, luma, grainAmount, strength)
                        } else 0
                        rows[index] = Color.argb(Color.alpha(p), (rr + noise).coerceIn(0, 255),
                            (gg + noise).coerceIn(0, 255), (bb + noise).coerceIn(0, 255))
                    }
                }
                output.setPixels(rows, 0, width, 0, start, width, count)
            }
        } catch (error: Throwable) {
            output.recycle()
            throw error
        } finally {
            gpuColor?.recycle()
        }
        return output
    }

    private fun ramp(x: Float, lo: Float, hi: Float): Float {
        val t = ((x-lo)/(hi-lo)).coerceIn(0f,1f)
        return t*t*(3f-2f*t)
    }


}
