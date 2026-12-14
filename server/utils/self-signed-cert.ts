import { generateKeyPairSync, randomBytes, sign } from 'node:crypto'

const OID_ECDSA_WITH_SHA256 = '1.2.840.10045.4.3.2'
const OID_COMMON_NAME = '2.5.4.3'
const OID_BASIC_CONSTRAINTS = '2.5.29.19'
const ONE_DAY_MS = 24 * 60 * 60 * 1000

function encodeDerLength(length: number): Buffer {
  if (length < 0x80) return Buffer.from([length])
  const bytes: number[] = []
  let remaining = length
  while (remaining > 0) {
    bytes.unshift(remaining & 0xff)
    remaining >>>= 8
  }
  return Buffer.from([0x80 | bytes.length, ...bytes])
}

function derElement(tag: number, content: Buffer): Buffer {
  return Buffer.concat([Buffer.from([tag]), encodeDerLength(content.length), content])
}

function derSequence(...items: Buffer[]): Buffer {
  return derElement(0x30, Buffer.concat(items))
}

function derSet(...items: Buffer[]): Buffer {
  return derElement(0x31, Buffer.concat(items))
}

function derExplicit(tagNumber: number, content: Buffer): Buffer {
  return derElement(0xa0 | tagNumber, content)
}

function derBoolean(value: boolean): Buffer {
  return derElement(0x01, Buffer.from([value ? 0xff : 0x00]))
}

function derSmallInteger(value: number): Buffer {
  return derElement(0x02, Buffer.from([value]))
}

function derPositiveInteger(bytes: Buffer): Buffer {
  let start = 0
  while (start < bytes.length - 1 && bytes[start] === 0) start++
  const trimmed = bytes.subarray(start)
  const needsZeroPrefix = trimmed.length === 0 || (trimmed[0]! & 0x80) !== 0
  return derElement(0x02, needsZeroPrefix ? Buffer.concat([Buffer.from([0x00]), trimmed]) : trimmed)
}

function derBitString(bytes: Buffer): Buffer {
  return derElement(0x03, Buffer.concat([Buffer.from([0x00]), bytes]))
}

function derOctetString(bytes: Buffer): Buffer {
  return derElement(0x04, bytes)
}

function derUtf8String(value: string): Buffer {
  return derElement(0x0c, Buffer.from(value, 'utf8'))
}

function derOid(oid: string): Buffer {
  const arcs = oid.split('.').map(Number)
  const out: number[] = [arcs[0]! * 40 + arcs[1]!]
  for (let i = 2; i < arcs.length; i++) {
    const arc = arcs[i]!
    const encoded: number[] = [arc & 0x7f]
    let remaining = arc >>> 7
    while (remaining > 0) {
      encoded.unshift((remaining & 0x7f) | 0x80)
      remaining >>>= 7
    }
    out.push(...encoded)
  }
  return derElement(0x06, Buffer.from(out))
}

function derTime(date: Date): Buffer {
  const year = date.getUTCFullYear()
  const pad2 = (n: number) => String(n).padStart(2, '0')
  const tail =
    pad2(date.getUTCMonth() + 1)
    + pad2(date.getUTCDate())
    + pad2(date.getUTCHours())
    + pad2(date.getUTCMinutes())
    + pad2(date.getUTCSeconds())
    + 'Z'

  if (year >= 1950 && year < 2050) {
    return derElement(0x17, Buffer.from(pad2(year % 100) + tail, 'ascii'))
  }
  return derElement(0x18, Buffer.from(String(year).padStart(4, '0') + tail, 'ascii'))
}

function derCommonName(commonName: string): Buffer {
  return derSequence(derSet(derSequence(derOid(OID_COMMON_NAME), derUtf8String(commonName))))
}

function toPem(label: string, der: Buffer): string {
  const base64 = der.toString('base64')
  const lines = base64.match(/.{1,64}/g)?.join('\n') || base64
  return `-----BEGIN ${label}-----\n${lines}\n-----END ${label}-----\n`
}

export interface GeneratedSelfSignedCert {
  certPem: string
  keyPem: string
}

/**
 * Generates an ECDSA P-256 X.509 v3 self-signed certificate encoded in DER/PEM
 * without external ASN.1/X.509 dependencies.
 */
export function generateSelfSignedCert(now: Date = new Date()): GeneratedSelfSignedCert {
  const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' })
  const spkiDer = publicKey.export({ type: 'spki', format: 'der' })
  const keyPem = privateKey.export({ type: 'pkcs8', format: 'pem' })

  const serial = randomBytes(16)
  // Keep 16 bytes, positive MSB, and non-zero leading byte for minimal DER encoding.
  serial[0] = (serial[0]! & 0x7f) || 1

  const notBefore = new Date(now.getTime() - ONE_DAY_MS)
  const notAfter = new Date(now.getTime())
  notAfter.setUTCFullYear(notAfter.getUTCFullYear() + 20)

  const version = derExplicit(0, derSmallInteger(2))
  const signatureAlgorithm = derSequence(derOid(OID_ECDSA_WITH_SHA256))
  const subjectName = derCommonName('Openfy')
  const validity = derSequence(derTime(notBefore), derTime(notAfter))
  // BasicConstraints with cA=FALSE omits the default FALSE boolean in DER.
  const basicConstraintsExt = derSequence(
    derOid(OID_BASIC_CONSTRAINTS),
    derBoolean(true),
    derOctetString(derSequence()),
  )
  const extensions = derExplicit(3, derSequence(basicConstraintsExt))

  const tbsCertificate = derSequence(
    version,
    derPositiveInteger(serial),
    signatureAlgorithm,
    subjectName,
    validity,
    subjectName,
    spkiDer,
    extensions,
  )

  const signature = sign('sha256', tbsCertificate, { key: privateKey, dsaEncoding: 'der' })
  const certDer = derSequence(tbsCertificate, signatureAlgorithm, derBitString(signature))

  return {
    certPem: toPem('CERTIFICATE', certDer),
    keyPem: typeof keyPem === 'string' ? keyPem : keyPem.toString('utf8'),
  }
}
