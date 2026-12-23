// Checks Apple's proof that a phone is running a genuine copy of the app.
//
// App Attest gives the app a statement signed by Apple: "this key lives in the
// Secure Enclave of a real iPhone, inside the app with this team and bundle
// id". This file verifies that statement the way Apple's guide lays out
// ("Validating apps that connect to your server"), and Apple's own published
// sample is one of the tests.
//
// No dependencies on purpose: this is the lock on the door, and a short file
// that can be read end to end is easier to trust than a package tree.

export class AttestationError extends Error {}

/**
 * Apple App Attestation Root CA, from
 * https://www.apple.com/certificateauthority/private/
 * SHA-256 1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932.
 * Valid until 15 March 2045.
 */
export const APPLE_ROOT = base64ToBytes(
  'MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYwJAYDVQQDDB1B'
  + 'cHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwKQXBwbGUgSW5jLjETMBEGA1UE'
  + 'CAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNaFw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMM'
  + 'HUFwcGxlIEFwcCBBdHRlc3RhdGlvbiBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYD'
  + 'VQQIDApDYWxpZm9ybmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dy'
  + 'ctdhNbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9auYen1mMEv'
  + 'Rq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBSskRBT'
  + 'M72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwMDaAAwZQIwQgFGnByv'
  + 'siVbpTKwSga0kP0e8EeDS4+sQmTvb7vn53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3'
  + 'VcE3iexZZtKeYnpqtijVoyFraWVIyd/dganmrduC1bmTBGwD',
);

const OID = {
  ecPublicKey: '2a8648ce3d0201',
  p256: '2a8648ce3d030107',
  p384: '2b81040022',
  ecdsaSHA256: '2a8648ce3d040302',
  ecdsaSHA384: '2a8648ce3d040303',
  basicConstraints: '551d13',
  // 1.2.840.113635.100.8.2: the nonce Apple signed.
  appAttestNonce: '2a864886f763640802',
};

const CURVES = {
  [OID.p256]: { name: 'P-256', size: 32 },
  [OID.p384]: { name: 'P-384', size: 48 },
};
const HASHES = { [OID.ecdsaSHA256]: 'SHA-256', [OID.ecdsaSHA384]: 'SHA-384' };

const PRODUCTION = bytesToHex(concat(utf8('appattest'), new Uint8Array(7)));
const DEVELOPMENT = bytesToHex(utf8('appattestdevelop'));

/** How a copy was installed, in Apple's numbering. */
export const CATEGORY = { testFlight: 2, development: 3, appStore: 4, adHoc: 5 };
const OURS = new Set(Object.values(CATEGORY));

/**
 * @param {object} input
 * @param {Uint8Array} input.attestation   the CBOR object from attestKey
 * @param {Uint8Array} input.keyID         the App Attest key id, decoded
 * @param {Uint8Array} input.clientDataHash what the app asked Apple to sign
 * @param {string[]} input.appIDs          "TEAMID.bundle.id", any of these
 * @param {number} input.now               milliseconds
 * @param {boolean} [input.allowDevelopment] accept Apple's test servers
 * @param {Uint8Array} [input.root]        only tests pass another root
 * @param {Set<number>} [input.categories]
 */
export async function verifyAttestation({
  attestation, keyID, clientDataHash, appIDs, now,
  allowDevelopment = false, root = APPLE_ROOT, categories = OURS,
}) {
  const object = decodeCBOR(attestation);
  if (!(object instanceof Map) || object.get('fmt') !== 'apple-appattest') fail('not an App Attest object');
  const statement = object.get('attStmt');
  const authData = object.get('authData');
  const chain = statement instanceof Map ? statement.get('x5c') : undefined;
  if (!(authData instanceof Uint8Array) || !Array.isArray(chain) || chain.length !== 2
    || !chain.every((item) => item instanceof Uint8Array)) fail('malformed App Attest object');

  // 1. The certificates lead to Apple.
  const leaf = parseCertificate(chain[0]);
  const intermediate = parseCertificate(chain[1]);
  const anchor = parseCertificate(root);
  if (!intermediate.isAuthority || !anchor.isAuthority || leaf.isAuthority) fail('wrong certificate roles');
  for (const certificate of [leaf, intermediate, anchor]) {
    if (now < certificate.notBefore || now > certificate.notAfter) fail('certificate outside its dates');
  }
  await checkSignature(leaf, intermediate);
  await checkSignature(intermediate, anchor);

  // 2-4. Apple signed this request, not another one.
  const nonce = await sha256(concat(authData, clientDataHash));
  if (!equal(nonce, attestedNonce(leaf))) fail('signed for a different request');

  // 5. The key id names the key in the certificate.
  if (leaf.key.curve !== OID.p256) fail('unexpected key type');
  if (keyID.length !== 32 || !equal(await sha256(leaf.key.point), keyID)) fail('key id does not match');

  // 6-9. It is this app, new, from the right environment, with that key.
  const data = parseAuthData(authData);
  let appID;
  for (const candidate of appIDs) {
    if (equal(await sha256(utf8(candidate)), data.appHash)) appID = candidate;
  }
  if (!appID) fail('a different app');
  if (data.counter !== 0) fail('key already used');
  const environment = data.environment === PRODUCTION ? 'production'
    : data.environment === DEVELOPMENT ? 'development' : fail('unknown environment');
  if (environment === 'development' && !allowDevelopment) fail('attested against Apple\'s test servers');
  if (!equal(data.credentialID, keyID)) fail('credential does not match');
  if (!equal(data.point, leaf.key.point)) fail('credential key does not match');

  // 10. How this copy was installed. Newer systems say; older ones do not,
  // and a missing answer is not a wrong one.
  if (data.category !== undefined && !categories.has(data.category)) fail(`not installed from an accepted source (${data.category})`);

  return { appID, environment, category: data.category, bundleVersion: data.bundleVersion };
}

function parseAuthData(bytes) {
  // Fixed part: app hash 32, flags 1, counter 4, environment 16, id length 2.
  if (bytes.length < 55) fail('authenticator data too short');
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const length = view.getUint16(53);
  const keyStart = 55 + length;
  if (length !== 32 || bytes.length <= keyStart) fail('authenticator data too short');

  const { value: key, length: keyLength } = decodeCBORPrefix(bytes.subarray(keyStart));
  // COSE: 1 key type (2, elliptic), 3 algorithm (-7, ES256), -1 curve (1, P-256).
  if (!(key instanceof Map) || key.get(1) !== 2 || key.get(3) !== -7 || key.get(-1) !== 1) fail('unexpected credential key');
  const x = key.get(-2);
  const y = key.get(-3);
  if (!(x instanceof Uint8Array) || !(y instanceof Uint8Array) || x.length !== 32 || y.length !== 32) fail('unexpected credential key');

  let category;
  let bundleVersion;
  const rest = bytes.subarray(keyStart + keyLength);
  if (rest.length > 0) {
    const extensions = decodeCBOR(rest);
    if (!(extensions instanceof Map)) fail('unexpected extensions');
    const raw = extensions.get('apple_validation_category_01');
    if (raw instanceof Uint8Array && raw.length === 4) {
      category = new DataView(raw.buffer, raw.byteOffset, 4).getUint32(0, true);
    } else if (typeof raw === 'number') {
      category = raw;
    }
    const version = extensions.get('apple_bundle_version_01');
    if (typeof version === 'string') bundleVersion = version.slice(0, 40);
  }

  return {
    appHash: bytes.subarray(0, 32),
    counter: view.getUint32(33),
    environment: bytesToHex(bytes.subarray(37, 53)),
    credentialID: bytes.subarray(55, keyStart),
    point: concat(new Uint8Array([4]), x, y),
    category,
    bundleVersion,
  };
}

/** The 32 bytes Apple put in the certificate for this request. */
function attestedNonce(certificate) {
  const extension = certificate.extensions.get(OID.appAttestNonce);
  if (!extension) fail('no nonce in the certificate');
  // SEQUENCE { [1] { OCTET STRING } }
  const sequence = only(extension, 0x30);
  const tagged = only(sequence.content, 0xa1);
  const value = only(tagged.content, 0x04).content;
  if (value.length !== 32) fail('no nonce in the certificate');
  return value;
}

// MARK: - Certificates

function parseCertificate(der) {
  const [tbs, algorithm, signature, ...extra] = list(only(der, 0x30).content);
  if (!tbs || !algorithm || !signature || extra.length || tbs.tag !== 0x30 || signature.tag !== 0x03) fail('malformed certificate');

  const fields = list(tbs.content);
  if (fields[0]?.tag !== 0xa0) fail('malformed certificate');
  const [, , inner, issuer, validity, subject, keyInfo, ...optional] = fields;
  if (!inner || !issuer || !validity || !subject || !keyInfo) fail('malformed certificate');
  // The algorithm inside the signed part must be the one used outside it.
  if (!equal(inner.whole, algorithm.whole)) fail('malformed certificate');

  const [notBefore, notAfter] = list(validity.content).map(parseTime);
  const extensions = new Map();
  const wrapped = optional.find((field) => field.tag === 0xa3);
  if (wrapped) {
    for (const entry of list(only(wrapped.content, 0x30).content)) {
      const parts = list(entry.content);
      const value = parts[parts.length - 1];
      if (parts[0]?.tag !== 0x06 || value?.tag !== 0x04) fail('malformed certificate');
      extensions.set(bytesToHex(parts[0].content), value.content);
    }
  }

  const constraints = extensions.get(OID.basicConstraints);
  const flag = constraints ? list(only(constraints, 0x30).content)[0] : undefined;
  return {
    signed: tbs.whole,
    hash: HASHES[bytesToHex(list(algorithm.content)[0]?.content ?? new Uint8Array())],
    signature: bits(signature),
    issuer: issuer.whole,
    subject: subject.whole,
    notBefore,
    notAfter,
    key: parseKey(keyInfo),
    isAuthority: flag?.tag === 0x01 && flag.content[0] === 0xff,
    extensions,
  };
}

function parseKey(node) {
  const [algorithm, key] = list(node.content);
  const [type, curve] = list(algorithm?.content ?? new Uint8Array());
  if (!key || key.tag !== 0x03 || bytesToHex(type?.content ?? new Uint8Array()) !== OID.ecPublicKey) fail('unexpected certificate key');
  const name = bytesToHex(curve?.content ?? new Uint8Array());
  if (!CURVES[name]) fail('unexpected certificate key');
  return { curve: name, point: bits(key) };
}

async function checkSignature(certificate, issuer) {
  if (!certificate.hash) fail('unexpected signature algorithm');
  if (!equal(certificate.issuer, issuer.subject)) fail('certificates do not chain');
  const curve = CURVES[issuer.key.curve];
  let key;
  try {
    key = await crypto.subtle.importKey('raw', issuer.key.point, { name: 'ECDSA', namedCurve: curve.name }, false, ['verify']);
  } catch {
    fail('unexpected certificate key');
  }
  const [r, s, ...extra] = list(only(certificate.signature, 0x30).content);
  if (!r || !s || extra.length || r.tag !== 0x02 || s.tag !== 0x02) fail('malformed signature');
  const raw = concat(fixed(r.content, curve.size), fixed(s.content, curve.size));
  const valid = await crypto.subtle.verify({ name: 'ECDSA', hash: certificate.hash }, key, raw, certificate.signed);
  if (!valid) fail('certificate not signed by its issuer');
}

/** A DER integer as exactly `size` bytes. */
function fixed(integer, size) {
  let start = 0;
  while (start < integer.length - 1 && integer[start] === 0) start += 1;
  const trimmed = integer.subarray(start);
  if (trimmed.length > size) fail('malformed signature');
  const out = new Uint8Array(size);
  out.set(trimmed, size - trimmed.length);
  return out;
}

function bits(node) {
  if (node.content[0] !== 0) fail('malformed bit string');
  return node.content.subarray(1);
}

function parseTime(node) {
  const text = new TextDecoder().decode(node.content);
  const match = node.tag === 0x17 ? /^(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(text)
    : node.tag === 0x18 ? /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(text) : null;
  if (!match) fail('malformed date');
  const [year, month, day, hour, minute, second] = match.slice(1).map(Number);
  const full = node.tag === 0x18 ? year : year < 50 ? 2000 + year : 1900 + year;
  return Date.UTC(full, month - 1, day, hour, minute, second);
}

// MARK: - DER

function readDER(bytes, at) {
  const tag = bytes[at];
  let length = bytes[at + 1];
  let start = at + 2;
  // A multi-byte tag or an open-ended length appears in none of these.
  if (tag === undefined || length === undefined || (tag & 0x1f) === 0x1f || length === 0x80) fail('malformed DER');
  if (length > 0x80) {
    const count = length & 0x7f;
    if (count > 4 || start + count > bytes.length) fail('malformed DER');
    length = 0;
    for (let index = 0; index < count; index += 1) length = length * 256 + bytes[start + index];
    start += count;
  }
  const end = start + length;
  if (end > bytes.length) fail('malformed DER');
  return { tag, content: bytes.subarray(start, end), whole: bytes.subarray(at, end), end };
}

function list(bytes) {
  const nodes = [];
  for (let at = 0; at < bytes.length;) {
    const node = readDER(bytes, at);
    nodes.push(node);
    at = node.end;
  }
  return nodes;
}

/** The one element these bytes hold, which must carry this tag. */
function only(bytes, tag) {
  const node = readDER(bytes, 0);
  if (node.tag !== tag || node.end !== bytes.length) fail('malformed DER');
  return node;
}

// MARK: - CBOR

/** The part of CBOR App Attest uses. Anything else is refused. */
export function decodeCBOR(bytes) {
  const { value, length } = decodeCBORPrefix(bytes);
  if (length !== bytes.length) fail('bytes left over');
  return value;
}

function decodeCBORPrefix(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let at = 0;

  const size = (info) => {
    if (info < 24) return info;
    const width = { 24: 1, 25: 2, 26: 4 }[info];
    if (!width || at + width > bytes.length) fail('unexpected CBOR');
    const value = width === 1 ? view.getUint8(at) : width === 2 ? view.getUint16(at) : view.getUint32(at);
    at += width;
    return value;
  };
  const take = (count) => {
    if (at + count > bytes.length) fail('unexpected CBOR');
    at += count;
    return bytes.subarray(at - count, at);
  };

  const item = (depth) => {
    if (depth > 8 || at >= bytes.length) fail('unexpected CBOR');
    const byte = bytes[at];
    at += 1;
    const info = byte & 0x1f;
    switch (byte >> 5) {
      case 0: return size(info);
      case 1: return -1 - size(info);
      case 2: return take(size(info));
      case 3: return new TextDecoder().decode(take(size(info)));
      case 4: {
        const count = size(info);
        const out = [];
        for (let index = 0; index < count; index += 1) out.push(item(depth + 1));
        return out;
      }
      case 5: {
        const count = size(info);
        const out = new Map();
        for (let index = 0; index < count; index += 1) {
          const key = item(depth + 1);
          if (out.has(key)) fail('unexpected CBOR');
          out.set(key, item(depth + 1));
        }
        return out;
      }
      default: return fail('unexpected CBOR');
    }
  };

  return { value: item(0), length: at };
}

// MARK: - Bytes

export function utf8(text) {
  return new TextEncoder().encode(text);
}

export function concat(...parts) {
  const out = new Uint8Array(parts.reduce((total, part) => total + part.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

export function equal(a, b) {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let index = 0; index < a.length; index += 1) difference |= a[index] ^ b[index];
  return difference === 0;
}

export async function sha256(bytes) {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
}

export function bytesToHex(bytes) {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
}

/** Reads both base64 alphabets, padded or not. Throws on anything else. */
export function base64ToBytes(text) {
  const plain = String(text).replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '');
  if (!/^[A-Za-z0-9+/]*$/.test(plain)) throw new AttestationError('not base64');
  const binary = atob(plain);
  const out = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) out[index] = binary.charCodeAt(index);
  return out;
}

export function bytesToBase64URL(bytes) {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function fail(reason) {
  throw new AttestationError(reason);
}
