# Motor de imagen y verificación

## Alcance

La base mantiene los 24 estilos existentes. Los cinco perfiles prioritarios usan los identificadores de `references/flagship_profiles.json`. Los nombres visibles existentes se conservan para no romper recetas guardadas. Son aproximaciones digitales inspiradas en película. No representan caracterizaciones físicas certificadas.

## Color adaptativo v1

Las LUT base son cubos 33³ con rojo como eje rápido, en sRGB lineal. La entrada iOS se procesa con Core Image en Display P3 lineal extendido y la conversión de la LUT declara sRGB lineal. Android decodifica a sRGB de 8 bits y convierte a lineal para interpolar.

La muestra de escena estima la mediana de luminancia codificada y la media de rojo menos azul. Los pesos de oscuridad, luz y calidez usan smoothstep y se cuantizan a ocho pasos. `AdaptiveCube` y `ColorLut.adapted` transforman los valores de salida de la LUT con la misma fórmula. La intensidad de adaptación es menor para Vintage Original. Los canales fuera de gama se comprimen hacia la luminancia. Se conservan límites y cachés acotadas. La adaptación es analítica y aún no es un modelo entrenado.

iOS detecta rostros y máscaras con Vision. Android usa FaceDetector cuando está disponible y máscaras elípticas suaves con selección cromática. La detección puede fallar, especialmente en perfiles o poca luz. La protección no sustituye una segmentación de piel validada.

## Óptica y textura

La halación usa extracción de altas luces y dispersión a dos escalas. iOS usa desenfoques de Core Image y Android aproximaciones de caja sobre una muestra reducida. Las diferencias de radio, muestreo y composición todavía requieren medición en dispositivos. La referencia Vintage conserva la ausencia de halo deliberadamente.

El grano usa una tesela determinista y dos escalas. Su respuesta depende de luminancia. Las coordenadas se escalan con el tamaño de salida. La mezcla de Core Image y la mezcla Android tienen diferencias de implementación. La visualización reducida puede perder textura por remuestreo.

## Ruta GPU

iOS reutiliza un CIContext respaldado por Metal cuando está disponible. Android intenta un pase de LUT mediante OpenGL ES 3 para imágenes opacas ARGB_8888 de hasta 4 megapíxeles. El resto de efectos sigue en CPU. El pase vuelve a CPU si el dispositivo o la imagen no lo admiten. La lectura GPU intermedia es de 8 bits y puede introducir pequeñas diferencias frente al render CPU. Se debe comprobar orientación, color, estabilidad y coste en hardware real antes de activar esta ruta en una distribución comercial.

Las exportaciones Android siguen siendo JPEG SDR. HEIF y HDR requieren una ruta de codificación y metadatos específica aún pendiente. iOS conserva sus opciones JPEG/HEIF y HDR condicionado a compatibilidad.

## Calibración

Instalar las dependencias Python de calibración (NumPy, SciPy, Pillow y OpenCV). Preparar pares autorizados con el formato de `tools/vintage_pairs.example.json`. Ejecutar:

```sh
python3 tools/calibrate_vintage_multi.py pares.json candidato.lut --baseline VintageCam/Filters/Resources/VintageReference.lut
```

El script alinea mediante SIFT y homografía, rechaza coincidencias insuficientes, excluye bordes claros conectados al contorno y admite un recorte manual normalizado. Los bordes con textura pueden requerir recorte manual. Reserva el último par para validar ΔE76 y luego reajusta con todos los pares si supera la referencia. El archivo candidato no sustituye automáticamente la LUT de producción. Para una evaluación final independiente, reservar además escenas completas fuera de ese manifiesto. Una pareja aislada no identifica de forma única el filtro original.

Para incorporar una LUT aprobada, revisar su formato y licencia, sustituir `VintageCam/Filters/Resources/VintageReference.lut` y regenerar las LUT Android con `python3 tools/export_android_luts.py`. Revisar visualmente los resultados antes de distribuir.

## Pruebas

```sh
python3 tools/check_color_reference.py
python3 tools/check_adaptive_parity.py
python3 tools/check_flagship_profiles.py
python3 -m unittest discover -s tools -p 'test_*.py'
xcodebuild -project VintageCam.xcodeproj -scheme VintageCam -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
cd android && ./gradlew :app:testDebugUnitTest :app:assembleDebug
```

La comprobación de LUT compara tablas e interpolación, no imágenes finales. La revisión automática usa cambios de clipping, saturación y detalle como señales heurísticas. iOS puede complementar con Vision. Android reduce la intensidad si detecta problemas y utiliza la intensidad revisada al exportar.

## Validación pendiente

1. Medir tiempos p50/p95 y memoria máxima en teléfonos físicos, con fotos de 12 y 48 MP, temperatura estable y modo ahorro desactivado.
2. Exportar la misma carta y escenas en ambas plataformas, normalizar a sRGB SDR y comparar ΔE00, percentiles, recorte, orientación y textura. Comparar GPU contra CPU por separado.
3. Reunir pares autorizados de retratos, noche, interiores y exteriores con diversidad de piel e iluminación.
4. Aplicar el protocolo de `blind-evaluation.md` frente a VSCO y Lightroom, con orden aleatorio, escenas reservadas y condiciones equivalentes. Registrar intervalos de confianza.
5. Validar licencias de datos y código antes de incorporarlos. El código IPOL de grano se publica bajo GPL-3.0-or-later. Esta implementación no incorpora ese código.

Referencias de diseño: [tesis Montmea](https://www.ens-louis-lumiere.fr/wp-content/uploads/2024/02/ENSLL_PHOTO_MONTMEA_2023-Francais-Fev.pdf), [Newson et al.](https://www.ipol.im/pub/art/2017/192/), [Zeng et al.](https://arxiv.org/abs/2009.14468), [Wang et al.](https://openaccess.thecvf.com/content/ICCV2021/papers/Wang_Real-Time_Image_Enhancer_via_Learnable_Spatial-Aware_3D_Lookup_Tables_ICCV_2021_paper.pdf) y [MIT-Adobe FiveK](https://data.csail.mit.edu/graphics/fivek/). No se han incorporado sus conjuntos de datos al producto.

## Resultado de verificación de desarrollo

Se compiló iOS para dispositivo genérico sin firma y Android en modo debug. Pasaron las pruebas unitarias Android y la comprobación de 729 parches de la LUT original. El vector analítico adaptativo se comprobó en Swift y Kotlin con tolerancias numéricas. Una prueba sintética de tres pares verificó que el calibrador genera un candidato y mejora ΔE76 en el par reservado. Estos resultados no miden preferencia visual ni rendimiento en teléfonos.

El umbral suave de iOS usa una API de Core Image actualmente marcada como obsoleta, con una ruta de respaldo basada en filtros. Conviene migrarlo a un kernel Metal compilado y validar su funcionamiento en dispositivos.

## Verificación visual contra una referencia real

La revisión dentro de la app detecta problemas técnicos. La fidelidad del estilo requiere referencias externas y evaluación visual. Para medir una pareja alineable en macOS, instalar NumPy, OpenCV y Pillow y ejecutar

```sh
python3 tools/verify_filter_render.py original.jpg referencia.jpg salida-nueva \
  --style originalVintage --crop 0.0488 0.0477 0.9475 0.8287
```

El recorte normalizado es opcional y se ajusta a cada marco. Se generan PNG del motor iOS, una comparación visual y un informe JSON con ΔE76 medio y p90 en regiones alineadas de bajo gradiente. El cálculo reduce el peso de grano y bordes. Revisar también la imagen completa. Una homografía puede fallar si hay cambios geométricos o contenido generado.

Para regresiones, añadir `--baseline resultado-anterior.png --max-regression 0.5` y, si corresponde, `--max-mean 8`. Los umbrales son decisiones del conjunto de referencia. El comando devuelve error si se exceden. Las imágenes se procesan localmente y no se incorporan al repositorio. La medición cubre el motor iOS en macOS. La paridad visual del dispositivo y Android requiere exportaciones reales adicionales.

Vintage Original conserva su LUT calibrada y desactiva la adaptación automática de color, exposición y piel hasta disponer de varias parejas reales validadas. Los otros estilos mantienen su comportamiento adaptativo.
