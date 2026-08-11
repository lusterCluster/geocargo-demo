/* ============================================================
   GEROCARGO SUITE - Aprendizaje y mejora continua
   Requiere 01 a 08
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   A. VERSIONADO DE INSTRUCCIONES Y EXPERIMENTOS DEL ASISTENTE
   ------------------------------------------------------------ */

CREATE TABLE prompt_versions (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    prompt_key          VARCHAR(60)         NOT NULL,
    version             SMALLINT            NOT NULL,
    content             NVARCHAR(MAX)       NOT NULL,
    model               VARCHAR(60)         NOT NULL,
    temperature         DECIMAL(3,2)        NOT NULL CONSTRAINT DF_pv_temp DEFAULT 0.30,
    max_tokens          INT                 NOT NULL CONSTRAINT DF_pv_mt DEFAULT 1024,
    notes               NVARCHAR(400)       NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_pv_st DEFAULT 'draft',
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_pv_ca DEFAULT SYSUTCDATETIME(),
    promoted_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_prompt_versions PRIMARY KEY (id),
    CONSTRAINT UQ_prompt_versions UNIQUE (tenant_id, prompt_key, version),
    CONSTRAINT FK_pv_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_pv_status CHECK (status IN ('draft','testing','champion','retired'))
);
GO

CREATE TABLE experiments (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    code                VARCHAR(60)         NOT NULL,
    name                NVARCHAR(160)       NOT NULL,
    hypothesis          NVARCHAR(600)       NULL,
    surface             VARCHAR(40)         NOT NULL,
    primary_metric      VARCHAR(60)         NOT NULL,
    guardrail_metric    VARCHAR(60)         NULL,
    traffic_percent     TINYINT             NOT NULL CONSTRAINT DF_exp_traffic DEFAULT 50,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_exp_st DEFAULT 'draft',
    started_at          DATETIME2(0)        NULL,
    ended_at            DATETIME2(0)        NULL,
    winner_variant      VARCHAR(40)         NULL,
    conclusion          NVARCHAR(600)       NULL,
    CONSTRAINT PK_experiments PRIMARY KEY (id),
    CONSTRAINT UQ_experiments UNIQUE (code),
    CONSTRAINT FK_exp_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_exp_status CHECK (status IN ('draft','running','paused','concluded','rolled_back'))
);
GO

CREATE TABLE experiment_variants (
    id                  INT IDENTITY(1,1)   NOT NULL,
    experiment_id       INT                 NOT NULL,
    variant_code        VARCHAR(40)         NOT NULL,
    is_control          BIT                 NOT NULL CONSTRAINT DF_ev_ctrl DEFAULT 0,
    weight              TINYINT             NOT NULL CONSTRAINT DF_ev_w DEFAULT 50,
    prompt_version_id   INT                 NULL,
    config_json         NVARCHAR(MAX)       NULL,
    CONSTRAINT PK_experiment_variants PRIMARY KEY (id),
    CONSTRAINT UQ_experiment_variants UNIQUE (experiment_id, variant_code),
    CONSTRAINT FK_ev_exp FOREIGN KEY (experiment_id) REFERENCES experiments(id) ON DELETE CASCADE,
    CONSTRAINT FK_ev_prompt FOREIGN KEY (prompt_version_id) REFERENCES prompt_versions(id)
);
GO

CREATE TABLE experiment_assignments (
    experiment_id       INT                 NOT NULL,
    subject_type        VARCHAR(20)         NOT NULL,
    subject_id          UNIQUEIDENTIFIER    NOT NULL,
    variant_code        VARCHAR(40)         NOT NULL,
    assigned_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_ea_aa DEFAULT SYSUTCDATETIME(),
    converted_at        DATETIME2(0)        NULL,
    metric_value        DECIMAL(12,4)       NULL,
    CONSTRAINT PK_experiment_assignments PRIMARY KEY (experiment_id, subject_type, subject_id),
    CONSTRAINT FK_ea_exp FOREIGN KEY (experiment_id) REFERENCES experiments(id) ON DELETE CASCADE
);
GO

CREATE TABLE feature_flags (
    id                  INT IDENTITY(1,1)   NOT NULL,
    code                VARCHAR(60)         NOT NULL,
    description         NVARCHAR(300)       NULL,
    is_enabled_default  BIT                 NOT NULL CONSTRAINT DF_ff_def DEFAULT 0,
    rollout_percent     TINYINT             NOT NULL CONSTRAINT DF_ff_roll DEFAULT 0,
    kill_switch         BIT                 NOT NULL CONSTRAINT DF_ff_kill DEFAULT 0,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ff_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_feature_flags PRIMARY KEY (id),
    CONSTRAINT UQ_feature_flags UNIQUE (code)
);
GO

CREATE TABLE feature_flag_overrides (
    flag_id             INT                 NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    is_enabled          BIT                 NOT NULL,
    reason              NVARCHAR(200)       NULL,
    CONSTRAINT PK_feature_flag_overrides PRIMARY KEY (flag_id, tenant_id),
    CONSTRAINT FK_ffo_flag FOREIGN KEY (flag_id) REFERENCES feature_flags(id) ON DELETE CASCADE,
    CONSTRAINT FK_ffo_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

/* ------------------------------------------------------------
   B. RETROALIMENTACION Y EVALUACION DEL ASISTENTE
   ------------------------------------------------------------ */

CREATE TABLE chatbot_feedback (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    session_id          UNIQUEIDENTIFIER    NOT NULL,
    message_id          BIGINT              NOT NULL,
    rating              VARCHAR(10)         NOT NULL,
    reason_code         VARCHAR(40)         NULL,
    comment             NVARCHAR(600)       NULL,
    audience            VARCHAR(20)         NOT NULL,
    reviewed            BIT                 NOT NULL CONSTRAINT DF_cf_rev DEFAULT 0,
    became_eval_case    BIT                 NOT NULL CONSTRAINT DF_cf_ec DEFAULT 0,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cf_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_chatbot_feedback PRIMARY KEY (id),
    CONSTRAINT FK_cf_session FOREIGN KEY (session_id) REFERENCES chatbot_sessions(id) ON DELETE CASCADE,
    CONSTRAINT CK_cf_rating CHECK (rating IN ('up','down')),
    CONSTRAINT CK_cf_reason CHECK (reason_code IN ('wrong_data','incomplete','not_understood','too_slow','tone','should_escalate','other'))
);
GO
CREATE INDEX IX_cf_pending ON chatbot_feedback(tenant_id, reviewed, created_at DESC);
GO

CREATE TABLE eval_cases (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    suite               VARCHAR(40)         NOT NULL,
    question            NVARCHAR(600)       NOT NULL,
    audience            VARCHAR(20)         NOT NULL,
    expected_tool       VARCHAR(60)         NULL,
    expected_contains   NVARCHAR(600)       NULL,
    must_not_contain    NVARCHAR(600)       NULL,
    must_escalate       BIT                 NOT NULL CONSTRAINT DF_ec_esc DEFAULT 0,
    origin              VARCHAR(20)         NOT NULL CONSTRAINT DF_ec_org DEFAULT 'manual',
    source_feedback_id  BIGINT              NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_ec_act DEFAULT 1,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ec_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_eval_cases PRIMARY KEY (id),
    CONSTRAINT CK_ec_origin CHECK (origin IN ('manual','feedback','incident','regression'))
);
GO

CREATE TABLE eval_runs (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    suite               VARCHAR(40)         NOT NULL,
    prompt_version_id   INT                 NULL,
    model               VARCHAR(60)         NOT NULL,
    total_cases         INT                 NOT NULL,
    passed              INT                 NOT NULL CONSTRAINT DF_er_p DEFAULT 0,
    failed              INT                 NOT NULL CONSTRAINT DF_er_f DEFAULT 0,
    pass_rate           DECIMAL(5,4)        NOT NULL CONSTRAINT DF_er_pr DEFAULT 0,
    avg_latency_ms      INT                 NULL,
    total_cost_usd      DECIMAL(10,5)       NOT NULL CONSTRAINT DF_er_c DEFAULT 0,
    triggered_by        VARCHAR(30)         NOT NULL CONSTRAINT DF_er_tb DEFAULT 'schedule',
    git_sha             VARCHAR(40)         NULL,
    started_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_er_sa DEFAULT SYSUTCDATETIME(),
    finished_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_eval_runs PRIMARY KEY (id),
    CONSTRAINT FK_er_prompt FOREIGN KEY (prompt_version_id) REFERENCES prompt_versions(id)
);
GO

CREATE TABLE eval_results (
    run_id              BIGINT              NOT NULL,
    case_id             INT                 NOT NULL,
    passed              BIT                 NOT NULL,
    used_tool           VARCHAR(60)         NULL,
    answer              NVARCHAR(MAX)       NULL,
    failure_reason      NVARCHAR(400)       NULL,
    latency_ms          INT                 NULL,
    CONSTRAINT PK_eval_results PRIMARY KEY (run_id, case_id),
    CONSTRAINT FK_erx_run FOREIGN KEY (run_id) REFERENCES eval_runs(id) ON DELETE CASCADE,
    CONSTRAINT FK_erx_case FOREIGN KEY (case_id) REFERENCES eval_cases(id)
);
GO

CREATE TABLE knowledge_suggestions (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    title               NVARCHAR(200)       NOT NULL,
    draft_content       NVARCHAR(MAX)       NOT NULL,
    source_type         VARCHAR(20)         NOT NULL,
    source_id           NVARCHAR(60)        NULL,
    occurrences         INT                 NOT NULL CONSTRAINT DF_ks_occ DEFAULT 1,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_ks_st DEFAULT 'pending',
    published_id        INT                 NULL,
    reviewed_by         UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ks_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_knowledge_suggestions PRIMARY KEY (id),
    CONSTRAINT FK_ks_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_ks_published FOREIGN KEY (published_id) REFERENCES chatbot_knowledge(id),
    CONSTRAINT CK_ks_source CHECK (source_type IN ('resolved_ticket','repeated_question','failed_answer','manual')),
    CONSTRAINT CK_ks_status CHECK (status IN ('pending','approved','published','rejected'))
);
GO

/* Fragmentos con vector para busqueda semantica en la base de conocimiento */
CREATE TABLE knowledge_chunks (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    knowledge_id        INT                 NOT NULL,
    chunk_index         SMALLINT            NOT NULL,
    content             NVARCHAR(MAX)       NOT NULL,
    token_count         SMALLINT            NOT NULL,
    embedding           VARBINARY(MAX)      NULL,
    embedding_model     VARCHAR(60)         NULL,
    embedded_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_knowledge_chunks PRIMARY KEY (id),
    CONSTRAINT UQ_knowledge_chunks UNIQUE (knowledge_id, chunk_index),
    CONSTRAINT FK_kc_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_kc_knowledge FOREIGN KEY (knowledge_id) REFERENCES chatbot_knowledge(id) ON DELETE CASCADE
);
GO

/* ------------------------------------------------------------
   C. APRENDIZAJE DEL EMPAREJADOR DE PAQUETES
   Cada huerfano resuelto a mano es un ejemplo etiquetado.
   ------------------------------------------------------------ */

CREATE TABLE match_feedback (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    warehouse_id        INT                 NOT NULL,
    tracking_number     VARCHAR(80)         NOT NULL,
    suggested_locker    VARCHAR(20)         NULL,
    suggested_confidence DECIMAL(5,4)       NULL,
    suggested_source    VARCHAR(20)         NULL,
    chosen_locker       VARCHAR(20)         NOT NULL,
    chosen_tenant_id    UNIQUEIDENTIFIER    NOT NULL,
    was_top_suggestion  BIT                 NOT NULL,
    was_in_candidates   BIT                 NOT NULL,
    resolution_seconds  INT                 NULL,
    resolved_by         UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_mf_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_match_feedback PRIMARY KEY (id),
    CONSTRAINT FK_mf_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_mf_tenant FOREIGN KEY (chosen_tenant_id) REFERENCES tenants(id)
);
GO
CREATE INDEX IX_mf_recent ON match_feedback(warehouse_id, created_at DESC);
GO

CREATE TABLE model_parameters (
    param_key           VARCHAR(60)         NOT NULL,
    param_value         DECIMAL(10,4)       NOT NULL,
    previous_value      DECIMAL(10,4)       NULL,
    sample_size         INT                 NOT NULL CONSTRAINT DF_mp_ss DEFAULT 0,
    precision_score     DECIMAL(5,4)        NULL,
    recall_score        DECIMAL(5,4)        NULL,
    tuned_at            DATETIME2(0)        NOT NULL CONSTRAINT DF_mp_ta DEFAULT SYSUTCDATETIME(),
    tuned_by            VARCHAR(30)         NOT NULL CONSTRAINT DF_mp_tb DEFAULT 'auto',
    notes               NVARCHAR(300)       NULL,
    CONSTRAINT PK_model_parameters PRIMARY KEY (param_key)
);
GO

INSERT INTO model_parameters (param_key, param_value, notes) VALUES
('match_min_confidence', 0.7200, 'Umbral para asignar automaticamente sin revision humana'),
('match_candidate_floor', 0.4000, 'Confianza minima para mostrar un candidato'),
('ocr_min_confidence', 0.8000, 'Debajo de esto, la factura pasa a revision manual'),
('eta_safety_days', 1.0000, 'Dias que se suman al p50 para prometer al cliente'),
('churn_risk_threshold', 0.6000, 'Puntaje sobre el cual se alerta al equipo comercial');
GO

/* ------------------------------------------------------------
   D. METRICAS DE PRODUCTO Y OPERACION
   ------------------------------------------------------------ */

CREATE TABLE metric_snapshots (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    metric_key          VARCHAR(60)         NOT NULL,
    period              CHAR(10)            NOT NULL,
    value               DECIMAL(18,4)       NOT NULL,
    sample_size         INT                 NULL,
    target_value        DECIMAL(18,4)       NULL,
    computed_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_ms_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_metric_snapshots PRIMARY KEY (id),
    CONSTRAINT UQ_metric_snapshots UNIQUE (tenant_id, metric_key, period)
);
GO
CREATE INDEX IX_ms_key ON metric_snapshots(metric_key, period DESC);
GO

CREATE TABLE metric_definitions (
    metric_key          VARCHAR(60)         NOT NULL,
    name                NVARCHAR(160)       NOT NULL,
    category            VARCHAR(30)         NOT NULL,
    unit                VARCHAR(20)         NOT NULL,
    direction           VARCHAR(10)         NOT NULL,
    target_value        DECIMAL(18,4)       NULL,
    owner_role          VARCHAR(40)         NULL,
    CONSTRAINT PK_metric_definitions PRIMARY KEY (metric_key),
    CONSTRAINT CK_md_direction CHECK (direction IN ('up','down'))
);
GO

INSERT INTO metric_definitions (metric_key, name, category, unit, direction, target_value) VALUES
('intake_seconds_per_package','Segundos por paquete recibido','operation','seconds','down',35),
('orphan_rate','Porcentaje de paquetes sin dueno al escanear','operation','percent','down',0.03),
('auto_match_rate','Porcentaje asignado sin intervencion humana','operation','percent','up',0.95),
('invoice_upload_rate','Clientes que suben factura sin recordatorio','operation','percent','up',0.70),
('days_to_ship','Dias entre recepcion y embarque','operation','days','down',5),
('storage_revenue','Ingreso por almacenaje','revenue','usd','up',NULL),
('collection_days','Dias promedio de cobro','revenue','days','down',7),
('margin_per_guide','Margen por guia master','revenue','percent','up',0.28),
('chatbot_resolution_rate','Consultas resueltas sin agente humano','support','percent','up',0.65),
('chatbot_thumbs_up_rate','Respuestas marcadas como utiles','support','percent','up',0.85),
('ticket_first_response_hours','Horas hasta primera respuesta','support','hours','down',4),
('claim_rate','Reclamos por cada cien envios','support','percent','down',0.02),
('agency_churn_rate','Agencias que cancelan al mes','saas','percent','down',0.02),
('mrr','Ingreso recurrente mensual','saas','usd','up',NULL),
('net_revenue_retention','Retencion neta de ingreso','saas','percent','up',1.10),
('customer_nps','NPS del cliente final','saas','score','up',45);
GO

CREATE TABLE nps_responses (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    user_id             UNIQUEIDENTIFIER    NULL,
    audience            VARCHAR(20)         NOT NULL,
    score               TINYINT             NOT NULL,
    comment             NVARCHAR(1000)      NULL,
    surface             VARCHAR(40)         NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_nps_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_nps_responses PRIMARY KEY (id),
    CONSTRAINT FK_nps_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_nps_score CHECK (score BETWEEN 0 AND 10)
);
GO

/* ------------------------------------------------------------
   E. CALCULO DE METRICAS Y AJUSTE AUTOMATICO
   ------------------------------------------------------------ */

CREATE OR ALTER PROCEDURE sp_compute_daily_metrics
    @day DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @day = ISNULL(@day, CAST(DATEADD(DAY, -1, SYSUTCDATETIME()) AS DATE));
    DECLARE @period CHAR(10) = CONVERT(CHAR(10), @day, 23);

    ;WITH intake AS (
        SELECT resolved_tenant_id AS tenant_id,
               COUNT(*) AS total,
               SUM(CASE WHEN resolution = 'orphan' THEN 1 ELSE 0 END) AS orphans,
               SUM(CASE WHEN resolution = 'matched' AND match_source IN ('pre_alert','locker_label') THEN 1 ELSE 0 END) AS auto_matched
        FROM intake_scans
        WHERE CAST(scanned_at AS DATE) = @day
        GROUP BY resolved_tenant_id
    )
    MERGE metric_snapshots AS tgt
    USING (
        SELECT tenant_id, 'orphan_rate' AS metric_key,
               CAST(orphans AS DECIMAL(18,4)) / NULLIF(total, 0) AS value, total AS sample_size
        FROM intake
        UNION ALL
        SELECT tenant_id, 'auto_match_rate',
               CAST(auto_matched AS DECIMAL(18,4)) / NULLIF(total, 0), total
        FROM intake
    ) AS src ON tgt.tenant_id = src.tenant_id AND tgt.metric_key = src.metric_key AND tgt.period = @period
    WHEN MATCHED THEN UPDATE SET value = src.value, sample_size = src.sample_size, computed_at = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN INSERT (tenant_id, metric_key, period, value, sample_size)
        VALUES (src.tenant_id, src.metric_key, @period, src.value, src.sample_size);

    MERGE metric_snapshots AS tgt
    USING (
        SELECT s.tenant_id, 'chatbot_resolution_rate' AS metric_key,
               CAST(SUM(CASE WHEN s.escalated_ticket_id IS NULL THEN 1 ELSE 0 END) AS DECIMAL(18,4)) / NULLIF(COUNT(*), 0) AS value,
               COUNT(*) AS sample_size
        FROM chatbot_sessions s
        WHERE CAST(s.started_at AS DATE) = @day
        GROUP BY s.tenant_id
    ) AS src ON tgt.tenant_id = src.tenant_id AND tgt.metric_key = src.metric_key AND tgt.period = @period
    WHEN MATCHED THEN UPDATE SET value = src.value, sample_size = src.sample_size, computed_at = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN INSERT (tenant_id, metric_key, period, value, sample_size)
        VALUES (src.tenant_id, src.metric_key, @period, src.value, src.sample_size);

    MERGE metric_snapshots AS tgt
    USING (
        SELECT f.tenant_id, 'chatbot_thumbs_up_rate' AS metric_key,
               CAST(SUM(CASE WHEN f.rating = 'up' THEN 1 ELSE 0 END) AS DECIMAL(18,4)) / NULLIF(COUNT(*), 0) AS value,
               COUNT(*) AS sample_size
        FROM chatbot_feedback f
        WHERE CAST(f.created_at AS DATE) = @day
        GROUP BY f.tenant_id
    ) AS src ON tgt.tenant_id = src.tenant_id AND tgt.metric_key = src.metric_key AND tgt.period = @period
    WHEN MATCHED THEN UPDATE SET value = src.value, sample_size = src.sample_size, computed_at = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN INSERT (tenant_id, metric_key, period, value, sample_size)
        VALUES (src.tenant_id, src.metric_key, @period, src.value, src.sample_size);
END
GO

/* Recalcula los tiempos reales de transito con lo que de verdad paso */
CREATE OR ALTER PROCEDURE sp_recompute_transit_stats
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH legs AS (
        SELECT  c.tenant_id,
                c.city_id,
                c.mode,
                DATEDIFF(DAY, c.shipped_at, c.received_dest_at) AS days_transit,
                DATEDIFF(DAY, c.received_dest_at, c.delivered_at) AS days_delivery,
                DATEDIFF(DAY, c.created_at, c.delivered_at) AS days_total
        FROM consolidations c
        WHERE c.delivered_at IS NOT NULL
          AND c.shipped_at IS NOT NULL
          AND c.city_id IS NOT NULL
          AND c.delivered_at > DATEADD(MONTH, -6, SYSUTCDATETIME())
    ),
    stats AS (
        SELECT tenant_id, city_id, mode, 'departure_to_arrival' AS leg,
               COUNT(*) AS n, AVG(CAST(days_transit AS DECIMAL(6,2))) AS avg_days,
               PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_transit) OVER (PARTITION BY tenant_id, city_id, mode) AS p50,
               PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY days_transit) OVER (PARTITION BY tenant_id, city_id, mode) AS p90
        FROM legs
        WHERE days_transit BETWEEN 0 AND 120
        GROUP BY tenant_id, city_id, mode, days_transit
    )
    MERGE transit_stats AS tgt
    USING (
        SELECT tenant_id, city_id, mode, leg, SUM(n) AS sample_size,
               AVG(avg_days) AS avg_days, MAX(p50) AS p50_days, MAX(p90) AS p90_days
        FROM stats
        GROUP BY tenant_id, city_id, mode, leg
        HAVING SUM(n) >= 5
    ) AS src
    ON tgt.tenant_id = src.tenant_id AND tgt.city_id = src.city_id AND tgt.mode = src.mode AND tgt.leg = src.leg
    WHEN MATCHED THEN UPDATE SET
        sample_size = src.sample_size, avg_days = src.avg_days,
        p50_days = src.p50_days, p90_days = src.p90_days, updated_at = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN INSERT (tenant_id, city_id, mode, leg, sample_size, avg_days, p50_days, p90_days)
        VALUES (src.tenant_id, src.city_id, src.mode, src.leg, src.sample_size, src.avg_days, src.p50_days, src.p90_days);
END
GO

/* Ajusta el umbral del emparejador con los huerfanos resueltos a mano */
CREATE OR ALTER PROCEDURE sp_tune_match_threshold
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @sample INT = (SELECT COUNT(*) FROM match_feedback WHERE created_at > DATEADD(DAY, -60, SYSUTCDATETIME()));
    IF @sample < 40 RETURN;

    DECLARE @best DECIMAL(10,4), @precision DECIMAL(5,4), @recall DECIMAL(5,4);

    ;WITH candidates AS (
        SELECT value = t.threshold,
               true_positive = SUM(CASE WHEN mf.suggested_confidence >= t.threshold AND mf.was_top_suggestion = 1 THEN 1 ELSE 0 END),
               false_positive = SUM(CASE WHEN mf.suggested_confidence >= t.threshold AND mf.was_top_suggestion = 0 THEN 1 ELSE 0 END),
               false_negative = SUM(CASE WHEN mf.suggested_confidence < t.threshold AND mf.was_top_suggestion = 1 THEN 1 ELSE 0 END)
        FROM match_feedback mf
        CROSS JOIN (VALUES (0.60),(0.65),(0.70),(0.72),(0.75),(0.80),(0.85),(0.90)) t(threshold)
        WHERE mf.created_at > DATEADD(DAY, -60, SYSUTCDATETIME()) AND mf.suggested_confidence IS NOT NULL
        GROUP BY t.threshold
    ),
    scored AS (
        SELECT value,
               p = CAST(true_positive AS DECIMAL(10,4)) / NULLIF(true_positive + false_positive, 0),
               r = CAST(true_positive AS DECIMAL(10,4)) / NULLIF(true_positive + false_negative, 0)
        FROM candidates
    )
    SELECT TOP 1 @best = value, @precision = p, @recall = r
    FROM scored
    WHERE p >= 0.97
    ORDER BY r DESC, value ASC;

    IF @best IS NULL RETURN;

    UPDATE model_parameters
        SET previous_value = param_value,
            param_value = @best,
            sample_size = @sample,
            precision_score = @precision,
            recall_score = @recall,
            tuned_at = SYSUTCDATETIME(),
            tuned_by = 'auto',
            notes = CONCAT('Ajustado con ', @sample, ' resoluciones manuales')
    WHERE param_key = 'match_min_confidence' AND ABS(param_value - @best) > 0.001;

    IF @@ROWCOUNT > 0
        INSERT INTO security_events (event_code, severity, detail)
        VALUES ('model_parameter_tuned', 'info',
                CONCAT('match_min_confidence -> ', @best, ' (precision ', @precision, ', recall ', @recall, ')'));
END
GO

/* ------------------------------------------------------------
   F. VISTAS DE SEGUIMIENTO
   ------------------------------------------------------------ */

CREATE OR ALTER VIEW vw_learning_dashboard AS
SELECT
    (SELECT COUNT(*) FROM chatbot_feedback WHERE reviewed = 0)                                  AS feedback_pending,
    (SELECT COUNT(*) FROM knowledge_suggestions WHERE status = 'pending')                       AS knowledge_pending,
    (SELECT TOP 1 pass_rate FROM eval_runs ORDER BY started_at DESC)                            AS last_eval_pass_rate,
    (SELECT TOP 1 started_at FROM eval_runs ORDER BY started_at DESC)                           AS last_eval_at,
    (SELECT param_value FROM model_parameters WHERE param_key = 'match_min_confidence')         AS match_threshold,
    (SELECT COUNT(*) FROM match_feedback WHERE created_at > DATEADD(DAY, -30, SYSUTCDATETIME())) AS match_samples_30d,
    (SELECT COUNT(*) FROM experiments WHERE status = 'running')                                 AS experiments_running,
    (SELECT COUNT(*) FROM eval_cases WHERE is_active = 1)                                       AS eval_cases_active;
GO

CREATE OR ALTER VIEW vw_metric_trend AS
SELECT  ms.tenant_id,
        ms.metric_key,
        md.name,
        md.unit,
        md.direction,
        md.target_value,
        ms.period,
        ms.value,
        LAG(ms.value) OVER (PARTITION BY ms.tenant_id, ms.metric_key ORDER BY ms.period) AS previous_value,
        CASE WHEN md.direction = 'up' AND ms.value >= md.target_value THEN 'on_target'
             WHEN md.direction = 'down' AND ms.value <= md.target_value THEN 'on_target'
             WHEN md.target_value IS NULL THEN 'no_target'
             ELSE 'off_target' END AS status
FROM metric_snapshots ms
JOIN metric_definitions md ON md.metric_key = ms.metric_key;
GO

INSERT INTO feature_flags (code, description, is_enabled_default, rollout_percent) VALUES
('chatbot_streaming','Respuesta del asistente palabra por palabra',1,100),
('chatbot_semantic_search','Busqueda semantica en la base de conocimiento',0,0),
('warehouse_voice_input','Dictado de peso y notas en bodega',0,0),
('auto_ocr_invoice','Lectura automatica de factura comercial',0,25),
('predictive_eta','Fecha estimada calculada del historico',1,100),
('smart_reminders','Recordatorios en el horario de mayor respuesta',0,0);
GO
