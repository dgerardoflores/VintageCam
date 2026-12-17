# Video en VintageCam para iOS

1. Abre Cámara, elige el filtro y su intensidad, y pulsa el botón de video.
2. Selecciona el audio. Durante la grabación se muestra el filtro en la vista previa y se mantiene una adaptación de color fija.
3. Al detener, se crea un proyecto local y se abre el editor. El original y la pista musical quedan separados cuando se seleccionó música.
4. Ajusta inicio, final, velocidad, filtro, exposición, calidez, volumen y formato. Exporta una versión a Fotos.
5. El botón de película en la pantalla principal abre la biblioteca de proyectos. También permite importar videos de Fotos.

## Formatos y límites

La salida vertical 9:16 se limita a 1920 píxeles de alto, 4:5 a 1350 y 1:1 a 1080. Se evita ampliar una fuente pequeña. El formato original se limita a 3840 píxeles en su lado mayor al exportar. El archivo fuente permanece intacto.

La cámara solicita estabilización nativa cuando está disponible. La exportación con filtros procesa los fotogramas mediante Core Image. El recorte social es centrado. El procesamiento de video no garantiza conservar HDR. Las canciones protegidas pueden impedir la importación.

## Prueba sintética

En macOS ejecuta `python3 tools/test_video_render.py`. Genera un clip y una pista de prueba, exporta con recorte y velocidad y comprueba duración, relación de aspecto y audio. Utiliza un filtro de identidad para aislar el compositor. La calidad del filtro real, el consumo y la estabilización requieren evaluación en iPhone.
