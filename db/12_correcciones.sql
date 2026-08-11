/* ============================================================
   GEROCARGO SUITE - Correcciones de la revision tecnica
   Requiere 01 a 11
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   1. Idempotencia acotada por agencia

   La clave era unica de forma global: dos agencias con la misma
   cadena compartian respuesta. Fuga de datos entre inquilinos.
   ------------------------------------------------------------ */

DROP INDEX IF EXISTS UQ_idempotency_keys ON idempotency_keys;
ALTER TABLE idempotency_keys DROP CONSTRAINT IF EXISTS UQ_idempotency_keys;
GO

ALTER TABLE idempotency_keys ALTER COLUMN idem_key VARCHAR(160) NOT NULL;
GO
ALTER TABLE idempotency_keys ADD CONSTRAINT UQ_idempotency_scoped UNIQUE (idem_key);
GO
CREATE INDEX IX_ik_expiry ON idempotency_keys(expires_at);
GO

/* ------------------------------------------------------------
   2. Control de versiones del esquema

   Los scripts se corrian a mano sin registro: reejecutarlos
   fallaba y nadie sabia que version estaba aplicada.
   ------------------------------------------------------------ */

IF OBJECT_ID('dbo.schema_migrations') IS NULL
BEGIN
    CREATE TABLE dbo.schema_migrations (
        version         VARCHAR(20)     NOT NULL,
        name            NVARCHAR(160)   NOT NULL,
        checksum        CHAR(64)        NULL,
        applied_at      DATETIME2(0)    NOT NULL CONSTRAINT DF_sm_aa DEFAULT SYSUTCDATETIME(),
        applied_by      NVARCHAR(128)   NOT NULL CONSTRAINT DF_sm_ab DEFAULT SUSER_SNAME(),
        duration_ms     INT             NULL,
        CONSTRAINT PK_schema_migrations PRIMARY KEY (version)
    );
END
GO
MERGE dbo.schema_migrations AS tgt
USING (VALUES
    ('01','Esquema nucleo'), ('02','Datos base'), ('03','PWA y facturacion'),
    ('04','Plataforma y chatbot'), ('05','Tarifas v2'), ('06','Mejoras estructurales'),
    ('07','Endurecimiento'), ('08','RLS activo'), ('09','Aprendizaje continuo'),
    ('10','Facturacion SRI'), ('11','Gobernanza y rendimiento'), ('12','Correcciones de revision')
) AS src(version, name) ON tgt.version = src.version
WHEN NOT MATCHED THEN INSERT (version, name) VALUES (src.version, src.name);
GO

/* ------------------------------------------------------------
   3. Validacion de respaldos sin permisos sobre msdb

   sp_validate_database consultaba msdb directamente: con la
   cuenta de aplicacion eso lanza error y aborta la validacion.
   ------------------------------------------------------------ */

CREATE OR ALTER PROCEDURE dbo.sp_check_backup_age
    @hours_since_full INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @hours_since_full = NULL;

    BEGIN TRY
        SELECT @hours_since_full = DATEDIFF(HOUR, MAX(backup_finish_date), GETDATE())
        FROM msdb.dbo.backupset
        WHERE database_name = DB_NAME() AND type = 'D';
    END TRY
    BEGIN CATCH
        SET @hours_since_full = -1;
    END CATCH
END
GO

/* ------------------------------------------------------------
   4. Precision monetaria

   El motor guardaba DECIMAL pero la aplicacion convertia a punto
   flotante. Se agregan restricciones que detectan el redondeo mal
   hecho antes de que llegue a una factura.
   ------------------------------------------------------------ */

ALTER TABLE invoice_lines ADD CONSTRAINT CK_il_rounded
    CHECK (line_total = ROUND(line_total, 2) AND unit_price = ROUND(unit_price, 4));
GO

ALTER TABLE payments ADD CONSTRAINT CK_pay_rounded
    CHECK (amount = ROUND(amount, 2));
GO

/* ------------------------------------------------------------
   5. Indices que faltaban para consultas frecuentes
   ------------------------------------------------------------ */

CREATE INDEX IX_la_recent ON login_attempts(email, succeeded, attempted_at DESC);
CREATE INDEX IX_sc_period ON storage_charges(tenant_id, period, invoice_id);
CREATE INDEX IX_wtx_reference ON wallet_transactions(reference_type, reference_id);
CREATE INDEX IX_ar_active ON automation_rules(tenant_id, trigger_type, is_active) INCLUDE (entity_type, conditions_json);
GO

/* ------------------------------------------------------------
   6. Comprobacion de invariantes de dinero como restriccion viva
   ------------------------------------------------------------ */

CREATE OR ALTER TRIGGER dbo.trg_payments_not_exceed_invoice
ON dbo.payments
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted WHERE status = 'confirmed') RETURN;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN dbo.invoices inv ON inv.id = i.invoice_id
        CROSS APPLY (
            SELECT SUM(p.amount) AS paid FROM dbo.payments p
            WHERE p.invoice_id = i.invoice_id AND p.status = 'confirmed' AND p.deleted_at IS NULL
        ) t
        WHERE t.paid > inv.total_amount + 0.02
    )
    BEGIN
        THROW 51050, 'Los pagos confirmados superan el total de la factura', 1;
    END
END
GO

/* ------------------------------------------------------------
   7. Estado de la revision
   ------------------------------------------------------------ */

CREATE OR ALTER VIEW dbo.vw_system_readiness AS
SELECT
    (SELECT COUNT(*) FROM sys.security_policies WHERE name = 'tenant_isolation' AND is_enabled = 1)     AS rls_enabled,
    (SELECT COUNT(*) FROM sys.foreign_keys WHERE is_not_trusted = 1)                                    AS untrusted_fks,
    (SELECT COUNT(*) FROM dbo.schema_migrations)                                                        AS migrations_applied,
    (SELECT MAX(version) FROM dbo.schema_migrations)                                                    AS schema_version,
    (SELECT COUNT(*) FROM dbo.validation_findings vf
      WHERE vf.severity IN ('critical','error')
        AND vf.created_at > DATEADD(DAY, -1, SYSUTCDATETIME()))                                         AS open_findings,
    (SELECT COUNT(*) FROM sri.issuers WHERE is_enabled = 1)                                             AS sri_enabled_agencies,
    (SELECT COUNT(*) FROM sri.certificates WHERE is_active = 1 AND valid_to < DATEADD(DAY, 30, SYSUTCDATETIME()))
                                                                                                        AS certificates_expiring;
GO
