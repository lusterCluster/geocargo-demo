import { Controller, Get, ServiceUnavailableException } from '@nestjs/common';
import { InjectQueue } from '@nestjs/bullmq';
import { Queue } from 'bullmq';
import { PrismaService } from '../../common/prisma/prisma.service';
import { Public, SkipRequestTransaction } from '../../common/auth/guards';

@Controller('health')
@Public()
@SkipRequestTransaction()
export class HealthController {
  private readonly startedAt = Date.now();

  constructor(
    private readonly prisma: PrismaService,
    @InjectQueue('notifications') private readonly queue: Queue,
  ) {}

  /** Sonda de vida: solo dice que el proceso responde. */
  @Get()
  live() {
    return { status: 'ok', uptimeSeconds: Math.round((Date.now() - this.startedAt) / 1000) };
  }

  /** Sonda de preparacion: si falla, el balanceador saca la instancia. */
  @Get('ready')
  async ready() {
    const checks: Record<string, { ok: boolean; ms?: number; detail?: string }> = {};

    checks.database = await this.timed(async () => {
      await this.prisma.$queryRaw`SELECT 1`;
    });

    checks.queue = await this.timed(async () => {
      await this.queue.client.then((c) => c.ping());
    });

    checks.rls = await this.timed(async () => {
      const [row] = await this.prisma.$queryRaw<{ is_enabled: boolean }[]>`
        SELECT is_enabled FROM sys.security_policies WHERE name = 'tenant_isolation'`;
      if (!row?.is_enabled) throw new Error('La politica de aislamiento esta apagada');
    });

    const healthy = Object.values(checks).every((c) => c.ok);
    if (!healthy) throw new ServiceUnavailableException({ status: 'degraded', checks });

    return { status: 'ok', checks };
  }

  private async timed(fn: () => Promise<void>): Promise<{ ok: boolean; ms?: number; detail?: string }> {
    const started = Date.now();
    try {
      await fn();
      return { ok: true, ms: Date.now() - started };
    } catch (error) {
      return { ok: false, ms: Date.now() - started, detail: (error as Error).message.slice(0, 120) };
    }
  }
}
