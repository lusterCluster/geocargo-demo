import { Module } from '@nestjs/common';
import { ConsolidationsService } from '../consolidations/consolidations.service';
import { MasterGuidesService } from '../consolidations/master-guides.service';
import { AutomationEngineService } from '../automation/automation-engine.service';
import { BillingModule } from '../billing/billing.module';

@Module({
  imports: [BillingModule],
  providers: [ConsolidationsService, MasterGuidesService, AutomationEngineService],
  exports: [ConsolidationsService, MasterGuidesService],
})
export class LogisticsModule {}
