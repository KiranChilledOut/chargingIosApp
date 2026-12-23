import assert from 'node:assert/strict';
import { generateKeyPairSync, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  APPLE_ROOT, AttestationError, base64ToBytes, bytesToHex, decodeCBOR, sha256, utf8, verifyAttestation,
} from '../src/attest.js';
import { FakeApple } from './fake-apple.js';

const read = (name) => JSON.parse(readFileSync(new URL(name, import.meta.url)));
const sample = read('./apple-sample.json');
const genuine = {
  attestation: base64ToBytes(sample.attestation),
  keyID: base64ToBytes(sample.keyID),
  clientDataHash: utf8(sample.clientData),
  appIDs: [sample.appID],
  now: Date.parse(sample.validAt),
  // Apple's sample was made by Apple's own build of the app.
  categories: new Set([sample.category]),
};
const refused = (input, reason) => assert.rejects(verifyAttestation(input), (error) => {
  assert.ok(error instanceof AttestationError, `${error.name}: ${error.message}`);
  if (reason) assert.match(error.message, reason);
  return true;
});

test('the root certificate is the one Apple publishes', async () => {
  assert.equal(bytesToHex(await sha256(APPLE_ROOT)), '1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932');
});

test('accepts the genuine sample from Apple\'s guide', async () => {
  const proof = await verifyAttestation(genuine);
  assert.equal(proof.appID, sample.appID);
  assert.equal(proof.environment, 'production');
  assert.equal(proof.category, sample.category);
});

test('refuses the genuine sample for anything but what it says', async () => {
  await refused({ ...genuine, appIDs: ['1234567890.com.example.other'] }, /different app/);
  await refused({ ...genuine, appIDs: [] }, /different app/);
  await refused({ ...genuine, clientDataHash: utf8('another challenge') }, /different request/);
  await refused({ ...genuine, keyID: randomBytes(32) }, /key id/);
  await refused({ ...genuine, now: Date.parse('2026-05-01') }, /dates/);
  await refused({ ...genuine, categories: undefined }, /accepted source/);
});

test('no single changed byte in the genuine sample gets through', async () => {
  // Everything but the receipt, which is for another service and is not read.
  const bytes = genuine.attestation;
  const receiptAt = Buffer.from(bytes).indexOf('receipt');
  const receiptEnd = Buffer.from(bytes).indexOf('authData') - 1;
  let tried = 0;
  for (let at = 0; at < bytes.length; at += 7) {
    if (at > receiptAt && at < receiptEnd) continue;
    const changed = Uint8Array.from(bytes);
    changed[at] ^= 1 << (at % 8);
    await refused({ ...genuine, attestation: changed });
    tried += 1;
  }
  assert.ok(tried > 200, `only ${tried} tried`);
});

test('cut-off and junk input is refused, never a crash', async () => {
  for (let length = 0; length < 1200; length += 37) await refused({ ...genuine, attestation: genuine.attestation.subarray(0, length) });
  for (let round = 0; round < 200; round += 1) await refused({ ...genuine, attestation: randomBytes(1 + (round % 90)) });
  assert.throws(() => decodeCBOR(new Uint8Array([0x5b, 255, 255, 255, 255, 255, 255, 255, 255])), AttestationError);
  assert.throws(() => decodeCBOR(new Uint8Array(20).fill(0x81)), AttestationError);
});

const now = Date.now();
const apple = new FakeApple(now);
const appID = 'TEAM123456.com.example.nllens';
const clientDataHash = await sha256(utf8('a request'));
const made = (options = {}) => {
  const { keyID, attestation } = apple.attest({ appID, clientDataHash, ...options });
  return { attestation, keyID, clientDataHash, appIDs: [appID], now, root: apple.root };
};

test('accepts how the app is really installed, and says which', async () => {
  for (const category of [2, 3, 4, 5]) assert.equal((await verifyAttestation(made({ category }))).category, category);
  // Older versions of iOS do not say.
  assert.equal((await verifyAttestation(made({ withExtensions: false }))).category, undefined);
  for (const category of [0, 1, 6, 10]) await refused(made({ category }), /accepted source/);
});

test('a chain that does not lead to Apple is refused', async () => {
  // Exactly right in every way, except who signed it.
  await refused({ ...made(), root: APPLE_ROOT }, /chain|issuer/);
  await refused(made({ leafSigner: generateKeyPairSync('ec', { namedCurve: 'secp384r1' }).privateKey }), /issuer/);
  await refused(made({ leafIsAuthority: true }), /roles/);
  await refused(made({ from: now - 9_000_000, to: now - 1000 }), /dates/);
});

test('a used key, a borrowed key and Apple\'s test servers are refused', async () => {
  await refused(made({ counter: 1 }), /already used/);
  await refused(made({ credential: randomBytes(32) }), /credential/);
  await refused(made({ environment: 'appattestdevelop' }), /test servers/);
  assert.equal((await verifyAttestation({ ...made({ environment: 'appattestdevelop' }), allowDevelopment: true })).environment, 'development');
  await refused({ ...made({ environment: 'something-else!!' }), allowDevelopment: true }, /environment/);
});
