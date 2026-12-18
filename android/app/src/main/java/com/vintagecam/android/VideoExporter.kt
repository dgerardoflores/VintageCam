package com.vintagecam.android

import com.vintagecam.android.filters.rendering.VideoColorLut

import com.vintagecam.android.filters.profiles.FilmStyle

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Exports SDR video locally. Film LUTs are linear sRGB, matching Media3's SDR working space. */
@UnstableApi
object VideoExporter {
    suspend fun export(context: Context, input: Uri, style: FilmStyle): Uri =
        export(context, input, EditRecipe(style = style))

    suspend fun export(context: Context, input: Uri, recipe: EditRecipe): Uri {
        val output = File.createTempFile("vc_video_", ".mp4", context.cacheDir)
        try {
            // Transformer requires a destination path that does not yet exist.
            check(output.delete())
            withContext(Dispatchers.Main) {
                suspendCancellableCoroutine<Unit> { continuation ->
                    val effects = Effects(emptyList(), listOf(VideoColorLut.create(context, recipe)))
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
