# Eliminar objetos en iOS

VintageCam usa LaMa mediante Core ML para rellenar una selección pintada. La inferencia ocurre en el dispositivo. No se envían fotos a un servidor.

## Preparar el modelo

Desde la raíz del repositorio en el Mac:

```sh
python3 tools/fetch_lama.py
```

El script descarga una revisión fija y verifica SHA-256. Los pesos se guardan en `VintageCam/LocalModels/`, excluido de Git. Xcode compila y copia el modelo a la app cuando está presente. Una compilación sin el modelo conserva el editor, pero la herramienta de borrado indicará que falta instalarlo.

## Uso

Abre una foto, toca **Borrar IA**, pinta sobre el objeto, ajusta el pincel y pulsa **Eliminar con IA**. Revisa el resultado y toca **Aplicar**. La foto de la fototeca permanece intacta. El menú superior permite restaurar la imagen anterior a la última aplicación de borrado mientras siga abierta la sesión.

## Límites

La inferencia utiliza una región de 800 × 800 con contexto. Las selecciones grandes o detalles finos pueden requerir varias pasadas. El resultado se integra en la resolución de entrada hasta 24 megapíxeles. Esta herramienta genera una fuente SDR sin los metadatos originales. Se recomienda conservar la foto original. El modelo puede tardar y consumir memoria según el dispositivo.

La conversión y licencia se documentan en `THIRD_PARTY_LICENSES/`. La disponibilidad de aceleración Neural Engine depende del modelo y del dispositivo.
