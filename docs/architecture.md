# Arquitectura de VintageCam

## iOS

- `VintageCam/Camera/CameraPipeline.swift` administra AVFoundation, la captura y el procesamiento de fotogramas en su cola.
- `VintageCam/Camera/CameraViewModel.swift` publica el estado de cámara para SwiftUI y coordina las acciones de la vista.
- `VintageCam/Camera/CameraTypes.swift` contiene los tipos de captura y clasificación del zoom.
- `VintageCam/Camera/CameraLevelOverlay.swift` presenta el nivel y limita las actualizaciones de movimiento a su periodo visible.
- `VintageCam/LiveCameraView.swift` conserva la interfaz y sus interacciones.
- `VintageCam/PhotoEditor/PhotoEditorViewModel.swift` mantiene la receta y el historial de edición. La vista conserva por ahora la carga, vista previa y exportación.
- `VintageCam/Utilities/ZoomFormatting.swift` contiene formato puro compartido por la cámara y la guía.

Los motores de color y captura permanecen en sus módulos de dominio. Reservar Utilities para funciones pequeñas sin estado ni dependencias de interfaz.

## Migración gradual

La siguiente separación propuesta es extraer la coordinación de carga, cancelación y renderizado del editor, y después dividir sus paneles SwiftUI. Mantener las pruebas de reglas existentes durante cada cambio. Android conserva su estructura actual y requiere una revisión independiente antes de mover clases.

## Verificación

Compilar el esquema VintageCam en Xcode y ejecutar `python3 tools/test_zoom_quality.py`, `python3 tools/test_composition.py`, `python3 tools/test_sharpness.py` y `python3 tools/test_capture_assistance.py` en macOS.

## Motor de filtros

En iOS, `VintageCam/Filters/` agrupa perfiles y sus identificadores en **Profiles**, controles y LUT adaptativas en **Color**, análisis de escena en **Analysis**, grano y halación en **Optics**, importación y renderizado Lightroom en **Presets**, y composición final en **Rendering**. La LUT de referencia se incluye desde **Resources**.

En Android, el paquete `com.vintagecam.android.filters` separa **profiles**, **color**, **analysis**, **presets** y **rendering**. El renderizador coordina la salida, `FilmLutStore` administra las tablas y sus cachés, y `FilmOptics` calcula textura y halación. La interfaz y la persistencia quedan fuera del motor.

Las herramientas de generación Android leen las definiciones Swift de **Profiles** y la referencia de **Resources**. Los identificadores guardados de los estilos se mantienen estables.
