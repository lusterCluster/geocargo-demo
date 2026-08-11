import { Module } from '@nestjs/common';
import { PackagesService } from './packages.service';
import { WarehouseHubService } from './warehouse-hub.service';
import { WarehouseValidationService } from './warehouse-validation.service';

@Module({
  providers: [PackagesService, WarehouseHubService, WarehouseValidationService],
  exports: [PackagesService, WarehouseHubService, WarehouseValidationService],
})
export class WarehouseModule {}
