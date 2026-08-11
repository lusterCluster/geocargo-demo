/* ============================================================
   GEROCARGO SUITE - Modulos de plataforma, configuracion y chatbot
   Requiere 01_schema.sql y 03_delta_pwa_facturacion.sql
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   A. SUSCRIPCION DEL SAAS (lo que la agencia paga a la plataforma)
   ------------------------------------------------------------ */

CREATE TABLE features (
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    description         NVARCHAR(300)       NULL,
    module              VARCHAR(40)         NOT NULL,
    is_addon            BIT                 NOT NULL CONSTRAINT DF_feat_addon DEFAULT 0,
    addon_price_month   DECIMAL(10,2)       NOT NULL CONSTRAINT DF_feat_price DEFAULT 0,
    CONSTRAINT PK_features PRIMARY KEY (code)
);
GO

CREATE TABLE plans (
    id                  INT IDENTITY(1,1)   NOT NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(80)        NOT NULL,
    description         NVARCHAR(300)       NULL,
    price_month         DECIMAL(10,2)       NOT NULL,
    price_year          DECIMAL(10,2)       NULL,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_plan_cur DEFAULT 'USD',
    setup_fee           DECIMAL(10,2)       NOT NULL CONSTRAINT DF_plan_setup DEFAULT 0,
    max_users           INT                 NULL,
    max_customers       INT                 NULL,
    max_packages_month  INT                 NULL,
    max_warehouses      SMALLINT            NOT NULL CONSTRAINT DF_plan_wh DEFAULT 1,
    storage_gb          INT                 NOT NULL CONSTRAINT DF_plan_stg DEFAULT 20,
    overage_per_package DECIMAL(10,4)       NOT NULL CONSTRAINT DF_plan_over DEFAULT 0,
    trial_days          SMALLINT            NOT NULL CONSTRAINT DF_plan_trial DEFAULT 14,
    grace_days          SMALLINT            NOT NULL CONSTRAINT DF_plan_grace DEFAULT 7,
    is_public           BIT                 NOT NULL CONSTRAINT DF_plan_pub DEFAULT 1,
    sort_order          SMALLINT            NOT NULL CONSTRAINT DF_plan_sort DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_plan_act DEFAULT 1,
    CONSTRAINT PK_plans PRIMARY KEY (id),
    CONSTRAINT UQ_plans_code UNIQUE (code)
);
GO

CREATE TABLE plan_features (
    plan_id             INT                 NOT NULL,
    feature_code        VARCHAR(40)         NOT NULL,
    included            BIT                 NOT NULL CONSTRAINT DF_pf_inc DEFAULT 1,
    quota               INT                 NULL,
    CONSTRAINT PK_plan_features PRIMARY KEY (plan_id, feature_code),
    CONSTRAINT FK_pf_plan FOREIGN KEY (plan_id) REFERENCES plans(id) ON DELETE CASCADE,
    CONSTRAINT FK_pf_feature FOREIGN KEY (feature_code) REFERENCES features(code)
);
GO

CREATE TABLE subscriptions (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_sub_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    plan_id             INT                 NOT NULL,
    billing_cycle       VARCHAR(10)         NOT NULL CONSTRAINT DF_sub_cyc DEFAULT 'monthly',
    price               DECIMAL(10,2)       NOT NULL,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_sub_cur DEFAULT 'USD',
    discount_percent    DECIMAL(5,2)        NOT NULL CONSTRAINT DF_sub_disc DEFAULT 0,
    started_at          DATE                NOT NULL,
    current_period_end  DATE                NOT NULL,
    grace_days          SMALLINT            NOT NULL CONSTRAINT DF_sub_grace DEFAULT 7,
    auto_renew          BIT                 NOT NULL CONSTRAINT DF_sub_auto DEFAULT 1,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_sub_st DEFAULT 'active',
    gateway_ref         VARCHAR(120)        NULL,
    cancelled_at        DATETIME2(0)        NULL,
    cancel_reason       NVARCHAR(300)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_sub_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_subscriptions PRIMARY KEY (id),
    CONSTRAINT FK_sub_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_sub_plan FOREIGN KEY (plan_id) REFERENCES plans(id),
    CONSTRAINT CK_sub_cycle CHECK (billing_cycle IN ('monthly','quarterly','yearly')),
    CONSTRAINT CK_sub_status CHECK (status IN ('trial','active','past_due','grace','suspended','cancelled'))
);
GO
CREATE UNIQUE INDEX UX_sub_active ON subscriptions(tenant_id) WHERE status IN ('trial','active','past_due','grace');
GO

CREATE TABLE subscription_addons (
    subscription_id     UNIQUEIDENTIFIER    NOT NULL,
    feature_code        VARCHAR(40)         NOT NULL,
    price_month         DECIMAL(10,2)       NOT NULL,
    activated_at        DATETIME2(0)        NOT NULL CONSTRAINT DF_sa_act DEFAULT SYSUTCDATETIME(),
    cancelled_at        DATETIME2(0)        NULL,
    CONSTRAINT PK_subscription_addons PRIMARY KEY (subscription_id, feature_code),
    CONSTRAINT FK_sa_sub FOREIGN KEY (subscription_id) REFERENCES subscriptions(id) ON DELETE CASCADE,
    CONSTRAINT FK_sa_feature FOREIGN KEY (feature_code) REFERENCES features(code)
);
GO

CREATE TABLE subscription_events (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    subscription_id     UNIQUEIDENTIFIER    NOT NULL,
    event_type          VARCHAR(40)         NOT NULL,
    detail              NVARCHAR(400)       NULL,
    amount              DECIMAL(10,2)       NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_se_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_subscription_events PRIMARY KEY (id),
    CONSTRAINT FK_se_sub FOREIGN KEY (subscription_id) REFERENCES subscriptions(id) ON DELETE CASCADE,
    CONSTRAINT CK_se_type CHECK (event_type IN ('created','renewed','upgraded','downgraded','payment_received','payment_failed','suspended','reactivated','cancelled','addon_added','addon_removed','trial_extended'))
);
GO

CREATE TABLE platform_invoices (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_pi_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    subscription_id     UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    period_start        DATE                NOT NULL,
    period_end          DATE                NOT NULL,
    base_amount         DECIMAL(10,2)       NOT NULL,
    addons_amount       DECIMAL(10,2)       NOT NULL CONSTRAINT DF_pi_add DEFAULT 0,
    overage_qty         INT                 NOT NULL CONSTRAINT DF_pi_oq DEFAULT 0,
    overage_amount      DECIMAL(10,2)       NOT NULL CONSTRAINT DF_pi_oa DEFAULT 0,
    tax_amount          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_pi_tax DEFAULT 0,
    total_amount        DECIMAL(10,2)       NOT NULL,
    due_date            DATE                NOT NULL,
    paid_at             DATETIME2(0)        NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_pi_st DEFAULT 'issued',
    gateway_ref         VARCHAR(120)        NULL,
    CONSTRAINT PK_platform_invoices PRIMARY KEY (id),
    CONSTRAINT UQ_platform_invoices UNIQUE (number),
    CONSTRAINT FK_pi_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_pi_sub FOREIGN KEY (subscription_id) REFERENCES subscriptions(id),
    CONSTRAINT CK_pi_status CHECK (status IN ('issued','paid','overdue','void'))
);
GO

CREATE TABLE usage_counters (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    period              CHAR(7)             NOT NULL,
    metric              VARCHAR(40)         NOT NULL,
    value               INT                 NOT NULL CONSTRAINT DF_uc_val DEFAULT 0,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_uc_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_usage_counters PRIMARY KEY (tenant_id, period, metric),
    CONSTRAINT FK_uc_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

/* ------------------------------------------------------------
   B. SOLICITUDES DE LA AGENCIA HACIA LA PLATAFORMA
   ------------------------------------------------------------ */

CREATE TABLE platform_requests (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_pr2_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    subject             NVARCHAR(200)       NOT NULL,
    category            VARCHAR(40)         NOT NULL,
    priority            VARCHAR(10)         NOT NULL CONSTRAINT DF_pr2_pri DEFAULT 'normal',
    status              VARCHAR(30)         NOT NULL CONSTRAINT DF_pr2_st DEFAULT 'open',
    body                NVARCHAR(MAX)       NULL,
    assigned_to         UNIQUEIDENTIFIER    NULL,
    last_reply_at       DATETIME2(0)        NULL,
    last_reply_by       VARCHAR(20)         NULL,
    resolved_at         DATETIME2(0)        NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_pr2_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_platform_requests PRIMARY KEY (id),
    CONSTRAINT UQ_platform_requests UNIQUE (number),
    CONSTRAINT FK_pr2_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_pr2_cat CHECK (category IN ('bug','feature','billing','integration','training','other')),
    CONSTRAINT CK_pr2_pri CHECK (priority IN ('low','normal','high','urgent')),
    CONSTRAINT CK_pr2_st CHECK (status IN ('open','in_progress','waiting_agency','waiting_platform','resolved','closed'))
);
GO
CREATE INDEX IX_pr2_status ON platform_requests(status, created_at DESC);
GO

CREATE TABLE platform_request_messages (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    request_id          UNIQUEIDENTIFIER    NOT NULL,
    author_user_id      UNIQUEIDENTIFIER    NULL,
    author_scope        VARCHAR(20)         NOT NULL,
    body                NVARCHAR(MAX)       NOT NULL,
    attachment_key      VARCHAR(400)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_prm_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_platform_request_messages PRIMARY KEY (id),
    CONSTRAINT FK_prm_request FOREIGN KEY (request_id) REFERENCES platform_requests(id) ON DELETE CASCADE,
    CONSTRAINT CK_prm_scope CHECK (author_scope IN ('agency','platform'))
);
GO

/* ------------------------------------------------------------
   C. ESTADOS CONFIGURABLES POR ENTIDAD
   ------------------------------------------------------------ */

CREATE TABLE status_definitions (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    entity_type         VARCHAR(20)         NOT NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(80)        NOT NULL,
    icon                NVARCHAR(20)        NULL,
    color               CHAR(7)             NOT NULL CONSTRAINT DF_sd_color DEFAULT '#667085',
    sort_order          SMALLINT            NOT NULL CONSTRAINT DF_sd_sort DEFAULT 0,
    is_initial          BIT                 NOT NULL CONSTRAINT DF_sd_init DEFAULT 0,
    is_final            BIT                 NOT NULL CONSTRAINT DF_sd_fin DEFAULT 0,
    notifies_customer   BIT                 NOT NULL CONSTRAINT DF_sd_not DEFAULT 0,
    notification_event  VARCHAR(60)         NULL,
    is_system           BIT                 NOT NULL CONSTRAINT DF_sd_sys DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_sd_act DEFAULT 1,
    CONSTRAINT PK_status_definitions PRIMARY KEY (id),
    CONSTRAINT UQ_status_definitions UNIQUE (tenant_id, entity_type, code),
    CONSTRAINT FK_sd_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_sd_entity CHECK (entity_type IN ('package','consolidation','master_guide','shipment','pickup','invoice'))
);
GO

CREATE TABLE status_transitions (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    from_status_id      INT                 NOT NULL,
    to_status_id        INT                 NOT NULL,
    required_permission VARCHAR(80)         NULL,
    requires_note       BIT                 NOT NULL CONSTRAINT DF_st_note DEFAULT 0,
    CONSTRAINT PK_status_transitions PRIMARY KEY (id),
    CONSTRAINT UQ_status_transitions UNIQUE (from_status_id, to_status_id),
    CONSTRAINT FK_st_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_st_from FOREIGN KEY (from_status_id) REFERENCES status_definitions(id),
    CONSTRAINT FK_st_to FOREIGN KEY (to_status_id) REFERENCES status_definitions(id)
);
GO

ALTER TABLE packages       ADD status_id INT NULL CONSTRAINT FK_pkg_status FOREIGN KEY (status_id) REFERENCES status_definitions(id);
ALTER TABLE consolidations ADD status_id INT NULL CONSTRAINT FK_con_status FOREIGN KEY (status_id) REFERENCES status_definitions(id);
ALTER TABLE master_guides  ADD status_id INT NULL CONSTRAINT FK_mg_status  FOREIGN KEY (status_id) REFERENCES status_definitions(id);
ALTER TABLE shipments      ADD status_id INT NULL CONSTRAINT FK_sh_status  FOREIGN KEY (status_id) REFERENCES status_definitions(id);
GO

/* ------------------------------------------------------------
   D. IMPORTACION DE CLIENTES
   ------------------------------------------------------------ */

CREATE TABLE import_jobs (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_ij_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    job_type            VARCHAR(30)         NOT NULL CONSTRAINT DF_ij_type DEFAULT 'customers',
    file_key            VARCHAR(400)        NOT NULL,
    file_name           NVARCHAR(200)       NULL,
    mapping_json        NVARCHAR(MAX)       NULL,
    total_rows          INT                 NOT NULL CONSTRAINT DF_ij_tr DEFAULT 0,
    imported_rows       INT                 NOT NULL CONSTRAINT DF_ij_ir DEFAULT 0,
    skipped_rows        INT                 NOT NULL CONSTRAINT DF_ij_sr DEFAULT 0,
    failed_rows         INT                 NOT NULL CONSTRAINT DF_ij_fr DEFAULT 0,
    generate_passwords  BIT                 NOT NULL CONSTRAINT DF_ij_gp DEFAULT 1,
    send_welcome        BIT                 NOT NULL CONSTRAINT DF_ij_sw DEFAULT 0,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_ij_st DEFAULT 'uploaded',
    error_message       NVARCHAR(400)       NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ij_ca DEFAULT SYSUTCDATETIME(),
    finished_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_import_jobs PRIMARY KEY (id),
    CONSTRAINT FK_ij_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_ij_status CHECK (status IN ('uploaded','mapping','processing','completed','failed','cancelled'))
);
GO

CREATE TABLE import_job_rows (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    job_id              UNIQUEIDENTIFIER    NOT NULL,
    row_number          INT                 NOT NULL,
    payload_json        NVARCHAR(MAX)       NOT NULL,
    result              VARCHAR(20)         NOT NULL CONSTRAINT DF_ijr_res DEFAULT 'pending',
    created_entity_id   UNIQUEIDENTIFIER    NULL,
    locker_code         VARCHAR(20)         NULL,
    error_message       NVARCHAR(400)       NULL,
    CONSTRAINT PK_import_job_rows PRIMARY KEY (id),
    CONSTRAINT FK_ijr_job FOREIGN KEY (job_id) REFERENCES import_jobs(id) ON DELETE CASCADE,
    CONSTRAINT CK_ijr_result CHECK (result IN ('pending','imported','skipped','failed'))
);
GO

/* ------------------------------------------------------------
   E. CHATBOT OPERATIVO Y DE CLIENTES
   ------------------------------------------------------------ */

CREATE TABLE chatbot_settings (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    is_enabled          BIT                 NOT NULL CONSTRAINT DF_cbs_en DEFAULT 1,
    display_name        NVARCHAR(60)        NOT NULL CONSTRAINT DF_cbs_name DEFAULT 'Asistente',
    role_title          NVARCHAR(80)        NULL,
    avatar_url          VARCHAR(400)        NULL,
    accent_color        CHAR(7)             NOT NULL CONSTRAINT DF_cbs_color DEFAULT '#2E5BFF',
    welcome_message     NVARCHAR(400)       NOT NULL CONSTRAINT DF_cbs_wel DEFAULT 'Hola, puedo consultar metricas, clientes y paquetes.',
    tone                VARCHAR(20)         NOT NULL CONSTRAINT DF_cbs_tone DEFAULT 'professional',
    system_prompt       NVARCHAR(MAX)       NULL,
    model               VARCHAR(60)         NOT NULL CONSTRAINT DF_cbs_model DEFAULT 'claude-sonnet-4-6',
    max_tokens          INT                 NOT NULL CONSTRAINT DF_cbs_mt DEFAULT 1024,
    monthly_message_cap INT                 NOT NULL CONSTRAINT DF_cbs_cap DEFAULT 3000,
    enabled_for_staff   BIT                 NOT NULL CONSTRAINT DF_cbs_staff DEFAULT 1,
    enabled_for_customer BIT                NOT NULL CONSTRAINT DF_cbs_cust DEFAULT 1,
    handoff_enabled     BIT                 NOT NULL CONSTRAINT DF_cbs_ho DEFAULT 1,
    handoff_email       VARCHAR(190)        NULL,
    business_hours_json NVARCHAR(MAX)       NULL,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cbs_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_chatbot_settings PRIMARY KEY (tenant_id),
    CONSTRAINT FK_cbs_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_cbs_tone CHECK (tone IN ('professional','friendly','concise'))
);
GO

CREATE TABLE chatbot_tools (
    code                VARCHAR(60)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    description         NVARCHAR(400)       NOT NULL,
    input_schema        NVARCHAR(MAX)       NOT NULL,
    audience            VARCHAR(20)         NOT NULL,
    required_permission VARCHAR(80)         NULL,
    is_write            BIT                 NOT NULL CONSTRAINT DF_ct_write DEFAULT 0,
    CONSTRAINT PK_chatbot_tools PRIMARY KEY (code),
    CONSTRAINT CK_ct_audience CHECK (audience IN ('staff','customer','both'))
);
GO

CREATE TABLE chatbot_tenant_tools (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    tool_code           VARCHAR(60)         NOT NULL,
    is_enabled          BIT                 NOT NULL CONSTRAINT DF_ctt_en DEFAULT 1,
    CONSTRAINT PK_chatbot_tenant_tools PRIMARY KEY (tenant_id, tool_code),
    CONSTRAINT FK_ctt_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_ctt_tool FOREIGN KEY (tool_code) REFERENCES chatbot_tools(code)
);
GO

CREATE TABLE chatbot_quick_actions (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    label               NVARCHAR(80)        NOT NULL,
    hint                NVARCHAR(160)       NULL,
    prompt              NVARCHAR(400)       NOT NULL,
    icon                VARCHAR(40)         NULL,
    audience            VARCHAR(20)         NOT NULL CONSTRAINT DF_cqa_aud DEFAULT 'staff',
    sort_order          SMALLINT            NOT NULL CONSTRAINT DF_cqa_sort DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_cqa_act DEFAULT 1,
    CONSTRAINT PK_chatbot_quick_actions PRIMARY KEY (id),
    CONSTRAINT FK_cqa_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE chatbot_rules (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    match_type          VARCHAR(20)         NOT NULL,
    pattern             NVARCHAR(400)       NOT NULL,
    audience            VARCHAR(20)         NOT NULL CONSTRAINT DF_cbr_aud DEFAULT 'both',
    action              VARCHAR(20)         NOT NULL,
    response_text       NVARCHAR(MAX)       NULL,
    tool_code           VARCHAR(60)         NULL,
    priority            SMALLINT            NOT NULL CONSTRAINT DF_cbr_pri DEFAULT 100,
    is_active           BIT                 NOT NULL CONSTRAINT DF_cbr_act DEFAULT 1,
    CONSTRAINT PK_chatbot_rules PRIMARY KEY (id),
    CONSTRAINT FK_cbr_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_cbr_tool FOREIGN KEY (tool_code) REFERENCES chatbot_tools(code),
    CONSTRAINT CK_cbr_match CHECK (match_type IN ('keyword','regex','always')),
    CONSTRAINT CK_cbr_action CHECK (action IN ('reply','run_tool','handoff','block'))
);
GO

CREATE TABLE chatbot_knowledge (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    title               NVARCHAR(200)       NOT NULL,
    content             NVARCHAR(MAX)       NOT NULL,
    tags                NVARCHAR(300)       NULL,
    audience            VARCHAR(20)         NOT NULL CONSTRAINT DF_ck_aud DEFAULT 'both',
    is_active           BIT                 NOT NULL CONSTRAINT DF_ck_act DEFAULT 1,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ck_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_chatbot_knowledge PRIMARY KEY (id),
    CONSTRAINT FK_ck_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE chatbot_sessions (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_cse_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    audience            VARCHAR(20)         NOT NULL,
    user_id             UNIQUEIDENTIFIER    NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    channel             VARCHAR(20)         NOT NULL CONSTRAINT DF_cse_ch DEFAULT 'web',
    message_count       INT                 NOT NULL CONSTRAINT DF_cse_mc DEFAULT 0,
    tokens_in           INT                 NOT NULL CONSTRAINT DF_cse_ti DEFAULT 0,
    tokens_out          INT                 NOT NULL CONSTRAINT DF_cse_to DEFAULT 0,
    cost_usd            DECIMAL(10,5)       NOT NULL CONSTRAINT DF_cse_cost DEFAULT 0,
    escalated_ticket_id UNIQUEIDENTIFIER    NULL,
    rating              TINYINT             NULL,
    started_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cse_sa DEFAULT SYSUTCDATETIME(),
    ended_at            DATETIME2(0)        NULL,
    CONSTRAINT PK_chatbot_sessions PRIMARY KEY (id),
    CONSTRAINT FK_cse_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_cse_user FOREIGN KEY (user_id) REFERENCES users(id),
    CONSTRAINT FK_cse_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_cse_ticket FOREIGN KEY (escalated_ticket_id) REFERENCES support_tickets(id),
    CONSTRAINT CK_cse_aud CHECK (audience IN ('staff','customer'))
);
GO
CREATE INDEX IX_cse_tenant ON chatbot_sessions(tenant_id, started_at DESC);
GO

CREATE TABLE chatbot_messages (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    session_id          UNIQUEIDENTIFIER    NOT NULL,
    role                VARCHAR(12)         NOT NULL,
    content             NVARCHAR(MAX)       NULL,
    tool_code           VARCHAR(60)         NULL,
    tool_input          NVARCHAR(MAX)       NULL,
    tool_output         NVARCHAR(MAX)       NULL,
    tokens_in           INT                 NULL,
    tokens_out          INT                 NULL,
    latency_ms          INT                 NULL,
    matched_rule_id     INT                 NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cbm_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_chatbot_messages PRIMARY KEY (id),
    CONSTRAINT FK_cbm_session FOREIGN KEY (session_id) REFERENCES chatbot_sessions(id) ON DELETE CASCADE,
    CONSTRAINT FK_cbm_rule FOREIGN KEY (matched_rule_id) REFERENCES chatbot_rules(id),
    CONSTRAINT CK_cbm_role CHECK (role IN ('user','assistant','tool','system'))
);
GO
CREATE INDEX IX_cbm_session ON chatbot_messages(session_id, created_at);
GO

/* ------------------------------------------------------------
   F. CANALES DE ENVIO Y REPUTACION DE CORREO
   ------------------------------------------------------------ */

CREATE TABLE notification_settings (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    event_code          VARCHAR(60)         NOT NULL,
    channel             VARCHAR(20)         NOT NULL,
    is_enabled          BIT                 NOT NULL CONSTRAINT DF_ns_en DEFAULT 1,
    delay_minutes       SMALLINT            NOT NULL CONSTRAINT DF_ns_delay DEFAULT 0,
    audience            VARCHAR(20)         NOT NULL CONSTRAINT DF_ns_aud DEFAULT 'customer',
    CONSTRAINT PK_notification_settings PRIMARY KEY (tenant_id, event_code, channel),
    CONSTRAINT FK_ns_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE email_domains (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    domain              VARCHAR(190)        NOT NULL,
    from_name           NVARCHAR(120)       NULL,
    spf_verified        BIT                 NOT NULL CONSTRAINT DF_ed_spf DEFAULT 0,
    dkim_verified       BIT                 NOT NULL CONSTRAINT DF_ed_dkim DEFAULT 0,
    dmarc_verified      BIT                 NOT NULL CONSTRAINT DF_ed_dmarc DEFAULT 0,
    provider_ref        VARCHAR(120)        NULL,
    verified_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_email_domains PRIMARY KEY (id),
    CONSTRAINT UQ_email_domains UNIQUE (domain),
    CONSTRAINT FK_ed_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE whatsapp_accounts (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    waba_id             VARCHAR(60)         NOT NULL,
    phone_number_id     VARCHAR(60)         NOT NULL,
    display_phone       VARCHAR(30)         NOT NULL,
    token_secret_ref    VARCHAR(200)        NOT NULL,
    quality_rating      VARCHAR(20)         NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_wa_st DEFAULT 'pending',
    connected_at        DATETIME2(0)        NULL,
    CONSTRAINT PK_whatsapp_accounts PRIMARY KEY (id),
    CONSTRAINT UQ_whatsapp_accounts UNIQUE (phone_number_id),
    CONSTRAINT FK_wa_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_wa_status CHECK (status IN ('pending','connected','suspended','disconnected'))
);
GO

CREATE TABLE whatsapp_templates (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    event_code          VARCHAR(60)         NOT NULL,
    template_name       VARCHAR(120)        NOT NULL,
    language            VARCHAR(10)         NOT NULL CONSTRAINT DF_wt_lang DEFAULT 'es',
    approval_status     VARCHAR(20)         NOT NULL CONSTRAINT DF_wt_st DEFAULT 'pending',
    variables_json      NVARCHAR(MAX)       NULL,
    CONSTRAINT PK_whatsapp_templates PRIMARY KEY (id),
    CONSTRAINT UQ_whatsapp_templates UNIQUE (tenant_id, template_name, language),
    CONSTRAINT FK_wt_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

/* ------------------------------------------------------------
   G. SALDO Y REFERIDOS
   ------------------------------------------------------------ */

CREATE TABLE wallet_transactions (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    kind                VARCHAR(20)         NOT NULL,
    amount              DECIMAL(12,2)       NOT NULL,
    balance_after       DECIMAL(12,2)       NOT NULL,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_wtx_cur DEFAULT 'USD',
    reference_type      VARCHAR(20)         NULL,
    reference_id        UNIQUEIDENTIFIER    NULL,
    description         NVARCHAR(300)       NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_wtx_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_wallet_transactions PRIMARY KEY (id),
    CONSTRAINT FK_wtx_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_wtx_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT CK_wtx_kind CHECK (kind IN ('topup','payment','refund','referral_bonus','adjustment','storage_fee'))
);
GO
CREATE INDEX IX_wtx_customer ON wallet_transactions(customer_id, created_at DESC);
GO

/* ------------------------------------------------------------
   H. DATOS BASE
   ------------------------------------------------------------ */

INSERT INTO features (code, name, module, is_addon, addon_price_month, description) VALUES
('custom_domain','Dominio personalizado','platform',1,25,'La agencia usa su propio dominio en portal y consola'),
('api_access','Acceso a API','platform',1,35,'Credenciales y webhooks para integrar sistemas externos'),
('white_label','Marca blanca','platform',1,45,'Sin referencias a la plataforma en portal, correos y PDF'),
('pwa_app','App instalable del cliente','platform',0,0,'PWA con iconos y notificaciones push de la agencia'),
('whatsapp','Notificaciones por WhatsApp','notifications',1,39,'Plantillas aprobadas y envio por WhatsApp Business'),
('warehouse_app','App de bodega','warehouse',1,49,'Escaneo continuo, bascula bluetooth y modo sin conexion'),
('invoice_ocr','Lectura automatica de facturas','warehouse',1,29,'Extrae proveedor, descripcion y valor declarado'),
('multi_warehouse','Multiples bodegas','warehouse',1,35,'Mas de una bodega de origen'),
('fiscal_invoice','Facturacion fiscal local','billing',1,59,'SAR Honduras o SRI Ecuador'),
('online_payments','Pagos con tarjeta','billing',1,0,'Cobro en linea con pasarela'),
('margin_reports','Reportes de margen','reports',0,0,'Costo contra facturado por guia master'),
('chatbot','Asistente con IA','platform',0,0,'Consulta de metricas, clientes y paquetes');
GO

INSERT INTO plans (code, name, price_month, price_year, setup_fee, max_users, max_customers, max_packages_month, storage_gb, overage_per_package, trial_days, grace_days, sort_order) VALUES
('starter','Arranque',   79.00,  790.00, 0,    3,  500,   500, 20, 0.10, 14, 7, 1),
('growth','Crecimiento',149.00, 1490.00, 0,   10, 3000,  2000, 60, 0.08, 14, 7, 2),
('pro','Profesional',   299.00, 2990.00, 0, NULL, NULL,  8000, 200, 0.05, 7, 7, 3),
('enterprise','Corporativo', 690.00, 6900.00, 900, NULL, NULL, NULL, 500, 0.00, 0, 15, 4);
GO

INSERT INTO plan_features (plan_id, feature_code, included)
SELECT p.id, f.code, CASE
    WHEN f.is_addon = 0 THEN 1
    WHEN p.code = 'enterprise' THEN 1
    WHEN p.code = 'pro' AND f.code IN ('custom_domain','api_access','whatsapp','warehouse_app','online_payments') THEN 1
    WHEN p.code = 'growth' AND f.code IN ('custom_domain','whatsapp','online_payments') THEN 1
    ELSE 0 END
FROM plans p CROSS JOIN features f;
GO

INSERT INTO chatbot_tools (code, name, description, input_schema, audience, required_permission, is_write) VALUES
('daily_metrics','Metricas del dia','Paquetes recibidos, pendientes, despachados y facturado del dia','{"type":"object","properties":{"date":{"type":"string"}}}','staff','dashboard.view',0),
('find_customer','Buscar cliente','Busca por nombre, documento, correo o casillero','{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}','staff','customers.view',0),
('find_package','Buscar paquete','Busca por tracking, recibo o consolidacion','{"type":"object","properties":{"code":{"type":"string"}},"required":["code"]}','both',NULL,0),
('my_packages','Mis paquetes','Lista los paquetes del cliente autenticado','{"type":"object","properties":{"status":{"type":"string"}}}','customer',NULL,0),
('my_address','Mi direccion de Miami','Devuelve la direccion con el casillero del cliente','{"type":"object","properties":{}}','customer',NULL,0),
('quote_shipping','Cotizar envio','Calcula el costo estimado de un envio','{"type":"object","properties":{"weightLb":{"type":"number"},"cityId":{"type":"integer"},"mode":{"type":"string"}},"required":["weightLb"]}','both',NULL,0),
('pending_invoices','Facturas pendientes','Facturas por cobrar del cliente o de la agencia','{"type":"object","properties":{"customerId":{"type":"string"}}}','both','invoices.view',0),
('warehouse_inventory','Inventario en bodega','Paquetes en bodega y almacenaje vencido','{"type":"object","properties":{"exceededOnly":{"type":"boolean"}}}','staff','packages.view',0),
('create_ticket','Abrir ticket de soporte','Escala la conversacion a un agente humano','{"type":"object","properties":{"subject":{"type":"string"},"body":{"type":"string"}},"required":["subject"]}','both',NULL,1);
GO

INSERT INTO chatbot_tenant_tools (tenant_id, tool_code, is_enabled)
SELECT t.id, ct.code, 1 FROM tenants t CROSS JOIN chatbot_tools ct;
GO

INSERT INTO chatbot_settings (tenant_id, display_name, role_title, welcome_message, handoff_email)
SELECT id, 'Sofia', 'Asistente de operaciones',
       'Hola, puedo consultar metricas del dia, buscar clientes y rastrear paquetes.',
       'soporte@' + LOWER(code) + '.com'
FROM tenants;
GO

INSERT INTO chatbot_quick_actions (tenant_id, label, hint, prompt, icon, audience, sort_order)
SELECT t.id, q.label, q.hint, q.prompt, q.icon, q.audience, q.ord
FROM tenants t
CROSS APPLY (VALUES
    ('Metricas del dia','Recibidos, pendientes, despachados','Dame las metricas de hoy','activity','staff',1),
    ('Buscar cliente','Por nombre, documento o casillero','Busca al cliente ','user','staff',2),
    ('Buscar paquete','Por tracking o consolidacion','Busca el paquete ','package','staff',3),
    ('Mis paquetes','Que tengo en bodega','Muestrame mis paquetes en bodega','box','customer',1),
    ('Mi direccion','Direccion de Miami con mi casillero','Cual es mi direccion de Miami','map','customer',2),
    ('Cotizar envio','Costo estimado','Cotiza un envio de 10 libras','calculator','customer',3)
) q(label, hint, prompt, icon, audience, ord);
GO

INSERT INTO chatbot_rules (tenant_id, name, match_type, pattern, audience, action, response_text, priority)
SELECT t.id, r.name, r.mt, r.pat, r.aud, r.act, r.txt, r.pri
FROM tenants t
CROSS APPLY (VALUES
    ('Reclamo de paquete perdido','keyword','perdido,extraviado,no llego,reclamo','customer','handoff',NULL,10),
    ('Solicitud de reembolso','keyword','reembolso,devolver dinero,cobro indebido','customer','handoff',NULL,10),
    ('Datos sensibles','regex','\d{13,19}','both','block','Por seguridad no compartas numeros de tarjeta por este canal.',1),
    ('Horario de atencion','keyword','horario,a que hora,abren,cierran','both','reply','Atendemos de lunes a viernes de 8:00 a 17:00 y sabados de 8:00 a 12:00.',50)
) r(name, mt, pat, aud, act, txt, pri);
GO

INSERT INTO status_definitions (tenant_id, entity_type, code, name, icon, color, sort_order, is_initial, is_final, notifies_customer, notification_event, is_system)
SELECT t.id, s.ent, s.code, s.name, s.icon, s.color, s.ord, s.ini, s.fin, s.notif, s.evt, s.sys
FROM tenants t
CROSS APPLY (VALUES
    ('package','unassigned','Sin asignar','?','#F79009',0,1,0,0,NULL,1),
    ('package','in_warehouse','En bodega','#','#12B76A',1,0,0,1,'package.received',1),
    ('package','processing','Procesando','~','#2E90FA',2,0,0,0,NULL,0),
    ('package','on_hold','Retenido','!','#F04438',3,0,0,1,'package.on_hold',0),
    ('package','in_consolidation','En consolidacion','+','#6938EF',4,0,0,0,NULL,1),
    ('package','shipped','Embarcado','>','#2E90FA',5,0,0,1,'package.shipped',1),
    ('package','delivered','Entregado','*','#12B76A',6,0,1,1,'package.delivered',1),
    ('package','returned','Devuelto','<','#F04438',7,0,1,1,'package.returned',0),
    ('package','cancelled','Cancelado','x','#667085',8,0,1,0,NULL,1),
    ('consolidation','requested','Pendiente','~','#F79009',1,1,0,0,NULL,1),
    ('consolidation','approved','Aprobada','v','#2E90FA',2,0,0,1,'consolidation.approved',0),
    ('consolidation','packed','Empacado','#','#6938EF',3,0,0,1,'consolidation.packed',1),
    ('consolidation','labeled','Etiquetada','=','#6938EF',4,0,0,0,NULL,0),
    ('consolidation','shipped','Embarcada','>','#2E90FA',5,0,0,1,'consolidation.shipped',1),
    ('consolidation','at_destination','En almacen destino','@','#2E90FA',6,0,0,1,'consolidation.at_destination',1),
    ('consolidation','ready_for_pickup','Lista para retiro','!','#12B76A',7,0,0,1,'consolidation.ready_for_pickup',1),
    ('consolidation','delivered','Entregada','*','#12B76A',8,0,1,1,'consolidation.delivered',1),
    ('consolidation','cancelled','Cancelada','x','#667085',9,0,1,0,NULL,1),
    ('master_guide','open','Borrador','~','#667085',1,1,0,0,NULL,1),
    ('master_guide','loading','Cargando','+','#F79009',2,0,0,0,NULL,0),
    ('master_guide','departed','Saliendo a aerolinea','>','#2E90FA',3,0,0,1,'master_guide.closed',1),
    ('master_guide','in_transit','En transito','~','#2E90FA',4,0,0,1,'master_guide.in_transit',0),
    ('master_guide','arrived','En almacen destino','@','#12B76A',5,0,0,0,NULL,1),
    ('master_guide','cleared','Liberada en aduana','v','#12B76A',6,0,1,0,NULL,0),
    ('invoice','draft','Borrador','~','#667085',1,1,0,0,NULL,1),
    ('invoice','issued','Enviada','>','#2E90FA',2,0,0,1,'invoice.issued',1),
    ('invoice','partial','Pago parcial','%','#F79009',3,0,0,0,NULL,1),
    ('invoice','paid','Pagada','*','#12B76A',4,0,1,1,'payment.confirmed',1),
    ('invoice','void','Cancelada','x','#667085',5,0,1,0,NULL,1)
) s(ent, code, name, icon, color, ord, ini, fin, notif, evt, sys);
GO

INSERT INTO notification_settings (tenant_id, event_code, channel, is_enabled)
SELECT t.id, e.evt, c.ch, CASE WHEN c.ch = 'whatsapp' THEN 0 ELSE 1 END
FROM tenants t
CROSS APPLY (VALUES ('customer.welcome'),('package.received'),('package.invoice_required'),('consolidation.shipped'),
                    ('consolidation.ready_for_pickup'),('master_guide.closed'),('invoice.issued'),('payment.confirmed'),
                    ('storage.warning')) e(evt)
CROSS APPLY (VALUES ('email'),('whatsapp'),('push'),('inapp')) c(ch);
GO
