// 生成 Crypto 黄金向量：从参考实现 miband-pulse 的 core 包导出纯函数计算结果。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-crypto.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
// MIHEALTH_REF 相对当前目录解析；默认值相对本脚本所在目录解析，两种运行方式都可靠。
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;

const core: any = await import(refIndexUrl);

const {
  bytesToBase64,
  bytesToHex,
  sha1,
  sha256,
  md5,
  md5HexUpper,
  rc4Transform,
  utf8ToBytes,
  buildEncryptedRequest,
  computeClientSign,
} = core;

if (typeof buildEncryptedRequest !== 'function' || typeof rc4Transform !== 'function') {
  throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载加密函数（MIHEALTH_REF=${ref}）`);
}

// 固定输入（不可含真实账号凭据）
const ssecurity = 'bWloZWFsdGgtc3NlY3VyaXR5LXZlY3Rvci0wMDAx'; // base64("mihealth-ssecurity-vector-0001")
const nonce = 'AAECAwQFBgcICQoL'; // 12 字节固定序列 0..11
const path = '/app/v1/data/get_fitness_data_by_time';
const plaintext = '{"key":"heart_rate","start_time":1700000000,"end_time":1700086400,"reverse":true}';

const hashes = ['', 'abc', '小米手环 MiHealth'].map((input) => ({
  input,
  sha1: bytesToHex(sha1(input)),
  sha256: bytesToHex(sha256(input)),
  md5: bytesToHex(md5(input)),
}));

// rc4: key 为固定 signedNonce，input 为 100 字节递增序列 0..99
const signedNonce = core.computeSignedNonce(ssecurity, nonce);
const rc4Input = new Uint8Array(100);
for (let i = 0; i < 100; i++) rc4Input[i] = i;
const rc4Output = rc4Transform(signedNonce, rc4Input);
const rc4 = {
  keyB64: signedNonce,
  inputB64: bytesToBase64(rc4Input),
  outputB64: bytesToBase64(rc4Output),
};

const req = buildEncryptedRequest(path, ssecurity, plaintext, nonce);
const request = {
  nonce: req.nonce,
  data: req.data,
  rc4Hash: req.rc4Hash,
  signature: req.signature,
  signedNonce: req.signedNonce,
};

const decryptOutput = '{"code":0,"result":{}}';
const decryptInput = bytesToBase64(rc4Transform(signedNonce, utf8ToBytes(decryptOutput)));
const clientSign = computeClientSign('1700000000', ssecurity);
const md5Admin = md5HexUpper('admin');

const fixture = {
  hashes,
  rc4,
  ssecurity,
  nonce,
  path,
  plaintext,
  request,
  decryptInput,
  decryptOutput,
  clientSign,
  md5Admin,
};

const outPath = resolve(__dirname, 'fixtures/crypto.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath}`);
