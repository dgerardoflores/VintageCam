package com.vintagecam.android.filters.rendering

import android.graphics.Bitmap
import android.graphics.Color
import androidx.core.graphics.scale
import com.vintagecam.android.filters.color.Srgb
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.roundToInt

/** Deterministic film texture and multiscale highlight scattering. */
internal object FilmOptics {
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

    fun grain(x: Int, y: Int, width: Int, height: Int, luma: Int, amount: Float, strength: Float): Int {
        val scale = 3200f / max(width, height)
        val nx = (x+0.5f)*scale
        val ny = (y+0.5f)*scale
        val textureValue = 0.78f*texture(nx, ny) + 0.22f*texture(nx/2.1f+137, ny/2.1f+84)
        return (textureValue * 2f * amount * 255f * grainWeight[luma] * strength * 0.45f).roundToInt()
    }

    private fun ramp(x: Float, lo: Float, hi: Float): Float {
        val t = ((x-lo)/(hi-lo)).coerceIn(0f,1f)
        return t*t*(3f-2f*t)
    }

    class Glow(val width: Int, val height: Int, val data: FloatArray) {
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

    fun highlights(input: Bitmap, threshold: Float, haloRadius: Float): Glow {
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
