# Vintage adaptativo

## Análisis

Se revisaron localmente las 12 fotos recibidas por AirDrop y las copias que se enviaron por Telegram. Se compararon vistas SDR de 720 píxeles de lado mayor, generadas con la misma ruta de vista previa de Core Image.

La mediana entre fotos del cambio medio de luminosidad CIELAB L* de las copias enviadas respecto a sus originales fue -11,6. La mediana del cambio medio de cromaticidad C* fue -8,9. Las copias se veían más apagadas en esta comparación. Estas cifras describen el cambio respecto al original, con la conversión SDR de la vista previa incluida. No miden el error frente a un resultado filtrado ideal. La representación HDR en una pantalla compatible puede ser distinta.

El procesamiento anterior tenía un problema de grano demostrado en la calibración previa. La interacción del procesamiento y el mapeo HDR a SDR puede contribuir al aspecto apagado de estas copias. La comparación no permite atribuir toda la diferencia a una única causa.

El filtro fijo calibrado redujo la diferencia respecto a los originales a una mediana de 8,1 ΔE76 por foto. El adaptativo dio 7,3 ΔE76. Esta medida indica cuánto cambia la imagen de entrada, y por sí sola no demuestra mayor fidelidad al estilo. En la pareja de referencia aportada, la mediana frente a la referencia se mantuvo en 5,5 ΔE76 con la misma alineación aproximada utilizada antes.

## Funcionamiento

Vintage original analiza una muestra pequeña de luminosidad y color, y utiliza Vision para detectar posibles rostros en el dispositivo. Reduce suavemente la intensidad de la tabla cuando la imagen ya es muy cálida, tiene poca luz o predomina el verde. Aplica una compensación pequeña de exposición y reduce el grano en escenas oscuras. La vista previa y la exportación comparten el perfil calculado al abrir la foto.

El selector «Adaptar a la foto» permite volver a la tabla fija. Los perfiles son aproximaciones basadas en señales de color y detección de rostros. No reconocen todas las escenas ni garantizan reproducir un filtro desconocido. Para mejorar la calibración conviene disponer de varias parejas originales y filtradas con diferentes iluminaciones.
