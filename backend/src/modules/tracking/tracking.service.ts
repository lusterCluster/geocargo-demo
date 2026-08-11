import { Injectable } from '@nestjs/common';
import { PrismaService } from '../../common/prisma/prisma.service';
import { RequestContextStore } from '../../common/context/request-context';

type TrackableEntity = 'package' | 'consolidation' | 'shipment' | 'master_guide' | 'pickup';

interface RecordOptions {
  description?: string;
  location?: string;
  isPublic?: boolean;
  occurredAt?: Date;
}

@Injectable()
export class TrackingService {
  constructor(private readonly prisma: PrismaService) {}

  async record(entityType: TrackableEntity, entityId: string, statusCode: string, title: string, options: RecordOptions = {}) {
    return this.prisma.trackingEvent.create({
      data: {
        tenantId: RequestContextStore.requireTenantId(),
        entityType,
        entityId,
        statusCode,
        title,
        description: options.description,
        location: options.location,
        isPublic: options.isPublic ?? true,
        occurredAt: options.occurredAt ?? new Date(),
        createdBy: RequestContextStore.get()?.userId,
      },
    });
  }

  async timeline(entityType: TrackableEntity, entityId: string, publicOnly = true) {
    return this.prisma.trackingEvent.findMany({
      where: { entityType, entityId, ...(publicOnly ? { isPublic: true } : {}) },
      orderBy: { occurredAt: 'desc' },
    });
  }

  async publicLookup(code: string) {
    const tenantId = RequestContextStore.requireTenantId();
    const normalized = code.trim().toUpperCase();

    const consolidation = await this.prisma.consolidation.findFirst({
      where: { tenantId, number: normalized },
      select: { id: true, number: true, status: true, mode: true, pieces: true, weightLb: true },
    });
    if (consolidation) {
      return { type: 'consolidation', reference: consolidation, events: await this.timeline('consolidation', consolidation.id) };
    }

    const pkg = await this.prisma.package.findFirst({
      where: { tenantId, OR: [{ receiptNumber: normalized }, { trackingNumber: normalized }] },
      select: { id: true, receiptNumber: true, trackingNumber: true, status: true, weightLb: true },
    });
    if (pkg) {
      return { type: 'package', reference: pkg, events: await this.timeline('package', pkg.id) };
    }

    return null;
  }
}
