package com.vintagecam.android.filters.rendering

import android.content.Context
import com.vintagecam.android.filters.analysis.SceneProfile
import com.vintagecam.android.filters.color.ColorLut
import com.vintagecam.android.filters.presets.ImportedPreset

/** Bounded caches for dynamically generated LUTs; built-in assets are finite. */
internal class FilmLutStore(context: Context) {
    private val assets = context.applicationContext.assets
    private val cubes = mutableMapOf<String, ColorLut>()
    private val importedCubes = object : LinkedHashMap<ImportedPreset, ColorLut>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<ImportedPreset, ColorLut>?) = size > 8
    }
    @Synchronized fun importedCube(preset: ImportedPreset): ColorLut =
        importedCubes.getOrPut(preset) { preset.makeLut() }
    private val adaptiveCubes = object : LinkedHashMap<String, ColorLut>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ColorLut>?) = size > 24
    }
    @Synchronized fun adaptiveCube(id: String, scene: SceneProfile): ColorLut {
        val (d, b, w) = ColorLut.weights(scene.medianLuma, scene.meanWarmth)
        val key = "$id:$d:$b:$w"
        return adaptiveCubes.getOrPut(key) { cube(id).adapted(d, b, w, id == "originalVintage") }
    }
    @Synchronized fun cube(id: String): ColorLut = cubes.getOrPut(id) {
        ColorLut(assets.open("luts/$id.rgb16").use { it.readBytes() })
    }

}
