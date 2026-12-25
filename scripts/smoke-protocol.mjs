/**
 * Smoke-test the generated miprotocol.js in a stripped-down JSContext-like sandbox
 * (no Node Web APIs such as URL / URLSearchParams / TextEncoder / fetch).
 * Verifies polyfills + __miCall dispatch + MiHttpTransport contract without network.
 */
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join, resolve } from 'node:path';
import vm from 'node:vm';

const here = dirname(fileURLToPath(import.meta.url));
const bundle = readFileSync(resolve(here, '..', 'Resources', 'miprotocol.js'), 'utf8');

const calls = [];
const sandbox = {
  console,
  Uint8Array,
  Int16Array,
  Map,
  Set,
  Promise,
  Date,
  Math,
  JSON,
  Error,
  setTimeout,
  clearTimeout,
  // No URL, URLSearchParams, TextEncoder, TextDecoder, fetch, crypto → Swift injects equivalents.
  crypto: { getRandomValues: (arr) => { for (let i = 0; i < arr.length; i++) arr[i] = (i * 37 + 13) & 0xff; return arr; } },
  __miNativeRequest: (reqJson, resolve, reject) => {
    const req = JSON.parse(reqJson);
    calls.push(req);
    resolve(JSON.stringify({ status: 200, ok: true, headers: {}, setCookies: [], text: '{}' }));
  },
};
vm.createContext(sandbox);
vm.runInContext(bundle, sandbox);

if (typeof sandbox.__miCall !== 'function') throw new Error('__miCall missing');
if (typeof sandbox.URL !== 'function' || typeof sandbox.TextEncoder !== 'function') {
  throw new Error('polyfills missing');
}

const result = await new Promise((resolvePromise) => {
  sandbox.__miCall('pull', JSON.stringify({
    credentials: {
      userId: '123', ssecurity: 'sec', serviceToken: 'tok', passToken: 'pt',
      deviceId: 'dev', region: 'cn',
    },
    days: 1,
    timeZone: 'Asia/Shanghai',
  }), (err, ok) => resolvePromise({ err, ok }));
});

// Mock returns '{}' so Mi response decryption is expected to reject; reaching that
// error proves URL/URLSearchParams/TextEncoder/crypto/transport all worked end-to-end.
if (!result.err || !result.err.includes('Failed to decrypt Mi response')) {
  throw new Error('Unexpected __miCall result: ' + JSON.stringify(result));
}

const cancel = await new Promise((resolvePromise) => {
  sandbox.__miCall('cancelChallenge', JSON.stringify({ challengeId: 'none' }), (err, ok) =>
    resolvePromise({ err, ok }),
  );
});
if (cancel.err || JSON.parse(cancel.ok).ok !== true) throw new Error('cancelChallenge failed');

console.log('[smoke-protocol] OK, transport calls:', calls.length);
console.log('[smoke-protocol] sample request URL:', calls[0]?.url);
