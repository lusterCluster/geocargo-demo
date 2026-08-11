/* ============================================================
   GEROCARGO SUITE - Tarifas v2, ciudades y ajustes de facturacion
   Requiere 01, 03 y 04
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   A. SERVICIOS Y TARIFAS (reemplaza la tabla rates)
   ------------------------------------------------------------ */

CREATE TABLE service_types (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    mode                VARCHAR(10)         NOT NULL,
    door_to_door        BIT                 NOT NULL CONSTRAINT DF_sv_dtd DEFAULT 1,
    transit_days_min    TINYINT             NULL,
    transit_days_max    TINYINT             NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_sv_act DEFAULT 1,
    CONSTRAINT PK_service_types PRIMARY KEY (id),
    CONSTRAINT UQ_service_types UNIQUE (tenant_id, code),
    CONSTRAINT FK_sv_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_sv_mode CHECK (mode IN ('air','sea','ground'))
);
GO

CREATE TABLE rate_cards (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    price_list_id       INT                 NULL,
    code                VARCHAR(40)         NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    description         NVARCHAR(400)       NULL,
    service_type_id     INT                 NOT NULL,
    origin_country      CHAR(2)             NOT NULL,
    origin_warehouse_id INT                 NULL,
    destination_country CHAR(2)             NOT NULL,
    city_id             INT                 NULL,
    calc_method         VARCHAR(20)         NOT NULL,
    billing_unit        VARCHAR(4)          NOT NULL CONSTRAINT DF_rc_unit DEFAULT 'lb',
    base_rate           DECIMAL(10,4)       NOT NULL CONSTRAINT DF_rc_base DEFAULT 0,
    min_charge          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rc_min DEFAULT 0,
    min_billable_qty    DECIMAL(10,3)       NOT NULL CONSTRAINT DF_rc_minq DEFAULT 0,
    volumetric_divisor  INT                 NOT NULL CONSTRAINT DF_rc_vd DEFAULT 166,
    apply_volumetric    BIT                 NOT NULL CONSTRAINT DF_rc_av DEFAULT 1,
    rounding_step       DECIMAL(6,3)        NOT NULL CONSTRAINT DF_rc_round DEFAULT 0.001,
    rounding_mode       VARCHAR(10)         NOT NULL CONSTRAINT DF_rc_rm DEFAULT 'up',
    currency            CHAR(3)             NOT NULL CONSTRAINT DF_rc_cur DEFAULT 'USD',
    priority            SMALLINT            NOT NULL CONSTRAINT DF_rc_pri DEFAULT 100,
    valid_from          DATE                NULL,
    valid_to            DATE                NULL,
    is_public           BIT                 NOT NULL CONSTRAINT DF_rc_pub DEFAULT 1,
    is_active           BIT                 NOT NULL CONSTRAINT DF_rc_act DEFAULT 1,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_rc_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_rate_cards PRIMARY KEY (id),
    CONSTRAINT UQ_rate_cards UNIQUE (tenant_id, code),
    CONSTRAINT FK_rc_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_rc_pricelist FOREIGN KEY (price_list_id) REFERENCES price_lists(id),
    CONSTRAINT FK_rc_service FOREIGN KEY (service_type_id) REFERENCES service_types(id),
    CONSTRAINT FK_rc_city FOREIGN KEY (city_id) REFERENCES cities(id),
    CONSTRAINT FK_rc_wh FOREIGN KEY (origin_warehouse_id) REFERENCES warehouses(id),
    CONSTRAINT CK_rc_calc CHECK (calc_method IN ('per_unit','bracket','flat','per_cft','table_weight_zone')),
    CONSTRAINT CK_rc_unit CHECK (billing_unit IN ('lb','kg','cft','pza')),
    CONSTRAINT CK_rc_round CHECK (rounding_mode IN ('up','down','nearest'))
);
GO
CREATE INDEX IX_rc_lookup ON rate_cards(tenant_id, service_type_id, destination_country, city_id, is_active, priority);
GO

CREATE TABLE rate_brackets (
    id                  INT IDENTITY(1,1)   NOT NULL,
    rate_card_id        INT                 NOT NULL,
    qty_from            DECIMAL(10,3)       NOT NULL,
    qty_to              DECIMAL(10,3)       NOT NULL,
    unit_price          DECIMAL(10,4)       NOT NULL CONSTRAINT DF_rb_up DEFAULT 0,
    flat_price          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rb_fp DEFAULT 0,
    CONSTRAINT PK_rate_brackets PRIMARY KEY (id),
    CONSTRAINT FK_rb_card FOREIGN KEY (rate_card_id) REFERENCES rate_cards(id) ON DELETE CASCADE,
    CONSTRAINT CK_rb_range CHECK (qty_to > qty_from)
);
GO
CREATE INDEX IX_rb_card ON rate_brackets(rate_card_id, qty_from, qty_to);
GO

CREATE TABLE rate_card_charges (
    id                  INT IDENTITY(1,1)   NOT NULL,
    rate_card_id        INT                 NOT NULL,
    concept_code        VARCHAR(40)         NOT NULL,
    description         NVARCHAR(200)       NOT NULL,
    calc_type           VARCHAR(20)         NOT NULL,
    value               DECIMAL(10,4)       NOT NULL,
    min_amount          DECIMAL(10,2)       NOT NULL CONSTRAINT DF_rcc_min DEFAULT 0,
    max_amount          DECIMAL(10,2)       NULL,
    is_optional         BIT                 NOT NULL CONSTRAINT DF_rcc_opt DEFAULT 0,
    is_taxable          BIT                 NOT NULL CONSTRAINT DF_rcc_tax DEFAULT 0,
    sort_order          SMALLINT            NOT NULL CONSTRAINT DF_rcc_sort DEFAULT 0,
    CONSTRAINT PK_rate_card_charges PRIMARY KEY (id),
    CONSTRAINT FK_rcc_card FOREIGN KEY (rate_card_id) REFERENCES rate_cards(id) ON DELETE CASCADE,
    CONSTRAINT CK_rcc_calc CHECK (calc_type IN ('percent_freight','percent_declared','per_unit','per_piece','flat'))
);
GO

CREATE TABLE rate_card_restrictions (
    rate_card_id        INT                 NOT NULL,
    max_weight_unit     DECIMAL(10,3)       NULL,
    max_pieces          SMALLINT            NULL,
    max_declared_value  DECIMAL(12,2)       NULL,
    max_length_in       DECIMAL(10,2)       NULL,
    max_girth_in        DECIMAL(10,2)       NULL,
    requires_invoice    BIT                 NOT NULL CONSTRAINT DF_rcr_inv DEFAULT 0,
    requires_document   BIT                 NOT NULL CONSTRAINT DF_rcr_doc DEFAULT 0,
    excluded_categories NVARCHAR(400)       NULL,
    customer_group      VARCHAR(40)         NULL,
    CONSTRAINT PK_rate_card_restrictions PRIMARY KEY (rate_card_id),
    CONSTRAINT FK_rcr_card FOREIGN KEY (rate_card_id) REFERENCES rate_cards(id) ON DELETE CASCADE
);
GO

CREATE TABLE rate_card_customers (
    rate_card_id        INT                 NOT NULL,
    customer_id         UNIQUEIDENTIFIER    NOT NULL,
    CONSTRAINT PK_rate_card_customers PRIMARY KEY (rate_card_id, customer_id),
    CONSTRAINT FK_rcu_card FOREIGN KEY (rate_card_id) REFERENCES rate_cards(id) ON DELETE CASCADE,
    CONSTRAINT FK_rcu_customer FOREIGN KEY (customer_id) REFERENCES customers(id)
);
GO

/* ------------------------------------------------------------
   B. CIUDADES CON TARIFA AEREA Y MARITIMA
   ------------------------------------------------------------ */

ALTER TABLE cities ADD
    rate_air_per_lb     DECIMAL(10,4)   NOT NULL CONSTRAINT DF_city_air DEFAULT 0,
    rate_sea_per_cft    DECIMAL(10,4)   NOT NULL CONSTRAINT DF_city_sea DEFAULT 0,
    min_charge_air      DECIMAL(10,2)   NOT NULL CONSTRAINT DF_city_mair DEFAULT 0,
    min_charge_sea      DECIMAL(10,2)   NOT NULL CONSTRAINT DF_city_msea DEFAULT 0,
    customs_fee         DECIMAL(10,2)   NOT NULL CONSTRAINT DF_city_cust DEFAULT 0,
    is_pickup_point     BIT             NOT NULL CONSTRAINT DF_city_pp DEFAULT 0;
GO

/* ------------------------------------------------------------
   C. AJUSTES A FACTURACION Y COBROS
   ------------------------------------------------------------ */

ALTER TABLE invoices ADD
    consignee_id        UNIQUEIDENTIFIER NULL,
    master_guide_id     UNIQUEIDENTIFIER NULL,
    rate_card_id        INT             NULL,
    min_rate_applied    BIT             NOT NULL CONSTRAINT DF_inv_mra DEFAULT 0,
    min_rate_amount     DECIMAL(12,2)   NOT NULL CONSTRAINT DF_inv_mrv DEFAULT 0,
    billable_qty        DECIMAL(10,3)   NOT NULL CONSTRAINT DF_inv_bq DEFAULT 0,
    billing_unit        VARCHAR(4)      NOT NULL CONSTRAINT DF_inv_bu DEFAULT 'lb',
    sent_at             DATETIME2(0)    NULL,
    voided_at           DATETIME2(0)    NULL,
    void_reason         NVARCHAR(300)   NULL,
    pdf_key             VARCHAR(400)    NULL;
GO
ALTER TABLE invoices ADD CONSTRAINT FK_inv_consignee FOREIGN KEY (consignee_id) REFERENCES consignees(id);
ALTER TABLE invoices ADD CONSTRAINT FK_inv_mg FOREIGN KEY (master_guide_id) REFERENCES master_guides(id);
ALTER TABLE invoices ADD CONSTRAINT FK_inv_ratecard FOREIGN KEY (rate_card_id) REFERENCES rate_cards(id);
GO

ALTER TABLE payments ADD
    comment             NVARCHAR(400)   NULL,
    reported_by_scope   VARCHAR(20)     NOT NULL CONSTRAINT DF_pay_rbs DEFAULT 'customer',
    deleted_at          DATETIME2(0)    NULL;
GO

ALTER TABLE tenant_branding ADD
    logo_bg_color       CHAR(7)         NULL,
    sidebar_color       CHAR(7)         NOT NULL CONSTRAINT DF_tb_side DEFAULT '#1A1717',
    header_color        CHAR(7)         NOT NULL CONSTRAINT DF_tb_head DEFAULT '#0C0F0F',
    pwa_icon_192        VARCHAR(400)    NULL,
    pwa_icon_512        VARCHAR(400)    NULL,
    pwa_app_name        NVARCHAR(60)    NULL,
    pwa_short_name      NVARCHAR(20)    NULL;
GO

ALTER TABLE document_sequences ADD
    reset_period        VARCHAR(10)     NOT NULL CONSTRAINT DF_ds_reset DEFAULT 'yearly',
    is_editable         BIT             NOT NULL CONSTRAINT DF_ds_edit DEFAULT 1;
GO

ALTER TABLE tenants ADD
    contact_phone       VARCHAR(30)     NULL,
    contact_email       VARCHAR(190)    NULL,
    contact_address     NVARCHAR(300)   NULL,
    default_billing_unit VARCHAR(4)     NOT NULL CONSTRAINT DF_ten_bu DEFAULT 'lb',
    tax_rate            DECIMAL(6,4)    NOT NULL CONSTRAINT DF_ten_tax DEFAULT 0,
    invoice_due_days    SMALLINT        NOT NULL CONSTRAINT DF_ten_due DEFAULT 7;
GO

/* ------------------------------------------------------------
   D. MIGRACION DESDE rates HACIA rate_cards
   ------------------------------------------------------------ */

INSERT INTO service_types (tenant_id, code, name, mode, transit_days_min, transit_days_max)
SELECT t.id, s.code, s.name, s.mode, s.dmin, s.dmax
FROM tenants t
CROSS APPLY (VALUES
    ('AIR_STD','Aereo estandar','air',3,6),
    ('AIR_EXP','Aereo express','air',1,3),
    ('SEA_STD','Maritimo consolidado','sea',20,35)
) s(code, name, mode, dmin, dmax);
GO

INSERT INTO rate_cards (tenant_id, price_list_id, code, name, service_type_id, origin_country, destination_country, calc_method, billing_unit, min_charge, volumetric_divisor)
SELECT DISTINCT r.tenant_id, r.price_list_id,
       'MIG-' + UPPER(r.mode) + '-' + r.destination_country,
       'Tarifa migrada ' + r.mode + ' ' + r.destination_country,
       st.id, r.origin_country, r.destination_country,
       'bracket',
       CASE WHEN r.mode = 'sea' THEN 'cft' ELSE 'lb' END,
       r.min_charge, r.volumetric_divisor
FROM rates r
JOIN service_types st ON st.tenant_id = r.tenant_id
                     AND st.mode = r.mode
                     AND st.code IN ('AIR_STD','SEA_STD')
WHERE r.is_active = 1;
GO

INSERT INTO rate_brackets (rate_card_id, qty_from, qty_to, unit_price, flat_price)
SELECT rc.id, r.weight_from, r.weight_to, r.price_per_lb, r.flat_price
FROM rates r
JOIN service_types st ON st.tenant_id = r.tenant_id AND st.mode = r.mode AND st.code IN ('AIR_STD','SEA_STD')
JOIN rate_cards rc ON rc.tenant_id = r.tenant_id
                  AND rc.service_type_id = st.id
                  AND rc.destination_country = r.destination_country
WHERE r.is_active = 1;
GO

INSERT INTO rate_card_charges (rate_card_id, concept_code, description, calc_type, value, is_optional)
SELECT rc.id, s.code, s.name, s.calc_type, s.value, s.is_optional
FROM rate_cards rc
JOIN surcharges s ON s.tenant_id = rc.tenant_id AND s.is_active = 1;
GO

UPDATE c SET
    rate_air_per_lb = CASE WHEN c.name = 'Tegucigalpa' THEN 4.25 WHEN c.name = 'San Pedro Sula' THEN 4.25 ELSE 4.95 END,
    rate_sea_per_cft = CASE WHEN c.name IN ('Tegucigalpa','San Pedro Sula') THEN 21.00 ELSE 26.00 END,
    min_charge_air = 6.00,
    min_charge_sea = 45.00,
    is_pickup_point = 1
FROM cities c;
GO

/* ------------------------------------------------------------
   E. VISTAS DE APOYO
   ------------------------------------------------------------ */

CREATE OR ALTER VIEW vw_invoice_summary AS
SELECT  i.tenant_id,
        i.id                AS invoice_id,
        i.number,
        i.status,
        c.locker_code,
        c.first_name + ' ' + ISNULL(c.last_name, '') AS customer_name,
        cg.full_name        AS consignee_name,
        con.number          AS consolidation_number,
        mg.number           AS master_guide_number,
        i.issue_date,
        i.total_amount,
        i.paid_amount,
        i.total_amount - i.paid_amount AS pending_amount,
        i.min_rate_applied,
        i.billable_qty,
        i.billing_unit
FROM invoices i
JOIN customers c ON c.id = i.customer_id
LEFT JOIN consignees cg ON cg.id = i.consignee_id
LEFT JOIN consolidations con ON con.id = i.consolidation_id
LEFT JOIN master_guides mg ON mg.id = i.master_guide_id;
GO

CREATE OR ALTER VIEW vw_agency_dashboard AS
SELECT  t.id AS tenant_id,
        (SELECT COUNT(*) FROM customers cu WHERE cu.tenant_id = t.id AND cu.is_active = 1) AS total_customers,
        (SELECT COUNT(*) FROM packages p WHERE p.tenant_id = t.id AND p.status = 'in_warehouse') AS packages_in_warehouse,
        (SELECT COUNT(*) FROM consolidations c WHERE c.tenant_id = t.id AND c.created_at >= DATEADD(DAY, -30, SYSUTCDATETIME())) AS consolidations_30d,
        (SELECT ISNULL(SUM(i.total_amount - i.paid_amount), 0) FROM invoices i WHERE i.tenant_id = t.id AND i.status IN ('issued','partial','overdue')) AS receivable,
        (SELECT ISNULL(SUM(p.amount), 0) FROM payments p WHERE p.tenant_id = t.id AND p.status = 'confirmed' AND p.confirmed_at >= DATEADD(DAY, -30, SYSUTCDATETIME())) AS collected_30d,
        (SELECT COUNT(*) FROM support_tickets s WHERE s.tenant_id = t.id AND s.status <> 'closed') AS open_tickets,
        (SELECT COUNT(*) FROM package_requests pr WHERE pr.tenant_id = t.id AND pr.status = 'pending') AS pending_requests
FROM tenants t;
GO

CREATE OR ALTER VIEW vw_subscription_usage AS
SELECT  s.tenant_id,
        t.name              AS agency_name,
        p.name              AS plan_name,
        s.status,
        s.price,
        s.current_period_end,
        DATEDIFF(DAY, CAST(SYSUTCDATETIME() AS DATE), s.current_period_end) AS days_remaining,
        p.max_users,
        (SELECT COUNT(*) FROM users u WHERE u.tenant_id = s.tenant_id AND u.scope = 'agency' AND u.status = 'active') AS users_used,
        p.max_customers,
        (SELECT COUNT(*) FROM customers c WHERE c.tenant_id = s.tenant_id AND c.is_active = 1) AS customers_used,
        p.max_packages_month,
        ISNULL((SELECT uc.value FROM usage_counters uc
                WHERE uc.tenant_id = s.tenant_id AND uc.metric = 'packages'
                  AND uc.period = FORMAT(SYSUTCDATETIME(), 'yyyy-MM')), 0) AS packages_month
FROM subscriptions s
JOIN tenants t ON t.id = s.tenant_id
JOIN plans p ON p.id = s.plan_id
WHERE s.status IN ('trial','active','past_due','grace');
GO

INSERT INTO subscriptions (tenant_id, plan_id, billing_cycle, price, started_at, current_period_end, status)
SELECT t.id, p.id, 'monthly', p.price_month, CAST(SYSUTCDATETIME() AS DATE), DATEADD(MONTH, 1, CAST(SYSUTCDATETIME() AS DATE)), 'trial'
FROM tenants t CROSS JOIN plans p WHERE p.code = 'growth';
GO
