/* ============================================================
   GEROCARGO SUITE - Esquema SQL Server 2019+
   Multi-agencia (multi-tenant) en base única con tenant_id
   ============================================================ */

IF DB_ID('gerocargo') IS NULL
    CREATE DATABASE gerocargo;
GO
USE gerocargo;
GO
ALTER DATABASE gerocargo SET READ_COMMITTED_SNAPSHOT ON;
GO

/* ------------------------------------------------------------
   1. AGENCIAS / TENANTS
   ------------------------------------------------------------ */

CREATE TABLE tenants (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_tenants_id DEFAULT NEWSEQUENTIALID(),
    code                VARCHAR(10)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    legal_name          NVARCHAR(160)       NULL,
    tax_id              VARCHAR(40)         NULL,
    locker_prefix       VARCHAR(6)          NOT NULL,
    locker_padding      TINYINT             NOT NULL CONSTRAINT DF_tenants_pad DEFAULT 3,
    locker_next         INT                 NOT NULL CONSTRAINT DF_tenants_next DEFAULT 1,
    country_code        CHAR(2)             NOT NULL,
    base_currency       CHAR(3)             NOT NULL CONSTRAINT DF_tenants_cur DEFAULT 'USD',
    local_currency      CHAR(3)             NULL,
    timezone            VARCHAR(60)         NOT NULL CONSTRAINT DF_tenants_tz DEFAULT 'America/Tegucigalpa',
    default_locale      VARCHAR(5)          NOT NULL CONSTRAINT DF_tenants_loc DEFAULT 'es',
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_tenants_st DEFAULT 'active',
    plan                VARCHAR(20)         NOT NULL CONSTRAINT DF_tenants_pl DEFAULT 'standard',
    trial_ends_at       DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_tenants_ca DEFAULT SYSUTCDATETIME(),
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_tenants_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_tenants PRIMARY KEY CLUSTERED (id),
    CONSTRAINT UQ_tenants_code UNIQUE (code),
    CONSTRAINT UQ_tenants_prefix UNIQUE (locker_prefix),
    CONSTRAINT CK_tenants_status CHECK (status IN ('active','suspended','trial','cancelled'))
);
GO

CREATE TABLE tenant_domains (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    hostname            VARCHAR(190)        NOT NULL,
    is_primary          BIT                 NOT NULL CONSTRAINT DF_td_primary DEFAULT 0,
    ssl_ready           BIT                 NOT NULL CONSTRAINT DF_td_ssl DEFAULT 0,
    CONSTRAINT PK_tenant_domains PRIMARY KEY (id),
    CONSTRAINT UQ_tenant_domains_host UNIQUE (hostname),
    CONSTRAINT FK_tenant_domains_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE tenant_branding (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    logo_url            VARCHAR(400)        NULL,
    logo_dark_url       VARCHAR(400)        NULL,
    favicon_url         VARCHAR(400)        NULL,
    color_primary       CHAR(7)             NOT NULL CONSTRAINT DF_tb_p DEFAULT '#FF5A1F',
    color_secondary     CHAR(7)             NOT NULL CONSTRAINT DF_tb_s DEFAULT '#101828',
    color_accent        CHAR(7)             NOT NULL CONSTRAINT DF_tb_a DEFAULT '#12B76A',
    email_from_name     NVARCHAR(120)       NULL,
    email_from_address  VARCHAR(190)        NULL,
    whatsapp_number     VARCHAR(30)         NULL,
    support_email       VARCHAR(190)        NULL,
    terms_url           VARCHAR(400)        NULL,
    CONSTRAINT PK_tenant_branding PRIMARY KEY (tenant_id),
    CONSTRAINT FK_tenant_branding_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE tenant_settings (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    setting_key         VARCHAR(80)         NOT NULL,
    setting_value       NVARCHAR(MAX)       NULL,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ts_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_tenant_settings PRIMARY KEY (tenant_id, setting_key),
    CONSTRAINT FK_tenant_settings_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

/* ------------------------------------------------------------
   2. BODEGAS Y DIRECCIONES DE RECEPCION
   Todas las agencias comparten la bodega fisica de Miami;
   el casillero del cliente es lo que discrimina la agencia.
   ------------------------------------------------------------ */

CREATE TABLE warehouses (
    id                  INT IDENTITY(1,1)   NOT NULL,
    code                VARCHAR(20)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    kind                VARCHAR(20)         NOT NULL,
    address_line1       NVARCHAR(160)       NOT NULL,
    address_line2       NVARCHAR(160)       NULL,
    city                NVARCHAR(80)        NOT NULL,
    state               NVARCHAR(80)        NULL,
    postal_code         VARCHAR(20)         NULL,
    country_code        CHAR(2)             NOT NULL,
    phone               VARCHAR(30)         NULL,
    timezone            VARCHAR(60)         NOT NULL CONSTRAINT DF_wh_tz DEFAULT 'America/New_York',
    free_storage_days   SMALLINT            NOT NULL CONSTRAINT DF_wh_fsd DEFAULT 30,
    storage_fee_per_day DECIMAL(10,2)       NOT NULL CONSTRAINT DF_wh_sfd DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_wh_act DEFAULT 1,
    CONSTRAINT PK_warehouses PRIMARY KEY (id),
    CONSTRAINT UQ_warehouses_code UNIQUE (code),
    CONSTRAINT CK_warehouses_kind CHECK (kind IN ('origin','destination','transit'))
);
GO

CREATE TABLE tenant_warehouses (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    warehouse_id        INT                 NOT NULL,
    is_default          BIT                 NOT NULL CONSTRAINT DF_tw_def DEFAULT 0,
    address_suffix_mask NVARCHAR(80)        NOT NULL CONSTRAINT DF_tw_mask DEFAULT '{locker}',
    CONSTRAINT PK_tenant_warehouses PRIMARY KEY (tenant_id, warehouse_id),
    CONSTRAINT FK_tw_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_tw_warehouse FOREIGN KEY (warehouse_id) REFERENCES warehouses(id)
);
GO

/* ------------------------------------------------------------
   3. IDENTIDAD: usuarios internos y usuarios cliente
   ------------------------------------------------------------ */

CREATE TABLE users (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_users_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NULL,
    email               VARCHAR(190)        NOT NULL,
    password_hash       VARCHAR(200)        NULL,
    full_name           NVARCHAR(140)       NOT NULL,
    phone               VARCHAR(30)         NULL,
    scope               VARCHAR(20)         NOT NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_users_st DEFAULT 'active',
    locale              VARCHAR(5)          NOT NULL CONSTRAINT DF_users_loc DEFAULT 'es',
    email_verified_at   DATETIME2(0)        NULL,
    mfa_secret          VARCHAR(120)        NULL,
    last_login_at       DATETIME2(0)        NULL,
    failed_attempts     TINYINT             NOT NULL CONSTRAINT DF_users_fa DEFAULT 0,
    locked_until        DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_users_ca DEFAULT SYSUTCDATETIME(),
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_users_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_users PRIMARY KEY (id),
    CONSTRAINT FK_users_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_users_scope CHECK (scope IN ('platform','agency','customer')),
    CONSTRAINT CK_users_status CHECK (status IN ('active','disabled','pending'))
);
GO
CREATE UNIQUE INDEX UX_users_tenant_email ON users(tenant_id, email) WHERE tenant_id IS NOT NULL;
CREATE UNIQUE INDEX UX_users_platform_email ON users(email) WHERE tenant_id IS NULL;
GO

CREATE TABLE roles (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(80)        NOT NULL,
    is_system           BIT                 NOT NULL CONSTRAINT DF_roles_sys DEFAULT 0,
    CONSTRAINT PK_roles PRIMARY KEY (id),
    CONSTRAINT FK_roles_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE permissions (
    code                VARCHAR(80)         NOT NULL,
    module              VARCHAR(40)         NOT NULL,
    description         NVARCHAR(200)       NULL,
    CONSTRAINT PK_permissions PRIMARY KEY (code)
);
GO

CREATE TABLE role_permissions (
    role_id             INT                 NOT NULL,
    permission_code     VARCHAR(80)         NOT NULL,
    CONSTRAINT PK_role_permissions PRIMARY KEY (role_id, permission_code),
    CONSTRAINT FK_rp_role FOREIGN KEY (role_id) REFERENCES roles(id) ON DELETE CASCADE,
    CONSTRAINT FK_rp_perm FOREIGN KEY (permission_code) REFERENCES permissions(code)
);
GO

CREATE TABLE user_roles (
    user_id             UNIQUEIDENTIFIER    NOT NULL,
    role_id             INT                 NOT NULL,
    CONSTRAINT PK_user_roles PRIMARY KEY (user_id, role_id),
    CONSTRAINT FK_ur_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT FK_ur_role FOREIGN KEY (role_id) REFERENCES roles(id)
);
GO

CREATE TABLE refresh_tokens (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    user_id             UNIQUEIDENTIFIER    NOT NULL,
    token_hash          CHAR(64)            NOT NULL,
    user_agent          NVARCHAR(300)       NULL,
    ip_address          VARCHAR(45)         NULL,
    expires_at          DATETIME2(0)        NOT NULL,
    revoked_at          DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_rt_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_refresh_tokens PRIMARY KEY (id),
    CONSTRAINT UQ_refresh_tokens_hash UNIQUE (token_hash),
    CONSTRAINT FK_rt_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
GO

/* ------------------------------------------------------------
   4. CLIENTES (CASILLEROS) Y DESTINATARIOS
   ------------------------------------------------------------ */

CREATE TABLE customers (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_cust_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    user_id             UNIQUEIDENTIFIER    NULL,
    locker_code         VARCHAR(20)         NOT NULL,
    locker_seq          INT                 NOT NULL,
    customer_type       VARCHAR(20)         NOT NULL CONSTRAINT DF_cust_type DEFAULT 'individual',
    first_name          NVARCHAR(80)        NOT NULL,
    last_name           NVARCHAR(80)        NULL,
    company_name        NVARCHAR(140)       NULL,
    document_type       VARCHAR(20)         NULL,
    document_number     VARCHAR(40)         NULL,
    email               VARCHAR(190)        NOT NULL,
    phone               VARCHAR(30)         NULL,
    whatsapp            VARCHAR(30)         NULL,
    birth_date          DATE                NULL,
    country_code        CHAR(2)             NULL,
    city                NVARCHAR(80)        NULL,
    address             NVARCHAR(300)       NULL,
    price_list_id       INT                 NULL,
    credit_limit        DECIMAL(12,2)       NOT NULL CONSTRAINT DF_cust_cl DEFAULT 0,
    balance             DECIMAL(12,2)       NOT NULL CONSTRAINT DF_cust_bal DEFAULT 0,
    referred_by         UNIQUEIDENTIFIER    NULL,
    notes               NVARCHAR(MAX)       NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_cust_act DEFAULT 1,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cust_ca DEFAULT SYSUTCDATETIME(),
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cust_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_customers PRIMARY KEY (id),
    CONSTRAINT UQ_customers_locker UNIQUE (locker_code),
    CONSTRAINT FK_cust_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_cust_user FOREIGN KEY (user_id) REFERENCES users(id),
    CONSTRAINT FK_cust_ref FOREIGN KEY (referred_by) REFERENCES customers(id),
    CONSTRAINT CK_cust_type CHECK (customer_type IN ('individual','company'))
);
GO
CREATE INDEX IX_customers_tenant ON customers(tenant_id, is_active) INCLUDE (locker_code, first_name, last_name, email);
CREATE INDEX IX_customers_email ON customers(tenant_id, email);
CREATE INDEX IX_customers_doc ON customers(tenant_id, document_number);
GO

CREATE TABLE consignees (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_cons_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    full_name           NVARCHAR(140)       NOT NULL,
    document_number     VARCHAR(40)         NULL,
    phone               VARCHAR(30)         NULL,
    email               VARCHAR(190)        NULL,
    country_code        CHAR(2)             NULL,
    state               NVARCHAR(80)        NULL,
    city_id             INT                 NULL,
    city_name           NVARCHAR(80)        NULL,
    address             NVARCHAR(300)       NULL,
    reference           NVARCHAR(300)       NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_cons_act DEFAULT 1,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_cons_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_consignees PRIMARY KEY (id),
    CONSTRAINT FK_cons_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_cons_customer FOREIGN KEY (customer_id) REFERENCES customers(id)
);
GO
CREATE INDEX IX_consignees_customer ON consignees(tenant_id, customer_id);
GO

/* ------------------------------------------------------------
   5. TARIFAS, CIUDADES Y COTIZADOR
   ------------------------------------------------------------ */

CREATE TABLE cities (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    country_code        CHAR(2)             NOT NULL,
    state               NVARCHAR(80)        NULL,
    name                NVARCHAR(80)        NOT NULL,
    zone_code           VARCHAR(20)         NULL,
    delivery_fee        DECIMAL(10,2)       NOT NULL CONSTRAINT DF_city_df DEFAULT 0,
    transit_days_air    TINYINT             NULL,
    transit_days_sea    TINYINT             NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_city_act DEFAULT 1,
    CONSTRAINT PK_cities PRIMARY KEY (id),
    CONSTRAINT FK_cities_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE price_lists (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    is_default          BIT                 NOT NULL CONSTRAINT DF_pl_def DEFAULT 0,
    valid_from          DATE                NULL,
    valid_to            DATE                NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_pl_act DEFAULT 1,
    CONSTRAINT PK_price_lists PRIMARY KEY (id),
    CONSTRAINT UQ_price_lists UNIQUE (tenant_id, code),
    CONSTRAINT FK_pl_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO
ALTER TABLE customers ADD CONSTRAINT FK_cust_pricelist FOREIGN KEY (price_list_id) REFERENCES price_lists(id);
GO

CREATE TABLE rates (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    price_list_id       INT                 NOT NULL,
    origin_country      CHAR(2)             NOT NULL,
    destination_country CHAR(2)             NOT NULL,
    city_id             INT                 NULL,
    mode                VARCHAR(10)         NOT NULL,
    weight_from         DECIMAL(10,3)       NOT NULL,
    weight_to           DECIMAL(10,3)       NOT NULL,
    price_per_lb        DECIMAL(10,4)       NOT NULL CONSTRAINT DF_rates_ppl DEFAULT 0,
    flat_price          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rates_fp DEFAULT 0,
    min_charge          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rates_min DEFAULT 0,
    volumetric_divisor  INT                 NOT NULL CONSTRAINT DF_rates_vd DEFAULT 166,
    is_active           BIT                 NOT NULL CONSTRAINT DF_rates_act DEFAULT 1,
    CONSTRAINT PK_rates PRIMARY KEY (id),
    CONSTRAINT FK_rates_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_rates_pl FOREIGN KEY (price_list_id) REFERENCES price_lists(id),
    CONSTRAINT FK_rates_city FOREIGN KEY (city_id) REFERENCES cities(id),
    CONSTRAINT CK_rates_mode CHECK (mode IN ('air','sea','ground')),
    CONSTRAINT CK_rates_weight CHECK (weight_to > weight_from)
);
GO
CREATE INDEX IX_rates_lookup ON rates(tenant_id, price_list_id, mode, destination_country, weight_from, weight_to) WHERE is_active = 1;
GO

CREATE TABLE surcharges (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    calc_type           VARCHAR(20)         NOT NULL,
    value               DECIMAL(10,4)       NOT NULL,
    applies_to          VARCHAR(20)         NOT NULL CONSTRAINT DF_sur_at DEFAULT 'all',
    mode                VARCHAR(10)         NULL,
    min_amount          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_sur_min DEFAULT 0,
    is_taxable          BIT                 NOT NULL CONSTRAINT DF_sur_tax DEFAULT 0,
    is_optional         BIT                 NOT NULL CONSTRAINT DF_sur_opt DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_sur_act DEFAULT 1,
    CONSTRAINT PK_surcharges PRIMARY KEY (id),
    CONSTRAINT UQ_surcharges UNIQUE (tenant_id, code),
    CONSTRAINT FK_sur_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_sur_calc CHECK (calc_type IN ('percent_freight','percent_declared','per_lb','flat','per_piece'))
);
GO

CREATE TABLE exchange_rates (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    currency            CHAR(3)             NOT NULL,
    rate                DECIMAL(18,6)       NOT NULL,
    effective_from      DATETIME2(0)        NOT NULL CONSTRAINT DF_fx_ef DEFAULT SYSUTCDATETIME(),
    created_by          UNIQUEIDENTIFIER    NULL,
    CONSTRAINT PK_exchange_rates PRIMARY KEY (id),
    CONSTRAINT FK_fx_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO
CREATE INDEX IX_fx_lookup ON exchange_rates(tenant_id, currency, effective_from DESC);
GO

CREATE TABLE quotes (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_q_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    number              VARCHAR(30)         NOT NULL,
    origin_country      CHAR(2)             NOT NULL,
    destination_country CHAR(2)             NOT NULL,
    city_id             INT                 NULL,
    mode                VARCHAR(10)         NOT NULL,
    weight_lb           DECIMAL(10,3)       NOT NULL,
    volumetric_lb       DECIMAL(10,3)       NULL,
    chargeable_lb       DECIMAL(10,3)       NOT NULL,
    declared_value      DECIMAL(12,2)       NOT NULL CONSTRAINT DF_q_dv DEFAULT 0,
    freight_amount      DECIMAL(12,2)       NOT NULL,
    surcharge_amount    DECIMAL(12,2)       NOT NULL CONSTRAINT DF_q_sa DEFAULT 0,
    tax_amount          DECIMAL(12,2)       NOT NULL CONSTRAINT DF_q_ta DEFAULT 0,
    total_amount        DECIMAL(12,2)       NOT NULL,
    breakdown_json      NVARCHAR(MAX)       NULL,
    valid_until         DATETIME2(0)        NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_q_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_quotes PRIMARY KEY (id),
    CONSTRAINT UQ_quotes_number UNIQUE (tenant_id, number),
    CONSTRAINT FK_q_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_q_customer FOREIGN KEY (customer_id) REFERENCES customers(id)
);
GO

/* ------------------------------------------------------------
   6. PRE-ALERTAS Y PAQUETES (WMS)
   ------------------------------------------------------------ */

CREATE TABLE carriers (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    code                VARCHAR(30)         NOT NULL,
    name                NVARCHAR(80)        NOT NULL,
    kind                VARCHAR(20)         NOT NULL CONSTRAINT DF_car_kind DEFAULT 'courier',
    tracking_url_mask   VARCHAR(400)        NULL,
    contact_name        NVARCHAR(120)       NULL,
    contact_phone       VARCHAR(30)         NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_car_act DEFAULT 1,
    CONSTRAINT PK_carriers PRIMARY KEY (id),
    CONSTRAINT FK_car_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_car_kind CHECK (kind IN ('courier','airline','shipping_line','trucking'))
);
GO

CREATE TABLE pre_alerts (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_pa_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    tracking_number     VARCHAR(80)         NOT NULL,
    carrier_id          INT                 NULL,
    store_name          NVARCHAR(120)       NULL,
    description         NVARCHAR(300)       NULL,
    declared_value      DECIMAL(12,2)       NOT NULL CONSTRAINT DF_pa_dv DEFAULT 0,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_pa_cur DEFAULT 'USD',
    pieces              SMALLINT            NOT NULL CONSTRAINT DF_pa_pcs DEFAULT 1,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_pa_st DEFAULT 'waiting',
    matched_package_id  UNIQUEIDENTIFIER    NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_pa_ca DEFAULT SYSUTCDATETIME(),
    received_at         DATETIME2(0)        NULL,
    CONSTRAINT PK_pre_alerts PRIMARY KEY (id),
    CONSTRAINT FK_pa_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_pa_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_pa_carrier FOREIGN KEY (carrier_id) REFERENCES carriers(id),
    CONSTRAINT CK_pa_status CHECK (status IN ('waiting','received','expired','cancelled'))
);
GO
CREATE INDEX IX_pa_tracking ON pre_alerts(tracking_number) WHERE status = 'waiting';
CREATE INDEX IX_pa_customer ON pre_alerts(tenant_id, customer_id, status);
GO

CREATE TABLE packages (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_pkg_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    receipt_number      VARCHAR(30)         NOT NULL,
    warehouse_id        INT                 NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    pre_alert_id        UNIQUEIDENTIFIER    NULL,
    parent_package_id   UNIQUEIDENTIFIER    NULL,
    tracking_number     VARCHAR(80)         NOT NULL,
    carrier_id          INT                 NULL,
    description         NVARCHAR(300)       NULL,
    pieces              SMALLINT            NOT NULL CONSTRAINT DF_pkg_pcs DEFAULT 1,
    weight_lb           DECIMAL(10,3)       NOT NULL CONSTRAINT DF_pkg_w DEFAULT 0,
    length_in           DECIMAL(10,2)       NULL,
    width_in            DECIMAL(10,2)       NULL,
    height_in           DECIMAL(10,2)       NULL,
    volumetric_lb       DECIMAL(10,3)       NULL,
    chargeable_lb       DECIMAL(10,3)       NULL,
    declared_value      DECIMAL(12,2)       NOT NULL CONSTRAINT DF_pkg_dv DEFAULT 0,
    has_invoice         BIT                 NOT NULL CONSTRAINT DF_pkg_hi DEFAULT 0,
    is_dangerous        BIT                 NOT NULL CONSTRAINT DF_pkg_dg DEFAULT 0,
    requires_review     BIT                 NOT NULL CONSTRAINT DF_pkg_rr DEFAULT 0,
    location_bin        VARCHAR(30)         NULL,
    status              VARCHAR(30)         NOT NULL CONSTRAINT DF_pkg_st DEFAULT 'in_warehouse',
    hold_reason         NVARCHAR(200)       NULL,
    received_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_pkg_ra DEFAULT SYSUTCDATETIME(),
    received_by         UNIQUEIDENTIFIER    NULL,
    free_days_until     DATE                NULL,
    consolidation_id    UNIQUEIDENTIFIER    NULL,
    cancelled_at        DATETIME2(0)        NULL,
    cancel_reason       NVARCHAR(300)       NULL,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_pkg_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_packages PRIMARY KEY (id),
    CONSTRAINT UQ_packages_receipt UNIQUE (tenant_id, receipt_number),
    CONSTRAINT FK_pkg_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_pkg_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_pkg_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_pkg_prealert FOREIGN KEY (pre_alert_id) REFERENCES pre_alerts(id),
    CONSTRAINT FK_pkg_parent FOREIGN KEY (parent_package_id) REFERENCES packages(id),
    CONSTRAINT FK_pkg_carrier FOREIGN KEY (carrier_id) REFERENCES carriers(id),
    CONSTRAINT CK_pkg_status CHECK (status IN ('unassigned','in_warehouse','on_hold','packed','in_consolidation','shipped','in_transit','at_destination','ready_for_pickup','delivered','returned','cancelled'))
);
GO
CREATE INDEX IX_pkg_tenant_status ON packages(tenant_id, status) INCLUDE (customer_id, receipt_number, weight_lb, received_at);
CREATE INDEX IX_pkg_customer ON packages(tenant_id, customer_id, status);
CREATE INDEX IX_pkg_tracking ON packages(tracking_number);
CREATE INDEX IX_pkg_consolidation ON packages(consolidation_id) WHERE consolidation_id IS NOT NULL;
GO

CREATE TABLE package_media (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    package_id          UNIQUEIDENTIFIER    NOT NULL,
    media_type          VARCHAR(20)         NOT NULL,
    storage_key         VARCHAR(400)        NOT NULL,
    file_name           NVARCHAR(200)       NULL,
    mime_type           VARCHAR(80)         NULL,
    size_bytes          BIGINT              NULL,
    uploaded_by         UNIQUEIDENTIFIER    NULL,
    uploaded_by_scope   VARCHAR(20)         NOT NULL CONSTRAINT DF_pm_scope DEFAULT 'agency',
    is_visible_customer BIT                 NOT NULL CONSTRAINT DF_pm_vis DEFAULT 1,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_pm_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_package_media PRIMARY KEY (id),
    CONSTRAINT FK_pm_package FOREIGN KEY (package_id) REFERENCES packages(id),
    CONSTRAINT CK_pm_type CHECK (media_type IN ('photo','invoice','document','label','damage_report'))
);
GO
CREATE INDEX IX_pm_package ON package_media(package_id, media_type);
GO

CREATE TABLE package_requests (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_pr_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    package_id          UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    request_type        VARCHAR(20)         NOT NULL,
    payload_json        NVARCHAR(MAX)       NULL,
    quoted_fee          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_pr_fee DEFAULT 0,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_pr_st DEFAULT 'pending',
    resolution_note     NVARCHAR(400)       NULL,
    requested_at        DATETIME2(0)        NOT NULL CONSTRAINT DF_pr_ra DEFAULT SYSUTCDATETIME(),
    resolved_at         DATETIME2(0)        NULL,
    resolved_by         UNIQUEIDENTIFIER    NULL,
    CONSTRAINT PK_package_requests PRIMARY KEY (id),
    CONSTRAINT FK_pr_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_pr_package FOREIGN KEY (package_id) REFERENCES packages(id),
    CONSTRAINT FK_pr_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT CK_pr_type CHECK (request_type IN ('repack','split','return','discard','hold','photos','consolidate','express_release')),
    CONSTRAINT CK_pr_status CHECK (status IN ('pending','approved','in_process','completed','rejected','cancelled'))
);
GO
CREATE INDEX IX_pr_pending ON package_requests(tenant_id, status, requested_at);
GO

/* ------------------------------------------------------------
   7. CONSOLIDACIONES, GUIAS MASTER Y ENVIOS
   ------------------------------------------------------------ */

CREATE TABLE consolidations (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_con_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    consignee_id        UNIQUEIDENTIFIER    NULL,
    warehouse_id        INT                 NOT NULL,
    mode                VARCHAR(10)         NOT NULL,
    city_id             INT                 NULL,
    pieces              SMALLINT            NOT NULL CONSTRAINT DF_con_pcs DEFAULT 0,
    weight_lb           DECIMAL(10,3)       NOT NULL CONSTRAINT DF_con_w DEFAULT 0,
    volumetric_lb       DECIMAL(10,3)       NULL,
    chargeable_lb       DECIMAL(10,3)       NULL,
    declared_value      DECIMAL(12,2)       NOT NULL CONSTRAINT DF_con_dv DEFAULT 0,
    master_guide_id     UNIQUEIDENTIFIER    NULL,
    status              VARCHAR(30)         NOT NULL CONSTRAINT DF_con_st DEFAULT 'requested',
    origin              VARCHAR(20)         NOT NULL CONSTRAINT DF_con_or DEFAULT 'customer',
    label_printed_at    DATETIME2(0)        NULL,
    packed_at           DATETIME2(0)        NULL,
    shipped_at          DATETIME2(0)        NULL,
    received_dest_at    DATETIME2(0)        NULL,
    delivered_at        DATETIME2(0)        NULL,
    cancelled_at        DATETIME2(0)        NULL,
    created_by          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_con_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_consolidations PRIMARY KEY (id),
    CONSTRAINT UQ_consolidations_number UNIQUE (tenant_id, number),
    CONSTRAINT FK_con_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_con_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_con_consignee FOREIGN KEY (consignee_id) REFERENCES consignees(id),
    CONSTRAINT FK_con_wh FOREIGN KEY (warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT FK_con_city FOREIGN KEY (city_id) REFERENCES cities(id),
    CONSTRAINT CK_con_status CHECK (status IN ('requested','approved','packed','labeled','shipped','in_transit','at_destination','ready_for_pickup','out_for_delivery','delivered','cancelled')),
    CONSTRAINT CK_con_mode CHECK (mode IN ('air','sea','ground'))
);
GO
ALTER TABLE packages ADD CONSTRAINT FK_pkg_consolidation FOREIGN KEY (consolidation_id) REFERENCES consolidations(id);
GO
CREATE INDEX IX_con_tenant_status ON consolidations(tenant_id, status, created_at DESC);
GO

CREATE TABLE master_guides (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_mg_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    awb_number          VARCHAR(40)         NULL,
    mode                VARCHAR(10)         NOT NULL,
    carrier_id          INT                 NULL,
    origin_warehouse_id INT                 NOT NULL,
    destination_city_id INT                 NULL,
    destination_label   NVARCHAR(80)        NULL,
    departure_date      DATE                NULL,
    arrival_date        DATE                NULL,
    status              VARCHAR(30)         NOT NULL CONSTRAINT DF_mg_st DEFAULT 'open',
    total_pieces        INT                 NOT NULL CONSTRAINT DF_mg_tp DEFAULT 0,
    total_weight_lb     DECIMAL(12,3)       NOT NULL CONSTRAINT DF_mg_tw DEFAULT 0,
    freight_cost        DECIMAL(12,2)       NOT NULL CONSTRAINT DF_mg_fc DEFAULT 0,
    other_cost          DECIMAL(12,2)       NOT NULL CONSTRAINT DF_mg_oc DEFAULT 0,
    notes               NVARCHAR(400)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_mg_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_master_guides PRIMARY KEY (id),
    CONSTRAINT UQ_master_guides_number UNIQUE (tenant_id, number),
    CONSTRAINT FK_mg_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_mg_carrier FOREIGN KEY (carrier_id) REFERENCES carriers(id),
    CONSTRAINT FK_mg_wh FOREIGN KEY (origin_warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT CK_mg_status CHECK (status IN ('open','closed','departed','in_transit','arrived','cleared','closed_final','cancelled'))
);
GO
ALTER TABLE consolidations ADD CONSTRAINT FK_con_mg FOREIGN KEY (master_guide_id) REFERENCES master_guides(id);
GO

CREATE TABLE shipments (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_sh_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    tracking_code       VARCHAR(40)         NOT NULL,
    consolidation_id    UNIQUEIDENTIFIER    NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    consignee_id        UNIQUEIDENTIFIER    NULL,
    city_id             INT                 NULL,
    service_type        VARCHAR(30)         NOT NULL CONSTRAINT DF_sh_srv DEFAULT 'door_to_door',
    weight_lb           DECIMAL(10,3)       NOT NULL,
    total_amount        DECIMAL(12,2)       NOT NULL CONSTRAINT DF_sh_ta DEFAULT 0,
    payment_status      VARCHAR(20)         NOT NULL CONSTRAINT DF_sh_ps DEFAULT 'pending',
    status              VARCHAR(30)         NOT NULL CONSTRAINT DF_sh_st DEFAULT 'created',
    driver_id           UNIQUEIDENTIFIER    NULL,
    pod_signature_key   VARCHAR(400)        NULL,
    pod_photo_key       VARCHAR(400)        NULL,
    delivered_at        DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_sh_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_shipments PRIMARY KEY (id),
    CONSTRAINT UQ_shipments_tracking UNIQUE (tenant_id, tracking_code),
    CONSTRAINT FK_sh_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_sh_con FOREIGN KEY (consolidation_id) REFERENCES consolidations(id),
    CONSTRAINT FK_sh_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_sh_consignee FOREIGN KEY (consignee_id) REFERENCES consignees(id),
    CONSTRAINT CK_sh_status CHECK (status IN ('created','assigned','out_for_delivery','delivered','failed','returned','cancelled'))
);
GO

CREATE TABLE pickup_orders (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_po_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    pickup_date         DATE                NULL,
    origin_address      NVARCHAR(300)       NULL,
    origin_city         NVARCHAR(80)        NULL,
    destination_city_id INT                 NULL,
    pieces              SMALLINT            NOT NULL CONSTRAINT DF_po_pcs DEFAULT 0,
    payment_mode        VARCHAR(20)         NOT NULL CONSTRAINT DF_po_pm DEFAULT 'prepaid',
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_po_st DEFAULT 'requested',
    driver_id           UNIQUEIDENTIFIER    NULL,
    notes               NVARCHAR(400)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_po_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_pickup_orders PRIMARY KEY (id),
    CONSTRAINT UQ_pickup_orders_number UNIQUE (tenant_id, number),
    CONSTRAINT FK_po_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_po_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT CK_po_status CHECK (status IN ('requested','scheduled','assigned','collected','cancelled'))
);
GO

/* ------------------------------------------------------------
   8. TRAZABILIDAD UNIFICADA
   ------------------------------------------------------------ */

CREATE TABLE tracking_events (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    entity_type         VARCHAR(20)         NOT NULL,
    entity_id           UNIQUEIDENTIFIER    NOT NULL,
    status_code         VARCHAR(40)         NOT NULL,
    title               NVARCHAR(160)       NOT NULL,
    description         NVARCHAR(400)       NULL,
    location            NVARCHAR(120)       NULL,
    occurred_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_te_oa DEFAULT SYSUTCDATETIME(),
    is_public           BIT                 NOT NULL CONSTRAINT DF_te_pub DEFAULT 1,
    created_by          UNIQUEIDENTIFIER    NULL,
    CONSTRAINT PK_tracking_events PRIMARY KEY (id),
    CONSTRAINT CK_te_entity CHECK (entity_type IN ('package','consolidation','shipment','master_guide','pickup'))
);
GO
CREATE INDEX IX_te_entity ON tracking_events(entity_type, entity_id, occurred_at DESC);
GO

/* ------------------------------------------------------------
   9. FACTURACION Y PAGOS
   ------------------------------------------------------------ */

CREATE TABLE invoices (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_inv_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    consolidation_id    UNIQUEIDENTIFIER    NULL,
    shipment_id         UNIQUEIDENTIFIER    NULL,
    issue_date          DATE                NOT NULL CONSTRAINT DF_inv_id2 DEFAULT CAST(SYSUTCDATETIME() AS DATE),
    due_date            DATE                NULL,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_inv_cur DEFAULT 'USD',
    exchange_rate       DECIMAL(18,6)       NOT NULL CONSTRAINT DF_inv_fx DEFAULT 1,
    subtotal            DECIMAL(12,2)       NOT NULL CONSTRAINT DF_inv_sub DEFAULT 0,
    discount_amount     DECIMAL(12,2)       NOT NULL CONSTRAINT DF_inv_disc DEFAULT 0,
    tax_amount          DECIMAL(12,2)       NOT NULL CONSTRAINT DF_inv_tax DEFAULT 0,
    total_amount        DECIMAL(12,2)       NOT NULL CONSTRAINT DF_inv_tot DEFAULT 0,
    paid_amount         DECIMAL(12,2)       NOT NULL CONSTRAINT DF_inv_paid DEFAULT 0,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_inv_st DEFAULT 'draft',
    notes               NVARCHAR(400)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_inv_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_invoices PRIMARY KEY (id),
    CONSTRAINT UQ_invoices_number UNIQUE (tenant_id, number),
    CONSTRAINT FK_inv_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_inv_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_inv_con FOREIGN KEY (consolidation_id) REFERENCES consolidations(id),
    CONSTRAINT FK_inv_sh FOREIGN KEY (shipment_id) REFERENCES shipments(id),
    CONSTRAINT CK_inv_status CHECK (status IN ('draft','issued','partial','paid','void','overdue'))
);
GO
CREATE INDEX IX_inv_customer ON invoices(tenant_id, customer_id, status);
GO

CREATE TABLE invoice_lines (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    invoice_id          UNIQUEIDENTIFIER    NOT NULL,
    concept_code        VARCHAR(40)         NOT NULL,
    description         NVARCHAR(300)       NOT NULL,
    quantity            DECIMAL(12,3)       NOT NULL CONSTRAINT DF_il_q DEFAULT 1,
    unit_price          DECIMAL(12,4)       NOT NULL,
    discount            DECIMAL(12,2)       NOT NULL CONSTRAINT DF_il_d DEFAULT 0,
    tax_rate            DECIMAL(6,4)        NOT NULL CONSTRAINT DF_il_tr DEFAULT 0,
    line_total          DECIMAL(12,2)       NOT NULL,
    CONSTRAINT PK_invoice_lines PRIMARY KEY (id),
    CONSTRAINT FK_il_invoice FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE CASCADE
);
GO

CREATE TABLE payment_methods (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    kind                VARCHAR(20)         NOT NULL,
    instructions        NVARCHAR(600)       NULL,
    account_info        NVARCHAR(400)       NULL,
    requires_proof      BIT                 NOT NULL CONSTRAINT DF_pmm_rp DEFAULT 1,
    is_active           BIT                 NOT NULL CONSTRAINT DF_pmm_act DEFAULT 1,
    CONSTRAINT PK_payment_methods PRIMARY KEY (id),
    CONSTRAINT UQ_payment_methods UNIQUE (tenant_id, code),
    CONSTRAINT FK_pmm_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_pmm_kind CHECK (kind IN ('cash','transfer','card','gateway','wallet','credit'))
);
GO

CREATE TABLE payments (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_pay_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    invoice_id          UNIQUEIDENTIFIER    NULL,
    payment_method_id   INT                 NULL,
    amount              DECIMAL(12,2)       NOT NULL,
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_pay_cur DEFAULT 'USD',
    exchange_rate       DECIMAL(18,6)       NOT NULL CONSTRAINT DF_pay_fx DEFAULT 1,
    reference           VARCHAR(80)         NULL,
    proof_key           VARCHAR(400)        NULL,
    gateway_ref         VARCHAR(120)        NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_pay_st DEFAULT 'reported',
    reported_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_pay_ra DEFAULT SYSUTCDATETIME(),
    confirmed_at        DATETIME2(0)        NULL,
    confirmed_by        UNIQUEIDENTIFIER    NULL,
    reject_reason       NVARCHAR(300)       NULL,
    CONSTRAINT PK_payments PRIMARY KEY (id),
    CONSTRAINT FK_pay_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_pay_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT FK_pay_invoice FOREIGN KEY (invoice_id) REFERENCES invoices(id),
    CONSTRAINT FK_pay_method FOREIGN KEY (payment_method_id) REFERENCES payment_methods(id),
    CONSTRAINT CK_pay_status CHECK (status IN ('reported','confirmed','rejected','refunded'))
);
GO
CREATE INDEX IX_pay_pending ON payments(tenant_id, status, reported_at);
GO

/* ------------------------------------------------------------
   10. SOPORTE, NOTIFICACIONES, INTEGRACIONES Y AUDITORIA
   ------------------------------------------------------------ */

CREATE TABLE support_tickets (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_tk_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    number              VARCHAR(30)         NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    subject             NVARCHAR(200)       NOT NULL,
    category            VARCHAR(40)         NULL,
    priority            VARCHAR(10)         NOT NULL CONSTRAINT DF_tk_pr DEFAULT 'normal',
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_tk_st DEFAULT 'open',
    assigned_to         UNIQUEIDENTIFIER    NULL,
    related_entity      VARCHAR(20)         NULL,
    related_id          UNIQUEIDENTIFIER    NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_tk_ca DEFAULT SYSUTCDATETIME(),
    closed_at           DATETIME2(0)        NULL,
    CONSTRAINT PK_support_tickets PRIMARY KEY (id),
    CONSTRAINT UQ_support_tickets UNIQUE (tenant_id, number),
    CONSTRAINT FK_tk_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_tk_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT CK_tk_status CHECK (status IN ('open','pending_customer','in_progress','resolved','closed'))
);
GO

CREATE TABLE ticket_messages (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    ticket_id           UNIQUEIDENTIFIER    NOT NULL,
    author_user_id      UNIQUEIDENTIFIER    NULL,
    author_scope        VARCHAR(20)         NOT NULL,
    body                NVARCHAR(MAX)       NOT NULL,
    attachment_key      VARCHAR(400)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_tm_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_ticket_messages PRIMARY KEY (id),
    CONSTRAINT FK_tm_ticket FOREIGN KEY (ticket_id) REFERENCES support_tickets(id) ON DELETE CASCADE
);
GO

CREATE TABLE notification_templates (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    event_code          VARCHAR(60)         NOT NULL,
    channel             VARCHAR(20)         NOT NULL,
    locale              VARCHAR(5)          NOT NULL CONSTRAINT DF_nt_loc DEFAULT 'es',
    subject             NVARCHAR(200)       NULL,
    body                NVARCHAR(MAX)       NOT NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_nt_act DEFAULT 1,
    CONSTRAINT PK_notification_templates PRIMARY KEY (id),
    CONSTRAINT CK_nt_channel CHECK (channel IN ('email','whatsapp','sms','push','inapp'))
);
GO

CREATE TABLE notifications (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    user_id             UNIQUEIDENTIFIER    NULL,
    customer_id         UNIQUEIDENTIFIER    NULL,
    channel             VARCHAR(20)         NOT NULL,
    event_code          VARCHAR(60)         NOT NULL,
    destination         VARCHAR(190)        NULL,
    subject             NVARCHAR(200)       NULL,
    body                NVARCHAR(MAX)       NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_nf_st DEFAULT 'queued',
    provider_ref        VARCHAR(120)        NULL,
    error_message       NVARCHAR(400)       NULL,
    read_at             DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_nf_ca DEFAULT SYSUTCDATETIME(),
    sent_at             DATETIME2(0)        NULL,
    CONSTRAINT PK_notifications PRIMARY KEY (id),
    CONSTRAINT CK_nf_status CHECK (status IN ('queued','sent','failed','read'))
);
GO
CREATE INDEX IX_nf_queue ON notifications(status, created_at) WHERE status = 'queued';
GO

CREATE TABLE api_credentials (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    client_id           VARCHAR(60)         NOT NULL,
    secret_hash         VARCHAR(200)        NOT NULL,
    scopes              VARCHAR(400)        NOT NULL,
    rate_limit_per_min  INT                 NOT NULL CONSTRAINT DF_api_rl DEFAULT 120,
    last_used_at        DATETIME2(0)        NULL,
    revoked_at          DATETIME2(0)        NULL,
    CONSTRAINT PK_api_credentials PRIMARY KEY (id),
    CONSTRAINT UQ_api_credentials UNIQUE (client_id),
    CONSTRAINT FK_api_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE webhook_endpoints (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    url                 VARCHAR(500)        NOT NULL,
    secret              VARCHAR(120)        NOT NULL,
    events              VARCHAR(600)        NOT NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_we_act DEFAULT 1,
    CONSTRAINT PK_webhook_endpoints PRIMARY KEY (id),
    CONSTRAINT FK_we_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE document_sequences (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    doc_type            VARCHAR(20)         NOT NULL,
    prefix              VARCHAR(20)         NOT NULL,
    period              CHAR(4)             NOT NULL,
    next_value          INT                 NOT NULL CONSTRAINT DF_ds_nv DEFAULT 1,
    padding             TINYINT             NOT NULL CONSTRAINT DF_ds_pad DEFAULT 6,
    CONSTRAINT PK_document_sequences PRIMARY KEY (tenant_id, doc_type, period),
    CONSTRAINT FK_ds_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

CREATE TABLE audit_log (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    user_id             UNIQUEIDENTIFIER    NULL,
    action              VARCHAR(60)         NOT NULL,
    entity_type         VARCHAR(40)         NOT NULL,
    entity_id           VARCHAR(60)         NULL,
    old_values          NVARCHAR(MAX)       NULL,
    new_values          NVARCHAR(MAX)       NULL,
    ip_address          VARCHAR(45)         NULL,
    user_agent          NVARCHAR(300)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_al_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_audit_log PRIMARY KEY (id)
);
GO
CREATE INDEX IX_al_entity ON audit_log(entity_type, entity_id, created_at DESC);
GO

/* ------------------------------------------------------------
   11. PROCEDIMIENTOS DE NUMERACION ATOMICA
   ------------------------------------------------------------ */

CREATE OR ALTER PROCEDURE sp_next_locker
    @tenant_id UNIQUEIDENTIFIER,
    @locker_code VARCHAR(20) OUTPUT,
    @locker_seq INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @prefix VARCHAR(6), @pad TINYINT;

    UPDATE t WITH (UPDLOCK, ROWLOCK)
        SET @locker_seq = locker_next,
            @prefix = locker_prefix,
            @pad = locker_padding,
            locker_next = locker_next + 1
    FROM tenants t
    WHERE t.id = @tenant_id;

    IF @locker_seq IS NULL
        THROW 51001, 'Agencia no encontrada', 1;

    SET @locker_code = @prefix + RIGHT(REPLICATE('0', @pad) + CAST(@locker_seq AS VARCHAR(10)), @pad);
END
GO

CREATE OR ALTER PROCEDURE sp_next_document
    @tenant_id UNIQUEIDENTIFIER,
    @doc_type VARCHAR(20),
    @prefix VARCHAR(20),
    @number VARCHAR(30) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @period CHAR(4) = CAST(YEAR(SYSUTCDATETIME()) AS CHAR(4));
    DECLARE @next INT, @pad TINYINT;

    MERGE document_sequences WITH (HOLDLOCK) AS tgt
    USING (SELECT @tenant_id AS tenant_id, @doc_type AS doc_type, @period AS period) AS src
        ON tgt.tenant_id = src.tenant_id AND tgt.doc_type = src.doc_type AND tgt.period = src.period
    WHEN MATCHED THEN UPDATE SET next_value = tgt.next_value + 1
    WHEN NOT MATCHED THEN INSERT (tenant_id, doc_type, prefix, period, next_value) VALUES (@tenant_id, @doc_type, @prefix, @period, 2);

    SELECT @next = CASE WHEN next_value = 2 THEN 1 ELSE next_value - 1 END, @pad = padding
    FROM document_sequences
    WHERE tenant_id = @tenant_id AND doc_type = @doc_type AND period = @period;

    SET @number = @prefix + '-' + @period + '-' + RIGHT(REPLICATE('0', @pad) + CAST(@next AS VARCHAR(10)), @pad);
END
GO

/* ------------------------------------------------------------
   12. VISTAS OPERATIVAS
   ------------------------------------------------------------ */

CREATE OR ALTER VIEW vw_warehouse_inventory AS
SELECT  p.tenant_id,
        p.id                AS package_id,
        p.receipt_number,
        p.tracking_number,
        p.status,
        c.locker_code,
        c.first_name + ' ' + ISNULL(c.last_name, '') AS customer_name,
        p.weight_lb,
        p.chargeable_lb,
        p.pieces,
        p.received_at,
        DATEDIFF(DAY, p.received_at, SYSUTCDATETIME()) AS days_in_warehouse,
        CASE WHEN p.free_days_until IS NOT NULL AND CAST(SYSUTCDATETIME() AS DATE) > p.free_days_until
             THEN 1 ELSE 0 END AS storage_exceeded
FROM packages p
LEFT JOIN customers c ON c.id = p.customer_id
WHERE p.status IN ('unassigned','in_warehouse','on_hold','packed');
GO

CREATE OR ALTER VIEW vw_customer_account AS
SELECT  cu.tenant_id,
        cu.id AS customer_id,
        cu.locker_code,
        COUNT(DISTINCT CASE WHEN p.status IN ('in_warehouse','on_hold','packed') THEN p.id END) AS packages_in_warehouse,
        ISNULL(SUM(CASE WHEN i.status IN ('issued','partial','overdue') THEN i.total_amount - i.paid_amount END), 0) AS balance_due
FROM customers cu
LEFT JOIN packages p ON p.customer_id = cu.id
LEFT JOIN invoices i ON i.customer_id = cu.id
GROUP BY cu.tenant_id, cu.id, cu.locker_code;
GO
