/* ============================================================
   GEROCARGO SUITE - Endurecimiento de base de datos
   Requiere 01 a 06
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   A. CUENTAS Y PRIVILEGIOS MINIMOS
   La aplicacion nunca corre como db_owner.
   ------------------------------------------------------------ */

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'app_gerocargo')
BEGIN
    CREATE USER app_gerocargo WITHOUT LOGIN;
END
GO

ALTER ROLE db_datareader ADD MEMBER app_gerocargo;
ALTER ROLE db_datawriter ADD MEMBER app_gerocargo;
GO
GRANT EXECUTE ON SCHEMA::dbo TO app_gerocargo;
DENY ALTER, CONTROL, TAKE OWNERSHIP ON SCHEMA::dbo TO app_gerocargo;
GO

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'app_readonly')
BEGIN
    CREATE USER app_readonly WITHOUT LOGIN;
    ALTER ROLE db_datareader ADD MEMBER app_readonly;
END
GO

/* ------------------------------------------------------------
   B. SEGURIDAD A NIVEL DE FILA
   Segunda barrera: aunque una consulta olvide el filtro de
   agencia, el motor no devuelve filas de otra agencia.
   ------------------------------------------------------------ */

CREATE SCHEMA sec;
GO

CREATE OR ALTER FUNCTION sec.fn_tenant_predicate(@tenant_id UNIQUEIDENTIFIER)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS allowed
    WHERE  CAST(SESSION_CONTEXT(N'tenant_id') AS UNIQUEIDENTIFIER) = @tenant_id
       OR  CAST(SESSION_CONTEXT(N'scope') AS NVARCHAR(20)) = N'platform'
       OR  DATABASE_PRINCIPAL_ID() = DATABASE_PRINCIPAL_ID('dbo');
GO

CREATE SECURITY POLICY sec.tenant_isolation
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.customers,
ADD BLOCK  PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.customers AFTER INSERT,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.packages,
ADD BLOCK  PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.packages AFTER INSERT,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.consolidations,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.invoices,
ADD BLOCK  PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.invoices AFTER INSERT,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.payments,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.pre_alerts,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.consignees,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.support_tickets,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.wallet_transactions,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.claims,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.storage_charges
WITH (STATE = OFF);
GO

CREATE OR ALTER PROCEDURE sec.sp_set_context
    @tenant_id UNIQUEIDENTIFIER = NULL,
    @scope NVARCHAR(20) = N'agency',
    @user_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC sp_set_session_context @key = N'tenant_id', @value = @tenant_id, @read_only = 1;
    EXEC sp_set_session_context @key = N'scope',     @value = @scope,     @read_only = 1;
    EXEC sp_set_session_context @key = N'user_id',   @value = @user_id,   @read_only = 1;
END
GO

/* ------------------------------------------------------------
   C. TOKENS DE VERIFICACION, RESTABLECIMIENTO Y BITACORA
   ------------------------------------------------------------ */

CREATE TABLE auth_tokens (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    user_id             UNIQUEIDENTIFIER    NOT NULL,
    purpose             VARCHAR(30)         NOT NULL,
    token_hash          CHAR(64)            NOT NULL,
    payload             NVARCHAR(400)       NULL,
    expires_at          DATETIME2(0)        NOT NULL,
    consumed_at         DATETIME2(0)        NULL,
    ip_address          VARCHAR(45)         NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_at_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_auth_tokens PRIMARY KEY (id),
    CONSTRAINT UQ_auth_tokens UNIQUE (token_hash),
    CONSTRAINT FK_at_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT CK_at_purpose CHECK (purpose IN ('email_verify','password_reset','mfa_enroll','invite','device_pairing'))
);
GO
CREATE INDEX IX_at_user ON auth_tokens(user_id, purpose, consumed_at);
GO

CREATE TABLE login_attempts (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    email               VARCHAR(190)        NOT NULL,
    scope               VARCHAR(20)         NOT NULL,
    succeeded           BIT                 NOT NULL,
    failure_reason      VARCHAR(40)         NULL,
    ip_address          VARCHAR(45)         NULL,
    user_agent          NVARCHAR(300)       NULL,
    country_code        CHAR(2)             NULL,
    attempted_at        DATETIME2(0)        NOT NULL CONSTRAINT DF_la_aa DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_login_attempts PRIMARY KEY (id)
);
GO
CREATE INDEX IX_la_email ON login_attempts(email, attempted_at DESC);
CREATE INDEX IX_la_ip ON login_attempts(ip_address, attempted_at DESC);
GO

CREATE TABLE security_events (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NULL,
    user_id             UNIQUEIDENTIFIER    NULL,
    event_code          VARCHAR(50)         NOT NULL,
    severity            VARCHAR(10)         NOT NULL CONSTRAINT DF_sev_sev DEFAULT 'info',
    detail              NVARCHAR(600)       NULL,
    ip_address          VARCHAR(45)         NULL,
    resolved_at         DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_sev_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_security_events PRIMARY KEY (id),
    CONSTRAINT CK_sev_severity CHECK (severity IN ('info','warn','high','critical'))
);
GO
CREATE INDEX IX_sev_open ON security_events(severity, created_at DESC) WHERE resolved_at IS NULL;
GO

ALTER TABLE users ADD
    mfa_enabled         BIT             NOT NULL CONSTRAINT DF_users_mfa DEFAULT 0,
    mfa_recovery_hash   VARCHAR(200)    NULL,
    password_changed_at DATETIME2(0)    NULL,
    must_change_password BIT            NOT NULL CONSTRAINT DF_users_mcp DEFAULT 0,
    terms_accepted_at   DATETIME2(0)    NULL;
GO

/* ------------------------------------------------------------
   D. CONCURRENCIA E INTEGRIDAD
   ------------------------------------------------------------ */

ALTER TABLE packages       ADD row_version ROWVERSION;
ALTER TABLE consolidations ADD row_version ROWVERSION;
ALTER TABLE invoices       ADD row_version ROWVERSION;
ALTER TABLE customers      ADD row_version ROWVERSION;
GO

ALTER TABLE invoices ADD CONSTRAINT CK_inv_amounts CHECK (subtotal >= 0 AND tax_amount >= 0 AND total_amount >= 0 AND paid_amount >= 0);
ALTER TABLE invoices ADD CONSTRAINT CK_inv_paid CHECK (paid_amount <= total_amount + 0.01);
ALTER TABLE payments ADD CONSTRAINT CK_pay_amount CHECK (amount > 0);
ALTER TABLE packages ADD CONSTRAINT CK_pkg_weight CHECK (weight_lb >= 0 AND pieces > 0);
ALTER TABLE packages ADD CONSTRAINT CK_pkg_value CHECK (declared_value >= 0);
ALTER TABLE rate_brackets ADD CONSTRAINT CK_rb_price CHECK (unit_price >= 0 AND flat_price >= 0);
ALTER TABLE storage_charges ADD CONSTRAINT CK_sc_amount CHECK (amount >= 0 AND charged_days >= 0);
GO

CREATE UNIQUE INDEX UX_pkg_tracking_open
    ON packages(tenant_id, tracking_number)
    WHERE status NOT IN ('cancelled','delivered','returned');
GO

CREATE INDEX IX_inv_due ON invoices(tenant_id, status, due_date) WHERE status IN ('issued','partial');
CREATE INDEX IX_pkg_free_days ON packages(tenant_id, free_days_until) WHERE status = 'in_warehouse';
CREATE INDEX IX_te_recent ON tracking_events(tenant_id, occurred_at DESC);
GO

/* ------------------------------------------------------------
   E. NUMERACION DETERMINISTA
   Reemplaza el calculo por diferencia con salida directa.
   ------------------------------------------------------------ */

CREATE OR ALTER PROCEDURE sp_next_document
    @tenant_id UNIQUEIDENTIFIER,
    @doc_type VARCHAR(20),
    @prefix VARCHAR(20),
    @number VARCHAR(30) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @period CHAR(4) = CAST(YEAR(SYSUTCDATETIME()) AS CHAR(4));
    DECLARE @assigned TABLE (value INT, padding TINYINT, prefix VARCHAR(20));

    BEGIN TRAN;

    UPDATE ds WITH (UPDLOCK, ROWLOCK)
        SET next_value = ds.next_value + 1
    OUTPUT deleted.next_value, deleted.padding, deleted.prefix INTO @assigned
    FROM document_sequences ds
    WHERE ds.tenant_id = @tenant_id AND ds.doc_type = @doc_type AND ds.period = @period;

    IF NOT EXISTS (SELECT 1 FROM @assigned)
    BEGIN
        INSERT INTO document_sequences (tenant_id, doc_type, prefix, period, next_value)
        OUTPUT 1, inserted.padding, inserted.prefix INTO @assigned
        VALUES (@tenant_id, @doc_type, @prefix, @period, 2);
    END

    COMMIT;

    SELECT @number = a.prefix + '-' + @period + '-' +
           RIGHT(REPLICATE('0', a.padding) + CAST(a.value AS VARCHAR(10)), a.padding)
    FROM @assigned a;
END
GO

/* ------------------------------------------------------------
   F. RETENCION Y PURGA
   ------------------------------------------------------------ */

CREATE TABLE retention_policies (
    entity              VARCHAR(40)     NOT NULL,
    retention_days      INT             NOT NULL,
    action              VARCHAR(20)     NOT NULL,
    legal_basis         NVARCHAR(200)   NULL,
    CONSTRAINT PK_retention_policies PRIMARY KEY (entity),
    CONSTRAINT CK_rp2_action CHECK (action IN ('delete','anonymize','archive'))
);
GO

INSERT INTO retention_policies (entity, retention_days, action, legal_basis) VALUES
('package_media_photos', 730, 'delete', 'Evidencia de recepcion, 24 meses'),
('package_media_invoices', 1825, 'archive', 'Respaldo aduanal y fiscal, 5 anos'),
('notifications', 180, 'delete', 'Bitacora operativa'),
('chatbot_messages', 365, 'anonymize', 'Mejora del asistente sin datos personales'),
('login_attempts', 180, 'delete', 'Deteccion de abuso'),
('audit_log', 2555, 'archive', 'Auditoria, 7 anos'),
('refresh_tokens', 60, 'delete', 'Sesiones vencidas'),
('idempotency_keys', 7, 'delete', 'Ventana de reintento'),
('intake_scans', 545, 'archive', 'Trazabilidad de bodega');
GO

CREATE OR ALTER PROCEDURE sp_security_purge
AS
BEGIN
    SET NOCOUNT ON;

    DELETE FROM refresh_tokens WHERE expires_at < DATEADD(DAY, -60, SYSUTCDATETIME());
    DELETE FROM idempotency_keys WHERE expires_at < SYSUTCDATETIME();
    DELETE FROM auth_tokens WHERE expires_at < DATEADD(DAY, -7, SYSUTCDATETIME());
    DELETE FROM login_attempts WHERE attempted_at < DATEADD(DAY, -180, SYSUTCDATETIME());
    DELETE FROM notifications WHERE created_at < DATEADD(DAY, -180, SYSUTCDATETIME()) AND status IN ('sent','read');

    UPDATE chatbot_messages
        SET content = '[depurado]'
    WHERE created_at < DATEADD(DAY, -365, SYSUTCDATETIME()) AND content <> '[depurado]';

    INSERT INTO security_events (event_code, severity, detail)
    VALUES ('retention_purge', 'info', 'Purga de retencion ejecutada');
END
GO

CREATE OR ALTER PROCEDURE sp_detect_suspicious_activity
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO security_events (tenant_id, event_code, severity, detail, ip_address)
    SELECT NULL, 'brute_force_suspected', 'high',
           CONCAT('Intentos fallidos: ', COUNT(*), ' para ', MIN(email)), ip_address
    FROM login_attempts
    WHERE succeeded = 0 AND attempted_at > DATEADD(MINUTE, -15, SYSUTCDATETIME())
    GROUP BY ip_address
    HAVING COUNT(*) >= 20;

    INSERT INTO security_events (tenant_id, user_id, event_code, severity, detail)
    SELECT p.tenant_id, p.confirmed_by, 'payment_duplicate_proof', 'warn',
           CONCAT('Comprobante repetido en ', COUNT(*), ' pagos')
    FROM payments p
    WHERE p.proof_hash IS NOT NULL AND p.reported_at > DATEADD(DAY, -30, SYSUTCDATETIME())
    GROUP BY p.tenant_id, p.confirmed_by, p.proof_hash
    HAVING COUNT(*) > 1;

    INSERT INTO security_events (tenant_id, event_code, severity, detail)
    SELECT tenant_id, 'mass_export_suspected', 'high',
           CONCAT('Consultas de exportacion: ', COUNT(*))
    FROM audit_log
    WHERE action LIKE 'export%' AND created_at > DATEADD(HOUR, -1, SYSUTCDATETIME())
    GROUP BY tenant_id
    HAVING COUNT(*) > 25;
END
GO

/* ------------------------------------------------------------
   G. VISTA DE SALUD DE SEGURIDAD
   ------------------------------------------------------------ */

CREATE OR ALTER VIEW vw_security_posture AS
SELECT
    (SELECT COUNT(*) FROM users WHERE scope IN ('agency','platform') AND mfa_enabled = 0) AS staff_without_mfa,
    (SELECT COUNT(*) FROM users WHERE status = 'active' AND last_login_at < DATEADD(DAY, -90, SYSUTCDATETIME())) AS dormant_accounts,
    (SELECT COUNT(*) FROM security_events WHERE resolved_at IS NULL AND severity IN ('high','critical')) AS open_high_events,
    (SELECT COUNT(*) FROM api_credentials WHERE revoked_at IS NULL AND last_used_at < DATEADD(DAY, -60, SYSUTCDATETIME())) AS stale_api_keys,
    (SELECT COUNT(*) FROM refresh_tokens WHERE revoked_at IS NULL AND expires_at > SYSUTCDATETIME()) AS active_sessions,
    (SELECT COUNT(*) FROM email_domains WHERE dkim_verified = 0 OR spf_verified = 0) AS domains_unverified;
GO
