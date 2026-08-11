import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';

export type SriState = 'RECIBIDA' | 'DEVUELTA' | 'AUTORIZADO' | 'NO AUTORIZADO' | 'EN PROCESAMIENTO';

export interface SriMessage {
  identificador?: string;
  mensaje: string;
  informacionAdicional?: string;
  tipo?: string;
}

export interface ReceptionResult {
  state: SriState;
  messages: SriMessage[];
  durationMs: number;
}

export interface AuthorizationResult {
  state: SriState;
  authorizationNumber?: string;
  authorizedAt?: Date;
  authorizedXml?: string;
  messages: SriMessage[];
  durationMs: number;
}

const ENDPOINTS = {
  '1': {
    reception: 'https://celcer.sri.gob.ec/comprobantes-electronicos-ws/RecepcionComprobantesOffline',
    authorization: 'https://celcer.sri.gob.ec/comprobantes-electronicos-ws/AutorizacionComprobantesOffline',
  },
  '2': {
    reception: 'https://cel.sri.gob.ec/comprobantes-electronicos-ws/RecepcionComprobantesOffline',
    authorization: 'https://cel.sri.gob.ec/comprobantes-electronicos-ws/AutorizacionComprobantesOffline',
  },
} as const;

@Injectable()
export class SriClientService {
  private readonly logger = new Logger(SriClientService.name);

  constructor(private readonly config: ConfigService) {}

  async sendForReception(signedXml: string, environment: '1' | '2'): Promise<ReceptionResult> {
    const started = Date.now();
    const envelope = `<?xml version="1.0" encoding="UTF-8"?>
<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ec="http://ec.gob.sri.ws.recepcion">
  <soapenv:Body>
    <ec:validarComprobante>
      <xml>${Buffer.from(signedXml, 'utf8').toString('base64')}</xml>
    </ec:validarComprobante>
  </soapenv:Body>
</soapenv:Envelope>`;

    const body = await this.call(ENDPOINTS[environment].reception, envelope);
    const state = (this.extract(body, 'estado') ?? 'DEVUELTA') as SriState;

    return { state, messages: this.extractMessages(body), durationMs: Date.now() - started };
  }

  async requestAuthorization(accessKey: string, environment: '1' | '2'): Promise<AuthorizationResult> {
    const started = Date.now();
    const envelope = `<?xml version="1.0" encoding="UTF-8"?>
<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ec="http://ec.gob.sri.ws.autorizacion">
  <soapenv:Body>
    <ec:autorizacionComprobante>
      <claveAccesoComprobante>${accessKey}</claveAccesoComprobante>
    </ec:autorizacionComprobante>
  </soapenv:Body>
</soapenv:Envelope>`;

    const body = await this.call(ENDPOINTS[environment].authorization, envelope);
    const state = (this.extract(body, 'estado') ?? 'EN PROCESAMIENTO') as SriState;
    const authorizedAt = this.extract(body, 'fechaAutorizacion');

    return {
      state,
      authorizationNumber: this.extract(body, 'numeroAutorizacion') ?? undefined,
      authorizedAt: authorizedAt ? new Date(authorizedAt) : undefined,
      authorizedXml: this.extractCdata(body, 'comprobante') ?? undefined,
      messages: this.extractMessages(body),
      durationMs: Date.now() - started,
    };
  }

  private async call(endpoint: string, envelope: string): Promise<string> {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), Number(this.config.get('SRI_TIMEOUT_MS', 12_000)));

    try {
      const res = await fetch(endpoint, {
        method: 'POST',
        headers: { 'content-type': 'text/xml;charset=UTF-8', soapaction: '' },
        body: envelope,
        signal: controller.signal,
      });

      const text = await res.text();
      if (!res.ok) throw new Error(`SRI respondio ${res.status}`);
      return text;
    } finally {
      clearTimeout(timeout);
    }
  }

  private extract(xml: string, tag: string): string | null {
    const match = xml.match(new RegExp(`<(?:\\w+:)?${tag}>([^<]*)</(?:\\w+:)?${tag}>`, 'i'));
    return match?.[1]?.trim() || null;
  }

  private extractCdata(xml: string, tag: string): string | null {
    const match = xml.match(new RegExp(`<(?:\\w+:)?${tag}>\\s*<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>`, 'i'));
    return match?.[1] ?? null;
  }

  private extractMessages(xml: string): SriMessage[] {
    const blocks = xml.match(/<mensaje>[\s\S]*?<\/mensaje>/g) ?? [];
    return blocks.map((block) => ({
      identificador: this.extract(block, 'identificador') ?? undefined,
      mensaje: this.extract(block, 'mensaje') ?? 'Sin detalle',
      informacionAdicional: this.extract(block, 'informacionAdicional') ?? undefined,
      tipo: this.extract(block, 'tipo') ?? undefined,
    }));
  }
}
