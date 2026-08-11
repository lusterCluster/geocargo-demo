import { plainToInstance } from 'class-transformer';
import { IsEnum, IsInt, IsOptional, IsString, IsUrl, Max, Min, MinLength, validateSync } from 'class-validator';

enum Environment {
  development = 'development',
  test = 'test',
  production = 'production',
}

export class EnvironmentVariables {
  @IsEnum(Environment)
  NODE_ENV: Environment = Environment.development;

  @IsInt() @Min(1) @Max(65535)
  PORT = 3000;

  @IsString() @MinLength(20)
  DATABASE_URL!: string;

  @IsString() @MinLength(48, { message: 'JWT_SECRET debe tener al menos 48 caracteres' })
  JWT_SECRET!: string;

  @IsString()
  CORS_ORIGINS!: string;

  @IsString()
  REDIS_HOST!: string;

  @IsInt()
  REDIS_PORT = 6379;

  @IsString()
  S3_BUCKET!: string;

  @IsString()
  S3_ACCESS_KEY!: string;

  @IsString()
  S3_SECRET_KEY!: string;

  @IsOptional() @IsUrl({ require_tld: false })
  S3_ENDPOINT?: string;

  @IsOptional() @IsString()
  ANTHROPIC_API_KEY?: string;

  @IsOptional() @IsString()
  VOYAGE_API_KEY?: string;

  @IsOptional() @IsInt()
  DB_POOL_SIZE?: number;
}

export function validateEnv(config: Record<string, unknown>): EnvironmentVariables {
  const parsed = plainToInstance(EnvironmentVariables, config, { enableImplicitConversion: true });
  const errors = validateSync(parsed, { skipMissingProperties: false, whitelist: false });

  if (errors.length > 0) {
    const detail = errors
      .map((e) => `${e.property}: ${Object.values(e.constraints ?? {}).join(', ')}`)
      .join('\n  ');
    throw new Error(`Configuracion invalida. Corrige el archivo .env antes de arrancar:\n  ${detail}`);
  }

  if (parsed.NODE_ENV === Environment.production && parsed.JWT_SECRET.includes('cambiar')) {
    throw new Error('JWT_SECRET sigue con el valor de ejemplo. No se arranca en produccion asi.');
  }

  return parsed;
}
