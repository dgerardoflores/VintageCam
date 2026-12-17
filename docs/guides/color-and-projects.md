# Color, referencias y proyectos

## Curvas y HSL

En **Ajustes → Curvas y HSL** ajusta sombras, medios tonos y luces. Selecciona una banda de color y modifica tono, saturación y luminancia. Los controles se guardan con la receta y se aplican a la vista previa y exportación de fotos.

## Igualar una referencia

En Ajustes selecciona **Igualar color con referencia** y elige otra foto. Se estiman medias y desviaciones por canal en una muestra reducida de sRGB lineal. La transformación está limitada para reducir dominantes extremas. El resultado depende del contenido y la iluminación de ambas fotos. Revisa piel y luces antes de guardar. Puedes quitar la referencia sin perder los demás ajustes.

## Proyectos de fotos

Guarda un proyecto desde el editor. La biblioteca permite abrir, renombrar y eliminar las copias locales de proyectos. Cada proyecto conserva la imagen y la receta. Eliminarlo no elimina la foto de la fototeca. Los proyectos explícitos son independientes de la última sesión recuperable.

## Cámara y video Android

La cámara muestra una vista filtrada con CameraX a resolución reducida. La captura se abre en el editor con la receta seleccionada. La vista previa puede diferir de la captura por el procesamiento de la cámara.

Desde el inicio, **Exportar video** permite elegir un video y un estilo. Media3 aplica la LUT del estilo y guarda un MP4 en Películas. La ruta inicial aplica color de la LUT, conserva el audio disponible y no incluye grano, halación ni los ajustes HSL del editor de fotos. La ruta solicita convertir HDR a SDR mediante OpenGL cuando el dispositivo lo admite. La compatibilidad y la equivalencia visual requieren pruebas en dispositivos.

## Verificación

Ejecuta las pruebas Android y la compilación iOS descritas en [Desarrollo](../development.md). La comparación visual de referencias y el rendimiento de cámara y video requieren pruebas físicas.
