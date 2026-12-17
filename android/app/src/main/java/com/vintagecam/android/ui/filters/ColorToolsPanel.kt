package com.vintagecam.android.ui.filters

import com.vintagecam.android.filters.color.ColorTools
import com.vintagecam.android.filters.color.HueBand


import androidx.compose.foundation.Canvas
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color

@Composable
fun ColorToolsPanel(tools: ColorTools, onChange: (ColorTools) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    var band by remember { mutableIntStateOf(0) }
    TextButton(onClick = { expanded = !expanded }) { Text(if (expanded) "Ocultar curvas y HSL" else "Curvas y HSL") }
    if (!expanded) return
    Text("Curva tonal", color = Color.White)
    Canvas(Modifier.fillMaxWidth().height(androidx.compose.ui.unit.Dp(90f))) {
        val w = size.width; val h = size.height
        val path = Path().apply {
            moveTo(0f, h)
            lineTo(w*0.25f, h*(0.75f-tools.shadows*0.16f))
            lineTo(w*0.5f, h*(0.5f-tools.midtones*0.16f))
            lineTo(w*0.75f, h*(0.25f-tools.highlights*0.16f))
            lineTo(w, 0f)
        }
        drawLine(Color.Gray, Offset(0f,h), Offset(w,0f))
        drawPath(path, Color.White, style = Stroke(width = 2f))
    }
    ToolSlider("Sombras", tools.shadows) { onChange(tools.copy(shadows = it)) }
    ToolSlider("Medios tonos", tools.midtones) { onChange(tools.copy(midtones = it)) }
    ToolSlider("Luces", tools.highlights) { onChange(tools.copy(highlights = it)) }
    Text("Color selectivo", color = Color.White)
    Row(Modifier.horizontalScroll(rememberScrollState())) {
        listOf("Rojo", "Amarillo", "Verde", "Cian", "Azul", "Magenta").forEachIndexed { index, name ->
            FilterChip(selected = band == index, onClick = { band = index }, label = { Text(name) })
        }
    }
    val current = tools.bands[band]
    fun update(value: HueBand) = onChange(tools.copy(bands = tools.bands.toMutableList().also { it[band] = value }))
    ToolSlider("Tono", current.hue) { update(current.copy(hue = it)) }
    ToolSlider("Saturación", current.saturation) { update(current.copy(saturation = it)) }
    ToolSlider("Luminancia", current.luminance) { update(current.copy(luminance = it)) }
    TextButton(onClick = { onChange(ColorTools(match = tools.match)) }) { Text("Restablecer curvas y HSL") }
}

@Composable
private fun ToolSlider(label: String, value: Float, change: (Float) -> Unit) {
    Text(label, color = Color.LightGray)
    Slider(value = value, onValueChange = change, valueRange = -1f..1f)
}
