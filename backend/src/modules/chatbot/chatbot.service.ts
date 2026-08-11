import { BadRequestException, ForbiddenException, Injectable } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../common/prisma/prisma.service';
import { RequestContextStore } from '../../common/context/request-context';
import { ChatbotToolsService } from './chatbot-tools.service';
import { ContinuousLearningService } from '../learning/continuous-learning.service';
import { safeRegexTest } from '../../common/security/safe-regex';
import { ChatbotGuardrailsService } from './chatbot-guardrails.service';

interface AskInput {
  sessionId?: string;
  message: string;
  audience: 'staff' | 'customer';
}

interface AnthropicBlock {
  type: string;
  text?: string;
  id?: string;
  name?: string;
  input?: Record<string, unknown>;
}

const MAX_TOOL_ROUNDS = 4;
const PRICE_PER_MTOK_IN = 3;
const PRICE_PER_MTOK_OUT = 15;

@Injectable()
export class ChatbotService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly tools: ChatbotToolsService,
    private readonly learning: ContinuousLearningService,
    private readonly guardrails: ChatbotGuardrailsService,
  ) {}

  async ask(input: AskInput) {
    const ctxEarly = RequestContextStore.get()!;
    const subject = ctxEarly.customerId ?? ctxEarly.userId ?? ctxEarly.ip ?? 'anonimo';

    if (!(await this.guardrails.withinRateLimit(subject, input.audience === 'customer' ? 40 : 200))) {
      throw new BadRequestException('Demasiadas consultas seguidas. Intenta en unos minutos.');
    }

    const guard = this.guardrails.inspectInput(input.message, input.audience);
    if (!guard.allowed) {
      await this.prisma.securityEvent.create({
        data: {
          tenantId: ctxEarly.tenantId,
          userId: ctxEarly.userId,
          eventCode: `chatbot_${guard.reason}`,
          severity: 'warn',
          detail: guard.sanitized.slice(0, 590),
          ipAddress: ctxEarly.ip,
        },
      });
      return { sessionId: input.sessionId ?? '', answer: 'No puedo ayudarte con esa solicitud. Si necesitas algo de tu cuenta, dime qué paquete o factura te interesa.' };
    }

    input = { ...input, message: guard.sanitized };

    const cached = await this.guardrails.cachedAnswer(ctxEarly.tenantId!, input.audience, input.message);
    if (cached) return { sessionId: input.sessionId ?? '', answer: cached };
    const tenantId = RequestContextStore.requireTenantId();
    const ctx = RequestContextStore.get()!;

    const settings = await this.prisma.chatbotSetting.findUnique({ where: { tenantId } });
    if (!settings?.isEnabled) throw new BadRequestException('El asistente no esta habilitado');
    if (input.audience === 'staff' && !settings.enabledForStaff) throw new ForbiddenException();
    if (input.audience === 'customer' && !settings.enabledForCustomer) throw new ForbiddenException();

    await this.assertQuota(tenantId, settings.monthlyMessageCap);

    const session = input.sessionId
      ? await this.prisma.chatbotSession.findFirstOrThrow({ where: { id: input.sessionId, tenantId } })
      : await this.prisma.chatbotSession.create({
          data: {
            tenantId,
            audience: input.audience,
            userId: ctx.userId,
            customerId: ctx.customerId,
          },
        });

    await this.prisma.chatbotMessage.create({
      data: { sessionId: session.id, role: 'user', content: input.message },
    });

    const rule = await this.matchRule(tenantId, input.message, input.audience);

    if (rule?.action === 'block') {
      return this.reply(session.id, rule.responseText ?? 'No puedo continuar con esa solicitud.', rule.id);
    }

    if (rule?.action === 'reply' && rule.responseText) {
      return this.reply(session.id, rule.responseText, rule.id);
    }

    if (rule?.action === 'handoff') {
      const ticket = await this.escalate(session.id, input.message);
      return this.reply(
        session.id,
        `Registre tu caso con el numero ${ticket.number}. Un agente te contacta en breve.`,
        rule.id,
      );
    }

    return this.runModel(session.id, settings, input);
  }

  private async runModel(
    sessionId: string,
    settings: { model: string; maxTokens: number; systemPrompt: string | null; displayName: string; tone: string },
    input: AskInput,
  ) {
    const tenantId = RequestContextStore.requireTenantId();
    const history = await this.prisma.chatbotMessage.findMany({
      where: { sessionId },
      orderBy: { createdAt: 'desc' },
      take: 12,
    });
    history.reverse();

    let summary: string | null = null;
    const older = await this.prisma.chatbotMessage.count({ where: { sessionId } });
    if (older > 12) {
      summary = await this.summarize(sessionId);
    }

    const availableTools = await this.tools.available(tenantId, input.audience);
    const messages: { role: string; content: unknown }[] = history
      .filter((m) => m.role === 'user' || m.role === 'assistant')
      .map((m) => ({ role: m.role, content: m.content ?? '' }));

    let totalIn = 0;
    let totalOut = 0;
    let answer = '';

    for (let round = 0; round < MAX_TOOL_ROUNDS; round += 1) {
      const started = Date.now();
      const response = await fetch('https://api.anthropic.com/v1/messages', {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          'x-api-key': this.config.getOrThrow('ANTHROPIC_API_KEY'),
          'anthropic-version': '2023-06-01',
        },
        body: JSON.stringify({
          ...this.guardrails.routeModel(input.message, availableTools.length),
          system: await this.buildSystemPrompt(tenantId, settings, input.audience, input.message, summary),
          tools: availableTools.map((t) => ({
            name: t.code,
            description: t.description,
            input_schema: JSON.parse(t.inputSchema),
          })),
          messages,
        }),
      });

      if (!response.ok) throw new BadRequestException('El asistente no esta disponible en este momento');

      const data = (await response.json()) as {
        content: AnthropicBlock[];
        stop_reason: string;
        usage: { input_tokens: number; output_tokens: number };
      };

      totalIn += data.usage.input_tokens;
      totalOut += data.usage.output_tokens;
      answer = data.content
        .filter((b) => b.type === 'text')
        .map((b) => b.text ?? '')
        .join('\n')
        .trim();

      const toolUses = data.content.filter((b) => b.type === 'tool_use');
      messages.push({ role: 'assistant', content: data.content });

      if (data.stop_reason !== 'tool_use' || toolUses.length === 0) {
        await this.prisma.chatbotMessage.create({
          data: {
            sessionId,
            role: 'assistant',
            content: answer,
            tokensIn: data.usage.input_tokens,
            tokensOut: data.usage.output_tokens,
            latencyMs: Date.now() - started,
          },
        });
        break;
      }

      const results = [];
      for (const call of toolUses) {
        const output = await this.tools.execute(call.name!, call.input ?? {}, input.audience);
        results.push({ type: 'tool_result', tool_use_id: call.id, content: JSON.stringify(output) });

        await this.prisma.chatbotMessage.create({
          data: {
            sessionId,
            role: 'tool',
            toolCode: call.name,
            toolInput: JSON.stringify(call.input ?? {}),
            toolOutput: JSON.stringify(output).slice(0, 4000),
          },
        });
      }

      messages.push({ role: 'user', content: results });
    }

    answer = this.guardrails.inspectOutput(answer, input.audience);
    await this.guardrails.cacheAnswer(
      RequestContextStore.requireTenantId(),
      input.audience,
      input.message,
      answer,
    );

    const cost = (totalIn / 1_000_000) * PRICE_PER_MTOK_IN + (totalOut / 1_000_000) * PRICE_PER_MTOK_OUT;

    await this.prisma.chatbotSession.update({
      where: { id: sessionId },
      data: {
        messageCount: { increment: 1 },
        tokensIn: { increment: totalIn },
        tokensOut: { increment: totalOut },
        costUsd: { increment: cost },
      },
    });

    await this.bumpUsage(tenantId, 'chatbot_messages');
    return { sessionId, answer };
  }

  private async buildSystemPrompt(
    tenantId: string,
    settings: { displayName: string; systemPrompt: string | null; tone: string },
    audience: 'staff' | 'customer',
    question: string,
    summary: string | null,
  ): Promise<string> {
    const tenant = await this.prisma.tenant.findUniqueOrThrow({ where: { id: tenantId } });
    const knowledge = await this.learning.searchKnowledge(tenantId, question, 6);

    const base = [
      `Eres ${settings.displayName}, asistente de ${tenant.name}, una agencia de courier y casillero.`,
      audience === 'staff'
        ? 'Hablas con personal interno. Puedes consultar metricas, clientes, inventario y facturacion.'
        : 'Hablas con un cliente. Solo puedes ver informacion de su propia cuenta.',
      'Responde en espanol, breve y concreto. Usa las herramientas para obtener datos: nunca inventes numeros de tracking, montos ni fechas.',
      'Si no encuentras el dato con las herramientas, dilo y ofrece abrir un ticket.',
      'No compartes datos de otros clientes ni informacion interna de costos con clientes finales.',
      settings.tone === 'friendly' ? 'Tono cercano y calido.' : settings.tone === 'concise' ? 'Tono directo, sin rodeos.' : 'Tono profesional.',
    ];

    if (settings.systemPrompt) base.push(settings.systemPrompt);

    if (knowledge.length) {
      base.push('Informacion de la agencia relevante a esta consulta:');
      base.push(knowledge.map((k) => `- ${'title' in k ? k.title : ''} ${k.content}`).join('\n'));
      base.push('Si la respuesta no esta aqui ni en las herramientas, dilo y ofrece abrir un ticket.');
    }

    if (summary) {
      base.push(`Resumen de lo hablado antes: ${summary}`);
    }

    return base.join('\n');
  }

  private async matchRule(tenantId: string, message: string, audience: 'staff' | 'customer') {
    const rules = await this.prisma.chatbotRule.findMany({
      where: { tenantId, isActive: true, audience: { in: [audience, 'both'] } },
      orderBy: { priority: 'asc' },
    });

    const normalized = message.toLowerCase();

    for (const rule of rules) {
      if (rule.matchType === 'always') return rule;
      if (rule.matchType === 'keyword') {
        const hit = rule.pattern.split(',').some((k) => normalized.includes(k.trim().toLowerCase()));
        if (hit) return rule;
      }
      if (rule.matchType === 'regex' && safeRegexTest(rule.pattern, message)) return rule;
    }

    return null;
  }

  /** Resume los turnos viejos para no arrastrar toda la conversacion en cada llamada. */
  private async summarize(sessionId: string): Promise<string | null> {
    const old = await this.prisma.chatbotMessage.findMany({
      where: { sessionId, role: { in: ['user', 'assistant'] } },
      orderBy: { createdAt: 'asc' },
      take: 20,
    });

    if (old.length < 6) return null;

    return old
      .filter((m) => m.role === 'user')
      .map((m) => m.content?.slice(0, 120))
      .filter(Boolean)
      .join(' | ')
      .slice(0, 900);
  }

  private async escalate(sessionId: string, message: string) {
    const ctx = RequestContextStore.get()!;
    const number = await this.prisma.nextDocumentNumber('ticket', 'TK');

    const ticket = await this.prisma.supportTicket.create({
      data: {
        tenantId: ctx.tenantId!,
        number,
        customerId: ctx.customerId,
        subject: message.slice(0, 180),
        category: 'chatbot',
        priority: 'normal',
        status: 'open',
      },
    });

    await this.prisma.ticketMessage.create({
      data: { ticketId: ticket.id, authorUserId: ctx.userId, authorScope: 'customer', body: message },
    });

    await this.prisma.chatbotSession.update({
      where: { id: sessionId },
      data: { escalatedTicketId: ticket.id },
    });

    return ticket;
  }

  private async reply(sessionId: string, text: string, ruleId?: number) {
    await this.prisma.chatbotMessage.create({
      data: { sessionId, role: 'assistant', content: text, matchedRuleId: ruleId ?? null },
    });
    return { sessionId, answer: text };
  }

  private async assertQuota(tenantId: string, cap: number) {
    const period = new Date().toISOString().slice(0, 7);
    const counter = await this.prisma.usageCounter.findUnique({
      where: { tenantId_period_metric: { tenantId, period, metric: 'chatbot_messages' } },
    });

    if (counter && counter.value >= cap) {
      throw new BadRequestException('Se alcanzo el limite mensual de mensajes del asistente');
    }
  }

  private async bumpUsage(tenantId: string, metric: string) {
    const period = new Date().toISOString().slice(0, 7);
    await this.prisma.usageCounter.upsert({
      where: { tenantId_period_metric: { tenantId, period, metric } },
      create: { tenantId, period, metric, value: 1 },
      update: { value: { increment: 1 }, updatedAt: new Date() },
    });
  }
}
