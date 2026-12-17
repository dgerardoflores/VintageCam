package com.vintagecam.android.filters.rendering

import android.content.Context
import android.graphics.Color
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.SingleColorLut
import com.vintagecam.android.filters.color.ColorLut
import com.vintagecam.android.filters.profiles.FilmStyle
import java.nio.ByteBuffer
import java.nio.ByteOrder

@UnstableApi
internal object VideoColorLut {
    fun create(context: Context, style: FilmStyle): SingleColorLut {
        val bytes = context.assets.open("luts/${style.id}.rgb16").use { it.readBytes() }
        val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val n = ColorLut.SIZE
        fun channel(r: Int, g: Int, b: Int, c: Int): Int =
            ((data.get((r+n*g+n*n*b)*3+c).toInt() and 65535) / 65535f * 255 + 0.5f).toInt()
        val cube = Array(n) { r -> Array(n) { g -> IntArray(n) { b ->
            Color.rgb(channel(r,g,b,0), channel(r,g,b,1), channel(r,g,b,2))
        } } }
        return SingleColorLut.createFromCube(cube)
    }

}
