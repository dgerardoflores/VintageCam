package com.vintagecam.android

import androidx.core.graphics.scale
import androidx.core.graphics.createBitmap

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
    private val importedCubes = object : LinkedHashMap<ImportedPreset, ColorLut>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<ImportedPreset, ColorLut>?) = size > 8
    }
    @Synchronized private fun importedCube(preset: ImportedPreset): ColorLut =
        importedCubes.getOrPut(preset) { preset.makeLut() }
    private val adaptiveCubes = object : LinkedHashMap<String, ColorLut>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ColorLut>?) = size > 24
    }
    @Synchronized private fun adaptiveCube(id: String, scene: SceneProfile): ColorLut {
        val (d, b, w) = ColorLut.weights(scene.medianLuma, scene.meanWarmth)
        val key = "$id:$d:$b:$w"
        return adaptiveCubes.getOrPut(key) { cube(id).adapted(d, b, w, id == "originalVintage") }
    }
    // Fixed, tileable texture sampled in normalized image coordinates for preview/export consistency.
    private val grainTile = FloatArray(512*512).also { tile ->
        var state = 0xA91F642D19B3L
        fun random(): Double {
            state = 2862933555777941757L * state + 3037000493L
            return ((state ushr 33) and 0xFFFFFF).toDouble() / 0xFFFFFF
        }
        for (i in tile.indices) {
            val byte = (127.5 + (random()+random()+random()-1.5)*66).toInt().coerceIn(0,255)
            tile[i] = (byte - 127.5f)/66f
        }
    }
    private fun texture(x: Float, y: Float): Float {
        val ix = kotlin.math.floor(x).toInt()
        val iy = kotlin.math.floor(y).toInt()
        val fx = x-ix; val fy = y-iy
        fun at(dx: Int, dy: Int) = grainTile[((iy+dy) and 511)*512 + ((ix+dx) and 511)]
        return (at(0,0)*(1-fx)+at(1,0)*fx)*(1-fy) + (at(0,1)*(1-fx)+at(1,1)*fx)*fy
    }
    private val grainWeight = FloatArray(256) { i -> (0.25 + 0.75 * sin(Math.PI * i / 255)).toFloat() }

    @Synchronized private fun cube(id: String): ColorLut = cubes.getOrPut(id) {
        ColorLut(assets.open("luts/$id.rgb16").use { it.readBytes() })
    }

    fun render(input: Bitmap, style: FilmStyle, intensity: Float, grain: Float, exposure: Float = 0f,
               preset: ImportedPreset? = null, scene: SceneProfile? = null, tools: ColorTools = ColorTools(), checkCancelled: () -> Unit = {}): Bitmap {
        if (((!style.hasLut && preset == null) || intensity <= 0f) && exposure == 0f && !tools.active) return input
        val lut = if (intensity <= 0f) null else if (preset != null) importedCube(preset) else if (style.hasLut && scene != null && style.id in setOf(
            "polaroid600", "golden35", "nightFlash", "nightCity", "chrome80", "cinemaTeal"
        )) adaptiveCube(style.id, scene) else if (style.hasLut) cube(style.id) else null
        val adapt = lut != null && preset == null && scene != null && style.id != "originalVintage"
        val protectSkin = adapt && scene!!.faces.isNotEmpty() && style.id != "silverGrain" && style.id != "silverMono" && style.id != "noir"
        val exposureScale = 2f.pow((exposure + if (adapt) scene!!.exposure else 0f).coerceIn(-2f, 2f))
        val gpuColor = if (lut != null) GpuColorCube.apply(input, lut) else null
        val width = input.width
        val height = input.height
        val glow = if (lut != null && preset == null && style.halo > 0) highlights(input, style.threshold, style.haloRadius) else null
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
                            val scale = 3200f / max(width, height)
                            val nx = (x+0.5f)*scale
                            val ny = (start+y+0.5f)*scale
                            val textureValue = 0.78f*texture(nx, ny) + 0.22f*texture(nx/2.1f+137, ny/2.1f+84)
                            (textureValue * 2f * grainAmount * 255f * grainWeight[luma] * strength * 0.45f).roundToInt()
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

    private fun highlights(input: Bitmap, threshold: Float, haloRadius: Float): Glow {
        val scale = min(1f, 320f / max(input.width, input.height))
        val w = max(1, (input.width * scale).toInt())
        val h = max(1, (input.height * scale).toInt())
        val small = input.scale(w, h, true)
        val pixels = IntArray(w*h)
        small.getPixels(pixels, 0, w, 0, 0, w, h)
        val data = FloatArray(w*h) { i ->
            val p = pixels[i]
            val luma = 0.2126f*Srgb.decode[Color.red(p)] + 0.7152f*Srgb.decode[Color.green(p)] +
                0.0722f*Srgb.decode[Color.blue(p)]
            max(0f, luma-threshold) * ramp(luma, threshold-0.04f, threshold+0.04f)
        }
        val radius = max(1, (min(w,h) * haloRadius).toInt())
        fun blur(input: FloatArray, rad: Int): FloatArray {
            val temp = FloatArray(w*h)
            val output = FloatArray(w*h)
            val diameter = 2*rad+1
            for (y in 0 until h) {
                var sum = 0f
                for (dx in -rad..rad) sum += input[y*w+dx.coerceIn(0,w-1)]
                for (x in 0 until w) {
                    temp[y*w+x] = sum / diameter
                    sum += input[y*w+(x+rad+1).coerceIn(0,w-1)] - input[y*w+(x-rad).coerceIn(0,w-1)]
                }
            }
            for (x in 0 until w) {
                var sum = 0f
                for (dy in -rad..rad) sum += temp[dy.coerceIn(0,h-1)*w+x]
                for (y in 0 until h) {
                    output[y*w+x] = sum / diameter
                    sum += temp[(y+rad+1).coerceIn(0,h-1)*w+x] - temp[(y-rad).coerceIn(0,h-1)*w+x]
                }
            }
            return output
        }
        // Two box passes approximate Gaussian scattering at each scale.
        val narrow = blur(blur(data, max(1, (radius*0.55f).toInt())), max(1, (radius*0.55f).toInt()))
        val wide = blur(blur(data, max(1, (radius*1.8f).toInt())), max(1, (radius*1.8f).toInt()))
        for (i in data.indices) data[i] = 0.75f*narrow[i] + 0.25f*wide[i]
        return Glow(w, h, data)
    }
}
