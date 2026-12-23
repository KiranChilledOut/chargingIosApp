// Stands in for Apple and for an iPhone, in tests and on the dev server.
//
// Makes the same kind of statement App Attest makes, signed by a root of its
// own. The Worker only ever trusts Apple's root, so nothing made here opens a
// real server.

import { createHash, generateKeyPairSync, randomBytes, sign } from 'node:crypto';
import { signedText } from '../src/worker.js';

// MARK: - DER

const der = (tag, ...parts) => {
  const content = Buffer.concat(parts.map((part) => Buffer.from(part)));
  const length = content.length < 0x80 ? [content.length]
    : content.length < 0x100 ? [0x81, content.length] : [0x82, content.length >> 8, content.length & 0xff];
  return Buffer.concat([Buffer.from([tag, ...length]), content]);
};
const sequence = (...parts) => der(0x30, ...parts);
const oid = (hex) => der(0x06, Buffer.from(hex, 'hex'));
const name = (common) => sequence(der(0x31, sequence(oid('550403'), der(0x0c, Buffer.from(common)))));
const time = (ms) => der(0x17, Buffer.from(`${new Date(ms).toISOString().replace(/[-:T]/g, '').slice(2, 14)}Z`));
const algorithm = (hash) => sequence(oid(hash === 'sha384' ? '2a8648ce3d040303' : '2a8648ce3d040302'));

function certificate({ subject, issuer, publicKey, signWith, hash = 'sha384', authority = false, extensions = [], from, to }) {
  const constraints = sequence(oid('551d13'), der(0x01, [0xff]), der(0x04, authority ? sequence(der(0x01, [0xff])) : sequence()));
  const tbs = sequence(
    der(0xa0, der(0x02, [2])),
    der(0x02, [1, ...randomBytes(8)]),
    algorithm(hash),
    name(issuer),
    sequence(time(from), time(to)),
    name(subject),
    publicKey.export({ type: 'spki', format: 'der' }),
    der(0xa3, sequence(constraints, ...extensions)),
  );
  return sequence(tbs, algorithm(hash), der(0x03, [0], sign(hash, tbs, signWith)));
}

// MARK: - CBOR

const head = (major, value) => (value < 24 ? Buffer.from([(major << 5) | value])
  : value < 0x100 ? Buffer.from([(major << 5) | 24, value])
    : Buffer.from([(major << 5) | 25, value >> 8, value & 0xff]));

function cbor(value) {
  if (typeof value === 'number') return value >= 0 ? head(0, value) : head(1, -1 - value);
  if (typeof value === 'string') return Buffer.concat([head(3, Buffer.byteLength(value)), Buffer.from(value)]);
  if (value instanceof Uint8Array) return Buffer.concat([head(2, value.length), value]);
  if (Array.isArray(value)) return Buffer.concat([head(4, value.length), ...value.map(cbor)]);
  if (value instanceof Map) return Buffer.concat([head(5, value.size), ...[...value].flatMap(([key, item]) => [cbor(key), cbor(item)])]);
  throw new Error('unsupported');
}

const digest = (...parts) => createHash('sha256').update(Buffer.concat(parts.map((part) => Buffer.from(part)))).digest();
const point = (publicKey) => {
  const { x, y } = publicKey.export({ format: 'jwk' });
  return Buffer.concat([Buffer.from([4]), Buffer.from(x, 'base64url'), Buffer.from(y, 'base64url')]);
};
const pair = (namedCurve) => generateKeyPairSync('ec', { namedCurve });

// MARK: - Apple

export class FakeApple {
  constructor(now = Date.now()) {
    this.now = now;
    this.rootKey = pair('secp384r1');
    this.middleKey = pair('secp384r1');
    const dates = { from: now - 86_400_000, to: now + 365 * 86_400_000 };
    this.root = certificate({
      subject: 'Fake Root', issuer: 'Fake Root', publicKey: this.rootKey.publicKey, signWith: this.rootKey.privateKey, authority: true, ...dates,
    });
    this.middle = certificate({
      subject: 'Fake CA 1', issuer: 'Fake Root', publicKey: this.middleKey.publicKey, signWith: this.rootKey.privateKey, authority: true, ...dates,
    });
  }

  /** Everything after `clientDataHash` is for making it wrong on purpose. */
  attest({
    appID, clientDataHash, category = 4, bundleVersion = '1', environment = 'appattest\0\0\0\0\0\0\0', counter = 0,
    leafIsAuthority = false, leafSigner, from = this.now - 3_600_000, to = this.now + 3 * 86_400_000, credential, withExtensions = true, hash = 'sha256',
  }) {
    const key = pair('prime256v1');
    const publicPoint = point(key.publicKey);
    const keyID = digest(publicPoint);
    const count = Buffer.alloc(4);
    count.writeUInt32BE(counter);
    const listed = Buffer.alloc(4);
    listed.writeUInt32LE(category);
    const authData = Buffer.concat([
      digest(Buffer.from(appID)),
      Buffer.from([0x40]),
      count,
      Buffer.from(environment, 'latin1'),
      Buffer.from([0, 32]),
      credential ?? keyID,
      cbor(new Map([[1, 2], [3, -7], [-1, 1], [-2, publicPoint.subarray(1, 33)], [-3, publicPoint.subarray(33)]])),
      ...(withExtensions ? [cbor(new Map([['apple_bundle_version_01', bundleVersion], ['apple_validation_category_01', listed]]))] : []),
    ]);
    const nonce = digest(authData, clientDataHash);
    const leaf = certificate({
      subject: 'Fake phone', issuer: 'Fake CA 1', publicKey: key.publicKey, signWith: leafSigner ?? this.middleKey.privateKey,
      hash, authority: leafIsAuthority, from, to,
      extensions: [sequence(oid('2a864886f763640802'), der(0x04, sequence(der(0xa1, der(0x04, nonce)))))],
    });
    return {
      keyID,
      attestation: cbor(new Map([
        ['fmt', 'apple-appattest'],
        ['attStmt', new Map([['x5c', [leaf, this.middle]], ['receipt', Buffer.from('receipt')]])],
        ['authData', authData],
      ])),
    };
  }
}

// MARK: - A phone

export class FakePhone {
  constructor(send, { app = '1.0 (5)', now = () => Date.now() } = {}) {
    this.send = send;
    this.app = app;
    this.now = now;
    this.key = pair('prime256v1');
    this.publicKey = point(this.key.publicKey);
    this.id = digest(this.publicKey).toString('base64url');
  }

  headers(method, path, body = '', { time: at = Math.floor(this.now() / 1000), nonce = randomBytes(16).toString('base64url') } = {}) {
    const message = signedText(method, path, String(at), nonce, digest(Buffer.from(body)).toString('hex'));
    return {
      'content-type': 'application/json',
      'x-nllens-app': this.app,
      'x-nllens-device': this.id,
      'x-nllens-time': String(at),
      'x-nllens-nonce': nonce,
      'x-nllens-signature': sign('sha256', Buffer.from(message), { key: this.key.privateKey, dsaEncoding: 'ieee-p1363' }).toString('base64url'),
    };
  }

  async request(method, path, value, options) {
    const body = value === undefined ? '' : typeof value === 'string' ? value : JSON.stringify(value);
    return this.send(method, path, body, this.headers(method, path, body, options));
  }

  /** What the app does the first time it needs the server. */
  async enrol(apple, { appID = 'TEAM123456.com.example.nllens', attest = {}, challenge, publicKey = this.publicKey } = {}) {
    const given = challenge ?? (await (await this.send('POST', '/v1/challenge', '{}', {})).json()).challenge;
    const clientDataHash = digest(Buffer.from(`nllens-enrol-v1\n${given}\n${Buffer.from(this.publicKey).toString('base64url')}`));
    const { keyID, attestation } = apple.attest({ appID, clientDataHash, ...attest });
    return this.request('POST', '/v1/devices', {
      challenge: given,
      publicKey: Buffer.from(publicKey).toString('base64url'),
      keyID: keyID.toString('base64'),
      attestation: attestation.toString('base64'),
    });
  }
}
