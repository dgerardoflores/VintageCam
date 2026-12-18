# VintageCam para Android

Aplicación nativa Kotlin y Jetpack Compose para Android 10 o posterior. Usa CameraX para captura, OpenGL ES y CPU para fotos, y Media3 para exportación de video local.

## Compilar

Abre esta carpeta en Android Studio o configura JDK 17 y Android SDK 37.

```bash
./gradlew :app:assembleDebug :app:testDebugUnitTest :app:lintDebug
```

El APK de depuración queda en `app/build/outputs/apk/debug/`.

## Uso

Selecciona una foto o abre la cámara. Los filtros favoritos se guardan localmente. En Cámara, abre Controles para activar la grilla, el nivel, el flash o el temporizador cuando estén disponibles. Usa los dedos para acercar y toca para enfocar.

Para grabar, selecciona Video en la cámara y decide si usas micrófono. Al detener, se abre un proyecto local con el original. Ajusta el filtro, duración, velocidad, volumen y formato. Puedes añadir música local, usar solo el micrófono o mezclar ambos. Guarda la versión filtrada en Películas. También puedes importar videos y recuperar proyectos desde la pantalla principal.

## Motor y límites

Las tablas RGB16 se encuentran en `app/src/main/assets/luts/` y se generan desde las definiciones iOS con `python3 tools/export_android_luts.py` desde la raíz del repositorio. El script requiere Swift en macOS.

La exportación de fotos es JPEG SDR. El video usa Media3 con LUT de color y conversión HDR a SDR. La vista del editor de video reproduce el original. Grano, halación, mezcla de música, HEIF/HDR y otras diferencias se detallan en [homologación](../docs/platform-parity.md). Los resultados requieren verificación en dispositivos físicos.
