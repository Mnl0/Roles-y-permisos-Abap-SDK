# Programa ABAP de Extracción y Carga de Baseline (`Z_BQ_MONITOR_BASELINE_SYNC`)

El archivo [`z_bq_monitor_baseline_sync.abap`](./z_bq_monitor_baseline_sync.abap) es un reporte ejecutable (`SE38` / `ADT`) diseñado para sistemas SAP S/4HANA o SAP ECC que ya cuentan con **ABAP SDK for Google Cloud** y **BigQuery Toolkit**.

Aprovecha la comunicación HTTPS/RFC y el **`Client Key`** ya configurado para la replicación, sin requerir llaves adicionales en SAP ni conectores externos.

---

## 1. ¿Qué hace exactamente el programa?

1. **Recibe las tablas SAP a monitorear** por tres vías (pueden combinarse):
   - **`P_MTKEY` (Recomendada — Integración directa con Data Transfer de BigQuery Toolkit):** Lee automáticamente `/GOOG/BQTR_TABLE` tomando el nombre de tabla desde la columna **`Ext Table Name`** (convirtiéndolo a mayúsculas para consultar en SAP incluso si fue escrito en minúsculas como en Cortex Framework). Incluye dos modos:
     - **`P_CNTEXT` (Por defecto):** Cuenta filas sobre la tabla física indicada en **`Ext Table Name`** (con respaldo automático hacia `SAP Datasource Name` si `Ext Table Name` fuera un alias personalizado en BigQuery).
     - **`P_CNTSRC`:** Cuenta filas sobre la Vista CDS / **`SAP Datasource Name`** (ideal cuando tus vistas CDS aplican filtros `WHERE`), pero guarda igualmente el resultado en el Baseline bajo el nombre de **`Ext Table Name`** para cruzar 1:1 con BigQuery.
     - *(Tip: Si ingresas `*` en `P_MTKEY`, leerá todas las tablas configuradas en `/GOOG/BQTR_TABLE`).*
   - **`S_TAB` (Select-Options manual):** Para ingresar tablas adicionales o rangos. *(Nota de SAP GUI: al pegar más de 9 tablas en "Selección múltiple", no uses `Ctrl+V` sobre la primera celda porque SAP GUI solo pega las 9 filas visibles en pantalla; haz clic en el ícono **"Importar del portapapeles" (`Shift+F12`)** abajo a la derecha de esa ventana).*
   - **`append_hardcoded_items` (Opcional en código):** Bloque listo por si alguna vez deseas fijar tablas directamente en código ABAP.
2. **Valida contra `DD02L` y contabiliza en SAP (`INT8`):**
   - Excluye estructuras sin base de datos (`INTTAB` / `APPEND`) evitando *short dumps*.
   - Usa enteros de 64 bits (`INT8`) para soportar tablas S/4HANA de miles de millones de registros (`ACDOCA` / `BSEG` > 2.1B filas).
   - Permite indicar un **mandante específico (`P_MANDT`)** que viene precargado con el mandante actual (`SY-MANDT`) y valida su existencia en `T000` (útil por ejemplo cuando desarrollas/ejecutas en `SE38` en el mandante `100` pero quieres contabilizar la data del mandante `300` sin escanear todos los mandantes).
3. **Crea el Dataset y la Tabla en BigQuery si no existen:**
   - Invoca `/GOOG/CL_BIGQUERY_V2->get_datasets` y, si retorna `404`, ejecuta `insert_datasets` creando `baseline_<cliente>` en la ubicación indicada (`US`, `southamerica-west1`, etc.).
   - Crea la tabla `replication_baseline` con el esquema exacto esperado por el Monitor (`table_name`, `expected_rows`, `sap_environment`, `sap_client`, `snapshot_date`, `updated_at`).
4. **Sincroniza mediante DML `MERGE` atómico (`query_jobs`):**
   - No utiliza el *Streaming Buffer* antiguo (`insertAll`), por lo que puedes re-ejecutar el programa cuantas veces quieras de forma inmediata sin duplicar filas ni sufrir bloqueos de 90 minutos.
   - Muestra el resultado en una grilla **ALV (`CL_SALV_TABLE`)** en ejecución interactiva o en el *Job Log / Spool* si se programa en fondo (`SM36`).

---

## 2. Permisos GCP necesarios en el `Client Key`

- **Caso A — Crear `baseline_<cliente>` en el mismo proyecto GCP donde replica BigQuery Toolkit:**
  - **No necesitas cambiar nada en IAM.** El `Client Key` usado por BigQuery Toolkit ya tiene `roles/bigquery.dataEditor` y `roles/bigquery.jobUser` en ese proyecto (deja `P_PROJ` vacío en la pantalla de selección y tomará automáticamente `lo_bq->gv_project_id`).
- **Caso B — Crear `baseline_<cliente>` directamente en `cortex-demo-384301`:**
  - Ingresa `cortex-demo-384301` en el parámetro `P_PROJ` y asegúrate de autorizar la Service Account de ese `Client Key` en `cortex-demo-384301` con:
    ```bash
    gcloud projects add-iam-policy-binding cortex-demo-384301 \
      --member="serviceAccount:SA_DEL_CLIENT_KEY@PROYECTO_SAP.iam.gserviceaccount.com" \
      --role="roles/bigquery.dataEditor"

    gcloud projects add-iam-policy-binding cortex-demo-384301 \
      --member="serviceAccount:SA_DEL_CLIENT_KEY@PROYECTO_SAP.iam.gserviceaccount.com" \
      --role="roles/bigquery.jobUser"
    ```

---

## 3. Instalación Rápida en SAP (`SE38` o Eclipse ADT)

1. Ingresa a la transacción **`SE38`**, escribe **`Z_BQ_MONITOR_BASELINE_SYNC`** y haz clic en **Crear**.
2. Atributos:
   - **Título:** `Sincronización de Baseline SAP hacia Google BigQuery`
   - **Tipo:** `Programa ejecutable` (`1`)
3. Pega el contenido íntegro de [`z_bq_monitor_baseline_sync.abap`](./z_bq_monitor_baseline_sync.abap), guarda y **Activa (`Ctrl+F3`)**.
4. *(Opcional — Etiquetas amigables en pantalla)* Ve al menú **Pasar a → Elementos de texto → Textos de selección** y configura:

| Nombre | Texto |
| :--- | :--- |
| `P_KEY` | `Client Key (ABAP SDK)` |
| `P_PROJ` | `Proyecto GCP Baseline` |
| `P_DSET` | `Dataset Baseline BigQuery` |
| `P_TABL` | `Tabla Baseline BigQuery` |
| `P_LOC` | `Ubicación Dataset (ej. US)` |
| `P_MTKEY` | `Mass Transfer Key (BQ Toolkit)` |
| `S_TAB` | `Tablas SAP adicionales` |
| `P_CNTEXT` | `Contar tabla de Ext Table Name` |
| `P_CNTSRC` | `Contar vista CDS Datasource` |
| `P_MANDT` | `Mandante a contabilizar` |
| `P_MERGE` | `Actualizar/Insertar (MERGE)` |
| `P_REPL` | `Reemplazar snapshot completo` |
| `P_TEST` | `Simulación local (sin BQ)` |

*(Y en **Símbolos de texto**: `B01` = `Conexión ABAP SDK y Destino BigQuery`, `B02` = `Selección de Tablas SAP`, `B03` = `Opciones de Conteo y Carga`).*
