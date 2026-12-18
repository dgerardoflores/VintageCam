# Arquitectura de VintageCam

## iOS

- `VintageCam/Camera/CameraPipeline.swift` administra AVFoundation, la captura y el procesamiento de fotogramas en su cola.
- `VintageCam/Camera/CameraViewModel.swift` publica el estado de cámara para SwiftUI y coordina las acciones de la vista.
- `VintageCam/Camera/CameraTypes.swift` contiene los tipos de captura y clasificación del zoom.
- `VintageCam/Camera/CameraLevelOverlay.swift` presenta el nivel y limita las actualizaciones de movimiento a su periodo visible.
- `VintageCam/LiveCameraView.swift` coordina la pantalla, las hojas y el ciclo de vida de captura.
- `VintageCam/Camera/CameraPreviewView.swift` reúne la vista previa, las superposiciones y los gestos de enfoque y exposición.
- `VintageCam/Camera/CameraControlsView.swift` contiene la barra, el panel de ajustes y el disparador.
- `VintageCam/Camera/CameraZoomControls.swift` presenta las opciones e indicaciones de zoom.
- `VintageCam/Camera/CameraDiagnosticsView.swift` contiene las pruebas de diagnóstico disponibles en compilaciones Debug.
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

## Depuración de cámara

Para problemas de presentación o gestos, empieza por `CameraPreviewView` y `CameraControlsView`. Para cambios de estado y callbacks, revisa `CameraViewModel`. Para errores de sesión, dispositivos o captura, coloca puntos de interrupción en `CameraPipeline`, que conserva la propiedad de la sesión en su cola.

El diagnóstico Debug se activa con la variable de entorno `VINTAGECAM_CAMERA_TEST=1` en el esquema. Las capturas de diagnóstico se descartan en memoria. Las reglas puras se pueden comprobar con `python3 tools/test_camera_controls.py` y `python3 tools/test_zoom_quality.py`. Las pruebas de hardware requieren un dispositivo con permisos de cámara.
