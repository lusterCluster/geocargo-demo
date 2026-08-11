import { BadRequestException, Injectable, Logger } from '@nestjs/common';
import * as argon2 from 'argon2';
import { createHash } from 'node:crypto';

const COMMON = new Set(['12345678', 'password', 'contrasena', 'qwerty123', 'admin1234', '11111111', 'gerocargo']);

@Injectable()
export class PasswordService {
  private readonly logger = new Logger(PasswordService.name);

  private readonly options: argon2.Options = {
    type: argon2.argon2id,
    memoryCost: 19_456,
    timeCost: 2,
    parallelism: 1,
  };

  async hash(plain: string, context: { email?: string; name?: string } = {}): Promise<string> {
    await this.assertStrong(plain, context);
    return argon2.hash(plain, this.options);
  }

  verify(hash: string, plain: string): Promise<boolean> {
    return argon2.verify(hash, plain);
  }

  needsRehash(hash: string): boolean {
    return argon2.needsRehash(hash, this.options);
  }

  async assertStrong(plain: string, context: { email?: string; name?: string } = {}): Promise<void> {
    if (plain.length < 10) throw new BadRequestException('La contrasena debe tener al menos 10 caracteres');
    if (plain.length > 128) throw new BadRequestException('La contrasena es demasiado larga');
    if (COMMON.has(plain.toLowerCase())) throw new BadRequestException('Esa contrasena es demasiado comun');

    const local = context.email?.split('@')[0]?.toLowerCase();
    if (local && local.length > 3 && plain.toLowerCase().includes(local)) {
      throw new BadRequestException('La contrasena no puede contener tu correo');
    }

    const classes = [/[a-z]/, /[A-Z]/, /\d/, /[^\w\s]/].filter((r) => r.test(plain)).length;
    if (classes < 3) throw new BadRequestException('Combina mayusculas, minusculas, numeros y simbolos');

    if (await this.isBreached(plain)) {
      throw new BadRequestException('Esa contrasena aparece en filtraciones publicas, elige otra');
    }
  }

  private async isBreached(plain: string): Promise<boolean> {
    try {
      const sha1 = createHash('sha1').update(plain).digest('hex').toUpperCase();
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 2500);

      const res = await fetch(`https://api.pwnedpasswords.com/range/${sha1.slice(0, 5)}`, {
        signal: controller.signal,
        headers: { 'Add-Padding': 'true' },
      });
      clearTimeout(timer);
      if (!res.ok) return false;

      const body = await res.text();
      return body.split('\n').some((line) => line.split(':')[0].trim() === sha1.slice(5));
    } catch {
      this.logger.warn('No se pudo verificar la contrasena contra filtraciones conocidas');
      return false;
    }
  }
}
