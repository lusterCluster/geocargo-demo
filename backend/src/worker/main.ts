import { NestFactory } from '@nestjs/core';
import { Logger } from '@nestjs/common';
import { Worker } from 'bullmq';
import { AppModule } from '../app.module';
import { SriService } from '../modules/sri/sri.service';
import { NotificationsService } from '../modules/notifications/notifications.service';
import { RequestContextStore } from '../common/context/request-context';
import { randomUUID } from 'node:crypto';

const CONNECTION = {
  host: process.env.REDIS_HOST ?? 'redis',
  port: Number(process.env.REDIS_PORT ?? 6379),
};

async function bootstrap(): Promise<void> {
  const logger = new Logger('Worker');
  const app = await NestFactory.createApplicationContext(AppModule, { bufferLogs: false });
  const sri = app.get(SriService);

  const workers: Worker[] = [];

  workers.push(
    new Worker(
      'sri',
      async (job) => {
        const { documentId } = job.data as { documentId: string };
        return runWithContext(() => sri.transmit(documentId));
      },
      { connection: CONNECTION, concurrency: 8, limiter: { max: 30, duration: 1000 } },
    ),
  );

  workers.push(
    new Worker(
      'notifications',
      async (job) => {
        logger.log(`Enviando notificacion ${job.id}`);
      },
      { connection: CONNECTION, concurrency: 20 },
    ),
  );

  for (const worker of workers) {
    worker.on('failed', (job, error) => logger.error(`${worker.name} ${job?.id}: ${error.message}`));
    worker.on('stalled', (jobId) => logger.warn(`${worker.name} ${jobId} quedo trabado`));
  }

  const shutdown = async (signal: string): Promise<void> => {
    logger.log(`${signal} recibido, cerrando trabajadores`);
    await Promise.all(workers.map((w) => w.close()));
    await app.close();
    process.exit(0);
  };

  process.on('SIGTERM', () => void shutdown('SIGTERM'));
  process.on('SIGINT', () => void shutdown('SIGINT'));

  logger.log(`Trabajador activo con ${workers.length} colas`);
}

function runWithContext<T>(fn: () => Promise<T>): Promise<T> {
  return RequestContextStore.run(
    {
      requestId: randomUUID(),
      tenantId: null,
      userId: null,
      customerId: null,
      scope: 'platform',
      permissions: [],
    },
    fn,
  );
}

void bootstrap();
