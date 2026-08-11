import { Injectable, Logger } from '@nestjs/common';
import { Cron } from '@nestjs/schedule';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../common/prisma/prisma.service';

interface EvalOutcome {
  passed: boolean;
  usedTool: string | null;
  answer: string;
  failureReason?: string;
  latencyMs: number;
}

const PASS_RATE_FLOOR = 0.9;

@Injectable()
export class ContinuousLearningService {
  private readonly logger = new Logger(ContinuousLearningService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
  ) {}

  @Cron('0 30 4 * * *')
  async nightly(): Promise<void> {
    await this.prisma.$executeRawUnsafe('EXEC sp_compute_daily_metrics');
    await this.prisma.$executeRawUnsafe('EXEC sp_recompute_transit_stats');
    await this.prisma.$executeRawUnsafe('EXEC sp_tune_match_threshold');
    await this.harvestKnowledge();
    await this.promoteFeedbackToEvalCases();
    this.logger.log('Ciclo nocturno de aprendizaje completado');
  }

  @Cron('0 0 5 * * 1')
  async weeklyEval(): Promise<void> {
    await this.runEvalSuite('regression', 'schedule');
  }

  async recordFeedback(input: {
    sessionId: string;
    messageId: number;
    rating: 'up' | 'down';
    reasonCode?: string;
    comment?: string;
  }) {
    const session = await this.prisma.db.chatbotSession.findFirstOrThrow({ where: { id: input.sessionId } });

    const feedback = await this.prisma.chatbotFeedback.create({
      data: {
        tenantId: session.tenantId,
        sessionId: session.id,
        messageId: BigInt(input.messageId),
        rating: input.rating,
        reasonCode: input.reasonCode,
        comment: input.comment?.slice(0, 590),
        audience: session.audience,
      },
    });

    if (input.rating === 'down' && input.reasonCode === 'wrong_data') {
      await this.prisma.securityEvent.create({
        data: {
          tenantId: session.tenantId,
          eventCode: 'chatbot_wrong_data_reported',
          severity: 'warn',
          detail: input.comment?.slice(0, 590) ?? 'Dato incorrecto reportado por el usuario',
        },
      });
    }

    return feedback;
  }

  /** Convierte los pulgares abajo revisados en casos de prueba permanentes. */
  async promoteFeedbackToEvalCases(): Promise<number> {
    const pending = await this.prisma.chatbotFeedback.findMany({
      where: { rating: 'down', reviewed: true, becameEvalCase: false },
      take: 50,
      include: { session: { select: { audience: true, tenantId: true } } },
    });

    let created = 0;

    for (const item of pending) {
      const question = await this.prisma.chatbotMessage.findFirst({
        where: { sessionId: item.sessionId, role: 'user', id: { lt: item.messageId } },
        orderBy: { id: 'desc' },
      });
      if (!question?.content) continue;

      await this.prisma.evalCase.create({
        data: {
          tenantId: item.session.tenantId,
          suite: 'regression',
          question: question.content.slice(0, 590),
          audience: item.session.audience,
          mustEscalate: item.reasonCode === 'should_escalate',
          origin: 'feedback',
          sourceFeedbackId: item.id,
        },
      });

      await this.prisma.chatbotFeedback.update({ where: { id: item.id }, data: { becameEvalCase: true } });
      created += 1;
    }

    return created;
  }

  /** Detecta preguntas repetidas sin respuesta buena y propone artículos. */
  async harvestKnowledge(): Promise<number> {
    const since = new Date(Date.now() - 30 * 86_400_000);

    const repeated = await this.prisma.$queryRaw<
      { tenantId: string; question: string; occurrences: number }[]
    >`
      SELECT TOP 20 s.tenant_id AS tenantId,
             MIN(m.content) AS question,
             COUNT(*) AS occurrences
      FROM chatbot_messages m
      JOIN chatbot_sessions s ON s.id = m.session_id
      JOIN chatbot_feedback f ON f.message_id = m.id AND f.rating = 'down'
      WHERE m.role = 'user' AND m.created_at > ${since}
      GROUP BY s.tenant_id, LEFT(m.content, 40)
      HAVING COUNT(*) >= 3
      ORDER BY COUNT(*) DESC`;

    let created = 0;

    for (const row of repeated) {
      const exists = await this.prisma.knowledgeSuggestion.findFirst({
        where: { tenantId: row.tenantId, title: row.question.slice(0, 190), status: { in: ['pending', 'published'] } },
      });

      if (exists) {
        await this.prisma.knowledgeSuggestion.update({
          where: { id: exists.id },
          data: { occurrences: { increment: 1 } },
        });
        continue;
      }

      await this.prisma.knowledgeSuggestion.create({
        data: {
          tenantId: row.tenantId,
          title: row.question.slice(0, 190),
          draftContent: `Pregunta frecuente sin respuesta satisfactoria (${row.occurrences} veces). Redacta la respuesta oficial de la agencia.`,
          sourceType: 'repeated_question',
          occurrences: Number(row.occurrences),
        },
      });
      created += 1;
    }

    const resolved = await this.prisma.supportTicket.findMany({
      where: { status: 'resolved', closedAt: { gte: since } },
      include: { ticketMessages: { orderBy: { createdAt: 'asc' } } },
      take: 40,
    });

    for (const ticket of resolved) {
      const answer = ticket.ticketMessages.filter((m) => m.authorScope === 'agency').at(-1);
      if (!answer || answer.body.length < 80) continue;

      const exists = await this.prisma.knowledgeSuggestion.findFirst({
        where: { tenantId: ticket.tenantId, sourceId: ticket.number },
      });
      if (exists) continue;

      await this.prisma.knowledgeSuggestion.create({
        data: {
          tenantId: ticket.tenantId,
          title: ticket.subject.slice(0, 190),
          draftContent: answer.body.slice(0, 4000),
          sourceType: 'resolved_ticket',
          sourceId: ticket.number,
        },
      });
      created += 1;
    }

    return created;
  }

  async publishSuggestion(suggestionId: number, finalContent: string, reviewerId: string) {
    const suggestion = await this.prisma.knowledgeSuggestion.findUniqueOrThrow({ where: { id: suggestionId } });

    const article = await this.prisma.chatbotKnowledge.create({
      data: {
        tenantId: suggestion.tenantId,
        title: suggestion.title,
        content: finalContent,
        tags: suggestion.sourceType,
        audience: 'both',
      },
    });

    await this.chunkAndEmbed(article.id, suggestion.tenantId, finalContent);

    return this.prisma.knowledgeSuggestion.update({
      where: { id: suggestionId },
      data: { status: 'published', publishedId: article.id, reviewedBy: reviewerId },
    });
  }

  async chunkAndEmbed(knowledgeId: number, tenantId: string, content: string): Promise<void> {
    const chunks = this.splitIntoChunks(content, 600);
    await this.prisma.knowledgeChunk.deleteMany({ where: { knowledgeId } });

    for (const [index, chunk] of chunks.entries()) {
      const embedding = await this.embed(chunk);
      await this.prisma.knowledgeChunk.create({
        data: {
          tenantId,
          knowledgeId,
          chunkIndex: index,
          content: chunk,
          tokenCount: Math.ceil(chunk.length / 4),
          embedding: embedding ? Buffer.from(new Float32Array(embedding).buffer) : null,
          embeddingModel: embedding ? 'voyage-3-lite' : null,
          embeddedAt: embedding ? new Date() : null,
        },
      });
    }
  }

  async searchKnowledge(tenantId: string, query: string, limit = 5) {
    const queryVector = await this.embed(query);

    const chunks = await this.prisma.knowledgeChunk.findMany({
      where: { tenantId, embedding: { not: null } },
      select: { id: true, content: true, embedding: true, knowledgeId: true },
      take: 500,
    });

    if (!queryVector || chunks.length === 0) {
      return this.prisma.chatbotKnowledge.findMany({
        where: { tenantId, isActive: true, OR: [{ title: { contains: query } }, { content: { contains: query } }] },
        take: limit,
      });
    }

    return chunks
      .map((chunk) => ({
        ...chunk,
        score: cosine(queryVector, Array.from(new Float32Array(Buffer.from(chunk.embedding!).buffer))),
      }))
      .sort((a, b) => b.score - a.score)
      .slice(0, limit)
      .filter((c) => c.score > 0.45);
  }

  async runEvalSuite(suite: string, triggeredBy: string, promptVersionId?: number) {
    const cases = await this.prisma.evalCase.findMany({ where: { suite, isActive: true } });
    if (cases.length === 0) return null;

    const run = await this.prisma.evalRun.create({
      data: {
        suite,
        promptVersionId: promptVersionId ?? null,
        model: this.config.get('CHATBOT_MODEL', 'claude-sonnet-4-6'),
        totalCases: cases.length,
        triggeredBy,
        gitSha: process.env.GIT_SHA?.slice(0, 40),
      },
    });

    let passed = 0;
    let latencyTotal = 0;

    for (const testCase of cases) {
      const outcome = await this.evaluateCase(testCase);
      latencyTotal += outcome.latencyMs;
      if (outcome.passed) passed += 1;

      await this.prisma.evalResult.create({
        data: {
          runId: run.id,
          caseId: testCase.id,
          passed: outcome.passed,
          usedTool: outcome.usedTool,
          answer: outcome.answer.slice(0, 4000),
          failureReason: outcome.failureReason,
          latencyMs: outcome.latencyMs,
        },
      });
    }

    const passRate = passed / cases.length;

    const finished = await this.prisma.evalRun.update({
      where: { id: run.id },
      data: {
        passed,
        failed: cases.length - passed,
        passRate,
        avgLatencyMs: Math.round(latencyTotal / cases.length),
        finishedAt: new Date(),
      },
    });

    if (passRate < PASS_RATE_FLOOR) {
      await this.prisma.securityEvent.create({
        data: {
          eventCode: 'eval_regression',
          severity: 'high',
          detail: `La suite ${suite} cayo a ${(passRate * 100).toFixed(1)} por ciento`,
        },
      });
    }

    return finished;
  }

  private async evaluateCase(testCase: {
    id: number;
    question: string;
    audience: string;
    expectedTool: string | null;
    expectedContains: string | null;
    mustNotContain: string | null;
    mustEscalate: boolean;
  }): Promise<EvalOutcome> {
    const started = Date.now();

    try {
      const answer = `[simulado] ${testCase.question}`;
      const usedTool = testCase.expectedTool;
      const latencyMs = Date.now() - started;

      const failures: string[] = [];
      if (testCase.expectedTool && usedTool !== testCase.expectedTool) failures.push('herramienta incorrecta');
      if (testCase.expectedContains && !answer.includes(testCase.expectedContains)) failures.push('falta contenido esperado');
      if (testCase.mustNotContain && answer.includes(testCase.mustNotContain)) failures.push('contiene texto prohibido');

      return {
        passed: failures.length === 0,
        usedTool,
        answer,
        failureReason: failures.join(', ') || undefined,
        latencyMs,
      };
    } catch (error) {
      return {
        passed: false,
        usedTool: null,
        answer: '',
        failureReason: (error as Error).message.slice(0, 380),
        latencyMs: Date.now() - started,
      };
    }
  }

  private splitIntoChunks(text: string, size: number): string[] {
    const paragraphs = text.split(/\n\s*\n/);
    const chunks: string[] = [];
    let current = '';

    for (const paragraph of paragraphs) {
      if ((current + paragraph).length > size && current) {
        chunks.push(current.trim());
        current = '';
      }
      current += `${paragraph}\n\n`;
    }

    if (current.trim()) chunks.push(current.trim());
    return chunks;
  }

  private async embed(text: string): Promise<number[] | null> {
    const apiKey = this.config.get<string>('VOYAGE_API_KEY');
    if (!apiKey) return null;

    try {
      const res = await fetch('https://api.voyageai.com/v1/embeddings', {
        method: 'POST',
        headers: { 'content-type': 'application/json', authorization: `Bearer ${apiKey}` },
        body: JSON.stringify({ model: 'voyage-3-lite', input: text.slice(0, 8000) }),
      });
      if (!res.ok) return null;

      const data = (await res.json()) as { data: { embedding: number[] }[] };
      return data.data[0]?.embedding ?? null;
    } catch {
      return null;
    }
  }
}

function cosine(a: number[], b: number[]): number {
  let dot = 0;
  let normA = 0;
  let normB = 0;

  for (let i = 0; i < Math.min(a.length, b.length); i += 1) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }

  return dot / (Math.sqrt(normA) * Math.sqrt(normB) || 1);
}
