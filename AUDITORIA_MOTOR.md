# Auditoría del motor

## Estado observado

| Área | iOS | Android |
|---|---|---|
| Color | Core Image en espacio lineal Display P3 extendido, LUT en sRGB lineal | LUT RGB16 en sRGB lineal, interpolación CPU |
| Vintage original | LUT calibrada con una pareja, adaptación Vision opcional | Misma tabla cuantizada, adaptación heurística limitada |
| Grano | Textura multiescala con máscara tonal | Ruido determinista por píxel según luminancia |
| Halación | Desenfoque Core Image en estilos compatibles | Máscara reducida y desenfoque CPU |
| Cámara | Vista previa filtrada | CameraX con vista previa sin filtro |
| Exportación | JPEG SDR y HEIF con HDR condicionado | JPEG SDR, límite de memoria |
| Metadatos | Opciones de conservación y ubicación | Lista limitada de datos EXIF opcionales y ubicación separada |
| Sesiones | Copia privada local y receta recuperable | Copia privada local y receta recuperable |

La coincidencia de las tablas no garantiza igualdad de imágenes finales. La gestión de color, adaptación, textura, óptica y codificación difieren. Las pruebas en dispositivos físicos y la evaluación humana siguen pendientes.

## Comprobación de tablas

```bash
python3 tools/check_color_reference.py
```

Verifica tamaño de 24 tablas, valores finitos de la referencia original y cuantización RGB16. Compara también 729 muestras interpoladas. Las unidades de error son valores RGB lineales normalizados. Esta prueba no mide el resultado completo de Core Image ni de Android.

## Verificación de plataformas

```bash
xcodebuild -project VintageCam.xcodeproj -scheme VintageCam \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug
```

Para la siguiente etapa, exportar la misma carta de colores y escenas autorizadas en ambos dispositivos. Comparar en sRGB SDR con igual orientación, dimensiones e intensidad. Registrar diferencias por parche, percentiles y ejemplos visuales. Evaluar grano y halación por separado.
