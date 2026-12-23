/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 加密实现导出确定性测试向量。
 * 用法：node --experimental-strip-types tools/export-crypto-vectors.mjs [原项目 core/src 路径]
 * 所有输入均为虚构样本，不含真实账号或凭证。
 */
import { writeFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const srcDir = process.argv[2] ?? resolve(here, '../../miband-pulse/packages/core/src/miclient');
const crypto = await import(pathToFileURL(resolve(srcDir, 'crypto.ts')).href);

const ssecurity = 'a2V5LXNzZWN1cml0eS1zYW1wbGUtMzItYnl0ZXM=';
const nonce = 'AQECAwQFBgcICQoLDA0ODw=='; // 12 bytes, deterministic
const path = '/app/service/login';
const plaintext = '{"userId":"sample-user","password":"sample-password"}';

const signedNonce = crypto.computeSignedNonce(ssecurity, nonce);
const request = crypto.buildEncryptedRequest(path, ssecurity, plaintext, nonce);
const encryptedData = crypto.bytesToBase64(crypto.rc4Transform(signedNonce, crypto.utf8ToBytes(plaintext)));

const vectors = {
  source: 'D:/Projects/miband-pulse/packages/core/src/miclient/crypto.ts',
  note: '虚构样本，用于 Swift 原生移植逐字节一致性验证',
  sha1: Object.fromEntries(
    ['', 'abc', plaintext, 'POST&/app/service/login&data=abc&' + signedNonce].map((s) => [
      s,
      crypto.bytesToHex(crypto.sha1(s)),
    ]),
  ),
  sha256: Object.fromEntries(
    ['', 'abc', plaintext].map((s) => [s, crypto.bytesToHex(crypto.sha256(s))]),
  ),
  md5: Object.fromEntries(['', 'abc', 'sample-password', plaintext].map((s) => [s, crypto.bytesToHex(crypto.md5(s))])),
  md5HexUpper: {
    'sample-password': crypto.md5HexUpper('sample-password'),
  },
  base64: {
    raw: plaintext,
    encoded: crypto.bytesToBase64(crypto.utf8ToBytes(plaintext)),
  },
  skippedRC4: {
    keyBase64: signedNonce,
    inputHex: crypto.bytesToHex(crypto.utf8ToBytes(plaintext)),
    outputHex: crypto.bytesToHex(crypto.rc4Transform(signedNonce, crypto.utf8ToBytes(plaintext))),
  },
  signedNonce: {
    ssecurity,
    nonce,
    expected: signedNonce,
  },
  buildEncryptedRequest: {
    path,
    ssecurity,
    plaintext,
    nonce,
    ...request,
  },
  decryptMiResponse: {
    signedNonce,
    responseBase64: encryptedData,
    expectedText: plaintext,
  },
  computeClientSign: {
    nonce: '1234567890',
    ssecurity,
    expected: crypto.computeClientSign('1234567890', ssecurity),
  },
};

const out = resolve(here, '../Tests/Golden/crypto_vectors.json');
writeFileSync(out, JSON.stringify(vectors, null, 2) + '\n', 'utf8');
console.log('wrote', out);
