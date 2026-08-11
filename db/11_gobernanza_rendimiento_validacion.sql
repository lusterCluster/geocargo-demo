/* ============================================================
   GEROCARGO SUITE - Gobernanza, rendimiento y validacion
   Requiere 01 a 10
   ============================================================ */

USE gerocargo;
GO

/* ============================================================
   PARTE 1 - SOLO LA PLATAFORMA CREA AGENCIAS

   Ninguna vista, pantalla ni endpoint de agencia puede dar de
   alta un courier. El alta exige doble aprobacion y se ejecuta
   por un procedimiento que la cuenta de aplicacion no puede
   invocar sin el token de provisionamiento.
   ============================================================ */

CREATE SCHEMA gov;
GO

CREATE TABLE gov.provisioning_requests (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_gpr_id DEFAULT NEWSEQUENTIALID(),
    request_number      VARCHAR(30)         NOT NULL,
    agency_code         VARCHAR(10)         NOT NULL,
    agency_name         NVARCHAR(120)       NOT NULL,
    legal_name          NVARCHAR(160)       NULL,
    tax_id              VARCHAR(40)         NULL,
    locker_prefix       VARCHAR(6)          NOT NULL,
    country_code        CHAR(2)             NOT NULL,
    plan_code           VARCHAR(40)         NOT NULL,
    warehouse_id        INT                 NOT NULL,
    contact_name        NVARCHAR(140)       NOT NULL,
    contact_email       VARCHAR(190)        NOT NULL,
    contact_phone       VARCHAR(30)         NULL,
    contract_signed     BIT                 NOT NULL CONSTRAINT DF_gpr_cs DEFAULT 0,
    contract_key        VARCHAR(400)        NULL,
    kyc_verified        BIT                 NOT NULL CONSTRAINT DF_gpr_kyc DEFAULT 0,
    kyc_notes           NVARCHAR(600)       NULL,
    requested_by        UNIQUEIDENTIFIER    NOT NULL,
    requested_at        DATETIME2(0)        NOT NULL CONSTRAINT DF_gpr_ra DEFAULT SYSUTCDATETIME(),
    approved_by         UNIQUEIDENTIFIER    NULL,
    approved_at         DATETIME2(0)        NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_gpr_st DEFAULT 'draft',
    provisioned_tenant  UNIQUEIDENTIFIER    NULL,
    rejection_reason    NVARCHAR(400)       NULL,
    CONSTRAINT PK_gov_provisioning_requests PRIMARY KEY (id),
    CONSTRAINT UQ_gov_provisioning_number UNIQUE (request_number),
    CONSTRAINT UQ_gov_provisioning_prefix UNIQUE (locker_prefix),
    CONSTRAINT CK_gpr_status CHECK (status IN ('draft','pending_approval','approved','provisioned','rejected')),
    CONSTRAINT CK_gpr_prefix CHECK (locker_prefix NOT LIKE '%[^A-Z]%' AND LEN(locker_prefix) BETWEEN 2 AND 6),
    /* Nadie aprueba su propia solicitud */
    CONSTRAINT CK_gpr_segregation CHECK (approved_by IS NULL OR approved_by <> requested_by)
);
GO

CREATE TABLE gov.provisioning_log (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    request_id          UNIQUEIDENTIFIER    NULL,
    action              VARCHAR(40)         NOT NULL,
    actor_id            UNIQUEIDENTIFIER    NULL,
    actor_login         NVARCHAR(128)       NOT NULL,
    host_name           NVARCHAR(128)       NULL,
    detail              NVARCHAR(600)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_gpl_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_gov_provisioning_log PRIMARY KEY (id)
);
GO

/* La cuenta de la aplicacion no puede tocar la tabla de agencias. */
DENY INSERT, UPDATE, DELETE ON dbo.tenants TO app_gerocargo;
DENY INSERT, UPDATE, DELETE ON dbo.tenant_warehouses TO app_gerocargo;
DENY INSERT, UPDATE, DELETE ON dbo.plans TO app_gerocargo;
DENY SELECT, INSERT, UPDATE, DELETE ON SCHEMA::gov TO app_gerocargo;
GO

/* Barrera final: aunque alguien obtenga permisos, el disparador
   bloquea cualquier alta que no venga del procedimiento oficial. */
CREATE OR ALTER TRIGGER dbo.trg_tenants_provisioning_guard
ON dbo.tenants
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF CAST(ISNULL(SESSION_CONTEXT(N'provisioning'), N'0') AS NVARCHAR(4)) <> N'1'
    BEGIN
        INSERT INTO gov.provisioning_log (action, actor_login, host_name, detail)
        VALUES ('blocked_direct_write', SUSER_SNAME(), HOST_NAME(),
                'Intento de crear o modificar una agencia fuera del procedimiento oficial');

        THROW 51030, 'Las agencias solo se crean con gov.sp_provision_agency. Operacion registrada.', 1;
    END
END
GO

CREATE OR ALTER PROCEDURE gov.sp_request_agency
    @agency_code VARCHAR(10),
    @agency_name NVARCHAR(120),
    @legal_name NVARCHAR(160),
    @tax_id VARCHAR(40),
    @locker_prefix VARCHAR(6),
    @country_code CHAR(2),
    @plan_code VARCHAR(40),
    @warehouse_id INT,
    @contact_name NVARCHAR(140),
    @contact_email VARCHAR(190),
    @requested_by UNIQUEIDENTIFIER,
    @request_id UNIQUEIDENTIFIER OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF EXISTS (SELECT 1 FROM dbo.tenants WHERE locker_prefix = UPPER(@locker_prefix))
        THROW 51031, 'Ese prefijo de casillero ya esta en uso por otra agencia', 1;

    IF EXISTS (SELECT 1 FROM dbo.tenants WHERE code = UPPER(@agency_code))
        THROW 51032, 'Ese codigo de agencia ya existe', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.plans WHERE code = @plan_code AND is_active = 1)
        THROW 51033, 'El plan indicado no existe o no esta activo', 1;

    DECLARE @number VARCHAR(30) =
        'AG-' + CAST(YEAR(SYSUTCDATETIME()) AS CHAR(4)) + '-' +
        RIGHT('0000' + CAST((SELECT COUNT(*) + 1 FROM gov.provisioning_requests) AS VARCHAR(5)), 4);

    SET @request_id = NEWID();

    INSERT INTO gov.provisioning_requests
        (id, request_number, agency_code, agency_name, legal_name, tax_id, locker_prefix,
         country_code, plan_code, warehouse_id, contact_name, contact_email, requested_by, status)
    VALUES
        (@request_id, @number, UPPER(@agency_code), @agency_name, @legal_name, @tax_id, UPPER(@locker_prefix),
         @country_code, @plan_code, @warehouse_id, @contact_name, @contact_email, @requested_by, 'pending_approval');

    INSERT INTO gov.provisioning_log (request_id, action, actor_id, actor_login, host_name, detail)
    VALUES (@request_id, 'requested', @requested_by, SUSER_SNAME(), HOST_NAME(),
            CONCAT('Solicitud ', @number, ' para ', @agency_name));
END
GO

CREATE OR ALTER PROCEDURE gov.sp_provision_agency
    @request_id UNIQUEIDENTIFIER,
    @approved_by UNIQUEIDENTIFIER,
    @tenant_id UNIQUEIDENTIFIER OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @req TABLE (
        agency_code VARCHAR(10), agency_name NVARCHAR(120), legal_name NVARCHAR(160),
        tax_id VARCHAR(40), locker_prefix VARCHAR(6), country_code CHAR(2),
        plan_code VARCHAR(40), warehouse_id INT, requested_by UNIQUEIDENTIFIER,
        contract_signed BIT, kyc_verified BIT, status VARCHAR(20)
    );

    INSERT INTO @req
    SELECT agency_code, agency_name, legal_name, tax_id, locker_prefix, country_code,
           plan_code, warehouse_id, requested_by, contract_signed, kyc_verified, status
    FROM gov.provisioning_requests WHERE id = @request_id;

    IF NOT EXISTS (SELECT 1 FROM @req) THROW 51034, 'Solicitud no encontrada', 1;
    IF EXISTS (SELECT 1 FROM @req WHERE status <> 'pending_approval') THROW 51035, 'La solicitud no esta pendiente de aprobacion', 1;
    IF EXISTS (SELECT 1 FROM @req WHERE requested_by = @approved_by) THROW 51036, 'Quien solicita no puede aprobar. Se requiere una segunda persona.', 1;
    IF EXISTS (SELECT 1 FROM @req WHERE contract_signed = 0) THROW 51037, 'Falta el contrato firmado', 1;
    IF EXISTS (SELECT 1 FROM @req WHERE kyc_verified = 0) THROW 51038, 'Falta la verificacion de identidad de la agencia', 1;

    SET @tenant_id = NEWID();

    BEGIN TRAN;
    EXEC sp_set_session_context @key = N'provisioning', @value = N'1';

    INSERT INTO dbo.tenants (id, code, name, legal_name, tax_id, locker_prefix, country_code, status, plan)
    SELECT @tenant_id, agency_code, agency_name, legal_name, tax_id, locker_prefix, country_code, 'trial', plan_code
    FROM @req;

    INSERT INTO dbo.tenant_branding (tenant_id) VALUES (@tenant_id);
    INSERT INTO dbo.tenant_warehouses (tenant_id, warehouse_id, is_default)
    SELECT @tenant_id, warehouse_id, 1 FROM @req;

    INSERT INTO dbo.price_lists (tenant_id, code, name, is_default)
    VALUES (@tenant_id, 'GENERAL', 'Tarifa general', 1);

    INSERT INTO dbo.roles (tenant_id, code, name, is_system)
    VALUES (@tenant_id, 'agency_admin', 'Administrador de agencia', 1),
           (@tenant_id, 'warehouse_operator', 'Operador de bodega', 1),
           (@tenant_id, 'billing', 'Facturacion', 1);

    INSERT INTO dbo.role_permissions (role_id, permission_code)
    SELECT r.id, p.code FROM dbo.roles r CROSS JOIN dbo.permissions p
    WHERE r.tenant_id = @tenant_id AND r.code = 'agency_admin' AND p.module <> 'platform';

    INSERT INTO dbo.chatbot_settings (tenant_id) VALUES (@tenant_id);
    INSERT INTO dbo.referral_programs (tenant_id) VALUES (@tenant_id);

    INSERT INTO dbo.status_definitions (tenant_id, entity_type, code, name, color, sort_order, is_initial, is_final, notifies_customer, is_system)
    SELECT @tenant_id, entity_type, code, name, color, sort_order, is_initial, is_final, notifies_customer, is_system
    FROM dbo.status_definitions
    WHERE tenant_id = (SELECT TOP 1 id FROM dbo.tenants WHERE code = 'GERO') AND is_system = 1;

    INSERT INTO dbo.subscriptions (tenant_id, plan_id, billing_cycle, price, started_at, current_period_end, status)
    SELECT @tenant_id, p.id, 'monthly', p.price_month, CAST(SYSUTCDATETIME() AS DATE),
           DATEADD(DAY, p.trial_days, CAST(SYSUTCDATETIME() AS DATE)), 'trial'
    FROM dbo.plans p JOIN @req r ON r.plan_code = p.code;

    UPDATE gov.provisioning_requests
        SET status = 'provisioned', approved_by = @approved_by,
            approved_at = SYSUTCDATETIME(), provisioned_tenant = @tenant_id
    WHERE id = @request_id;

    INSERT INTO gov.provisioning_log (request_id, action, actor_id, actor_login, host_name, detail)
    VALUES (@request_id, 'provisioned', @approved_by, SUSER_SNAME(), HOST_NAME(),
            CONCAT('Agencia creada: ', @tenant_id));

    EXEC sp_set_session_context @key = N'provisioning', @value = NULL;
    COMMIT;
END
GO

CREATE OR ALTER PROCEDURE gov.sp_suspend_agency
    @tenant_id UNIQUEIDENTIFIER,
    @reason NVARCHAR(400),
    @actor_id UNIQUEIDENTIFIER
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRAN;
    EXEC sp_set_session_context @key = N'provisioning', @value = N'1';

    UPDATE dbo.tenants SET status = 'suspended', updated_at = SYSUTCDATETIME() WHERE id = @tenant_id;
    UPDATE dbo.subscriptions SET status = 'suspended' WHERE tenant_id = @tenant_id AND status IN ('active','past_due','grace');

    INSERT INTO gov.provisioning_log (action, actor_id, actor_login, host_name, detail)
    VALUES ('suspended', @actor_id, SUSER_SNAME(), HOST_NAME(), CONCAT(@tenant_id, ': ', @reason));

    EXEC sp_set_session_context @key = N'provisioning', @value = NULL;
    COMMIT;
END
GO

/* ============================================================
   PARTE 2 - RENDIMIENTO PARA 6000 CLIENTES Y VARIAS FRANQUICIAS
   ============================================================ */

/* Particionado por mes: las consultas del dia no tocan el historico. */
CREATE PARTITION FUNCTION pf_month (DATETIME2(0))
AS RANGE RIGHT FOR VALUES (
    '2026-01-01','2026-02-01','2026-03-01','2026-04-01','2026-05-01','2026-06-01',
    '2026-07-01','2026-08-01','2026-09-01','2026-10-01','2026-11-01','2026-12-01',
    '2027-01-01','2027-02-01','2027-03-01','2027-04-01','2027-05-01','2027-06-01'
);
GO

CREATE PARTITION SCHEME ps_month AS PARTITION pf_month ALL TO ([PRIMARY]);
GO

/* Indices que sostienen las cinco consultas mas caras del sistema. */
CREATE NONCLUSTERED INDEX IX_pkg_hot
    ON dbo.packages (tenant_id, status, received_at DESC)
    INCLUDE (customer_id, receipt_number, tracking_number, weight_lb, has_invoice, location_id)
    WHERE status IN ('unassigned','in_warehouse','on_hold','packed');
GO

CREATE NONCLUSTERED INDEX IX_pkg_customer_hot
    ON dbo.packages (customer_id, status)
    INCLUDE (receipt_number, tracking_number, weight_lb, received_at, free_days_until);
GO

CREATE NONCLUSTERED INDEX IX_cust_search
    ON dbo.customers (tenant_id, is_active)
    INCLUDE (locker_code, first_name, last_name, email, phone, document_number, balance);
GO

CREATE NONCLUSTERED INDEX IX_inv_collection
    ON dbo.invoices (tenant_id, status, due_date)
    INCLUDE (customer_id, number, total_amount, paid_amount);
GO

CREATE NONCLUSTERED INDEX IX_con_pipeline
    ON dbo.consolidations (tenant_id, status, created_at DESC)
    INCLUDE (customer_id, number, pieces, weight_lb, master_guide_id, city_id);
GO

/* Reportes historicos sin castigar la operacion. */
CREATE NONCLUSTERED COLUMNSTORE INDEX CSI_tracking_events
    ON dbo.tracking_events (tenant_id, entity_type, status_code, occurred_at);
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX CSI_metric_snapshots
    ON dbo.metric_snapshots (tenant_id, metric_key, period, value);
GO

/* Busqueda de texto para el buscador global y el asistente.
   La imagen de contenedor de SQL Server no siempre trae el motor de texto
   completo: si falta, se omite y el buscador cae a LIKE con los indices
   incluidos, en vez de abortar toda la migracion. */
IF CAST(SERVERPROPERTY('IsFullTextInstalled') AS INT) = 1
BEGIN
    IF NOT EXISTS (SELECT 1 FROM sys.fulltext_catalogs WHERE name = 'ftc_gerocargo')
        EXEC('CREATE FULLTEXT CATALOG ftc_gerocargo AS DEFAULT');

    IF NOT EXISTS (SELECT 1 FROM sys.fulltext_indexes WHERE object_id = OBJECT_ID('dbo.customers'))
        EXEC('CREATE FULLTEXT INDEX ON dbo.customers (first_name, last_name, company_name, email)
              KEY INDEX PK_customers ON ftc_gerocargo WITH CHANGE_TRACKING AUTO');

    IF NOT EXISTS (SELECT 1 FROM sys.fulltext_indexes WHERE object_id = OBJECT_ID('dbo.chatbot_knowledge'))
        EXEC('CREATE FULLTEXT INDEX ON dbo.chatbot_knowledge (title, content)
              KEY INDEX PK_chatbot_knowledge ON ftc_gerocargo WITH CHANGE_TRACKING AUTO');
END
ELSE
    PRINT 'Motor de texto completo no instalado: se omiten los indices de texto.';
GO

/* Vista materializada del escritorio: se calcula una vez, no en cada carga. */
CREATE TABLE dbo.dashboard_cache (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    payload             NVARCHAR(MAX)       NOT NULL,
    computed_at         DATETIME2(0)        NOT NULL CONSTRAINT DF_dc_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_dashboard_cache PRIMARY KEY (tenant_id),
    CONSTRAINT FK_dc_tenant FOREIGN KEY (tenant_id) REFERENCES dbo.tenants(id)
);
GO

CREATE OR ALTER PROCEDURE dbo.sp_refresh_dashboard_cache
AS
BEGIN
    SET NOCOUNT ON;

    MERGE dbo.dashboard_cache AS tgt
    USING (
        SELECT tenant_id,
               (SELECT total_customers, packages_in_warehouse, consolidations_30d,
                       receivable, collected_30d, open_tickets, pending_requests
                FROM dbo.vw_agency_dashboard d2
                WHERE d2.tenant_id = d.tenant_id
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS payload
        FROM dbo.vw_agency_dashboard d
    ) AS src ON tgt.tenant_id = src.tenant_id
    WHEN MATCHED THEN UPDATE SET payload = src.payload, computed_at = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN INSERT (tenant_id, payload) VALUES (src.tenant_id, src.payload);
END
GO

ALTER DATABASE gerocargo SET QUERY_STORE = ON
    (OPERATION_MODE = READ_WRITE,
     DATA_FLUSH_INTERVAL_SECONDS = 900,
     MAX_STORAGE_SIZE_MB = 2048,
     QUERY_CAPTURE_MODE = AUTO,
     STALE_QUERY_THRESHOLD_DAYS = 30);
GO

ALTER DATABASE SCOPED CONFIGURATION SET MAXDOP = 4;
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SNIFFING = ON;
ALTER DATABASE SCOPED CONFIGURATION SET LAST_QUERY_PLAN_STATS = ON;
GO

CREATE OR ALTER VIEW dbo.vw_slow_queries AS
SELECT TOP 25
    qt.query_sql_text,
    rs.avg_duration / 1000.0        AS avg_ms,
    rs.max_duration / 1000.0        AS max_ms,
    rs.count_executions,
    rs.avg_logical_io_reads,
    rs.last_execution_time
FROM sys.query_store_query q
JOIN sys.query_store_query_text qt ON qt.query_text_id = q.query_text_id
JOIN sys.query_store_plan p ON p.query_id = q.query_id
JOIN sys.query_store_runtime_stats rs ON rs.plan_id = p.plan_id
WHERE rs.last_execution_time > DATEADD(DAY, -1, SYSUTCDATETIME())
  AND rs.avg_duration > 200000
ORDER BY rs.avg_duration DESC;
GO

/* ============================================================
   PARTE 3 - VALIDACION INTEGRAL DE LA BASE
   ============================================================ */

CREATE TABLE dbo.validation_findings (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    run_id              UNIQUEIDENTIFIER    NOT NULL,
    check_code          VARCHAR(60)         NOT NULL,
    severity            VARCHAR(10)         NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    affected_rows       INT                 NOT NULL,
    detail              NVARCHAR(600)       NULL,
    sample_id           NVARCHAR(60)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_vf_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_validation_findings PRIMARY KEY (id),
    CONSTRAINT CK_vf_sev CHECK (severity IN ('info','warn','error','critical'))
);
GO
CREATE INDEX IX_vf_run ON dbo.validation_findings(run_id, severity);
GO

CREATE OR ALTER PROCEDURE dbo.sp_validate_database
    @fail_on_error BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @run UNIQUEIDENTIFIER = NEWID();

    /* 1. Integridad referencial declarada pero no confiada */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'untrusted_constraints', 'error', COUNT(*),
           'Restricciones que el motor no verifica tras una carga masiva'
    FROM sys.foreign_keys WHERE is_not_trusted = 1
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'untrusted_checks', 'error', COUNT(*), 'Restricciones CHECK no confiables'
    FROM sys.check_constraints WHERE is_not_trusted = 1
    HAVING COUNT(*) > 0;

    /* 2. Facturas cuyo total no coincide con sus lineas */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'invoice_total_mismatch', 'critical', i.tenant_id, COUNT(*),
           'El total facturado no coincide con la suma de sus conceptos', MIN(i.number)
    FROM dbo.invoices i
    JOIN (SELECT invoice_id, SUM(line_total) AS total FROM dbo.invoice_lines GROUP BY invoice_id) l
         ON l.invoice_id = i.id
    WHERE ABS(i.subtotal - l.total) > 0.02 AND i.status <> 'draft'
    GROUP BY i.tenant_id
    HAVING COUNT(*) > 0;

    /* 3. Pagos que superan el total de la factura */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'overpaid_invoice', 'critical', i.tenant_id, COUNT(*),
           'Factura con pagos confirmados por encima de su total', MIN(i.number)
    FROM dbo.invoices i
    JOIN (SELECT invoice_id, SUM(amount) AS paid FROM dbo.payments
          WHERE status = 'confirmed' AND invoice_id IS NOT NULL GROUP BY invoice_id) p
         ON p.invoice_id = i.id
    WHERE p.paid > i.total_amount + 0.02
    GROUP BY i.tenant_id
    HAVING COUNT(*) > 0;

    /* 4. Saldo del cliente contra sus movimientos de billetera */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'wallet_balance_drift', 'error', c.tenant_id, COUNT(*),
           'El saldo del cliente no coincide con la suma de sus movimientos', MIN(c.locker_code)
    FROM dbo.customers c
    JOIN (SELECT customer_id, SUM(amount) AS total FROM dbo.wallet_transactions GROUP BY customer_id) w
         ON w.customer_id = c.id
    WHERE ABS(c.balance - w.total) > 0.02
    GROUP BY c.tenant_id
    HAVING COUNT(*) > 0;

    /* 5. Paquetes en consolidacion sin consolidacion viva */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'orphan_consolidated_package', 'error', p.tenant_id, COUNT(*),
           'Paquete marcado en consolidacion cuya consolidacion fue cancelada', MIN(p.receipt_number)
    FROM dbo.packages p
    LEFT JOIN dbo.consolidations c ON c.id = p.consolidation_id
    WHERE p.status = 'in_consolidation' AND (c.id IS NULL OR c.status = 'cancelled')
    GROUP BY p.tenant_id
    HAVING COUNT(*) > 0;

    /* 6. Casilleros duplicados o fuera del prefijo de su agencia */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'locker_prefix_mismatch', 'critical', c.tenant_id, COUNT(*),
           'Casillero que no corresponde al prefijo de su agencia', MIN(c.locker_code)
    FROM dbo.customers c
    JOIN dbo.tenants t ON t.id = c.tenant_id
    WHERE c.locker_code NOT LIKE t.locker_prefix + '%'
    GROUP BY c.tenant_id
    HAVING COUNT(*) > 0;

    /* 7. Consolidaciones cuyo peso no cuadra con sus paquetes */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'consolidation_weight_drift', 'warn', c.tenant_id, COUNT(*),
           'Peso de la consolidacion muy distinto a la suma de sus paquetes', MIN(c.number)
    FROM dbo.consolidations c
    JOIN (SELECT consolidation_id, SUM(weight_lb) AS total FROM dbo.packages
          WHERE consolidation_id IS NOT NULL GROUP BY consolidation_id) p
         ON p.consolidation_id = c.id
    WHERE ABS(c.weight_lb - p.total) > 2 AND c.status NOT IN ('cancelled','requested')
    GROUP BY c.tenant_id
    HAVING COUNT(*) > 0;

    /* 8. Comprobantes del SRI pendientes mas alla de lo razonable */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'sri_documents_stuck', 'critical', d.tenant_id, COUNT(*),
           'Comprobantes sin autorizacion del SRI por mas de 24 horas', MIN(d.access_key)
    FROM sri.documents d
    WHERE d.status IN ('created','signed','sent','received')
      AND d.issued_at < DATEADD(HOUR, -24, SYSUTCDATETIME())
    GROUP BY d.tenant_id
    HAVING COUNT(*) > 0;

    /* 9. Secuenciales del SRI con huecos */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail)
    SELECT @run, 'sri_sequence_gap', 'warn', tenant_id, COUNT(*),
           'Huecos en la numeracion de comprobantes, revisar rechazos'
    FROM (
        SELECT d.tenant_id,
               CAST(d.sequential AS INT) - LAG(CAST(d.sequential AS INT))
                   OVER (PARTITION BY d.tenant_id, d.establishment, d.emission_point, d.document_type
                         ORDER BY CAST(d.sequential AS INT)) AS gap
        FROM sri.documents d
    ) g WHERE gap > 1
    GROUP BY tenant_id
    HAVING COUNT(*) > 0;

    /* 10. Agencias sin bodega, sin lista de precios o sin rol administrador */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail)
    SELECT @run, 'tenant_incomplete_setup', 'error', t.id, 1,
           'La agencia no tiene bodega, lista de precios o rol administrador'
    FROM dbo.tenants t
    WHERE t.status <> 'cancelled'
      AND (NOT EXISTS (SELECT 1 FROM dbo.tenant_warehouses w WHERE w.tenant_id = t.id)
        OR NOT EXISTS (SELECT 1 FROM dbo.price_lists pl WHERE pl.tenant_id = t.id AND pl.is_default = 1)
        OR NOT EXISTS (SELECT 1 FROM dbo.roles r WHERE r.tenant_id = t.id AND r.code = 'agency_admin'));

    /* 11. Usuarios de agencia sin rol asignado */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail)
    SELECT @run, 'user_without_role', 'warn', u.tenant_id, COUNT(*),
           'Usuarios internos activos sin ningun rol asignado'
    FROM dbo.users u
    WHERE u.scope = 'agency' AND u.status = 'active'
      AND NOT EXISTS (SELECT 1 FROM dbo.user_roles ur WHERE ur.user_id = u.id)
    GROUP BY u.tenant_id
    HAVING COUNT(*) > 0;

    /* 12. Aislamiento: cualquier registro huerfano de agencia */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'cross_tenant_reference', 'critical', COUNT(*),
           'Paquete cuyo cliente pertenece a otra agencia'
    FROM dbo.packages p
    JOIN dbo.customers c ON c.id = p.customer_id
    WHERE c.tenant_id <> p.tenant_id
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'cross_tenant_invoice', 'critical', COUNT(*),
           'Factura cuyo cliente pertenece a otra agencia'
    FROM dbo.invoices i
    JOIN dbo.customers c ON c.id = i.customer_id
    WHERE c.tenant_id <> i.tenant_id
    HAVING COUNT(*) > 0;

    /* 13. Seguridad: politica de filas apagada o sin verificar */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'rls_disabled', 'critical', 1, 'La politica de seguridad a nivel de fila esta apagada'
    FROM sys.security_policies WHERE name = 'tenant_isolation' AND is_enabled = 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'mfa_missing', 'warn', COUNT(*), 'Usuarios con permisos de facturacion sin segundo factor'
    FROM dbo.users u
    JOIN dbo.user_roles ur ON ur.user_id = u.id
    JOIN dbo.role_permissions rp ON rp.role_id = ur.role_id
    WHERE rp.permission_code IN ('invoices.manage','payments.confirm') AND u.mfa_enabled = 0 AND u.status = 'active'
    HAVING COUNT(*) > 0;

    /* 14. Respaldos: ultimo completo y ultima verificacion */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'backup_overdue', 'critical', 1,
           CONCAT('El ultimo respaldo completo tiene ', DATEDIFF(HOUR, MAX(backup_finish_date), GETDATE()), ' horas')
    FROM msdb.dbo.backupset
    WHERE database_name = 'gerocargo' AND type = 'D'
    HAVING DATEDIFF(HOUR, MAX(backup_finish_date), GETDATE()) > 168 OR MAX(backup_finish_date) IS NULL;

    /* 15. Calidad de datos del cliente para facturar */
    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail)
    SELECT @run, 'customer_missing_tax_id', 'warn', c.tenant_id, COUNT(*),
           'Clientes con facturas sobre 50 dolares sin cedula ni RUC registrado'
    FROM dbo.customers c
    WHERE (c.document_number IS NULL OR LEN(c.document_number) < 10)
      AND EXISTS (SELECT 1 FROM dbo.invoices i WHERE i.customer_id = c.id AND i.total_amount > 50)
    GROUP BY c.tenant_id
    HAVING COUNT(*) > 0;

    DECLARE @critical INT = (SELECT COUNT(*) FROM dbo.validation_findings WHERE run_id = @run AND severity = 'critical');
    DECLARE @errors INT = (SELECT COUNT(*) FROM dbo.validation_findings WHERE run_id = @run AND severity = 'error');

    IF @critical > 0
        INSERT INTO dbo.security_events (event_code, severity, detail)
        VALUES ('validation_critical', 'critical', CONCAT(@critical, ' hallazgos criticos en la validacion de la base'));

    SELECT run_id = @run, check_code, severity, tenant_id, affected_rows, detail, sample_id
    FROM dbo.validation_findings WHERE run_id = @run
    ORDER BY CASE severity WHEN 'critical' THEN 1 WHEN 'error' THEN 2 WHEN 'warn' THEN 3 ELSE 4 END;

    IF @fail_on_error = 1 AND (@critical > 0 OR @errors > 0)
        THROW 51040, 'La validacion encontro hallazgos que impiden continuar', 1;
END
GO

/* ============================================================
   PARTE 4 - VALIDACION DE BODEGA
   ============================================================ */

CREATE OR ALTER PROCEDURE dbo.sp_validate_warehouse
    @warehouse_id INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @run UNIQUEIDENTIFIER = NEWID();

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'package_without_photos', 'warn', p.tenant_id, COUNT(*),
           'Paquetes recibidos sin ninguna foto de evidencia', MIN(p.receipt_number)
    FROM dbo.packages p
    WHERE p.warehouse_id = @warehouse_id AND p.status = 'in_warehouse'
      AND NOT EXISTS (SELECT 1 FROM dbo.package_media m WHERE m.package_id = p.id AND m.media_type = 'photo')
    GROUP BY p.tenant_id
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'package_zero_weight', 'error', p.tenant_id, COUNT(*),
           'Paquetes en bodega sin peso registrado', MIN(p.receipt_number)
    FROM dbo.packages p
    WHERE p.warehouse_id = @warehouse_id AND p.status = 'in_warehouse' AND p.weight_lb <= 0
    GROUP BY p.tenant_id
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'package_without_location', 'warn', p.tenant_id, COUNT(*),
           'Paquetes sin ubicacion asignada en el almacen', MIN(p.receipt_number)
    FROM dbo.packages p
    WHERE p.warehouse_id = @warehouse_id AND p.status = 'in_warehouse'
      AND p.location_id IS NULL AND p.location_bin IS NULL
    GROUP BY p.tenant_id
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail, sample_id)
    SELECT @run, 'orphan_aging', 'error', COUNT(*),
           'Paquetes sin dueno con mas de siete dias en bodega', MIN(u.tracking_number)
    FROM dbo.unidentified_packages u
    WHERE u.warehouse_id = @warehouse_id AND u.status = 'open'
      AND u.created_at < DATEADD(DAY, -7, SYSUTCDATETIME())
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, affected_rows, detail)
    SELECT @run, 'location_over_capacity', 'warn', COUNT(*),
           'Ubicaciones con mas paquetes que su capacidad declarada'
    FROM (
        SELECT l.id, l.max_packages, COUNT(p.id) AS stored
        FROM dbo.warehouse_locations l
        LEFT JOIN dbo.packages p ON p.location_id = l.id AND p.status IN ('in_warehouse','packed')
        WHERE l.warehouse_id = @warehouse_id AND l.max_packages IS NOT NULL
        GROUP BY l.id, l.max_packages
    ) x WHERE stored > max_packages
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'volumetric_mismatch', 'warn', p.tenant_id, COUNT(*),
           'Peso volumetrico muy por encima del real: revisar medidas', MIN(p.receipt_number)
    FROM dbo.packages p
    WHERE p.warehouse_id = @warehouse_id AND p.volumetric_lb IS NOT NULL
      AND p.weight_lb > 0 AND p.volumetric_lb > p.weight_lb * 4
    GROUP BY p.tenant_id
    HAVING COUNT(*) > 0;

    INSERT INTO dbo.validation_findings (run_id, check_code, severity, tenant_id, affected_rows, detail, sample_id)
    SELECT @run, 'compliance_uncleared', 'error', p.tenant_id, COUNT(*),
           'Paquetes con alerta aduanal sin resolver', MIN(p.receipt_number)
    FROM dbo.packages p
    JOIN dbo.package_compliance_flags f ON f.package_id = p.id
    WHERE p.warehouse_id = @warehouse_id AND f.severity = 'block' AND f.cleared_at IS NULL
    GROUP BY p.tenant_id
    HAVING COUNT(*) > 0;

    SELECT check_code, severity, tenant_id, affected_rows, detail, sample_id
    FROM dbo.validation_findings WHERE run_id = @run
    ORDER BY CASE severity WHEN 'critical' THEN 1 WHEN 'error' THEN 2 ELSE 3 END;
END
GO

CREATE OR ALTER VIEW dbo.vw_validation_status AS
SELECT TOP 1 WITH TIES
    run_id,
    MAX(created_at)                                                     AS run_at,
    SUM(CASE WHEN severity = 'critical' THEN 1 ELSE 0 END)              AS critical_count,
    SUM(CASE WHEN severity = 'error' THEN 1 ELSE 0 END)                 AS error_count,
    SUM(CASE WHEN severity = 'warn' THEN 1 ELSE 0 END)                  AS warn_count
FROM dbo.validation_findings
GROUP BY run_id
ORDER BY MAX(created_at) DESC;
GO
