# Pruebas de controles de cámara

Desde la raíz en macOS:

```bash
python3 tools/test_camera_controls.py
python3 tools/test_zoom_quality.py
```

Las pruebas cubren la cuenta atrás y su cancelación, selección de flash según capacidades, exposición, conversión de coordenadas de enfoque y límites de zoom.

## Diagnóstico en iPhone

La compilación Debug incluye una pantalla de diagnóstico activada únicamente cuando la variable de entorno `VINTAGECAM_CAMERA_TEST=1` se proporciona al lanzar la app. El dispositivo debe estar desbloqueado y tener permiso de cámara. La prueba toma fotografías de prueba en memoria, puede activar el flash y descarta los datos de imagen. No guarda fotos en la fototeca.

El resultado se escribe en `Documents/camera-diagnostics.json` dentro del contenedor de la app. Incluye inicio de cámara, temporizador de 3 segundos, flash resuelto por AVFoundation, ráfaga, zoom y bloqueo de enfoque cuando está disponible. Los controles visuales y gestos requieren una comprobación manual adicional.

Para terminar el diagnóstico, vuelve a abrir VintageCam sin la variable de entorno.
