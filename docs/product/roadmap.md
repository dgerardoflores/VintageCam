# Plan de producto de VintageCam

## Objetivo
Conseguir que el primer resultado sea atractivo y reproducible en iPhone y Android, con exportación confiable y una propuesta comercial validada.

## Forma de trabajo
Trabajar en dev, revisar el estado y preservar cambios ajenos. Ejecutar una unidad verificable por turno. Registrar avances, pruebas y bloqueos aquí. Las metas de rendimiento son iniciales y necesitan medición física. No publicar, cobrar ni desplegar a dispositivos automáticamente.

## P0 — Calidad y confianza

- [x] VC-01 Auditar motor iOS/Android y documentar diferencias reales entre vista previa y exportación. Entrega: matriz de funciones y pruebas reproducibles con recursos autorizados.
- [ ] VC-02 Crear pruebas de referencia compartidas con entradas sintéticas y fotos autorizadas. Entrega: comparación de color y tolerancias documentadas por plataforma, orientación y perfil.
- [ ] VC-03 Calibrar Vintage Original con parejas autorizadas separadas por escena para entrenamiento y validación. Entrega: informe de errores y candidata evaluable sin sustituir el perfil vigente sin revisión. Bloqueado si faltan parejas suficientes.
- [ ] VC-04 Mejorar piel y curvas de luces y sombras con límites adaptativos. Entrega: pruebas de regresión en piel, luces mixtas y escenas oscuras.
- [ ] VC-05 Refinar halación y grano según luminancia y escala. Entrega: comparación de vista previa y exportación a distintas resoluciones.
- [ ] VC-06 Definir cinco estilos insignia con parámetros compartidos. Entrega: perfiles versionados y pruebas cruzadas iOS/Android.
- [x] VC-07 Preparar protocolo de prueba ciega con orden aleatorio, empates y consentimiento. Entrega: herramienta o formulario local y criterios de decisión. La participación humana queda pendiente hasta contar con voluntarios.

## P1 — Experiencia premium

- [ ] VC-08 Auditar y simplificar el editor con foto protagonista, categorías y favoritos accesibles. Entrega: navegación probada en ambas plataformas.
- [ ] VC-09 Añadir o completar antes/después, deshacer y rehacer. Entrega: pruebas de estado y gestos.
- [ ] VC-10 Recuperar sesiones locales con original y parámetros de edición. Entrega: prueba de cierre y recuperación sin pérdida.
- [ ] VC-11 Recomendar tres estilos según escena con confianza limitada. Entrega: opción manual siempre disponible y evaluación de sugerencias.
- [ ] VC-12 Guardar copia en un toque con estados claros de progreso y error. Entrega: prueba de permisos y fallo de almacenamiento.

## P1 — Rendimiento y exportación

- [ ] VC-13 Medir línea base de apertura, edición, memoria y exportación en dispositivos disponibles. Entrega: tiempos p50 y p95, hardware y método documentados.
- [ ] VC-14 Implementar o completar ruta GPU Android con respaldo CPU y equivalencia visual. Entrega: pruebas comparativas y mediciones.
- [ ] VC-15 Añadir cámara filtrada Android cuando el hardware lo permita. Entrega: vista previa y captura coherentes con fallback.
- [ ] VC-16 Controlar memoria de fotos grandes y cancelación. Entrega: pruebas con imágenes grandes y presión de memoria.
- [ ] VC-17 Revisar exportación de resolución original, metadatos y HDR compatible. Entrega: matriz de formatos y avisos cuando sea SDR.

## P2 — Validación comercial

- [ ] VC-18 Definir eventos mínimos de analítica sin fotografías y consentimiento. Entrega: especificación y pruebas locales.
- [x] VC-19 Diseñar oferta gratuita y Pro y comparar hipótesis de precio. Entrega: protocolo de experimentos y cálculo de ingresos netos.
- [ ] VC-20 Preparar integración de compras de tienda en entorno de prueba. Entrega: restauración y estados de compra verificados antes de habilitar ventas.
- [ ] VC-21 Preparar materiales de lanzamiento con imágenes autorizadas y medición de adquisición. Entrega: guion, atribución y criterios para continuar.

## Puertas de decisión
Priorizar P0 antes de ampliar estilos. Medir en dispositivos físicos antes de prometer rendimiento. Revisar preferencia humana antes de afirmar superioridad. La sincronización opcional queda para después de validar uso recurrente y privacidad.

## Registro
- 2026-12-17 — Plan inicial creado. Pendiente auditar el estado real de cada tarea.
- 2026-12-17 — Inspección inicial de VC-01. iOS ya usa Core Image/Metal, Vision y opciones HEIF/HDR condicionadas. Android usa un renderizador CPU con LUT, halo reducido y grano por píxel. Su exportación actual es JPEG SDR y limita el tamaño según memoria. Pendiente verificar paridad visual, cámara y pruebas reproducibles antes de cerrar VC-01.

## Avance de implementación

- VC-01 completada con auditoría de código en ../research/engine-audit.md. Las mediciones físicas quedan en VC-02 y VC-13.
- VC-02 parcial. Herramienta de 24 LUT y 729 muestras sintéticas. Falta comparación de exportaciones reales entre plataformas.
- VC-03 pendiente de más parejas autorizadas e independientes.
- VC-04 parcial. Android incorpora análisis local de luminancia y protección cromática heurística limitada. Falta validar piel y escenas reales.
- VC-05 pendiente de evaluación visual y paridad de textura y halación.
- VC-06 parcial. Cinco identificadores versionados en references/flagship_profiles.json y comprobación de recursos. Falta validación óptica cruzada.
- VC-07 completada como herramienta local y protocolo. Falta reclutar participantes y analizar resultados.
- VC-08 y VC-09 parciales. Recomendaciones de escena, comparación y deshacer/rehacer en ambas plataformas. Android tiene pruebas unitarias de historial.
- VC-10 parcial. Copia local y recuperación de última sesión en ambas plataformas. Falta prueba de cierre forzado y recuperación en dispositivos.
- VC-11 parcial. Recomendaciones locales disponibles en ambas plataformas. Falta evaluación con usuarios.
- VC-12 parcial. Guardado directo Android con progreso y opciones separadas. Falta validar permisos y errores en dispositivos.
- VC-13 a VC-16 pendientes de medición física, GPU y cámara filtrada Android.
- VC-17 parcial. Android permite seleccionar metadatos EXIF y ubicación por separado para JPEG SDR. Falta prueba física de exportación y HDR Android.
- VC-18 parcial. Especificación de eventos en commercial-plan.md. Sin envío de analítica implementado.
- VC-19 completada como diseño de experimento y modelo económico local. Precios pendientes de validación comercial.
- VC-20 y VC-21 pendientes de integración de tiendas y materiales autorizados.

## Verificación de esta entrega

- Compilación iOS genérica sin firma mediante Xcode, exitosa.
- Compilación Android debug y pruebas unitarias, exitosas.
- Comprobación de LUT, estilos y modelo económico, exitosa.
- Sin pruebas físicas, comparaciones visuales humanas ni publicación.
