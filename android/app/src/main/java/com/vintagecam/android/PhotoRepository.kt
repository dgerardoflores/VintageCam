package com.vintagecam.android

import android.app.ActivityManager
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

class PhotoRepository(private val context: Context) {
    suspend fun decode(uri: Uri, preview: Boolean, optimized: Boolean = false): Bitmap =
        withContext(Dispatchers.IO) {
            val source = ImageDecoder.createSource(context.contentResolver, uri)
            ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                val w = info.size.width
                val h = info.size.height
                val pixels = w.toLong() * h
                val memoryClass = (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).memoryClass
                // Reserve room for the source, rendered bitmap and UI.
                val limit = min(24_000_000L, memoryClass * 1024L * 1024 / 16)
                val scale = when {
                    preview -> min(1f, 1200f / max(w,h))
                    optimized -> min(1f, sqrt(min(8_000_000L, limit).toDouble() / pixels).toFloat())
                    else -> {
                        require(pixels <= limit) { "Esta foto es muy grande para la memoria disponible. Usa Guardar optimizada." }
                        1f
                    }
                }
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
                if (scale < 1) decoder.setTargetSize(max(1,(w*scale).toInt()), max(1,(h*scale).toInt()))
            }
        }

    suspend fun save(bitmap: Bitmap, sourceUri: Uri, preserveMetadata: Boolean, includeLocation: Boolean): Uri = withContext(Dispatchers.IO) {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "VintageCam_${System.currentTimeMillis()}.jpg")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/VintageCam")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("No se pudo crear la foto.")
        try {
            resolver.openOutputStream(uri)?.use { stream ->
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, 98, stream)) { "No se pudo guardar la foto." }
            } ?: error("No se pudo abrir el archivo de destino.")
            if (preserveMetadata || includeLocation) {
                val sourceExif = context.contentResolver.openInputStream(sourceUri)?.use {
                    androidx.exifinterface.media.ExifInterface(it)
                } ?: error("No se pudieron leer los metadatos.")
                val tags = mutableListOf<String>()
                if (preserveMetadata) tags.addAll(listOf(
                    androidx.exifinterface.media.ExifInterface.TAG_MAKE,
                    androidx.exifinterface.media.ExifInterface.TAG_MODEL,
                    androidx.exifinterface.media.ExifInterface.TAG_DATETIME_ORIGINAL,
                    androidx.exifinterface.media.ExifInterface.TAG_DATETIME_DIGITIZED,
                    androidx.exifinterface.media.ExifInterface.TAG_F_NUMBER,
                    androidx.exifinterface.media.ExifInterface.TAG_EXPOSURE_TIME,
                    androidx.exifinterface.media.ExifInterface.TAG_ISO_SPEED_RATINGS,
                    androidx.exifinterface.media.ExifInterface.TAG_FOCAL_LENGTH
                ))
                if (includeLocation) tags.addAll(listOf(
                    androidx.exifinterface.media.ExifInterface.TAG_GPS_LATITUDE,
                    androidx.exifinterface.media.ExifInterface.TAG_GPS_LATITUDE_REF,
                    androidx.exifinterface.media.ExifInterface.TAG_GPS_LONGITUDE,
                    androidx.exifinterface.media.ExifInterface.TAG_GPS_LONGITUDE_REF,
                    androidx.exifinterface.media.ExifInterface.TAG_GPS_ALTITUDE,
                    androidx.exifinterface.media.ExifInterface.TAG_GPS_ALTITUDE_REF
                ))
                resolver.openFileDescriptor(uri, "rw")?.use { descriptor ->
                    val destination = androidx.exifinterface.media.ExifInterface(descriptor.fileDescriptor)
                    tags.forEach { tag -> sourceExif.getAttribute(tag)?.let { destination.setAttribute(tag, it) } }
                    destination.saveAttributes()
                } ?: error("No se pudieron escribir los metadatos.")
            }
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            uri
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
