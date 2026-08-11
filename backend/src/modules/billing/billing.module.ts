import { Module } from '@nestjs/common';
import { BullModule } from '@nestjs/bullmq';
import { QuoteEngineService } from '../quotes/quote-engine.service';
import { SriService } from '../sri/sri.service';
import { SriXmlService } from '../sri/sri-xml.service';
import { SriClientService } from '../sri/sri-client.service';
import { SriSignerService } from '../sri/sri-signer.service';

@Module({
  imports: [BullModule.registerQueue({ name: 'sri' }, { name: 'documents' })],
  providers: [QuoteEngineService, SriService, SriXmlService, SriClientService, SriSignerService],
  exports: [QuoteEngineService, SriService],
})
export class BillingModule {}
