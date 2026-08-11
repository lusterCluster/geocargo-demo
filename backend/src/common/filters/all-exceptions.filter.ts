import { ArgumentsHost, Catch, ExceptionFilter, HttpException, HttpStatus, Logger } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { Request, Response } from 'express';
import { RequestContextStore } from '../context/request-context';

interface ProblemDetail {
  type: string;
  title: string;
  status: number;
  detail?: string;
  requestId: string;
  errors?: unknown;
}

const PRISMA_MESSAGES: Record<string, { status: number; title: string }> = {
  P2002: { status: HttpStatus.CONFLICT, title: 'Ya existe un registro con esos datos' },
  P2003: { status: HttpStatus.BAD_REQUEST, title: 'La referencia indicada no existe' },
  P2025: { status: HttpStatus.NOT_FOUND, title: 'Registro no encontrado' },
  P2034: { status: HttpStatus.CONFLICT, title: 'Conflicto de concurrencia, reintenta la operacion' },
};

@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly logger = new Logger('Exception');

  catch(exception: unknown, host: ArgumentsHost): void {
    const ctx = host.switchToHttp();
    const res = ctx.getResponse<Response>();
    const req = ctx.getRequest<Request>();
    const requestId = RequestContextStore.get()?.requestId ?? 'sin-id';

    const problem = this.toProblem(exception, requestId);

    if (problem.status >= 500) {
      this.logger.error(
        JSON.stringify({
          requestId,
          path: req.path,
          method: req.method,
          tenantId: RequestContextStore.tenantId(),
          message: exception instanceof Error ? exception.message : String(exception),
          stack: exception instanceof Error ? exception.stack?.split('\n').slice(0, 6) : undefined,
        }),
      );
    }

    res.status(problem.status).type('application/problem+json').json(problem);
  }

  private toProblem(exception: unknown, requestId: string): ProblemDetail {
    if (exception instanceof HttpException) {
      const response = exception.getResponse();
      const body = typeof response === 'object' ? (response as Record<string, unknown>) : { message: response };

      return {
        type: 'about:blank',
        title: String(body.message ?? exception.message),
        status: exception.getStatus(),
        errors: Array.isArray(body.message) ? body.message : undefined,
        requestId,
      };
    }

    if (exception instanceof Prisma.PrismaClientKnownRequestError) {
      const mapped = PRISMA_MESSAGES[exception.code] ?? {
        status: HttpStatus.BAD_REQUEST,
        title: 'No se pudo completar la operacion',
      };
      return { type: 'about:blank', title: mapped.title, status: mapped.status, requestId };
    }

    if (exception instanceof Prisma.PrismaClientValidationError) {
      return { type: 'about:blank', title: 'Datos invalidos para esta operacion', status: HttpStatus.BAD_REQUEST, requestId };
    }

    if (exception instanceof Error && exception.message === 'TENANT_CONTEXT_MISSING') {
      return { type: 'about:blank', title: 'No se pudo determinar la agencia de la peticion', status: HttpStatus.BAD_REQUEST, requestId };
    }

    return {
      type: 'about:blank',
      title: 'Ocurrio un error inesperado. El equipo ya fue notificado.',
      status: HttpStatus.INTERNAL_SERVER_ERROR,
      requestId,
    };
  }
}
