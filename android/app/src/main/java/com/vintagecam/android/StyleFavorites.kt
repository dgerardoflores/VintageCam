package com.vintagecam.android

import android.content.Context
import com.vintagecam.android.filters.profiles.FilmCatalog
import com.vintagecam.android.filters.profiles.FilmStyle

/** Stable style IDs survive catalog reordering. */
class StyleFavorites(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("style-favorites", Context.MODE_PRIVATE)
    fun ids(): Set<String> = prefs.getStringSet("ids", setOf(FilmCatalog.original.id))!!.toSet()
    fun toggle(id: String): Set<String> {
        val current = ids()
        val next = if (id in current) current - id else current + id
        prefs.edit().putStringSet("ids", next).apply()
        return next
    }
    companion object {
        fun ordered(): List<FilmStyle> {
            val first = listOf("originalVintage", "polaroid600", "unfiltered")
            return first.mapNotNull { id -> FilmCatalog.styles.find { it.id == id } } +
                FilmCatalog.styles.filter { it.id !in first }
        }
    }
}
