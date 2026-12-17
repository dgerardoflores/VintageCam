package com.vintagecam.android.filters.profiles

data class FilmStyle(val id: String, val name: String, val grain: Float, val halo: Float, val threshold: Float) {
    val hasLut get() = id != "unfiltered"
    val haloRadius: Float get() = when (id) {
        "golden35", "goldenHour" -> 0.007f
        "nightFlash", "compactFlash" -> 0.005f
        "nightCity", "tokyoNight" -> 0.009f
        "polaroid600", "instantSoft" -> 0.008f
        "chrome80" -> 0.004f
        else -> 0.006f
    }
}

object FilmCatalog {
    val styles = listOf(
        FilmStyle("originalVintage", "Vintage original", 0.012f, 0f, 0.72f),
        FilmStyle("polaroid600", "Polaroid 600", 0.035f, 0.19f, 0.73f),
        FilmStyle("unfiltered", "Sin filtro", 0f, 0f, 0.72f),
        FilmStyle("softPortrait", "Retrato suave", 0.03f, 0.07f, 0.79f),
        FilmStyle("goldenHour", "Luz dorada", 0.028f, 0.24f, 0.74f),
        FilmStyle("pastelGarden", "Jardín pastel", 0.022f, 0f, 0.72f),
        FilmStyle("cocoa", "Café", 0.055f, 0.12f, 0.76f),
        FilmStyle("roseFilm", "Rosa película", 0.036f, 0.2f, 0.73f),
        FilmStyle("cinemaTeal", "Cine turquesa", 0.04f, 0.2f, 0.73f),
        FilmStyle("nightCity", "Noche urbana", 0.052f, 0.38f, 0.66f),
        FilmStyle("compactFlash", "Cámara compacta", 0.037f, 0.32f, 0.69f),
        FilmStyle("airyCream", "Crema luminosa", 0.018f, 0.07f, 0.79f),
        FilmStyle("faded2000", "Retro 2000", 0.06f, 0.12f, 0.76f),
        FilmStyle("silverMono", "Plata B&N", 0.045f, 0.1f, 0.76f),
        FilmStyle("noir", "Noir B&N", 0.055f, 0.1f, 0.76f),
        FilmStyle("golden35", "Golden 35", 0.038f, 0.24f, 0.74f),
        FilmStyle("porcelain", "Porcelain", 0.022f, 0.07f, 0.79f),
        FilmStyle("nightFlash", "Night Flash", 0.06f, 0.32f, 0.69f),
        FilmStyle("instantSoft", "Instant Soft", 0.034f, 0.19f, 0.73f),
        FilmStyle("chrome80", "Chrome 80", 0.024f, 0.06f, 0.8f),
        FilmStyle("muted400", "Muted 400", 0.048f, 0.12f, 0.76f),
        FilmStyle("tokyoNight", "Tokyo Night", 0.052f, 0.38f, 0.66f),
        FilmStyle("sundayFilm", "Sunday Film", 0.035f, 0.14f, 0.76f),
        FilmStyle("silverGrain", "Silver Grain", 0.08f, 0.1f, 0.76f),
        FilmStyle("editorial160", "Editorial 160", 0.019f, 0.07f, 0.79f),
    )
    val original = styles.first()
}
