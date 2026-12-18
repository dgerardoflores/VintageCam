package com.vintagecam.android

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import androidx.camera.core.Camera
import androidx.camera.core.FocusMeteringAction
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.atan2

/** Meter against the native preview coordinates, including its crop and front-camera transform. */
fun Modifier.cameraGestures(camera: Camera?, view: PreviewView, onZoom: (Float) -> Unit): Modifier =
    pointerInput(camera, view) {
        detectTapGestures(onTap = { point ->
            val action = FocusMeteringAction.Builder(view.meteringPointFactory.createPoint(point.x, point.y))
                .setAutoCancelDuration(3, TimeUnit.SECONDS).build()
            camera?.cameraControl?.startFocusAndMetering(action)
        }, onLongPress = { point ->
            val action = FocusMeteringAction.Builder(view.meteringPointFactory.createPoint(point.x, point.y))
                .disableAutoCancel().build()
            camera?.cameraControl?.startFocusAndMetering(action)
        })
    }.pointerInput(camera) {
        detectTransformGestures { _, _, zoom, _ ->
            val state = camera?.cameraInfo?.zoomState?.value
            if (state != null) onZoom((state.zoomRatio * zoom).coerceIn(state.minZoomRatio, state.maxZoomRatio))
        }
    }

@Composable
fun CameraGuides(grid: Boolean, level: Boolean, context: Context) {
    var roll by remember { mutableFloatStateOf(0f) }
    DisposableEffect(level, context) {
        val manager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val listener = object : SensorEventListener {
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            override fun onSensorChanged(event: SensorEvent) {
                val x = event.values[0]
                val y = event.values[1]
                if (abs(x) + abs(y) > 1f) {
                    val degrees = Math.toDegrees(atan2(x.toDouble(), y.toDouble())).toFloat()
                    roll = ((degrees + 45f) % 90f + 90f) % 90f - 45f
                }
            }
        }
        if (level) manager.getDefaultSensor(Sensor.TYPE_GRAVITY)?.let {
            manager.registerListener(listener, it, SensorManager.SENSOR_DELAY_UI)
        }
        onDispose { manager.unregisterListener(listener) }
    }
    Canvas(Modifier.fillMaxSize()) {
        if (grid) {
            val ink = Color.White.copy(alpha = 0.5f)
            for (i in 1..2) {
                val x = size.width * i / 3
                val y = size.height * i / 3
                drawLine(ink, Offset(x, 0f), Offset(x, size.height), 1f)
                drawLine(ink, Offset(0f, y), Offset(size.width, y), 1f)
            }
        }
        if (level) {
            val center = Offset(size.width / 2, size.height / 2)
            val radians = Math.toRadians(roll.toDouble())
            val dx = (45 * kotlin.math.cos(radians)).toFloat()
            val dy = (45 * kotlin.math.sin(radians)).toFloat()
            val ink = if (abs(roll) < 2f) Color.Yellow else Color.White
            drawLine(ink, Offset(center.x-dx, center.y-dy), Offset(center.x+dx, center.y+dy), 3f)
            drawLine(Color.White, Offset(center.x-20, center.y+8), Offset(center.x+20, center.y+8), 2f)
        }
    }
}
