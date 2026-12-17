# VintageCam para Android

Primera versión nativa en Kotlin, Jetpack Compose y CameraX. Funciona en Android 10 (API 29) o posterior.

## Funciones disponibles

- Selección de fotos mediante el selector de Android.
- Captura con cámara frontal o trasera.
- 24 estilos con tablas de color derivadas de las definiciones de iOS.
- Intensidad, exposición, grano y recortes centrados.
- Comparación con la foto original.
- Guardado JPEG en Pictures/VintageCam y compartir la copia guardada.
- Importación local parcial de presets XMP y de metadatos XMP en DNG, HEIC o JPEG.

## Compilar

Abre esta carpeta en Android Studio o usa el wrapper con JDK 17 o posterior y Android SDK 37 instalado.

```bash
./gradlew :app:assembleDebug :app:testDebugUnitTest
```

El APK de depuración se genera en `app/build/outputs/apk/debug/app-debug.apk`.
Configura el SDK mediante Android Studio, `ANDROID_HOME` o un `local.properties` local.

## Motor de imagen

El motor de referencia usa CPU en sRGB lineal con interpolación trilineal. Para ciertas imágenes opacas de hasta 4 megapíxeles intenta un pase de LUT con OpenGL ES 3 y vuelve a CPU si no está disponible. Las tablas RGB16 están en `app/src/main/assets/luts/`. Para regenerarlas desde las definiciones Swift, ejecuta desde la raíz del repositorio

```bash
python3 tools/export_android_luts.py
```

La generación requiere `swiftc` en macOS. Las tablas no garantizan igualdad píxel a píxel con Core Image. La halación y el grano de Android son aproximaciones propias. El procesamiento de exportación usa memoria local y rechaza imágenes que superan el límite conservador del dispositivo. La opción optimizada reduce la resolución cuando sea necesario.

## Alcance inicial

La cámara muestra una vista previa sin filtro y aplica el estilo en el editor. La adaptación de escena y la detección de rostros son locales y dependen de la disponibilidad del dispositivo. La exportación es JPEG SDR y permite conservar metadatos seleccionados o ubicación. La vista previa filtrada en vivo y la exportación HEIF/HDR siguen pendientes.

Los presets importados aproximan exposición, contraste, saturación, vibrancia, sombras, luces, grano y conversión monocroma. Las curvas, máscaras, perfiles de cámara y otros ajustes Lightroom requieren trabajo adicional. Una imagen sin XMP incrustado no contiene un preset recuperable.

Los cambios de estilo se procesan en segundo plano. Conviene validar color, memoria y velocidad en varios dispositivos físicos antes de publicar en Google Play.
