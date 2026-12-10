*&---------------------------------------------------------------------*
*& Report ZGEN_BQTR_POST_REPL_BW
*&---------------------------------------------------------------------*
*& Automatización Post-Generación de Artefactos BW para BigQuery Toolkit
*& (Complemento directo de ZGOOG_R_BQTR_GEN_REPL_OBJECTS)
*&
*& Propósito (ejecutado en orden seguro de dependencias por cada tabla):
*&   1) Fuente de Datos (RSDS -> Pestaña Campos):
*&      Detecta si algún campo tiene filtro en "Clase de campo" (ej. 'L'
*&      de idioma en tablas de texto como MAKT, SKAT, T005T), lo deja en
*&      blanco, guarda y activa la RSDS (CL_RSDS_RSDS).
*&   2) Transformación (TRFN) + Rutina de Inicio (ROUT):
*&      Abre la transformación existente (CL_RSTRAN_TRFN), aplica un
*&      toque inocuo (espacio/marca de sincronización) en el código ABAP
*&      de la Start Routine (CL_RSTRAN_STEP_ROUT), guarda y fuerza la
*&      activación para consolidar las versiones activas 'A' de TRFN y
*&      ROUT de cara a la Conexión de Transporte de RSA1.
*&   3) DTP Full (DTPA, UPDMODE = 'F'):
*&      Verifica si ya existe un DTP Full entre la RSDS y el ADSO; si
*&      solo existe el DTP Delta ('D'), crea automáticamente el DTP Full
*&      con extracción directa del sistema fuente (sin PSA), lo guarda y
*&      lo activa (CL_RSBK_DTP / CL_RSBK_DTP_COLLECTION).
*&   4) Cadena de Procesos (RSPC):
*&      Activa la cadena de procesos (CL_RSPC_CHAIN->ACTIVATE) pasando
*&      de versión 'M' a 'A' SIN planificarla ni disparar jobs en SM37.
*&---------------------------------------------------------------------*
REPORT zgen_bqtr_post_repl_bw.

*----------------------------------------------------------------------*
* Tipos globales para ALV y orquestación de flujos BW
*----------------------------------------------------------------------*
TYPES:
  BEGIN OF ty_flow,
    adso          TYPE rsoadsonm,
    datasource    TYPE roosourcer,
    logsys        TYPE rsslogsys,
    sourcename    TYPE rstran-sourcename,
    ds_filter_inf TYPE c LENGTH 55,
    ds_need_fix   TYPE abap_bool,
    tranid        TYPE rstranid,
    trfn_stat     TYPE c LENGTH 18,
    startroutine  TYPE rscodeid,
    dtp_delta     TYPE rsbkdtpnm,
    dtp_full      TYPE rsbkdtpnm,
    dtp_full_stat TYPE c LENGTH 18,
    chain_id      TYPE rspc_chain,
    chain_stat    TYPE c LENGTH 16,
    estado_global TYPE c LENGTH 22,
    accion_res    TYPE c LENGTH 220,
    t_color       TYPE lvc_t_scol,
  END OF ty_flow,

  BEGIN OF ty_rsds_fcol,
    fieldname  TYPE fieldname,
    domname    TYPE domname,
    is_langcol TYPE abap_bool,
    lang_val   TYPE domvalue_l,
  END OF ty_rsds_fcol,

  tt_rsds_fcol TYPE STANDARD TABLE OF ty_rsds_fcol WITH DEFAULT KEY,

  BEGIN OF ty_rsds_schema,
    col_ds       TYPE fieldname,
    col_logsys   TYPE fieldname,
    col_objvers  TYPE fieldname,
    col_fieldnm  TYPE fieldname,
    col_datatype TYPE fieldname,
    has_hdr_ldep TYPE abap_bool,
    t_fcols      TYPE tt_rsds_fcol,
  END OF ty_rsds_schema,

  BEGIN OF ty_rsaabap_schema,
    col_codeid  TYPE fieldname,
    col_objvers TYPE fieldname,
    col_lineno  TYPE fieldname,
    col_line    TYPE fieldname,
  END OF ty_rsaabap_schema,

  tt_flow   TYPE STANDARD TABLE OF ty_flow WITH DEFAULT KEY,
  tt_string TYPE STANDARD TABLE OF string WITH DEFAULT KEY.

*----------------------------------------------------------------------*
* Variables auxiliares para SELECT-OPTIONS y estado global
*----------------------------------------------------------------------*
DATA: gv_sel_adso   TYPE rsoadsonm,
      gv_sel_ds     TYPE roosourcer,
      gv_sel_chain  TYPE rspc_chain,
      gs_rsds_sch   TYPE ty_rsds_schema,
      gs_abap_sch   TYPE ty_rsaabap_schema,
      gt_flows      TYPE tt_flow,
      gt_flows_view TYPE tt_flow,
      go_salv       TYPE REF TO cl_salv_table.

*----------------------------------------------------------------------*
* Pantalla de Selección (sin requerir Text Elements en SE38)
*----------------------------------------------------------------------*
SELECTION-SCREEN BEGIN OF BLOCK b1 WITH FRAME TITLE txt_b1.
  SELECTION-SCREEN COMMENT /1(77) c_tip1.
  SELECTION-SCREEN BEGIN OF LINE.
    SELECTION-SCREEN COMMENT 1(28) c_trkey FOR FIELD p_trkey.
    PARAMETERS: p_trkey TYPE /goog/trkey MATCHCODE OBJECT /goog/sh_bqtr_transf_key.
  SELECTION-SCREEN END OF LINE.

  SELECT-OPTIONS: s_adso  FOR gv_sel_adso,
                  s_ds    FOR gv_sel_ds,
                  s_chain FOR gv_sel_chain.
SELECTION-SCREEN END OF BLOCK b1.

SELECTION-SCREEN BEGIN OF BLOCK b2 WITH FRAME TITLE txt_b2.
  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_s1_ds AS CHECKBOX DEFAULT 'X'.
    SELECTION-SCREEN COMMENT 4(74) c_s1_ds FOR FIELD p_s1_ds.
  SELECTION-SCREEN END OF LINE.

  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_onlylg AS CHECKBOX DEFAULT 'X'.
    SELECTION-SCREEN COMMENT 7(71) c_onlylg FOR FIELD p_onlylg.
  SELECTION-SCREEN END OF LINE.

  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_s2_tr AS CHECKBOX DEFAULT 'X'.
    SELECTION-SCREEN COMMENT 4(74) c_s2_tr FOR FIELD p_s2_tr.
  SELECTION-SCREEN END OF LINE.

  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_s3_dt AS CHECKBOX DEFAULT 'X'.
    SELECTION-SCREEN COMMENT 4(74) c_s3_dt FOR FIELD p_s3_dt.
  SELECTION-SCREEN END OF LINE.

  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_s4_pc AS CHECKBOX DEFAULT 'X'.
    SELECTION-SCREEN COMMENT 4(74) c_s4_pc FOR FIELD p_s4_pc.
  SELECTION-SCREEN END OF LINE.

  SELECTION-SCREEN SKIP 1.

  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_cto AS CHECKBOX DEFAULT abap_false.
    SELECTION-SCREEN COMMENT 4(74) c_cto FOR FIELD p_cto.
  SELECTION-SCREEN END OF LINE.
SELECTION-SCREEN END OF BLOCK b2.

SELECTION-SCREEN BEGIN OF BLOCK b3 WITH FRAME TITLE txt_b3.
  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_onlyp AS CHECKBOX DEFAULT abap_false.
    SELECTION-SCREEN COMMENT 4(74) c_onlyp FOR FIELD p_onlyp.
  SELECTION-SCREEN END OF LINE.
SELECTION-SCREEN END OF BLOCK b3.

SELECTION-SCREEN BEGIN OF BLOCK b4 WITH FRAME TITLE txt_b4.
  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_read RADIOBUTTON GROUP rb1 DEFAULT 'X'.
    SELECTION-SCREEN COMMENT 4(74) c_read FOR FIELD p_read.
  SELECTION-SCREEN END OF LINE.

  SELECTION-SCREEN BEGIN OF LINE.
    PARAMETERS: p_apply RADIOBUTTON GROUP rb1.
    SELECTION-SCREEN COMMENT 4(74) c_apply FOR FIELD p_apply.
  SELECTION-SCREEN END OF LINE.
SELECTION-SCREEN END OF BLOCK b4.

" Parámetros técnicos ocultos para ejecución aislada en sub-sesión limpia (SUBMIT)
PARAMETERS: p_subact TYPE char4      NO-DISPLAY,
            p_subds  TYPE roosourcer NO-DISPLAY,
            p_subls  TYPE rsslogsys  NO-DISPLAY,
            p_subtr  TYPE rstranid   NO-DISPLAY,
            p_subol  TYPE abap_bool  NO-DISPLAY,
            p_subct  TYPE abap_bool  NO-DISPLAY.

*----------------------------------------------------------------------*
* Clase Principal de Automatización Post-Generación BW
*----------------------------------------------------------------------*
CLASS lcl_bw_post_auto DEFINITION FINAL.
  PUBLIC SECTION.
    CLASS-METHODS:
      run,

      run_submode,

      on_double_click
        FOR EVENT double_click OF cl_salv_events_table
        IMPORTING row column.

  PRIVATE SECTION.
    CLASS-METHODS:
      any_to_str
        IMPORTING iv_val        TYPE any
        RETURNING VALUE(rv_str) TYPE string,

      show_progress
        IMPORTING iv_pct  TYPE i
                  iv_text TYPE clike,

      get_dfies_merged
        IMPORTING iv_tabname      TYPE tabname
        RETURNING VALUE(rt_dfies) TYPE ddfields,

      resolve_dynamic_schemas
        EXPORTING ev_error_msg TYPE string,

      collect_bqtr_datasources_by_tr
        IMPORTING iv_trkey       TYPE /goog/trkey
        EXPORTING et_upper_names TYPE tt_string,

      routine_mentions_trkey
        IMPORTING iv_codeid       TYPE rscodeid
                  iv_trkey        TYPE /goog/trkey
        RETURNING VALUE(rv_match) TYPE abap_bool,

      is_filter_val_empty
        IMPORTING iv_val          TYPE any
        RETURNING VALUE(rv_empty) TYPE abap_bool,

      is_rsds_row_target_for_clean
        IMPORTING is_segfd_row    TYPE any
                  iv_only_lang    TYPE abap_bool
        RETURNING VALUE(rv_match) TYPE abap_bool,

      clean_rsdssegfd_table_rows
        IMPORTING iv_datasource TYPE roosourcer
                  iv_logsys     TYPE rsslogsys
                  iv_only_lang  TYPE abap_bool
        EXPORTING ev_any_chg    TYPE abap_bool,

      clear_rsds_header_langudepfl
        IMPORTING iv_datasource TYPE roosourcer
                  iv_logsys     TYPE rsslogsys,

      inspect_rsds_filter
        IMPORTING iv_datasource TYPE roosourcer
                  iv_logsys     TYPE rsslogsys
        EXPORTING ev_need_fix   TYPE abap_bool
                  ev_info_text  TYPE string,

      eval_trfn_row_status
        IMPORTING is_tr_row      TYPE any
        RETURNING VALUE(rv_stat) TYPE ty_flow-trfn_stat,

      eval_trfn_status_from_db
        IMPORTING iv_tranid      TYPE rstranid
        RETURNING VALUE(rv_stat) TYPE ty_flow-trfn_stat,

      discover_bw_flows
        EXPORTING ev_error_msg TYPE string,

      refresh_flow_status_and_colors
        IMPORTING iv_keep_last_msg TYPE abap_bool DEFAULT abap_false
        CHANGING  cs_flow          TYPE ty_flow,

      rebuild_view_table,

      enqueue_tlogo_object
        IMPORTING io_obj      TYPE REF TO object
        EXPORTING ev_lock_err TYPE string,

      dequeue_tlogo_object
        IMPORTING io_obj TYPE REF TO object,

      ensure_rso_appl_log_open,

      snapshot_bal_handles
        RETURNING VALUE(rt_handles) TYPE bal_t_msgh,

      inspect_bal_delta
        IMPORTING it_before       TYPE bal_t_msgh
        EXPORTING ev_has_hard_err TYPE abap_bool
                  ev_err_txt      TYPE string
                  ev_warn_txt     TYPE string,

      step1_fix_and_activate_rsds
        IMPORTING is_flow      TYPE ty_flow
        EXPORTING ev_changed   TYPE abap_bool
                  ev_msg       TYPE string
                  ev_error     TYPE abap_bool,

      exec_sub_step1_rsds
        IMPORTING iv_datasource TYPE roosourcer
                  iv_logsys     TYPE rsslogsys
                  iv_only_lang  TYPE abap_bool
                  iv_cto        TYPE abap_bool
        EXPORTING ev_changed    TYPE abap_bool
                  ev_msg        TYPE string
                  ev_error      TYPE abap_bool,

      read_routine_lines_from_db
        IMPORTING iv_codeid        TYPE rscodeid
                  iv_force_objvers TYPE rsobjvers OPTIONAL
        RETURNING VALUE(rt_lines)  TYPE rstran_t_abapsource,

      write_rsaabap_version_rows
        IMPORTING iv_codeid     TYPE rscodeid
                  iv_objvers    TYPE rsobjvers
                  it_clean_rows TYPE STANDARD TABLE,

      heal_rsaabap_m_from_a
        IMPORTING iv_tranid TYPE rstranid,

      is_rout_tadir_used
        RETURNING VALUE(rv_used) TYPE abap_bool,

      sync_rout_tadir_for_trfn
        IMPORTING iv_tranid TYPE rstranid,

      read_rso_appl_log_error
        RETURNING VALUE(rv_err_txt) TYPE string,

      try_rsdg_trfn_activate
        IMPORTING iv_tranid TYPE rstranid,

      exec_sub_step2_trfn
        IMPORTING iv_tranid TYPE rstranid
                  iv_cto    TYPE abap_bool
        EXPORTING ev_msg    TYPE string
                  ev_error  TYPE abap_bool,

      step2_touch_and_activate_trfn
        IMPORTING is_flow    TYPE ty_flow
        EXPORTING ev_msg     TYPE string
                  ev_error   TYPE abap_bool,

      step3_ensure_full_dtp
        IMPORTING is_flow     TYPE ty_flow
        EXPORTING ev_dtp_full TYPE rsbkdtpnm
                  ev_created  TYPE abap_bool
                  ev_msg      TYPE string
                  ev_error    TYPE abap_bool,

      step4_activate_chain_no_sched
        IMPORTING is_flow  TYPE ty_flow
        EXPORTING ev_msg   TYPE string
                  ev_error TYPE abap_bool,

      process_single_flow
        EXPORTING ev_error TYPE abap_bool
        CHANGING  cs_flow  TYPE ty_flow,

      execute_mass_processing,

      execute_cell_step_action
        IMPORTING iv_adso       TYPE rsoadsonm
                  iv_sourcename TYPE rstran-sourcename
                  iv_step       TYPE i,

      preview_start_routine
        IMPORTING is_flow TYPE ty_flow,

      add_cell_color
        IMPORTING iv_fname TYPE lvc_fname OPTIONAL
                  iv_col   TYPE i
                  iv_int   TYPE i DEFAULT 0
        CHANGING  ct_color TYPE lvc_t_scol,

      set_col_text
        IMPORTING io_cols TYPE REF TO cl_salv_columns_table
                  iv_col  TYPE lvc_fname
                  iv_s    TYPE scrtext_s
                  iv_m    TYPE scrtext_m
                  iv_l    TYPE scrtext_l,

      build_alv_header
        RETURNING VALUE(ro_grid) TYPE REF TO cl_salv_form_layout_grid,

      display_alv.
ENDCLASS.

CLASS lcl_bw_post_auto IMPLEMENTATION.

  METHOD any_to_str.
    rv_str = |{ iv_val }|.
    SHIFT rv_str RIGHT DELETING TRAILING space.
    SHIFT rv_str LEFT DELETING LEADING space.
  ENDMETHOD.

  METHOD show_progress.
    DATA lv_txt TYPE c LENGTH 100.
    lv_txt = iv_text.
    CALL FUNCTION 'SAPGUI_PROGRESS_INDICATOR'
      EXPORTING
        percentage = iv_pct
        text       = lv_txt.
  ENDMETHOD.

  METHOD get_dfies_merged.
    DATA: lt_sy       TYPE ddfields,
          lt_en       TYPE ddfields,
          lv_ddobj    TYPE ddobjname,
          lv_langu_en TYPE sy-langu VALUE 'E'.

    lv_ddobj = iv_tabname.

    CALL FUNCTION 'DDIF_FIELDINFO_GET'
      EXPORTING
        tabname        = lv_ddobj
        langu          = sy-langu
      TABLES
        dfies_tab      = lt_sy
      EXCEPTIONS
        not_found      = 1
        internal_error = 2
        OTHERS         = 3.

    CALL FUNCTION 'DDIF_FIELDINFO_GET'
      EXPORTING
        tabname        = lv_ddobj
        langu          = lv_langu_en
      TABLES
        dfies_tab      = lt_en
      EXCEPTIONS
        not_found      = 1
        internal_error = 2
        OTHERS         = 3.

    IF lt_sy IS NOT INITIAL.
      rt_dfies = lt_sy.
      LOOP AT rt_dfies ASSIGNING FIELD-SYMBOL(<fs_sy>).
        READ TABLE lt_en INTO DATA(ls_en)
          WITH KEY fieldname = <fs_sy>-fieldname.
        IF sy-subrc = 0.
          " Concatenar etiqueta EN en reptext si estaba vacío para facilitar búsqueda bilingüe
          IF <fs_sy>-fieldtext IS INITIAL.
            <fs_sy>-fieldtext = ls_en-fieldtext.
          ELSEIF ls_en-fieldtext IS NOT INITIAL AND <fs_sy>-fieldtext <> ls_en-fieldtext.
            <fs_sy>-fieldtext = |{ <fs_sy>-fieldtext } / { ls_en-fieldtext }|.
          ENDIF.
        ENDIF.
      ENDLOOP.
    ELSE.
      rt_dfies = lt_en.
    ENDIF.

    SORT rt_dfies BY position ASCENDING.
  ENDMETHOD.

  METHOD resolve_dynamic_schemas.
    CLEAR: ev_error_msg, gs_rsds_sch, gs_abap_sch.

    " 0. Verificar si la tabla cabecera RSDS posee el indicador LANGUDEPFL
    DATA(lt_hdr_df) = get_dfies_merged( 'RSDS' ).
    READ TABLE lt_hdr_df TRANSPORTING NO FIELDS WITH KEY fieldname = 'LANGUDEPFL'.
    IF sy-subrc = 0.
      gs_rsds_sch-has_hdr_ldep = abap_true.
    ENDIF.

    " 1. Inspeccionar RSDSSEGFD (pestaña Campos de la Fuente de Datos RSDS)
    DATA(lt_rsds_df) = get_dfies_merged( 'RSDSSEGFD' ).
    IF lt_rsds_df IS INITIAL.
      ev_error_msg = 'No se pudo leer la estructura DDIC de la tabla estándar RSDSSEGFD.'.
      RETURN.
    ENDIF.

    LOOP AT lt_rsds_df INTO DATA(ls_rf).
      DATA(lv_rtxt) = to_upper(
        |{ ls_rf-fieldname } { ls_rf-rollname } { ls_rf-fieldtext } | &&
        |{ ls_rf-reptext } { ls_rf-scrtext_s } { ls_rf-scrtext_m } { ls_rf-scrtext_l }| ).

      CASE ls_rf-fieldname.
        WHEN 'DATASOURCE'.
          gs_rsds_sch-col_ds = ls_rf-fieldname.
        WHEN 'LOGSYS'.
          gs_rsds_sch-col_logsys = ls_rf-fieldname.
        WHEN 'OBJVERS'.
          gs_rsds_sch-col_objvers = ls_rf-fieldname.
        WHEN 'FIELDNM' OR 'FIELDNAME'.
          IF gs_rsds_sch-col_fieldnm IS INITIAL.
            gs_rsds_sch-col_fieldnm = ls_rf-fieldname.
          ENDIF.
        WHEN 'DATATYPE'.
          gs_rsds_sch-col_datatype = ls_rf-fieldname.
      ENDCASE.

      " Excluir estrictamente campos clave, técnicos, de formato y mapeo estructural
      IF ls_rf-keyflag = 'X'
         OR ls_rf-fieldname = 'MANDT'
         OR ls_rf-fieldname = 'DATASOURCE'
         OR ls_rf-fieldname = 'LOGSYS'
         OR ls_rf-fieldname = 'OBJVERS'
         OR ls_rf-fieldname = 'SEGID'
         OR ls_rf-fieldname = 'POSIT'
         OR ls_rf-fieldname = 'FIELDNM'
         OR ls_rf-fieldname = 'FIELDNAME'
         OR ls_rf-fieldname = 'DATATYPE'
         OR ls_rf-fieldname = 'LENG'
         OR ls_rf-fieldname = 'DECIMALS'
         OR ls_rf-fieldname = 'OUTPUTLEN'
         OR ls_rf-fieldname = 'CONVEXIT'
         OR ls_rf-fieldname = 'INTTYPE'
         OR ls_rf-fieldname = 'INTLEN'
         OR ls_rf-fieldname = 'ROLLNAME'
         OR ls_rf-fieldname = 'DOMNAME'
         OR ls_rf-fieldname = 'KEYFLAG'
         OR ls_rf-fieldname = 'LOWERCASE'
         OR ls_rf-fieldname = 'SIGN'
         OR ls_rf-fieldname = 'EXTFORMAT'
         OR ls_rf-fieldname = 'TRANSFER'
         OR ls_rf-fieldname = 'HIDE'
         OR ls_rf-fieldname = 'UNIFIELDNM'
         OR ls_rf-fieldname = 'UNIFIELDTP'
         OR ls_rf-fieldname = 'CURRFIELD'
         OR ls_rf-fieldname = 'CURRUNIT'
         OR ls_rf-fieldname = 'IOBJNM'
         OR ls_rf-fieldname = 'INFOOBJECT'
         OR ls_rf-fieldname = 'RAWFIELD'
         OR ls_rf-fieldname = 'APPLNM'
         OR ls_rf-fieldname = 'KYFFIELD'
         OR ls_rf-fieldname = 'DECFIELD'
         OR ls_rf-fieldname = 'SIGNFIELD'
         OR ls_rf-fieldname = 'AGGREGATION'
         OR ls_rf-fieldname = 'LANGU'
         OR ls_rf-fieldname = 'SPRAS'.
        CONTINUE.
      ENDIF.

      " Inspeccionar valores fijos del dominio en DD07T (ej. 'Campo de idioma' / 'Language field')
      DATA(lv_is_lang_dom) = abap_false.
      DATA(lv_lang_domval) = VALUE domvalue_l( ).
      DATA(lv_is_sel_dom)  = abap_false.

      IF ls_rf-domname IS NOT INITIAL.
        SELECT domvalue_l, ddtext
          FROM dd07t
          WHERE domname  = @ls_rf-domname
            AND as4local = 'A'
          INTO TABLE @DATA(lt_domtxt).

        LOOP AT lt_domtxt INTO DATA(ls_dt) WHERE domvalue_l IS NOT INITIAL.
          DATA(lv_dtxt) = to_upper( any_to_str( ls_dt-ddtext ) ).
          IF lv_dtxt CS 'CAMPO DE IDIOMA'
             OR lv_dtxt CS 'LANGUAGE FIELD'
             OR lv_dtxt CS 'LANGUAGE-DEP'
             OR lv_dtxt CS 'SPRACHFELD'
             OR lv_dtxt CS 'SPRACH'
             OR lv_dtxt CS 'IDIOMA'.
            lv_is_lang_dom = abap_true.
            IF lv_lang_domval IS INITIAL.
              lv_lang_domval = ls_dt-domvalue_l.
            ENDIF.
          ENDIF.
          IF lv_dtxt CS 'SELECC'
             OR lv_dtxt CS 'SELECTION'
             OR lv_dtxt CS 'AUSWAHL'
             OR lv_dtxt CS 'DEPENDIENTE DEL TIEMPO'
             OR lv_dtxt CS 'TIME-DEPENDENT'.
            lv_is_sel_dom = abap_true.
          ENDIF.
        ENDLOOP.
      ENDIF.

      " Capturar TODAS las columnas de selección/opciones/clase de campo (SELECTION, SELOPTS=7, SELTYPE/FDTYPE='Campo de idioma')
      IF lv_is_lang_dom = abap_true
         OR lv_is_sel_dom = abap_true
         OR ls_rf-fieldname = 'SELECTION'
         OR ls_rf-fieldname = 'SELOPTS'
         OR ls_rf-fieldname = 'SELOPT'
         OR ls_rf-fieldname = 'SELTYPE'
         OR ls_rf-fieldname CP 'SEL*'
         OR ls_rf-fieldname = 'FDTYPE'
         OR ls_rf-fieldname = 'FIELDTP'
         OR ls_rf-fieldname = 'FIELDTYPE'
         OR ls_rf-fieldname = 'FIELD_TYPE'
         OR ls_rf-fieldname = 'FELDART'
         OR ls_rf-fieldname = 'FLDTYP'
         OR ls_rf-fieldname = 'LANGUFD'
         OR ls_rf-fieldname = 'LANGUFL'
         OR lv_rtxt CS 'CLASE DE CAMPO'
         OR lv_rtxt CS 'CLASE CAMPO'
         OR lv_rtxt CS 'CLASE CPO'
         OR lv_rtxt CS 'FIELD TYPE'
         OR lv_rtxt CS 'SELTYPE'
         OR lv_rtxt CS 'SELOPTS'
         OR lv_rtxt CS 'SELECTION'
         OR lv_rtxt CS 'SELECC'
         OR lv_rtxt CS 'CAMPO DE IDIOMA'
         OR lv_rtxt CS 'LANGUAGE FIELD'.
        APPEND VALUE ty_rsds_fcol(
          fieldname  = ls_rf-fieldname
          domname    = ls_rf-domname
          is_langcol = lv_is_lang_dom
          lang_val   = lv_lang_domval ) TO gs_rsds_sch-t_fcols.
      ENDIF.
    ENDLOOP.

    " 2. Inspeccionar RSAABAP (código ABAP de Start/End Routines BW)
    DATA(lt_abap_df) = get_dfies_merged( 'RSAABAP' ).
    IF lt_abap_df IS INITIAL.
      ev_error_msg = 'No se pudo leer la estructura DDIC de la tabla estándar RSAABAP.'.
      RETURN.
    ENDIF.

    LOOP AT lt_abap_df INTO DATA(ls_af).
      IF ls_af-fieldname = 'CODEID'.
        gs_abap_sch-col_codeid = ls_af-fieldname.
      ELSEIF ls_af-fieldname = 'OBJVERS'.
        gs_abap_sch-col_objvers = ls_af-fieldname.
      ELSEIF ls_af-keyflag = 'X'
             AND ls_af-datatype <> 'CLNT'
             AND ls_af-fieldname <> 'CODEID'
             AND ls_af-fieldname <> 'OBJVERS'
             AND gs_abap_sch-col_lineno IS INITIAL.
        gs_abap_sch-col_lineno = ls_af-fieldname.
      ELSEIF ls_af-keyflag <> 'X'
             AND ( ls_af-inttype = 'C' OR ls_af-inttype = 'g' )
             AND gs_abap_sch-col_line IS INITIAL.
        gs_abap_sch-col_line = ls_af-fieldname.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD collect_bqtr_datasources_by_tr.
    DATA: lt_df    TYPE ddfields,
          col_trk  TYPE fieldname,
          col_dsrc TYPE fieldname,
          lr_tab   TYPE REF TO data,
          lv_tr_in TYPE string,
          lv_tr_up TYPE string.

    FIELD-SYMBOLS: <lt_rows> TYPE STANDARD TABLE,
                   <lv_tk>   TYPE any,
                   <lv_ds>   TYPE any.

    CLEAR et_upper_names.
    lv_tr_in = any_to_str( iv_trkey ).
    IF lv_tr_in IS INITIAL.
      RETURN.
    ENDIF.
    lv_tr_up = to_upper( lv_tr_in ).

    SELECT SINGLE tabname
      FROM dd02l
      WHERE tabname  = '/GOOG/BQTR_TABLE'
        AND as4local = 'A'
      INTO @DATA(lv_bqtab).
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    lt_df = get_dfies_merged( '/GOOG/BQTR_TABLE' ).
    LOOP AT lt_df INTO DATA(ls_d) WHERE datatype <> 'CLNT' AND keyflag = 'X'.
      IF col_trk IS INITIAL.
        col_trk = ls_d-fieldname.
      ELSEIF col_dsrc IS INITIAL.
        col_dsrc = ls_d-fieldname.
      ENDIF.
    ENDLOOP.

    IF col_trk IS INITIAL OR col_dsrc IS INITIAL.
      RETURN.
    ENDIF.

    CREATE DATA lr_tab TYPE STANDARD TABLE OF ('/GOOG/BQTR_TABLE').
    ASSIGN lr_tab->* TO <lt_rows>.
    SELECT * FROM ('/GOOG/BQTR_TABLE') INTO TABLE <lt_rows>.

    LOOP AT <lt_rows> ASSIGNING FIELD-SYMBOL(<ls_r>).
      UNASSIGN: <lv_tk>, <lv_ds>.
      ASSIGN COMPONENT col_trk  OF STRUCTURE <ls_r> TO <lv_tk>.
      ASSIGN COMPONENT col_dsrc OF STRUCTURE <ls_r> TO <lv_ds>.
      IF <lv_tk> IS NOT ASSIGNED OR <lv_ds> IS NOT ASSIGNED.
        CONTINUE.
      ENDIF.
      IF to_upper( any_to_str( <lv_tk> ) ) = lv_tr_up.
        DATA(lv_src_up) = to_upper( any_to_str( <lv_ds> ) ).
        IF lv_src_up IS NOT INITIAL.
          APPEND lv_src_up TO et_upper_names.
        ENDIF.
      ENDIF.
    ENDLOOP.

    SORT et_upper_names.
    DELETE ADJACENT DUPLICATES FROM et_upper_names.
  ENDMETHOD.

  METHOD routine_mentions_trkey.
    DATA lt_src TYPE rstran_t_abapsource.
    rv_match = abap_false.

    IF iv_codeid IS INITIAL OR iv_trkey IS INITIAL.
      RETURN.
    ENDIF.

    DATA(lv_needle) = to_upper( any_to_str( iv_trkey ) ).
    lt_src = read_routine_lines_from_db( iv_codeid ).
    LOOP AT lt_src INTO DATA(ls_ln).
      IF to_upper( ls_ln-line ) CS lv_needle.
        rv_match = abap_true.
        RETURN.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD is_filter_val_empty.
    rv_empty = abap_true.
    IF iv_val IS INITIAL.
      RETURN.
    ENDIF.
    DATA(lv_s) = any_to_str( iv_val ).
    IF lv_s IS INITIAL OR lv_s CO ' 0'.
      RETURN.
    ENDIF.
    rv_empty = abap_false.
  ENDMETHOD.

  METHOD is_rsds_row_target_for_clean.
    FIELD-SYMBOLS: <lv_dtp>  TYPE any,
                   <lv_fval> TYPE any.

    rv_match = abap_false.

    DATA(lv_dtp_s)      = VALUE string( ).
    DATA(lv_has_nonemp) = abap_false.
    DATA(lv_has_langv)  = abap_false.

    IF gs_rsds_sch-col_datatype IS NOT INITIAL.
      ASSIGN COMPONENT gs_rsds_sch-col_datatype OF STRUCTURE is_segfd_row TO <lv_dtp>.
      IF <lv_dtp> IS ASSIGNED.
        lv_dtp_s = to_upper( any_to_str( <lv_dtp> ) ).
      ENDIF.
    ENDIF.

    LOOP AT gs_rsds_sch-t_fcols INTO DATA(ls_fc).
      UNASSIGN <lv_fval>.
      ASSIGN COMPONENT ls_fc-fieldname OF STRUCTURE is_segfd_row TO <lv_fval>.
      IF <lv_fval> IS NOT ASSIGNED OR is_filter_val_empty( <lv_fval> ) = abap_true.
        CONTINUE.
      ENDIF.

      lv_has_nonemp = abap_true.
      DATA(lv_v_up) = to_upper( any_to_str( <lv_fval> ) ).
      DATA(lv_l_up) = to_upper( any_to_str( ls_fc-lang_val ) ).

      IF lv_v_up = 'L'
         OR ( ls_fc-is_langcol = abap_true AND lv_l_up IS NOT INITIAL AND lv_v_up = lv_l_up ).
        lv_has_langv = abap_true.
      ENDIF.
    ENDLOOP.

    IF lv_has_nonemp = abap_false.
      RETURN.
    ENDIF.

    IF iv_only_lang = abap_true.
      IF lv_dtp_s = 'LANG' OR lv_has_langv = abap_true.
        rv_match = abap_true.
      ENDIF.
    ELSE.
      rv_match = abap_true.
    ENDIF.
  ENDMETHOD.

  METHOD clean_rsdssegfd_table_rows.
    DATA: lr_segfd TYPE REF TO data,
          lr_upd   TYPE REF TO data,
          lv_where TYPE string.

    FIELD-SYMBOLS: <lt_segfd> TYPE STANDARD TABLE,
                   <lt_upd>   TYPE STANDARD TABLE,
                   <lv_fval>  TYPE any.

    CLEAR ev_any_chg.
    IF gs_rsds_sch-col_ds IS INITIAL
       OR gs_rsds_sch-col_logsys IS INITIAL
       OR gs_rsds_sch-t_fcols IS INITIAL.
      RETURN.
    ENDIF.

    CREATE DATA lr_segfd TYPE STANDARD TABLE OF ('RSDSSEGFD').
    ASSIGN lr_segfd->* TO <lt_segfd>.
    CREATE DATA lr_upd TYPE STANDARD TABLE OF ('RSDSSEGFD').
    ASSIGN lr_upd->* TO <lt_upd>.

    lv_where =
      |{ gs_rsds_sch-col_ds } = { cl_abap_dyn_prg=>quote( any_to_str( iv_datasource ) ) } AND | &&
      |{ gs_rsds_sch-col_logsys } = { cl_abap_dyn_prg=>quote( any_to_str( iv_logsys ) ) }|.

    SELECT * FROM ('RSDSSEGFD') INTO TABLE <lt_segfd> WHERE (lv_where).

    LOOP AT <lt_segfd> ASSIGNING FIELD-SYMBOL(<ls_sf>).
      IF is_rsds_row_target_for_clean( is_segfd_row = <ls_sf>
                                       iv_only_lang = iv_only_lang ) = abap_false.
        CONTINUE.
      ENDIF.

      DATA(lv_row_chg) = abap_false.
      LOOP AT gs_rsds_sch-t_fcols INTO DATA(ls_fc).
        UNASSIGN <lv_fval>.
        ASSIGN COMPONENT ls_fc-fieldname OF STRUCTURE <ls_sf> TO <lv_fval>.
        IF <lv_fval> IS ASSIGNED AND is_filter_val_empty( <lv_fval> ) = abap_false.
          CLEAR <lv_fval>.
          lv_row_chg = abap_true.
        ENDIF.
      ENDLOOP.

      IF lv_row_chg = abap_true.
        APPEND <ls_sf> TO <lt_upd>.
      ENDIF.
    ENDLOOP.

    IF <lt_upd> IS NOT INITIAL.
      MODIFY ('RSDSSEGFD') FROM TABLE <lt_upd>.
      ev_any_chg = abap_true.
    ENDIF.
  ENDMETHOD.

  METHOD clear_rsds_header_langudepfl.
    DATA: lr_rsds  TYPE REF TO data,
          lv_where TYPE string.

    FIELD-SYMBOLS: <lt_rsds> TYPE STANDARD TABLE,
                   <lv_ldep> TYPE any.

    IF gs_rsds_sch-has_hdr_ldep = abap_false
       OR gs_rsds_sch-col_ds IS INITIAL
       OR gs_rsds_sch-col_logsys IS INITIAL.
      RETURN.
    ENDIF.

    CREATE DATA lr_rsds TYPE STANDARD TABLE OF ('RSDS').
    ASSIGN lr_rsds->* TO <lt_rsds>.

    lv_where =
      |{ gs_rsds_sch-col_ds } = { cl_abap_dyn_prg=>quote( any_to_str( iv_datasource ) ) } AND | &&
      |{ gs_rsds_sch-col_logsys } = { cl_abap_dyn_prg=>quote( any_to_str( iv_logsys ) ) }|.

    SELECT * FROM ('RSDS') INTO TABLE <lt_rsds> WHERE (lv_where).

    LOOP AT <lt_rsds> ASSIGNING FIELD-SYMBOL(<ls_hdr>).
      UNASSIGN <lv_ldep>.
      ASSIGN COMPONENT 'LANGUDEPFL' OF STRUCTURE <ls_hdr> TO <lv_ldep>.
      IF <lv_ldep> IS ASSIGNED AND <lv_ldep> IS NOT INITIAL.
        CLEAR <lv_ldep>.
        MODIFY ('RSDS') FROM <ls_hdr>.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD inspect_rsds_filter.
    DATA: lr_segfd TYPE REF TO data,
          lv_where TYPE string,
          lt_found TYPE tt_string,
          lt_pairs TYPE tt_string.

    FIELD-SYMBOLS: <lt_segfd> TYPE STANDARD TABLE,
                   <lv_fnm>   TYPE any,
                   <lv_fval>  TYPE any.

    CLEAR: ev_need_fix, ev_info_text.

    IF gs_rsds_sch-col_ds IS INITIAL
       OR gs_rsds_sch-col_logsys IS INITIAL
       OR gs_rsds_sch-t_fcols IS INITIAL.
      ev_info_text = 'SIN COLUMNA FILTRO DETECTADA'.
      RETURN.
    ENDIF.

    CREATE DATA lr_segfd TYPE STANDARD TABLE OF ('RSDSSEGFD').
    ASSIGN lr_segfd->* TO <lt_segfd>.

    lv_where =
      |{ gs_rsds_sch-col_ds } = { cl_abap_dyn_prg=>quote( any_to_str( iv_datasource ) ) } AND | &&
      |{ gs_rsds_sch-col_logsys } = { cl_abap_dyn_prg=>quote( any_to_str( iv_logsys ) ) } AND | &&
      |{ gs_rsds_sch-col_objvers } = 'A'|.

    SELECT * FROM ('RSDSSEGFD') INTO TABLE <lt_segfd> WHERE (lv_where).
    IF <lt_segfd> IS INITIAL.
      lv_where =
        |{ gs_rsds_sch-col_ds } = { cl_abap_dyn_prg=>quote( any_to_str( iv_datasource ) ) } AND | &&
        |{ gs_rsds_sch-col_logsys } = { cl_abap_dyn_prg=>quote( any_to_str( iv_logsys ) ) } AND | &&
        |{ gs_rsds_sch-col_objvers } = 'M'|.
      SELECT * FROM ('RSDSSEGFD') INTO TABLE <lt_segfd> WHERE (lv_where).
    ENDIF.

    LOOP AT <lt_segfd> ASSIGNING FIELD-SYMBOL(<ls_sf>).
      IF is_rsds_row_target_for_clean( is_segfd_row = <ls_sf>
                                       iv_only_lang = p_onlylg ) = abap_false.
        CONTINUE.
      ENDIF.

      UNASSIGN <lv_fnm>.
      IF gs_rsds_sch-col_fieldnm IS NOT INITIAL.
        ASSIGN COMPONENT gs_rsds_sch-col_fieldnm OF STRUCTURE <ls_sf> TO <lv_fnm>.
      ENDIF.
      DATA(lv_fnm_s) = COND string( WHEN <lv_fnm> IS ASSIGNED THEN any_to_str( <lv_fnm> ) ELSE '' ).

      CLEAR lt_pairs.
      LOOP AT gs_rsds_sch-t_fcols INTO DATA(ls_fc).
        UNASSIGN <lv_fval>.
        ASSIGN COMPONENT ls_fc-fieldname OF STRUCTURE <ls_sf> TO <lv_fval>.
        IF <lv_fval> IS ASSIGNED AND is_filter_val_empty( <lv_fval> ) = abap_false.
          APPEND |{ ls_fc-fieldname }={ any_to_str( <lv_fval> ) }| TO lt_pairs.
        ENDIF.
      ENDLOOP.

      IF lt_pairs IS NOT INITIAL.
        ev_need_fix = abap_true.
        CONCATENATE LINES OF lt_pairs INTO DATA(lv_pstr) SEPARATED BY ','.
        DATA(lv_tag) = |{ lv_fnm_s }({ lv_pstr })|.
        READ TABLE lt_found TRANSPORTING NO FIELDS WITH KEY table_line = lv_tag.
        IF sy-subrc <> 0.
          APPEND lv_tag TO lt_found.
        ENDIF.
      ENDIF.
    ENDLOOP.

    IF ev_need_fix = abap_true.
      CONCATENATE LINES OF lt_found INTO DATA(lv_joined) SEPARATED BY ', '.
      ev_info_text = |QUITAR: { lv_joined }|.
    ELSE.
      ev_info_text = 'OK (Sin filtro)'.
    ENDIF.
  ENDMETHOD.

  METHOD eval_trfn_row_status.
    FIELD-SYMBOLS: <lv_ver> TYPE any,
                   <lv_ost> TYPE any,
                   <lv_tst> TYPE any.

    rv_stat = 'INACTIVA'.

    ASSIGN COMPONENT 'OBJVERS' OF STRUCTURE is_tr_row TO <lv_ver>.
    IF <lv_ver> IS ASSIGNED AND any_to_str( <lv_ver> ) <> 'A'.
      RETURN.
    ENDIF.

    ASSIGN COMPONENT 'OBJSTAT' OF STRUCTURE is_tr_row TO <lv_ost>.
    IF <lv_ost> IS ASSIGNED AND to_upper( any_to_str( <lv_ost> ) ) = 'INA'.
      RETURN.
    ENDIF.

    ASSIGN COMPONENT 'TRANSTAT' OF STRUCTURE is_tr_row TO <lv_tst>.
    IF <lv_tst> IS ASSIGNED AND to_upper( any_to_str( <lv_tst> ) ) = 'INA'.
      RETURN.
    ENDIF.

    rv_stat = 'ACTIVA (OK)'.
  ENDMETHOD.

  METHOD eval_trfn_status_from_db.
    rv_stat = 'INACTIVA'.
    IF iv_tranid IS INITIAL.
      RETURN.
    ENDIF.

    SELECT SINGLE *
      FROM rstran
      WHERE tranid  = @iv_tranid
        AND objvers = 'A'
      INTO @DATA(ls_tr_a).
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    rv_stat = eval_trfn_row_status( ls_tr_a ).
  ENDMETHOD.

  METHOD discover_bw_flows.
    TYPES:
      BEGIN OF ty_dtp_row,
        dtp     TYPE rsbkdtp-dtp,
        objvers TYPE rsbkdtp-objvers,
        updmode TYPE rsbkdtp-updmode,
        src     TYPE rsbkdtp-src,
        tgt     TYPE rsbkdtp-tgt,
      END OF ty_dtp_row,

      BEGIN OF ty_chain_step,
        chain_id TYPE rspcchain-chain_id,
        objvers  TYPE rspcchain-objvers,
        type     TYPE rspcchain-type,
        variante TYPE rspcchain-variante,
      END OF ty_chain_step,

      BEGIN OF ty_chain_attr,
        chain_id TYPE rspcchainattr-chain_id,
        objvers  TYPE rspcchainattr-objvers,
      END OF ty_chain_attr.

    DATA: lt_dtps       TYPE STANDARD TABLE OF ty_dtp_row,
          lt_ch_steps   TYPE STANDARD TABLE OF ty_chain_step,
          lt_ch_attrs   TYPE STANDARD TABLE OF ty_chain_attr,
          lt_bq_sources TYPE tt_string.

    CLEAR: ev_error_msg, gt_flows, gt_flows_view.

    IF p_trkey IS INITIAL
       AND s_adso[] IS INITIAL
       AND s_ds[] IS INITIAL
       AND s_chain[] IS INITIAL.
      ev_error_msg =
        'Indique al menos un filtro (Data Transfer P_TRKEY, ADSO S_ADSO, Fuente S_DS o Cadena S_CHAIN) para acotar el alcance.'.
      RETURN.
    ENDIF.

    IF p_trkey IS NOT INITIAL.
      collect_bqtr_datasources_by_tr(
        EXPORTING iv_trkey       = p_trkey
        IMPORTING et_upper_names = lt_bq_sources ).
    ENDIF.

    " 1. Leer Transformaciones RSDS -> ADSO (priorizando versión 'A', respaldando 'M')
    SELECT *
      FROM rstran
      WHERE sourcetype = 'RSDS'
        AND targettype IN ( 'ADSO', 'ADSA' )
        AND objvers    IN ( 'A', 'M' )
        AND targetname IN @s_adso
      INTO TABLE @DATA(lt_trfn).

    IF lt_trfn IS INITIAL.
      ev_error_msg = 'No se encontraron Transformaciones BW (RSDS -> ADSO) para el filtro indicado.'.
      RETURN.
    ENDIF.

    " Ordenar para quedarnos con 'A' primero si existen 'A' y 'M' del mismo TRANID
    SORT lt_trfn BY tranid ASCENDING objvers ASCENDING.
    DELETE ADJACENT DUPLICATES FROM lt_trfn COMPARING tranid.

    " 2. Leer todos los DTPs hacia los ADSOs filtrados
    SELECT dtp, objvers, updmode, src, tgt
      FROM rsbkdtp
      WHERE objvers IN ( 'A', 'M' )
        AND tgt     IN @s_adso
      INTO TABLE @lt_dtps.

    SORT lt_dtps BY dtp ASCENDING objvers ASCENDING.

    " 3. Leer pasos de Cadenas de Procesos (DTP Load y ADSO Activate) + cabeceras activas
    SELECT chain_id, objvers, type, variante
      FROM rspcchain
      WHERE objvers IN ( 'A', 'M' )
        AND ( type = @rspc1_c_type-dtpload OR type = @rspc1_c_type-adsoact )
      INTO TABLE @lt_ch_steps.

    SELECT chain_id, objvers
      FROM rspcchainattr
      WHERE objvers IN ( 'A', 'M' )
      INTO TABLE @lt_ch_attrs.

    SORT lt_ch_attrs BY chain_id ASCENDING objvers ASCENDING.

    " 4. Ensamblar cada flujo extremo a extremo
    LOOP AT lt_trfn INTO DATA(ls_tr).
      DATA(lv_ds_name) = CONV roosourcer( ls_tr-sourcename(30) ).
      DATA(lv_logsys)  = CONV rsslogsys( ls_tr-sourcename+30(10) ).
      DATA(lv_adso)    = CONV rsoadsonm( ls_tr-targetname ).

      IF s_ds[] IS NOT INITIAL AND NOT ( lv_ds_name IN s_ds ).
        CONTINUE.
      ENDIF.

      " Si se filtró por P_TRKEY, validar que pertenezca al Data Transfer
      " (ya sea por coincidencia de nombre base con /GOOG/BQTR_TABLE o mención en RSAABAP)
      IF p_trkey IS NOT INITIAL.
        DATA(lv_ds_up)   = to_upper( any_to_str( lv_ds_name ) ).
        DATA(lv_ds_base) = lv_ds_up.
        REPLACE FIRST OCCURRENCE OF '$F' IN lv_ds_base WITH ''.
        REPLACE FIRST OCCURRENCE OF '$P' IN lv_ds_base WITH ''.
        REPLACE FIRST OCCURRENCE OF '$T' IN lv_ds_base WITH ''.

        DATA(lv_tr_ok) = abap_false.
        IF routine_mentions_trkey( iv_codeid = ls_tr-startroutine
                                   iv_trkey  = p_trkey ) = abap_true.
          lv_tr_ok = abap_true.
        ELSEIF lt_bq_sources IS NOT INITIAL.
          READ TABLE lt_bq_sources TRANSPORTING NO FIELDS
            WITH KEY table_line = lv_ds_base BINARY SEARCH.
          IF sy-subrc = 0.
            lv_tr_ok = abap_true.
          ENDIF.
        ENDIF.

        IF lv_tr_ok = abap_false.
          CONTINUE.
        ENDIF.
      ENDIF.

      DATA(ls_flow) = VALUE ty_flow(
        adso         = lv_adso
        datasource   = lv_ds_name
        logsys       = lv_logsys
        sourcename   = ls_tr-sourcename
        tranid       = ls_tr-tranid
        trfn_stat    = eval_trfn_row_status( ls_tr )
        startroutine = ls_tr-startroutine ).

      " Buscar DTP Delta ('D') y DTP Full ('F') entre esta RSDS y este ADSO
      DATA(lv_full_is_act) = abap_false.
      DATA(lv_dtp_src)     = CONV rsbkdtp-src( ls_tr-sourcename ).
      DATA(lv_dtp_tgt)     = CONV rsbkdtp-tgt( ls_tr-targetname ).
      LOOP AT lt_dtps INTO DATA(ls_dtp)
        WHERE src = lv_dtp_src
          AND tgt = lv_dtp_tgt.
        IF ls_dtp-updmode = 'D'.
          IF ls_flow-dtp_delta IS INITIAL OR ls_dtp-objvers = 'A'.
            ls_flow-dtp_delta = ls_dtp-dtp.
          ENDIF.
        ELSEIF ls_dtp-updmode = 'F'.
          IF ls_flow-dtp_full IS INITIAL OR ls_dtp-objvers = 'A'.
            ls_flow-dtp_full = ls_dtp-dtp.
            IF ls_dtp-objvers = 'A'.
              lv_full_is_act = abap_true.
            ENDIF.
          ENDIF.
        ENDIF.
      ENDLOOP.

      IF ls_flow-dtp_full IS INITIAL.
        ls_flow-dtp_full_stat = 'FALTA CREAR'.
      ELSEIF lv_full_is_act = abap_true.
        ls_flow-dtp_full_stat = 'ACTIVO (OK)'.
      ELSE.
        ls_flow-dtp_full_stat = 'INACTIVO (M)'.
      ENDIF.

      " Vincular Cadena de Procesos (RSPC) por variante ADSO o DTP Delta
      DATA(lv_adso_var) = CONV rspc_variant( lv_adso ).
      DATA(lv_dtp_var)  = CONV rspc_variant( ls_flow-dtp_delta ).

      LOOP AT lt_ch_steps INTO DATA(ls_cs).
        IF ( ls_cs-type = rspc1_c_type-dtpload AND lv_dtp_var IS NOT INITIAL AND ls_cs-variante = lv_dtp_var )
           OR ( ls_cs-type = rspc1_c_type-adsoact AND ls_cs-variante = lv_adso_var ).
          ls_flow-chain_id = ls_cs-chain_id.
          IF ls_cs-objvers = 'A'.
            EXIT.
          ENDIF.
        ENDIF.
      ENDLOOP.

      IF s_chain[] IS NOT INITIAL AND NOT ( ls_flow-chain_id IN s_chain ).
        CONTINUE.
      ENDIF.

      IF ls_flow-chain_id IS INITIAL.
        ls_flow-chain_stat = 'SIN CADENA'.
      ELSE.
        READ TABLE lt_ch_attrs TRANSPORTING NO FIELDS
          WITH KEY chain_id = ls_flow-chain_id
                   objvers  = 'A' BINARY SEARCH.
        IF sy-subrc = 0.
          ls_flow-chain_stat = 'ACTIVA (A)'.
        ELSE.
          ls_flow-chain_stat = 'INACTIVA (M)'.
        ENDIF.
      ENDIF.

      " Evaluar pestaña Campos de la RSDS (Clase de campo / Idioma)
      inspect_rsds_filter(
        EXPORTING iv_datasource = ls_flow-datasource
                  iv_logsys     = ls_flow-logsys
        IMPORTING ev_need_fix   = ls_flow-ds_need_fix
                  ev_info_text  = DATA(lv_ds_inf) ).
      ls_flow-ds_filter_inf = lv_ds_inf.

      refresh_flow_status_and_colors( CHANGING cs_flow = ls_flow ).
      APPEND ls_flow TO gt_flows.
    ENDLOOP.

    SORT gt_flows BY adso ASCENDING datasource ASCENDING.

    IF gt_flows IS INITIAL.
      ev_error_msg =
        'No quedaron flujos BW tras aplicar los filtros (verifique P_TRKEY / S_ADSO / S_DS / S_CHAIN).'.
      RETURN.
    ENDIF.

    rebuild_view_table( ).
  ENDMETHOD.

  METHOD refresh_flow_status_and_colors.
    DATA: lt_todo TYPE tt_string.

    CLEAR cs_flow-t_color.

    " Colorear Paso 1: Pestaña Campos RSDS (Doble clic en 1.FiltroDS)
    IF cs_flow-ds_need_fix = abap_true.
      add_cell_color( EXPORTING iv_fname = 'DS_FILTER_INF' iv_col = 3 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
      IF p_s1_ds = abap_true.
        APPEND '[1.FiltroDS] Quitar filtro RSDS' TO lt_todo.
      ENDIF.
    ELSE.
      add_cell_color( EXPORTING iv_fname = 'DS_FILTER_INF' iv_col = 5 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
    ENDIF.

    " Colorear Paso 2: Estado TRFN (Doble clic en Est.TRFN)
    IF cs_flow-trfn_stat = 'ACTIVA (OK)' OR cs_flow-trfn_stat = 'ACTIVA (SYNC)'.
      add_cell_color( EXPORTING iv_fname = 'TRFN_STAT' iv_col = 5 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
    ELSE.
      add_cell_color( EXPORTING iv_fname = 'TRFN_STAT' iv_col = 6 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
      IF p_s2_tr = abap_true.
        APPEND '[Est.TRFN] Activar TRFN' TO lt_todo.
      ENDIF.
    ENDIF.

    " Colorear Paso 3: DTP Full (Doble clic en 3.DTP Full / Est.Full)
    IF cs_flow-dtp_full_stat = 'ACTIVO (OK)'.
      add_cell_color( EXPORTING iv_fname = 'DTP_FULL'      iv_col = 5 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
      add_cell_color( EXPORTING iv_fname = 'DTP_FULL_STAT' iv_col = 5 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
    ELSE.
      add_cell_color( EXPORTING iv_fname = 'DTP_FULL'      iv_col = 3 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
      add_cell_color( EXPORTING iv_fname = 'DTP_FULL_STAT' iv_col = 3 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
      IF p_s3_dt = abap_true.
        APPEND '[3.DTP Full] Crear DTP Full' TO lt_todo.
      ENDIF.
    ENDIF.

    " Colorear Paso 4: Cadena RSPC (Doble clic en Est.Cadena)
    IF cs_flow-chain_stat = 'ACTIVA (A)'.
      add_cell_color( EXPORTING iv_fname = 'CHAIN_STAT' iv_col = 5 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
    ELSEIF cs_flow-chain_stat = 'INACTIVA (M)'.
      add_cell_color( EXPORTING iv_fname = 'CHAIN_STAT' iv_col = 3 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
      IF p_s4_pc = abap_true.
        APPEND '[Est.Cadena] Activar Cadena' TO lt_todo.
      ENDIF.
    ELSE.
      add_cell_color( EXPORTING iv_fname = 'CHAIN_STAT' iv_col = 7 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
    ENDIF.

    IF lt_todo IS NOT INITIAL.
      CONCATENATE LINES OF lt_todo INTO DATA(lv_todo_txt) SEPARATED BY ' + '.
      cs_flow-estado_global = 'PENDIENTE PROCESAR'.
      IF iv_keep_last_msg = abap_true AND cs_flow-accion_res IS NOT INITIAL.
        cs_flow-accion_res = |{ cs_flow-accion_res }  => Falta: { lv_todo_txt }|.
      ELSEIF cs_flow-accion_res IS INITIAL
             OR cs_flow-accion_res CP 'Pendiente:*'
             OR cs_flow-accion_res CP 'Falta:*'
             OR cs_flow-accion_res CP 'OK -*'.
        cs_flow-accion_res = |Falta: { lv_todo_txt }|.
      ENDIF.
      add_cell_color( EXPORTING iv_fname = 'ESTADO_GLOBAL' iv_col = 3 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
    ELSE.
      cs_flow-estado_global = 'LISTO (100% OK)'.
      IF iv_keep_last_msg = abap_false
         AND ( cs_flow-accion_res IS INITIAL
               OR cs_flow-accion_res CP 'Pendiente:*'
               OR cs_flow-accion_res CP 'Falta:*' ).
        cs_flow-accion_res = 'OK - Sin acciones pendientes'.
      ENDIF.
      add_cell_color( EXPORTING iv_fname = 'ESTADO_GLOBAL' iv_col = 5 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
    ENDIF.
  ENDMETHOD.

  METHOD rebuild_view_table.
    CLEAR gt_flows_view.
    IF p_onlyp = abap_true.
      LOOP AT gt_flows INTO DATA(ls_f)
        WHERE estado_global <> 'LISTO (100% OK)'.
        APPEND ls_f TO gt_flows_view.
      ENDLOOP.
    ELSE.
      gt_flows_view = gt_flows.
    ENDIF.
  ENDMETHOD.

  METHOD enqueue_tlogo_object.
    DATA lx_err TYPE REF TO cx_root.

    CLEAR ev_lock_err.
    IF io_obj IS NOT BOUND.
      RETURN.
    ENDIF.

    TRY.
        TRY.
            CALL METHOD io_obj->('IF_RSO_TLOGO_MAINTAIN~ENQUEUE').
          CATCH cx_sy_dyn_call_error.
            CALL METHOD io_obj->('ENQUEUE').
        ENDTRY.
      CATCH cx_sy_dyn_call_error.
        " Continuar si la clase no requiere/expone ENQUEUE explícito sin parámetros
      CATCH cx_root INTO lx_err.
        ev_lock_err = lx_err->get_text( ).
    ENDTRY.
  ENDMETHOD.

  METHOD dequeue_tlogo_object.
    IF io_obj IS NOT BOUND.
      RETURN.
    ENDIF.

    TRY.
        TRY.
            CALL METHOD io_obj->('IF_RSO_TLOGO_MAINTAIN~DEQUEUE').
          CATCH cx_sy_dyn_call_error.
            CALL METHOD io_obj->('DEQUEUE').
        ENDTRY.
      CATCH cx_root.
    ENDTRY.
  ENDMETHOD.

  METHOD ensure_rso_appl_log_open.
    TRY.
        CALL METHOD ('CL_RSO_APPLICATION_LOG')=>('APPL_LOG_CREATE').
      CATCH cx_root.
    ENDTRY.
  ENDMETHOD.

  METHOD snapshot_bal_handles.
    CLEAR rt_handles.
    CALL FUNCTION 'BAL_GLB_SEARCH_MSG'
      IMPORTING
        e_t_msg_handle = rt_handles
      EXCEPTIONS
        msg_not_found  = 1
        OTHERS         = 2.
  ENDMETHOD.

  METHOD inspect_bal_delta.
    DATA: lt_after TYPE bal_t_msgh,
          ls_mh    LIKE LINE OF lt_after,
          ls_msg   TYPE bal_s_msg,
          lv_txt   TYPE string.

    CLEAR: ev_has_hard_err, ev_err_txt, ev_warn_txt.

    CALL FUNCTION 'BAL_GLB_SEARCH_MSG'
      IMPORTING
        e_t_msg_handle = lt_after
      EXCEPTIONS
        msg_not_found  = 1
        OTHERS         = 2.

    LOOP AT lt_after INTO ls_mh.
      IF it_before IS NOT INITIAL.
        READ TABLE it_before TRANSPORTING NO FIELDS
          WITH KEY table_line = ls_mh.
        IF sy-subrc = 0.
          CONTINUE.
        ENDIF.
      ENDIF.

      CLEAR ls_msg.
      CALL FUNCTION 'BAL_LOG_MSG_READ'
        EXPORTING
          i_s_msg_handle = ls_mh
        IMPORTING
          e_s_msg        = ls_msg
        EXCEPTIONS
          log_not_found  = 1
          msg_not_found  = 2
          OTHERS         = 3.
      IF sy-subrc <> 0.
        CONTINUE.
      ENDIF.

      CLEAR lv_txt.
      IF ls_msg-msgid IS NOT INITIAL.
        MESSAGE ID ls_msg-msgid
                TYPE 'S'
                NUMBER ls_msg-msgno
                WITH ls_msg-msgv1 ls_msg-msgv2 ls_msg-msgv3 ls_msg-msgv4
                INTO lv_txt.
      ENDIF.

      IF ls_msg-msgty = 'E' OR ls_msg-msgty = 'A' OR ls_msg-msgty = 'X'.
        ev_has_hard_err = abap_true.
        IF lv_txt IS NOT INITIAL.
          DATA(lv_one_err) = |[{ ls_msg-msgid }-{ ls_msg-msgno }: { lv_txt }]|.
          IF ev_err_txt IS INITIAL.
            ev_err_txt = lv_one_err.
          ELSEIF NOT ( ev_err_txt CS lv_one_err ) AND strlen( ev_err_txt ) < 160.
            ev_err_txt = |{ ev_err_txt } { lv_one_err }|.
          ENDIF.
        ENDIF.
      ELSEIF ls_msg-msgty = 'W'.
        IF ev_warn_txt IS INITIAL AND lv_txt IS NOT INITIAL.
          ev_warn_txt = |[Warn { ls_msg-msgid }-{ ls_msg-msgno }: { lv_txt }]|.
        ENDIF.
      ENDIF.
    ENDLOOP.

    IF ev_err_txt IS INITIAL.
      DATA(lv_rso_err) = read_rso_appl_log_error( ).
      IF lv_rso_err IS NOT INITIAL.
        ev_has_hard_err = abap_true.
        ev_err_txt      = lv_rso_err.
      ENDIF.
    ENDIF.
  ENDMETHOD.

  METHOD exec_sub_step1_rsds.
    DATA: lo_ds      TYPE REF TO cl_rsds_rsds,
          lt_bal_bef TYPE bal_t_msgh,
          lv_subrc   TYPE sysubrc,
          lv_cto     TYPE rs_bool,
          lv_chg_pre TYPE abap_bool,
          lv_chg_pos TYPE abap_bool,
          lx_err     TYPE REF TO cx_root.

    CLEAR: ev_changed, ev_msg, ev_error.
    lv_cto = COND rs_bool( WHEN iv_cto = abap_true THEN rs_c_true ELSE rs_c_false ).

    " 1. Limpiar todas las columnas de selección/idioma en RSDSSEGFD (SELECTION, SELOPTS=7, SELTYPE/FDTYPE='Campo de idioma')
    "    y desmarcar LANGUDEPFL en cabecera RSDS antes de instanciar CL_RSDS_RSDS
    clean_rsdssegfd_table_rows(
      EXPORTING iv_datasource = iv_datasource
                iv_logsys     = iv_logsys
                iv_only_lang  = iv_only_lang
      IMPORTING ev_any_chg    = lv_chg_pre ).

    clear_rsds_header_langudepfl(
      iv_datasource = iv_datasource
      iv_logsys     = iv_logsys ).

    COMMIT WORK AND WAIT.

    " 2. Instanciar CL_RSDS_RSDS en sesión limpia, guardar y activar la RSDS
    TRY.
        ensure_rso_appl_log_open( ).

        CALL METHOD cl_rsds_rsds=>create_object
          EXPORTING
            i_datasource   = iv_datasource
            i_logsys       = iv_logsys
            i_new          = rs_c_false
            i_modify       = rs_c_true
            i_with_cto     = lv_cto
          RECEIVING
            r_r_datasource = lo_ds.

        lo_ds->if_rso_tlogo_maintain~prepare( ).

        lo_ds->if_rso_tlogo_maintain~save(
          EXPORTING
            i_with_cto = lv_cto ).

        lt_bal_bef = snapshot_bal_handles( ).

        lo_ds->if_rso_tlogo_maintain~activate(
          EXPORTING
            i_with_cto = lv_cto
          IMPORTING
            e_subrc    = lv_subrc ).

        IF lv_subrc <> 0.
          inspect_bal_delta(
            EXPORTING it_before   = lt_bal_bef
            IMPORTING ev_err_txt  = DATA(lv_ds_err)
                      ev_warn_txt = DATA(lv_ds_warn) ).
          DATA(lv_ds_log) = COND string(
            WHEN lv_ds_err IS NOT INITIAL THEN lv_ds_err ELSE lv_ds_warn ).
          ev_error = abap_true.
          ev_msg   = |Error activar RSDS (subrc={ lv_subrc }) { lv_ds_log }|.
          ROLLBACK WORK.
          dequeue_tlogo_object( lo_ds ).
          RETURN.
        ENDIF.

        COMMIT WORK AND WAIT.
        dequeue_tlogo_object( lo_ds ).

        " 3. Re-seleccionar filas frescas ('A' y 'M') tras activate() por si ODP/prepare()
        "    volvió a proponer SELOPTS='7' o 'Campo de idioma', asegurando limpieza total en BD
        clean_rsdssegfd_table_rows(
          EXPORTING iv_datasource = iv_datasource
                    iv_logsys     = iv_logsys
                    iv_only_lang  = iv_only_lang
          IMPORTING ev_any_chg    = lv_chg_pos ).

        clear_rsds_header_langudepfl(
          iv_datasource = iv_datasource
          iv_logsys     = iv_logsys ).

        COMMIT WORK AND WAIT.

        ev_changed = abap_true.
        ev_msg     = 'RSDS filtro quitado y activada'.
      CATCH cx_root INTO lx_err.
        ev_error = abap_true.
        ev_msg   = |Excepción RSDS: { lx_err->get_text( ) }|.
        ROLLBACK WORK.
        dequeue_tlogo_object( lo_ds ).
    ENDTRY.
  ENDMETHOD.

  METHOD step1_fix_and_activate_rsds.
    CLEAR: ev_changed, ev_msg, ev_error.

    IF is_flow-ds_need_fix = abap_false.
      ev_msg = 'RSDS sin filtro'.
      RETURN.
    ENDIF.

    " Ejecutar en sub-sesión limpia para evitar cachés estáticos de CL_RSDS_RSDS / CL_RSTRAN_TRFN
    FREE MEMORY ID 'ZBQTR_POST_SUB'.
    SUBMIT (sy-repid)
      WITH p_subact = 'RSDS'
      WITH p_subds  = is_flow-datasource
      WITH p_subls  = is_flow-logsys
      WITH p_subol  = p_onlylg
      WITH p_subct  = p_cto
      AND RETURN.

    IMPORT chg = ev_changed
           err = ev_error
           msg = ev_msg
      FROM MEMORY ID 'ZBQTR_POST_SUB'.
    FREE MEMORY ID 'ZBQTR_POST_SUB'.

    IF ev_error = abap_true.
      RETURN.
    ENDIF.

    " Verificación real contra BD (RSDSSEGFD versión 'A') antes de dar por eliminado el filtro
    inspect_rsds_filter(
      EXPORTING iv_datasource = is_flow-datasource
                iv_logsys     = is_flow-logsys
      IMPORTING ev_need_fix   = DATA(lv_still_need)
                ev_info_text  = DATA(lv_rem_txt) ).

    IF lv_still_need = abap_true.
      ev_error   = abap_true.
      ev_changed = abap_false.
      ev_msg     = |Filtro RSDS aún presente tras activar: { lv_rem_txt }|.
    ELSE.
      ev_changed = abap_true.
      IF ev_msg IS INITIAL.
        ev_msg = 'RSDS filtro quitado y activada'.
      ENDIF.
    ENDIF.
  ENDMETHOD.

  METHOD read_routine_lines_from_db.
    DATA: lr_abap  TYPE REF TO data,
          lv_where TYPE string.

    FIELD-SYMBOLS: <lt_abap> TYPE STANDARD TABLE,
                   <lv_line> TYPE any.

    CLEAR rt_lines.
    IF iv_codeid IS INITIAL
       OR gs_abap_sch-col_codeid IS INITIAL
       OR gs_abap_sch-col_line IS INITIAL.
      RETURN.
    ENDIF.

    CREATE DATA lr_abap TYPE STANDARD TABLE OF ('RSAABAP').
    ASSIGN lr_abap->* TO <lt_abap>.

    IF iv_force_objvers IS NOT INITIAL.
      lv_where =
        |{ gs_abap_sch-col_codeid } = { cl_abap_dyn_prg=>quote( any_to_str( iv_codeid ) ) } AND | &&
        |{ gs_abap_sch-col_objvers } = { cl_abap_dyn_prg=>quote( any_to_str( iv_force_objvers ) ) }|.
      SELECT * FROM ('RSAABAP') INTO TABLE <lt_abap> WHERE (lv_where).
    ELSE.
      lv_where =
        |{ gs_abap_sch-col_codeid } = { cl_abap_dyn_prg=>quote( any_to_str( iv_codeid ) ) } AND | &&
        |{ gs_abap_sch-col_objvers } = 'A'|.
      SELECT * FROM ('RSAABAP') INTO TABLE <lt_abap> WHERE (lv_where).

      IF <lt_abap> IS INITIAL.
        lv_where =
          |{ gs_abap_sch-col_codeid } = { cl_abap_dyn_prg=>quote( any_to_str( iv_codeid ) ) } AND | &&
          |{ gs_abap_sch-col_objvers } = 'M'|.
        SELECT * FROM ('RSAABAP') INTO TABLE <lt_abap> WHERE (lv_where).
      ENDIF.
    ENDIF.

    IF <lt_abap> IS INITIAL.
      RETURN.
    ENDIF.

    IF gs_abap_sch-col_lineno IS NOT INITIAL.
      SORT <lt_abap> BY (gs_abap_sch-col_lineno) ASCENDING.
    ENDIF.

    LOOP AT <lt_abap> ASSIGNING FIELD-SYMBOL(<ls_row>).
      UNASSIGN <lv_line>.
      ASSIGN COMPONENT gs_abap_sch-col_line OF STRUCTURE <ls_row> TO <lv_line>.
      IF sy-subrc = 0 AND <lv_line> IS ASSIGNED.
        APPEND INITIAL LINE TO rt_lines ASSIGNING FIELD-SYMBOL(<ls_src>).
        <ls_src>-line = <lv_line>.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD write_rsaabap_version_rows.
    DATA: lr_buf       TYPE REF TO data,
          lv_del_where TYPE string,
          lv_lno       TYPE i.

    FIELD-SYMBOLS: <lt_buf> TYPE STANDARD TABLE,
                   <lv_cid> TYPE any,
                   <lv_ver> TYPE any,
                   <lv_ln>  TYPE any.

    IF iv_codeid IS INITIAL OR it_clean_rows IS INITIAL.
      RETURN.
    ENDIF.

    CREATE DATA lr_buf TYPE STANDARD TABLE OF ('RSAABAP').
    ASSIGN lr_buf->* TO <lt_buf>.
    <lt_buf> = it_clean_rows.

    LOOP AT <lt_buf> ASSIGNING FIELD-SYMBOL(<ls_b>).
      lv_lno = sy-tabix.
      ASSIGN COMPONENT gs_abap_sch-col_codeid  OF STRUCTURE <ls_b> TO <lv_cid>.
      ASSIGN COMPONENT gs_abap_sch-col_objvers OF STRUCTURE <ls_b> TO <lv_ver>.
      ASSIGN COMPONENT gs_abap_sch-col_lineno  OF STRUCTURE <ls_b> TO <lv_ln>.
      IF <lv_cid> IS ASSIGNED.
        <lv_cid> = iv_codeid.
      ENDIF.
      IF <lv_ver> IS ASSIGNED.
        <lv_ver> = iv_objvers.
      ENDIF.
      IF <lv_ln> IS ASSIGNED.
        <lv_ln> = lv_lno.
      ENDIF.
    ENDLOOP.

    lv_del_where =
      |{ gs_abap_sch-col_codeid } = { cl_abap_dyn_prg=>quote( any_to_str( iv_codeid ) ) } AND | &&
      |{ gs_abap_sch-col_objvers } = { cl_abap_dyn_prg=>quote( any_to_str( iv_objvers ) ) }|.

    DELETE FROM ('RSAABAP') WHERE (lv_del_where).
    INSERT ('RSAABAP') FROM TABLE <lt_buf>.
  ENDMETHOD.

  METHOD heal_rsaabap_m_from_a.
    DATA: lt_cids  TYPE STANDARD TABLE OF rscodeid WITH DEFAULT KEY,
          lr_src_a TYPE REF TO data,
          lv_where TYPE string.

    FIELD-SYMBOLS: <lt_src_a> TYPE STANDARD TABLE,
                   <lv_end_f> TYPE any.

    IF iv_tranid IS INITIAL
       OR gs_abap_sch-col_codeid IS INITIAL
       OR gs_abap_sch-col_objvers IS INITIAL
       OR gs_abap_sch-col_lineno IS INITIAL.
      RETURN.
    ENDIF.

    SELECT SINGLE *
      FROM rstran
      WHERE tranid  = @iv_tranid
        AND objvers = 'A'
      INTO @DATA(ls_tr_a).
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    IF ls_tr_a-startroutine IS NOT INITIAL.
      APPEND ls_tr_a-startroutine TO lt_cids.
    ENDIF.
    ASSIGN COMPONENT 'ENDROUTINE' OF STRUCTURE ls_tr_a TO <lv_end_f>.
    IF <lv_end_f> IS ASSIGNED AND <lv_end_f> IS NOT INITIAL.
      APPEND CONV rscodeid( <lv_end_f> ) TO lt_cids.
    ENDIF.

    LOOP AT lt_cids INTO DATA(lv_cid).
      CREATE DATA lr_src_a TYPE STANDARD TABLE OF ('RSAABAP').
      ASSIGN lr_src_a->* TO <lt_src_a>.
      lv_where =
        |{ gs_abap_sch-col_codeid } = { cl_abap_dyn_prg=>quote( any_to_str( lv_cid ) ) } AND | &&
        |{ gs_abap_sch-col_objvers } = 'A'|.
      SELECT * FROM ('RSAABAP') INTO TABLE <lt_src_a> WHERE (lv_where).
      IF <lt_src_a> IS NOT INITIAL.
        SORT <lt_src_a> BY (gs_abap_sch-col_lineno) ASCENDING.
        write_rsaabap_version_rows(
          iv_codeid     = lv_cid
          iv_objvers    = 'M'
          it_clean_rows = <lt_src_a> ).
      ENDIF.
    ENDLOOP.
    COMMIT WORK AND WAIT.
  ENDMETHOD.

  METHOD is_rout_tadir_used.
    DATA lv_obj TYPE tadir-object.

    rv_used = abap_false.
    SELECT SINGLE object
      FROM tadir
      WHERE pgmid  = 'R3TR'
        AND object = 'ROUT'
      INTO @lv_obj.
    IF sy-subrc = 0.
      rv_used = abap_true.
    ENDIF.
  ENDMETHOD.

  METHOD sync_rout_tadir_for_trfn.
    DATA: lt_codeids     TYPE STANDARD TABLE OF rscodeid WITH DEFAULT KEY,
          lr_steprout    TYPE REF TO data,
          lv_trfn_obj    TYPE tadir-obj_name,
          lv_rout_obj    TYPE tadir-obj_name,
          lv_cur_devc    TYPE tadir-devclass,
          lv_target_devc TYPE tadir-devclass,
          lv_srcsys      TYPE tadir-srcsystem,
          lv_where_sr    TYPE string,
          lt_comp_names  TYPE tt_string.

    FIELD-SYMBOLS: <lt_sr_rows> TYPE STANDARD TABLE,
                   <lv_cid_fld> TYPE any.

    IF iv_tranid IS INITIAL OR is_rout_tadir_used( ) = abap_false.
      RETURN.
    ENDIF.

    lv_trfn_obj = iv_tranid.
    SELECT SINGLE devclass, srcsystem
      FROM tadir
      WHERE pgmid    = 'R3TR'
        AND object   = 'TRFN'
        AND obj_name = @lv_trfn_obj
      INTO @DATA(ls_trfn_tadir).

    lv_target_devc = COND tadir-devclass(
      WHEN sy-subrc = 0 AND ls_trfn_tadir-devclass IS NOT INITIAL
      THEN ls_trfn_tadir-devclass
      ELSE '$TMP' ).
    lv_srcsys = COND tadir-srcsystem(
      WHEN sy-subrc = 0 AND ls_trfn_tadir-srcsystem IS NOT INITIAL
      THEN ls_trfn_tadir-srcsystem
      ELSE sy-sysid ).

    " Recolectar todas las rutinas activas asociadas a la transformación
    SELECT SINGLE *
      FROM rstran
      WHERE tranid  = @iv_tranid
        AND objvers = 'A'
      INTO @DATA(ls_tr_act).
    IF sy-subrc = 0.
      lt_comp_names = VALUE #(
        ( |STARTROUTINE| )
        ( |ENDROUTINE| )
        ( |GLBCODE| )
        ( |GLBCODE2| )
        ( |EXPERT| ) ).
      LOOP AT lt_comp_names INTO DATA(lv_cname).
        UNASSIGN <lv_cid_fld>.
        ASSIGN COMPONENT lv_cname OF STRUCTURE ls_tr_act TO <lv_cid_fld>.
        IF <lv_cid_fld> IS ASSIGNED AND <lv_cid_fld> IS NOT INITIAL.
          APPEND CONV rscodeid( <lv_cid_fld> ) TO lt_codeids.
        ENDIF.
      ENDLOOP.
    ENDIF.

    SELECT SINGLE tabname
      FROM dd02l
      WHERE tabname  = 'RSTRANSTEPROUT'
        AND as4local = 'A'
      INTO @DATA(lv_sr_tab).
    IF sy-subrc = 0.
      TRY.
          CREATE DATA lr_steprout TYPE STANDARD TABLE OF ('RSTRANSTEPROUT').
          ASSIGN lr_steprout->* TO <lt_sr_rows>.
          lv_where_sr =
            |TRANID = { cl_abap_dyn_prg=>quote( any_to_str( iv_tranid ) ) } AND OBJVERS = 'A'|.
          SELECT * FROM ('RSTRANSTEPROUT') INTO TABLE <lt_sr_rows> WHERE (lv_where_sr).
          LOOP AT <lt_sr_rows> ASSIGNING FIELD-SYMBOL(<ls_srr>).
            UNASSIGN <lv_cid_fld>.
            ASSIGN COMPONENT 'CODEID' OF STRUCTURE <ls_srr> TO <lv_cid_fld>.
            IF <lv_cid_fld> IS ASSIGNED AND <lv_cid_fld> IS NOT INITIAL.
              APPEND CONV rscodeid( <lv_cid_fld> ) TO lt_codeids.
            ENDIF.
          ENDLOOP.
        CATCH cx_root.
      ENDTRY.
    ENDIF.

    SORT lt_codeids.
    DELETE ADJACENT DUPLICATES FROM lt_codeids.

    LOOP AT lt_codeids INTO DATA(lv_cid) WHERE table_line IS NOT INITIAL.
      lv_rout_obj = lv_cid.
      CLEAR lv_cur_devc.
      SELECT SINGLE devclass
        FROM tadir
        WHERE pgmid    = 'R3TR'
          AND object   = 'ROUT'
          AND obj_name = @lv_rout_obj
        INTO @lv_cur_devc.

      IF sy-subrc <> 0
         OR ( lv_cur_devc = '$TMP' AND lv_target_devc <> '$TMP' ).
        CALL FUNCTION 'TR_TADIR_INTERFACE'
          EXPORTING
            wi_test_modus      = ' '
            wi_tadir_pgmid     = 'R3TR'
            wi_tadir_object    = 'ROUT'
            wi_tadir_obj_name  = lv_rout_obj
            wi_tadir_srcsystem = lv_srcsys
            wi_tadir_author    = sy-uname
            wi_tadir_devclass  = lv_target_devc
          EXCEPTIONS
            OTHERS             = 1.
      ENDIF.
    ENDLOOP.

    COMMIT WORK AND WAIT.
  ENDMETHOD.

  METHOD read_rso_appl_log_error.
    DATA: lt_rs_msg TYPE rs_t_msg,
          lv_txt    TYPE string.

    FIELD-SYMBOLS <ls_msg> TYPE bal_s_msg.

    CLEAR rv_err_txt.
    cl_rso_application_log=>appl_log_msg_read(
      IMPORTING
        e_t_msg = lt_rs_msg ).

    LOOP AT lt_rs_msg ASSIGNING <ls_msg>
      WHERE msgty = 'E' OR msgty = 'A' OR msgty = 'X'.
      MESSAGE ID <ls_msg>-msgid
              TYPE 'S'
              NUMBER <ls_msg>-msgno
              WITH <ls_msg>-msgv1 <ls_msg>-msgv2 <ls_msg>-msgv3 <ls_msg>-msgv4
              INTO lv_txt.
      IF lv_txt IS NOT INITIAL.
        rv_err_txt = |[{ <ls_msg>-msgid }-{ <ls_msg>-msgno }: { lv_txt }]|.
        RETURN.
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD try_rsdg_trfn_activate.
    DATA: lv_prog  TYPE rsvar-report VALUE 'RSDG_TRFN_ACTIVATE',
          lv_trdir TYPE trdir-name,
          lt_rspar TYPE STANDARD TABLE OF rsparams,
          lv_found TYPE abap_bool VALUE abap_false.

    IF iv_tranid IS INITIAL.
      RETURN.
    ENDIF.

    SELECT SINGLE name
      FROM trdir
      WHERE name = 'RSDG_TRFN_ACTIVATE'
      INTO @lv_trdir.
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    CALL FUNCTION 'RS_REFRESH_FROM_SELECTOPTIONS'
      EXPORTING
        curr_report     = lv_prog
      TABLES
        selection_table = lt_rspar
      EXCEPTIONS
        OTHERS          = 1.
    IF sy-subrc <> 0 OR lt_rspar IS INITIAL.
      RETURN.
    ENDIF.

    LOOP AT lt_rspar ASSIGNING FIELD-SYMBOL(<fs_p>).
      DATA(lv_sn) = to_upper( any_to_str( <fs_p>-selname ) ).
      IF lv_sn = 'TRANID'
         OR lv_sn = 'I_TRANID'
         OR lv_sn = 'P_TRANID'
         OR lv_sn = 'S_TRANID'
         OR lv_sn CS 'TRANID'.
        IF <fs_p>-kind = 'S'.
          <fs_p>-sign   = 'I'.
          <fs_p>-option = 'EQ'.
        ENDIF.
        <fs_p>-low = iv_tranid.
        CLEAR <fs_p>-high.
        lv_found = abap_true.
      ELSEIF lv_sn CS 'SIMU' OR lv_sn CS 'CHECK'.
        CLEAR: <fs_p>-low, <fs_p>-high, <fs_p>-sign, <fs_p>-option.
      ENDIF.
    ENDLOOP.

    IF lv_found = abap_false.
      RETURN.
    ENDIF.

    TRY.
        SUBMIT ('RSDG_TRFN_ACTIVATE')
          WITH SELECTION-TABLE lt_rspar
          EXPORTING LIST TO MEMORY
          AND RETURN.
        CALL FUNCTION 'LIST_FREE_MEMORY'
          EXCEPTIONS
            OTHERS = 0.
        COMMIT WORK AND WAIT.
      CATCH cx_root.
    ENDTRY.
  ENDMETHOD.

  METHOD exec_sub_step2_trfn.
    DATA: lo_trfn     TYPE REF TO cl_rstran_trfn,
          lv_lock_err TYPE string,
          lt_bal_bef  TYPE bal_t_msgh,
          lv_subrc    TYPE sysubrc,
          lv_cto      TYPE rs_bool,
          lx_err      TYPE REF TO cx_root.

    CLEAR: ev_msg, ev_error.
    lv_cto = COND rs_bool( WHEN iv_cto = abap_true THEN rs_c_true ELSE rs_c_false ).

    TRY.
        " Saneamiento preventivo: asegurar que 'M' en RSAABAP tenga el código íntegro de 'A'
        heal_rsaabap_m_from_a( iv_tranid ).

        ensure_rso_appl_log_open( ).

        lo_trfn = cl_rstran_trfn=>factory(
          EXPORTING
            i_tranid = iv_tranid ).

        enqueue_tlogo_object(
          EXPORTING io_obj      = lo_trfn
          IMPORTING ev_lock_err = lv_lock_err ).
        IF lv_lock_err IS NOT INITIAL.
          ev_error = abap_true.
          ev_msg   = |TRFN bloqueada en edición: { lv_lock_err }|.
          RETURN.
        ENDIF.

        lo_trfn->if_rso_tlogo_maintain~prepare( ).

        lt_bal_bef = snapshot_bal_handles( ).

        lo_trfn->if_rso_tlogo_maintain~save(
          EXPORTING
            i_with_cto = lv_cto
          IMPORTING
            e_subrc    = lv_subrc ).

        IF lv_subrc <> 0.
          inspect_bal_delta(
            EXPORTING it_before       = lt_bal_bef
            IMPORTING ev_has_hard_err = DATA(lv_save_hard_err)
                      ev_err_txt      = DATA(lv_save_err)
                      ev_warn_txt     = DATA(lv_save_warn) ).
          IF lv_save_hard_err = abap_true.
            DATA(lv_save_log) = COND string(
              WHEN lv_save_err IS NOT INITIAL THEN lv_save_err ELSE lv_save_warn ).
            ev_error = abap_true.
            ev_msg   = |Error guardar TRFN (subrc={ lv_subrc }) { lv_save_log }|.
            ROLLBACK WORK.
            dequeue_tlogo_object( lo_trfn ).
            RETURN.
          ENDIF.
        ENDIF.

        lt_bal_bef = snapshot_bal_handles( ).

        lo_trfn->if_rso_tlogo_maintain~activate(
          EXPORTING
            i_force_activation = abap_true
            i_with_cto         = lv_cto
          IMPORTING
            e_subrc            = lv_subrc ).

        DATA(lv_act_hard_err) = abap_false.
        DATA(lv_act_err)      = VALUE string( ).
        DATA(lv_act_warn)     = VALUE string( ).

        IF lv_subrc <> 0.
          inspect_bal_delta(
            EXPORTING it_before       = lt_bal_bef
            IMPORTING ev_has_hard_err = lv_act_hard_err
                      ev_err_txt      = lv_act_err
                      ev_warn_txt     = lv_act_warn ).
        ENDIF.

        IF lv_subrc = 0 OR lv_act_hard_err = abap_false.
          COMMIT WORK AND WAIT.
          dequeue_tlogo_object( lo_trfn ).

          " Si la TRFN seguía con marca INA en RSTRAN, respaldar con el activador estándar RSDG_TRFN_ACTIVATE
          IF eval_trfn_status_from_db( iv_tranid ) <> 'ACTIVA (OK)'.
            try_rsdg_trfn_activate( iv_tranid ).
          ENDIF.

          IF eval_trfn_status_from_db( iv_tranid ) = 'ACTIVA (OK)'.
            sync_rout_tadir_for_trfn( iv_tranid ).
            ev_msg = 'TRFN activada OK'.
            RETURN.
          ENDIF.
        ENDIF.

        DATA(lv_act_log) = COND string(
          WHEN lv_act_err IS NOT INITIAL THEN lv_act_err
          WHEN lv_act_warn IS NOT INITIAL THEN lv_act_warn
          ELSE '' ).
        IF lv_act_log IS INITIAL AND sy-msgid IS NOT INITIAL.
          DATA lv_sy_txt TYPE string.
          MESSAGE ID sy-msgid TYPE 'S' NUMBER sy-msgno
                  WITH sy-msgv1 sy-msgv2 sy-msgv3 sy-msgv4 INTO lv_sy_txt.
          IF lv_sy_txt IS NOT INITIAL.
            lv_act_log = |[{ sy-msgid }-{ sy-msgno }: { lv_sy_txt }]|.
          ENDIF.
        ENDIF.

        ev_error = abap_true.
        ev_msg   = |Error activar TRFN (subrc={ lv_subrc }) { lv_act_log }|.
        ROLLBACK WORK.
        dequeue_tlogo_object( lo_trfn ).
      CATCH cx_root INTO lx_err.
        ev_error = abap_true.
        ev_msg   = |Excepción TRFN: { lx_err->get_text( ) }|.
        ROLLBACK WORK.
        dequeue_tlogo_object( lo_trfn ).
    ENDTRY.
  ENDMETHOD.

  METHOD step2_touch_and_activate_trfn.
    CLEAR: ev_msg, ev_error.

    " Ejecutar en sub-sesión limpia para evitar instancias cacheadas de CL_RSTRAN_TRFN / CL_RSDS_RSDS
    FREE MEMORY ID 'ZBQTR_POST_SUB'.
    SUBMIT (sy-repid)
      WITH p_subact = 'TRFN'
      WITH p_subtr  = is_flow-tranid
      WITH p_subct  = p_cto
      AND RETURN.

    IMPORT err = ev_error
           msg = ev_msg
      FROM MEMORY ID 'ZBQTR_POST_SUB'.
    FREE MEMORY ID 'ZBQTR_POST_SUB'.

    IF ev_error = abap_false.
      IF eval_trfn_status_from_db( is_flow-tranid ) <> 'ACTIVA (OK)'.
        ev_error = abap_true.
        ev_msg   = |La transformación { is_flow-tranid } continúa INACTIVA en RSTRAN tras el intento de activación.|.
      ELSEIF ev_msg IS INITIAL.
        ev_msg = 'TRFN activada OK'.
      ENDIF.
    ENDIF.
  ENDMETHOD.

  METHOD step3_ensure_full_dtp.
    DATA: lo_dtp         TYPE REF TO cl_rsbk_dtp,
          lv_dtpnm_empty TYPE rsbkdtpnm,
          ls_dtp         TYPE rsbkdtp,
          lo_collection  TYPE REF TO cl_rsbk_dtp_collection,
          lv_objnm       TYPE sobj_name,
          ls_tlogo       TYPE rstran_s_tlogo,
          lt_tlogo       TYPE rstran_t_tlogo,
          lv_updmode     TYPE rsbupdmode VALUE 'F',
          lv_cto         TYPE rs_bool,
          lx_err         TYPE REF TO cx_root.

    CLEAR: ev_dtp_full, ev_created, ev_msg, ev_error.
    lv_cto = COND rs_bool( WHEN p_cto = abap_true THEN rs_c_true ELSE rs_c_false ).

    " 1. Si ya existe un DTP Full activo, no duplicar
    IF is_flow-dtp_full IS NOT INITIAL AND is_flow-dtp_full_stat = 'ACTIVO (OK)'.
      ev_dtp_full = is_flow-dtp_full.
      ev_msg      = |DTP Full ya activo ({ is_flow-dtp_full })|.
      RETURN.
    ENDIF.

    TRY.
        IF is_flow-dtp_full IS NOT INITIAL.
          " Existe en versión M inactiva -> solo activar
          lv_objnm    = is_flow-dtp_full.
          ev_dtp_full = is_flow-dtp_full.

          CREATE OBJECT lo_collection.
          lo_collection->add_tlogo( EXPORTING i_objnm = lv_objnm ).
          lo_collection->activate(
            EXPORTING
              i_with_cto            = lv_cto
              i_force_activation    = abap_true
              i_show_check_protocol = abap_false
              i_with_check          = abap_false ).
          COMMIT WORK AND WAIT.
          ev_created = abap_true.
          ev_msg     = |DTP Full activado ({ ev_dtp_full })|.
          RETURN.
        ENDIF.

        " 2. Crear nuevo DTP Full (extracción directa desde RSDS ODP sin PSA)
        ls_tlogo-tlogo = 'RSDS'.
        ls_tlogo-objnm = is_flow-sourcename.
        APPEND ls_tlogo TO lt_tlogo.

        ls_tlogo-tlogo = 'TRFN'.
        ls_tlogo-objnm = is_flow-tranid.
        APPEND ls_tlogo TO lt_tlogo.

        ls_tlogo-tlogo = 'ADSO'.
        ls_tlogo-objnm = is_flow-adso.
        APPEND ls_tlogo TO lt_tlogo.

        lo_dtp = cl_rsbk_dtp=>factory( i_dtp = lv_dtpnm_empty ).
        lo_dtp->copy_nvers_from_tlogo_list( i_t_tlogo = lt_tlogo ).
        lo_dtp->if_rsbk_dtp_maintain~set_updmode( lv_updmode ).

        ls_dtp      = lo_dtp->if_rsbk_dtp_display~get_dtp( ).
        lv_objnm    = ls_dtp-dtp.
        ev_dtp_full = ls_dtp-dtp.

        CREATE OBJECT lo_collection.
        lo_collection->add_tlogo( EXPORTING i_objnm = lv_objnm ).
        lo_collection->save( EXPORTING i_with_cto = lv_cto ).
        lo_collection->activate(
          EXPORTING
            i_with_cto            = lv_cto
            i_force_activation    = abap_true
            i_show_check_protocol = abap_false
            i_with_check          = abap_false ).

        lo_dtp->dequeue_dtp_for_request( ).
        COMMIT WORK AND WAIT.

        ev_created = abap_true.
        ev_msg     = |DTP Full creado ({ ev_dtp_full })|.
      CATCH cx_root INTO lx_err.
        ev_error = abap_true.
        ev_msg   = |Excepción DTP Full: { lx_err->get_text( ) }|.
        ROLLBACK WORK.
    ENDTRY.
  ENDMETHOD.

  METHOD step4_activate_chain_no_sched.
    DATA: lo_chain      TYPE REF TO cl_rspc_chain,
          lo_obj_descr  TYPE REF TO cl_abap_objectdescr,
          lo_ptype      TYPE REF TO cl_abap_datadescr,
          lr_pval       TYPE REF TO data,
          lr_conflicts  TYPE REF TO data,
          lt_parmbind   TYPE abap_parmbind_tab,
          lt_excpbind   TYPE abap_excpbind_tab,
          lt_variant    TYPE rspc_t_variante,
          lv_has_noplan TYPE abap_bool VALUE abap_false,
          lv_cto        TYPE rs_bool,
          lv_act_rc     TYPE sysubrc,
          lv_conf_cnt   TYPE i VALUE 0,
          lv_act_chk    TYPE rspcchainattr-chain_id,
          lx_err        TYPE REF TO cx_root.

    FIELD-SYMBOLS: <lv_pval> TYPE any,
                   <lt_co>   TYPE ANY TABLE.

    CLEAR: ev_msg, ev_error.

    IF is_flow-chain_id IS INITIAL.
      ev_msg = 'Sin cadena asociada'.
      RETURN.
    ENDIF.

    lv_cto = COND rs_bool( WHEN p_cto = abap_true THEN rs_c_true ELSE rs_c_false ).

    CREATE OBJECT lo_chain
      EXPORTING
        i_chain         = is_flow-chain_id
        i_objvers       = rs_c_objvers-modified
        i_t_variant     = lt_variant
        i_with_dialog   = ''
        i_new           = abap_false
      EXCEPTIONS
        aborted_by_user = 1
        not_unique      = 2
        wrong_name      = 3
        display_only    = 4
        OTHERS          = 5.

    IF sy-subrc <> 0 OR lo_chain IS NOT BOUND.
      ev_error = abap_true.
      ev_msg   = |No se pudo abrir cadena { is_flow-chain_id } (subrc={ sy-subrc })|.
      RETURN.
    ENDIF.

    " Activar metadatos ('M' -> 'A') pasando I_NOPLAN = 'X' e I_GUI = '' para NO planificar
    " ni levantar diálogos/jobs BI_PROCESS_TRIGGER en SM37 (especialmente en cadenas Streaming)
    TRY.
        lo_obj_descr ?= cl_abap_typedescr=>describe_by_object_ref( lo_chain ).
        READ TABLE lo_obj_descr->methods INTO DATA(ls_act_meth)
          WITH KEY name = 'ACTIVATE'.

        IF sy-subrc = 0.
          LOOP AT ls_act_meth-parameters INTO DATA(ls_prm).
            IF ls_prm-parm_kind = cl_abap_objectdescr=>importing.
              DATA(lv_bind_it) = abap_false.
              DATA(lv_val_ch)  = VALUE char1( ).

              CASE ls_prm-name.
                WHEN 'I_NOPLAN' OR 'I_NO_PLAN'.
                  lv_bind_it    = abap_true.
                  lv_val_ch     = 'X'.
                  lv_has_noplan = abap_true.
                WHEN 'I_GUI' OR 'I_WITH_DIALOG' OR 'I_SIMULATE'.
                  lv_bind_it = abap_true.
                  lv_val_ch  = ''.
                WHEN 'I_WITH_CTO'.
                  lv_bind_it = abap_true.
                  lv_val_ch  = lv_cto.
              ENDCASE.

              IF lv_bind_it = abap_true.
                lo_ptype = lo_obj_descr->get_method_parameter_type(
                  p_method_name    = 'ACTIVATE'
                  p_parameter_name = ls_prm-name ).
                CREATE DATA lr_pval TYPE HANDLE lo_ptype.
                ASSIGN lr_pval->* TO <lv_pval>.
                IF <lv_pval> IS ASSIGNED.
                  <lv_pval> = lv_val_ch.
                  INSERT VALUE abap_parmbind(
                    name  = ls_prm-name
                    kind  = cl_abap_objectdescr=>exporting
                    value = lr_pval ) INTO TABLE lt_parmbind.
                ENDIF.
              ENDIF.
            ELSEIF ls_prm-parm_kind = cl_abap_objectdescr=>exporting
                   AND ls_prm-name = 'E_T_CONFLICTS'.
              lo_ptype = lo_obj_descr->get_method_parameter_type(
                p_method_name    = 'ACTIVATE'
                p_parameter_name = ls_prm-name ).
              CREATE DATA lr_conflicts TYPE HANDLE lo_ptype.
              ASSIGN lr_conflicts->* TO <lt_co>.
              INSERT VALUE abap_parmbind(
                name  = ls_prm-name
                kind  = cl_abap_objectdescr=>importing
                value = lr_conflicts ) INTO TABLE lt_parmbind.
            ENDIF.
          ENDLOOP.

          LOOP AT ls_act_meth-exceptions INTO DATA(ls_ex).
            DATA(lv_ex_rc) = COND i(
              WHEN ls_ex-name = 'ERRORS'   THEN 1
              WHEN ls_ex-name = 'WARNINGS' THEN 2
              ELSE 3 ).
            INSERT VALUE abap_excpbind(
              name  = ls_ex-name
              value = lv_ex_rc ) INTO TABLE lt_excpbind.
          ENDLOOP.
          READ TABLE lt_excpbind TRANSPORTING NO FIELDS WITH TABLE KEY name = 'OTHERS'.
          IF sy-subrc <> 0.
            INSERT VALUE abap_excpbind( name = 'OTHERS' value = 3 ) INTO TABLE lt_excpbind.
          ENDIF.
        ENDIF.

        IF lv_has_noplan = abap_true.
          CALL METHOD lo_chain->('ACTIVATE')
            PARAMETER-TABLE lt_parmbind
            EXCEPTION-TABLE lt_excpbind.
          lv_act_rc = sy-subrc.
        ELSE.
          CALL FUNCTION 'RSPC_CHAIN_ACTIVATE_REMOTE'
            EXPORTING
              i_chain  = is_flow-chain_id
              i_noplan = 'X'
            EXCEPTIONS
              OTHERS   = 1.
          lv_act_rc = COND sysubrc( WHEN sy-subrc = 0 THEN 0 ELSE 2 ).
        ENDIF.
      CATCH cx_root INTO lx_err.
        ev_error = abap_true.
        ev_msg   = |Excepción cadena { is_flow-chain_id }: { lx_err->get_text( ) }|.
        ROLLBACK WORK.
        RETURN.
    ENDTRY.

    IF lv_act_rc = 1 OR lv_act_rc = 3.
      IF <lt_co> IS ASSIGNED.
        lv_conf_cnt = lines( <lt_co> ).
      ENDIF.
      ev_error = abap_true.
      ev_msg   = |Error al activar cadena { is_flow-chain_id } (conflictos={ lv_conf_cnt })|.
      ROLLBACK WORK.
      RETURN.
    ENDIF.

    COMMIT WORK AND WAIT.

    SELECT SINGLE chain_id
      FROM rspcchainattr
      WHERE chain_id = @is_flow-chain_id
        AND objvers  = 'A'
      INTO @lv_act_chk.

    IF sy-subrc = 0.
      ev_msg = |Cadena { is_flow-chain_id } activa (sin planificar)|.
    ELSE.
      ev_error = abap_true.
      ev_msg   = |Cadena { is_flow-chain_id } no registró versión A en RSPCCHAINATTR|.
    ENDIF.
  ENDMETHOD.

  METHOD process_single_flow.
    DATA: lt_msgs  TYPE tt_string,
          lv_err   TYPE abap_bool,
          lv_s_msg TYPE string.

    CLEAR ev_error.

    " 1º Fuente de Datos (RSDS) - ANTES de TRFN para no desactivar la transformación
    IF p_s1_ds = abap_true AND cs_flow-ds_need_fix = abap_true.
      step1_fix_and_activate_rsds(
        EXPORTING is_flow    = cs_flow
        IMPORTING ev_changed = DATA(lv_ds_chg)
                  ev_msg     = lv_s_msg
                  ev_error   = lv_err ).
      APPEND lv_s_msg TO lt_msgs.
      IF lv_err = abap_true.
        ev_error = abap_true.
      ELSEIF lv_ds_chg = abap_true.
        cs_flow-ds_need_fix   = abap_false.
        cs_flow-ds_filter_inf = 'OK (Filtro eliminado)'.
        " Refrescar estado real de TRFN tras reactivar la RSDS
        cs_flow-trfn_stat     = eval_trfn_status_from_db( cs_flow-tranid ).
      ENDIF.
    ENDIF.

    " 2º Transformación (activar si está inactiva)
    IF p_s2_tr = abap_true AND ev_error = abap_false AND cs_flow-trfn_stat <> 'ACTIVA (OK)'.
      step2_touch_and_activate_trfn(
        EXPORTING is_flow  = cs_flow
        IMPORTING ev_msg   = lv_s_msg
                  ev_error = lv_err ).
      APPEND lv_s_msg TO lt_msgs.
      IF lv_err = abap_true.
        ev_error = abap_true.
      ELSE.
        cs_flow-trfn_stat = eval_trfn_status_from_db( cs_flow-tranid ).
      ENDIF.
    ENDIF.

    " 3º Crear / Activar DTP Full (directo sin PSA)
    IF p_s3_dt = abap_true AND ev_error = abap_false.
      step3_ensure_full_dtp(
        EXPORTING is_flow     = cs_flow
        IMPORTING ev_dtp_full = DATA(lv_new_dtp)
                  ev_msg      = lv_s_msg
                  ev_error    = lv_err ).
      APPEND lv_s_msg TO lt_msgs.
      IF lv_err = abap_true.
        ev_error = abap_true.
      ELSEIF lv_new_dtp IS NOT INITIAL.
        cs_flow-dtp_full      = lv_new_dtp.
        cs_flow-dtp_full_stat = 'ACTIVO (OK)'.
      ENDIF.
    ENDIF.

    " 4º Activar Cadena de Procesos RSPC (sin planificar)
    IF p_s4_pc = abap_true AND ev_error = abap_false AND cs_flow-chain_id IS NOT INITIAL.
      step4_activate_chain_no_sched(
        EXPORTING is_flow  = cs_flow
        IMPORTING ev_msg   = lv_s_msg
                  ev_error = lv_err ).
      APPEND lv_s_msg TO lt_msgs.
      IF lv_err = abap_true.
        ev_error = abap_true.
      ELSE.
        cs_flow-chain_stat = 'ACTIVA (A)'.
      ENDIF.
    ENDIF.

    CONCATENATE LINES OF lt_msgs INTO DATA(lv_summary_msg) SEPARATED BY ' | '.
    cs_flow-accion_res = lv_summary_msg.

    refresh_flow_status_and_colors(
      EXPORTING iv_keep_last_msg = abap_true
      CHANGING  cs_flow          = cs_flow ).
    IF ev_error = abap_true.
      cs_flow-estado_global = 'CON ERROR (REVISAR)'.
      DELETE cs_flow-t_color WHERE fname = 'ESTADO_GLOBAL' OR fname = 'ACCION_RES'.
      add_cell_color( EXPORTING iv_fname = 'ESTADO_GLOBAL' iv_col = 6 iv_int = 1
                      CHANGING  ct_color = cs_flow-t_color ).
      add_cell_color( EXPORTING iv_fname = 'ACCION_RES'    iv_col = 6 iv_int = 0
                      CHANGING  ct_color = cs_flow-t_color ).
    ENDIF.
  ENDMETHOD.

  METHOD execute_mass_processing.
    DATA: lv_cand  TYPE i VALUE 0,
          lv_ans   TYPE c LENGTH 1,
          lv_title TYPE c LENGTH 70,
          lv_quest TYPE c LENGTH 250,
          lv_idx   TYPE i VALUE 0,
          lv_pct   TYPE i,
          lv_ok    TYPE i VALUE 0,
          lv_errc  TYPE i VALUE 0.

    LOOP AT gt_flows INTO DATA(ls_chk)
      WHERE estado_global = 'PENDIENTE PROCESAR'.
      lv_cand = lv_cand + 1.
    ENDLOOP.

    IF lv_cand = 0.
      MESSAGE 'Todos los flujos evaluados ya cumplen los pasos seleccionados.' TYPE 'S'.
      RETURN.
    ENDIF.

    lv_title = 'Ejecución Masiva Post-Generación BW'.
    lv_quest =
      |Se procesarán { lv_cand } flujos BW (RSDS -> TRFN/Rutina -> DTP Full -> RSPC sin planificar). ¿Ejecutar ahora?|.

    CALL FUNCTION 'POPUP_TO_CONFIRM'
      EXPORTING
        titlebar              = lv_title
        text_question         = lv_quest
        text_button_1         = 'Sí, Ejecutar'
        text_button_2         = 'Solo Simular'
        default_button        = '2'
        display_cancel_button = ''
      IMPORTING
        answer                = lv_ans
      EXCEPTIONS
        OTHERS                = 1.

    IF lv_ans <> '1'.
      MESSAGE 'Ejecución masiva cancelada; se muestra el reporte en modo simulación.' TYPE 'S'.
      RETURN.
    ENDIF.

    LOOP AT gt_flows ASSIGNING FIELD-SYMBOL(<fs_flow>)
      WHERE estado_global = 'PENDIENTE PROCESAR'.
      lv_idx = lv_idx + 1.
      lv_pct = ( lv_idx * 100 ) / lv_cand.
      show_progress(
        iv_pct  = lv_pct
        iv_text = |[{ lv_idx }/{ lv_cand }] Procesando ADSO { <fs_flow>-adso } ({ <fs_flow>-datasource })...| ).

      process_single_flow(
        IMPORTING ev_error = DATA(lv_has_err)
        CHANGING  cs_flow  = <fs_flow> ).

      IF lv_has_err = abap_true.
        lv_errc = lv_errc + 1.
      ELSE.
        lv_ok = lv_ok + 1.
      ENDIF.
    ENDLOOP.

    rebuild_view_table( ).

    IF lv_errc = 0.
      MESSAGE |Proceso finalizado OK: { lv_ok } flujos BW actualizados y activados.| TYPE 'S'.
    ELSE.
      MESSAGE
        |Proceso finalizado: { lv_ok } flujos OK, { lv_errc } con observaciones (revisar columna Acción).|
        TYPE 'S' DISPLAY LIKE 'W'.
    ENDIF.
  ENDMETHOD.

  METHOD execute_cell_step_action.
    DATA: lv_ans   TYPE c LENGTH 1,
          lv_title TYPE c LENGTH 70,
          lv_quest TYPE c LENGTH 250,
          lv_btn1  TYPE c LENGTH 25,
          lv_msg   TYPE string,
          lv_err   TYPE abap_bool VALUE abap_false.

    READ TABLE gt_flows ASSIGNING FIELD-SYMBOL(<fs_flow>)
      WITH KEY adso       = iv_adso
               sourcename = iv_sourcename.
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    CASE iv_step.
      WHEN 1.
        IF <fs_flow>-ds_need_fix = abap_false.
          MESSAGE |{ iv_adso }: La fuente RSDS { <fs_flow>-datasource } ya está sin filtro pendiente.|
            TYPE 'S'.
          RETURN.
        ENDIF.
        lv_title = |1. Quitar Filtro RSDS ({ iv_adso })|.
        lv_quest =
          |¿Eliminar el filtro en pestaña Campos ({ <fs_flow>-ds_filter_inf }) y activar la RSDS { <fs_flow>-datasource }?|.
        lv_btn1  = 'Eliminar Filtro'.

      WHEN 2.
        lv_title = |2. Activar Transformación ({ iv_adso })|.
        lv_quest =
          |¿Activar la transformación { <fs_flow>-tranid } ({ <fs_flow>-datasource } -> { iv_adso }, estado actual: { <fs_flow>-trfn_stat })?|.
        lv_btn1  = 'Activar TRFN'.

      WHEN 3.
        IF <fs_flow>-dtp_full IS NOT INITIAL AND <fs_flow>-dtp_full_stat = 'ACTIVO (OK)'.
          MESSAGE |{ iv_adso }: El DTP Full { <fs_flow>-dtp_full } ya está creado y activo.|
            TYPE 'S'.
          RETURN.
        ENDIF.
        lv_title = |3. Crear / Activar DTP Full ({ iv_adso })|.
        lv_quest =
          |¿Crear y activar el DTP Full (extracción directa sin PSA) entre { <fs_flow>-datasource } y { iv_adso }?|.
        lv_btn1  = 'Crear DTP Full'.

      WHEN 4.
        IF <fs_flow>-chain_id IS INITIAL.
          MESSAGE |{ iv_adso }: Este flujo no tiene Cadena de Procesos asociada.| TYPE 'I'.
          RETURN.
        ENDIF.
        IF <fs_flow>-chain_stat = 'ACTIVA (A)'.
          MESSAGE |{ iv_adso }: La cadena { <fs_flow>-chain_id } ya se encuentra activa (versión A).|
            TYPE 'S'.
          RETURN.
        ENDIF.
        lv_title = |4. Activar Cadena RSPC ({ iv_adso })|.
        lv_quest =
          |¿Activar la cadena { <fs_flow>-chain_id } en versión A SIN planificarla ni levantar jobs en SM37?|.
        lv_btn1  = 'Activar Cadena'.

      WHEN OTHERS.
        RETURN.
    ENDCASE.

    CALL FUNCTION 'POPUP_TO_CONFIRM'
      EXPORTING
        titlebar              = lv_title
        text_question         = lv_quest
        text_button_1         = lv_btn1
        text_button_2         = 'Cancelar'
        default_button        = '1'
        display_cancel_button = ''
      IMPORTING
        answer                = lv_ans
      EXCEPTIONS
        OTHERS                = 1.

    IF lv_ans <> '1'.
      RETURN.
    ENDIF.

    CASE iv_step.
      WHEN 1.
        show_progress(
          iv_pct  = 50
          iv_text = |Quitando filtro RSDS { <fs_flow>-datasource } ({ iv_adso })...| ).
        step1_fix_and_activate_rsds(
          EXPORTING is_flow    = <fs_flow>
          IMPORTING ev_changed = DATA(lv_ds_chg)
                    ev_msg     = lv_msg
                    ev_error   = lv_err ).
        IF lv_err = abap_false AND lv_ds_chg = abap_true.
          <fs_flow>-ds_need_fix   = abap_false.
          <fs_flow>-ds_filter_inf = 'OK (Filtro eliminado)'.
          " Si al activar la RSDS SAP BW desactivó la TRFN, reflejarlo al instante en pantalla
          <fs_flow>-trfn_stat     = eval_trfn_status_from_db( <fs_flow>-tranid ).
        ENDIF.

      WHEN 2.
        show_progress(
          iv_pct  = 50
          iv_text = |Activando transformación { <fs_flow>-tranid } ({ iv_adso })...| ).
        step2_touch_and_activate_trfn(
          EXPORTING is_flow  = <fs_flow>
          IMPORTING ev_msg   = lv_msg
                    ev_error = lv_err ).
        IF lv_err = abap_false.
          <fs_flow>-trfn_stat = eval_trfn_status_from_db( <fs_flow>-tranid ).
        ENDIF.

      WHEN 3.
        show_progress(
          iv_pct  = 50
          iv_text = |Creando / activando DTP Full para { iv_adso }...| ).
        step3_ensure_full_dtp(
          EXPORTING is_flow     = <fs_flow>
          IMPORTING ev_dtp_full = DATA(lv_dtp_f)
                    ev_msg      = lv_msg
                    ev_error    = lv_err ).
        IF lv_err = abap_false AND lv_dtp_f IS NOT INITIAL.
          <fs_flow>-dtp_full      = lv_dtp_f.
          <fs_flow>-dtp_full_stat = 'ACTIVO (OK)'.
        ENDIF.

      WHEN 4.
        show_progress(
          iv_pct  = 50
          iv_text = |Activando cadena { <fs_flow>-chain_id } sin planificar ({ iv_adso })...| ).
        step4_activate_chain_no_sched(
          EXPORTING is_flow  = <fs_flow>
          IMPORTING ev_msg   = lv_msg
                    ev_error = lv_err ).
        IF lv_err = abap_false.
          <fs_flow>-chain_stat = 'ACTIVA (A)'.
        ENDIF.
    ENDCASE.

    <fs_flow>-accion_res = lv_msg.
    refresh_flow_status_and_colors(
      EXPORTING iv_keep_last_msg = abap_true
      CHANGING  cs_flow          = <fs_flow> ).

    IF lv_err = abap_true.
      <fs_flow>-estado_global = 'CON ERROR (REVISAR)'.
      DELETE <fs_flow>-t_color WHERE fname = 'ESTADO_GLOBAL' OR fname = 'ACCION_RES'.
      add_cell_color( EXPORTING iv_fname = 'ESTADO_GLOBAL' iv_col = 6 iv_int = 1
                      CHANGING  ct_color = <fs_flow>-t_color ).
      add_cell_color( EXPORTING iv_fname = 'ACCION_RES'    iv_col = 6 iv_int = 0
                      CHANGING  ct_color = <fs_flow>-t_color ).
    ENDIF.

    rebuild_view_table( ).

    IF go_salv IS BOUND.
      go_salv->set_top_of_list( build_alv_header( ) ).
      go_salv->refresh( ).
    ENDIF.

    IF lv_err = abap_false.
      MESSAGE |{ iv_adso }: { <fs_flow>-accion_res }| TYPE 'S'.
    ELSE.
      MESSAGE |{ iv_adso }: { lv_msg }| TYPE 'I' DISPLAY LIKE 'E'.
    ENDIF.
  ENDMETHOD.

  METHOD preview_start_routine.
    IF is_flow-startroutine IS INITIAL.
      MESSAGE |La transformación { is_flow-tranid } no tiene Start Routine asignada.| TYPE 'I'.
      RETURN.
    ENDIF.

    DATA(lt_code) = read_routine_lines_from_db( is_flow-startroutine ).
    IF lt_code IS INITIAL.
      MESSAGE |No se halló código en RSAABAP para CODEID { is_flow-startroutine }.| TYPE 'I'.
      RETURN.
    ENDIF.

    cl_demo_output=>display_data(
      value = lt_code
      name  = |Start Routine de { is_flow-adso } (TRANID: { is_flow-tranid })| ).
  ENDMETHOD.

  METHOD on_double_click.
    IF row <= 0.
      RETURN.
    ENDIF.

    READ TABLE gt_flows_view INTO DATA(ls_v) INDEX row.
    IF sy-subrc <> 0.
      RETURN.
    ENDIF.

    CASE column.
      WHEN 'DS_FILTER_INF'.
        execute_cell_step_action(
          iv_adso       = ls_v-adso
          iv_sourcename = ls_v-sourcename
          iv_step       = 1 ).

      WHEN 'TRFN_STAT'.
        execute_cell_step_action(
          iv_adso       = ls_v-adso
          iv_sourcename = ls_v-sourcename
          iv_step       = 2 ).

      WHEN 'DTP_FULL' OR 'DTP_FULL_STAT'.
        execute_cell_step_action(
          iv_adso       = ls_v-adso
          iv_sourcename = ls_v-sourcename
          iv_step       = 3 ).

      WHEN 'CHAIN_STAT'.
        execute_cell_step_action(
          iv_adso       = ls_v-adso
          iv_sourcename = ls_v-sourcename
          iv_step       = 4 ).

      WHEN 'TRANID' OR 'STARTROUTINE'.
        preview_start_routine( ls_v ).

      WHEN OTHERS.
        MESSAGE
          'Doble clic por celda: [1.FiltroDS]=Quitar filtro RSDS | [Est.TRFN]=Activar TRFN | [3.DTP Full / Est.Full]=Crear DTP | [Est.Cadena]=Activar Cadena'
          TYPE 'S'.
    ENDCASE.
  ENDMETHOD.

  METHOD add_cell_color.
    APPEND VALUE lvc_s_scol(
      fname = iv_fname
      color = VALUE lvc_s_colo( col = iv_col int = iv_int inv = 0 )
    ) TO ct_color.
  ENDMETHOD.

  METHOD set_col_text.
    TRY.
        DATA(lo_c) = io_cols->get_column( iv_col ).
        lo_c->set_short_text( iv_s ).
        lo_c->set_medium_text( iv_m ).
        lo_c->set_long_text( iv_l ).
      CATCH cx_salv_not_found.
    ENDTRY.
  ENDMETHOD.

  METHOD build_alv_header.
    DATA: lv_tot       TYPE i,
          lv_ds_pend   TYPE i,
          lv_trfn_pend TYPE i,
          lv_dtp_pend  TYPE i,
          lv_pc_pend   TYPE i,
          lv_ok_all    TYPE i,
          lv_h1        TYPE string,
          lv_h2        TYPE string,
          lv_h3        TYPE string,
          lv_h4        TYPE string.

    lv_tot = lines( gt_flows ).
    LOOP AT gt_flows INTO DATA(ls_f).
      IF ls_f-ds_need_fix = abap_true.
        lv_ds_pend = lv_ds_pend + 1.
      ENDIF.
      IF ls_f-trfn_stat <> 'ACTIVA (OK)' AND ls_f-trfn_stat <> 'ACTIVA (SYNC)'.
        lv_trfn_pend = lv_trfn_pend + 1.
      ENDIF.
      IF ls_f-dtp_full_stat <> 'ACTIVO (OK)'.
        lv_dtp_pend = lv_dtp_pend + 1.
      ENDIF.
      IF ls_f-chain_stat = 'INACTIVA (M)'.
        lv_pc_pend = lv_pc_pend + 1.
      ENDIF.
      IF ls_f-estado_global = 'LISTO (100% OK)'.
        lv_ok_all = lv_ok_all + 1.
      ENDIF.
    ENDLOOP.

    DATA: lt_fcol_names TYPE tt_string,
          lv_cls_col    TYPE string.

    LOOP AT gs_rsds_sch-t_fcols INTO DATA(ls_fc_h).
      APPEND CONV string( ls_fc_h-fieldname ) TO lt_fcol_names.
    ENDLOOP.
    IF lt_fcol_names IS NOT INITIAL.
      CONCATENATE LINES OF lt_fcol_names INTO lv_cls_col SEPARATED BY '/'.
    ELSE.
      lv_cls_col = '(N/A)'.
    ENDIF.

    DATA(lv_tr_lbl) = COND string(
      WHEN p_trkey IS NOT INITIAL THEN any_to_str( p_trkey ) ELSE '(Todos los filtrados)' ).

    lv_h1 = |Post-Configuración Artefactos BW -> BigQuery  [Transfer: { lv_tr_lbl }]|.
    lv_h2 =
      |Flujos BW: { lv_tot }  | &&
      |(RSDS con filtro: { lv_ds_pend }  | &&
      |TRFN inactivas: { lv_trfn_pend }  | &&
      |Falta DTP Full: { lv_dtp_pend }  | &&
      |Cadenas inactivas M: { lv_pc_pend }  | &&
      |Listos OK: { lv_ok_all })|.
    lv_h3 =
      |Tablero de control y acciones puntuales (RSDS cols: { lv_cls_col } / TRFN / DTP Full sin PSA / Cadena RSPC sin planificar)|.
    lv_h4 =
      'Doble Clic por Celda: [1.FiltroDS]=Quitar filtro RSDS | [Est.TRFN]=Activar TRFN | [3.DTP Full / Est.Full]=Crear DTP | [Est.Cadena]=Activar RSPC | [2.Transf./StartRout.]=Ver rutina'.

    CREATE OBJECT ro_grid.
    ro_grid->create_header_information( row = 1 column = 1 text = lv_h1 tooltip = lv_h1 ).
    ro_grid->create_text( row = 2 column = 1 text = lv_h2 ).
    ro_grid->create_text( row = 3 column = 1 text = lv_h3 ).
    ro_grid->create_text( row = 4 column = 1 text = lv_h4 ).
  ENDMETHOD.

  METHOD display_alv.
    IF gt_flows_view IS INITIAL.
      MESSAGE 'Todos los flujos están listos (desmarque P_ONLYP para visualizar la lista completa).'
        TYPE 'S'.
      gt_flows_view = gt_flows.
    ENDIF.

    TRY.
        cl_salv_table=>factory(
          IMPORTING r_salv_table = go_salv
          CHANGING  t_table      = gt_flows_view ).

        go_salv->get_functions( )->set_all( abap_true ).
        go_salv->get_display_settings( )->set_striped_pattern( abap_true ).
        go_salv->set_top_of_list( build_alv_header( ) ).

        DATA(lo_cols) = go_salv->get_columns( ).
        lo_cols->set_optimize( abap_true ).
        TRY.
            lo_cols->set_color_column( 'T_COLOR' ).
          CATCH cx_salv_data_error.
        ENDTRY.

        TRY.
            lo_cols->get_column( 'SOURCENAME' )->set_visible( if_salv_c_bool_sap=>false ).
            lo_cols->get_column( 'DS_NEED_FIX' )->set_visible( if_salv_c_bool_sap=>false ).
          CATCH cx_salv_not_found.
        ENDTRY.

        set_col_text( io_cols = lo_cols iv_col = 'ADSO'          iv_s = 'ADSO'       iv_m = 'ADSO Destino'        iv_l = 'ADSO Destino' ).
        set_col_text( io_cols = lo_cols iv_col = 'DATASOURCE'    iv_s = 'Fuente'     iv_m = 'Fuente Datos RSDS'   iv_l = 'Fuente de Datos BW (RSDS)' ).
        set_col_text( io_cols = lo_cols iv_col = 'LOGSYS'        iv_s = 'Sist.Lóg.'  iv_m = 'Sistema Lógico'      iv_l = 'Sistema Lógico Fuente' ).
        set_col_text( io_cols = lo_cols iv_col = 'DS_FILTER_INF' iv_s = '1.FiltroDS' iv_m = '1.Filtro RSDS'       iv_l = '1.Campos RSDS (2clic=Quitar filtro)' ).
        set_col_text( io_cols = lo_cols iv_col = 'TRANID'        iv_s = '2.Transf.'  iv_m = '2.Transformación'    iv_l = '2.ID Transformación (2clic=Código)' ).
        set_col_text( io_cols = lo_cols iv_col = 'TRFN_STAT'     iv_s = 'Est.TRFN'   iv_m = 'Estado TRFN'         iv_l = 'Estado TRFN (Doble clic=Activar TRFN)' ).
        set_col_text( io_cols = lo_cols iv_col = 'STARTROUTINE'  iv_s = 'StartRout.' iv_m = 'ID Start Routine'    iv_l = 'ID Start Routine (Doble clic=Código)' ).
        set_col_text( io_cols = lo_cols iv_col = 'DTP_DELTA'     iv_s = 'DTP Delta'  iv_m = 'DTP Delta Exist.'    iv_l = 'DTP Delta Generado por Toolkit' ).
        set_col_text( io_cols = lo_cols iv_col = 'DTP_FULL'      iv_s = '3.DTP Full' iv_m = '3.DTP Full'          iv_l = '3.DTP Full (Doble clic=Crear DTP Full)' ).
        set_col_text( io_cols = lo_cols iv_col = 'DTP_FULL_STAT' iv_s = 'Est.Full'   iv_m = 'Estado DTP Full'     iv_l = 'Est. DTP Full (Doble clic=Crear DTP)' ).
        set_col_text( io_cols = lo_cols iv_col = 'CHAIN_ID'      iv_s = '4.Cadena'   iv_m = '4.Cadena RSPC'       iv_l = '4. Cadena de Procesos RSPC' ).
        set_col_text( io_cols = lo_cols iv_col = 'CHAIN_STAT'    iv_s = 'Est.Cadena' iv_m = 'Estado Cadena RSPC'  iv_l = 'Est. Cadena RSPC (Doble clic=Activar)' ).
        set_col_text( io_cols = lo_cols iv_col = 'ESTADO_GLOBAL' iv_s = 'Estado'     iv_m = 'Estado Global Flujo' iv_l = 'Estado Global del Flujo BW' ).
        set_col_text( io_cols = lo_cols iv_col = 'ACCION_RES'    iv_s = 'Acción'     iv_m = 'Acciones Pendientes' iv_l = 'Acciones Pendientes / Último Resultado' ).

        DATA(lo_events) = go_salv->get_event( ).
        SET HANDLER on_double_click FOR lo_events.

        go_salv->display( ).
      CATCH cx_salv_msg INTO DATA(lx_salv).
        MESSAGE lx_salv->get_text( ) TYPE 'E'.
    ENDTRY.
  ENDMETHOD.

  METHOD run_submode.
    DATA: lv_sch_err TYPE string,
          lv_chg     TYPE abap_bool VALUE abap_false,
          lv_err     TYPE abap_bool VALUE abap_false,
          lv_msg     TYPE string.

    resolve_dynamic_schemas( IMPORTING ev_error_msg = lv_sch_err ).
    IF lv_sch_err IS NOT INITIAL.
      lv_err = abap_true.
      lv_msg = lv_sch_err.
      EXPORT chg = lv_chg
             err = lv_err
             msg = lv_msg
        TO MEMORY ID 'ZBQTR_POST_SUB'.
      RETURN.
    ENDIF.

    CASE p_subact.
      WHEN 'RSDS'.
        exec_sub_step1_rsds(
          EXPORTING iv_datasource = p_subds
                    iv_logsys     = p_subls
                    iv_only_lang  = p_subol
                    iv_cto        = p_subct
          IMPORTING ev_changed    = lv_chg
                    ev_msg        = lv_msg
                    ev_error      = lv_err ).

      WHEN 'TRFN'.
        exec_sub_step2_trfn(
          EXPORTING iv_tranid = p_subtr
                    iv_cto    = p_subct
          IMPORTING ev_msg    = lv_msg
                    ev_error  = lv_err ).

      WHEN OTHERS.
        lv_err = abap_true.
        lv_msg = |Sub-acción desconocida: { p_subact }|.
    ENDCASE.

    EXPORT chg = lv_chg
           err = lv_err
           msg = lv_msg
      TO MEMORY ID 'ZBQTR_POST_SUB'.
  ENDMETHOD.

  METHOD run.
    DATA lv_err TYPE string.

    show_progress(
      iv_pct  = 15
      iv_text = 'Inspeccionando estructuras BW (RSDSSEGFD / RSAABAP)...' ).

    resolve_dynamic_schemas( IMPORTING ev_error_msg = lv_err ).
    IF lv_err IS NOT INITIAL.
      MESSAGE lv_err TYPE 'I' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    show_progress(
      iv_pct  = 45
      iv_text = 'Descubriendo flujos BW (RSDS -> TRFN -> ADSO -> DTP -> RSPC)...' ).

    discover_bw_flows( IMPORTING ev_error_msg = lv_err ).
    IF lv_err IS NOT INITIAL.
      MESSAGE lv_err TYPE 'I' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    IF p_apply = abap_true.
      execute_mass_processing( ).
    ENDIF.

    display_alv( ).
  ENDMETHOD.

ENDCLASS.

*----------------------------------------------------------------------*
* Textos de Pantalla de Selección (sin requerir Text Elements en SE38)
*----------------------------------------------------------------------*
INITIALIZATION.
  txt_b1   = '1. Alcance de Flujos BW Generados por ZGOOG_R_BQTR_GEN_REPL_OBJECTS'.
  c_tip1   = 'Puede filtrar por Data Transfer (F4), ADSO, Fuente RSDS o Cadena RSPC.'.
  c_trkey  = 'Data Transfer (opc. con F4):'.

  txt_b2   = '2. Pasos a Automatizar (Orden Seguro: RSDS -> TRFN -> DTP Full -> RSPC)'.
  c_s1_ds  = 'Paso 1: Quitar filtro en pestaña Campos de RSDS, guardar y activar'.
  c_onlylg = 'Limpiar solo filtros de Idioma (tipo LANG / valor L en Clase de campo)'.
  c_s2_tr  = 'Paso 2: Activar Transformación (TRFN) cuando se encuentre inactiva'.
  c_s3_dt  = 'Paso 3: Crear y activar DTP Full (directo del sistema fuente sin PSA)'.
  c_s4_pc  = 'Paso 4: Activar Cadenas en RSPC (versión A) SIN planificar jobs'.
  c_cto    = 'Registrar directo en OT al activar (dejar vacío si usa Conexión Transp.)'.

  txt_b3   = '3. Filtro de Visualización ALV'.
  c_onlyp  = 'Mostrar únicamente flujos con tareas pendientes'.

  txt_b4   = '4. Modo de Ejecución'.
  c_read   = 'Tablero de Diagnóstico y Acciones por Celda (sin cambios al iniciar)'.
  c_apply  = 'Ejecutar Automatización Masiva sobre los flujos con tareas pendientes'.

*----------------------------------------------------------------------*
* Ejecución Principal
*----------------------------------------------------------------------*
START-OF-SELECTION.
  IF p_subact IS NOT INITIAL.
    lcl_bw_post_auto=>run_submode( ).
  ELSE.
    lcl_bw_post_auto=>run( ).
  ENDIF.