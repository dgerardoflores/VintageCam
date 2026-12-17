# Validación comercial de VintageCam

## Oferta inicial para probar

Gratis incluye tres estilos completos, comparación y exportación básica. Pro propone colecciones adicionales, recetas guardadas y edición por lotes cuando esté implementada. Mantener las funciones gratuitas actuales hasta validar la oferta. No activar cobros sin configurar y probar las tiendas.

## Experimentos

1. Medir la proporción de nuevos usuarios que guarda su primera foto en 24 horas.
2. Comparar recomendaciones de escena con orden fijo, asignando aleatoriamente por instalación con consentimiento.
3. Probar precios locales para Pro anual y una compra de colección. Mostrar condiciones y restauración de compras con claridad.
4. Medir conversión a pago, reembolsos y retención por cohorte durante al menos 30 días. Definir tamaño muestral antes del experimento.

## Eventos propuestos

Registrar solo con consentimiento y sin fotos, nombres de archivo, ubicación ni identificadores publicitarios.

| Evento | Propiedades mínimas |
|---|---|
| first_edit | plataforma, versión |
| export_success | formato, rango de resolución |
| export_failure | categoría de error |
| style_selected | identificador de estilo |
| paywall_view | variante del experimento |
| purchase_verified | producto, plataforma |

Las compras deben validarse con las APIs de la tienda. Evitar registrar un pago solo porque se abrió la pantalla de compra. La analítica remota y la integración de compras aún requieren implementación y configuración.

## Modelo de contribución

Ingresos netos estimados = compras × precio × (1 − comisión) × (1 − tasa de devolución).
Contribución = ingresos netos − adquisición − infraestructura − soporte.

Ejemplo ilustrativo con 10.000 instalaciones, conversión del 2 %, precio de US$24,99, comisión del 15 % y devoluciones del 3 % resulta en aproximadamente US$4.121 antes de impuestos y costos. Verificar condiciones reales de tienda, moneda y región.

## Criterio de decisión

Ampliar inversión cuando la contribución por cohorte sea positiva y la retención sostenga la oferta. Evitar extrapolar cifras iniciales con muestras pequeñas.

## Comparación de precios propuesta

Probar US$24,99 y US$29,99 anuales en mercados comparables, con asignación aleatoria cuando sea viable. Evaluar contribución por instalación, retención y devoluciones. Son precios hipotéticos y requieren validación local.

```bash
python3 tools/revenue_model.py --installs 10000 --conversion .02 --price 24.99 --acquisition 1000
python3 -m unittest discover -s tools -p 'test_revenue_model.py'
```
