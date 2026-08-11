# Modelo de datos

El origen de verdad son los scripts SQL de `db/`, no este esquema.
Los modelos se generan por introspección:

```bash
npm run db:pull       # lee las 143 tablas de SQL Server
npm run db:generate   # genera el cliente tipado
```

`prisma-case-format` traduce `warehouse_receipts` a `WarehouseReceipt` y
`locker_code` a `lockerCode`, manteniendo los `@map` hacia los nombres reales.

**No se usan migraciones de Prisma.** Los cambios de esquema viajan como scripts
SQL versionados en `db/`, aplicados con `infra/scripts/apply-migrations.sh`,
que registra la versión en `dbo.schema_migrations`.

El esquema necesita `schemas = ["dbo", "sri", "gov", "sec"]`. Sin esa línea,
la introspección no encuentra las tablas de facturación ni de gobernanza.
