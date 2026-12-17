# Controles de captura en iOS

- Toca la vista previa para enfocar. Arrastra hacia arriba o abajo para ajustar la exposición. El control EV también aparece después de tocar.
- Mantén pulsado unos 0,7 segundos para bloquear enfoque y exposición si la cámara lo admite. Toca de nuevo para desbloquear y enfocar.
- La captura solicita HEIF cuando el dispositivo lo admite y usa JPEG como alternativa. Ambos solicitan prioridad de calidad a AVFoundation.
- El menú de flash muestra los modos compatibles con la cámara activa.
- El botón de luna activa el modo nocturno. Desactiva el flash, activa el refuerzo de luz baja de la vista previa cuando está disponible y espera hasta un segundo a que disminuya el movimiento antes de capturar.
- El temporizador permite 3 o 10 segundos. Toca el disparador durante la cuenta atrás para cancelarla.

## Límites

El modo nocturno usa el procesamiento de calidad de AVFoundation. No controla un modo nocturno privado de Apple ni garantiza exposiciones largas o resultados equivalentes a Cámara. La mejora de luz de la vista previa depende del dispositivo y del formato activo.

Se requiere una prueba en un iPhone real para verificar enfoque, exposición, flash, formato y estabilidad con distintas condiciones de luz.

## Detector de foto movida

En los ajustes del asistente se puede desactivar Avisar de fotos movidas. Está activo inicialmente.

La advertencia combina velocidad angular del teléfono, exposición y campo de visión. Es una estimación de riesgo de movimiento de cámara. Después del disparo se mide la nitidez de una miniatura de la captura sin filtros mediante energía de gradiente y curvatura. Si parece borrosa, se ofrece repetir o usarla. Las imágenes con poco detalle se consideran inconclusas.

Al repetir se conserva la captura anterior en memoria hasta elegir una foto o cerrar la cámara. El movimiento del sujeto, el ruido y el desenfoque intencional pueden afectar la estimación. Los umbrales requieren calibración con fotos reales.

Prueba sintética en macOS: `python3 tools/test_sharpness.py`.
