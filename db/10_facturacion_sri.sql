/* ============================================================
   GEROCARGO SUITE - Facturacion electronica SRI Ecuador
   Ficha Tecnica Esquema Off-line v2.33
   Resolucion NAC-DGERCGC25-00000017 (transmision en tiempo real)
   Requiere 01 a 09
   ============================================================ */

USE gerocargo;
GO

CREATE SCHEMA sri;
GO

/* ------------------------------------------------------------
   A. CATALOGOS OFICIALES
   ------------------------------------------------------------ */

CREATE TABLE sri.document_types (
    code                CHAR(2)             NOT NULL,
    name                NVARCHAR(80)        NOT NULL,
    xml_root            VARCHAR(40)         NOT NULL,
    schema_version      VARCHAR(10)         NOT NULL,
    requires_receiver_id BIT                NOT NULL CONSTRAINT DF_sdt_rr DEFAULT 0,
    CONSTRAINT PK_sri_document_types PRIMARY KEY (code)
);
GO

INSERT INTO sri.document_types (code, name, xml_root, schema_version, requires_receiver_id) VALUES
('01','Factura','factura','2.1.0',0),
('03','Liquidacion de compra','liquidacionCompra','1.1.0',1),
('04','Nota de credito','notaCredito','1.1.0',1),
('05','Nota de debito','notaDebito','1.0.0',1),
('06','Guia de remision','guiaRemision','1.1.0',1),
('07','Comprobante de retencion','comprobanteRetencion','2.0.0',1);
GO

CREATE TABLE sri.identification_types (
    code                CHAR(2)             NOT NULL,
    name                NVARCHAR(60)        NOT NULL,
    max_length          TINYINT             NOT NULL,
    validates_checksum  BIT                 NOT NULL CONSTRAINT DF_sit_vc DEFAULT 0,
    CONSTRAINT PK_sri_identification_types PRIMARY KEY (code)
);
GO

INSERT INTO sri.identification_types (code, name, max_length, validates_checksum) VALUES
('04','RUC',13,1),('05','Cedula',10,1),('06','Pasaporte',20,0),
('07','Venta a consumidor final',13,0),('08','Identificacion del exterior',20,0);
GO

CREATE TABLE sri.tax_rates (
    code                CHAR(1)             NOT NULL,
    percentage_code     CHAR(1)             NOT NULL,
    name                NVARCHAR(60)        NOT NULL,
    rate                DECIMAL(6,4)        NOT NULL,
    valid_from          DATE                NOT NULL,
    valid_to            DATE                NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_str_act DEFAULT 1,
    CONSTRAINT PK_sri_tax_rates PRIMARY KEY (code, percentage_code)
);
GO

INSERT INTO sri.tax_rates (code, percentage_code, name, rate, valid_from) VALUES
('2','0','IVA 0%',            0.0000, '2000-01-01'),
('2','4','IVA 15%',           0.1500, '2024-04-01'),
('2','5','IVA 5%',            0.0500, '2024-04-01'),
('2','6','No objeto de IVA',  0.0000, '2000-01-01'),
('2','7','Exento de IVA',     0.0000, '2000-01-01');
GO

CREATE TABLE sri.payment_methods (
    code                CHAR(2)             NOT NULL,
    name                NVARCHAR(120)       NOT NULL,
    CONSTRAINT PK_sri_payment_methods PRIMARY KEY (code)
);
GO

INSERT INTO sri.payment_methods (code, name) VALUES
('01','Sin utilizacion del sistema financiero'),
('15','Compensacion de deudas'),
('16','Tarjeta de debito'),
('17','Dinero electronico'),
('18','Tarjeta prepago'),
('19','Tarjeta de credito'),
('20','Otros con utilizacion del sistema financiero'),
('21','Endoso de titulos');
GO

/* ------------------------------------------------------------
   B. CONFIGURACION DEL EMISOR POR AGENCIA
   ------------------------------------------------------------ */

CREATE TABLE sri.issuers (
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    ruc                 CHAR(13)            NOT NULL,
    business_name       NVARCHAR(300)       NOT NULL,
    trade_name          NVARCHAR(300)       NULL,
    head_office_address NVARCHAR(300)       NOT NULL,
    environment         CHAR(1)             NOT NULL CONSTRAINT DF_si_env DEFAULT '1',
    emission_type       CHAR(1)             NOT NULL CONSTRAINT DF_si_et DEFAULT '1',
    keeps_accounting    BIT                 NOT NULL CONSTRAINT DF_si_ka DEFAULT 1,
    special_taxpayer    VARCHAR(13)         NULL,
    withholding_agent   VARCHAR(13)         NULL,
    rimpe_regime        VARCHAR(40)         NULL,
    logo_key            VARCHAR(400)        NULL,
    is_enabled          BIT                 NOT NULL CONSTRAINT DF_si_en DEFAULT 0,
    certified_at        DATETIME2(0)        NULL,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_si_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_sri_issuers PRIMARY KEY (tenant_id),
    CONSTRAINT UQ_sri_issuers_ruc UNIQUE (ruc),
    CONSTRAINT FK_si_tenant FOREIGN KEY (tenant_id) REFERENCES dbo.tenants(id),
    CONSTRAINT CK_si_env CHECK (environment IN ('1','2')),
    CONSTRAINT CK_si_et CHECK (emission_type = '1'),
    CONSTRAINT CK_si_ruc CHECK (ruc NOT LIKE '%[^0-9]%' AND LEN(ruc) = 13)
);
GO

CREATE TABLE sri.establishments (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    code                CHAR(3)             NOT NULL,
    name                NVARCHAR(160)       NOT NULL,
    address             NVARCHAR(300)       NOT NULL,
    city_id             INT                 NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_se_act DEFAULT 1,
    CONSTRAINT PK_sri_establishments PRIMARY KEY (id),
    CONSTRAINT UQ_sri_establishments UNIQUE (tenant_id, code),
    CONSTRAINT FK_se_tenant FOREIGN KEY (tenant_id) REFERENCES dbo.tenants(id),
    CONSTRAINT CK_se_code CHECK (code NOT LIKE '%[^0-9]%')
);
GO

CREATE TABLE sri.emission_points (
    id                  INT IDENTITY(1,1)   NOT NULL,
    establishment_id    INT                 NOT NULL,
    code                CHAR(3)             NOT NULL,
    name                NVARCHAR(160)       NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_sep_act DEFAULT 1,
    CONSTRAINT PK_sri_emission_points PRIMARY KEY (id),
    CONSTRAINT UQ_sri_emission_points UNIQUE (establishment_id, code),
    CONSTRAINT FK_sep_est FOREIGN KEY (establishment_id) REFERENCES sri.establishments(id),
    CONSTRAINT CK_sep_code CHECK (code NOT LIKE '%[^0-9]%')
);
GO

/* Secuenciales por punto de emision y tipo de documento.
   El SRI no permite reutilizar un secuencial rechazado: siempre avanza. */
CREATE TABLE sri.sequences (
    emission_point_id   INT                 NOT NULL,
    document_type       CHAR(2)             NOT NULL,
    next_value          INT                 NOT NULL CONSTRAINT DF_ss_nv DEFAULT 1,
    updated_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_ss_ua DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_sri_sequences PRIMARY KEY (emission_point_id, document_type),
    CONSTRAINT FK_ss_point FOREIGN KEY (emission_point_id) REFERENCES sri.emission_points(id),
    CONSTRAINT FK_ss_type FOREIGN KEY (document_type) REFERENCES sri.document_types(code),
    CONSTRAINT CK_ss_nv CHECK (next_value BETWEEN 1 AND 999999999)
);
GO

/* La firma nunca se guarda en la base: aqui va solo la referencia
   al gestor de secretos y los metadatos para alertar por vencimiento. */
CREATE TABLE sri.certificates (
    id                  INT IDENTITY(1,1)   NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    alias               NVARCHAR(120)       NOT NULL,
    secret_ref          VARCHAR(200)        NOT NULL,
    subject_name        NVARCHAR(300)       NULL,
    issuer_name         NVARCHAR(300)       NULL,
    serial_number       VARCHAR(80)         NULL,
    thumbprint          CHAR(40)            NULL,
    valid_from          DATETIME2(0)        NOT NULL,
    valid_to            DATETIME2(0)        NOT NULL,
    provider            VARCHAR(40)         NULL,
    is_active           BIT                 NOT NULL CONSTRAINT DF_sc_act DEFAULT 1,
    last_used_at        DATETIME2(0)        NULL,
    CONSTRAINT PK_sri_certificates PRIMARY KEY (id),
    CONSTRAINT FK_sc_tenant FOREIGN KEY (tenant_id) REFERENCES dbo.tenants(id)
);
GO
CREATE INDEX IX_sc_expiry ON sri.certificates(valid_to) WHERE is_active = 1;
GO

/* ------------------------------------------------------------
   C. COMPROBANTES ELECTRONICOS
   ------------------------------------------------------------ */

CREATE TABLE sri.documents (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_sd_id DEFAULT NEWSEQUENTIALID(),
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    invoice_id          UNIQUEIDENTIFIER    NULL,
    document_type       CHAR(2)             NOT NULL,
    access_key          CHAR(49)            NOT NULL,
    establishment       CHAR(3)             NOT NULL,
    emission_point      CHAR(3)             NOT NULL,
    sequential          CHAR(9)             NOT NULL,
    environment         CHAR(1)             NOT NULL,
    issue_date          DATE                NOT NULL,
    issued_at           DATETIME2(0)        NOT NULL CONSTRAINT DF_sd_ia DEFAULT SYSUTCDATETIME(),

    receiver_id_type    CHAR(2)             NOT NULL,
    receiver_id         VARCHAR(20)         NOT NULL,
    receiver_name       NVARCHAR(300)       NOT NULL,
    receiver_address    NVARCHAR(300)       NULL,
    receiver_email      VARCHAR(190)        NULL,
    receiver_phone      VARCHAR(30)         NULL,

    subtotal_taxed      DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_st DEFAULT 0,
    subtotal_zero       DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_sz DEFAULT 0,
    subtotal_exempt     DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_sex DEFAULT 0,
    subtotal_no_object  DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_sno DEFAULT 0,
    discount_total      DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_dt DEFAULT 0,
    ice_total           DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_ice DEFAULT 0,
    iva_total           DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_iva DEFAULT 0,
    tip_total           DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sd_tip DEFAULT 0,
    grand_total         DECIMAL(14,2)       NOT NULL,
    currency            CHAR(6)             NOT NULL CONSTRAINT DF_sd_cur DEFAULT 'DOLAR',

    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_sd_st2 DEFAULT 'created',
    authorization_number VARCHAR(49)        NULL,
    authorized_at       DATETIME2(0)        NULL,
    signed_at           DATETIME2(0)        NULL,
    sent_at             DATETIME2(0)        NULL,
    transmission_ms     INT                 NULL,
    attempts            TINYINT             NOT NULL CONSTRAINT DF_sd_att DEFAULT 0,
    next_retry_at       DATETIME2(0)        NULL,
    contingency         BIT                 NOT NULL CONSTRAINT DF_sd_cont DEFAULT 0,

    xml_signed_key      VARCHAR(400)        NULL,
    xml_authorized_key  VARCHAR(400)        NULL,
    ride_pdf_key        VARCHAR(400)        NULL,
    xml_sha256          CHAR(64)            NULL,

    certificate_id      INT                 NULL,
    related_document_id UNIQUEIDENTIFIER    NULL,
    voided_at           DATETIME2(0)        NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_sd_ca DEFAULT SYSUTCDATETIME(),

    CONSTRAINT PK_sri_documents PRIMARY KEY (id),
    CONSTRAINT UQ_sri_documents_key UNIQUE (access_key),
    CONSTRAINT UQ_sri_documents_seq UNIQUE (tenant_id, document_type, establishment, emission_point, sequential),
    CONSTRAINT FK_sd_tenant FOREIGN KEY (tenant_id) REFERENCES dbo.tenants(id),
    CONSTRAINT FK_sd_invoice FOREIGN KEY (invoice_id) REFERENCES dbo.invoices(id),
    CONSTRAINT FK_sd_type FOREIGN KEY (document_type) REFERENCES sri.document_types(code),
    CONSTRAINT FK_sd_idtype FOREIGN KEY (receiver_id_type) REFERENCES sri.identification_types(code),
    CONSTRAINT FK_sd_cert FOREIGN KEY (certificate_id) REFERENCES sri.certificates(id),
    CONSTRAINT FK_sd_related FOREIGN KEY (related_document_id) REFERENCES sri.documents(id),
    CONSTRAINT CK_sd_status CHECK (status IN ('created','signed','sent','received','returned','authorized','rejected','voided')),
    CONSTRAINT CK_sd_totals CHECK (grand_total >= 0 AND iva_total >= 0),
    CONSTRAINT CK_sd_key CHECK (access_key NOT LIKE '%[^0-9]%'),
    /* Regla vigente: consumidor final sobre 50 dolares exige identificar al comprador */
    CONSTRAINT CK_sd_final_consumer CHECK (receiver_id_type <> '07' OR grand_total <= 50.00)
);
GO

CREATE INDEX IX_sd_pending ON sri.documents(status, next_retry_at)
    WHERE status IN ('created','signed','sent','received');
CREATE INDEX IX_sd_tenant_date ON sri.documents(tenant_id, issue_date DESC) INCLUDE (status, grand_total);
CREATE INDEX IX_sd_invoice ON sri.documents(invoice_id) WHERE invoice_id IS NOT NULL;
GO

CREATE TABLE sri.document_lines (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    document_id         UNIQUEIDENTIFIER    NOT NULL,
    line_number         SMALLINT            NOT NULL,
    main_code           VARCHAR(25)         NOT NULL,
    auxiliary_code      VARCHAR(25)         NULL,
    description         NVARCHAR(300)       NOT NULL,
    quantity            DECIMAL(14,6)       NOT NULL,
    unit_price          DECIMAL(14,6)       NOT NULL,
    discount            DECIMAL(14,2)       NOT NULL CONSTRAINT DF_sdl_disc DEFAULT 0,
    line_total          DECIMAL(14,2)       NOT NULL,
    tax_code            CHAR(1)             NOT NULL CONSTRAINT DF_sdl_tc DEFAULT '2',
    tax_percentage_code CHAR(1)             NOT NULL,
    tax_rate            DECIMAL(6,4)        NOT NULL,
    tax_base            DECIMAL(14,2)       NOT NULL,
    tax_value           DECIMAL(14,2)       NOT NULL,
    CONSTRAINT PK_sri_document_lines PRIMARY KEY (id),
    CONSTRAINT UQ_sri_document_lines UNIQUE (document_id, line_number),
    CONSTRAINT FK_sdl_doc FOREIGN KEY (document_id) REFERENCES sri.documents(id) ON DELETE CASCADE,
    CONSTRAINT CK_sdl_qty CHECK (quantity > 0),
    CONSTRAINT CK_sdl_amounts CHECK (unit_price >= 0 AND discount >= 0 AND line_total >= 0)
);
GO

CREATE TABLE sri.document_payments (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    document_id         UNIQUEIDENTIFIER    NOT NULL,
    payment_code        CHAR(2)             NOT NULL,
    total               DECIMAL(14,2)       NOT NULL,
    term_days           SMALLINT            NULL,
    term_unit           VARCHAR(10)         NULL,
    CONSTRAINT PK_sri_document_payments PRIMARY KEY (id),
    CONSTRAINT FK_sdp_doc FOREIGN KEY (document_id) REFERENCES sri.documents(id) ON DELETE CASCADE,
    CONSTRAINT FK_sdp_method FOREIGN KEY (payment_code) REFERENCES sri.payment_methods(code)
);
GO

CREATE TABLE sri.document_messages (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    document_id         UNIQUEIDENTIFIER    NOT NULL,
    stage               VARCHAR(20)         NOT NULL,
    identifier          VARCHAR(10)         NULL,
    message             NVARCHAR(600)       NOT NULL,
    additional_info     NVARCHAR(600)       NULL,
    message_type        VARCHAR(20)         NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_sdm_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_sri_document_messages PRIMARY KEY (id),
    CONSTRAINT FK_sdm_doc FOREIGN KEY (document_id) REFERENCES sri.documents(id) ON DELETE CASCADE,
    CONSTRAINT CK_sdm_stage CHECK (stage IN ('reception','authorization','signature','validation'))
);
GO

/* Anulaciones: hasta el dia 7 del mes siguiente, con aceptacion del
   receptor en 5 dias habiles. El silencio se considera aceptacion. */
CREATE TABLE sri.annulment_requests (
    id                  UNIQUEIDENTIFIER    NOT NULL CONSTRAINT DF_sar_id DEFAULT NEWSEQUENTIALID(),
    document_id         UNIQUEIDENTIFIER    NOT NULL,
    tenant_id           UNIQUEIDENTIFIER    NOT NULL,
    reason              NVARCHAR(600)       NOT NULL,
    requested_by        UNIQUEIDENTIFIER    NULL,
    requested_at        DATETIME2(0)        NOT NULL CONSTRAINT DF_sar_ra DEFAULT SYSUTCDATETIME(),
    deadline_at         DATETIME2(0)        NOT NULL,
    receiver_response   VARCHAR(20)         NOT NULL CONSTRAINT DF_sar_rr DEFAULT 'pending',
    responded_at        DATETIME2(0)        NULL,
    status              VARCHAR(20)         NOT NULL CONSTRAINT DF_sar_st DEFAULT 'open',
    sri_confirmed_at    DATETIME2(0)        NULL,
    CONSTRAINT PK_sri_annulment_requests PRIMARY KEY (id),
    CONSTRAINT FK_sar_doc FOREIGN KEY (document_id) REFERENCES sri.documents(id),
    CONSTRAINT FK_sar_tenant FOREIGN KEY (tenant_id) REFERENCES dbo.tenants(id),
    CONSTRAINT CK_sar_response CHECK (receiver_response IN ('pending','accepted','rejected','tacit')),
    CONSTRAINT CK_sar_status CHECK (status IN ('open','confirmed','failed','expired'))
);
GO

CREATE TABLE sri.transmission_log (
    id                  BIGINT IDENTITY(1,1) NOT NULL,
    document_id         UNIQUEIDENTIFIER    NOT NULL,
    operation           VARCHAR(20)         NOT NULL,
    endpoint            VARCHAR(300)        NOT NULL,
    http_status         SMALLINT            NULL,
    sri_state           VARCHAR(30)         NULL,
    duration_ms         INT                 NULL,
    request_size        INT                 NULL,
    error_message       NVARCHAR(600)       NULL,
    created_at          DATETIME2(0)        NOT NULL CONSTRAINT DF_stl_ca DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_sri_transmission_log PRIMARY KEY (id),
    CONSTRAINT FK_stl_doc FOREIGN KEY (document_id) REFERENCES sri.documents(id) ON DELETE CASCADE,
    CONSTRAINT CK_stl_op CHECK (operation IN ('reception','authorization','annulment'))
);
GO
CREATE INDEX IX_stl_recent ON sri.transmission_log(created_at DESC) INCLUDE (duration_ms, sri_state);
GO

/* ------------------------------------------------------------
   D. NUMERACION Y CLAVE DE ACCESO
   ------------------------------------------------------------ */

CREATE OR ALTER FUNCTION sri.fn_check_digit_mod11(@base VARCHAR(48))
RETURNS CHAR(1)
AS
BEGIN
    DECLARE @i INT = LEN(@base), @weight INT = 2, @sum INT = 0;

    WHILE @i >= 1
    BEGIN
        SET @sum = @sum + CAST(SUBSTRING(@base, @i, 1) AS INT) * @weight;
        SET @weight = CASE WHEN @weight = 7 THEN 2 ELSE @weight + 1 END;
        SET @i = @i - 1;
    END

    DECLARE @remainder INT = @sum % 11;
    DECLARE @digit INT = 11 - @remainder;

    IF @digit = 11 SET @digit = 0;
    IF @digit = 10 SET @digit = 1;

    RETURN CAST(@digit AS CHAR(1));
END
GO

CREATE OR ALTER PROCEDURE sri.sp_next_sequential
    @emission_point_id INT,
    @document_type CHAR(2),
    @sequential CHAR(9) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @assigned TABLE (value INT);

    BEGIN TRAN;

    UPDATE s WITH (UPDLOCK, ROWLOCK)
        SET next_value = s.next_value + 1, updated_at = SYSUTCDATETIME()
    OUTPUT deleted.next_value INTO @assigned
    FROM sri.sequences s
    WHERE s.emission_point_id = @emission_point_id AND s.document_type = @document_type;

    IF NOT EXISTS (SELECT 1 FROM @assigned)
    BEGIN
        INSERT INTO sri.sequences (emission_point_id, document_type, next_value)
        OUTPUT 1 INTO @assigned
        VALUES (@emission_point_id, @document_type, 2);
    END

    COMMIT;

    SELECT @sequential = RIGHT('000000000' + CAST(value AS VARCHAR(9)), 9) FROM @assigned;
END
GO

CREATE OR ALTER PROCEDURE sri.sp_build_access_key
    @tenant_id UNIQUEIDENTIFIER,
    @document_type CHAR(2),
    @emission_point_id INT,
    @issue_date DATE,
    @numeric_code CHAR(8),
    @access_key CHAR(49) OUTPUT,
    @sequential CHAR(9) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @ruc CHAR(13), @env CHAR(1), @est CHAR(3), @point CHAR(3);

    SELECT @ruc = i.ruc, @env = i.environment
    FROM sri.issuers i WHERE i.tenant_id = @tenant_id AND i.is_enabled = 1;

    IF @ruc IS NULL THROW 51020, 'La agencia no tiene emisor SRI habilitado', 1;

    SELECT @est = e.code, @point = p.code
    FROM sri.emission_points p
    JOIN sri.establishments e ON e.id = p.establishment_id
    WHERE p.id = @emission_point_id AND p.is_active = 1 AND e.is_active = 1 AND e.tenant_id = @tenant_id;

    IF @est IS NULL THROW 51021, 'Punto de emision no valido para esta agencia', 1;

    EXEC sri.sp_next_sequential @emission_point_id, @document_type, @sequential OUTPUT;

    DECLARE @base VARCHAR(48) =
        FORMAT(@issue_date, 'ddMMyyyy') + @document_type + @ruc + @env +
        @est + @point + @sequential + @numeric_code + '1';

    SET @access_key = @base + sri.fn_check_digit_mod11(@base);
END
GO

/* ------------------------------------------------------------
   E. VALIDACIONES DE IDENTIFICACION ECUATORIANA
   ------------------------------------------------------------ */

CREATE OR ALTER FUNCTION sri.fn_validate_identification(@id_type CHAR(2), @value VARCHAR(20))
RETURNS BIT
AS
BEGIN
    IF @id_type IN ('06','08') RETURN CASE WHEN LEN(@value) BETWEEN 3 AND 20 THEN 1 ELSE 0 END;
    IF @id_type = '07' RETURN CASE WHEN @value = '9999999999999' THEN 1 ELSE 0 END;
    IF @value LIKE '%[^0-9]%' RETURN 0;

    DECLARE @len INT = LEN(@value);
    IF @id_type = '05' AND @len <> 10 RETURN 0;
    IF @id_type = '04' AND @len <> 13 RETURN 0;

    DECLARE @province INT = CAST(LEFT(@value, 2) AS INT);
    IF @province < 1 OR (@province > 24 AND @province <> 30) RETURN 0;

    DECLARE @third INT = CAST(SUBSTRING(@value, 3, 1) AS INT);

    /* Sociedades privadas y publicas no llevan digito modulo 10 en los 10 primeros */
    IF @id_type = '04' AND @third IN (6, 9) RETURN 1;
    IF @third > 5 AND @id_type = '05' RETURN 0;

    DECLARE @i INT = 1, @sum INT = 0, @digit INT, @factor INT;

    WHILE @i <= 9
    BEGIN
        SET @factor = CASE WHEN @i % 2 = 1 THEN 2 ELSE 1 END;
        SET @digit = CAST(SUBSTRING(@value, @i, 1) AS INT) * @factor;
        IF @digit > 9 SET @digit = @digit - 9;
        SET @sum = @sum + @digit;
        SET @i = @i + 1;
    END

    DECLARE @expected INT = (10 - (@sum % 10)) % 10;
    RETURN CASE WHEN @expected = CAST(SUBSTRING(@value, 10, 1) AS INT) THEN 1 ELSE 0 END;
END
GO

ALTER TABLE sri.documents
    ADD CONSTRAINT CK_sd_receiver_id
    CHECK (sri.fn_validate_identification(receiver_id_type, receiver_id) = 1);
GO

/* ------------------------------------------------------------
   F. CONSISTENCIA CONTABLE DEL COMPROBANTE
   ------------------------------------------------------------ */

CREATE OR ALTER TRIGGER sri.trg_documents_totals
ON sri.documents
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(grand_total) AND NOT UPDATE(iva_total) RETURN;

    IF EXISTS (
        SELECT 1 FROM inserted d
        WHERE ABS(d.grand_total -
                  (d.subtotal_taxed + d.subtotal_zero + d.subtotal_exempt + d.subtotal_no_object
                   - d.discount_total + d.ice_total + d.iva_total + d.tip_total)) > 0.02
    )
    BEGIN
        THROW 51022, 'El total del comprobante no cuadra con sus subtotales e impuestos', 1;
    END
END
GO

CREATE OR ALTER TRIGGER sri.trg_documents_immutable
ON sri.documents
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1
        FROM inserted i
        JOIN deleted d ON d.id = i.id
        WHERE d.status = 'authorized'
          AND (i.access_key <> d.access_key
               OR i.grand_total <> d.grand_total
               OR i.receiver_id <> d.receiver_id
               OR i.sequential <> d.sequential)
    )
    BEGIN
        THROW 51023, 'Un comprobante autorizado no se puede modificar. Emita nota de credito.', 1;
    END
END
GO

/* ------------------------------------------------------------
   G. VISTAS DE CONTROL
   ------------------------------------------------------------ */

CREATE OR ALTER VIEW sri.vw_compliance AS
SELECT  i.tenant_id,
        t.name                          AS agency_name,
        i.ruc,
        i.environment,
        i.is_enabled,
        c.valid_to                      AS certificate_expires_at,
        DATEDIFF(DAY, SYSUTCDATETIME(), c.valid_to) AS certificate_days_left,
        (SELECT COUNT(*) FROM sri.documents d
         WHERE d.tenant_id = i.tenant_id AND d.status = 'authorized'
           AND d.issue_date >= DATEADD(DAY, -30, CAST(SYSUTCDATETIME() AS DATE)))       AS authorized_30d,
        (SELECT COUNT(*) FROM sri.documents d
         WHERE d.tenant_id = i.tenant_id AND d.status IN ('rejected','returned')
           AND d.issue_date >= DATEADD(DAY, -30, CAST(SYSUTCDATETIME() AS DATE)))       AS rejected_30d,
        (SELECT COUNT(*) FROM sri.documents d
         WHERE d.tenant_id = i.tenant_id AND d.status IN ('created','signed','sent','received')) AS pending_now,
        (SELECT COUNT(*) FROM sri.documents d
         WHERE d.tenant_id = i.tenant_id AND d.contingency = 1 AND d.status <> 'authorized')     AS in_contingency,
        (SELECT AVG(CAST(d.transmission_ms AS DECIMAL(10,2))) FROM sri.documents d
         WHERE d.tenant_id = i.tenant_id AND d.authorized_at >= DATEADD(DAY, -7, SYSUTCDATETIME())) AS avg_transmission_ms
FROM sri.issuers i
JOIN dbo.tenants t ON t.id = i.tenant_id
LEFT JOIN sri.certificates c ON c.tenant_id = i.tenant_id AND c.is_active = 1;
GO

CREATE OR ALTER VIEW sri.vw_stuck_documents AS
SELECT  d.id, d.tenant_id, d.access_key, d.document_type, d.status, d.attempts,
        d.issued_at, d.next_retry_at,
        DATEDIFF(MINUTE, d.issued_at, SYSUTCDATETIME()) AS minutes_pending,
        (SELECT TOP 1 m.message FROM sri.document_messages m
         WHERE m.document_id = d.id ORDER BY m.created_at DESC) AS last_message
FROM sri.documents d
WHERE d.status IN ('created','signed','sent','received')
  AND DATEDIFF(MINUTE, d.issued_at, SYSUTCDATETIME()) > 15;
GO

/* ------------------------------------------------------------
   H. AISLAMIENTO Y RETENCION
   ------------------------------------------------------------ */

ALTER SECURITY POLICY sec.tenant_isolation
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON sri.documents,
ADD BLOCK  PREDICATE sec.fn_tenant_predicate(tenant_id) ON sri.documents AFTER INSERT,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON sri.issuers,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON sri.establishments,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON sri.certificates,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON sri.annulment_requests;
GO

INSERT INTO dbo.retention_policies (entity, retention_days, action, legal_basis) VALUES
('sri_documents_xml', 2555, 'archive', 'Archivo obligatorio de comprobantes por 7 anos'),
('sri_transmission_log', 545, 'delete', 'Diagnostico de transmision');
GO

INSERT INTO dbo.metric_definitions (metric_key, name, category, unit, direction, target_value) VALUES
('sri_authorization_rate','Comprobantes autorizados al primer intento','compliance','percent','up',0.99),
('sri_transmission_seconds','Segundos hasta autorizacion del SRI','compliance','seconds','down',10),
('sri_contingency_rate','Comprobantes emitidos en contingencia','compliance','percent','down',0.01);
GO
