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
import android.media.MediaMetadataRetriever
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.audio.GainProcessor
import androidx.media3.common.audio.DefaultGainProvider
import androidx.media3.effect.Presentation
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
    private fun durationMs(context: Context, uri: Uri): Long {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(context, uri)
            return retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()?.takeIf { it > 0 } ?: error("No se pudo leer la duración del video.")
        } finally { retriever.release() }
    }

    suspend fun export(context: Context, input: Uri, style: FilmStyle): Uri =
        export(context, input, EditRecipe(style = style))

    suspend fun export(context: Context, input: Uri, recipe: EditRecipe): Uri {
        return export(context, input, VideoEdits(recipe = recipe))
    }

    suspend fun export(context: Context, input: Uri, edits: VideoEdits, music: Uri? = null): Uri {
        val settings = edits.validated()
        require(settings.audioMode == VideoAudioMode.MICROPHONE || music != null) { "Selecciona una pista de música." }
        val duration = withContext(Dispatchers.IO) { durationMs(context, input) }
        val start = (duration * settings.start).toLong().coerceIn(0, duration - 1)
        val end = (duration * settings.end).toLong().coerceIn(start + 1, duration)
        val color = withContext(Dispatchers.Default) { VideoColorLut.create(context, settings.recipe) }
        val output = File.createTempFile("vc_video_", ".mp4", context.cacheDir)
        try {
            // Transformer requires a destination path that does not yet exist.
            check(output.delete())
            withContext(Dispatchers.Main) {
                suspendCancellableCoroutine<Unit> { continuation ->
                    val videoEffects = mutableListOf<androidx.media3.common.Effect>(color)
                    settings.format.value?.let { ratio ->
                        videoEffects.add(Presentation.createForAspectRatio(ratio, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP))
                    }
                    val audioEffects = if (settings.volume < 1f)
                        listOf(GainProcessor(DefaultGainProvider.Builder(settings.volume).build())) else emptyList()
                    val effects = Effects(audioEffects, videoEffects)
                    val media = MediaItem.Builder().setUri(input).setClippingConfiguration(
                        MediaItem.ClippingConfiguration.Builder().setStartPositionMs(start).setEndPositionMs(end).build()
                    ).build()
                    val builder = EditedMediaItem.Builder(media).setEffects(effects)
                        .setRemoveAudio(settings.audioMode == VideoAudioMode.MUSIC)
                    if (settings.speed != 1f) builder.setSpeed(object : SpeedProvider {
                        override fun getSpeed(timeUs: Long) = settings.speed
                        override fun getNextSpeedChangeTimeUs(timeUs: Long) = androidx.media3.common.C.TIME_UNSET
                    })
                    val item = builder.build()
                    val sequence = EditedMediaItemSequence.Builder(item).build()
                    val sequences = mutableListOf(sequence)
                    if (settings.audioMode != VideoAudioMode.MICROPHONE && music != null) {
                        val musicItem = EditedMediaItem.Builder(MediaItem.fromUri(music)).setRemoveVideo(true)
                            .setEffects(Effects(listOf(GainProcessor(DefaultGainProvider.Builder(settings.musicVolume).build())),
                                emptyList())).build()
                        sequences.add(EditedMediaItemSequence.Builder(listOf(musicItem)).setIsLooping(true).build())
                    }
                    val composition = Composition.Builder(sequences)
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
