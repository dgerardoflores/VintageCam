package com.vintagecam.android

import android.content.ContentValues
import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.SingleColorLut
import androidx.media3.transformer.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Exports SDR video locally. Film LUTs are linear sRGB, matching Media3's SDR working space. */
@UnstableApi
object VideoExporter {
    private fun lut(context: Context, style: FilmStyle): SingleColorLut {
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

    suspend fun export(context: Context, input: Uri, style: FilmStyle): Uri {
        val output = File.createTempFile("vc_video_", ".mp4", context.cacheDir)
        try {
            // Transformer requires a destination path that does not yet exist.
            check(output.delete())
            withContext(Dispatchers.Main) {
                suspendCancellableCoroutine<Unit> { continuation ->
                    val effects = if (style.hasLut) Effects(emptyList(), listOf(lut(context, style))) else Effects.EMPTY
                    val item = EditedMediaItem.Builder(MediaItem.fromUri(input)).setEffects(effects).build()
                    val sequence = EditedMediaItemSequence.Builder(item).build()
                    val composition = Composition.Builder(sequence)
                        .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL).build()
                    val transformer = Transformer.Builder(context.applicationContext)
                        .setUsePlatformDiagnostics(false)
                        .addListener(object : Transformer.Listener {
                            override fun onCompleted(composition: Composition, result: ExportResult) {
                                if (continuation.isActive) continuation.resume(Unit)
                            }
                            override fun onError(composition: Composition, result: ExportResult, exception: ExportException) {
                                if (continuation.isActive) continuation.resumeWithException(exception)
                            }
                        }).build()
                    continuation.invokeOnCancellation {
                        Handler(Looper.getMainLooper()).post { transformer.cancel() }
                    }
                    if (continuation.isActive) transformer.start(composition, output.absolutePath)
                }
            }
            return withContext(Dispatchers.IO) {
                val resolver = context.contentResolver
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, "VintageCam_${System.currentTimeMillis()}.mp4")
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/VintageCam")
                    put(MediaStore.Video.Media.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                    ?: error("No se pudo crear el video.")
                try {
                    val stream = resolver.openOutputStream(uri) ?: error("No se pudo guardar el video.")
                    stream.use { destination -> output.inputStream().use { it.copyTo(destination) } }
                    values.clear()
                    values.put(MediaStore.Video.Media.IS_PENDING, 0)
                    check(resolver.update(uri, values, null, null) > 0)
                    uri
                } catch (e: Exception) {
                    runCatching { resolver.delete(uri, null, null) }
                    throw e
                }
            }
        } finally { output.delete() }
    }
}
