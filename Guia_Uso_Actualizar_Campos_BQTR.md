# Guía Rápida: `ZGEN_BQTR_CAMPOS_TECNICOS` (Copia Simple de Nombres Técnicos en BigQuery Data Transfer)

Archivo fuente ABAP: [Actualizar_Campos_BQTR_Tecnicos.abap](file:///G:/Programas%20ABAP-SDK/Actualizar_Campos_BQTR_Tecnicos.abap)  
Programa sugerido en SAP (`SE38`): `ZGEN_BQTR_CAMPOS_TECNICOS`

---

## 1. ¿Qué hace exactamente esta versión simplificada?

Para garantizar **100% de compatibilidad con los tipos nativos del SDK** (`DATE`, `TIME`, `NUMERIC`, `INTEGER`, `STRING`, etc.), el flujo se divide de forma limpia y segura:

1. **Tú inicializas las tablas en `/GOOG/BQTR_SETTINGS`:** creas el Data Transfer, abres `@10@` (*Display Field*) en cada tabla y guardas para que el propio SDK de Google genere por defecto todos los campos y sus tipos internos reales en **`Ext Element` (`External Data Element`)**.
2. **El programa hace únicamente la tarea tediosa de copiar los nombres:** toma **`SAP Field Name`** y lo copia formateado en minúsculas (`DATE_FROM` $\rightarrow$ `date_from`, `/CWM/MENGE` $\rightarrow$ `cwm_menge`, `_DATAAGING` $\rightarrow$ `_dataaging`) hacia **`External field name`** (que es la columna física de `/GOOG/BQTR_FIELD` donde `/GOOG/BQTR_SETTINGS` guarda el `Temp Field Name`), **sin tocar jamás `Ext Element`, descripciones, flags ni `recordstamp` / `operation_flag`**.
3. **Checklist visual de tablas pendientes de abrir con `@10@`:** si olvidaste abrir `@10@` en alguna tabla de `/GOOG/BQTR_TABLE`, el ALV **no inventa filas**; simplemente te la marca en naranjo como **`FALTA ABRIR @10@`** para que sepas exactamente cuál te falta inicializar en `/GOOG/BQTR_SETTINGS`.

---

## 2. Paso a Paso Recomendado

1. **En `/GOOG/BQTR_SETTINGS`:**
   * Crea/abre tu Data Transfer, entra a `@10@` (*Display Field*) en tus vistas CDS para que el SDK cargue sus columnas y tipos por defecto, guarda y **sal del modo edición** (para liberar el bloqueo de `/GOOG/BQTR_FIELD`).
   * *(Nota: En tablas donde una versión anterior hubiera alterado `Ext Element`, como `ZCDS_MCH1`, borra sus columnas dentro de `@10@`, vuelve a entrar a `@10@` y guarda para restaurar sus tipos de fábrica).*
2. **En `SE38` (`ZGEN_BQTR_CAMPOS_TECNICOS`):**
   * Pega el código de [Actualizar_Campos_BQTR_Tecnicos.abap](file:///G:/Programas%20ABAP-SDK/Actualizar_Campos_BQTR_Tecnicos.abap) y activa con **`Ctrl+F3`**.
   * Elige tu Data Transfer con **`F4`** en `P_TRKEY` y ejecuta (`F8`) en **Modo Simulación** (por defecto).
3. **Probar primero en 1 sola tabla (ej. `ZCDS_MCH1`):**
   * Haz **doble clic en `Fuente SAP`** sobre `ZCDS_MCH1` para verificar las columnas y confirmar que `Ext.Elem.` se muestra como *No se modifica*.
   * Haz **doble clic en `Estado` o `Acción`** sobre `ZCDS_MCH1` y pulsa **`Copiar Nombres`**.
   * Verifica en `/GOOG/BQTR_SETTINGS` y probando su DTP que los nombres quedaron técnicos y los tipos (`DATE`, `TIME`, `NUMERIC`) replican sin error.
4. **Aplicar al resto de tablas inicializadas:**
   * Vuelve atrás (`F3`), marca **`Copiar Masivamente Nombres Técnicos en las tablas ya inicializadas`** en el **Bloque 4**, presiona **`F8`** y confirma.

---

## 3. Atajos de Doble Clic en el ALV

| Columna donde haces Doble Clic | Acción que ejecuta |
| :--- | :--- |
| **`Fuente SAP`** (`DATASOURCE`) | Muestra el detalle de columnas de esa tabla (`SAP Field`, `Ext Element` protegido, nombre actual y nuevo nombre técnico a copiar). |
| **`Estado` / `Acción` / `Pendientes`** | Copia y guarda los nombres técnicos **únicamente para esa tabla** en caliente. |
