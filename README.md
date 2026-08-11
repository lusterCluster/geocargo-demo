# Gerocargo Suite

SaaS multi-agencia para couriers y servicios de casillero en Latinoamérica.
Una sola bodega física en Miami, varias agencias conviviendo, cada cliente con su
casillero identificado por el prefijo de su agencia.

## Qué incluye

| Módulo | Estado |
|---|---|
| Portal del cliente final | Núcleo listo |
| Consola operativa de agencia | Núcleo listo |
| Panel master multi-agencia | Base de datos y gobernanza listas |
| Recepción compartida en bodega | Listo, con resolución automática de dueño |
| Consolidaciones y guías máster | Listo, con cálculo de margen |
| Cotizador y tarifas por tramos | Listo |
| Facturación electrónica SRI Ecuador | Listo, transmisión en tiempo real |
| Asistente con IA y aprendizaje continuo | Listo |
| App de bodega (Flutter) | Escaneo con cola sin conexión |
| App del cliente (Flutter) | Casillero y dirección |

## Empezar

Lee **[`09_INSTALACION.md`](09_INSTALACION.md)**. Tiene el paso a paso completo.

```bash
cp backend/.env.example backend/.env      # edita lo marcado CAMBIAR
cd infra && docker compose -f docker-compose.dev.yml --env-file ../backend/.env up -d
SQL_PASSWORD='tu-clave' bash scripts/apply-migrations.sh
cd ../backend && npm ci && npm run db:pull && npm run db:generate && npm run start:dev
curl http://localhost:3000/api/v1/health/ready
```

## Estructura

```
db/         12 scripts SQL en orden estricto — 143 tablas, 18 vistas, 20 procedimientos
backend/    NestJS modular + Prisma sobre SQL Server
frontend/   React + Tailwind, sistema de diseño propio
mobile/     Flutter: app de bodega y app del cliente
infra/      Docker, Caddy y respaldos físicos en PowerShell
```

## Documentación

| Archivo | Para qué |
|---|---|
| `09_INSTALACION.md` | Instalar y desplegar, paso a paso |
| `00_PROPUESTA_TECNICA.md` | Arquitectura, stack y decisiones |
| `01_ANALISIS_AZUCOURIERS.md` | El competidor y cómo posicionarse |
| `02_MAPA_DE_DATOS.md` | Qué tabla sostiene cada pantalla |
| `03_PLAN_DESPLIEGUE.md` | Checklist de producción, 13 bloques |
| `04_MEJORAS_Y_SEGURIDAD.md` | Mejoras y auditoría de vulnerabilidades |
| `05_APPS_MOVILES.md` | Publicación en Play Store y App Store |
| `06_MEJORA_CONTINUA_Y_PLAN.md` | Bucles de aprendizaje y plan de desarrollo |
| `07_SEGURIDAD_SRI_ESCALA.md` | Facturación SRI, gobernanza y escala |
| `08_REVISION_TECNICA.md` | 27 hallazgos de la revisión de código |
| `modelo_financiero_gerocargo.xlsx` | Precios, personal y costos laborales Ecuador |

## Reglas que no se negocian

1. **Las agencias solo se crean con `gov.sp_provision_agency`**, con doble aprobación. Cuatro barreras lo protegen; un `INSERT` directo queda registrado con tu login.
2. **Nada de llamadas externas dentro de `TenantSession.run()`.** Una transacción esperando a un tercero agota el pool bajo carga.
3. **La prueba de aislamiento entre agencias detiene el despliegue.** Una sola fila cruzada y no se publica.
4. **El dinero se calcula con `Prisma.Decimal`**, nunca con `Number`.
5. **Los secretos nunca entran al repositorio.** `.env` está en `.gitignore` a propósito.

## Antes de tu primer despliegue

- [ ] `EXEC sec.sp_test_isolation` pasa sin errores
- [ ] `EXEC dbo.sp_validate_database @fail_on_error = 1` sin hallazgos
- [ ] `seedTwoAgencies` implementada en `backend/test/tenant-isolation.e2e-spec.ts`
- [ ] Respaldo completo hecho **y restaurado con éxito**
- [ ] SRI en ambiente de certificación, nunca directo a producción
