# Guía Rápida: `ZGEN_BQTR_POST_REPL_BW` (Automatización Post-Generación BW en `RSA1` y `RSPC`)

Archivo fuente ABAP: [Post_Config_Artefactos_BW_BQ.abap](file:///G:/Programas%20ABAP-SDK/Post_Config_Artefactos_BW_BQ.abap)  
Programa sugerido en SAP (`SE38`): `ZGEN_BQTR_POST_REPL_BW`

---

## 1. ¿Qué automatiza este programa?

Después de ejecutar **`ZGOOG_R_BQTR_GEN_REPL_OBJECTS`** (con *Enable Streaming* marcado y *Activate Process Chain* desmarcado para no planificar las cadenas en DEV), este programa descubre automáticamente toda la cadena de objetos BW por cada una de las ~150 tablas (`RSDS` $\rightarrow$ `TRFN` + `Start Routine` $\rightarrow$ `ADSO` $\rightarrow$ `DTP Delta` / `DTP Full` $\rightarrow$ `Cadena RSPC`) y ejecuta los **4 pasos manuales en el orden exacto de dependencias**:

1. **Paso 1 — Fuente de Datos (`RSDS` $\rightarrow$ pestaña *Campos*):**
   * Revisa todas las columnas de filtro/clasificación de campos en `RSDSSEGFD` (`SELECTION`, `SELOPTS` como el valor `7`, y la última columna `SELTYPE` / `FDTYPE` cuyo dominio marca **`Campo de idioma`** en tablas con `SPRAS`/`LANG`), además del indicador `LANGUDEPFL` de la cabecera `RSDS`.
   * Si encuentra filtro pendiente, limpia todas esas columnas en blanco/inicial, guarda y activa la `RSDS` en una sub-sesión limpia (**antes** de activar la transformación).
2. **Paso 2 — Transformación (`TRFN`):**
   * Activa la transformación existente (`CL_RSTRAN_TRFN` en sub-sesión limpia con respaldo a `RSDG_TRFN_ACTIVATE`), verifica que quede en estado activo (`OBJVERS = 'A'` sin marca `INA` en `RSTRAN`) y alinea el paquete `TADIR` de sus rutinas (`ROUT`).
3. **Paso 3 — DTP Full (`DTPA`, `UPDMODE = 'F'`):**
   * Verifica si ya existe un DTP `Full` entre esa `RSDS` y ese `ADSO` (para no duplicar).
   * Si solo existe el DTP `Delta`, crea, guarda y activa el **DTP `Full`** con extracción directa del sistema fuente sin PSA.
4. **Paso 4 — Cadena de Procesos (`RSPC`):**
   * Activa la cadena de procesos (`M` $\rightarrow$ `A` vía `CL_RSPC_CHAIN->ACTIVATE` con `I_NOPLAN = 'X'`) **sin planificarla ni disparar jobs** en `SM37`.

---

## 2. Flujo de Uso Recomendado (Seguro y Gradual)

1. **Crear y activar en `SE38`:**
   * Crea el reporte ejecutable **`ZGEN_BQTR_POST_REPL_BW`**, pega el contenido de [Post_Config_Artefactos_BW_BQ.abap](file:///G:/Programas%20ABAP-SDK/Post_Config_Artefactos_BW_BQ.abap) y activa con **`Ctrl+F3`** (no requiere configurar *Text Elements*).
2. **Abrir el Tablero de Diagnóstico y Control (por defecto):**
   * Elige tu **`Data Transfer`** con **`F4`** en `P_TRKEY` (o filtra por rango de ADSO en `S_ADSO`, ej. `Z*`) y presiona **`F8`**.
   * Verás una fila por cada tabla con semáforos por celda: qué `RSDS` tienen filtro (`7` / `Campo de idioma`), qué `TRFN` están activas en verde o inactivas en rojo, si falta crear el `DTP Full`, y qué cadenas `RSPC` están en `INACTIVA (M)`.
3. **Ejecutar acciones puntuales por celda con Doble Clic (recomendado):**
   * Haz **doble clic directamente en la celda de la acción** que necesites ejecutar para esa tabla (por ejemplo: primero `1.FiltroDS`, si tienes que tocar manualmente la rutina lo haces en `RSA1` o activas directo en `Est.TRFN`, luego `3.DTP Full` y `Est.Cadena`).
   * *Nota:* Si ya tenías abierta una fuente `RSDS` en otra ventana de `RSA1`, sal y vuelve a entrar a la `RSDS` para refrescar el caché visual de `RSA1`.
4. **Ejecución Masiva (opcional):**
   * Si deseas procesar en lote los pasos marcados en el **Bloque 2** sobre todas las filas pendientes, selecciona **`Ejecutar Automatización Masiva`** en el **Bloque 4**, presiona **`F8`** y confirma.

---

## 3. Atajos de Doble Clic por Celda en el ALV

Ya no se dispara el flujo completo al hacer doble clic en cualquier parte de la fila; cada columna ejecuta únicamente su acción puntual y actualiza en vivo el estado y las tareas restantes de esa tabla:

| Columna donde haces Doble Clic | Acción puntual que ejecuta |
| :--- | :--- |
| **`1.FiltroDS` (`1.Filtro RSDS`)** | Elimina el filtro en la pestaña *Campos* de la `RSDS`, la guarda y la activa (y refresca si la `TRFN` pasó a `INACTIVA`). |
| **`Est.TRFN` (`Estado TRFN`)** | Activa únicamente la Transformación (`TRFN`) y alinea el `TADIR` de sus rutinas. |
| **`3.DTP Full` / `Est.Full`** | Crea, guarda y activa el **DTP Full** (extracción directa sin PSA) para ese ADSO. |
| **`Est.Cadena` (`Estado Cadena RSPC`)** | Activa la cadena de procesos en `RSPC` (versión `'A'`) **sin planificarla ni levantar jobs** en `SM37`. |
| **`2.Transf.` / `StartRout.`** | Muestra en pantalla el código ABAP actual de la *Start Routine* en `RSAABAP`. |
