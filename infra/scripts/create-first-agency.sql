/* Alta de la primera agencia real.
   Se ejecuta como dbo, nunca desde la aplicacion.
   Reemplaza los valores antes de correrlo. */

USE gerocargo;
GO

DECLARE @platform_user UNIQUEIDENTIFIER;
DECLARE @approver      UNIQUEIDENTIFIER;
DECLARE @request       UNIQUEIDENTIFIER;
DECLARE @tenant        UNIQUEIDENTIFIER;
DECLARE @warehouse     INT = (SELECT id FROM warehouses WHERE code = 'MIA01');

/* 1. Dos usuarios de plataforma distintos: quien solicita y quien aprueba */
INSERT INTO users (tenant_id, email, password_hash, full_name, scope, status, email_verified_at)
VALUES (NULL, 'isaac@gerocargo.com', '$argon2id$PENDIENTE', 'Isaac', 'platform', 'active', SYSUTCDATETIME());
SET @platform_user = (SELECT id FROM users WHERE email = 'isaac@gerocargo.com');

INSERT INTO users (tenant_id, email, password_hash, full_name, scope, status, email_verified_at)
VALUES (NULL, 'socio@gerocargo.com', '$argon2id$PENDIENTE', 'Segundo aprobador', 'platform', 'active', SYSUTCDATETIME());
SET @approver = (SELECT id FROM users WHERE email = 'socio@gerocargo.com');

/* 2. Solicitud */
EXEC gov.sp_request_agency
    @agency_code   = 'GERO',
    @agency_name   = N'Gerocargo',
    @legal_name    = N'Gerocargo S.A.',
    @tax_id        = '1791234567001',
    @locker_prefix = 'GER',
    @country_code  = 'EC',
    @plan_code     = 'growth',
    @warehouse_id  = @warehouse,
    @contact_name  = N'Isaac',
    @contact_email = 'isaac@gerocargo.com',
    @requested_by  = @platform_user,
    @request_id    = @request OUTPUT;

/* 3. Requisitos previos a la aprobacion */
UPDATE gov.provisioning_requests
    SET contract_signed = 1, kyc_verified = 1, kyc_notes = N'RUC verificado en el SRI'
WHERE id = @request;

/* 4. Aprobacion por la segunda persona */
EXEC gov.sp_provision_agency
    @request_id  = @request,
    @approved_by = @approver,
    @tenant_id   = @tenant OUTPUT;

SELECT @tenant AS tenant_id, code, name, locker_prefix, status FROM tenants WHERE id = @tenant;
GO
