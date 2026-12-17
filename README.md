# Vintage Cam

App nativa de iPhone en SwiftUI para seleccionar una foto, elegir entre 13 filtros con vista previa y guardar una copia JPEG sin añadir marcos. El original permanece intacto.

## Abrir en Xcode

1. Abre `VintageCam.xcodeproj` en Xcode 26 o posterior.
2. En el target VintageCam, abre Signing & Capabilities y selecciona tu Team.
3. Conecta el iPhone, desbloquéalo y acepta Confiar si aparece.
4. Selecciona el iPhone como destino y pulsa Run. Puede ser necesario activar el modo de desarrollador en el iPhone.

Requiere iOS 17 o posterior. El identificador de paquete es `com.gerardoflores.vintagecam`. Cámbialo si tu equipo de firma lo necesita.

## Versión 3.0

- Core Image con GPU Metal, espacio de trabajo lineal extendido y caché de intermediarios desactivada.
- Vista previa reducida sin codificar JPEG en cada ajuste. La exportación usa las dimensiones de entrada.
- HEIF de 10 bits para HDR compatible y HEIF SDR o JPEG SDR como alternativas.
- Control para conservar campos de cámara y fecha, con ubicación GPS desactivada por defecto.
- Estilo Sin filtro. Con formato idéntico y todos los metadatos permitidos, una imagen sin cambios se copia sin recodificar.
- Procesamiento local. No se envían fotos a servidores.

La edición crea una foto fija. No conserva componentes Live Photo, profundidad ni notas privadas de la cámara. Los metadatos disponibles dependen de lo que entregue la fototeca.

## Uso

Selecciona una foto, elige un estilo en la galería de miniaturas, ajusta la intensidad y pulsa Guardar copia en Fotos. La app solicita permiso para añadir fotos cuando guardas por primera vez. La opción Comparar antes y después permite arrastrar la línea divisoria.

El filtro se ejecuta en el dispositivo. HEIF conserva HDR cuando la entrada y el codificador lo permiten. JPEG se exporta en SDR. Los campos de ubicación requieren activación explícita. No se eliminan marcos presentes en la imagen de entrada.

## Compilar por terminal

```bash
xcodebuild -project VintageCam.xcodeproj -scheme VintageCam -sdk iphoneos CODE_SIGNING_ALLOWED=NO build
```

Esta compilación sin firma sirve para verificar el código. Para instalar en un iPhone, configura la firma automática en Xcode y usa Run.

Consulta [TENDENCIAS.md](TENDENCIAS.md) para conocer los estilos y las fuentes de inspiración.
## Versión 4.0

El estilo favorito Vintage original usa una tabla de color 3D calibrada a partir de una pareja de referencia. Se conserva el encuadre de entrada y no se añade marco. La tabla se ejecuta en Core Image con el contexto Metal existente. El grano ahora se mezcla con baja opacidad.

La calibración aproxima la referencia. Una sola pareja no determina el algoritmo original ni permite garantizar coincidencia en otras escenas. Las luces HDR fuera del rango de la tabla se extrapolan y pueden requerir revisión visual.

### Recalibración

El script `tools/calibrate_vintage.py` requiere Python con numpy, Pillow, scipy y opencv-python-headless. Recibe la foto de entrada, la referencia filtrada y la ruta de salida de la tabla. La máscara del script excluye el marco de esta referencia concreta. Revisa sus límites para otras referencias.

```bash
OPENBLAS_NUM_THREADS=1 python3 tools/calibrate_vintage.py entrada.jpg referencia.jpg VintageCam/VintageReference.lut
```

Las fotos privadas de calibración no forman parte del repositorio. La tabla es RGBA Float32 lineal, de 33 puntos por eje, con el canal rojo como eje rápido.

## Versión 5.0

La interfaz organiza la edición alrededor de una vista previa amplia. Los controles se agrupan en Filtros, Ajustes y Salida. La barra superior permite cambiar la foto y guardar una copia desde cualquier panel. La comparación se activa sobre la foto y admite arrastrar el divisor. Los favoritos y estilos guardados se gestionan desde el panel de filtros.

## Versión 6.0

Vintage original incorpora adaptación local a la iluminación, el color y la detección de rostros. La opción «Adaptar a la foto» permite desactivarla. La vista previa y la exportación usan el mismo perfil.

Consulta [ANALISIS_ADAPTATIVO.md](ANALISIS_ADAPTATIVO.md) para ver las pruebas con las copias AirDrop y sus limitaciones.
