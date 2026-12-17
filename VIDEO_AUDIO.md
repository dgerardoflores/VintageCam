# Video y audio en iOS

La cámara solicita mezclar el audio de otras aplicaciones durante la captura de fotos. Al pulsar el botón de video se elige solo micrófono, solo música o música más micrófono.

Para música se selecciona una pista sin protección desde la biblioteca del iPhone o desde Archivos. La grabación con micrófono solicita permiso al sistema. La música seleccionada se incorpora al archivo exportado. En la mezcla se reduce su volumen al 35 % y el del micrófono al 80 %. El video se guarda en Fotos con permiso de escritura.

## Límites

iOS no ofrece a la app una captura general del audio de otras aplicaciones. Las pistas protegidas, incluidas muchas canciones de suscripción, pueden no estar disponibles. Se requiere una pista accesible y autorización para usarla. Para evitar que el micrófono recoja también la música del altavoz, se recomienda usar auriculares.

La grabación de video usa la salida nativa de AVFoundation. Los filtros de foto todavía no se aplican al archivo de video. La reproducción, el enrutamiento y la mezcla requieren pruebas en un iPhone real.
