package com.vintagecam.android

import android.net.Uri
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

@Composable
fun CameraScreen(onClose: () -> Unit, onPhoto: (Uri) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var front by remember { mutableStateOf(false) }
    var capture by remember { mutableStateOf<ImageCapture?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var taking by remember { mutableStateOf(false) }
    var streaming by remember { mutableStateOf(false) }
    val view = remember { PreviewView(context) }
    DisposableEffect(owner, front) {
        val observer = androidx.lifecycle.Observer<PreviewView.StreamState> { streaming = it == PreviewView.StreamState.STREAMING }
        view.previewStreamState.observe(owner, observer)
        val future = ProcessCameraProvider.getInstance(context)
        var disposed = false
        var provider: ProcessCameraProvider? = null
        future.addListener({
            if (!disposed) {
                try {
                    provider = future.get()
                    val preview = Preview.Builder().build().also { it.surfaceProvider = view.surfaceProvider }
                    val image = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build()
                    val selector = if (front) CameraSelector.DEFAULT_FRONT_CAMERA else CameraSelector.DEFAULT_BACK_CAMERA
                    check(provider?.hasCamera(selector) == true) { "Cámara no disponible" }
                    provider?.unbindAll()
                    provider?.bindToLifecycle(owner, selector, preview, image)
                    capture = image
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
            streaming = false
        }
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(factory = { view }, modifier = Modifier.fillMaxSize())
        if (!streaming && error == null) CircularProgressIndicator(Modifier.align(Alignment.Center))
        Row(Modifier.align(Alignment.TopStart).statusBarsPadding().padding(16.dp)) {
            Button(onClick = onClose) { Text("Cerrar") }
        }
        Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            error?.let { Text(it, color = Color.White) }
            Text("El filtro se aplica al editar", color = Color.White, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(8.dp)).padding(8.dp))
            Spacer(Modifier.height(12.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = { front = !front }, enabled = !taking) { Text("Girar") }
                Button(enabled = capture != null && !taking, onClick = {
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
