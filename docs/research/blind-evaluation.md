# Evaluación ciega de fotografía

Usar únicamente imágenes autorizadas. Preparar versiones de la misma escena con igual encuadre y resolución. Copiar tools/blind_review.example.json fuera del repositorio y ajustar las rutas relativas al manifiesto. Crear una página por participante con semilla diferente.

```bash
python3 tools/blind_review.py create /ruta/manifest.json /ruta/review.html --seed 17
python3 tools/blind_review.py summarize /ruta/votes.csv
```

Abrir la página local en un navegador. El botón de consentimiento precede a la evaluación. Las opciones A y B cambian de posición aleatoriamente. El CSV exportado identifica la versión real del manifiesto. Guardar cada CSV con un identificador anónimo de participante.

La herramienta produce recuentos descriptivos. Para una decisión comercial, separar escenas de calibración y validación, analizar empates y estimar intervalos de confianza considerando participantes y escenas repetidas. No publicar fotografías privadas ni manifiestos con rutas personales.
