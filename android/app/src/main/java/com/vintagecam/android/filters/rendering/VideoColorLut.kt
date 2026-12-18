package com.vintagecam.android.filters.rendering

import android.content.Context
import android.graphics.Color
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.SingleColorLut
import com.vintagecam.android.EditRecipe
import com.vintagecam.android.filters.color.ColorLut
import com.vintagecam.android.filters.color.ColorToolsProcessor
import kotlin.math.pow
import kotlin.math.roundToInt

@UnstableApi
internal object VideoColorLut {
    /** Media3 SDR effects operate in linear RGB. The cube includes the selected strength and color controls. */
    fun create(context: Context, recipe: EditRecipe): SingleColorLut {
        val lut = when {
            recipe.preset != null -> recipe.preset.makeLut()
            recipe.style.hasLut -> ColorLut(context.assets.open("luts/${recipe.style.id}.rgb16").use { it.readBytes() })
            else -> null
        }
        val n = ColorLut.SIZE
        val strength = recipe.intensity.coerceIn(0f, 1f)
        val exposure = 2f.pow(recipe.exposure.coerceIn(-2f, 2f))
        val tools = ColorToolsProcessor(recipe.colorTools)
        val sample = FloatArray(3)
        val cube = Array(n) { r -> Array(n) { g -> IntArray(n) { b ->
            val input = floatArrayOf(r.toFloat()/(n-1), g.toFloat()/(n-1), b.toFloat()/(n-1))
            if (lut != null && strength > 0f) {
                lut.sample(input[0], input[1], input[2], sample)
                for (c in 0..2) input[c] += (sample[c]-input[c])*strength
            }
            for (c in 0..2) input[c] = (input[c]*exposure).coerceIn(0f, 1f)
            if (recipe.colorTools.active) tools.apply(input)
            fun quantize(c: Int) = (input[c].coerceIn(0f, 1f)*255).roundToInt()
            Color.rgb(quantize(0), quantize(1), quantize(2))
        } } }
        return SingleColorLut.createFromCube(cube)
    }
}
