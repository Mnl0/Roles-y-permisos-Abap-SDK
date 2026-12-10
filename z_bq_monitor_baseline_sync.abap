*&---------------------------------------------------------------------*
*& Report Z_BQ_MONITOR_BASELINE_SYNC  (o ZCOUNTBQ en SE38)
*&---------------------------------------------------------------------*
*& Propósito:
*&   Obtiene el conteo exacto de registros (COUNT(*)) para las tablas
*&   SAP S/4HANA / ECC replicadas hacia BigQuery, leyendo directamente
*&   la columna "Ext Table Name" configurada en BigQuery Data Transfer
*&   (/GOOG/BQTR_TABLE mediante P_MTKEY) y/o un listado manual (S_TAB).
*&   Crea automáticamente el dataset (ej. baseline_<cliente>) y la tabla
*&   de Baseline en Google BigQuery si no existen, y sincroniza los
*&   conteos (MERGE) reutilizando el Client Key del ABAP SDK.
*&
*& Textos de selección sugeridos en SE38 (Pasar a -> Elementos de texto):
*&   P_KEY    : Client Key (ABAP SDK)
*&   P_PROJ   : Proyecto GCP Baseline (vacío=Key)
*&   P_DSET   : Dataset Baseline BigQuery
*&   P_TABL   : Tabla Baseline BigQuery
*&   P_LOC    : Ubicación Dataset (US, etc.)
*&   P_MTKEY  : Mass Transfer Key (Data Transfer)
*&   S_TAB    : Tablas SAP adicionales/manuales
*&   P_CNTEXT : Contar tabla de Ext Table Name
*&   P_CNTSRC : Contar vista SAP Datasource (CDS)
*&   P_MANDT  : Mandante a contar (def=actual)
*&   P_MERGE  : Actualizar/Insertar (MERGE)
*&   P_REPL   : Reemplazar snapshot completo
*&   P_TEST   : Simulación local (sin BQ)
*&---------------------------------------------------------------------*
REPORT z_bq_monitor_baseline_sync MESSAGE-ID 00.

TABLES: dd02l.

*----------------------------------------------------------------------*
* Pantalla de Selección
*----------------------------------------------------------------------*
SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE TEXT-b01.
  PARAMETERS:
    p_key  TYPE /goog/keyname OBLIGATORY,
    p_proj TYPE c LENGTH 64 LOWER CASE,
    p_dset TYPE c LENGTH 100 LOWER CASE OBLIGATORY DEFAULT 'baseline_cliente',
    p_tabl TYPE c LENGTH 100 LOWER CASE OBLIGATORY DEFAULT 'replication_baseline',
    p_loc  TYPE c LENGTH 40 LOWER CASE OBLIGATORY DEFAULT 'US'.
SELECTION-SCREEN END OF BLOCK b1.

SELECTION-SCREEN BEGIN OF BLOCK b2 WITH FRAME TITLE TEXT-b02.
  PARAMETERS:
    p_mtkey  TYPE c LENGTH 40.
  SELECT-OPTIONS:
    s_tab    FOR dd02l-tabname.
  PARAMETERS:
    p_cntext RADIOBUTTON GROUP grp2 DEFAULT 'X',
    p_cntsrc RADIOBUTTON GROUP grp2.
SELECTION-SCREEN END OF BLOCK b2.

SELECTION-SCREEN BEGIN OF BLOCK b3 WITH FRAME TITLE TEXT-b03.
  PARAMETERS:
    p_mandt TYPE mandt DEFAULT sy-mandt,
    p_merge RADIOBUTTON GROUP grp1 DEFAULT 'X',
    p_repl  RADIOBUTTON GROUP grp1,
    p_test  AS CHECKBOX DEFAULT ' '.
SELECTION-SCREEN END OF BLOCK b3.

*----------------------------------------------------------------------*
* Tipos locales para procesamiento y reporte ALV
*----------------------------------------------------------------------*
TYPES:
  BEGIN OF ty_work_item,
    bq_table_name TYPE c LENGTH 64, " Nombre destino en BigQuery (Ext Table Name)
    sap_count_obj TYPE c LENGTH 40, " Objeto primario a contar en SAP
    alt_count_obj TYPE c LENGTH 40, " Objeto alternativo (SAP Datasource / CDS)
    origin_info   TYPE c LENGTH 60, " Trazabilidad de origen (BQT / S_TAB / Hardcode)
  END OF ty_work_item,
  tt_work_items TYPE STANDARD TABLE OF ty_work_item WITH DEFAULT KEY,

  BEGIN OF ty_baseline_row,
    table_name      TYPE c LENGTH 64,
    sap_source_used TYPE c LENGTH 40,
    expected_rows   TYPE int8,
    sap_environment TYPE c LENGTH 10,
    sap_client      TYPE c LENGTH 10,
    snapshot_date   TYPE datum,
    table_category  TYPE tabclass,
    sync_status     TYPE c LENGTH 30,
    message         TYPE c LENGTH 255,
  END OF ty_baseline_row,
  tt_baseline_rows TYPE STANDARD TABLE OF ty_baseline_row WITH DEFAULT KEY,

  BEGIN OF ty_dd02l_info,
    tabname  TYPE dd02l-tabname,
    tabclass TYPE dd02l-tabclass,
    clidep   TYPE dd02l-clidep,
  END OF ty_dd02l_info,
  tt_dd02l_info TYPE HASHED TABLE OF ty_dd02l_info WITH UNIQUE KEY tabname,

  tt_str_list   TYPE STANDARD TABLE OF string WITH DEFAULT KEY,
  tt_idx_list   TYPE STANDARD TABLE OF i WITH DEFAULT KEY.

*----------------------------------------------------------------------*
* Clase local de aplicación
*----------------------------------------------------------------------*
CLASS lcl_baseline_sync DEFINITION FINAL.
  PUBLIC SECTION.
    METHODS run.

  PRIVATE SECTION.
    CONSTANTS:
      c_batch_size TYPE i VALUE 200.

    DATA:
      mt_worklist   TYPE tt_work_items,
      mt_results    TYPE tt_baseline_rows,
      mv_mandt      TYPE mandt,
      mv_bq_project TYPE string,
      mv_bq_dataset TYPE string,
      mv_bq_table   TYPE string,
      mv_bq_loc     TYPE string.

    METHODS normalize_identifiers
      RETURNING
        VALUE(rv_ok) TYPE abap_bool.

    METHODS build_worklist.

    METHODS append_bqt_items.

    METHODS append_select_option_items.

    METHODS append_hardcoded_items.

    METHODS add_work_item
      IMPORTING
        iv_bq_table  TYPE clike
        iv_sap_obj   TYPE clike
        iv_alt_obj   TYPE clike OPTIONAL
        iv_origin    TYPE clike OPTIONAL.

    METHODS count_sap_rows.

    METHODS execute_single_count
      IMPORTING
        iv_obj       TYPE clike
        iv_in_dd02l  TYPE abap_bool
        iv_clidep    TYPE dd02l-clidep
      EXPORTING
        ev_count     TYPE int8
        ev_err_msg   TYPE string
      RETURNING
        VALUE(rv_ok) TYPE abap_bool.

    METHODS sync_to_bigquery
      RAISING
        /goog/cx_sdk.

    METHODS ensure_dataset_exists
      IMPORTING
        io_bq        TYPE REF TO /goog/cl_bigquery_v2
      RETURNING
        VALUE(rv_ok) TYPE abap_bool
      RAISING
        /goog/cx_sdk.

    METHODS ensure_table_ddl
      IMPORTING
        io_bq        TYPE REF TO /goog/cl_bigquery_v2
        iv_replace   TYPE abap_bool
      RETURNING
        VALUE(rv_ok) TYPE abap_bool
      RAISING
        /goog/cx_sdk.

    METHODS execute_merge_batches
      IMPORTING
        io_bq        TYPE REF TO /goog/cl_bigquery_v2
      RETURNING
        VALUE(rv_ok) TYPE abap_bool
      RAISING
        /goog/cx_sdk.

    METHODS flush_merge_batch
      IMPORTING
        io_bq            TYPE REF TO /goog/cl_bigquery_v2
        iv_full_table    TYPE string
        it_union_selects TYPE tt_str_list
        it_batch_indices TYPE tt_idx_list
      RETURNING
        VALUE(rv_ok)     TYPE abap_bool
      RAISING
        /goog/cx_sdk.

    METHODS run_bq_sql
      IMPORTING
        io_bq        TYPE REF TO /goog/cl_bigquery_v2
        iv_sql       TYPE string
      EXPORTING
        ev_err_msg   TYPE string
      RETURNING
        VALUE(rv_ok) TYPE abap_bool
      RAISING
        /goog/cx_sdk.

    METHODS format_sdk_error
      IMPORTING
        iv_ret_code   TYPE i
        iv_err_text   TYPE string
        is_err_resp   TYPE any
      RETURNING
        VALUE(rv_msg) TYPE string.

    METHODS escape_sql_literal
      IMPORTING
        iv_val        TYPE clike
      RETURNING
        VALUE(rv_out) TYPE string.

    METHODS display_output.

    METHODS set_alv_col_text
      IMPORTING
        io_cols   TYPE REF TO cl_salv_columns_table
        iv_col    TYPE lvc_fname
        iv_short  TYPE scrtext_s
        iv_medium TYPE scrtext_m
        iv_long   TYPE scrtext_l.
ENDCLASS.

CLASS lcl_baseline_sync IMPLEMENTATION.

  METHOD run.
    IF normalize_identifiers( ) <> abap_true.
      RETURN.
    ENDIF.

    IF mv_bq_dataset IS INITIAL OR mv_bq_table IS INITIAL.
      MESSAGE 'El Dataset y la Tabla de Baseline en BigQuery son obligatorios.' TYPE 'I' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    build_worklist( ).

    IF mt_worklist IS INITIAL AND mt_results IS INITIAL.
      MESSAGE 'Ingrese un Mass Transfer Key en P_MTKEY o tablas en S_TAB (o defina tablas fijas en append_hardcoded_items).' TYPE 'I' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    IF mt_worklist IS NOT INITIAL.
      count_sap_rows( ).
    ENDIF.

    IF p_test = abap_true.
      LOOP AT mt_results ASSIGNING FIELD-SYMBOL(<ls_sim>) WHERE sync_status = 'CONTADO_OK'.
        <ls_sim>-sync_status = 'SIMULACION_LOCAL'.
        <ls_sim>-message     = 'Modo simulación activo (no enviado a BigQuery).'.
      ENDLOOP.
    ELSE.
      TRY.
          sync_to_bigquery( ).
        CATCH /goog/cx_sdk INTO DATA(lx_sdk).
          DATA(lv_sdk_msg) = lx_sdk->get_text( ).
          LOOP AT mt_results ASSIGNING FIELD-SYMBOL(<ls_err>) WHERE sync_status = 'CONTADO_OK'.
            <ls_err>-sync_status = 'ERROR_SDK'.
            <ls_err>-message     = lv_sdk_msg.
          ENDLOOP.
          MESSAGE lv_sdk_msg TYPE 'I' DISPLAY LIKE 'E'.
      ENDTRY.
    ENDIF.

    display_output( ).
  ENDMETHOD.

  METHOD normalize_identifiers.
    rv_ok = abap_false.

    IF p_mandt IS NOT INITIAL.
      mv_mandt = p_mandt.
    ELSE.
      mv_mandt = sy-mandt.
    ENDIF.

    " Validar que el mandante indicado exista en T000 para evitar conteos en cero por error de tipeo
    SELECT SINGLE mandt
      FROM t000
      WHERE mandt = @mv_mandt
      INTO @DATA(lv_valid_mandt).
    IF sy-subrc <> 0.
      MESSAGE |El mandante '{ mv_mandt }' no existe en el sistema SAP (tabla T000).| TYPE 'I' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    mv_bq_project = condense( val = CONV string( p_proj ) ).
    mv_bq_dataset = condense( val = CONV string( p_dset ) ).
    mv_bq_table   = condense( val = CONV string( p_tabl ) ).
    mv_bq_loc     = condense( val = CONV string( p_loc ) ).

    " BigQuery solo admite letras, números y guiones bajos (_) en datasets y tablas
    REPLACE ALL OCCURRENCES OF '-' IN mv_bq_dataset WITH '_'.
    REPLACE ALL OCCURRENCES OF '-' IN mv_bq_table   WITH '_'.

    IF mv_bq_loc IS INITIAL.
      mv_bq_loc = 'US'.
    ENDIF.

    rv_ok = abap_true.
  ENDMETHOD.

  METHOD build_worklist.
    CLEAR: mt_worklist, mt_results.

    " 1. Extraer desde BigQuery Toolkit Data Transfer (/GOOG/BQTR_TABLE -> columna Ext Table Name)
    IF p_mtkey IS NOT INITIAL.
      append_bqt_items( ).
    ENDIF.

    " 2. Agregar tablas ingresadas manualmente por pantalla en S_TAB
    IF s_tab[] IS NOT INITIAL.
      append_select_option_items( ).
    ENDIF.

    " 3. Agregar tablas fijas opcionales (solo si se definieron en append_hardcoded_items)
    append_hardcoded_items( ).
  ENDMETHOD.

  METHOD append_bqt_items.
    " Detecta dinámicamente la estructura real de /GOOG/BQTR_TABLE (o /GOOG/BQ_TABLE)
    " en DD03L + DD04T para identificar con exactitud:
    "   - Columna Mass Transfer Key
    "   - Columna "Ext Table Name" (nombre de la tabla en SAP / BigQuery)
    "   - Columna "SAP Datasource Name" (nombre de la Vista CDS o fuente de extracción)
    DATA lv_bqt_tab TYPE tabname.

    SELECT SINGLE tabname
      FROM dd02l
      WHERE tabname  = '/GOOG/BQTR_TABLE'
        AND as4local = 'A'
      INTO @lv_bqt_tab.

    IF sy-subrc <> 0.
      SELECT SINGLE tabname
        FROM dd02l
        WHERE tabname  = '/GOOG/BQ_TABLE'
          AND as4local = 'A'
        INTO @lv_bqt_tab.
    ENDIF.

    IF lv_bqt_tab IS INITIAL.
      MESSAGE 'No se encontró la tabla /GOOG/BQTR_TABLE de BigQuery Toolkit en DD02L.' TYPE 'S' DISPLAY LIKE 'W'.
      RETURN.
    ENDIF.

    SELECT fieldname, keyflag, position, rollname
      FROM dd03l
      WHERE tabname    = @lv_bqt_tab
        AND as4local   = 'A'
        AND fieldname <> 'MANDT'
        AND fieldname NOT LIKE '.%'
      ORDER BY position
      INTO TABLE @DATA(lt_dd03l).

    IF lt_dd03l IS INITIAL.
      RETURN.
    ENDIF.

    TYPES: BEGIN OF ty_dd04t_txt,
             rollname  TYPE rollname,
             ddtext    TYPE as4text,
             scrtext_m TYPE scrtext_m,
             scrtext_l TYPE scrtext_l,
           END OF ty_dd04t_txt.
    DATA lt_dd04t TYPE STANDARD TABLE OF ty_dd04t_txt WITH DEFAULT KEY.

    SELECT rollname, ddtext, scrtext_m, scrtext_l
      FROM dd04t
      FOR ALL ENTRIES IN @lt_dd03l
      WHERE rollname = @lt_dd03l-rollname
        AND as4local = 'A'
      INTO TABLE @lt_dd04t.

    DATA lv_key_col TYPE fieldname.
    DATA lv_ext_col TYPE fieldname.
    DATA lv_src_col TYPE fieldname.

    LOOP AT lt_dd03l INTO DATA(ls_f).
      DATA(lv_fn)   = to_upper( condense( val = CONV string( ls_f-fieldname ) ) ).
      DATA(lv_roll) = to_upper( condense( val = CONV string( ls_f-rollname ) ) ).
      DATA(lv_meta) = |{ lv_fn } { lv_roll }|.

      LOOP AT lt_dd04t INTO DATA(ls_txt) WHERE rollname = ls_f-rollname.
        lv_meta = |{ lv_meta } { to_upper( ls_txt-scrtext_m ) } { to_upper( ls_txt-scrtext_l ) } { to_upper( ls_txt-ddtext ) }|.
      ENDLOOP.

      " 1) Identificar columna Mass Transfer Key
      IF lv_key_col IS INITIAL.
        IF lv_fn = 'MASS_TR_KEY' OR lv_fn = 'TR_KEY' OR lv_fn = 'MT_KEY' OR
           lv_fn = 'MT_ID'       OR lv_fn = 'TRANSFER_KEY' OR
           lv_fn CS 'TR_KEY'     OR lv_meta CS 'TRANSFER KEY'.
          lv_key_col = ls_f-fieldname.
          CONTINUE.
        ENDIF.
      ENDIF.

      " 2) Identificar columna "Ext Table Name" (External Table Name)
      IF lv_ext_col IS INITIAL AND ls_f-fieldname <> lv_key_col.
        IF lv_fn = 'EXT_TABLE'      OR lv_fn = 'EXT_TABNAME'    OR
           lv_fn = 'EXT_TABLE_NAME' OR lv_fn = 'EXT_TAB'        OR
           lv_fn = 'EXT_TAB_NAME'   OR lv_fn = 'EXTERNAL_TABLE' OR
           lv_fn = 'EXT_NAME'       OR lv_fn = 'TARGET_TABLE'   OR
           lv_fn CP 'EXT*TAB*'      OR lv_fn CP 'EXT*NAME*'     OR
           lv_meta CS 'EXT TABLE'   OR lv_meta CS 'EXTERNAL TABLE' OR
           lv_meta CS 'EXT. TABLE'.
          lv_ext_col = ls_f-fieldname.
          CONTINUE.
        ENDIF.
      ENDIF.

      " 3) Identificar columna "SAP Datasource Name"
      IF lv_src_col IS INITIAL AND ls_f-fieldname <> lv_key_col AND ls_f-fieldname <> lv_ext_col.
        IF lv_fn = 'DATA_SOURCE'    OR lv_fn = 'DATASOURCE'     OR
           lv_fn = 'SOURCENAME'     OR lv_fn = 'SOURCE_NAME'    OR
           lv_fn = 'SAP_DATASOURCE' OR lv_fn = 'TABNAME'        OR
           lv_fn CS 'SOURCE'        OR lv_meta CS 'DATASOURCE'  OR
           lv_meta CS 'DATA SOURCE'.
          lv_src_col = ls_f-fieldname.
          CONTINUE.
        ENDIF.
      ENDIF.
    ENDLOOP.

    " Fallbacks posicionales sobre la clave primaria si algún data element no tenía textos
    IF lv_key_col IS INITIAL.
      LOOP AT lt_dd03l INTO ls_f WHERE keyflag = abap_true.
        lv_key_col = ls_f-fieldname.
        EXIT.
      ENDLOOP.
    ENDIF.

    IF lv_src_col IS INITIAL.
      LOOP AT lt_dd03l INTO ls_f WHERE keyflag = abap_true AND fieldname <> lv_key_col.
        lv_src_col = ls_f-fieldname.
        EXIT.
      ENDLOOP.
    ENDIF.

    IF lv_key_col IS INITIAL OR ( lv_ext_col IS INITIAL AND lv_src_col IS INITIAL ).
      MESSAGE |No fue posible determinar las columnas de tabla en { lv_bqt_tab }.| TYPE 'S' DISPLAY LIKE 'W'.
      RETURN.
    ENDIF.

    DATA lr_bqt_data TYPE REF TO data.
    FIELD-SYMBOLS <lt_bqt_rows> TYPE STANDARD TABLE.

    CREATE DATA lr_bqt_data TYPE STANDARD TABLE OF (lv_bqt_tab).
    ASSIGN lr_bqt_data->* TO <lt_bqt_rows>.

    DATA(lv_mtkey_clean) = condense( val = CONV string( p_mtkey ) ).
    REPLACE ALL OCCURRENCES OF '''' IN lv_mtkey_clean WITH ''''''.

    TRY.
        IF lv_mtkey_clean = '*'.
          IF mv_mandt <> sy-mandt.
            SELECT *
              FROM (lv_bqt_tab)
              USING CLIENT @mv_mandt
              INTO TABLE @<lt_bqt_rows>.
          ENDIF.
          IF <lt_bqt_rows> IS INITIAL.
            SELECT *
              FROM (lv_bqt_tab)
              INTO TABLE @<lt_bqt_rows>.
          ENDIF.
        ELSE.
          DATA(lv_where) = |{ lv_key_col } = '{ lv_mtkey_clean }'|.
          IF mv_mandt <> sy-mandt.
            SELECT *
              FROM (lv_bqt_tab)
              USING CLIENT @mv_mandt
              WHERE (lv_where)
              INTO TABLE @<lt_bqt_rows>.
          ENDIF.
          IF <lt_bqt_rows> IS INITIAL.
            SELECT *
              FROM (lv_bqt_tab)
              WHERE (lv_where)
              INTO TABLE @<lt_bqt_rows>.
          ENDIF.
        ENDIF.
      CATCH cx_root INTO DATA(lx_bqt).
        MESSAGE lx_bqt->get_text( ) TYPE 'S' DISPLAY LIKE 'W'.
        RETURN.
    ENDTRY.

    IF <lt_bqt_rows> IS INITIAL.
      MESSAGE |No se hallaron registros en { lv_bqt_tab } para Mass Transfer Key '{ lv_mtkey_clean }'.| TYPE 'S' DISPLAY LIKE 'W'.
      RETURN.
    ENDIF.

    LOOP AT <lt_bqt_rows> ASSIGNING FIELD-SYMBOL(<ls_bqt>).
      DATA lv_ext_val TYPE string.
      DATA lv_src_val TYPE string.
      CLEAR: lv_ext_val, lv_src_val.

      IF lv_ext_col IS NOT INITIAL.
        ASSIGN COMPONENT lv_ext_col OF STRUCTURE <ls_bqt> TO FIELD-SYMBOL(<fs_ext>).
        IF sy-subrc = 0.
          lv_ext_val = to_upper( condense( val = CONV string( <fs_ext> ) ) ).
        ENDIF.
      ENDIF.

      IF lv_src_col IS NOT INITIAL.
        ASSIGN COMPONENT lv_src_col OF STRUCTURE <ls_bqt> TO FIELD-SYMBOL(<fs_src>).
        IF sy-subrc = 0.
          lv_src_val = to_upper( condense( val = CONV string( <fs_src> ) ) ).
        ENDIF.
      ENDIF.

      " El nombre de tabla para el Baseline es siempre Ext Table Name (o SAP Datasource si Ext está vacío)
      DATA(lv_bq_name) = COND string(
        WHEN lv_ext_val IS NOT INITIAL THEN lv_ext_val
        ELSE lv_src_val
      ).

      IF lv_bq_name IS INITIAL.
        CONTINUE.
      ENDIF.

      " Determinar qué objeto contar en SAP según el radiobutton elegido:
      " - p_cntext ('X' por defecto): Cuenta directamente la tabla indicada en Ext Table Name
      "   (y deja SAP Datasource Name como respaldo automático si Ext Table Name fuera un alias puro de BQ).
      " - p_cntsrc: Cuenta sobre SAP Datasource Name (útil si el CDS View tiene filtros WHERE),
      "   pero guarda el resultado bajo el nombre de Ext Table Name.
      IF p_cntsrc = abap_true AND lv_src_val IS NOT INITIAL.
        add_work_item(
          iv_bq_table = lv_bq_name
          iv_sap_obj  = lv_src_val
          iv_alt_obj  = lv_ext_val
          iv_origin   = |BQT ({ lv_ext_col }<-{ lv_src_col })|
        ).
      ELSE.
        add_work_item(
          iv_bq_table = lv_bq_name
          iv_sap_obj  = lv_bq_name
          iv_alt_obj  = lv_src_val
          iv_origin   = |BQT ({ lv_ext_col })|
        ).
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD append_select_option_items.
    SELECT DISTINCT tabname
      FROM dd02l
      WHERE tabname  IN @s_tab
        AND as4local  = 'A'
      ORDER BY tabname
      INTO TABLE @DATA(lt_dd02l_tabs).

    LOOP AT lt_dd02l_tabs INTO DATA(ls_tab).
      add_work_item(
        iv_bq_table = ls_tab-tabname
        iv_sap_obj  = ls_tab-tabname
        iv_origin   = 'S_TAB (DD02L)'
      ).
    ENDLOOP.

    " Si en S_TAB ingresaron valores individuales (SIGN='I', OPTION='EQ') que no están en DD02L
    " (ej. una CDS View Entity moderna o un nombre inexistente), incluirlos para evaluarlos en count_sap_rows.
    LOOP AT s_tab INTO DATA(ls_rng) WHERE sign = 'I' AND option = 'EQ' AND low IS NOT INITIAL.
      READ TABLE lt_dd02l_tabs WITH KEY tabname = ls_rng-low TRANSPORTING NO FIELDS.
      IF sy-subrc <> 0.
        add_work_item(
          iv_bq_table = ls_rng-low
          iv_sap_obj  = ls_rng-low
          iv_origin   = 'S_TAB (Directo)'
        ).
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD append_hardcoded_items.
    " Opcional: Si en algún caso deseas fijar tablas por código sin usar P_MTKEY ni S_TAB,
    " basta con descomentar y listar los nombres aquí:
    DATA lt_fixed_tables TYPE tt_str_list.
*   lt_fixed_tables = VALUE #(
*     ( `MARA` )
*     ( `MARC` )
*     ( `MARD` )
*     ( `VBAK` )
*     ( `VBAP` )
*     ( `BKPF` )
*     ( `BSEG` )
*     ( `ACDOCA` )
*   ).

    LOOP AT lt_fixed_tables INTO DATA(lv_fixed) WHERE table_line IS NOT INITIAL.
      DATA(lv_up) = to_upper( condense( val = lv_fixed ) ).
      add_work_item(
        iv_bq_table = lv_up
        iv_sap_obj  = lv_up
        iv_origin   = 'Hardcoded'
      ).
    ENDLOOP.
  ENDMETHOD.

  METHOD add_work_item.
    DATA lv_bq_clean TYPE c LENGTH 64.
    lv_bq_clean = to_upper( condense( val = CONV string( iv_bq_table ) ) ).
    IF lv_bq_clean IS INITIAL.
      RETURN.
    ENDIF.

    READ TABLE mt_worklist WITH KEY bq_table_name = lv_bq_clean TRANSPORTING NO FIELDS.
    IF sy-subrc = 0.
      RETURN.
    ENDIF.

    APPEND VALUE ty_work_item(
      bq_table_name = lv_bq_clean
      sap_count_obj = to_upper( condense( val = CONV string( iv_sap_obj ) ) )
      alt_count_obj = to_upper( condense( val = CONV string( iv_alt_obj ) ) )
      origin_info   = iv_origin
    ) TO mt_worklist.
  ENDMETHOD.

  METHOD count_sap_rows.
    DATA lt_dd02l       TYPE tt_dd02l_info.
    DATA lt_lookup_tabs TYPE RANGE OF tabname.

    LOOP AT mt_worklist INTO DATA(ls_w).
      IF ls_w-sap_count_obj IS NOT INITIAL.
        APPEND VALUE #( sign = 'I' option = 'EQ' low = ls_w-sap_count_obj(30) ) TO lt_lookup_tabs.
      ENDIF.
      IF ls_w-alt_count_obj IS NOT INITIAL.
        APPEND VALUE #( sign = 'I' option = 'EQ' low = ls_w-alt_count_obj(30) ) TO lt_lookup_tabs.
      ENDIF.
    ENDLOOP.

    IF lt_lookup_tabs IS NOT INITIAL.
      SELECT tabname, tabclass, clidep
        FROM dd02l
        WHERE tabname  IN @lt_lookup_tabs
          AND as4local  = 'A'
        INTO TABLE @DATA(lt_raw_dd02l).

      LOOP AT lt_raw_dd02l INTO DATA(ls_raw).
        INSERT ls_raw INTO TABLE lt_dd02l.
      ENDLOOP.
    ENDIF.

    DATA(lv_total) = lines( mt_worklist ).
    DATA(lv_idx)   = 0.
    DATA lv_count  TYPE int8.

    DATA lv_client_used TYPE c LENGTH 10.
    lv_client_used = mv_mandt.

    LOOP AT mt_worklist INTO DATA(ls_item).
      lv_idx = lv_idx + 1.

      IF sy-batch IS INITIAL.
        cl_progress_indicator=>progress_indicate(
          i_text               = |Contando en SAP mandante { mv_mandt } ({ lv_idx }/{ lv_total }): { ls_item-bq_table_name }...|
          i_processed          = lv_idx
          i_total              = lv_total
          i_output_immediately = abap_true
        ).
      ENDIF.

      DATA lv_target_obj TYPE c LENGTH 40.
      lv_target_obj = ls_item-sap_count_obj.

      DATA ls_meta TYPE ty_dd02l_info.
      CLEAR ls_meta.
      READ TABLE lt_dd02l INTO ls_meta WITH TABLE KEY tabname = lv_target_obj(30).
      DATA(lv_in_dd02l) = xsdbool( sy-subrc = 0 ).

      " Si es una estructura pura sin BD (INTTAB / APPEND) en DD02L, omitir
      IF lv_in_dd02l = abap_true AND
         ls_meta-tabclass <> 'TRANSP'  AND
         ls_meta-tabclass <> 'POOL'    AND
         ls_meta-tabclass <> 'CLUSTER' AND
         ls_meta-tabclass <> 'VIEW'.
        APPEND VALUE ty_baseline_row(
          table_name      = ls_item-bq_table_name
          sap_source_used = lv_target_obj
          expected_rows   = 0
          sap_environment = sy-sysid
          sap_client      = lv_client_used
          snapshot_date   = sy-datum
          table_category  = ls_meta-tabclass
          sync_status     = 'OMITIDA_ESTRUCTURA'
          message         = |Objeto tipo { ls_meta-tabclass } no almacena filas en BD.|
        ) TO mt_results.
        CONTINUE.
      ENDIF.

      CLEAR lv_count.
      DATA lv_counted_ok TYPE abap_bool VALUE abap_false.
      DATA lv_sql_err    TYPE string.
      CLEAR lv_sql_err.

      " Intento 1: Contar sobre el objeto primario (por defecto Ext Table Name) en el mandante mv_mandt
      lv_counted_ok = execute_single_count(
        EXPORTING
          iv_obj      = lv_target_obj
          iv_in_dd02l = lv_in_dd02l
          iv_clidep   = ls_meta-clidep
        IMPORTING
          ev_count    = lv_count
          ev_err_msg  = lv_sql_err
      ).

      " Intento 2 (Fallback automático): Si Ext Table Name era un alias personalizado en BigQuery
      " que no existe como tabla en SAP y tenemos SAP Datasource Name (CDS/Tabla), contar desde ahí.
      IF lv_counted_ok = abap_false AND
         ls_item-alt_count_obj IS NOT INITIAL AND
         ls_item-alt_count_obj <> lv_target_obj.
        lv_target_obj = ls_item-alt_count_obj.
        CLEAR ls_meta.
        READ TABLE lt_dd02l INTO ls_meta WITH TABLE KEY tabname = lv_target_obj(30).
        lv_in_dd02l = xsdbool( sy-subrc = 0 ).

        lv_counted_ok = execute_single_count(
          EXPORTING
            iv_obj      = lv_target_obj
            iv_in_dd02l = lv_in_dd02l
            iv_clidep   = ls_meta-clidep
          IMPORTING
            ev_count    = lv_count
            ev_err_msg  = lv_sql_err
        ).
      ENDIF.

      IF lv_counted_ok = abap_true.
        DATA lv_row_client TYPE c LENGTH 10.
        IF lv_in_dd02l = abap_true AND ls_meta-clidep = abap_false.
          lv_row_client = 'CROSS'.
        ELSE.
          lv_row_client = lv_client_used.
        ENDIF.

        DATA lv_cat TYPE tabclass.
        IF lv_in_dd02l = abap_true.
          lv_cat = ls_meta-tabclass.
        ELSE.
          lv_cat = 'CDS'.
        ENDIF.

        APPEND VALUE ty_baseline_row(
          table_name      = ls_item-bq_table_name
          sap_source_used = lv_target_obj
          expected_rows   = lv_count
          sap_environment = sy-sysid
          sap_client      = lv_row_client
          snapshot_date   = sy-datum
          table_category  = lv_cat
          sync_status     = 'CONTADO_OK'
          message         = |Conteo OK desde { lv_target_obj } ({ ls_item-origin_info }).|
        ) TO mt_results.
      ELSE.
        APPEND VALUE ty_baseline_row(
          table_name      = ls_item-bq_table_name
          sap_source_used = lv_target_obj
          expected_rows   = 0
          sap_environment = sy-sysid
          sap_client      = lv_client_used
          snapshot_date   = sy-datum
          table_category  = ls_meta-tabclass
          sync_status     = 'NO_EXISTE_O_ERR'
          message         = lv_sql_err
        ) TO mt_results.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD execute_single_count.
    CLEAR: ev_count, ev_err_msg.
    rv_ok = abap_false.

    TRY.
        " Si la tabla en DD02L es independiente de mandante (CROSS) o el mandante elegido es el actual,
        " ejecutar SELECT directo; si se pidió otro mandante específico, usar USING CLIENT @mv_mandt.
        IF mv_mandt = sy-mandt OR ( iv_in_dd02l = abap_true AND iv_clidep = abap_false ).
          SELECT COUNT( * ) FROM (iv_obj) INTO @ev_count.
        ELSE.
          TRY.
              SELECT COUNT( * ) FROM (iv_obj) USING CLIENT @mv_mandt INTO @ev_count.
            CATCH cx_sy_open_sql_error.
              " Respaldo para CDS View Entities independientes de mandante (#NONE) no listadas en DD02L
              SELECT COUNT( * ) FROM (iv_obj) INTO @ev_count.
          ENDTRY.
        ENDIF.
        rv_ok = abap_true.
      CATCH cx_root INTO DATA(lx_cnt).
        ev_err_msg = lx_cnt->get_text( ).
    ENDTRY.
  ENDMETHOD.

  METHOD sync_to_bigquery.
    DATA lv_has_valid TYPE abap_bool VALUE abap_false.
    LOOP AT mt_results TRANSPORTING NO FIELDS WHERE sync_status = 'CONTADO_OK'.
      lv_has_valid = abap_true.
      EXIT.
    ENDLOOP.

    IF lv_has_valid = abap_false.
      RETURN.
    ENDIF.

    " 1. Instanciar cliente BigQuery v2 reutilizando el Client Key de ABAP SDK
    DATA(lo_bq) = NEW /goog/cl_bigquery_v2( iv_key_name = p_key ).

    " Si P_PROJ se dejó vacío, usar automáticamente el Project ID asociado al Client Key
    IF mv_bq_project IS INITIAL.
      mv_bq_project = condense( val = lo_bq->gv_project_id ).
    ENDIF.

    IF mv_bq_project IS INITIAL.
      lo_bq->close( ).
      LOOP AT mt_results ASSIGNING FIELD-SYMBOL(<ls_noproj>) WHERE sync_status = 'CONTADO_OK'.
        <ls_noproj>-sync_status = 'ERROR_CONFIG'.
        <ls_noproj>-message     = 'No se indicó P_PROJ ni existe Project ID por defecto en el Client Key.'.
      ENDLOOP.
      RETURN.
    ENDIF.

    " 2. Verificar existencia o crear automáticamente el Dataset baseline_<cliente>
    IF ensure_dataset_exists( lo_bq ) <> abap_true.
      lo_bq->close( ).
      RETURN.
    ENDIF.

    " 3. Asegurar DDL de la tabla replication_baseline (o recrearla si se eligió P_REPL)
    IF ensure_table_ddl( io_bq = lo_bq iv_replace = p_repl ) <> abap_true.
      lo_bq->close( ).
      RETURN.
    ENDIF.

    " 4. Sincronizar conteos mediante DML MERGE atómico por lotes (sin Streaming Buffer)
    execute_merge_batches( lo_bq ).

    lo_bq->close( ).
  ENDMETHOD.

  METHOD ensure_dataset_exists.
    rv_ok = abap_false.

    io_bq->get_datasets(
      EXPORTING
        iv_p_projects_id = mv_bq_project
        iv_p_datasets_id = mv_bq_dataset
      IMPORTING
        ev_ret_code      = DATA(lv_ret_code)
        ev_err_text      = DATA(lv_err_text)
        es_err_resp      = DATA(ls_err_resp)
    ).

    IF io_bq->is_success( lv_ret_code ) = abap_true.
      rv_ok = abap_true.
      RETURN.
    ENDIF.

    IF lv_ret_code = 404.
      IF sy-batch IS INITIAL.
        cl_progress_indicator=>progress_indicate(
          i_text               = |Creando dataset BigQuery { mv_bq_project }.{ mv_bq_dataset }...|
          i_output_immediately = abap_true
        ).
      ENDIF.

      io_bq->insert_datasets(
        EXPORTING
          iv_p_projects_id = mv_bq_project
          is_input         = VALUE #(
            location          = mv_bq_loc
            friendly_name     = |SAP Replication Baseline ({ sy-sysid })|
            description       = |Dataset de línea base creado automáticamente desde SAP ({ sy-sysid }/{ sy-mandt })|
            dataset_reference = VALUE #(
              project_id = mv_bq_project
              dataset_id = mv_bq_dataset
            )
          )
        IMPORTING
          ev_ret_code      = lv_ret_code
          ev_err_text      = lv_err_text
          es_err_resp      = ls_err_resp
      ).

      IF io_bq->is_success( lv_ret_code ) = abap_true OR lv_ret_code = 409.
        rv_ok = abap_true.
        RETURN.
      ENDIF.
    ENDIF.

    DATA(lv_detail) = format_sdk_error(
      iv_ret_code = lv_ret_code
      iv_err_text = lv_err_text
      is_err_resp = ls_err_resp
    ).
    LOOP AT mt_results ASSIGNING FIELD-SYMBOL(<ls_row>) WHERE sync_status = 'CONTADO_OK'.
      <ls_row>-sync_status = 'ERROR_DATASET_BQ'.
      <ls_row>-message     = lv_detail.
    ENDLOOP.
  ENDMETHOD.

  METHOD ensure_table_ddl.
    DATA lv_ddl_verb TYPE string.
    IF iv_replace = abap_true.
      lv_ddl_verb = 'CREATE OR REPLACE TABLE'.
    ELSE.
      lv_ddl_verb = 'CREATE TABLE IF NOT EXISTS'.
    ENDIF.

    DATA(lv_full_table) = |`{ mv_bq_project }.{ mv_bq_dataset }.{ mv_bq_table }`|.

    DATA(lv_ddl_sql) =
      |{ lv_ddl_verb } { lv_full_table } (| && cl_abap_char_utilities=>newline &&
      |  table_name STRING NOT NULL OPTIONS(description="Nombre tecnico tabla SAP / Ext Table Name"),| && cl_abap_char_utilities=>newline &&
      |  expected_rows INT64 NOT NULL OPTIONS(description="Filas contabilizadas en SAP"),| && cl_abap_char_utilities=>newline &&
      |  sap_environment STRING OPTIONS(description="Sistema SAP origen SY-SYSID"),| && cl_abap_char_utilities=>newline &&
      |  sap_client STRING OPTIONS(description="Mandante SAP origen SY-MANDT"),| && cl_abap_char_utilities=>newline &&
      |  snapshot_date DATE OPTIONS(description="Fecha de corte del conteo en SAP"),| && cl_abap_char_utilities=>newline &&
      |  updated_at TIMESTAMP OPTIONS(description="Timestamp UTC de sincronizacion")| && cl_abap_char_utilities=>newline &&
      |)|.

    DATA lv_err_msg TYPE string.

    rv_ok = run_bq_sql(
      EXPORTING
        io_bq      = io_bq
        iv_sql     = lv_ddl_sql
      IMPORTING
        ev_err_msg = lv_err_msg
    ).

    IF rv_ok <> abap_true.
      LOOP AT mt_results ASSIGNING FIELD-SYMBOL(<ls_row>) WHERE sync_status = 'CONTADO_OK'.
        <ls_row>-sync_status = 'ERROR_DDL_TABLA'.
        <ls_row>-message     = lv_err_msg.
      ENDLOOP.
    ENDIF.
  ENDMETHOD.

  METHOD execute_merge_batches.
    rv_ok = abap_true.
    DATA(lv_full_table) = |`{ mv_bq_project }.{ mv_bq_dataset }.{ mv_bq_table }`|.
    DATA lt_union_selects TYPE tt_str_list.
    DATA lt_batch_indices TYPE tt_idx_list.

    LOOP AT mt_results ASSIGNING FIELD-SYMBOL(<ls_r>).
      DATA(lv_tabix) = sy-tabix.
      IF <ls_r>-sync_status <> 'CONTADO_OK'.
        CONTINUE.
      ENDIF.

      DATA(lv_date_iso) = |{ <ls_r>-snapshot_date+0(4) }-{ <ls_r>-snapshot_date+4(2) }-{ <ls_r>-snapshot_date+6(2) }|.
      DATA(lv_esc_tab)  = escape_sql_literal( <ls_r>-table_name ).
      DATA(lv_esc_env)  = escape_sql_literal( <ls_r>-sap_environment ).
      DATA(lv_esc_cli)  = escape_sql_literal( <ls_r>-sap_client ).

      DATA(lv_select_line) =
        |SELECT '{ lv_esc_tab }' AS table_name, | &&
        |{ <ls_r>-expected_rows } AS expected_rows, | &&
        |'{ lv_esc_env }' AS sap_environment, | &&
        |'{ lv_esc_cli }' AS sap_client, | &&
        |DATE '{ lv_date_iso }' AS snapshot_date|.

      APPEND lv_select_line TO lt_union_selects.
      APPEND lv_tabix       TO lt_batch_indices.

      IF lines( lt_union_selects ) >= c_batch_size.
        IF flush_merge_batch(
             io_bq            = io_bq
             iv_full_table    = lv_full_table
             it_union_selects = lt_union_selects
             it_batch_indices = lt_batch_indices ) <> abap_true.
          rv_ok = abap_false.
        ENDIF.
        CLEAR: lt_union_selects, lt_batch_indices.
      ENDIF.
    ENDLOOP.

    IF lt_union_selects IS NOT INITIAL.
      IF flush_merge_batch(
           io_bq            = io_bq
           iv_full_table    = lv_full_table
           it_union_selects = lt_union_selects
           it_batch_indices = lt_batch_indices ) <> abap_true.
        rv_ok = abap_false.
      ENDIF.
    ENDIF.
  ENDMETHOD.

  METHOD flush_merge_batch.
    IF sy-batch IS INITIAL.
      cl_progress_indicator=>progress_indicate(
        i_text               = |Sincronizando lote de { lines( it_union_selects ) } tabla(s) en BigQuery ({ mv_bq_dataset })...|
        i_output_immediately = abap_true
      ).
    ENDIF.

    DATA(lv_batch_union) = concat_lines_of(
      table = it_union_selects
      sep   = | UNION ALL{ cl_abap_char_utilities=>newline }    |
    ).

    DATA(lv_merge_sql) =
      |MERGE INTO { iv_full_table } AS T| && cl_abap_char_utilities=>newline &&
      |USING (| && cl_abap_char_utilities=>newline &&
      |    { lv_batch_union }| && cl_abap_char_utilities=>newline &&
      |) AS S| && cl_abap_char_utilities=>newline &&
      |ON UPPER(T.table_name) = UPPER(S.table_name)| && cl_abap_char_utilities=>newline &&
      |WHEN MATCHED THEN| && cl_abap_char_utilities=>newline &&
      |  UPDATE SET| && cl_abap_char_utilities=>newline &&
      |    expected_rows   = S.expected_rows,| && cl_abap_char_utilities=>newline &&
      |    sap_environment = S.sap_environment,| && cl_abap_char_utilities=>newline &&
      |    sap_client      = S.sap_client,| && cl_abap_char_utilities=>newline &&
      |    snapshot_date   = S.snapshot_date,| && cl_abap_char_utilities=>newline &&
      |    updated_at      = CURRENT_TIMESTAMP()| && cl_abap_char_utilities=>newline &&
      |WHEN NOT MATCHED THEN| && cl_abap_char_utilities=>newline &&
      |  INSERT (table_name, expected_rows, sap_environment, sap_client, snapshot_date, updated_at)| && cl_abap_char_utilities=>newline &&
      |  VALUES (UPPER(S.table_name), S.expected_rows, S.sap_environment, S.sap_client, S.snapshot_date, CURRENT_TIMESTAMP())|.

    DATA lv_err_msg TYPE string.

    rv_ok = run_bq_sql(
      EXPORTING
        io_bq      = io_bq
        iv_sql     = lv_merge_sql
      IMPORTING
        ev_err_msg = lv_err_msg
    ).

    LOOP AT it_batch_indices INTO DATA(lv_idx_upd).
      READ TABLE mt_results ASSIGNING FIELD-SYMBOL(<ls_upd>) INDEX lv_idx_upd.
      IF sy-subrc = 0.
        IF rv_ok = abap_true.
          <ls_upd>-sync_status = 'SINCRONIZADO_BQ'.
          <ls_upd>-message     = |Actualizado en { mv_bq_project }.{ mv_bq_dataset }.{ mv_bq_table } (fuente SAP: { <ls_upd>-sap_source_used })|.
        ELSE.
          <ls_upd>-sync_status = 'ERROR_MERGE_BQ'.
          <ls_upd>-message     = lv_err_msg.
        ENDIF.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD run_bq_sql.
    CLEAR ev_err_msg.

    " El prefijo #standardSQL garantiza ejecución GoogleSQL (DDL/MERGE) en cualquier
    " versión del serializador JSON del ABAP SDK cuando use_legacy_sql es abap_false.
    DATA(lv_standard_sql) = |#standardSQL| && cl_abap_char_utilities=>newline && iv_sql.

    io_bq->query_jobs(
      EXPORTING
        iv_p_projects_id = mv_bq_project
        is_input         = VALUE #(
          query          = lv_standard_sql
          use_legacy_sql = abap_false
          location       = mv_bq_loc
          timeout_ms     = 60000
        )
      IMPORTING
        es_output        = DATA(ls_query_out)
        ev_ret_code      = DATA(lv_ret_code)
        ev_err_text      = DATA(lv_err_text)
        es_err_resp      = DATA(ls_err_resp)
    ).

    DATA lv_has_job_errors TYPE abap_bool VALUE abap_false.
    ASSIGN COMPONENT 'ERRORS' OF STRUCTURE ls_query_out TO FIELD-SYMBOL(<lt_job_errors>).
    IF sy-subrc = 0 AND <lt_job_errors> IS NOT INITIAL.
      lv_has_job_errors = abap_true.
    ENDIF.

    IF io_bq->is_success( lv_ret_code ) = abap_true AND lv_has_job_errors = abap_false.
      rv_ok = abap_true.
    ELSE.
      rv_ok = abap_false.
      ev_err_msg = format_sdk_error(
        iv_ret_code = lv_ret_code
        iv_err_text = lv_err_text
        is_err_resp = ls_err_resp
      ).
    ENDIF.
  ENDMETHOD.

  METHOD format_sdk_error.
    DATA lv_api_msg TYPE string.

    ASSIGN COMPONENT 'MESSAGE' OF STRUCTURE is_err_resp TO FIELD-SYMBOL(<lv_direct_msg>).
    IF sy-subrc = 0 AND <lv_direct_msg> IS NOT INITIAL.
      lv_api_msg = CONV string( <lv_direct_msg> ).
    ELSE.
      ASSIGN COMPONENT 'ERROR' OF STRUCTURE is_err_resp TO FIELD-SYMBOL(<ls_err_obj>).
      IF sy-subrc = 0.
        ASSIGN COMPONENT 'MESSAGE' OF STRUCTURE <ls_err_obj> TO FIELD-SYMBOL(<lv_nested_msg>).
        IF sy-subrc = 0 AND <lv_nested_msg> IS NOT INITIAL.
          lv_api_msg = CONV string( <lv_nested_msg> ).
        ENDIF.
      ENDIF.
    ENDIF.

    IF lv_api_msg IS INITIAL.
      lv_api_msg = iv_err_text.
    ENDIF.

    rv_msg = |HTTP { iv_ret_code }: { lv_api_msg }|.
  ENDMETHOD.

  METHOD escape_sql_literal.
    rv_out = CONV string( iv_val ).
    CONDENSE rv_out.
    REPLACE ALL OCCURRENCES OF '\' IN rv_out WITH '\\'.
    REPLACE ALL OCCURRENCES OF '''' IN rv_out WITH '\'''.
  ENDMETHOD.

  METHOD display_output.
    DATA(lv_ok_cnt)  = 0.
    DATA(lv_err_cnt) = 0.

    LOOP AT mt_results INTO DATA(ls_stat).
      IF ls_stat-sync_status = 'SINCRONIZADO_BQ' OR ls_stat-sync_status = 'SIMULACION_LOCAL'.
        lv_ok_cnt = lv_ok_cnt + 1.
      ELSE.
        lv_err_cnt = lv_err_cnt + 1.
      ENDIF.
    ENDLOOP.

    MESSAGE |Proceso finalizado: { lv_ok_cnt } tabla(s) OK, { lv_err_cnt } con advertencia/error.| TYPE 'S'.

    " Si se ejecuta en Job de fondo (SM36/SM37), imprimir resumen estructurado en el Spool
    IF sy-batch = abap_true.
      WRITE: / 'SAP S/4HANA -> BigQuery Baseline Sync',
             / 'Proyecto :', mv_bq_project,
             / 'Dataset  :', mv_bq_dataset,
             / 'Tabla BQ :', mv_bq_table,
             / sy-uline(130).
      LOOP AT mt_results INTO DATA(ls_prn).
        WRITE: / ls_prn-table_name(30),
                 ls_prn-sap_source_used(25),
                 ls_prn-expected_rows,
                 ls_prn-sap_client,
                 ls_prn-sync_status(20),
                 ls_prn-message(45).
      ENDLOOP.
      RETURN.
    ENDIF.

    TRY.
        cl_salv_table=>factory(
          IMPORTING
            r_salv_table = DATA(lo_alv)
          CHANGING
            t_table      = mt_results
        ).

        lo_alv->get_functions( )->set_all( abap_true ).

        DATA(lo_cols) = lo_alv->get_columns( ).
        lo_cols->set_optimize( abap_true ).

        set_alv_col_text( io_cols = lo_cols iv_col = 'TABLE_NAME'      iv_short = 'Tabla BQ'  iv_medium = 'Ext Table Name'    iv_long = 'Tabla Baseline / Ext Table Name' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'SAP_SOURCE_USED' iv_short = 'Fuente SAP' iv_medium = 'Objeto Contado'   iv_long = 'Tabla o Vista CDS Contada en SAP' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'EXPECTED_ROWS'   iv_short = 'Filas SAP' iv_medium = 'Filas Contadas'    iv_long = 'Cantidad de Filas en SAP' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'SAP_ENVIRONMENT' iv_short = 'Ambiente'  iv_medium = 'Ambiente SAP'      iv_long = 'Sistema SAP Origen (SYSID)' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'SAP_CLIENT'      iv_short = 'Mandante'  iv_medium = 'Mandante SAP'      iv_long = 'Mandante Contabilizado' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'SNAPSHOT_DATE'   iv_short = 'Fecha'     iv_medium = 'Fecha Corte'       iv_long = 'Fecha de Corte Snapshot' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'TABLE_CATEGORY'  iv_short = 'Clase'     iv_medium = 'Clase Objeto'      iv_long = 'Categoría Tabla o CDS' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'SYNC_STATUS'     iv_short = 'Estado'    iv_medium = 'Estado Sync BQ'    iv_long = 'Estado Sincronización BigQuery' ).
        set_alv_col_text( io_cols = lo_cols iv_col = 'MESSAGE'         iv_short = 'Detalle'   iv_medium = 'Detalle / Mensaje' iv_long = 'Detalle de Ejecución' ).

        lo_alv->get_display_settings( )->set_striped_pattern( abap_true ).
        lo_alv->get_display_settings( )->set_list_header(
          CONV #( |Baseline BigQuery: { mv_bq_project }.{ mv_bq_dataset }.{ mv_bq_table } ({ lv_ok_cnt } OK)| )
        ).

        lo_alv->display( ).
      CATCH cx_salv_msg INTO DATA(lx_salv).
        MESSAGE lx_salv->get_text( ) TYPE 'I'.
    ENDTRY.
  ENDMETHOD.

  METHOD set_alv_col_text.
    TRY.
        DATA(lo_col) = io_cols->get_column( iv_col ).
        lo_col->set_short_text( iv_short ).
        lo_col->set_medium_text( iv_medium ).
        lo_col->set_long_text( iv_long ).
      CATCH cx_salv_not_found.
        RETURN.
    ENDTRY.
  ENDMETHOD.

ENDCLASS.

*----------------------------------------------------------------------*
* Evento Principal de Ejecución
*----------------------------------------------------------------------*
START-OF-SELECTION.
  NEW lcl_baseline_sync( )->run( ).
