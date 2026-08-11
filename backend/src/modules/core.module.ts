import { Global, Module } from '@nestjs/common';
import { PrismaService } from '../common/prisma/prisma.service';
import { TenantSession } from '../common/prisma/tenant-session';
import { StorageService } from '../common/storage/storage.service';
import { PasswordService } from '../common/security/password.service';
import { TrackingService } from './tracking/tracking.service';
import { NotificationsService } from './notifications/notifications.service';
import { BullModule } from '@nestjs/bullmq';

@Global()
@Module({
  imports: [BullModule.registerQueue({ name: 'notifications' })],
  providers: [PrismaService, TenantSession, StorageService, PasswordService, TrackingService, NotificationsService],
  exports: [PrismaService, TenantSession, StorageService, PasswordService, TrackingService, NotificationsService],
})
export class CoreModule {}
