USE gerocargo;
GO

/* Unidad de cobro y moneda de facturacion por lista de precios */
ALTER TABLE price_lists ADD
    billing_unit        VARCHAR(3)      NOT NULL CONSTRAINT DF_pl_unit DEFAULT 'lb',
    billing_currency    CHAR(3)         NOT NULL CONSTRAINT DF_pl_cur DEFAULT 'USD',
    rounding_step       DECIMAL(6,3)    NOT NULL CONSTRAINT DF_pl_round DEFAULT 0.001,
    CONSTRAINT CK_pl_unit CHECK (billing_unit IN ('lb','kg'));
GO

/* Cargos por defecto que se precargan en cada factura y son editables antes de emitir */
CREATE TABLE default_charges (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    concept_code        VARCHAR(40)         NOT NULL,
    description         NVARCHAR(200)       NOT NULL,
    calc_type           VARCHAR(20)         NOT NULL,
    value               DECIMAL(10,4)       NOT NULL,
    mode                VARCHAR(10)         NULL,
    is_editable         BIT                 NOT NULL CONSTRAINT DF_dc_edit DEFAULT 1,
    sort_order          SMALLINT            NOT NULL CONSTRAINT DF_dc_sort DEFAULT 0,
    is_active           BIT                 NOT NULL CONSTRAINT DF_dc_act DEFAULT 1,
    CONSTRAINT PK_default_charges PRIMARY KEY (id),
    CONSTRAINT UQ_default_charges UNIQUE (tenant_id, concept_code),
    CONSTRAINT FK_dc_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT CK_dc_calc CHECK (calc_type IN ('percent_freight','percent_declared','per_unit','per_piece','flat'))
);
GO

/* Suscripciones Web Push para la PWA del cliente */
CREATE TABLE push_subscriptions (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    user_id             UNIQUEIDENTIFIER    NOT NULL,
    endpoint            VARCHAR(600)        NOT NULL,
    p256dh              VARCHAR(200)        NOT NULL,
    auth                VARCHAR(120)        NOT NULL,
    device_label        NVARCHAR(120)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ps_ca DEFAULT SYSUTCDATETIME(),
    last_used_at        DATETIME2(0)        NULL,
    revoked_at          DATETIME2(0)        NULL,
    CONSTRAINT PK_push_subscriptions PRIMARY KEY (id),
    CONSTRAINT UQ_push_endpoint UNIQUE (endpoint),
    CONSTRAINT FK_ps_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id),
    CONSTRAINT FK_ps_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
GO

/* Landing editable por agencia */
CREATE TABLE landing_pages (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    headline            NVARCHAR(200)       NOT NULL,
    subheadline         NVARCHAR(400)       NULL,
    hero_image_key      VARCHAR(400)        NULL,
    about_html          NVARCHAR(MAX)       NULL,
    features_json       NVARCHAR(MAX)       NULL,
    rates_public        BIT                 NOT NULL CONSTRAINT DF_lp_rates DEFAULT 1,
    whatsapp_cta        VARCHAR(30)         NULL,
    social_json         NVARCHAR(MAX)       NULL,
    seo_title           NVARCHAR(160)       NULL,
    seo_description     NVARCHAR(300)       NULL,
    published           BIT                 NOT NULL CONSTRAINT DF_lp_pub DEFAULT 0,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_lp_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_landing_pages PRIMARY KEY (tenant_id),
    CONSTRAINT FK_lp_tenant FOREIGN KEY (tenant_id) REFERENCES tenants(id)
);
GO

/* Costeo real de la guia master para calcular margen */
ALTER TABLE master_guides ADD
    cost_per_lb         DECIMAL(10,4)   NOT NULL CONSTRAINT DF_mg_cpl DEFAULT 0,
    customs_cost        DECIMAL(12,2)   NOT NULL CONSTRAINT DF_mg_cc DEFAULT 0,
    handling_cost       DECIMAL(12,2)   NOT NULL CONSTRAINT DF_mg_hc DEFAULT 0,
    invoiced_amount     DECIMAL(12,2)   NOT NULL CONSTRAINT DF_mg_ia DEFAULT 0,
    closed_at           DATETIME2(0)    NULL;
GO

/* Datos extraidos por OCR de la factura comercial */
ALTER TABLE package_media ADD
    ocr_status          VARCHAR(20)     NOT NULL CONSTRAINT DF_pm_ocr DEFAULT 'pending',
    ocr_json            NVARCHAR(MAX)   NULL,
    ocr_confidence      DECIMAL(5,4)    NULL;
GO

CREATE OR ALTER VIEW vw_master_guide_margin AS
SELECT  mg.tenant_id,
        mg.id                                   AS master_guide_id,
        mg.number,
        mg.mode,
        mg.destination_label,
        mg.total_weight_lb,
        mg.freight_cost + mg.other_cost + mg.customs_cost + mg.handling_cost AS total_cost,
        mg.invoiced_amount,
        mg.invoiced_amount - (mg.freight_cost + mg.other_cost + mg.customs_cost + mg.handling_cost) AS margin,
        CASE WHEN mg.invoiced_amount > 0
             THEN (mg.invoiced_amount - (mg.freight_cost + mg.other_cost + mg.customs_cost + mg.handling_cost)) / mg.invoiced_amount
             ELSE 0 END                         AS margin_ratio,
        (SELECT COUNT(*) FROM consolidations c WHERE c.master_guide_id = mg.id) AS consolidations_count
FROM master_guides mg;
GO

INSERT INTO default_charges (tenant_id, concept_code, description, calc_type, value, sort_order)
SELECT t.id, d.code, d.descr, d.calc, d.val, d.ord
FROM tenants t
CROSS APPLY (VALUES
    ('HANDLING', 'Manejo en bodega', 'flat', 1.50, 1),
    ('INSURANCE', 'Seguro de mercancia', 'percent_declared', 0.03, 2),
    ('REPACK', 'Reempaque', 'flat', 4.00, 3),
    ('CUSTOMS', 'Gestion aduanal', 'flat', 8.00, 4),
    ('DELIVERY', 'Entrega a domicilio', 'flat', 3.50, 5)
) d(code, descr, calc, val, ord);
GO

INSERT INTO notification_templates (tenant_id, event_code, channel, locale, subject, body) VALUES
(NULL, 'package.received', 'push', 'es', 'Paquete recibido en bodega', 'Recibimos tu paquete {tracking_number} ({weight_lb} lb). Recibo {receipt_number}.'),
(NULL, 'master_guide.closed', 'push', 'es', 'Envio en camino', 'Tu guia master {number} salio rumbo a {destination}.'),
(NULL, 'invoice.issued', 'push', 'es', 'Factura generada', 'Factura {number} por {total}. Puedes pagarla desde tu casillero.'),
(NULL, 'invoice.issued', 'whatsapp', 'es', NULL, '{agency_name}: tu factura {number} por {total} ya esta disponible. Paga y sube tu comprobante en {portal_url}');
GO
