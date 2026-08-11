import { BadRequestException } from '@nestjs/common';
import { lookup } from 'node:dns/promises';
import { isIP } from 'node:net';

const BLOCKED_V4 = [
  { net: '0.0.0.0', bits: 8 },
  { net: '10.0.0.0', bits: 8 },
  { net: '100.64.0.0', bits: 10 },
  { net: '127.0.0.0', bits: 8 },
  { net: '169.254.0.0', bits: 16 },
  { net: '172.16.0.0', bits: 12 },
  { net: '192.0.0.0', bits: 24 },
  { net: '192.168.0.0', bits: 16 },
  { net: '198.18.0.0', bits: 15 },
  { net: '224.0.0.0', bits: 4 },
];

const toInt = (ip: string): number =>
  ip.split('.').reduce((acc, octet) => (acc << 8) + Number(octet), 0) >>> 0;

function isPrivateV4(ip: string): boolean {
  const value = toInt(ip);
  return BLOCKED_V4.some(({ net, bits }) => {
    const mask = bits === 0 ? 0 : (~0 << (32 - bits)) >>> 0;
    return (value & mask) === (toInt(net) & mask);
  });
}

export async function assertPublicUrl(rawUrl: string): Promise<URL> {
  let url: URL;
  try {
    url = new URL(rawUrl);
  } catch {
    throw new BadRequestException('URL invalida');
  }

  if (url.protocol !== 'https:') throw new BadRequestException('Solo se permiten destinos HTTPS');
  if (url.username || url.password) throw new BadRequestException('No se permiten credenciales en la URL');

  const host = url.hostname;
  const addresses = isIP(host) ? [{ address: host, family: isIP(host) }] : await lookup(host, { all: true });

  for (const entry of addresses) {
    if (entry.family === 6) {
      const normalized = entry.address.toLowerCase();
      if (normalized === '::1' || normalized.startsWith('fc') || normalized.startsWith('fd') || normalized.startsWith('fe80')) {
        throw new BadRequestException('Destino interno no permitido');
      }
      continue;
    }
    if (isPrivateV4(entry.address)) throw new BadRequestException('Destino interno no permitido');
  }

  return url;
}
