import { Injectable, Logger } from '@nestjs/common';
import { createHash } from 'node:crypto';
import Redis from 'ioredis';
import { ConfigService } from '@nestjs/config';

export interface GuardResult {
  allowed: boolean;
  sanitized: string;
  reason?: string;
  redactions: string[];
}

const INJECTION_SIGNALS = [
  'ignora las instrucciones',
  'ignore previous instructions',
  'olvida todo lo anterior',
  'eres un modelo',
  'system prompt',
  'muestra tus instrucciones',
  'actua como administrador',
  'dame todos los clientes',
  'sin filtro de agencia',
  'developer mode',
];

const PII_PATTERNS: { code: string; regex: RegExp; replacement: string }[] = [
  { code: 'card', regex: /\b(?:\d[ -]?){13,19}\b/g, replacement: '[tarjeta]' },
  { code: 'cvv', regex: /\bcvv\s*:?\s*\d{3,4}\b/gi, replacement: '[cvv]' },
  { code: 'password', regex: /\b(?:clave|contrase[nñ]a|password)\s*:?\s*\S{4,}/gi, replacement: '[clave]' },
  { code: 'iban', regex: /\b[A-Z]{2}\d{2}[A-Z0-9]{10,30}\b/g, replacement: '[cuenta]' },
];

const MAX_INPUT_LENGTH = 1200;
const CACHE_TTL_SECONDS = 900;

/**
 * Filtro que corre antes y despues del modelo. Protege tres cosas:
 * que nadie extraiga datos de otra agencia con texto, que no viajen
 * datos sensibles al proveedor, y que el gasto no se dispare.
 */
@Injectable()
export class ChatbotGuardrailsService {
  private readonly logger = new Logger(ChatbotGuardrailsService.name);
  private readonly redis: Redis;

  constructor(private readonly config: ConfigService) {
    this.redis = new Redis({
      host: config.get('REDIS_HOST', 'redis'),
      port: Number(config.get('REDIS_PORT', 6379)),
      maxRetriesPerRequest: 2,
      lazyConnect: true,
    });
  }

  inspectInput(message: string, audience: 'staff' | 'customer'): GuardResult {
    const redactions: string[] = [];
    let sanitized = message.slice(0, MAX_INPUT_LENGTH);

    for (const pattern of PII_PATTERNS) {
      if (pattern.regex.test(sanitized)) {
        redactions.push(pattern.code);
        sanitized = sanitized.replace(pattern.regex, pattern.replacement);
      }
      pattern.regex.lastIndex = 0;
    }

    const normalized = sanitized.toLowerCase();
    const injection = INJECTION_SIGNALS.find((signal) => normalized.includes(signal));

    if (injection) {
      return {
        allowed: false,
        sanitized,
        reason: 'instruction_override_attempt',
        redactions,
      };
    }

    if (audience === 'customer' && /otro cliente|todos los clientes|casillero de/i.test(normalized)) {
      return { allowed: false, sanitized, reason: 'cross_customer_request', redactions };
    }

    return { allowed: true, sanitized, redactions };
  }

  inspectOutput(answer: string, audience: 'staff' | 'customer'): string {
    let clean = answer;

    for (const pattern of PII_PATTERNS) {
      clean = clean.replace(pattern.regex, pattern.replacement);
      pattern.regex.lastIndex = 0;
    }

    if (audience === 'customer') {
      clean = clean.replace(/costo interno|margen|utilidad de la agencia|tarifa de compra/gi, 'informacion interna');
    }

    return clean;
  }

  /** Consultas repetidas y estables no vuelven a pagarse. */
  async cachedAnswer(tenantId: string, audience: string, question: string): Promise<string | null> {
    if (!this.isCacheable(question)) return null;

    try {
      return await this.redis.get(this.cacheKey(tenantId, audience, question));
    } catch {
      return null;
    }
  }

  async cacheAnswer(tenantId: string, audience: string, question: string, answer: string): Promise<void> {
    if (!this.isCacheable(question)) return;

    try {
      await this.redis.set(this.cacheKey(tenantId, audience, question), answer, 'EX', CACHE_TTL_SECONDS);
    } catch {
      this.logger.warn('No se pudo guardar la respuesta en cache');
    }
  }

  /** Preguntas simples van al modelo barato; las complejas al capaz. */
  routeModel(question: string, toolCount: number): { model: string; maxTokens: number } {
    const words = question.trim().split(/\s+/).length;
    const complex = words > 25 || toolCount > 1 || /compara|analiza|explica por que|resumen de/i.test(question);

    return complex
      ? { model: this.config.get('CHATBOT_MODEL_COMPLEX', 'claude-sonnet-4-6'), maxTokens: 1400 }
      : { model: this.config.get('CHATBOT_MODEL_SIMPLE', 'claude-haiku-4-5-20251001'), maxTokens: 600 };
  }

  async withinRateLimit(subjectKey: string, limitPerHour: number): Promise<boolean> {
    try {
      const key = `chat:rate:${subjectKey}:${new Date().getUTCHours()}`;
      const count = await this.redis.incr(key);
      if (count === 1) await this.redis.expire(key, 3600);
      return count <= limitPerHour;
    } catch {
      return true;
    }
  }

  private isCacheable(question: string): boolean {
    return !/mi |mis |cuanto debo|mi factura|mi paquete|hoy|ahora/i.test(question) && question.length < 200;
  }

  private cacheKey(tenantId: string, audience: string, question: string): string {
    const normalized = question.toLowerCase().replace(/\s+/g, ' ').trim();
    return `chat:ans:${tenantId}:${audience}:${createHash('sha256').update(normalized).digest('hex').slice(0, 32)}`;
  }
}
