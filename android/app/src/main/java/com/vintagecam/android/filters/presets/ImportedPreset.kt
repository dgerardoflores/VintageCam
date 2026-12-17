package com.vintagecam.android.filters.presets

import com.vintagecam.android.filters.color.ColorLut

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Xml
import androidx.exifinterface.media.ExifInterface
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.*

/** A deliberately limited conversion of Lightroom's global develop settings. */
data class ImportedPreset(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val exposure: Float = 0f,
    val contrast: Float = 0f,
    val saturation: Float = 0f,
    val vibrance: Float = 0f,
    val shadows: Float = 0f,
    val highlights: Float = 0f,
    val grain: Float = 0f,
    val monochrome: Boolean = false,
    val unsupported: Boolean = false
) {
    fun json() = JSONObject().put("id", id).put("name", name).put("exposure", exposure.toDouble())
        .put("contrast", contrast.toDouble()).put("saturation", saturation.toDouble())
        .put("vibrance", vibrance.toDouble()).put("shadows", shadows.toDouble())
        .put("highlights", highlights.toDouble()).put("grain", grain.toDouble())
        .put("monochrome", monochrome).put("unsupported", unsupported)

    companion object {
        fun fromJson(j: JSONObject) = ImportedPreset(j.getString("id"), j.getString("name"),
            j.optDouble("exposure").toFloat(), j.optDouble("contrast").toFloat(),
            j.optDouble("saturation").toFloat(), j.optDouble("vibrance").toFloat(),
            j.optDouble("shadows").toFloat(), j.optDouble("highlights").toFloat(),
            j.optDouble("grain").toFloat(), j.optBoolean("monochrome"), j.optBoolean("unsupported"))

        fun read(context: Context, uri: Uri): ImportedPreset {
            val resolver = context.contentResolver
            val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            } ?: "Preset Lightroom"
            val bytes = resolver.openInputStream(uri)?.use { stream ->
                if (name.endsWith(".xmp", true) || name.endsWith(".xml", true)) {
                    val limited = stream.readBytesLimited(8 * 1024 * 1024)
                    limited
                } else {
                    ExifInterface(stream).getAttributeBytes(ExifInterface.TAG_XMP)
                        ?: error("El archivo no contiene ajustes XMP.")
                }
            } ?: error("No se pudo abrir el archivo.")
            return parse(bytes, name.substringBeforeLast('.'))
        }

        fun parse(bytes: ByteArray, fallback: String): ImportedPreset {
            require(bytes.size <= 8 * 1024 * 1024) { "El preset es demasiado grande." }
            require(!bytes.toString(Charsets.UTF_8).contains("<!DOCTYPE", true)) { "XML no permitido." }
            val parser = Xml.newPullParser()
            parser.setFeature(org.xmlpull.v1.XmlPullParser.FEATURE_PROCESS_NAMESPACES, true)
            parser.setInput(ByteArrayInputStream(bytes), null)
            val values = mutableMapOf<String, String>()
            var name: String? = null
            var nameDepth = -1
            var extraSettings = false
            var event = parser.eventType
            while (event != org.xmlpull.v1.XmlPullParser.END_DOCUMENT) {
                if (event == org.xmlpull.v1.XmlPullParser.START_TAG) {
                    for (i in 0 until parser.attributeCount) {
                        if (parser.getAttributeNamespace(i) == "http://ns.adobe.com/camera-raw-settings/1.0/") {
                            values[parser.getAttributeName(i)] = parser.getAttributeValue(i)
                        }
                    }
                    if (parser.namespace == "http://ns.adobe.com/camera-raw-settings/1.0/" && parser.name != "Name" && parser.name != "Group") extraSettings = true
                    if (parser.name == "Name") nameDepth = parser.depth
                    else if (parser.name == "li" && nameDepth >= 0 && name == null) name = parser.nextText()
                } else if (event == org.xmlpull.v1.XmlPullParser.END_TAG && parser.depth == nameDepth) nameDepth = -1
                event = parser.next()
            }
            val supported = setOf("Exposure2012", "Contrast2012", "Saturation", "Vibrance",
                "Shadows2012", "Highlights2012", "GrainAmount", "ConvertToGrayscale")
            require(values.keys.any { it in supported }) { "No se encontraron ajustes compatibles." }
            val metadata = setOf("Version", "ProcessVersion", "HasSettings", "Name", "UUID", "PresetType",
                "SupportsAmount", "SupportsColor", "SupportsMonochrome", "Group", "AlreadyApplied")
            fun number(key: String, range: ClosedFloatingPointRange<Float>) =
                (values[key]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f).coerceIn(range)
            val unknown = values.keys.any { it !in supported && it !in metadata }
            return ImportedPreset(name = name?.trim()?.takeIf { it.isNotEmpty() } ?: fallback,
                exposure = number("Exposure2012", -5f..5f), contrast = number("Contrast2012", -100f..100f),
                saturation = number("Saturation", -100f..100f), vibrance = number("Vibrance", -100f..100f),
                shadows = number("Shadows2012", -100f..100f), highlights = number("Highlights2012", -100f..100f),
                grain = number("GrainAmount", 0f..100f), monochrome = values["ConvertToGrayscale"] in listOf("True","true","1"),
                unsupported = unknown || extraSettings)
        }

        private fun java.io.InputStream.readBytesLimited(limit: Int): ByteArray {
            val output = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val n = read(buffer)
                if (n < 0) break
                require(output.size() + n <= limit) { "El preset es demasiado grande." }
                output.write(buffer, 0, n)
            }
            return output.toByteArray()
        }
    }

    /** Approximate global tonal controls in linear sRGB using the shared cube format. */
    fun makeLut(): ColorLut {
        val n = ColorLut.SIZE
        val bytes = ByteBuffer.allocate(n*n*n*6).order(ByteOrder.LITTLE_ENDIAN)
        val gain = 2.0.pow(exposure.toDouble()).toFloat()
        for (b in 0 until n) for (g in 0 until n) for (r in 0 until n) {
            var red = r.toFloat()/(n-1)*gain
            var green = g.toFloat()/(n-1)*gain
            var blue = b.toFloat()/(n-1)*gain
            val y = 0.2126f*red + 0.7152f*green + 0.0722f*blue
            val sat = if (monochrome) 0f else (1+saturation/100 + vibrance/100 * (1-min(1f, max(red,max(green,blue))-min(red,min(green,blue)))))
            red = y + (red-y)*sat; green = y + (green-y)*sat; blue = y + (blue-y)*sat
            val shift = contrast/100 * (y-0.18f)*0.45f +
                shadows/100 * (1-y.coerceIn(0f,1f)).pow(3)*0.12f +
                highlights/100 * y.coerceIn(0f,1f).pow(3)*0.18f
            for (v in floatArrayOf(red+shift,green+shift,blue+shift))
                bytes.putShort((v.coerceIn(0f,1f)*65535+0.5f).toInt().toShort())
        }
        return ColorLut(bytes.array())
    }
}
