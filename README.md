# VintageCam

Native iOS and Android camera and photo editor with analog film-inspired styles. Image processing runs on the device.

Editor y cámara fotográfica nativos para iOS y Android, con estilos inspirados en película analógica. El procesamiento de imágenes se realiza en el dispositivo.

## Platforms / Plataformas

| iOS | Android |
| --- | --- |
| SwiftUI, AVFoundation, Core Image y Metal | Kotlin, Jetpack Compose, CameraX y OpenGL ES |
| iOS 17 o posterior | Android 10 (API 29) o posterior |
| Cámara filtrada, edición de fotos y flujo de video | Cámara, edición de fotos y exportación JPEG |

Consulta la [matriz de homologación](docs/platform-parity.md) para conocer funciones compartidas y límites por plataforma.

## Quick Start / Inicio rápido

### iOS

Abre `VintageCam.xcodeproj` en Xcode. Selecciona el equipo en **Signing & Capabilities**, conecta y desbloquea el iPhone, elige el dispositivo y pulsa **Run**. Activa el modo de desarrollador si iOS lo solicita.

Para compilar sin firma desde la raíz

```bash
xcodebuild -project VintageCam.xcodeproj -scheme VintageCam \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

### Android

Abre `android/` en Android Studio o instala JDK 17 o posterior y Android SDK 37. Desde la raíz

```bash
cd android
./gradlew :app:assembleDebug :app:testDebugUnitTest :app:lintDebug
```

El APK de depuración queda en `android/app/build/outputs/apk/debug/`.

## Usage / Uso

Selecciona una foto o abre la cámara. Elige un estilo, ajusta su intensidad y guarda una copia. En iOS puedes importar ajustes compatibles de Lightroom desde archivos XMP o imágenes con XMP incrustado. La conversión es parcial y los ajustes locales de Lightroom pueden quedar fuera.

Los estilos son interpretaciones digitales. La fidelidad depende de la foto y de la iluminación. La exportación puede tener límites de resolución, formato y metadatos según la plataforma.

## Project Structure / Estructura

```text
VintageCam/          Código y recursos iOS
VintageCam.xcodeproj/ Proyecto Xcode
android/             Aplicación Android
docs/                Arquitectura, guías, investigación y producto
references/          Datos de referencia versionados
tools/               Calibración y pruebas auxiliares
THIRD_PARTY_LICENSES/ Avisos y licencias de terceros
```

## Verification / Verificación

Desde la raíz en macOS

```bash
python3 tools/test_zoom_quality.py
python3 tools/test_composition.py
python3 tools/test_sharpness.py
python3 tools/test_capture_assistance.py
```

Consulta [desarrollo](docs/development.md) para pruebas adicionales y preparación de modelos. La evaluación visual en dispositivos físicos sigue siendo necesaria.

## Documentation / Documentación

- [Índice de documentación](docs/README.md)
- [Homologación iOS y Android](docs/platform-parity.md)
- [Arquitectura](docs/architecture.md)
- [Motor de imagen y calibración](docs/research/image-engine.md)
- [Guía de cámara](docs/guides/camera-assistant.md)
- [Plan de producto](docs/product/roadmap.md)
- [Licencias de terceros](THIRD_PARTY_LICENSES/)
