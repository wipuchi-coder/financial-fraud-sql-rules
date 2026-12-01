# Información sobre fraudes de la demostración sintética

PostgreSQL 16.16, semilla 42, 150,000 transacciones de 90 días UTC. Los montos de USD son brutos y excluyen cualquier recuperación de contracargo. Estos son resultados medidos a partir de una simulación. En esta semilla, todas las inyecciones de fraude etiquetadas utilizan el canal en línea, por lo que las comparaciones de canales reflejan el generador.

|Consulta|Salida medida|Interpretación|
| --- | --- | --- |
| Q1 · Velocidad | Hubo 226 alertas y 100 fraudes etiquetados. T000590 se marcó por una secuencia de 130 segundos, aunque era legítima. | La regla alerta desde el tercer evento de una ráfaga; las compras anteriores no se marcan retroactivamente. |
| Q2 · Importe | Hubo 5,116 alertas y 107 fraudes etiquetados. La transacción legítima T044361 fue de USD 197.18 frente a una media de USD 39.50 en los 20 eventos anteriores, con puntuación Z de 6.8797. | La puntuación Z es sensible a aumentos legítimos del gasto y excluye la transacción evaluada. |
|Q3 · Geografía|516 alertas, con 150 etiquetados como fraudes. El T001272 legítimo cambió el país del comerciante de GB a DE en 3,578 segundos.|El país del comerciante es un proxy de ubicación, especialmente para transacciones en línea.|
|Q4 · Exposición del canal|650 fraudes sobre 150,000 (0.4333%), por un total de USD 640,783.07. El canal Online concentró los 650 de 68,272 (0.9521%).|Los resultados del canal son generados por la simulación. Los totales del ROLLUP se concilian sin sumar los detalles y el subtotal.|
|Q5 · Concentración horaria|04:00 UTC tuvo la tasa más alta con 7.1882% (68 de 946). 02:00 UTC tenía USD 178,973.37 en fraude etiquetado.|La tasa por transacción y la proporción de todo el fraude son denominadores diferentes.|
| Q6 · Revisión de comercios | El comercio de viajes M0431 lideró la tasa: 3 de 99 transacciones (3.0303%), por USD 69.42. | Una tasa elevada puede representar un importe pequeño. El puesto sirve para priorizar la revisión, sin demostrar que haya fraude en el comercio. |
|Q7 · Concentración de pérdidas|82 de los 437 titulares de tarjetas afectados (18.76%) representaron el 80.4752% del valor bruto del fraude.|El denominador son los titulares de tarjetas afectados y se incluye la fila de cruce de umbral.|
| Q8 · Reglas combinadas | 350 TP, 5,486 FP, 300 FN y 143,864 TN. Precisión **5.9973%**, exhaustividad **53.8462%**. | La regla OR generó 5,836 alertas. La precisión limitada implica una carga de investigación alta. |

## Verificaciones cruzadas

- La serie horaria concilió 150,000 transacciones, 650 fraudes etiquetados y USD 640,783.07, lo que coincide con el total general ROLLUP. El análisis de Pareto por titular concilió el mismo valor del fraude con el centavo.
- La unión de ID de transacciones en Q1–Q3 coincidió con las 5,836 alertas Q8, incluidos los 350 verdaderos positivos. Las cuatro celdas de la matriz de confusión sumaban 150,000.
- La capa de preparación y el hecho coincidieron en USD 14,325,918.07 en valor de transacción bruto y USD 640,783.07 en valor de fraude, sin dimensiones faltantes ni duplicaciones por unión.
