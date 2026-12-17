# Asistente de cámara en iOS

En Cámara, abre el botón de ajustes (deslizadores) y activa Guía de composición. Las sugerencias de zoom se pueden desactivar por separado. La guía está apagada inicialmente.

## Funcionamiento

Vision analiza la vista previa localmente. Prioriza rostros y, si no encuentra ninguno, intenta localizar una región de atención. Las reglas sugieren ajustes de encuadre y, para un solo rostro, pueden proponer un zoom disponible. Tocar la sugerencia aplica el zoom. El usuario mantiene el control de la cámara.

El análisis se limita a una solicitud simultánea y se intenta aproximadamente cada 0,8 segundos. Se requieren dos resultados consecutivos iguales para mostrar una indicación. Después de cambiar el zoom se pausa la guía dos segundos. La guía no se incorpora a la foto.

## Límites

Las reglas son heurísticas. Una región de atención puede no coincidir con el sujeto deseado. El sistema no determina una posición tridimensional óptima ni garantiza calidad profesional. La sugerencia de zoom usa opciones disponibles de la cámara y puede incluir recorte digital. El nivel existente sigue funcionando por separado.

## Verificación

Ejecutar `python3 tools/test_composition.py` en macOS comprueba reglas con cajas sintéticas. Compilar el esquema VintageCam para iOS verifica la integración. Quedan pendientes pruebas físicas con retratos, grupos, luz escasa y orientación horizontal, además de medir latencia, batería y preferencias de encuadre con usuarios. La versión Android aún no incorpora esta guía.
