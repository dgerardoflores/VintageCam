package com.vintagecam.android

import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.util.UUID

enum class VideoAudioMode { MICROPHONE, MUSIC, BOTH }

data class VideoEdits(
    val recipe: EditRecipe = EditRecipe(),
    val start: Float = 0f,
    val end: Float = 1f,
    val speed: Float = 1f,
    val volume: Float = 1f,
    val format: CropRatio = CropRatio.ORIGINAL,
    val audioMode: VideoAudioMode = VideoAudioMode.MICROPHONE,
    val musicVolume: Float = 0.35f
) {
    fun validated(): VideoEdits {
        val first = start.coerceIn(0f, 0.99f)
        return copy(start = first, end = end.coerceIn(first + 0.01f, 1f),
            speed = speed.takeIf { it in listOf(0.5f, 1f, 1.5f, 2f) } ?: 1f,
            volume = volume.coerceIn(0f, 1f), musicVolume = musicVolume.coerceIn(0f, 1f))
    }
}

data class VideoProject(val id: String, val created: Long, val original: Uri, val edits: VideoEdits, val music: Uri? = null)

/** Private originals remain editable after an export. Gallery copies are independent. */
class VideoProjects(private val context: Context) {
    private val root = File(context.filesDir, "video-projects")
    private val codec = LocalSession(context)
    private fun folder(id: String) = File(root, UUID.fromString(id).toString())
    private fun index(id: String) = AtomicFile(File(folder(id), "project.json"))

    @Synchronized fun update(id: String, edits: VideoEdits) {
        val e = edits.validated()
        val json = JSONObject().put("created", read(id).optLong("created"))
            .put("recipe", codec.encode(e.recipe)).put("start", e.start.toDouble())
            .put("end", e.end.toDouble()).put("speed", e.speed.toDouble())
            .put("volume", e.volume.toDouble()).put("format", e.format.name)
            .put("audioMode", e.audioMode.name).put("musicVolume", e.musicVolume.toDouble())
        write(id, json)
    }

    private fun read(id: String) = JSONObject(index(id).openRead().bufferedReader().use { it.readText() })
    private fun write(id: String, json: JSONObject) {
        val file = index(id)
        val stream = file.startWrite()
        try {
            stream.write(json.toString().toByteArray(Charsets.UTF_8))
            file.finishWrite(stream)
        } catch (e: Exception) { file.failWrite(stream); throw e }
    }

    fun create(uri: Uri, edits: VideoEdits): VideoProject {
        val id = UUID.randomUUID().toString()
        val dir = folder(id)
        check(dir.mkdirs())
        try {
            val source = context.contentResolver.openInputStream(uri) ?: error("No se pudo abrir el video.")
            source.use { input -> File(dir, "original.mp4").outputStream().use { input.copyTo(it) } }
            write(id, JSONObject().put("created", System.currentTimeMillis()))
            update(id, edits)
            return open(id)
        } catch (e: Exception) { dir.deleteRecursively(); throw e }
    }

    @Synchronized fun open(id: String): VideoProject {
        val json = read(id)
        val original = File(folder(id), "original.mp4")
        check(original.isFile)
        val edits = VideoEdits(codec.decode(json.getJSONObject("recipe")),
            json.optDouble("start", 0.0).toFloat(), json.optDouble("end", 1.0).toFloat(),
            json.optDouble("speed", 1.0).toFloat(), json.optDouble("volume", 1.0).toFloat(),
            CropRatio.entries.find { it.name == json.optString("format") } ?: CropRatio.ORIGINAL,
            VideoAudioMode.entries.find { it.name == json.optString("audioMode") } ?: VideoAudioMode.MICROPHONE,
            json.optDouble("musicVolume", 0.35).toFloat()).validated()
        val music = File(folder(id), "music.audio").takeIf { it.isFile }?.let(Uri::fromFile)
        return VideoProject(id, json.getLong("created"), Uri.fromFile(original), edits, music)
    }

    @Synchronized fun setMusic(id: String, uri: Uri?): VideoProject {
        val target = File(folder(id), "music.audio")
        if (uri == null) target.delete()
        else {
            val temporary = File(folder(id), "music.tmp")
            try {
                val source = context.contentResolver.openInputStream(uri) ?: error("No se pudo abrir el audio.")
                source.use { input -> temporary.outputStream().use { input.copyTo(it) } }
                check(temporary.renameTo(target)) { "No se pudo guardar el audio." }
            } finally { temporary.delete() }
        }
        return open(id)
    }

    fun list(): List<VideoProject> = root.listFiles().orEmpty().mapNotNull {
        runCatching { open(it.name) }.getOrNull()
    }.sortedByDescending { it.created }

    @Synchronized fun delete(id: String) { check(folder(id).deleteRecursively()) }
}
