USE gerocargo;
GO

INSERT INTO permissions (code, module, description) VALUES
('dashboard.view','core','Ver escritorio'),
('customers.view','customers','Ver clientes'),
('customers.manage','customers','Crear y editar clientes'),
('packages.receive','warehouse','Ingreso rapido de paquetes'),
('packages.view','warehouse','Ver paquetes y recibos'),
('packages.manage','warehouse','Editar, retener y cancelar paquetes'),
('packages.photos','warehouse','Subir fotos y documentos'),
('requests.resolve','warehouse','Resolver solicitudes de reempaque, division y devolucion'),
('consolidations.view','logistics','Ver consolidaciones'),
('consolidations.manage','logistics','Crear y despachar consolidaciones'),
('master_guides.manage','logistics','Gestionar guias master'),
('shipments.manage','logistics','Gestionar envios y entregas'),
('pickups.manage','logistics','Gestionar recogidas'),
('rates.manage','billing','Gestionar tarifas y recargos'),
('invoices.view','billing','Ver facturas'),
('invoices.manage','billing','Emitir y anular facturas'),
('payments.confirm','billing','Confirmar pagos reportados'),
('tickets.manage','support','Gestionar tickets de soporte'),
('reports.view','reports','Ver reportes'),
('settings.manage','core','Configuracion de la agencia'),
('users.manage','core','Gestionar usuarios y roles'),
('platform.tenants','platform','Administrar agencias'),
('platform.billing','platform','Facturacion de la plataforma'),
('platform.impersonate','platform','Ingresar como agencia');
GO

INSERT INTO warehouses (code, name, kind, address_line1, city, state, postal_code, country_code, phone, free_storage_days, storage_fee_per_day)
VALUES ('MIA01', 'Miami Hub', 'origin', '8200 NW 30th Terrace', 'Doral', 'FL', '33122', 'US', '+1 305 555 0110', 30, 0.50);
GO

DECLARE @wh INT = (SELECT id FROM warehouses WHERE code = 'MIA01');

INSERT INTO tenants (code, name, legal_name, locker_prefix, locker_padding, country_code, base_currency, local_currency, timezone)
VALUES ('GERO', 'Gerocargo', 'Gerocargo S. de R.L.', 'GER', 3, 'HN', 'USD', 'HNL', 'America/Tegucigalpa'),
       ('TDMA', 'Tiendamia Express', NULL, 'TDM', 3, 'HN', 'USD', 'HNL', 'America/Tegucigalpa'),
       ('LARB', 'Laarbox', NULL, 'LBX', 3, 'HN', 'USD', 'HNL', 'America/Tegucigalpa');

INSERT INTO tenant_branding (tenant_id, color_primary, color_secondary, color_accent, support_email)
SELECT id, '#FF5A1F', '#101828', '#12B76A', 'soporte@' + LOWER(code) + '.com' FROM tenants;

INSERT INTO tenant_warehouses (tenant_id, warehouse_id, is_default, address_suffix_mask)
SELECT id, @wh, 1, '{locker}' FROM tenants;

INSERT INTO roles (tenant_id, code, name, is_system)
SELECT id, 'agency_admin', 'Administrador de agencia', 1 FROM tenants
UNION ALL SELECT id, 'warehouse_operator', 'Operador de bodega', 1 FROM tenants
UNION ALL SELECT id, 'billing', 'Facturacion', 1 FROM tenants
UNION ALL SELECT id, 'support_agent', 'Agente de soporte', 1 FROM tenants;

INSERT INTO roles (tenant_id, code, name, is_system) VALUES (NULL, 'platform_owner', 'Dueño de plataforma', 1);

INSERT INTO role_permissions (role_id, permission_code)
SELECT r.id, p.code FROM roles r CROSS JOIN permissions p
WHERE r.code IN ('agency_admin') AND p.module <> 'platform';

INSERT INTO role_permissions (role_id, permission_code)
SELECT r.id, p.code FROM roles r CROSS JOIN permissions p
WHERE r.code = 'platform_owner';

INSERT INTO role_permissions (role_id, permission_code)
SELECT r.id, v.code FROM roles r
CROSS APPLY (VALUES ('dashboard.view'),('packages.receive'),('packages.view'),('packages.manage'),('packages.photos'),('requests.resolve'),('consolidations.view'),('consolidations.manage'),('customers.view')) v(code)
WHERE r.code = 'warehouse_operator';

INSERT INTO role_permissions (role_id, permission_code)
SELECT r.id, v.code FROM roles r
CROSS APPLY (VALUES ('dashboard.view'),('invoices.view'),('invoices.manage'),('payments.confirm'),('rates.manage'),('customers.view'),('reports.view')) v(code)
WHERE r.code = 'billing';

INSERT INTO price_lists (tenant_id, code, name, is_default)
SELECT id, 'GENERAL', 'Tarifa general', 1 FROM tenants;

INSERT INTO cities (tenant_id, country_code, name, delivery_fee, transit_days_air, transit_days_sea)
SELECT t.id, 'HN', c.name, c.fee, 4, 25
FROM tenants t
CROSS APPLY (VALUES ('Tegucigalpa', 3.50), ('San Pedro Sula', 3.50), ('La Ceiba', 5.00), ('Choluteca', 6.00)) c(name, fee);

INSERT INTO rates (tenant_id, price_list_id, origin_country, destination_country, mode, weight_from, weight_to, price_per_lb, min_charge, volumetric_divisor)
SELECT pl.tenant_id, pl.id, 'US', 'HN', 'air', b.wf, b.wt, b.ppl, 6.00, 166
FROM price_lists pl
CROSS APPLY (VALUES (0, 5, 4.95), (5, 20, 4.25), (20, 50, 3.75), (50, 100, 3.40), (100, 99999, 2.95)) b(wf, wt, ppl);

INSERT INTO rates (tenant_id, price_list_id, origin_country, destination_country, mode, weight_from, weight_to, price_per_lb, min_charge, volumetric_divisor)
SELECT pl.tenant_id, pl.id, 'US', 'HN', 'sea', b.wf, b.wt, b.ppl, 45.00, 194
FROM price_lists pl
CROSS APPLY (VALUES (0, 100, 1.85), (100, 500, 1.55), (500, 99999, 1.30)) b(wf, wt, ppl);

INSERT INTO surcharges (tenant_id, code, name, calc_type, value, is_optional)
SELECT t.id, s.code, s.name, s.calc, s.val, s.opt
FROM tenants t
CROSS APPLY (VALUES
    ('FUEL', 'Recargo de combustible', 'percent_freight', 0.05, 0),
    ('INSURANCE', 'Seguro de mercancia', 'percent_declared', 0.03, 1),
    ('HANDLING', 'Manejo en bodega', 'flat', 1.50, 0),
    ('CUSTOMS', 'Gestion aduanal', 'flat', 8.00, 0),
    ('OVERWEIGHT', 'Sobrepeso por pieza', 'per_piece', 5.00, 1),
    ('REPACK', 'Reempaque', 'flat', 4.00, 1),
    ('SPLIT', 'Division de paquete', 'flat', 3.00, 1),
    ('RETURN', 'Devolucion a remitente', 'flat', 12.00, 1)
) s(code, name, calc, val, opt);

INSERT INTO payment_methods (tenant_id, code, name, kind, instructions, requires_proof)
SELECT t.id, m.code, m.name, m.kind, m.ins, m.proof
FROM tenants t
CROSS APPLY (VALUES
    ('CASH', 'Efectivo en sucursal', 'cash', 'Pague en cualquiera de nuestras oficinas.', 0),
    ('TRANSFER', 'Transferencia bancaria', 'transfer', 'Realice la transferencia y adjunte el comprobante.', 1),
    ('CARD', 'Tarjeta en linea', 'gateway', 'Pago inmediato con tarjeta de credito o debito.', 0),
    ('WALLET', 'Saldo a favor', 'wallet', 'Se descuenta de su saldo disponible.', 0)
) m(code, name, kind, ins, proof);

INSERT INTO carriers (tenant_id, code, name, kind, tracking_url_mask) VALUES
(NULL, 'AMZN', 'Amazon', 'courier', 'https://track.amazon.com/{tracking}'),
(NULL, 'UPS', 'UPS', 'courier', 'https://www.ups.com/track?tracknum={tracking}'),
(NULL, 'FEDEX', 'FedEx', 'courier', 'https://www.fedex.com/fedextrack/?trknbr={tracking}'),
(NULL, 'USPS', 'USPS', 'courier', 'https://tools.usps.com/go/TrackConfirmAction?tLabels={tracking}'),
(NULL, 'DHL', 'DHL', 'courier', 'https://www.dhl.com/en/express/tracking.html?AWB={tracking}');

INSERT INTO exchange_rates (tenant_id, currency, rate)
SELECT id, 'HNL', 26.90 FROM tenants;
GO

INSERT INTO notification_templates (tenant_id, event_code, channel, locale, subject, body) VALUES
(NULL, 'package.received', 'email', 'es', 'Recibimos tu paquete {receipt_number}', 'Hola {customer_name}, recibimos en Miami tu paquete {tracking_number} con peso de {weight_lb} lb. Ya puedes verlo y subir tu factura en el portal.'),
(NULL, 'package.received', 'whatsapp', 'es', NULL, '{agency_name}: recibimos tu paquete {tracking_number} ({weight_lb} lb). Recibo {receipt_number}. Sube tu factura en {portal_url}'),
(NULL, 'package.invoice_required', 'email', 'es', 'Falta la factura de tu paquete {receipt_number}', 'Para poder embarcar tu paquete necesitamos la factura comercial. Subela desde el portal.'),
(NULL, 'consolidation.shipped', 'whatsapp', 'es', NULL, 'Tu consolidacion {number} salio de Miami. Llegada estimada: {eta}.'),
(NULL, 'consolidation.ready_for_pickup', 'whatsapp', 'es', NULL, 'Tu envio {number} esta listo para retirar en {city}. Total a pagar: {total}.'),
(NULL, 'invoice.issued', 'email', 'es', 'Factura {number} disponible', 'Tu factura {number} por {total} ya esta disponible en el portal.'),
(NULL, 'payment.confirmed', 'email', 'es', 'Pago confirmado', 'Confirmamos tu pago de {amount}. Gracias.');
GO
