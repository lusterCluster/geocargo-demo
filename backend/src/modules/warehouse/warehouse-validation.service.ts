import { Injectable } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { PrismaService } from '../../common/prisma/prisma.service';
import { RequestContextStore } from '../../common/context/request-context';

export interface ValidationFinding {
  code: string;
  severity: 'info' | 'warn' | 'error' | 'critical';
  message: string;
  count: number;
  sample?: string;
}

export interface PackageCheck {
  blocking: ValidationFinding[];
  warnings: ValidationFinding[];
  canConsolidate: boolean;
}

const MIN_PHOTOS = 2;
const MAX_DECLARED_WITHOUT_INVOICE = 100;

@Injectable()
export class WarehouseValidationService {
  constructor(private readonly prisma: PrismaService) {}

  /** Se ejecuta antes de empacar o consolidar. Detiene lo que no debe salir. */
  async checkPackage(packageId: string): Promise<PackageCheck> {
    const pkg = await this.prisma.db.package.findFirstOrThrow({
      where: { id: packageId },
      include: {
        packageMedia: { select: { mediaType: true } },
        packageComplianceFlags: { where: { clearedAt: null }, include: { restrictedItem: true } },
        customer: { select: { documentNumber: true, lockerCode: true } },
      },
    });

    const blocking: ValidationFinding[] = [];
    const warnings: ValidationFinding[] = [];

    const photos = pkg.packageMedia.filter((m) => m.mediaType === 'photo').length;
    if (photos < MIN_PHOTOS) {
      warnings.push({
        code: 'photos_missing',
        severity: 'warn',
        message: `Faltan fotos: hay ${photos} de ${MIN_PHOTOS} requeridas`,
        count: MIN_PHOTOS - photos,
      });
    }

    if (Number(pkg.weightLb) <= 0) {
      blocking.push({ code: 'no_weight', severity: 'error', message: 'El paquete no tiene peso registrado', count: 1 });
    }

    if (!pkg.customerId) {
      blocking.push({ code: 'no_owner', severity: 'critical', message: 'El paquete no tiene dueño asignado', count: 1 });
    }

    if (!pkg.hasInvoice && Number(pkg.declaredValue) > MAX_DECLARED_WITHOUT_INVOICE) {
      blocking.push({
        code: 'invoice_required',
        severity: 'error',
        message: `Sobre ${MAX_DECLARED_WITHOUT_INVOICE} dólares se exige factura comercial`,
        count: 1,
      });
    }

    for (const flag of pkg.packageComplianceFlags) {
      const finding: ValidationFinding = {
        code: `compliance_${flag.restrictedItem?.category ?? 'general'}`,
        severity: flag.severity === 'block' ? 'critical' : 'warn',
        message: flag.detail ?? flag.restrictedItem?.note ?? 'Restricción aduanal sin resolver',
        count: 1,
      };
      (flag.severity === 'block' ? blocking : warnings).push(finding);
    }

    const volumetric = pkg.volumetricLb ? Number(pkg.volumetricLb) : 0;
    if (volumetric > Number(pkg.weightLb) * 4 && Number(pkg.weightLb) > 0) {
      warnings.push({
        code: 'volumetric_suspicious',
        severity: 'warn',
        message: 'El peso volumétrico cuadruplica al real: verifica las medidas',
        count: 1,
      });
    }

    if (!pkg.locationId && !pkg.locationBin) {
      warnings.push({ code: 'no_location', severity: 'warn', message: 'Sin ubicación asignada en el almacén', count: 1 });
    }

    if (!pkg.customer?.documentNumber && Number(pkg.declaredValue) > 50) {
      warnings.push({
        code: 'customer_tax_id_missing',
        severity: 'warn',
        message: 'El cliente no tiene cédula o RUC: la factura electrónica va a fallar',
        count: 1,
      });
    }

    return { blocking, warnings, canConsolidate: blocking.length === 0 };
  }

  /** Detecta contenido restringido por descripción al momento de recibir. */
  async screenContent(packageId: string, description: string, destinationCountry: string): Promise<ValidationFinding[]> {
    const tenantId = RequestContextStore.requireTenantId();
    const normalized = description.toLowerCase();

    const rules = await this.prisma.restrictedItem.findMany({
      where: { isActive: true, countryCode: destinationCountry, OR: [{ tenantId }, { tenantId: null }] },
    });

    const findings: ValidationFinding[] = [];

    for (const rule of rules) {
      const keywords = rule.keywords.split(',').map((k) => k.trim().toLowerCase()).filter(Boolean);
      const hit = keywords.find((keyword) => keyword.length > 2 && normalized.includes(keyword));
      if (!hit) continue;

      const severity = rule.action === 'block' ? 'critical' : rule.action === 'hold' ? 'error' : 'warn';

      await this.prisma.packageComplianceFlag.create({
        data: {
          packageId,
          restrictedItemId: rule.id,
          severity: rule.action === 'block' ? 'block' : rule.action === 'hold' ? 'warn' : 'info',
          detail: `${rule.category}: coincidencia con "${hit}". ${rule.note ?? ''}`.slice(0, 390),
        },
      });

      findings.push({
        code: `restricted_${rule.category}`,
        severity,
        message: `${rule.category} — ${rule.note ?? 'Revisar antes de embarcar'}`,
        count: 1,
      });

      if (rule.action === 'block' || rule.action === 'hold') {
        await this.prisma.db.package.update({
          where: { id: packageId },
          data: { status: 'on_hold', holdReason: rule.category, requiresReview: true },
        });
      }
    }

    return findings;
  }

  /** Panorama de la bodega para el supervisor, con lo que exige acción hoy. */
  async auditWarehouse(warehouseId: number): Promise<ValidationFinding[]> {
    const rows = await this.prisma.$queryRaw<
      { check_code: string; severity: string; affected_rows: number; detail: string; sample_id: string | null }[]
    >`EXEC dbo.sp_validate_warehouse @warehouse_id = ${warehouseId}`;

    return rows.map((row) => ({
      code: row.check_code,
      severity: row.severity as ValidationFinding['severity'],
      message: row.detail,
      count: row.affected_rows,
      sample: row.sample_id ?? undefined,
    }));
  }

  @Cron('0 0 7 * * *')
  async dailyAudit(): Promise<void> {
    const warehouses = await this.prisma.warehouse.findMany({ where: { isActive: true }, select: { id: true, code: true } });

    for (const warehouse of warehouses) {
      const findings = await this.auditWarehouse(warehouse.id);
      const serious = findings.filter((f) => f.severity === 'critical' || f.severity === 'error');

      if (serious.length > 0) {
        await this.prisma.securityEvent.create({
          data: {
            eventCode: 'warehouse_audit_findings',
            severity: 'warn',
            detail: `${warehouse.code}: ${serious.map((f) => `${f.code} (${f.count})`).join(', ')}`.slice(0, 590),
          },
        });
      }
    }
  }
}
