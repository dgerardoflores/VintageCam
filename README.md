# VintageCam

Editor fotográfico nativo para iPhone, desarrollado con SwiftUI, Core Image y Metal. Permite aplicar estilos de inspiración analógica, importar ajustes compatibles de Lightroom y guardar copias en Fotos.

## Funciones

- Cámara con vista previa filtrada y selección de imágenes de la fototeca.
- Vintage original, Polaroid 600 y estilos de color y blanco y negro.
- Curvas tonales, respuesta cromática por luminancia, halación y grano ajustable.
- Adaptación local de algunos estilos con Vision y revisión de calidad de la vista previa.
- Comparación antes y después, favoritos y estilos guardados.
- Recortes 4:5, 1:1 y 9:16, exportación JPEG o HEIF y HDR cuando es compatible.
- Control de metadatos y ubicación. Las fotos se procesan en el dispositivo.

## Requisitos

- macOS con Xcode 26 o posterior.
- iPhone con iOS 17 o posterior para ejecutar en un dispositivo.

## Ejecutar

1. Abre `VintageCam.xcodeproj` en Xcode.
2. En **Signing & Capabilities**, selecciona tu equipo de desarrollo y configura un identificador de paquete disponible.
3. Conecta y desbloquea el iPhone, acepta la confianza si se solicita y selecciona el dispositivo.
4. Pulsa **Run**. Puede ser necesario activar el modo de desarrollador en el iPhone.

Para comprobar la compilación sin firma

```bash
xcodebuild -project VintageCam.xcodeproj -scheme VintageCam \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Usar la app

Selecciona una foto o abre la cámara. Elige un filtro, ajusta su intensidad y guarda una copia. El original permanece intacto. Compartir prepara una copia SDR optimizada.

### Importar presets Lightroom

En **Filtros → ⋯ → Importar XMP o DNG**, selecciona uno o varios archivos desde Archivos. Después abre **Presets Lightroom** en el mismo menú para aplicarlos o eliminarlos.

Se admiten XMP y ajustes XMP incrustados en DNG, HEIC, JPEG o TIFF. Una imagen sin ajustes incrustados no contiene un preset recuperable. La conversión aproxima exposición, tonos, color, curvas, grano y viñeta. Los perfiles de cámara, máscaras, geometría y ajustes locales pueden quedar sin aplicar. El resultado puede diferir del revelado de Lightroom.

### Calibrar Vintage original

La tabla incluida procede de una pareja de referencia. Para preparar una candidata con varias parejas independientes, instala Python con `numpy`, `Pillow`, `scipy` y `opencv-python-headless`. Copia `tools/vintage_pairs.example.json`, actualiza las rutas y reserva la última pareja para validación.

```bash
OPENBLAS_NUM_THREADS=1 python3 tools/calibrate_vintage_multi.py pairs.json candidate.lut \
  --baseline VintageCam/VintageReference.lut
```

La herramienta compara el error de color en la pareja reservada y evita sobrescribir archivos. Revisa la candidata visualmente con fotos nuevas antes de sustituir la tabla. No incluyas fotos privadas en el repositorio.

## Estructura

- `VintageCam/` contiene la interfaz, cámara, procesamiento, importación y recursos.
- `VintageCam.xcodeproj/` contiene el proyecto y esquema de Xcode.
- `tools/` contiene herramientas de calibración.
- [Tendencias](TENDENCIAS.md) recoge la inspiración de los estilos.
- [Análisis adaptativo](ANALISIS_ADAPTATIVO.md) documenta una evaluación anterior.

## Límites

Los estilos son interpretaciones digitales. La fidelidad depende de la iluminación y del archivo de entrada. JPEG se exporta en SDR. La edición produce una foto fija y no conserva componentes Live Photo, profundidad ni notas privadas de cámara. Los efectos y la revisión automática tienen límites y conviene revisar el resultado antes de compartirlo.

## Android

La primera versión nativa está en [android/](android/README.md). Incluye edición de fotos, estilos, captura CameraX y una importación parcial de presets Lightroom.

```bash
cd android
./gradlew :app:assembleDebug :app:testDebugUnitTest
```
