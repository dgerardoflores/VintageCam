# Asistente de cámara en iOS

En Cámara, abre el botón de ajustes (deslizadores) y activa Guía de composición. Las sugerencias de zoom se pueden desactivar por separado. La guía está apagada inicialmente.

## Funcionamiento

Vision analiza la vista previa localmente. Prioriza rostros y, si no encuentra ninguno, intenta localizar una región de atención. Las reglas sugieren ajustes de encuadre y, para un solo rostro, pueden proponer un zoom disponible. Tocar la sugerencia aplica el zoom. El usuario mantiene el control de la cámara.

El análisis se limita a una solicitud simultánea y se intenta aproximadamente cada 0,8 segundos. Se requieren dos resultados consecutivos iguales para mostrar una indicación. Después de cambiar el zoom se pausa la guía dos segundos. La guía no se incorpora a la foto.

## Límites

Las reglas son heurísticas. Una región de atención puede no coincidir con el sujeto deseado. El sistema no determina una posición tridimensional óptima ni garantiza calidad profesional. La sugerencia de zoom usa opciones disponibles de la cámara y puede incluir recorte digital. El nivel existente sigue funcionando por separado.

## Verificación

Ejecutar `python3 tools/test_composition.py` en macOS comprueba reglas con cajas sintéticas. Compilar el esquema VintageCam para iOS verifica la integración. Quedan pendientes pruebas físicas con retratos, grupos, luz escasa y orientación horizontal, además de medir latencia, batería y preferencias de encuadre con usuarios. La versión Android aún no incorpora esta guía.

## Iluminación, ojos y ráfaga

En los ajustes del asistente puedes controlar la guía de iluminación, el aviso de ojos cerrados y la ráfaga inteligente.

- La guía compara la luminancia estimada de los rostros con la escena y sugiere buscar luz frontal cuando detecta oscuridad persistente.
- El aviso de ojos utiliza los puntos faciales de Vision después del disparo. Si hay indicios de ojos cerrados, ofrece revisar, repetir o conservar la foto.
- La ráfaga opcional toma hasta tres fotos sin flash. Evalúa nitidez y ojos, selecciona la mejor y ofrece alternativas si la toma elegida requiere revisión.

La estimación puede fallar con rostros pequeños, gafas, perfiles, luz de color o poco contraste. Los umbrales necesitan calibración con fotografías reales y diversas condiciones.

Pruebas de reglas en macOS: `python3 tools/test_capture_assistance.py`.
