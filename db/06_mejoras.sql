/* ============================================================
   GEROCARGO SUITE - Mejoras estructurales
   Requiere 01 a 05
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   A. BODEGA COMPARTIDA ENTRE AGENCIAS
   El operador de Miami no pertenece a una agencia: pertenece a
   la bodega y atiende a todas las que comparten esa direccion.
   ------------------------------------------------------------ */

ALTER TABLE users DROP CONSTRAINT CK_users_scope;
GO
ALTER TABLE users ADD CONSTRAINT CK_users_scope CHECK (scope IN ('platform','agency','customer','warehouse'));
GO

CREATE TABLE warehouse_operators (
    id                  INT IDENTITY(1,1)   NOT NULL,
    warehouse_id        INT                 NOT NULL,
    user_id             UNIQUEIDENTIFIER    NOT NULL,
    operator_role       VARCHAR(30)         NOT NULL CONSTRAINT DF_wo_role DEFAULT 'receiver',
    can_receive         BIT                 NOT NULL CONSTRAINT DF_wo_rec DEFAULT 1,
    can_consolidate     BIT                 NOT NULL CONSTRAINT DF_wo_con DEFAULT 1,
    can_resolve_orphans BIT                 NOT NULL CONSTRAINT DF_wo_orp DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_wo_act DEFAULT 1,
    CONSTRAINT PK_warehouse_operators PRIMARY KEY (id),
    CONSTRAINT UQ_warehouse_operators UNIQUE (warehouse_id, user_id),
    CONSTRAINT FK_wo_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_wo_user FOREIGN KEY (user_id) REFERENCES users(id),
    CONSTRAINT CK_wo_role CHECK (operator_role IN ('receiver','supervisor','packer','driver'))
);
GO

CREATE TABLE intake_scans (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    warehouse_id        INT                 NOT NULL,
    tracking_number     VARCHAR(80)         NOT NULL,
    scanned_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_is_sa DEFAULT SYSUTCDATETIME(),
    operator_user_id    UNIQUEIDENTIFIER    NULL,
    resolution          VARCHAR(20)         NOT NULL CONSTRAINT DF_is_res DEFAULT 'pending',
    resolved_tenant_id  UNIQUEIDENTIFIER    NULL,
    resolved_package_id UNIQUEIDENTIFIER    NULL,
    match_source        VARCHAR(20)         NULL,
    match_confidence    DECIMAL(5,4)        NULL,
    device_id           VARCHAR(60)         NULL,
    offline_queued_at   DATETIME2(0)        NULL,
    CONSTRAINT PK_intake_scans PRIMARY KEY (id),
    CONSTRAINT FK_is_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_is_tenant FOREIGN KEY (resolved_tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_is_package FOREIGN KEY (resolved_package_id) REFERENCES packages(id),
    CONSTRAINT CK_is_res CHECK (resolution IN ('pending','matched','orphan','duplicate','discarded')),
    CONSTRAINT CK_is_src CHECK (match_source IN ('pre_alert','locker_label','manual','fuzzy','carrier_api'))
);
GO
CREATE INDEX IX_is_tracking ON intake_scans(tracking_number, scanned_at DESC);
GO

CREATE TABLE unidentified_packages (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_up_id DEFAULT NEWSEQUENTIALID(),
    warehouse_id        INT                 NOT NULL,
    tracking_number     VARCHAR(80)         NOT NULL,
    carrier_id          INT                 NULL,
    weight_lb           DECIMAL(10,3)       NOT NULL CONSTRAINT DF_up_w DEFAULT 0,
    length_in           DECIMAL(10,2)       NULL,
    width_in            DECIMAL(10,2)       NULL,
    height_in           DECIMAL(10,2)       NULL,
    label_text          NVARCHAR(400)       NULL,
    candidates_json     NVARCHAR(MAX)       NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_up_st DEFAULT 'open',
    assigned_tenant_id  UNIQUEIDENTIFIER    NULL,
    assigned_package_id UNIQUEIDENTIFIER    NULL,
    resolved_by         UNIQUEIDENTIFIER    NULL,
    resolved_at         DATETIME2(0)        NULL,
    aging_days          AS DATEDIFF(DAY, created_at, SYSUTCDATETIME()),
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_up_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_unidentified_packages PRIMARY KEY (id),
    CONSTRAINT FK_up_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_up_tenant FOREIGN KEY (assigned_tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_up_package FOREIGN KEY (assigned_package_id) REFERENCES packages(id),
    CONSTRAINT CK_up_status CHECK (status IN ('open','claimed','assigned','returned','discarded'))
);
GO
CREATE INDEX IX_up_open ON unidentified_packages(warehouse_id, status, created_at);
GO

CREATE TABLE warehouse_handling_rates (
    warehouse_id        INT                 NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    fee_per_package     DECIMAL(10,2)       NOT NULL CONSTRAINT DF_whr_fpp DEFAULT 0,
    fee_per_lb          DECIMAL(10,4)       NOT NULL CONSTRAINT DF_whr_fpl DEFAULT 0,
    fee_per_photo_set   DECIMAL(10,2)       NOT NULL CONSTRAINT DF_whr_fps DEFAULT 0,
    repack_fee          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_whr_rp DEFAULT 0,
    storage_per_day     DECIMAL(10,2)       NOT NULL CONSTRAINT DF_whr_spd DEFAULT 0,
    free_days           SMALLINT            NOT NULL CONSTRAINT DF_whr_fd DEFAULT 30,
    monthly_minimum     DECIMAL(10,2)       NOT NULL CONSTRAINT DF_whr_mm DEFAULT 0,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_whr_cur DEFAULT 'USD',
    CONSTRAINT PK_warehouse_handling_rates PRIMARY KEY (warehouse_id, tenant_id),
    CONSTRAINT FK_whr_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_whr_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE warehouse_settlements (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_ws_id DEFAULT NEWSEQUENTIALID(),
    warehouse_id        INT                 NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    period              CHAR(7)             NOT NULL,
    packages_count      INT                 NOT NULL CONSTRAINT DF_ws_pc DEFAULT 0,
    total_weight_lb     DECIMAL(12,3)       NOT NULL CONSTRAINT DF_ws_tw DEFAULT 0,
    handling_amount     DECIMAL(12,2)       NOT NULL CONSTRAINT DF_ws_ha DEFAULT 0,
    storage_amount      DECIMAL(12,2)       NOT NULL CONSTRAINT DF_ws_sa DEFAULT 0,
    extras_amount       DECIMAL(12,2)       NOT NULL CONSTRAINT DF_ws_ea DEFAULT 0,
    total_amount        DECIMAL(12,2)       NOT NULL CONSTRAINT DF_ws_ta DEFAULT 0,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_ws_st DEFAULT 'draft',
    closed_at           DATETIME2(0)        NULL,
    CONSTRAINT PK_warehouse_settlements PRIMARY KEY (id),
    CONSTRAINT UQ_warehouse_settlements UNIQUE (warehouse_id, tenant_id, period),
    CONSTRAINT FK_ws_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_ws_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_ws_status CHECK (status IN ('draft','closed','invoiced','paid'))
);
GO

CREATE OR ALTER VIEW vw_locker_directory AS
SELECT  t.id            AS tenant_id,
        t.code          AS tenant_code,
        t.name          AS agency_name,
        t.locker_prefix,
        tw.warehouse_id,
        c.id            AS customer_id,
        c.locker_code,
        c.first_name + ' ' + ISNULL(c.last_name, '') AS customer_name,
        c.is_active
FROM tenants t
JOIN tenant_warehouses tw ON tw.tenant_id = t.id
LEFT JOIN customers c ON c.tenant_id = t.id;
GO

CREATE OR ALTER VIEW vw_warehouse_board AS
SELECT  p.warehouse_id,
        t.code          AS agency_code,
        t.name          AS agency_name,
        p.id            AS package_id,
        p.receipt_number,
        p.tracking_number,
        cu.locker_code,
        p.status,
        p.weight_lb,
        p.location_bin,
        p.received_at,
        DATEDIFF(DAY, p.received_at, SYSUTCDATETIME()) AS days_in_warehouse,
        p.has_invoice
FROM packages p
JOIN tenants t ON t.id = p.tenant_id
LEFT JOIN customers cu ON cu.id = p.customer_id
WHERE p.status IN ('unassigned','in_warehouse','on_hold','packed','in_consolidation');
GO

/* ------------------------------------------------------------
   B. UBICACIONES FISICAS Y MOVIMIENTOS
   ------------------------------------------------------------ */

CREATE TABLE warehouse_locations (
    id                  INT IDENTITY(1,1)   NOT NULL,
    warehouse_id        INT                 NOT NULL,
    code                VARCHAR(30)         NOT NULL,
    zone                VARCHAR(20)         NULL,
    rack                VARCHAR(20)         NULL,
    shelf               VARCHAR(20)         NULL,
    bin                 VARCHAR(20)         NULL,
    location_type       VARCHAR(20)         NOT NULL CONSTRAINT DF_wl_type DEFAULT 'shelf',
    max_packages        SMALLINT            NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_wl_act DEFAULT 1,
    CONSTRAINT PK_warehouse_locations PRIMARY KEY (id),
    CONSTRAINT UQ_warehouse_locations UNIQUE (warehouse_id, code),
    CONSTRAINT FK_wl_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT CK_wl_type CHECK (location_type IN ('shelf','floor','pallet','oversize','cold','secure','staging'))
);
GO

CREATE TABLE package_movements (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    package_id          UNIQUEIDENTIFIER    NOT NULL,
    from_location_id    INT                 NULL,
    to_location_id      INT                 NULL,
    reason              VARCHAR(30)         NOT NULL,
    moved_by            UNIQUEIDENTIFIER    NULL,
    moved_at            DATETIME2(0)        NOT NULL CONSTRAINT DF_pmv_ma DEFAULT SYSUTCDATETIME(),
    note                NVARCHAR(200)       NULL,
    CONSTRAINT PK_package_movements PRIMARY KEY (id),
    CONSTRAINT FK_pmv_package FOREIGN KEY (package_id) REFERENCES packages(id),
    CONSTRAINT FK_pmv_from FOREIGN KEY (from_location_id) REFERENCES warehouse_locations(id),
    CONSTRAINT FK_pmv_to FOREIGN KEY (to_location_id) REFERENCES warehouse_locations(id),
    CONSTRAINT CK_pmv_reason CHECK (reason IN ('intake','relocation','picking','consolidation','audit','dispatch','return'))
);
GO
CREATE INDEX IX_pmv_package ON package_movements(package_id, moved_at DESC);
GO

ALTER TABLE packages ADD location_id INT NULL CONSTRAINT FK_pkg_location FOREIGN KEY (location_id) REFERENCES warehouse_locations(id);
GO

CREATE TABLE inventory_counts (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_ic_id DEFAULT NEWSEQUENTIALID(),
    warehouse_id        INT                 NOT NULL,
    started_by          UNIQUEIDENTIFIER    NULL,
    zone                VARCHAR(20)         NULL,
    expected_count      INT                 NOT NULL CONSTRAINT DF_ic_ec DEFAULT 0,
    scanned_count       INT                 NOT NULL CONSTRAINT DF_ic_sc DEFAULT 0,
    missing_count       INT                 NOT NULL CONSTRAINT DF_ic_mc DEFAULT 0,
    unexpected_count    INT                 NOT NULL CONSTRAINT DF_ic_uc DEFAULT 0,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_ic_st DEFAULT 'open',
    started_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ic_sa DEFAULT SYSUTCDATETIME(),
    closed_at           DATETIME2(0)        NULL,
    CONSTRAINT PK_inventory_counts PRIMARY KEY (id),
    CONSTRAINT FK_ic_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT CK_ic_status CHECK (status IN ('open','closed','cancelled'))
);
GO

CREATE TABLE inventory_count_items (
    count_id            UNIQUEIDENTIFIER    NOT NULL,
    package_id          UNIQUEIDENTIFIER    NOT NULL,
    expected            BIT                 NOT NULL,
    scanned             BIT                 NOT NULL CONSTRAINT DF_ici_sc DEFAULT 0,
    location_id         INT                 NULL,
    scanned_at          DATETIME2(0)        NULL,
    CONSTRAINT PK_inventory_count_items PRIMARY KEY (count_id, package_id),
    CONSTRAINT FK_ici_count FOREIGN KEY (count_id) REFERENCES inventory_counts(id) ON DELETE CASCADE,
    CONSTRAINT FK_ici_package FOREIGN KEY (package_id) REFERENCES packages(id)
);
GO

/* ------------------------------------------------------------
   C. MOTOR DE AUTOMATIZACIONES
   ------------------------------------------------------------ */

CREATE TABLE automation_rules (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    name                NVARCHAR(140)       NOT NULL,
    description         NVARCHAR(400)       NULL,
    trigger_type        VARCHAR(20)         NOT NULL,
    trigger_event       VARCHAR(60)         NULL,
    entity_type         VARCHAR(20)         NULL,
    schedule_cron       VARCHAR(40)         NULL,
    conditions_json     NVARCHAR(MAX)       NULL,
    cooldown_hours      SMALLINT            NOT NULL CONSTRAINT DF_ar_cd DEFAULT 24,
    max_runs_per_day    INT                 NOT NULL CONSTRAINT DF_ar_mr DEFAULT 1000,
    is_active           BIT                 NOT NULL CONSTRAINT DF_ar_act DEFAULT 1,
    is_system           BIT                 NOT NULL CONSTRAINT DF_ar_sys DEFAULT 0,
    run_count           INT                 NOT NULL CONSTRAINT DF_ar_rc DEFAULT 0,
    last_run_at         DATETIME2(0)        NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ar_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_automation_rules PRIMARY KEY (id),
    CONSTRAINT FK_ar_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_ar_trigger CHECK (trigger_type IN ('event','schedule','status_change','threshold')),
    CONSTRAINT CK_ar_entity CHECK (entity_type IN ('package','consolidation','master_guide','invoice','customer','pre_alert','payment'))
);
GO

CREATE TABLE automation_actions (
    id                  INT IDENTITY(1,1)   NOT NULL,
    rule_id             INT                 NOT NULL,
    action_type         VARCHAR(30)         NOT NULL,
    config_json         NVARCHAR(MAX)       NOT NULL,
    sort_order          SMALLINT            NOT NULL CONSTRAINT DF_aa_sort DEFAULT 0,
    stop_on_error       BIT                 NOT NULL CONSTRAINT DF_aa_soe DEFAULT 1,
    CONSTRAINT PK_automation_actions PRIMARY KEY (id),
    CONSTRAINT FK_aa_rule FOREIGN KEY (rule_id) REFERENCES automation_rules(id) ON DELETE CASCADE,
    CONSTRAINT CK_aa_type CHECK (action_type IN ('notify','charge_fee','change_status','create_ticket','assign_location','call_webhook','add_note','apply_discount','create_task'))
);
GO

CREATE TABLE automation_runs (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    rule_id             INT                 NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    entity_type         VARCHAR(20)         NULL,
    entity_id           UNIQUEIDENTIFIER    NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_arun_st DEFAULT 'running',
    actions_executed    SMALLINT            NOT NULL CONSTRAINT DF_arun_ae DEFAULT 0,
    error_message       NVARCHAR(400)       NULL,
    started_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_arun_sa DEFAULT SYSUTCDATETIME(),
    finished_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_automation_runs PRIMARY KEY (id),
    CONSTRAINT FK_arun_rule FOREIGN KEY (rule_id) REFERENCES automation_rules(id),
    CONSTRAINT CK_arun_status CHECK (status IN ('running','success','failed','skipped'))
);
GO
CREATE INDEX IX_arun_entity ON automation_runs(rule_id, entity_id, started_at DESC);
GO

/* ------------------------------------------------------------
   D. ALMACENAJE FACTURABLE
   ------------------------------------------------------------ */

CREATE TABLE storage_charges (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    package_id          UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    period              CHAR(7)             NOT NULL,
    charged_days        SMALLINT            NOT NULL,
    daily_rate          DECIMAL(10,2)       NOT NULL,
    amount              DECIMAL(10,2)       NOT NULL,
    invoice_id          UNIQUEIDENTIFIER    NULL,
    waived              BIT                 NOT NULL CONSTRAINT DF_sc_wav DEFAULT 0,
    waived_reason       NVARCHAR(200)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_sc_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_storage_charges PRIMARY KEY (id),
    CONSTRAINT UQ_storage_charges UNIQUE (package_id, period),
    CONSTRAINT FK_sc_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_sc_package FOREIGN KEY (package_id) REFERENCES packages(id),
    CONSTRAINT FK_sc_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_sc_invoice FOREIGN KEY (invoice_id) REFERENCES invoices(id)
);
GO

/* ------------------------------------------------------------
   E. RECLAMOS Y SEGURO
   ------------------------------------------------------------ */

CREATE TABLE claims (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_cl_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    package_id          UNIQUEIDENTIFIER    NULL,
    consolidation_id    UNIQUEIDENTIFIER    NULL,
    claim_type          VARCHAR(20)         NOT NULL,
    declared_value      DECIMAL(12,2)       NOT NULL CONSTRAINT DF_cl_dv DEFAULT 0,
    claimed_amount      DECIMAL(12,2)       NOT NULL,
    approved_amount     DECIMAL(12,2)       NOT NULL CONSTRAINT DF_cl_aa DEFAULT 0,
    has_insurance       BIT                 NOT NULL CONSTRAINT DF_cl_ins DEFAULT 0,
    insurance_policy    VARCHAR(60)         NULL,
    description         NVARCHAR(MAX)       NOT NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_cl_st DEFAULT 'open',
    liability           VARCHAR(20)         NULL,
    resolution          NVARCHAR(MAX)       NULL,
    settlement_method   VARCHAR(20)         NULL,
    assigned_to         UNIQUEIDENTIFIER    NULL,
    sla_due_at          DATETIME2(0)        NULL,
    resolved_at         DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cl_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_claims PRIMARY KEY (id),
    CONSTRAINT UQ_claims_number UNIQUE (tenant_id, number),
    CONSTRAINT FK_cl_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_cl_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_cl_package FOREIGN KEY (package_id) REFERENCES packages(id),
    CONSTRAINT FK_cl_con FOREIGN KEY (consolidation_id) REFERENCES consolidations(id),
    CONSTRAINT CK_cl_type CHECK (claim_type IN ('lost','damaged','missing_items','delay','wrong_charge','other')),
    CONSTRAINT CK_cl_status CHECK (status IN ('open','investigating','waiting_customer','approved','rejected','settled','closed')),
    CONSTRAINT CK_cl_liab CHECK (liability IN ('agency','warehouse','carrier','customer','undetermined')),
    CONSTRAINT CK_cl_settle CHECK (settlement_method IN ('wallet_credit','refund','reship','insurance','none'))
);
GO
CREATE INDEX IX_cl_open ON claims(tenant_id, status, created_at DESC);
GO

CREATE TABLE claim_events (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    claim_id            UNIQUEIDENTIFIER    NOT NULL,
    event_type          VARCHAR(30)         NOT NULL,
    body                NVARCHAR(MAX)       NULL,
    evidence_key        VARCHAR(400)        NULL,
    author_user_id      UNIQUEIDENTIFIER    NULL,
    author_scope        VARCHAR(20)         NOT NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ce_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_claim_events PRIMARY KEY (id),
    CONSTRAINT FK_ce_claim FOREIGN KEY (claim_id) REFERENCES claims(id) ON DELETE CASCADE
);
GO

/* ------------------------------------------------------------
   F. CUMPLIMIENTO ADUANAL
   ------------------------------------------------------------ */

CREATE TABLE restricted_items (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    country_code        CHAR(2)             NOT NULL,
    category            VARCHAR(60)         NOT NULL,
    keywords            NVARCHAR(600)       NOT NULL,
    action              VARCHAR(20)         NOT NULL,
    max_value           DECIMAL(12,2)       NULL,
    max_units           SMALLINT            NULL,
    requires_permit     BIT                 NOT NULL CONSTRAINT DF_ri_perm DEFAULT 0,
    note                NVARCHAR(400)       NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_ri_act DEFAULT 1,
    CONSTRAINT PK_restricted_items PRIMARY KEY (id),
    CONSTRAINT FK_ri_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_ri_action CHECK (action IN ('block','hold','warn','extra_fee'))
);
GO

CREATE TABLE package_compliance_flags (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    package_id          UNIQUEIDENTIFIER    NOT NULL,
    restricted_item_id  INT                 NULL,
    severity            VARCHAR(10)         NOT NULL,
    detail              NVARCHAR(400)       NULL,
    cleared_by          UNIQUEIDENTIFIER    NULL,
    cleared_at          DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_pcf_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_package_compliance_flags PRIMARY KEY (id),
    CONSTRAINT FK_pcf_package FOREIGN KEY (package_id) REFERENCES packages(id),
    CONSTRAINT FK_pcf_item FOREIGN KEY (restricted_item_id) REFERENCES restricted_items(id),
    CONSTRAINT CK_pcf_sev CHECK (severity IN ('info','warn','block'))
);
GO

/* ------------------------------------------------------------
   G. ANTIFRAUDE EN PAGOS E IDEMPOTENCIA
   ------------------------------------------------------------ */

ALTER TABLE payments ADD
    proof_hash          CHAR(64)        NULL,
    duplicate_of        UNIQUEIDENTIFIER NULL,
    risk_score          TINYINT         NOT NULL CONSTRAINT DF_pay_risk DEFAULT 0;
GO
ALTER TABLE payments ADD CONSTRAINT FK_pay_duplicate FOREIGN KEY (duplicate_of) REFERENCES payments(id);
GO
CREATE INDEX IX_pay_proof ON payments(tenant_id, proof_hash) WHERE proof_hash IS NOT NULL;
CREATE INDEX IX_pay_reference ON payments(tenant_id, reference) WHERE reference IS NOT NULL;
GO

CREATE TABLE payment_risk_flags (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    payment_id          UNIQUEIDENTIFIER    NOT NULL,
    flag_code           VARCHAR(40)         NOT NULL,
    detail              NVARCHAR(300)       NULL,
    weight              TINYINT             NOT NULL CONSTRAINT DF_prf_w DEFAULT 10,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_prf_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_payment_risk_flags PRIMARY KEY (id),
    CONSTRAINT FK_prf_payment FOREIGN KEY (payment_id) REFERENCES payments(id) ON DELETE CASCADE
);
GO

CREATE TABLE idempotency_keys (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    idem_key            VARCHAR(120)        NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    endpoint            VARCHAR(200)        NOT NULL,
    request_hash        CHAR(64)            NOT NULL,
    response_status     SMALLINT            NULL,
    response_body       NVARCHAR(MAX)       NULL,
    state               VARCHAR(20)         NOT NULL CONSTRAINT DF_ik_state DEFAULT 'in_progress',
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ik_ca DEFAULT SYSUTCDATETIME(),
    expires_at          DATETIME2(0)        NOT NULL,
    CONSTRAINT PK_idempotency_keys PRIMARY KEY (id),
    CONSTRAINT UQ_idempotency_keys UNIQUE (idem_key),
    CONSTRAINT CK_ik_state CHECK (state IN ('in_progress','completed','failed'))
);
GO

CREATE TABLE webhook_deliveries (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    endpoint_id         INT                 NOT NULL,
    event_code          VARCHAR(60)         NOT NULL,
    payload             NVARCHAR(MAX)       NOT NULL,
    signature           VARCHAR(200)        NOT NULL,
    attempts            TINYINT             NOT NULL CONSTRAINT DF_wd_att DEFAULT 0,
    response_code       SMALLINT            NULL,
    response_body       NVARCHAR(1000)      NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_wd_st DEFAULT 'pending',
    next_retry_at       DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_wd_ca DEFAULT SYSUTCDATETIME(),
    delivered_at        DATETIME2(0)        NULL,
    CONSTRAINT PK_webhook_deliveries PRIMARY KEY (id),
    CONSTRAINT FK_wd_endpoint FOREIGN KEY (endpoint_id) REFERENCES webhook_endpoints(id) ON DELETE CASCADE,
    CONSTRAINT CK_wd_status CHECK (status IN ('pending','delivered','failed','abandoned'))
);
GO
CREATE INDEX IX_wd_retry ON webhook_deliveries(status, next_retry_at) WHERE status = 'pending';
GO

/* ------------------------------------------------------------
   H. REFERIDOS
   ------------------------------------------------------------ */

ALTER TABLE customers ADD referral_code VARCHAR(20) NULL;
GO
CREATE UNIQUE INDEX UX_customers_referral ON customers(referral_code) WHERE referral_code IS NOT NULL;
GO

CREATE TABLE referral_programs (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_rp_act DEFAULT 0,
    referrer_reward     DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rp_rr DEFAULT 5,
    referee_reward      DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rp_re DEFAULT 5,
    reward_type         VARCHAR(20)         NOT NULL CONSTRAINT DF_rp_rt DEFAULT 'wallet_credit',
    trigger_condition   VARCHAR(30)         NOT NULL CONSTRAINT DF_rp_tc DEFAULT 'first_shipment',
    min_invoice_amount  DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rp_min DEFAULT 0,
    max_rewards_per_user SMALLINT           NOT NULL CONSTRAINT DF_rp_max DEFAULT 20,
    terms               NVARCHAR(MAX)       NULL,
    CONSTRAINT PK_referral_programs PRIMARY KEY (tenant_id),
    CONSTRAINT FK_rp_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_rp_trigger CHECK (trigger_condition IN ('registration','first_package','first_shipment','first_payment'))
);
GO

CREATE TABLE referrals (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    referrer_id         UNIQUEIDENTIFIER    NOT NULL,
    referee_id          UNIQUEIDENTIFIER    NOT NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_ref_st DEFAULT 'pending',
    referrer_reward     DECIMAL(10,2)       NOT NULL CONSTRAINT DF_ref_rr DEFAULT 0,
    referee_reward      DECIMAL(10,2)       NOT NULL CONSTRAINT DF_ref_re DEFAULT 0,
    granted_at          DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ref_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_referrals PRIMARY KEY (id),
    CONSTRAINT UQ_referrals UNIQUE (referee_id),
    CONSTRAINT FK_ref_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_ref_referrer FOREIGN KEY (referrer_id) REFERENCES customers(id),
    CONSTRAINT FK_ref_referee FOREIGN KEY (referee_id) REFERENCES customers(id),
    CONSTRAINT CK_ref_status CHECK (status IN ('pending','qualified','granted','void'))
);
GO

/* ------------------------------------------------------------
   I. INTELIGENCIA OPERATIVA
   ------------------------------------------------------------ */

CREATE TABLE transit_stats (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    city_id             INT                 NOT NULL,
    mode                VARCHAR(10)         NOT NULL,
    leg                 VARCHAR(20)         NOT NULL,
    sample_size         INT                 NOT NULL,
    avg_days            DECIMAL(6,2)        NOT NULL,
    p50_days            DECIMAL(6,2)        NOT NULL,
    p90_days            DECIMAL(6,2)        NOT NULL,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ts_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_transit_stats PRIMARY KEY (tenant_id, city_id, mode, leg),
    CONSTRAINT FK_ts_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_ts_city FOREIGN KEY (city_id) REFERENCES cities(id),
    CONSTRAINT CK_ts_leg CHECK (leg IN ('warehouse_to_departure','departure_to_arrival','arrival_to_delivery','total'))
);
GO

CREATE TABLE agency_health (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    period              CHAR(7)             NOT NULL,
    score               TINYINT             NOT NULL,
    packages_count      INT                 NOT NULL CONSTRAINT DF_ah_pc DEFAULT 0,
    packages_delta_pct  DECIMAL(6,2)        NOT NULL CONSTRAINT DF_ah_pd DEFAULT 0,
    active_users        SMALLINT            NOT NULL CONSTRAINT DF_ah_au DEFAULT 0,
    login_days          SMALLINT            NOT NULL CONSTRAINT DF_ah_ld DEFAULT 0,
    open_tickets        SMALLINT            NOT NULL CONSTRAINT DF_ah_ot DEFAULT 0,
    payment_delay_days  SMALLINT            NOT NULL CONSTRAINT DF_ah_pdd DEFAULT 0,
    churn_risk          VARCHAR(10)         NOT NULL CONSTRAINT DF_ah_cr DEFAULT 'low',
    computed_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_ah_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_agency_health PRIMARY KEY (tenant_id, period),
    CONSTRAINT FK_ah_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_ah_risk CHECK (churn_risk IN ('low','medium','high'))
);
GO

CREATE OR ALTER VIEW vw_customer_profitability AS
SELECT  c.tenant_id,
        c.id                AS customer_id,
        c.locker_code,
        c.first_name + ' ' + ISNULL(c.last_name, '') AS customer_name,
        COUNT(DISTINCT p.id)                        AS packages_total,
        ISNULL(SUM(p.weight_lb), 0)                 AS weight_total,
        ISNULL((SELECT SUM(i.total_amount) FROM invoices i WHERE i.customer_id = c.id AND i.status IN ('issued','partial','paid')), 0) AS revenue_total,
        ISNULL((SELECT SUM(i.total_amount - i.paid_amount) FROM invoices i WHERE i.customer_id = c.id AND i.status IN ('issued','partial','overdue')), 0) AS receivable,
        (SELECT COUNT(*) FROM support_tickets s WHERE s.customer_id = c.id)  AS tickets_total,
        (SELECT COUNT(*) FROM claims cl WHERE cl.customer_id = c.id)         AS claims_total,
        (SELECT COUNT(*) FROM package_requests pr WHERE pr.customer_id = c.id) AS requests_total,
        DATEDIFF(DAY, c.created_at, SYSUTCDATETIME())                        AS customer_age_days
FROM customers c
LEFT JOIN packages p ON p.customer_id = c.id
GROUP BY c.tenant_id, c.id, c.locker_code, c.first_name, c.last_name, c.created_at;
GO

CREATE OR ALTER VIEW vw_orphan_queue AS
SELECT  u.id            AS orphan_id,
        u.warehouse_id,
        w.code          AS warehouse_code,
        u.tracking_number,
        u.weight_lb,
        u.status,
        u.aging_days,
        u.candidates_json,
        u.created_at
FROM unidentified_packages u
JOIN warehouses w ON w.id = u.warehouse_id
WHERE u.status = 'open';
GO

/* ------------------------------------------------------------
   J. DATOS BASE DE LAS MEJORAS
   ------------------------------------------------------------ */

INSERT INTO warehouse_handling_rates (warehouse_id, tenant_id, fee_per_package, fee_per_lb, repack_fee, storage_per_day, free_days, monthly_minimum)
SELECT w.id, t.id, 1.25, 0.05, 3.50, 0.50, 30, 150.00
FROM warehouses w CROSS JOIN tenants t WHERE w.code = 'MIA01';
GO

INSERT INTO warehouse_locations (warehouse_id, code, zone, rack, shelf, location_type, max_packages)
SELECT w.id, l.code, l.zone, l.rack, l.shelf, l.tp, l.cap
FROM warehouses w
CROSS APPLY (VALUES
    ('A-01-1','A','01','1','shelf',40),
    ('A-01-2','A','01','2','shelf',40),
    ('A-02-1','A','02','1','shelf',40),
    ('B-01-1','B','01','1','shelf',40),
    ('OVR-01','OVR',NULL,NULL,'oversize',10),
    ('STG-01','STG',NULL,NULL,'staging',200),
    ('SEC-01','SEC',NULL,NULL,'secure',20)
) l(code, zone, rack, shelf, tp, cap)
WHERE w.code = 'MIA01';
GO

INSERT INTO restricted_items (tenant_id, country_code, category, keywords, action, max_value, requires_permit, note) VALUES
(NULL,'HN','Armas y municiones','arma,pistola,municion,rifle,cartucho','block',NULL,1,'Prohibido por regimen courier'),
(NULL,'HN','Baterias de litio sueltas','bateria,battery,lithium,powerbank','hold',NULL,0,'Requiere declaracion de mercancia peligrosa'),
(NULL,'HN','Medicamentos','medicamento,pastilla,farmaco,pill,drug','hold',NULL,1,'Requiere receta y permiso sanitario'),
(NULL,'HN','Perfumeria y aerosoles','perfume,aerosol,spray,alcohol','warn',NULL,0,'Restriccion de transporte aereo'),
(NULL,'HN','Alimentos perecederos','carne,lacteo,fruta,perecedero','block',NULL,0,'No se transporta'),
(NULL,'HN','Alto valor sin factura','joya,oro,reloj,diamante','hold',500,0,'Exige factura comercial y seguro'),
(NULL,'EC','Armas y municiones','arma,pistola,municion,rifle','block',NULL,1,'Prohibido por regimen 4x4'),
(NULL,'EC','Limite regimen 4x4','','warn',400,0,'Sobre 400 USD o 4 kg sale del regimen simplificado');
GO

INSERT INTO automation_rules (tenant_id, name, description, trigger_type, trigger_event, entity_type, conditions_json, cooldown_hours, is_system)
SELECT t.id, r.name, r.descr, r.tt, r.evt, r.ent, r.cond, r.cd, 1
FROM tenants t
CROSS APPLY (VALUES
    ('Aviso de almacenaje proximo','Avisa 5 dias antes de que empiece a cobrarse almacenaje','schedule',NULL,'package','{"daysUntilFreeEnd":5,"status":"in_warehouse"}',168),
    ('Cobro de almacenaje','Genera el cargo diario de almacenaje vencido','schedule',NULL,'package','{"storageExceeded":true}',24),
    ('Falta factura comercial','Recuerda al cliente subir la factura si el valor supera 100 USD','schedule',NULL,'package','{"hasInvoice":false,"minDeclaredValue":100,"daysInWarehouse":3}',72),
    ('Prealerta sin llegar','Marca como vencida la prealerta que no llego en 45 dias','schedule',NULL,'pre_alert','{"status":"waiting","olderThanDays":45}',24),
    ('Factura vencida','Recordatorio de cobro a los 3 y 7 dias del vencimiento','schedule',NULL,'invoice','{"status":"issued","overdueDays":[3,7]}',72),
    ('Paquete listo para retiro','Notifica cuando la consolidacion llega al almacen destino','event','consolidation.at_destination','consolidation','{}',1),
    ('Paquete huerfano antiguo','Alerta al supervisor si un huerfano lleva mas de 7 dias','schedule',NULL,'package','{"orphanDays":7}',24)
) r(name, descr, tt, evt, ent, cond, cd);
GO

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'notify', '{"event":"storage.warning","channels":["email","whatsapp","push"]}', 1
FROM automation_rules ar WHERE ar.name = 'Aviso de almacenaje proximo';

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'charge_fee', '{"concept":"STORAGE","source":"warehouse_rate"}', 1
FROM automation_rules ar WHERE ar.name = 'Cobro de almacenaje';

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'notify', '{"event":"package.invoice_required","channels":["email","whatsapp"]}', 1
FROM automation_rules ar WHERE ar.name = 'Falta factura comercial';

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'change_status', '{"entity":"pre_alert","status":"expired"}', 1
FROM automation_rules ar WHERE ar.name = 'Prealerta sin llegar';

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'notify', '{"event":"invoice.overdue","channels":["email","whatsapp"]}', 1
FROM automation_rules ar WHERE ar.name = 'Factura vencida';

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'notify', '{"event":"consolidation.ready_for_pickup","channels":["whatsapp","push","email"]}', 1
FROM automation_rules ar WHERE ar.name = 'Paquete listo para retiro';

INSERT INTO automation_actions (rule_id, action_type, config_json, sort_order)
SELECT ar.id, 'create_ticket', '{"subject":"Paquete huerfano sin resolver","priority":"high"}', 1
FROM automation_rules ar WHERE ar.name = 'Paquete huerfano antiguo';
GO

INSERT INTO referral_programs (tenant_id, is_active, referrer_reward, referee_reward, trigger_condition)
SELECT id, 1, 5.00, 5.00, 'first_shipment' FROM tenants;
GO

UPDATE customers SET referral_code = UPPER(LEFT(REPLACE(CAST(NEWID() AS VARCHAR(40)), '-', ''), 8)) WHERE referral_code IS NULL;
GO
