# Gerocargo Suite - Frontend

Tres aplicaciones sobre un mismo design system y un mismo cliente HTTP.

```
apps/
  portal/        Next.js 15 (App Router)   -> portal del cliente final (mi.<agencia>.com)
  console/       Vite + React 19 + TS      -> consola operativa de la agencia (app.<agencia>.com)
  platform/      Vite + React 19 + TS      -> panel master multi-agencia (admin.gerocargo.com)
packages/
  ui/            design system (shadcn/ui + Tailwind v4 + tokens por agencia)
  api-client/    cliente tipado generado desde el OpenAPI de la API
  i18n/          es / en
mobile/          Flutter 3.3x
  app_cliente/   casillero, pre-alertas, fotos, pagos, push
  app_bodega/    escaneo continuo, camara, pesaje por bluetooth, modo offline
```

## Reglas del cliente HTTP

- Toda peticion lleva `x-tenant` (codigo de agencia) resuelto del subdominio o del selector del panel master.
- El access token vive en memoria; el refresh token en cookie `httpOnly` `SameSite=Lax`.
- Reintento unico y transparente ante 401 contra `/auth/refresh`.

## Tematizacion por agencia

El backend expone `GET /api/v1/tenant/branding` sin autenticacion. El resultado se inyecta como
variables CSS en `:root` (`--brand-primary`, `--brand-secondary`, `--brand-accent`) y Tailwind las
consume vía `bg-[var(--brand-primary)]`. Una sola build sirve a todas las agencias.

## Pantallas por aplicacion

| Portal cliente | Consola de agencia | Panel master |
|---|---|---|
| Registro y casillero asignado | Escritorio con KPIs | Alta de agencias y prefijos |
| Mi direccion en Miami (copiar) | Ingreso rapido por escaneo | Uso por agencia (paquetes, storage, usuarios) |
| Pre-alertas | Recepcion / entrega en destino | Facturacion del SaaS y estado de cobro |
| Mis paquetes + fotos + facturas | Bodega e inventario | Suplantacion con auditoria |
| Reempaque / division / devolucion | Consolidaciones y etiquetas | Tarifas y bodegas globales |
| Consolidar y solicitar envio | Guias master y manifiestos | Salud de colas e integraciones |
| Cotizador | Cotizador y tarifas | Plantillas de notificacion base |
| Facturas, pagos y saldo | Facturas, pagos y cobranza | |
| Tickets y notificaciones | Tickets, clientes, destinatarios | |
