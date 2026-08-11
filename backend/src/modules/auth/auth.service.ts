import { BadRequestException, Injectable, UnauthorizedException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { createHash, randomBytes } from 'node:crypto';
import { PrismaService } from '../../common/prisma/prisma.service';
import { TenantSession } from '../../common/prisma/tenant-session';
import { RequestContextStore } from '../../common/context/request-context';
import { NotificationsService } from '../notifications/notifications.service';
import { PasswordService } from '../../common/security/password.service';

interface TokenPair {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
}

export interface RegisterCustomerDto {
  firstName: string;
  lastName: string;
  email: string;
  phone?: string;
  documentNumber?: string;
  password: string;
  countryCode?: string;
  city?: string;
  address?: string;
  referralCode?: string;
}

@Injectable()
export class AuthService {
  private readonly accessTtl = 900;
  private readonly refreshTtlDays = 30;

  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantSession: TenantSession,
    private readonly jwt: JwtService,
    private readonly notifications: NotificationsService,
    private readonly passwords: PasswordService,
  ) {}

  async registerCustomer(tenantId: string, dto: RegisterCustomerDto) {
    const email = dto.email.trim().toLowerCase();

    const existing = await this.prisma.user.findFirst({ where: { tenantId, email } });
    if (existing) throw new BadRequestException('Ya existe una cuenta con este correo');

    const passwordHash = await this.passwords.hash(dto.password, { email, name: `${dto.firstName} ${dto.lastName}` });
    const { lockerCode, lockerSeq } = await this.prisma.nextLocker(tenantId);

    const referrer = dto.referralCode
      ? await this.prisma.customer.findFirst({ where: { tenantId, lockerCode: dto.referralCode.toUpperCase() } })
      : null;

    const result = await this.tenantSession.run(async (tx) => {
      const user = await tx.user.create({
        data: {
          tenantId,
          email,
          passwordHash,
          fullName: `${dto.firstName} ${dto.lastName}`.trim(),
          phone: dto.phone,
          scope: 'customer',
          status: 'active',
        },
      });

      const defaultList = await tx.priceList.findFirst({ where: { tenantId, isDefault: true } });

      const customer = await tx.customer.create({
        data: {
          tenantId,
          userId: user.id,
          lockerCode,
          lockerSeq,
          firstName: dto.firstName,
          lastName: dto.lastName,
          email,
          phone: dto.phone,
          whatsapp: dto.phone,
          documentNumber: dto.documentNumber,
          countryCode: dto.countryCode,
          city: dto.city,
          address: dto.address,
          priceListId: defaultList?.id ?? null,
          referredBy: referrer?.id ?? null,
        },
      });

      return { user, customer };
    });

    const shippingAddress = await this.buildShippingAddress(tenantId, result.customer.lockerCode, result.customer);
    await this.notifications.dispatch(tenantId, 'customer.welcome', {
      customerId: result.customer.id,
      variables: { locker: lockerCode, address: shippingAddress.formatted },
    });

    return {
      customer: {
        id: result.customer.id,
        lockerCode: result.customer.lockerCode,
        fullName: `${dto.firstName} ${dto.lastName}`,
      },
      shippingAddress,
      tokens: await this.issueTokens(result.user.id, tenantId, 'customer', result.customer.id),
    };
  }

  async login(tenantId: string | null, email: string, password: string, scope: 'agency' | 'customer' | 'platform') {
    const user = await this.prisma.user.findFirst({
      where: { tenantId, email: email.trim().toLowerCase(), scope },
      include: { customers: true },
    });

    if (!user || !user.passwordHash) throw new UnauthorizedException('Credenciales invalidas');
    if (user.lockedUntil && user.lockedUntil > new Date()) throw new UnauthorizedException('Cuenta bloqueada temporalmente');
    if (user.status !== 'active') throw new UnauthorizedException('Cuenta inactiva');

    const valid = await this.passwords.verify(user.passwordHash, password);
    if (!valid) {
      const attempts = user.failedAttempts + 1;
      await this.prisma.user.update({
        where: { id: user.id },
        data: {
          failedAttempts: attempts,
          lockedUntil: attempts >= 5 ? new Date(Date.now() + 15 * 60_000) : null,
        },
      });
      throw new UnauthorizedException('Credenciales invalidas');
    }

    await this.prisma.user.update({
      where: { id: user.id },
      data: { failedAttempts: 0, lockedUntil: null, lastLoginAt: new Date() },
    });

    return this.issueTokens(user.id, user.tenantId, scope, user.customers[0]?.id ?? null);
  }

  async refresh(rawToken: string): Promise<TokenPair> {
    const hash = createHash('sha256').update(rawToken).digest('hex');
    const stored = await this.prisma.refreshToken.findUnique({ where: { tokenHash: hash }, include: { user: true } });

    if (!stored) throw new UnauthorizedException('Sesion expirada');

    if (stored.revokedAt) {
      await this.prisma.refreshToken.updateMany({
        where: { userId: stored.userId, revokedAt: null },
        data: { revokedAt: new Date() },
      });
      await this.prisma.audit('refresh_token_reuse', 'user', stored.userId, null, { tokenId: Number(stored.id) });
      throw new UnauthorizedException('Sesion invalidada por seguridad, vuelve a iniciar sesion');
    }

    if (stored.expiresAt < new Date()) throw new UnauthorizedException('Sesion expirada');

    await this.prisma.refreshToken.update({ where: { id: stored.id }, data: { revokedAt: new Date() } });

    const customer = await this.prisma.customer.findFirst({ where: { userId: stored.userId } });
    return this.issueTokens(stored.userId, stored.user.tenantId, stored.user.scope as never, customer?.id ?? null);
  }

  async logout(rawToken: string): Promise<void> {
    const hash = createHash('sha256').update(rawToken).digest('hex');
    await this.prisma.refreshToken.updateMany({ where: { tokenHash: hash }, data: { revokedAt: new Date() } });
  }

  async buildShippingAddress(tenantId: string, lockerCode: string, customer: { firstName: string; lastName: string | null }) {
    const link = await this.prisma.tenantWarehouse.findFirst({
      where: { tenantId, isDefault: true },
      include: { warehouse: true },
    });
    if (!link) throw new BadRequestException('La agencia no tiene bodega asignada');

    const wh = link.warehouse;
    const suffix = link.addressSuffixMask.replace('{locker}', lockerCode);

    return {
      name: `${customer.firstName} ${customer.lastName ?? ''}`.trim(),
      line1: wh.addressLine1,
      line2: suffix,
      city: wh.city,
      state: wh.state,
      postalCode: wh.postalCode,
      country: wh.countryCode,
      phone: wh.phone,
      formatted: [
        `${customer.firstName} ${customer.lastName ?? ''}`.trim(),
        `${wh.addressLine1} - ${suffix}`,
        `${wh.city}, ${wh.state} ${wh.postalCode}`,
        wh.countryCode === 'US' ? 'United States' : wh.countryCode,
        wh.phone,
      ]
        .filter(Boolean)
        .join('\n'),
    };
  }

  private async issueTokens(
    userId: string,
    tenantId: string | null,
    scope: 'agency' | 'customer' | 'platform',
    customerId: string | null,
  ): Promise<TokenPair> {
    const permissions = scope === 'customer' ? [] : await this.loadPermissions(userId);

    const accessToken = await this.jwt.signAsync(
      { sub: userId, tid: tenantId, scope, cid: customerId, perms: permissions, jti: randomBytes(9).toString('hex') },
      { expiresIn: this.accessTtl, algorithm: 'HS256', issuer: 'gerocargo-suite', audience: 'gerocargo-api' },
    );

    const raw = randomBytes(48).toString('base64url');
    const ctx = RequestContextStore.get();

    await this.prisma.refreshToken.create({
      data: {
        userId,
        tokenHash: createHash('sha256').update(raw).digest('hex'),
        expiresAt: new Date(Date.now() + this.refreshTtlDays * 86_400_000),
        ipAddress: ctx?.ip,
        userAgent: ctx?.userAgent,
      },
    });

    return { accessToken, refreshToken: raw, expiresIn: this.accessTtl };
  }

  private async loadPermissions(userId: string): Promise<string[]> {
    const rows = await this.prisma.userRole.findMany({
      where: { userId },
      include: { role: { include: { rolePermissions: true } } },
    });
    return [...new Set(rows.flatMap((r) => r.role.rolePermissions.map((p) => p.permissionCode)))];
  }
}
