import { Module } from '@nestjs/common';
import { AuthService } from './auth.service';
import { AuthController } from './auth.controller';
import { CustomerPortalController } from '../customers/customer-portal.controller';
import { WarehouseModule } from '../warehouse/warehouse.module';
import { LogisticsModule } from '../logistics/logistics.module';

@Module({
  imports: [WarehouseModule, LogisticsModule],
  controllers: [AuthController, CustomerPortalController],
  providers: [AuthService],
  exports: [AuthService],
})
export class AuthModule {}
