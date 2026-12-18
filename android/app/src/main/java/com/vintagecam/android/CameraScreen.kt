package com.vintagecam.android

import com.vintagecam.android.filters.rendering.FilmRenderer

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import android.net.Uri
import android.util.Size
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.core.ImageAnalysis
import android.graphics.Bitmap
import android.graphics.Matrix
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import android.os.SystemClock
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import java.io.File

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun CameraScreen(recipe: EditRecipe, onClose: () -> Unit, onPhoto: (Uri) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    var videoMode by remember { mutableStateOf(false) }
    var videoCapture by remember { mutableStateOf<VideoCapture<Recorder>?>(null) }
    var recording by remember { mutableStateOf<Recording?>(null) }
    var processing by remember { mutableStateOf(false) }
    var microphone by remember { mutableStateOf(true) }
    var savedVideo by remember { mutableStateOf(false) }
    var front by remember { mutableStateOf(false) }
    var capture by remember { mutableStateOf<ImageCapture?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var taking by remember { mutableStateOf(false) }
    var streaming by remember { mutableStateOf(false) }
    var filtered by remember { mutableStateOf<Bitmap?>(null) }
    val currentRecipe = remember { AtomicReference(recipe) }
    SideEffect { currentRecipe.set(recipe) }
    val renderer = remember(context) { FilmRenderer(context.applicationContext) }
    val view = remember { PreviewView(context) }
    DisposableEffect(owner, front, videoMode) {
        val observer = androidx.lifecycle.Observer<PreviewView.StreamState> { streaming = it == PreviewView.StreamState.STREAMING }
        view.previewStreamState.observe(owner, observer)
        val future = ProcessCameraProvider.getInstance(context)
        var disposed = false
        val executor = Executors.newSingleThreadExecutor()
        var lastFrame = 0L
        var provider: ProcessCameraProvider? = null
        future.addListener({
            if (!disposed) {
                try {
                    provider = future.get()
                    val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
                    val image = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build()
                    val selector = if (front) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
                    check(provider?.hasCamera(selector) == true) { "Cámara no disponible" }
                    val resolution = ResolutionSelector.Builder().setResolutionStrategy(
                        ResolutionStrategy(Size(640, 480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)
                    ).build()
                    val analysis = ImageAnalysis.Builder().setResolutionSelector(resolution)
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
                    analysis.setAnalyzer(executor) { proxy ->
                        try {
                            val now = SystemClock.elapsedRealtime()
                            if (now - lastFrame < 180) return@setAnalyzer
                            lastFrame = now
                            val raw = proxy.toBitmap()
                            val rotation = Matrix().apply {
                                postRotate(proxy.imageInfo.rotationDegrees.toFloat())
                                if (front) postScale(-1f, 1f)
                            }
                            val upright = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, rotation, true)
                            val factor = minOf(1f, 560f / maxOf(upright.width, upright.height))
                            val small = Bitmap.createScaledBitmap(upright, maxOf(1, (upright.width*factor).toInt()),
                                maxOf(1, (upright.height*factor).toInt()), true)
                            val r = currentRecipe.get()
                            val result = renderer.render(small, r.style, r.intensity, r.grain, r.exposure, r.preset,
                                tools = r.colorTools)
                            ContextCompat.getMainExecutor(context).execute { if (!disposed) filtered = result }
                        } catch (_: RuntimeException) {
                            // Keep the native preview available if a frame cannot be processed.
                        } finally { proxy.close() }
                    }
                    provider?.unbindAll()
                    if (videoMode) {
                        val video = VideoCapture.withOutput(Recorder.Builder().build())
                        provider?.bindToLifecycle(owner, selector, preview, video, analysis)
                        videoCapture = video
                    } else {
                        provider?.bindToLifecycle(owner, selector, preview, image, analysis)
                        capture = image
                    }
                    error = null
                } catch (e: Exception) {
                    capture = null
                    error = "No se pudo abrir esta cámara."
                }
            }
        }, ContextCompat.getMainExecutor(context))
        onDispose {
            disposed = true
            view.previewStreamState.removeObserver(observer)
            provider?.unbindAll()
            capture = null
            videoCapture = null
            streaming = false
            filtered = null
            executor.shutdown()
        }
    }
    fun beginRecording(withAudio: Boolean) {
        val captureVideo = videoCapture ?: return
        val snapshot = currentRecipe.get()
        val file = try { File.createTempFile("vc_capture_", ".mp4", context.cacheDir) }
            catch (e: Exception) { error = "No hay espacio para grabar."; return }
        try {
            var pending = captureVideo.output.prepareRecording(context, FileOutputOptions.Builder(file).build())
            if (withAudio && ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                pending = pending.withAudioEnabled()
            }
            savedVideo = false
            error = null
            recording = pending.start(ContextCompat.getMainExecutor(context)) { event ->
                if (event is VideoRecordEvent.Finalize) {
                    recording = null
                    if (event.hasError()) {
                        file.delete()
                        processing = false
                        error = "La grabación se interrumpió. Inténtalo de nuevo."
                    } else {
                        processing = true
                        scope.launch {
                            try {
                                VideoExporter.export(context, Uri.fromFile(file), snapshot)
                                savedVideo = true
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { error = e.message ?: "No se pudo guardar el video filtrado." }
                            finally { file.delete(); processing = false }
                        }
                    }
                }
            }
        } catch (e: Exception) {
            file.delete()
            error = e.message ?: "No se pudo iniciar la grabación."
        }
    }
    val audioPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) microphone = false
        beginRecording(granted && microphone)
    }
    BackHandler(enabled = recording != null || processing) {
        if (!processing) {
            processing = true
            recording?.stop()
        }
    }
    DisposableEffect(Unit) {
        onDispose { recording?.stop() }
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(factory = { view }, modifier = Modifier.fillMaxSize())
        filtered?.let { Image(it.asImageBitmap(), "Vista previa filtrada", Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        if (!streaming && error == null) CircularProgressIndicator(Modifier.align(Alignment.Center))
        Row(Modifier.align(Alignment.TopStart).statusBarsPadding().padding(16.dp)) {
            Button(onClick = onClose, enabled = recording == null && !processing) { Text("Cerrar") }
        }
        Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            error?.let { Text(it, color = Color.White) }
            if (savedVideo) Text("Video filtrado guardado en Películas", color = Color.White)
            if (processing) { CircularProgressIndicator(); Text("Aplicando filtro…", color = Color.White) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(selected = !videoMode, onClick = { videoMode = false; savedVideo = false },
                    enabled = recording == null && !processing && !taking, label = { Text("Foto") })
                FilterChip(selected = videoMode, onClick = { videoMode = true; savedVideo = false },
                    enabled = recording == null && !processing && !taking, label = { Text("Video") })
            }
            if (videoMode) Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Micrófono", color = Color.White)
                Switch(checked = microphone, onCheckedChange = { microphone = it },
                    enabled = recording == null && !processing)
            }
            Text("Vista previa filtrada", color = Color.White, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(8.dp)).padding(8.dp))
            Spacer(Modifier.height(12.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = { front = !front }, enabled = !taking && recording == null && !processing) { Text("Girar") }
                if (videoMode) {
                    Button(enabled = videoCapture != null && !processing, onClick = {
                        val active = recording
                        if (active != null) {
                            processing = true
                            active.stop()
                        } else if (microphone && ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                            audioPermission.launch(Manifest.permission.RECORD_AUDIO)
                        } else beginRecording(microphone)
                    }) { Text(if (recording != null) "Detener" else "Grabar video") }
                } else Button(enabled = capture != null && !taking, onClick = {
                    val camera = capture ?: return@Button
                    taking = true
                    val file = File.createTempFile("capture_", ".jpg", context.cacheDir)
                    camera.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(),
                        ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
                            override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                                taking = false
                                onPhoto(Uri.fromFile(file))
                            }
                            override fun onError(exception: ImageCaptureException) {
                                taking = false
                                file.delete()
                                error = "No se pudo capturar la foto."
                            }
                        })
                }) { Text(if (taking) "Capturando…" else "Capturar") }
            }
        }
    }
}
