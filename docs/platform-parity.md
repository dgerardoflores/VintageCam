# Homologación iOS y Android

## Alcance actual

| Función | iOS | Android |
| --- | --- | --- |
| Catálogo y favoritos | 25 estilos, favoritos locales | Mismos ID, nombres y orden inicial; favoritos locales |
| Edición de fotos | Intensidad, exposición, color, recorte e historial | Controles equivalentes con motor propio |
| Presets Lightroom | Importación parcial XMP | Importación parcial XMP y XMP incrustado |
| Cámara | Vista filtrada, grilla, nivel, zoom, enfoque, exposición, flash y temporizador | Vista filtrada, grilla y nivel opcionales, zoom y gestos, enfoque al tocar, exposición, flash y temporizador según hardware |
| Video | Original local, editor, recorte temporal, velocidad, volumen, formato y exportación filtrada | Proyecto local, editor, recorte temporal, velocidad, volumen, formato y exportación filtrada |
| Biblioteca | Proyectos locales de fotos y videos | Proyectos locales de fotos y videos |
| Audio de video | Micrófono, música local compatible o ambos | Micrófono, música local o ambos en la exportación |
| Vista previa de video | Composición filtrada | Reproducción del original; filtro visible en la exportación |
| Exportación de fotos | JPEG y HEIF, HDR cuando es compatible | JPEG SDR; HEIF y HDR pendientes |
| Exportación de video | Core Image y AVFoundation | Media3; salida SDR, color mediante LUT |
| Efectos de video | Grano y efectos del motor iOS | Grano y halación pendientes |
| Cámara avanzada | Asistencia de composición, ráfaga y revisión según disponibilidad | Asistencia equivalente pendiente |
| Eliminación de objetos | Modelo local integrado | Equivalente pendiente |

Los controles dependen de las capacidades reportadas por cada cámara. El zoom 0.5× aparece cuando CameraX expone una relación mínima compatible. La pulsación prolongada solicita medición sin cancelación automática en Android; el bloqueo AE/AF exacto depende del dispositivo.

## Contratos y verificación

Desde la raíz:

```bash
python3 tools/check_platform_catalog.py
python3 tools/check_color_reference.py
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug :app:lintDebug
```

El contrato verifica identificadores, nombres, recursos LUT y etiquetas de formato. La coincidencia de tablas no demuestra igualdad visual de las imágenes finales. Verifica exportaciones reales en ambos sistemas con la misma foto, perfil e intensidad, incluyendo piel, luces y sombras. Compara orientación, audio, duración y recorte en clips cortos.

## Trabajo pendiente

Priorizar una ruta GPU de video Android para grano y halación temporalmente estables y vista previa filtrada de video. Después evaluar codificación HEIF/HDR con capacidades reales, asistencia de cámara y eliminación local de objetos. Las funciones que dependen de óptica, sensores o códecs deben ofrecer alternativas cuando el dispositivo no las exponga.
