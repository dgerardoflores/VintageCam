# Desarrollo

Ejecuta los comandos desde la raíz del repositorio salvo cuando se indique otra carpeta.

## Pruebas

En macOS, las pruebas de reglas Swift usan las herramientas de línea de comandos de Xcode.

```bash
python3 tools/test_zoom_quality.py
python3 tools/test_composition.py
python3 tools/test_sharpness.py
python3 tools/test_capture_assistance.py
python3 tools/test_video_render.py
python3 tools/test_compare_competitors.py
python3 tools/test_revenue_model.py
```

Android

```bash
cd android
./gradlew :app:testDebugUnitTest :app:lintDebug
```

## Recursos opcionales

La herramienta de borrado necesita un modelo local. Consulta la [guía de eliminación](guides/object-removal.md) para prepararlo. Los pesos descargados y las fotos privadas deben permanecer fuera de Git.

Para calibrar el estilo original, consulta el [motor de imagen](research/image-engine.md). Las herramientas de calibración requieren dependencias Python adicionales.

## Cambios

Mantén los cambios de interfaz, procesamiento y persistencia separados cuando sea posible. Añade pruebas para las reglas modificadas y verifica ambas plataformas si cambia el resultado de una LUT compartida. Usa mensajes de commit descriptivos con tipo y alcance, por ejemplo `fix(android): bound preset cache`.
