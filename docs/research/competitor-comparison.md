# Comparación ciega con VSCO y Lightroom

## Preparación

Usa fotografías propias o autorizadas. Exporta cada escena desde VintageCam, VSCO y Lightroom con igual encuadre, resolución y espacio sRGB SDR. Define de antemano qué preset y ajustes usarás en cada app. Registra versiones, parámetros y fecha. Evalúa el flujo automático por separado de una edición manual experta.

Incluye retratos, piel bajo luces variadas, noche, paisajes y objetos. Reserva escenas nuevas para la evaluación final. Evita seleccionar únicamente resultados favorables.

Copia tools/competitor_manifest.example.json a una carpeta privada y cambia las rutas. Requiere macOS, Python 3.9 o posterior y las herramientas de línea de comandos de Xcode.

## Crear una sesión por participante

```bash
python3 tools/compare_competitors.py prepare /ruta/privada/manifest.json \
  --out /ruta/privada/sesion-p01 --key /ruta/privada/clave-p01.json --participant p01
```

Repite con un identificador anónimo distinto por persona. Abre index.html de cada sesión en un navegador. La carpeta contiene imágenes normalizadas y posiciones aleatorias. Comparte únicamente esa carpeta con el participante. Conserva las claves privadas fuera de ella. Cada persona descarga votes.csv al terminar. Para comparar detalle a resolución completa usa --max-side 0 en todas las sesiones. Por defecto se limita el lado mayor a 1600 píxeles.

La normalización elimina metadatos de origen y convierte a sRGB de 8 bits. Usa entradas SDR preparadas previamente. HDR y fidelidad de exportación requieren pruebas separadas.

## Analizar

```bash
python3 tools/compare_competitors.py report \
  --pair /ruta/privada/clave-p01.json /ruta/privada/votes-p01.csv \
  --pair /ruta/privada/clave-p02.json /ruta/privada/votes-p02.csv
```

El resultado separa VSCO y Lightroom. vintage_score asigna 1 a una victoria, 0,5 a un empate y 0 a una derrota. Los votos omitidos se excluyen. El intervalo es una aproximación bootstrap que remuestrea participantes y escenas. Con pocas observaciones es exploratorio y puede ser engañosamente estrecho.

Antes de evaluar, define una meta, por ejemplo una puntuación superior a 0,55 con intervalo compatible con una ventaja real. Revisa resultados por tipo de escena y documenta el tamaño de muestra, empates y limitaciones. Una preferencia observada describe esta muestra y estos ajustes.

No hay resultados reales de competidores incluidos. Las claves, fotografías y votos deben permanecer privados.
