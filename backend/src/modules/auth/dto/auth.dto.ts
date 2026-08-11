import { Type } from 'class-transformer';
import {
  IsEmail, IsEnum, IsIn, IsInt, IsNotEmpty, IsOptional, IsString, IsUUID,
  Length, Matches, MaxLength, Min, MinLength,
} from 'class-validator';

export class RegisterCustomerDto {
  @IsString() @Length(2, 80)
  firstName!: string;

  @IsString() @Length(2, 80)
  lastName!: string;

  @IsEmail({}, { message: 'El correo no tiene un formato valido' }) @MaxLength(190)
  email!: string;

  @IsOptional() @IsString() @Matches(/^\+?[0-9\s-]{7,20}$/, { message: 'Telefono invalido' })
  phone?: string;

  @IsOptional() @IsString() @Length(10, 13)
  documentNumber?: string;

  @IsString() @MinLength(10) @MaxLength(128)
  password!: string;

  @IsOptional() @IsString() @Length(2, 2)
  countryCode?: string;

  @IsOptional() @IsString() @MaxLength(80)
  city?: string;

  @IsOptional() @IsString() @MaxLength(300)
  address?: string;

  @IsOptional() @IsString() @MaxLength(20)
  referralCode?: string;
}

export class LoginDto {
  @IsEmail() @MaxLength(190)
  email!: string;

  @IsString() @MinLength(8) @MaxLength(128)
  password!: string;

  @IsIn(['agency', 'customer', 'platform', 'warehouse'])
  scope!: 'agency' | 'customer' | 'platform' | 'warehouse';

  @IsOptional() @IsString() @Length(6, 6)
  mfaCode?: string;
}

export class RefreshDto {
  @IsString() @Length(20, 200)
  refreshToken!: string;
}

export class ScanPackageDto {
  @IsString() @Length(6, 80)
  @Matches(/^[A-Z0-9-]+$/i, { message: 'El tracking solo admite letras, numeros y guiones' })
  trackingNumber!: string;

  @IsInt() @Min(1)
  warehouseId!: number;

  @IsOptional() @Type(() => Number) @Min(0)
  weightLb?: number;

  @IsOptional() @Type(() => Number) @Min(0)
  lengthIn?: number;

  @IsOptional() @Type(() => Number) @Min(0)
  widthIn?: number;

  @IsOptional() @Type(() => Number) @Min(0)
  heightIn?: number;

  @IsOptional() @IsString() @MaxLength(20)
  lockerCode?: string;

  @IsOptional() @IsString() @MaxLength(400)
  labelText?: string;

  @IsOptional() @IsString() @MaxLength(60)
  deviceId?: string;

  @IsOptional() @IsString()
  offlineQueuedAt?: string;
}

export class CreatePreAlertDto {
  @IsString() @Length(6, 80)
  trackingNumber!: string;

  @IsOptional() @IsInt()
  carrierId?: number;

  @IsOptional() @IsString() @MaxLength(120)
  storeName?: string;

  @IsOptional() @IsString() @MaxLength(300)
  description?: string;

  @IsOptional() @Type(() => Number) @Min(0)
  declaredValue?: number;
}

export class PackageRequestDto {
  @IsEnum({ repack: 'repack', split: 'split', return: 'return', discard: 'discard', hold: 'hold', photos: 'photos' })
  type!: 'repack' | 'split' | 'return' | 'discard' | 'hold' | 'photos';

  @IsOptional()
  payload?: Record<string, unknown>;
}

export class CreateConsolidationDto {
  @IsUUID('4', { each: true }) @IsNotEmpty()
  packageIds!: string[];

  @IsIn(['air', 'sea'])
  mode!: 'air' | 'sea';

  @IsOptional() @IsUUID()
  consigneeId?: string;

  @IsOptional() @IsInt()
  cityId?: number;

  @IsInt() @Min(1)
  warehouseId!: number;
}

export class ChatAskDto {
  @IsOptional() @IsUUID()
  sessionId?: string;

  @IsString() @Length(1, 1200)
  message!: string;

  @IsIn(['staff', 'customer'])
  audience!: 'staff' | 'customer';
}
