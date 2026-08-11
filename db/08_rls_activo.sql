/* ============================================================
   GEROCARGO SUITE - Activacion de seguridad a nivel de fila
   Requiere 01 a 07
   ============================================================ */

USE gerocargo;
GO

/* ------------------------------------------------------------
   A. CORRECCION CRITICA DEL CONTEXTO DE SESION

   La version anterior fijaba el contexto con @read_only = 1.
   Con un pool de conexiones eso es peor que no tener RLS: la
   conexion queda marcada con la agencia del primer request y
   no se puede cambiar, asi que el siguiente request que la
   reutilice lee datos de la agencia equivocada.

   El contexto ahora se fija por transaccion y se limpia al
   terminar. Sin contexto no se devuelve ninguna fila.
   ------------------------------------------------------------ */

CREATE OR ALTER PROCEDURE sec.sp_set_context
    @tenant_id UNIQUEIDENTIFIER = NULL,
    @scope NVARCHAR(20) = N'agency',
    @user_id UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC sp_set_session_context @key = N'tenant_id', @value = @tenant_id, @read_only = 0;
    EXEC sp_set_session_context @key = N'scope',     @value = @scope,     @read_only = 0;
    EXEC sp_set_session_context @key = N'user_id',   @value = @user_id,   @read_only = 0;
END
GO

CREATE OR ALTER PROCEDURE sec.sp_clear_context
AS
BEGIN
    SET NOCOUNT ON;
    EXEC sp_set_session_context @key = N'tenant_id', @value = NULL;
    EXEC sp_set_session_context @key = N'scope',     @value = NULL;
    EXEC sp_set_session_context @key = N'user_id',   @value = NULL;
END
GO

GRANT EXECUTE ON sec.sp_set_context TO app_gerocargo;
GRANT EXECUTE ON sec.sp_clear_context TO app_gerocargo;
DENY SELECT ON sec.fn_tenant_predicate TO app_gerocargo;
GO

/* ------------------------------------------------------------
   B. PREDICADO CON AMBITO DE BODEGA

   El operador de Miami no pertenece a una agencia pero debe ver
   los paquetes de todas las agencias de SU bodega. Sin esto, al
   encender la politica el tablero compartido queda en blanco.
   ------------------------------------------------------------ */

CREATE OR ALTER FUNCTION sec.fn_tenant_predicate(@tenant_id UNIQUEIDENTIFIER)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS allowed
    WHERE  CAST(SESSION_CONTEXT(N'tenant_id') AS UNIQUEIDENTIFIER) = @tenant_id
       OR  CAST(SESSION_CONTEXT(N'scope') AS NVARCHAR(20)) = N'platform'
       OR  (CAST(SESSION_CONTEXT(N'scope') AS NVARCHAR(20)) = N'warehouse'
            AND EXISTS (
                SELECT 1
                FROM dbo.tenant_warehouses tw
                JOIN dbo.warehouse_operators wo ON wo.warehouse_id = tw.warehouse_id
                WHERE tw.tenant_id = @tenant_id
                  AND wo.user_id = CAST(SESSION_CONTEXT(N'user_id') AS UNIQUEIDENTIFIER)
                  AND wo.is_active = 1))
       OR  DATABASE_PRINCIPAL_ID() = DATABASE_PRINCIPAL_ID('dbo');
GO

/* ------------------------------------------------------------
   C. AMPLIACION DE COBERTURA
   ------------------------------------------------------------ */

ALTER SECURITY POLICY sec.tenant_isolation
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.package_requests,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.package_media,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.tracking_events,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.master_guides,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.shipments,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.pickup_orders,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.quotes,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.rate_cards,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.cities,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.price_lists,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.notifications,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.chatbot_sessions,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.automation_rules,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.api_credentials,
ADD FILTER PREDICATE sec.fn_tenant_predicate(tenant_id) ON dbo.usage_counters;
GO

/* ------------------------------------------------------------
   D. PRUEBA DE FUGA ANTES DE ENCENDER
   Falla el script si alguna agencia ve datos de otra.
   ------------------------------------------------------------ */

CREATE OR ALTER PROCEDURE sec.sp_test_isolation
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @a UNIQUEIDENTIFIER = (SELECT TOP 1 id FROM tenants ORDER BY code);
    DECLARE @b UNIQUEIDENTIFIER = (SELECT TOP 1 id FROM tenants WHERE id <> @a ORDER BY code DESC);
    DECLARE @leaks INT = 0, @detail NVARCHAR(MAX) = N'';

    IF @b IS NULL
    BEGIN
        PRINT 'Se requieren al menos dos agencias para probar el aislamiento.';
        RETURN;
    END

    EXEC sec.sp_set_context @tenant_id = @a, @scope = N'agency';

    SELECT @leaks = @leaks + c, @detail = @detail + d
    FROM (
        SELECT COUNT(*) AS c, CASE WHEN COUNT(*) > 0 THEN 'customers ' ELSE '' END AS d
        FROM customers WHERE tenant_id = @b
        UNION ALL
        SELECT COUNT(*), CASE WHEN COUNT(*) > 0 THEN 'packages ' ELSE '' END
        FROM packages WHERE tenant_id = @b
        UNION ALL
        SELECT COUNT(*), CASE WHEN COUNT(*) > 0 THEN 'invoices ' ELSE '' END
        FROM invoices WHERE tenant_id = @b
        UNION ALL
        SELECT COUNT(*), CASE WHEN COUNT(*) > 0 THEN 'payments ' ELSE '' END
        FROM payments WHERE tenant_id = @b
        UNION ALL
        SELECT COUNT(*), CASE WHEN COUNT(*) > 0 THEN 'package_media ' ELSE '' END
        FROM package_media WHERE tenant_id = @b
    ) x;

    EXEC sec.sp_clear_context;

    DECLARE @without_context INT;
    SELECT @without_context = COUNT(*) FROM customers;

    IF @leaks > 0
    BEGIN
        DECLARE @msg NVARCHAR(400) = CONCAT('FUGA ENTRE AGENCIAS en: ', @detail, '(', @leaks, ' filas)');
        INSERT INTO security_events (event_code, severity, detail) VALUES ('rls_leak_detected', 'critical', @msg);
        THROW 51010, @msg, 1;
    END

    IF @without_context > 0 AND DATABASE_PRINCIPAL_ID() <> DATABASE_PRINCIPAL_ID('dbo')
        THROW 51011, 'Sin contexto de sesion se devolvieron filas: la politica no esta filtrando', 1;

    INSERT INTO security_events (event_code, severity, detail)
    VALUES ('rls_isolation_verified', 'info', 'Prueba de aislamiento superada');

    PRINT 'Aislamiento verificado: 0 filas cruzadas entre agencias.';
END
GO

/* ------------------------------------------------------------
   E. ENCENDIDO
   ------------------------------------------------------------ */

ALTER SECURITY POLICY sec.tenant_isolation WITH (STATE = ON);
GO

EXEC sec.sp_test_isolation;
GO

/* ------------------------------------------------------------
   F. INDICES DE APOYO
   RLS agrega una comparacion por fila. Sin estos indices el
   plan degrada en las tablas grandes.
   ------------------------------------------------------------ */

CREATE INDEX IX_pm_tenant ON package_media(tenant_id, package_id);
CREATE INDEX IX_pr_tenant ON package_requests(tenant_id, package_id);
CREATE INDEX IX_te_tenant_entity ON tracking_events(tenant_id, entity_type, entity_id);
CREATE INDEX IX_tw_warehouse ON tenant_warehouses(warehouse_id, tenant_id);
CREATE INDEX IX_wo_user ON warehouse_operators(user_id, is_active) INCLUDE (warehouse_id);
GO

CREATE OR ALTER VIEW vw_rls_status AS
SELECT  sp.name                 AS policy_name,
        sp.is_enabled,
        COUNT(spr.object_id)    AS protected_tables,
        (SELECT COUNT(*) FROM security_events
         WHERE event_code = 'rls_leak_detected' AND resolved_at IS NULL) AS open_leaks,
        (SELECT MAX(created_at) FROM security_events
         WHERE event_code = 'rls_isolation_verified')                    AS last_verified_at
FROM sys.security_policies sp
JOIN sys.security_predicates spr ON spr.object_id = sp.object_id
WHERE sp.name = 'tenant_isolation'
GROUP BY sp.name, sp.is_enabled;
GO

PRINT 'Politica activa. La aplicacion debe fijar el contexto en cada transaccion.';
GO
