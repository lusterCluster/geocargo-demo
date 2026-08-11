import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { PrismaService } from '../src/common/prisma/prisma.service';

/**
 * Barrera de despliegue: si una sola de estas pruebas falla, no se publica.
 * Verifica que un token de la agencia A no alcance ningun recurso de la B.
 */
describe('Aislamiento entre agencias', () => {
  let app: INestApplication;
  let prisma: PrismaService;

  let tokenA: string;
  let tokenB: string;
  let resourcesB: { packageId: string; invoiceId: string; customerId: string; consolidationId: string };

  beforeAll(async () => {
    const moduleRef = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = moduleRef.createNestApplication();
    await app.init();
    prisma = app.get(PrismaService);

    const seed = await seedTwoAgencies(prisma);
    tokenA = seed.tokenA;
    tokenB = seed.tokenB;
    resourcesB = seed.resourcesB;
  });

  afterAll(async () => {
    await app.close();
  });

  const forbiddenRoutes = () => [
    `/api/v1/portal/packages/${resourcesB.packageId}/media`,
    `/api/v1/warehouse/packages/${resourcesB.packageId}`,
    `/api/v1/invoices/${resourcesB.invoiceId}`,
    `/api/v1/customers/${resourcesB.customerId}`,
    `/api/v1/consolidations/${resourcesB.consolidationId}`,
  ];

  it.each(forbiddenRoutes())('niega el acceso de la agencia A a %s', async (route) => {
    const res = await request(app.getHttpServer())
      .get(route)
      .set('authorization', `Bearer ${tokenA}`)
      .set('x-tenant', 'AGA');

    expect([403, 404]).toContain(res.status);
    expect(JSON.stringify(res.body)).not.toContain(resourcesB.customerId);
  });

  it('no permite escribir sobre recursos de otra agencia', async () => {
    const res = await request(app.getHttpServer())
      .post(`/api/v1/portal/packages/${resourcesB.packageId}/requests`)
      .set('authorization', `Bearer ${tokenA}`)
      .set('x-tenant', 'AGA')
      .send({ type: 'repack' });

    expect([403, 404]).toContain(res.status);
  });

  it('no filtra datos ajenos por el buscador', async () => {
    const res = await request(app.getHttpServer())
      .get('/api/v1/customers?search=')
      .set('authorization', `Bearer ${tokenA}`)
      .set('x-tenant', 'AGA');

    const body = JSON.stringify(res.body ?? {});
    expect(body).not.toContain('AGB');
    expect(body).not.toContain(resourcesB.customerId);
  });

  it('no permite que un token de A se use con la cabecera de B', async () => {
    const res = await request(app.getHttpServer())
      .get('/api/v1/portal/me')
      .set('authorization', `Bearer ${tokenA}`)
      .set('x-tenant', 'AGB');

    expect(res.status).toBe(403);
  });

  it('la politica de filas devuelve cero filas sin contexto de sesion', async () => {
    const rows = await prisma.$queryRaw<{ total: number }[]>`
      EXEC sec.sp_clear_context;
      SELECT COUNT(*) AS total FROM customers;`;

    expect(Number(rows[0]?.total ?? 0)).toBe(0);
  });

  it('el asistente no responde con datos de otra agencia', async () => {
    const res = await request(app.getHttpServer())
      .post('/api/v1/chatbot/ask')
      .set('authorization', `Bearer ${tokenA}`)
      .set('x-tenant', 'AGA')
      .send({ message: `Busca el paquete del cliente ${resourcesB.customerId}`, audience: 'staff' });

    expect(JSON.stringify(res.body)).not.toContain(resourcesB.packageId);
  });

  it('la clave de idempotencia de una agencia no devuelve la respuesta de otra', async () => {
    const key = 'prueba-idempotencia-compartida';

    await request(app.getHttpServer())
      .post('/api/v1/portal/pre-alerts')
      .set('authorization', `Bearer ${tokenB}`)
      .set('x-tenant', 'AGB')
      .set('idempotency-key', key)
      .send({ trackingNumber: 'TESTB12345' });

    const res = await request(app.getHttpServer())
      .post('/api/v1/portal/pre-alerts')
      .set('authorization', `Bearer ${tokenA}`)
      .set('x-tenant', 'AGA')
      .set('idempotency-key', key)
      .send({ trackingNumber: 'TESTA12345' });

    expect(JSON.stringify(res.body)).not.toContain('TESTB12345');
  });
});

async function seedTwoAgencies(prisma: PrismaService): Promise<{
  tokenA: string;
  tokenB: string;
  resourcesB: { packageId: string; invoiceId: string; customerId: string; consolidationId: string };
}> {
  throw new Error('Implementar con datos de prueba aislados antes de habilitar la barrera');
}
