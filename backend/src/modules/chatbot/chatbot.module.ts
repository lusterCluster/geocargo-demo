import { Module } from '@nestjs/common';
import { ChatbotService } from './chatbot.service';
import { ChatbotToolsService } from './chatbot-tools.service';
import { ChatbotGuardrailsService } from './chatbot-guardrails.service';
import { ContinuousLearningService } from '../learning/continuous-learning.service';
import { WarehouseModule } from '../warehouse/warehouse.module';
import { BillingModule } from '../billing/billing.module';
import { AuthModule } from '../auth/auth.module';

@Module({
  imports: [WarehouseModule, BillingModule, AuthModule],
  providers: [ChatbotService, ChatbotToolsService, ChatbotGuardrailsService, ContinuousLearningService],
  exports: [ChatbotService, ContinuousLearningService],
})
export class ChatbotModule {}
