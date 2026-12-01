> 🌐 **Idioma / Language:** [🇪🇸 Español](README.md) | [🇺🇸 English](README.en.md)

# Detección de anomalías y fraude financiero basada en reglas en SQL

Un proyecto de portafolio en PostgreSQL 16 inspirado en el [conjunto de datos público de detección de fraude con tarjetas de crédito](https://www.kaggle.com/datasets/mlg-ulb/creditcardfraud). Demuestra cómo un equipo de investigación puede convertir secuencias de transacciones en señales de revisión y evaluar el equilibrio entre detección y volumen de alertas. La demostración reproducible contiene 150,000 transacciones sintéticas durante 90 días UTC, generadas con la semilla 42.

## Problema empresarial y arquitectura.

Los motores de reglas necesitan un orden de eventos claro, un contexto coherente y etiquetas de evaluación confiables. La canalización carga datos con psycopg COPY en una transacción, valida las claves relacionales y crea un esquema en estrella para generar informes. La preparación limpia el texto de la ubicación y agrega la hora de transacción UTC, la utilización del límite de crédito y la relación entre el país del titular y el del comercio.

```mermaid
erDiagram
    dim_date ||..o{ fact_transactions : "dates"
    dim_cardholder ||..o{ fact_transactions : "makes"
    dim_merchant ||..o{ fact_transactions : "receives"

    dim_date {
        int date_key PK
        date full_date
        int year
        int month
        int day_of_week
        boolean is_weekend
    }
    dim_cardholder {
        varchar cardholder_id PK
        int account_age_days
        text tenure_tier
        text home_country
        text home_city
        varchar risk_segment
        numeric credit_limit
    }
    dim_merchant {
        varchar merchant_id PK
        text merchant_name
        text merchant_category
        text country
        text city
        boolean is_high_risk_mcc
    }
    fact_transactions {
        varchar transaction_id PK
        int date_key FK
        varchar cardholder_id FK
        varchar merchant_id FK
        timestamptz tx_timestamp
        int tx_hour
        varchar channel
        numeric amount
        numeric credit_utilization_pct
        boolean is_cross_border
        boolean is_fraud
        numeric fraud_amount
    }
```

El diagrama muestra claves lógicas para las vistas. Las restricciones físicas se definen en el [esquema relacional](docs/erd.md). Los hechos tienen granularidad de transacción y utilizan una moneda de informe. Las reglas temporales desempatan marcas de tiempo iguales mediante el ID de transacción para lograr reproducibilidad. La regla del importe en ventana móvil utiliza al menos cinco eventos anteriores y excluye el importe actual; La validación de la producción histórica necesitaría una clave de orden de eventos y una conjunto de prueba separado por fecha. Las etiquetas de fraude se evalúan después de la puntuación de las reglas. El país del comerciante es un indicador de la ubicación, y el monto del fraude etiquetado es la exposición bruta antes de las recuperaciones.

## Reconciliación

|Control PostgreSQL|Resultado verificado|
| --- | ---: |
|Titulares de tarjetas/comerciantes| 5,000 / 1,200 |
|Filas de hechos antes y después de todas las uniones de dimensiones| 150,000 / 150,000 |
|Dimensiones faltantes/transacciones duplicadas| 0 / 0 |
|Valor bruto en preparación y tabla de hechos|USD 14,325,918.07 cada uno|
|Valor del fraude etiquetado en preparación y tabla de hechos|USD 640,783.07 cada uno|
|Transacciones fraudulentas etiquetadas| 650 (0.4333%) |

Las comprobaciones de [carga](sql/checks/02_mock_counts.sql) y [reconciliación](sql/checks/03_reconciliation.sql) generan un error si falla un control.

## Hallazgos clave

|Análisis|Resultado observado en la simulación|
| --- | --- |
|Q1 · Velocidad|226 alertas con 100 fraudes etiquetados.|
|Q2 · Cantidad|5,116 alertas con 107 etiquetados como fraudes.|
|Q3 · Geografía|516 alertas con 150 fraudes etiquetados.|
| Q4 · Canal y categoría | El canal Online concentró los 650 fraudes en 68,272 transacciones, con una tasa de 0.9521%. |
|Q5 · Horas UTC|04:00 UTC tuvo la tasa más alta, 7.1882%, mientras que 02:00 UTC tuvo USD 178,973.37 en fraude etiquetado.|
|Q6 · Clasificación de comerciantes|El comerciante M0431 ocupó el primer lugar por tasa, con 3 fraudes en 99 transacciones (3.0303%).|
| Q7 · Concentración de pérdidas | 82 de 437 titulares afectados (18.76%) aportaron 80.4752% del valor del fraude. |
| Q8 · Reglas combinadas | 350 TP, 5,486 FP, 300 FN y 143,864 TN. **Precisión 5.9973%, exhaustividad 53.8462%.** |

Todas las inyecciones de fraude sintético usan el canal Online, por lo que el resultado del canal refleja el generador. Las transacciones legítimas parecidas a fraudes y los casos positivos fuera de las firmas diseñadas impiden que la evaluación de la regla sea una coincidencia perfecta. Estas métricas describen la simulación y el rendimiento en producción sigue sin medirse. Consulte los [ejemplos medidos](docs/insights_summary.md) y las [ocho consultas](sql/04_business_queries.sql).

## Ajuste de rendimiento SQL

Una evaluación inicial de las ocho consultas seleccionó Q8, Q2 y Q3. El benchmark muestra la mediana del tiempo de ejecución después de un calentamiento y tres ejecuciones cronometradas por fase en PostgreSQL 16.16. Los tipos de escaneo se refieren a la tabla de transacciones.

|Consulta|Línea base · Seq Scan|Sólo índices · Index Only Scan|Consulta reescrita + índices · Index Only Scan|Reducción|
| --- | ---: | ---: | ---: | ---: |
|Q2 · Puntuación Z en ventana móvil| 523.958 ms | 355.809 ms | 326.575 ms | 37.67% |
|Q3 · Cambios de país| 416.109 ms | 299.684 ms | 165.071 ms | 60.33% |
|Q8 · Reglas combinadas| 940.022 ms | 905.686 ms | 746.344 ms | 20.60% |

El índice de cobertura cronológica proporciona un orden de ventana determinista y elimina la E/S temporal en estos planes. Las reescrituras eliminan las uniones que las reglas no necesitan y reutilizan una búsqueda memorizada de comerciantes para la geografía. Q3 y Q8 intercambian más aciertos en caché compartida por eliminar el ordenamiento que usaba disco temporal; el benchmark principal registró cero bloques compartidos leídos en la caché precalentada. Una agregación separada dedicada únicamente al fraude utilizó el índice parcial. El [script de referencia](sql/05_performance.sql) registra los búferes medidos y utiliza `EXCEPT ALL` bidireccional para comparar los resultados. Recrea sólo los dos índices que posee; ejecútelo en la demostración local.

## Inicio rápido (3 comandos)

Ejecútelo desde la raíz del repositorio con Docker Compose v2, Python 3 y un volumen de proyecto nuevo. Las instrucciones del shell funcionan en macOS, Linux y WSL.

```sh
docker compose up -d --wait
sh scripts/bootstrap.sh
docker compose exec -T db psql -X -U fraud -d fraud -v ON_ERROR_STOP=1 -f - < sql/04_business_queries.sql
```

Bootstrap crea un entorno virtual, instala psycopg, aplica el esquema, carga los datos simulados y crea las vistas. PostgreSQL escucha en `127.0.0.1:5435`. Exporte `POSTGRES_PORT` y `POSTGRES_PASSWORD` antes del inicio si cambia los valores predeterminados. `docker compose down` detiene el servicio y conserva el volumen con nombre.

Ejecute los controles y el benchmark en la demostración cargada:

```sh
for file in sql/checks/02_mock_counts.sql sql/checks/03_reconciliation.sql sql/05_performance.sql; do
  docker compose exec -T db psql -X -U fraud -d fraud -v ON_ERROR_STOP=1 -f - < "$file" || break
done
```

### Importación de CSV

Después de aplicar el esquema a una base de datos nueva e instalar `requirements.txt`, ejecute `python scripts/load_data.py --csv`. Coloque `cardholders.csv`, `merchants.csv` y `transactions.csv` en `data/raw/` o pase `--raw-dir`. Utilice UTF-8 y los nombres de las columnas de destino como encabezados. Proporcione transacciones y límites de crédito en una moneda de informe y utilice marcas de tiempo con una compensación UTC explícita. Aplique después los scripts SQL de preparación y del modelo dimensional después de la importación. Para una base de datos independiente, utilice `DATABASE_URL`.

El archivo público anonimizado carece de las claves del titular de la tarjeta y del comerciante y de los campos de ubicación necesarios según estas reglas. El modo CSV espera extractos enriquecidos con esas columnas. El repositorio no incluye datos financieros sin procesar.
