import { Body, Controller, Post, Req, Res, UnauthorizedException } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { Request, Response } from 'express';
import { AuthService } from './auth.service';
import { LoginDto, RegisterCustomerDto } from './dto/auth.dto';
import { Public, SkipRequestTransaction } from '../../common/auth/guards';
import { PrismaService } from '../../common/prisma/prisma.service';
import { RequestContextStore } from '../../common/context/request-context';

const REFRESH_COOKIE = 'gc_rt';
const COOKIE_PATH = '/api/v1/auth';

@Controller('auth')
export class AuthController {
  constructor(
    private readonly auth: AuthService,
    private readonly prisma: PrismaService,
  ) {}

  @Public()
  @SkipRequestTransaction()
  @Throttle({ auth: { limit: 5, ttl: 900_000 } })
  @Post('register')
  async register(@Body() dto: RegisterCustomerDto, @Res({ passthrough: true }) res: Response) {
    const tenantId = RequestContextStore.requireTenantId();
    const result = await this.auth.registerCustomer(tenantId, dto);
    this.setRefreshCookie(res, result.tokens.refreshToken);

    return {
      customer: result.customer,
      shippingAddress: result.shippingAddress,
      accessToken: result.tokens.accessToken,
      expiresIn: result.tokens.expiresIn,
    };
  }

  @Public()
  @SkipRequestTransaction()
  @Throttle({ auth: { limit: 10, ttl: 900_000 } })
  @Post('login')
  async login(@Body() dto: LoginDto, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const ctx = RequestContextStore.get();
    const tenantId = dto.scope === 'platform' ? null : (ctx?.tenantId ?? null);

    try {
      const tokens = await this.auth.login(tenantId, dto.email, dto.password, dto.scope);
      await this.recordAttempt(tenantId, dto, req, true);
      this.setRefreshCookie(res, tokens.refreshToken);
      return { accessToken: tokens.accessToken, expiresIn: tokens.expiresIn };
    } catch (error) {
      await this.recordAttempt(tenantId, dto, req, false, (error as Error).message);
      throw error;
    }
  }

  @Public()
  @SkipRequestTransaction()
  @Throttle({ auth: { limit: 30, ttl: 900_000 } })
  @Post('refresh')
  async refresh(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const token = (req.cookies?.[REFRESH_COOKIE] as string | undefined) ?? (req.body as { refreshToken?: string })?.refreshToken;
    if (!token) throw new UnauthorizedException('No hay sesion que renovar');

    const tokens = await this.auth.refresh(token);
    this.setRefreshCookie(res, tokens.refreshToken);
    return { accessToken: tokens.accessToken, expiresIn: tokens.expiresIn };
  }

  @Public()
  @SkipRequestTransaction()
  @Post('logout')
  async logout(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const token = req.cookies?.[REFRESH_COOKIE] as string | undefined;
    if (token) await this.auth.logout(token);
    res.clearCookie(REFRESH_COOKIE, { path: COOKIE_PATH });
    return { ok: true };
  }

  private setRefreshCookie(res: Response, token: string): void {
    res.cookie(REFRESH_COOKIE, token, {
      httpOnly: true,
      secure: process.env.NODE_ENV === 'production',
      sameSite: 'lax',
      path: COOKIE_PATH,
      maxAge: 30 * 86_400_000,
    });
  }

  private async recordAttempt(
    tenantId: string | null,
    dto: LoginDto,
    req: Request,
    succeeded: boolean,
    reason?: string,
  ): Promise<void> {
    await this.prisma.loginAttempt
      .create({
        data: {
          tenantId,
          email: dto.email.toLowerCase().slice(0, 190),
          scope: dto.scope,
          succeeded,
          failureReason: reason?.slice(0, 40),
          ipAddress: req.ip,
          userAgent: req.headers['user-agent']?.slice(0, 290),
        },
      })
      .catch(() => undefined);
  }
}
