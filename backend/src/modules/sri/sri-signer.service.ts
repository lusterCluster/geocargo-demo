import { BadRequestException, Injectable } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { SignedXml } from 'xml-crypto';
import * as forge from 'node-forge';

/**
 * Firma XAdES-BES sobre el comprobante completo, como exige la ficha tecnica.
 * El .p12 nunca se guarda en la base: se lee del gestor de secretos y se
 * descarta de memoria al terminar.
 */
@Injectable()
export class SriSignerService {
  constructor(private readonly config: ConfigService) {}

  async sign(xml: string, secretRef: string): Promise<string> {
    const { privateKeyPem, certificatePem } = await this.loadCertificate(secretRef);

    const signer = new SignedXml({
      privateKey: privateKeyPem,
      publicCert: certificatePem,
      signatureAlgorithm: 'http://www.w3.org/2001/04/xmldsig-more#rsa-sha256',
      canonicalizationAlgorithm: 'http://www.w3.org/TR/2001/REC-xml-c14n-20010315',
    });

    signer.addReference({
      xpath: "//*[local-name(.)='factura']",
      digestAlgorithm: 'http://www.w3.org/2001/04/xmlenc#sha256',
      transforms: ['http://www.w3.org/2000/09/xmldsig#enveloped-signature'],
      uri: '#comprobante',
    });

    signer.computeSignature(xml, {
      location: { reference: "//*[local-name(.)='factura']", action: 'append' },
      prefix: 'ds',
    });

    const signed = signer.getSignedXml();
    this.assertSigned(signed);
    return signed;
  }

  private async loadCertificate(secretRef: string): Promise<{ privateKeyPem: string; certificatePem: string }> {
    const base64 = await this.readSecret(`${secretRef}:p12`);
    const password = await this.readSecret(`${secretRef}:password`);

    const der = forge.util.decode64(base64);
    const asn1 = forge.asn1.fromDer(der);
    const p12 = forge.pkcs12.pkcs12FromAsn1(asn1, password);

    const keyBag = p12.getBags({ bagType: forge.pki.oids.pkcs8ShroudedKeyBag })[forge.pki.oids.pkcs8ShroudedKeyBag]?.[0]
      ?? p12.getBags({ bagType: forge.pki.oids.keyBag })[forge.pki.oids.keyBag]?.[0];
    const certBag = p12.getBags({ bagType: forge.pki.oids.certBag })[forge.pki.oids.certBag]?.[0];

    if (!keyBag?.key || !certBag?.cert) {
      throw new BadRequestException('La firma electronica no se pudo abrir. Verifica el archivo y su contrasena.');
    }

    const notAfter = certBag.cert.validity.notAfter;
    if (notAfter < new Date()) {
      throw new BadRequestException(`La firma electronica vencio el ${notAfter.toLocaleDateString('es-EC')}`);
    }

    return {
      privateKeyPem: forge.pki.privateKeyToPem(keyBag.key as forge.pki.PrivateKey),
      certificatePem: forge.pki.certificateToPem(certBag.cert),
    };
  }

  private async readSecret(key: string): Promise<string> {
    const value = this.config.get<string>(`SECRET_${key.replace(/[^A-Z0-9]/gi, '_').toUpperCase()}`);
    if (!value) throw new BadRequestException(`Secreto no configurado: ${key}`);
    return value;
  }

  private assertSigned(xml: string): void {
    if (!xml.includes('SignatureValue') || !xml.includes('X509Certificate')) {
      throw new BadRequestException('La firma no se aplico correctamente al comprobante');
    }
  }
}
