/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 登录实现导出一致性测试向量（M2 登录流程）。
 * 用法：node --experimental-strip-types tools/export-auth-vectors.mjs [原项目 core/src 路径]
 *
 * 覆盖模块：miclient/auth/{constants,cookieJar,challengeStore,sts,otp,passport}.ts
 * 做法与其它导出脚本相同：把依赖的 TS 源文件复制到临时目录，把 `from '...js'` 改写为 `.ts`，
 * 把仅类型的具名导入改写为 `import type`，并为模块内部私有函数追加导出，
 * 再用 Node 类型剥离直接运行原版实现。
 *
 * 产出两类向量：
 *  1. pure —— 纯函数逐项比对（常量工具、Cookie 罐、STS/OTP 辅助、挑战存储）；
 *  2. flows —— 用脚本化 HTTP 传输驱动真实登录流程，记录「请求序列 + 结果」，
 *     Swift 侧用同一份路由表重放并逐条比对。
 *
 * 所有输入均为虚构样本，不含真实账号、凭证或设备标识。
 */
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const coreSrc = process.argv[2] ?? resolve(here, '../../miband-pulse/packages/core/src');
const tmp = mkdtempSync(join(tmpdir(), 'mihealth-auth-'));

/** 仅类型的具名导入；Node 类型剥离不会擦除普通 import，必须显式改成 `import type`。 */
const TYPE_NAMES = new Set([
  'MiHttpRequest',
  'MiHttpResponse',
  'MiHttpTransport',
  'MiCredentials',
  'RawFitnessEntry',
  'RawSportRecord',
  'MiRegionCode',
  'OtpChannel',
  'OtpFlag',
  'PendingLoginChallenge',
  'SendOtpOptions',
  'SendOtpResult',
  'PasswordLoginOutcome',
  'AuthSessionScopeOptions',
  'PendingSession',
  'AuthChallengeStore',
]);

const FILES = [
  'miclient/crypto.ts',
  'miclient/http.ts',
  'miclient/types.ts',
  'domain/types.ts',
  'miclient/auth/constants.ts',
  'miclient/auth/cookieJar.ts',
  'miclient/auth/challengeStore.ts',
  'miclient/auth/sts.ts',
  'miclient/auth/otp.ts',
  'miclient/auth/passport.ts',
];

/** 为模块内部私有函数追加具名导出，便于直接取向量。 */
const EXTRA_EXPORTS = {
  'miclient/auth/otp.ts': [
    'parseSupportedOtpFlags',
    'buildVerifyPageUrl',
    'isSecuritySetupInterstitialUrl',
    'formatVerifyOtpError',
    'flagApiSuffix',
  ],
  'miclient/auth/sts.ts': ['parseExtensionPragmaSsecurity'],
};

function transform(src, rel) {
  let out = src.replace(/(from\s+['"][^'"]+)\.js(['"])/g, '$1.ts$2');
  out = out.replace(/import\s*\{([\s\S]*?)\}\s*from\s*(['"][^'"]+['"])/g, (match, names, from) => {
    const parts = names
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);
    const values = [];
    const types = [];
    for (const part of parts) {
      if (part.startsWith('type ')) {
        types.push(part.slice(5).trim());
        continue;
      }
      const original = part.split(/\s+as\s+/)[0].trim();
      if (TYPE_NAMES.has(original)) types.push(part);
      else values.push(part);
    }
    const lines = [];
    if (values.length) lines.push(`import { ${values.join(', ')} } from ${from};`);
    if (types.length) lines.push(`import type { ${types.join(', ')} } from ${from};`);
    return lines.length ? lines.join('\n') : match;
  });
  const extra = EXTRA_EXPORTS[rel];
  if (extra) {
    out += `\nexport { ${extra.join(', ')} };\n`;
  }
  return out;
}

for (const rel of FILES) {
  const src = readFileSync(resolve(coreSrc, rel), 'utf8');
  const dest = resolve(tmp, rel);
  mkdirSync(dirname(dest), { recursive: true });
  writeFileSync(dest, transform(src, rel), 'utf8');
}

// `sts.ts` / `otp.ts` 只需要 client.ts 的 MiAuthExpiredError；用最小桩替换以避免拉入 parsers 依赖链。
writeFileSync(
  resolve(tmp, 'miclient/client.ts'),
  `export class MiAuthExpiredError extends Error {
  constructor(message) {
    super(message);
    this.name = 'MiAuthExpiredError';
  }
}
`,
  'utf8',
);

const load = (rel) => import(pathToFileURL(resolve(tmp, rel)).href);
const constants = await load('miclient/auth/constants.ts');
const cookieJarMod = await load('miclient/auth/cookieJar.ts');
const challengeMod = await load('miclient/auth/challengeStore.ts');
const sts = await load('miclient/auth/sts.ts');
const otp = await load('miclient/auth/otp.ts');
const passport = await load('miclient/auth/passport.ts');

const { SimpleCookieJar } = cookieJarMod;

// ---------------------------------------------------------------- pure: constants

const stripInputs = [
  '',
  '   ',
  '&&&START&&&{"a":1}',
  '  &&&START&&&  {"a":1}  ',
  '&&&START&&&',
  'plain text',
  '&&&START&&&extra&&&START&&&{"a":1}',
];
const nonceInputs = [
  '{"nonce":123}',
  '{"nonce":"123"}',
  '{"nonce": -45 }',
  '{"nonce":12345678901234567890}',
  '{"nonce":1.5}',
  '{"nonce":"-9007199254740993"}',
  '{"other":1,"nonce"  :  42}',
  'no nonce here',
  '',
];
const absUrlInputs = [
  '/pass/serviceLogin',
  'pass/serviceLogin',
  'https://account.xiaomi.com/pass/x',
  'http://account.xiaomi.com/pass/x',
  '',
  '/',
];
const domainInputs = ['.xiaomi.com', '  XIAOMI.COM  ', 'account.xiaomi.com', '.', '', '..xiaomi.com'];
const tokenInputs = ['', '   ', 'EXPIRED', 'expired', ' Expired ', 'abc', '0'];

const parsePassportCases = [
  { name: 'object', status: 200, text: '&&&START&&&{"code":0,"desc":"ok"}' },
  { name: 'object_with_whitespace', status: 200, text: '  &&&START&&&  {"code":1}  ' },
  { name: 'array', status: 200, text: '&&&START&&&[1,2]' },
  { name: 'null', status: 200, text: '&&&START&&&null' },
  { name: 'number', status: 200, text: '123' },
  { name: 'broken', status: 502, text: '&&&START&&&{"code":' },
  { name: 'html', status: 500, text: '<html>error</html>' },
];

function res(status, text, extra = {}) {
  return { status, ok: status >= 200 && status < 300, headers: {}, setCookies: [], text, ...extra };
}

const constantsVectors = {
  stripXiaomiJsonPrefix: stripInputs.map((input) => ({
    input,
    expected: constants.stripXiaomiJsonPrefix(input),
  })),
  extractRawNonce: nonceInputs.map((input) => ({ input, expected: constants.extractRawNonce(input) })),
  absAccountUrl: absUrlInputs.map((input) => ({ input, expected: constants.absAccountUrl(input) })),
  normalizeCookieDomain: domainInputs.map((input) => ({
    input,
    expected: constants.normalizeCookieDomain(input),
  })),
  isValidTokenValue: tokenInputs.map((input) => ({ input, expected: constants.isValidTokenValue(input) })),
  parsePassportJson: parsePassportCases.map((c) => {
    try {
      const parsed = constants.parsePassportJson(res(c.status, c.text), 'ctx');
      return { name: c.name, status: c.status, text: c.text, ok: true, expected: parsed };
    } catch (err) {
      return { name: c.name, status: c.status, text: c.text, ok: false, expected: err.message };
    }
  }),
  literals: {
    DEFAULT_SID: constants.DEFAULT_SID,
    DEFAULT_STS_CALLBACK: constants.DEFAULT_STS_CALLBACK,
    ACCOUNT_DOMAIN: constants.ACCOUNT_DOMAIN,
    DEFAULT_PASSPORT_UA: constants.DEFAULT_PASSPORT_UA,
  },
};

// ---------------------------------------------------------------- pure: cookieJar

const cookieScenarios = [
  {
    name: 'basic_set_and_header',
    ops: [
      { op: 'set', name: 'a', value: '1' },
      { op: 'set', name: 'b', value: '2', domain: 'account.xiaomi.com', hostOnly: true },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'headerForHost', host: 'sts-hlth.io.mi.com' },
      { op: 'dump' },
    ],
  },
  {
    name: 'quoted_and_expired_values',
    ops: [
      { op: 'set', name: 'q', value: '"quoted"' },
      { op: 'set', name: 'e', value: 'EXPIRED' },
      { op: 'set', name: 'blank', value: '   ' },
      { op: 'headerForHost', host: 'xiaomi.com' },
      { op: 'dump' },
    ],
  },
  {
    name: 'setOverride_sweeps_subdomains',
    ops: [
      { op: 'set', name: 'ick', value: 'old_host', domain: 'account.xiaomi.com', hostOnly: true },
      { op: 'set', name: 'ick', value: 'old_parent', domain: '.xiaomi.com' },
      { op: 'set', name: 'ick', value: 'old_sibling', domain: 'sts-hlth.io.mi.com' },
      { op: 'setOverride', name: 'ick', value: 'fresh', domain: '.xiaomi.com' },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'headerForHost', host: 'sts-hlth.io.mi.com' },
      { op: 'find', name: 'ick' },
      { op: 'dump' },
    ],
  },
  {
    name: 'delete_variants',
    ops: [
      { op: 'set', name: 'x', value: '1', domain: '.xiaomi.com' },
      { op: 'set', name: 'x', value: '2', domain: 'account.xiaomi.com', hostOnly: true },
      { op: 'delete', name: 'x', domain: 'account.xiaomi.com', hostOnly: true },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'delete', name: 'x' },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'dump' },
    ],
  },
  {
    name: 'ingest_domain_and_expiry',
    ops: [
      { op: 'ingest', requestHost: 'account.xiaomi.com', setCookies: ['a=1; Domain=.xiaomi.com; Path=/'] },
      { op: 'ingest', requestHost: 'account.xiaomi.com', setCookies: ['b=2; Path=/'] },
      {
        op: 'ingest',
        requestHost: 'sts-hlth.io.mi.com',
        setCookies: ['miothealth_serviceToken=st1; Domain=.hlth.io.mi.com'],
      },
      { op: 'ingest', requestHost: 'account.xiaomi.com', setCookies: ['c=3; Domain=evil.example.com'] },
      { op: 'ingest', requestHost: 'account.xiaomi.com', setCookies: ['d=4; Max-Age=0'] },
      {
        op: 'ingest',
        requestHost: 'account.xiaomi.com',
        setCookies: ['e=5; Expires=Thu, 01 Jan 1970 00:00:00 GMT'],
      },
      {
        op: 'ingest',
        requestHost: 'account.xiaomi.com',
        setCookies: ['f=6; Expires=Fri, 01 Jan 2100 00:00:00 GMT'],
      },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'headerForHost', host: 'sts-hlth.io.mi.com' },
      { op: 'findServiceToken', sid: 'miothealth' },
      { op: 'dump' },
    ],
  },
  {
    name: 'ingest_single_valued_auth_sweep',
    ops: [
      { op: 'set', name: 'identity_session', value: 'host_only', domain: 'account.xiaomi.com', hostOnly: true },
      {
        op: 'ingest',
        requestHost: 'account.xiaomi.com',
        setCookies: ['identity_session=fresh; Domain=.xiaomi.com; Path=/'],
      },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'find', name: 'identity_session' },
      { op: 'dump' },
    ],
  },
  {
    name: 'ingest_host_only_expired_keeps_parent',
    ops: [
      { op: 'set', name: 'passToken', value: 'parent', domain: '.xiaomi.com' },
      { op: 'ingest', requestHost: 'account.xiaomi.com', setCookies: ['passToken=EXPIRED; Path=/'] },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'find', name: 'passToken' },
      { op: 'dump' },
    ],
  },
  {
    name: 'ingest_domain_expired_sweeps_subdomains',
    ops: [
      { op: 'set', name: 'passToken', value: 'parent', domain: '.xiaomi.com' },
      { op: 'set', name: 'passToken', value: 'sub', domain: 'account.xiaomi.com', hostOnly: true },
      {
        op: 'ingest',
        requestHost: 'account.xiaomi.com',
        setCookies: ['passToken=EXPIRED; Domain=.xiaomi.com; Max-Age=0'],
      },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'find', name: 'passToken' },
      { op: 'dump' },
    ],
  },
  {
    name: 'header_precedence_and_order',
    ops: [
      { op: 'set', name: 'k', value: 'short', domain: 'xiaomi.com' },
      { op: 'set', name: 'k', value: 'long', domain: 'account.xiaomi.com' },
      { op: 'set', name: 'k', value: 'hostonly', domain: 'account.xiaomi.com', hostOnly: true },
      { op: 'set', name: 'z', value: 'zz', domain: 'account.xiaomi.com' },
      { op: 'set', name: 'a', value: 'aa', domain: 'account.xiaomi.com' },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'headerForHost', host: 'other.xiaomi.com' },
      { op: 'dump' },
    ],
  },
  {
    name: 'find_filters_and_service_token_fallback',
    ops: [
      { op: 'set', name: 'serviceToken', value: 'generic', domain: '.mi.com' },
      { op: 'set', name: 'other_serviceToken', value: 'nope', domain: '.mi.com' },
      { op: 'findServiceToken', sid: 'miothealth' },
      { op: 'set', name: 'miothealth_serviceToken', value: 'named', domain: '.hlth.io.mi.com' },
      { op: 'findServiceToken', sid: 'miothealth' },
      { op: 'find', name: 'serviceToken', domainEndsWith: '.mi.com' },
      { op: 'find', name: 'serviceToken', domainEquals: 'xiaomi.com' },
      { op: 'find', name: 'missing' },
      { op: 'dump' },
    ],
  },
  {
    name: 'malformed_set_cookie_lines',
    ops: [
      {
        op: 'ingest',
        requestHost: 'account.xiaomi.com',
        setCookies: [
          '',
          'novalue',
          '=noname',
          'ok=1; Domain=.xiaomi.com',
          '  spaced = "v" ; Domain = .XIAOMI.com ',
          'a=1, b=2',
          'c=3; Expires=Wed, 21 Oct 2015 07:28:00 GMT',
        ],
      },
      { op: 'headerForHost', host: 'account.xiaomi.com' },
      { op: 'dump' },
    ],
  },
];

function runCookieScenario(scenario) {
  const jar = new SimpleCookieJar();
  const results = [];
  for (const op of scenario.ops) {
    let value;
    switch (op.op) {
      case 'set':
        jar.set(op.name, op.value, op.domain, op.hostOnly);
        value = null;
        break;
      case 'setOverride':
        jar.setOverride(op.name, op.value, op.domain);
        value = null;
        break;
      case 'delete':
        jar.delete(op.name, op.domain, op.hostOnly);
        value = null;
        break;
      case 'ingest':
        jar.ingestSetCookies(op.setCookies, op.requestHost);
        value = null;
        break;
      case 'headerForHost':
        value = jar.headerForHost(op.host);
        break;
      case 'find': {
        const filter = op.domainEndsWith
          ? (d) => d.endsWith(op.domainEndsWith)
          : op.domainEquals
            ? (d) => d === op.domainEquals
            : undefined;
        value = jar.find(op.name, filter) ?? null;
        break;
      }
      case 'findServiceToken':
        value = jar.findServiceToken(op.sid) ?? null;
        break;
      case 'dump': {
        const entries = [];
        for (const entry of jar.cookies.values()) {
          entries.push({
            name: entry.name,
            value: entry.value,
            domain: entry.domain,
            hostOnly: entry.hostOnly,
          });
        }
        value = entries;
        break;
      }
      default:
        throw new Error(`unknown cookie op ${op.op}`);
    }
    results.push({ op, result: value });
  }
  return results;
}

const cookieVectors = cookieScenarios.map((s) => ({
  name: s.name,
  ops: s.ops,
  expected: runCookieScenario(s),
}));

const headerOrCookieCases = [
  { name: 'header_wins', headers: { passtoken: ' from_header ' }, cookies: [{ name: 'passToken', value: 'c' }] },
  { name: 'header_invalid_falls_back', headers: { passtoken: 'EXPIRED' }, cookies: [{ name: 'passToken', value: 'c' }] },
  { name: 'header_missing', headers: {}, cookies: [{ name: 'passToken', value: 'c' }] },
  { name: 'both_missing', headers: {}, cookies: [] },
  { name: 'cookie_invalid', headers: {}, cookies: [{ name: 'passToken', value: 'EXPIRED' }] },
];

const headerOrCookieVectors = headerOrCookieCases.map((c) => {
  const jar = new SimpleCookieJar();
  for (const cookie of c.cookies) jar.set(cookie.name, cookie.value, '.xiaomi.com');
  return {
    name: c.name,
    headers: c.headers,
    cookies: c.cookies,
    expected: cookieJarMod.extractHeaderOrCookie(
      { status: 200, ok: true, headers: c.headers, setCookies: [], text: '' },
      jar,
      'passToken',
    ),
  };
});

// ---------------------------------------------------------------- pure: sts / otp helpers

const regionUrls = [
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=China&ticket=1',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Germany',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Europe-West',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Russia',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=India',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=US-Oregon',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=united states',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=america',
  'https://sts-hlth.io.mi.com/healthapp/sts?p_ur=tw',
  'https://hlth.io.mi.com/healthapp/sts',
  'https://sg.hlth.io.mi.com/healthapp/sts',
  'https://de.hlth.io.mi.com/healthapp/sts',
  'https://i2.hlth.io.mi.com/healthapp/sts',
  'https://xx.hlth.io.mi.com/healthapp/sts',
  'https://account.xiaomi.com/pass/serviceLoginAuth2/end',
  'not a url',
  '',
];

const hostUrls = [
  'https://account.xiaomi.com/pass/x',
  'https://xiaomi.com/',
  'https://sts-hlth.io.mi.com/healthapp/sts',
  'https://mi.com/',
  'https://evil-xiaomi.com/',
  'https://xiaomi.com.evil.example/',
  'http://account.xiaomi.com/pass/x',
  'ftp://account.xiaomi.com/',
  'not a url',
  '',
];

const pragmaCases = [
  { name: 'plain', raw: '{"ssecurity":"abc"}' },
  { name: 'trimmed', raw: '{"ssecurity":"  abc  "}' },
  { name: 'empty_value', raw: '{"ssecurity":"   "}' },
  { name: 'non_string', raw: '{"ssecurity":123}' },
  { name: 'missing_key', raw: '{"other":1}' },
  { name: 'broken_json', raw: '{"ssecurity":' },
  { name: 'absent', raw: null },
];

const stsVectors = {
  extractRegionFromUrl: regionUrls.map((url) => ({ url, expected: sts.extractRegionFromUrl(url) })),
  isAllowedXiaomiHost: hostUrls.map((url) => ({ url, expected: sts.isAllowedXiaomiHost(url) })),
  parseExtensionPragmaSsecurity: pragmaCases.map((c) => ({
    name: c.name,
    raw: c.raw,
    expected: sts.parseExtensionPragmaSsecurity(
      c.raw === null
        ? { status: 200, ok: true, headers: {}, setCookies: [], text: '' }
        : { status: 200, ok: true, headers: { 'extension-pragma': c.raw }, setCookies: [], text: '' },
    ),
  })),
};

const phoneIdentifiers = [
  '13800138000',
  '+86 138 0013 8000',
  '138-0013-8000',
  '12345',
  '123456',
  '1234567890123456789',
  '12345678901234567890',
  'user@example.com',
  '1380013800a',
  '  13800138000  ',
  '',
  '+',
];

const flagListCases = [
  { name: 'flag_only', list: { flag: 4 }, url: 'https://account.xiaomi.com/identity/authStart', id: '' },
  { name: 'flag_and_option', list: { flag: 8, option: 4 }, url: 'https://account.xiaomi.com/identity/authStart', id: '' },
  { name: 'options_array', list: { flag: 4, options: [8, 4, 8] }, url: 'https://account.xiaomi.com/identity/authStart', id: '' },
  { name: 'string_numbers', list: { flag: '4', options: ['8'] }, url: 'https://account.xiaomi.com/identity/authStart', id: '' },
  { name: 'invalid_numbers', list: { flag: 5, options: [1, 2] }, url: 'https://account.xiaomi.com/identity/authStart', id: '' },
  { name: 'null_list', list: null, url: 'https://account.xiaomi.com/identity/authStart?flag=4', id: '' },
  { name: 'null_list_flag_hint', list: null, url: 'https://account.xiaomi.com/identity/authStart?_flag=4', id: '' },
  { name: 'null_list_phone_id', list: null, url: 'https://account.xiaomi.com/identity/authStart', id: '13800138000' },
  { name: 'null_list_email_id', list: null, url: 'https://account.xiaomi.com/identity/authStart', id: 'a@b.com' },
  { name: 'empty_options', list: { flag: 4, options: [] }, url: 'https://account.xiaomi.com/identity/authStart', id: '' },
  { name: 'bad_url', list: null, url: 'not a url', id: '13800138000' },
];

const verifyPageCases = [
  { url: 'https://account.xiaomi.com/identity/authStart?context=c', flag: 4 },
  { url: 'https://account.xiaomi.com/identity/authStart?context=c', flag: 8 },
  { url: 'https://account.xiaomi.com/fe/service/identity/authStart?context=c', flag: 4 },
  { url: 'https://account.xiaomi.com/fe/service/identity/authStart?context=c', flag: 8 },
  { url: 'https://account.xiaomi.com/other/path', flag: 4 },
];

const interstitialUrls = [
  'https://account.xiaomi.com/fe/service/setEmail?x=1',
  'https://account.xiaomi.com/pass2/userinfo/start',
  'https://account.xiaomi.com/identity/set/security/info',
  'https://account.xiaomi.com/FE/SERVICE/SETEMAIL',
  'https://account.xiaomi.com/identity/authStart',
  '',
];

const verifyErrorCases = [
  { name: '70014_with_desc', code: 70014, obj: { desc: '验证码错误' } },
  { name: '70014_no_desc', code: 70014, obj: {} },
  { name: 'code2_with_description', code: 2, obj: { description: 'expired' } },
  { name: 'code2_no_desc', code: 2, obj: {} },
  { name: '87001', code: 87001, obj: {} },
  { name: 'other_with_desc', code: 999, obj: { desc: 'weird' } },
  { name: 'other_no_desc', code: 999, obj: {} },
  { name: 'blank_desc', code: 70014, obj: { desc: '   ' } },
];

const otpVectors = {
  flagToChannel: [4, 8].map((flag) => ({ flag, expected: otp.flagToChannel(flag) })),
  channelToFlag: ['phone', 'email'].map((channel) => ({ channel, expected: otp.channelToFlag(channel) })),
  flagApiSuffix: [4, 8].map((flag) => ({ flag, expected: otp.flagApiSuffix(flag) })),
  looksLikePhoneIdentifier: phoneIdentifiers.map((id) => ({ id, expected: otp.looksLikePhoneIdentifier(id) })),
  parseSupportedOtpFlags: flagListCases.map((c) => ({
    name: c.name,
    list: c.list,
    notificationUrl: c.url,
    loginIdentifier: c.id,
    expected: otp.parseSupportedOtpFlags(c.list, c.url, c.id),
  })),
  buildVerifyPageUrl: verifyPageCases.map((c) => ({
    notificationUrl: c.url,
    flag: c.flag,
    expected: otp.buildVerifyPageUrl(c.url, c.flag),
  })),
  isSecuritySetupInterstitialUrl: interstitialUrls.map((url) => ({
    url,
    expected: otp.isSecuritySetupInterstitialUrl(url),
  })),
  formatOtpSentMessage: [
    { channel: 'phone', maskedTarget: '138****8000' },
    { channel: 'phone', maskedTarget: '' },
    { channel: 'email', maskedTarget: 'a***@b.com' },
    { channel: 'email', maskedTarget: '' },
  ].map((c) => ({ ...c, expected: otp.formatOtpSentMessage(c.channel, c.maskedTarget) })),
  formatOtpCaptchaMessage: [
    { channel: 'phone', maskedTarget: '138****8000' },
    { channel: 'phone', maskedTarget: '' },
    { channel: 'email', maskedTarget: 'a***@b.com' },
    { channel: 'email', maskedTarget: '' },
  ].map((c) => ({ ...c, expected: otp.formatOtpCaptchaMessage(c.channel, c.maskedTarget) })),
  formatVerifyOtpError: verifyErrorCases.map((c) => ({
    name: c.name,
    code: c.code,
    obj: c.obj,
    expected: otp.formatVerifyOtpError(c.code, c.obj),
  })),
};

// ---------------------------------------------------------------- pure: challenge store

const challengeStoreCases = [
  {
    name: 'ttl_prune',
    options: { maxEntries: 8, maxPerOwner: 4, ttlMs: 15 * 60 * 1000 },
    ops: [
      { op: 'set', id: 'fresh', ownerId: 'o1', createdAtOffsetMs: -1000 },
      { op: 'set', id: 'stale', ownerId: 'o1', createdAtOffsetMs: -20 * 60 * 1000 },
      { op: 'size' },
      { op: 'prune', nowOffsetMs: 0 },
      { op: 'size' },
      { op: 'get', id: 'stale' },
      { op: 'get', id: 'fresh' },
      { op: 'dump' },
    ],
  },
  {
    name: 'per_owner_eviction',
    options: { maxEntries: 16, maxPerOwner: 2, ttlMs: 15 * 60 * 1000 },
    ops: [
      { op: 'set', id: 'a', ownerId: 'o1', createdAtOffsetMs: -500 },
      { op: 'set', id: 'b', ownerId: 'o1', createdAtOffsetMs: -400 },
      { op: 'set', id: 'c', ownerId: 'o1', createdAtOffsetMs: -300 },
      { op: 'dump' },
      { op: 'set', id: 'd', ownerId: 'o2', createdAtOffsetMs: -200 },
      { op: 'dump' },
      { op: 'getOwner', id: 'a' },
      { op: 'getOwner', id: 'd' },
      { op: 'getOwner', id: 'missing' },
    ],
  },
  {
    name: 'max_entries_eviction',
    options: { maxEntries: 2, maxPerOwner: 0, ttlMs: 15 * 60 * 1000 },
    ops: [
      { op: 'set', id: 'a', createdAtOffsetMs: -500 },
      { op: 'set', id: 'b', createdAtOffsetMs: -400 },
      { op: 'set', id: 'c', createdAtOffsetMs: -300 },
      { op: 'dump' },
      { op: 'set', id: 'b', createdAtOffsetMs: -100 },
      { op: 'dump' },
      { op: 'delete', id: 'b' },
      { op: 'delete', id: 'b' },
      { op: 'size' },
    ],
  },
  {
    name: 'delete_by_owner',
    options: { maxEntries: 16, maxPerOwner: 4, ttlMs: 15 * 60 * 1000 },
    ops: [
      { op: 'set', id: 'a', ownerId: 'o1', createdAtOffsetMs: -300 },
      { op: 'set', id: 'b', ownerId: 'o1', createdAtOffsetMs: -200 },
      { op: 'set', id: 'c', ownerId: 'o2', createdAtOffsetMs: -100 },
      { op: 'deleteByOwner', ownerId: 'o1' },
      { op: 'deleteByOwner', ownerId: 'o3' },
      { op: 'dump' },
      { op: 'size' },
    ],
  },
];

const challengeStoreVectors = challengeStoreCases.map((c) => {
  const store = new challengeMod.InMemoryAuthChallengeStore(c.options);
  const base = Date.now();
  const results = [];
  for (const op of c.ops) {
    let value;
    switch (op.op) {
      case 'set':
        store.set(op.id, { createdAt: base + op.createdAtOffsetMs, ownerId: op.ownerId });
        value = null;
        break;
      case 'get':
        value = store.get(op.id) ? { ownerId: store.get(op.id).ownerId ?? null } : null;
        break;
      case 'getOwner':
        value = store.getOwner(op.id) ?? null;
        break;
      case 'delete':
        value = store.delete(op.id);
        break;
      case 'deleteByOwner':
        value = store.deleteByOwner(op.ownerId);
        break;
      case 'prune':
        store.prune(base + op.nowOffsetMs);
        value = null;
        break;
      case 'size':
        value = store.size;
        break;
      case 'dump':
        value = [...store.sessions.entries()].map(([id, s]) => ({ id, ownerId: s.ownerId ?? null }));
        break;
      default:
        throw new Error(`unknown store op ${op.op}`);
    }
    results.push({ op, result: value });
  }
  return { name: c.name, options: c.options, ops: c.ops, expected: results };
});

// ---------------------------------------------------------------- flows

const META = {
  _sign: 'sign_1',
  qs: '?sid=miothealth&_json=true',
  callback: 'https://sts-hlth.io.mi.com/healthapp/sts',
};
const DEVICE_ID = 'wb_00112233445566778899aabb';
const SSEC = 'c3NlY19zYW1wbGU=';

const json = (body, extra = {}) => ({
  status: 200,
  ok: true,
  headers: {},
  setCookies: [],
  text: `&&&START&&&${JSON.stringify(body)}`,
  ...extra,
});

const stsSuccess = (region = 'China') => ({
  status: 302,
  ok: false,
  headers: { location: `https://sts-hlth.io.mi.com/healthapp/sts?p_idc=${region}&ticket=1` },
  setCookies: ['miothealth_serviceToken=st_ok; Domain=.hlth.io.mi.com'],
  text: '',
});

const flowScenarios = [
  {
    name: 'password_login_success',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json(
            {
              code: 0,
              userId: '888001',
              ssecurity: SSEC,
              location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end',
              nonce: 12345678901234567890,
              passToken: 'pt_body',
              cUserId: 'c_888001',
            },
            { headers: { passToken: 'pt_header' } },
          ),
        ],
      },
      { match: '/pass/serviceLoginAuth2/end', responses: [stsSuccess()] },
    ],
    steps: [{ op: 'login', email: 'user@example.com', password: 'pw-1', deviceId: DEVICE_ID }],
  },
  {
    name: 'password_login_captcha_then_success',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({ code: 87001, captchaUrl: '/pass/getCode?icodeType=login&k=1' }),
          json({
            code: 0,
            userId: '888002',
            ssecurity: SSEC,
            location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end',
            nonce: 999,
          }),
        ],
      },
      {
        match: '/pass/getCode',
        responses: [
          {
            status: 200,
            ok: true,
            headers: { ick: 'ick_header' },
            setCookies: ['ick=ick_cookie; Domain=.xiaomi.com'],
            text: '',
            bytesBase64: 'aGVsbG8tY2FwdGNoYQ==',
          },
        ],
      },
      { match: '/pass/serviceLoginAuth2/end', responses: [stsSuccess()] },
    ],
    steps: [
      { op: 'login', email: 'user@example.com', password: 'pw-2', deviceId: DEVICE_ID },
      { op: 'login', email: 'user@example.com', password: 'pw-2', deviceId: DEVICE_ID, captchaFrom: 0, captchaCode: 'ABCD' },
    ],
  },
  {
    name: 'phone_otp_end_to_end',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888003',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_phone_1&sid=miothealth&flag=4',
          }),
        ],
      },
      // 注意顺序：`/fe/service/identity/authStart?` 必须排在 `/identity/authStart?` 之前，
      // 否则更宽的子串会先命中。
      {
        match: '/fe/service/identity/authStart?',
        responses: [
          {
            status: 200,
            ok: true,
            headers: {},
            setCookies: ['identity_session=sess_hop2; Domain=.xiaomi.com; Path=/'],
            text: '<html>authStart</html>',
          },
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [
          {
            status: 302,
            ok: false,
            headers: {
              location:
                'https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_phone_1&sid=miothealth&flag=4',
            },
            setCookies: ['identity_session=sess_hop1; Path=/; HttpOnly'],
            text: '',
          },
        ],
      },
      {
        match: '/identity/list?',
        responses: [
          json({ flag: 4, options: [4] }, { setCookies: ['identity_session=sess_final; Domain=.xiaomi.com; Path=/'] }),
        ],
      },
      { match: '/identity/auth/verifyPhone?_flag=4', method: 'GET', responses: [json({ code: 0, maskedPhone: '138****8000' })] },
      { match: '/identity/auth/sendPhoneTicket?', method: 'POST', responses: [json({ code: 0 })] },
      {
        match: '/identity/auth/verifyPhone?',
        method: 'POST',
        responses: [
          json({ code: 0, location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end?userId=888003' }),
        ],
      },
      {
        match: '/pass/serviceLoginAuth2/end',
        responses: [
          { status: 200, ok: true, headers: {}, setCookies: [], text: '<html><title>Xiaomi Account - Tips</title></html>' },
          {
            status: 302,
            ok: false,
            headers: {
              location: 'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=China&ticket=1',
              'extension-pragma': JSON.stringify({ ssecurity: 'ssec_phone_ok' }),
            },
            setCookies: [
              'passToken=pt_phone_ok; Domain=.xiaomi.com',
              'userId=888003; Domain=.xiaomi.com',
              'cUserId=c_888003; Domain=.xiaomi.com',
            ],
            text: '',
          },
        ],
      },
      {
        match: 'sts-hlth.io.mi.com/healthapp/sts',
        responses: [
          {
            status: 200,
            ok: true,
            headers: {},
            setCookies: ['miothealth_serviceToken=st_phone; Domain=.hlth.io.mi.com'],
            text: 'ok',
          },
        ],
      },
    ],
    steps: [
      { op: 'login', email: '13800138000', password: 'pw-3', deviceId: DEVICE_ID },
      { op: 'verifyOtp', challengeFrom: 0, code: '123456' },
    ],
  },
  {
    name: 'email_otp_region_from_sts',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888004',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_email_1&sid=miothealth',
          }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 8, options: [8] })] },
      { match: '/identity/auth/verifyEmail?_flag=8', method: 'GET', responses: [json({ code: 0, maskedEmail: 'u***@e.com' })] },
      { match: '/identity/auth/sendEmailTicket?', method: 'POST', responses: [json({ code: 0 })] },
      {
        match: '/identity/auth/verifyEmail?',
        method: 'POST',
        responses: [
          json({ code: 0, location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end?userId=888004' }),
        ],
      },
      {
        match: '/pass/serviceLoginAuth2/end',
        responses: [
          {
            status: 302,
            ok: false,
            headers: {
              location: 'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore&ticket=2',
              'extension-pragma': JSON.stringify({ ssecurity: 'ssec_email_ok' }),
            },
            setCookies: ['passToken=pt_email_ok; Domain=.xiaomi.com', 'userId=888004; Domain=.xiaomi.com'],
            text: '',
          },
        ],
      },
      {
        match: 'sts-hlth.io.mi.com/healthapp/sts',
        responses: [
          {
            status: 200,
            ok: true,
            headers: {},
            setCookies: ['miothealth_serviceToken=st_email; Domain=.hlth.io.mi.com'],
            text: 'ok',
          },
        ],
      },
    ],
    steps: [
      { op: 'login', email: 'user@example.com', password: 'pw-4', deviceId: DEVICE_ID },
      { op: 'verifyOtp', challengeFrom: 0, code: '654321' },
    ],
  },
  {
    name: 'otp_channel_fallback_to_email',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888005',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_fb&sid=miothealth',
          }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 4, options: [4, 8] })] },
      { match: '/identity/auth/verifyPhone?_flag=4', method: 'GET', responses: [json({ code: 0, maskedPhone: '138****8000' })] },
      {
        match: '/identity/auth/sendPhoneTicket?',
        method: 'POST',
        responses: [json({ code: 87001, captchaUrl: '/pass/getCode?k=otp' })],
      },
      { match: '/identity/auth/verifyEmail?_flag=8', method: 'GET', responses: [json({ code: 0, maskedEmail: 'u***@e.com' })] },
      { match: '/identity/auth/sendEmailTicket?', method: 'POST', responses: [json({ code: 0 })] },
    ],
    steps: [
      { op: 'login', email: '13800138000', password: 'pw-5', deviceId: DEVICE_ID },
      { op: 'sendOtp', challengeFrom: 0, allowChannelFallback: true },
    ],
  },
  {
    name: 'otp_wrong_code_keeps_session',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888006',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_retry&sid=miothealth',
          }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 8, options: [8] })] },
      { match: '/identity/auth/verifyEmail?_flag=8', method: 'GET', responses: [json({ code: 0, maskedEmail: 'u***@e.com' })] },
      { match: '/identity/auth/sendEmailTicket?', method: 'POST', responses: [json({ code: 0 })] },
      {
        match: '/identity/auth/verifyEmail?',
        method: 'POST',
        responses: [
          json({ code: 70014, desc: '验证码错误' }),
          json({ code: 0, location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end?userId=888006' }),
        ],
      },
      {
        match: '/pass/serviceLoginAuth2/end',
        responses: [
          {
            status: 302,
            ok: false,
            headers: {
              location: 'https://sts-hlth.io.mi.com/healthapp/sts?p_idc=China&ticket=3',
              'extension-pragma': JSON.stringify({ ssecurity: 'ssec_retry' }),
            },
            setCookies: ['passToken=pt_retry; Domain=.xiaomi.com', 'userId=888006; Domain=.xiaomi.com'],
            text: '',
          },
        ],
      },
      {
        match: 'sts-hlth.io.mi.com/healthapp/sts',
        responses: [
          {
            status: 200,
            ok: true,
            headers: {},
            setCookies: ['miothealth_serviceToken=st_retry; Domain=.hlth.io.mi.com'],
            text: 'ok',
          },
        ],
      },
    ],
    steps: [
      { op: 'login', email: 'user@example.com', password: 'pw-6', deviceId: DEVICE_ID },
      { op: 'verifyOtp', challengeFrom: 0, code: '000000' },
      { op: 'verifyOtp', challengeFrom: 0, code: '111111' },
    ],
  },
  {
    name: 'security_setup_interstitial',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META), json({ code: -1, _sign: '', qs: '', callback: '' })] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888007',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_sec&sid=miothealth',
          }),
          json({ code: -1, desc: 'still locked' }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 8, options: [8] })] },
      { match: '/identity/auth/verifyEmail?_flag=8', method: 'GET', responses: [json({ code: 0, maskedEmail: 'u***@e.com' })] },
      { match: '/identity/auth/sendEmailTicket?', method: 'POST', responses: [json({ code: 0 })] },
      {
        match: '/identity/auth/verifyEmail?',
        method: 'POST',
        responses: [json({ code: 0, location: 'https://account.xiaomi.com/fe/service/setEmail?x=1' })],
      },
      {
        match: '/fe/service/setEmail',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>set email</html>' }],
      },
    ],
    steps: [
      { op: 'login', email: 'user@example.com', password: 'pw-7', deviceId: DEVICE_ID },
      { op: 'verifyOtp', challengeFrom: 0, code: '222222' },
    ],
  },
  {
    name: 'blocked_sts_redirect_host',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888008',
            ssecurity: SSEC,
            location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end',
            nonce: 7,
          }),
        ],
      },
      {
        match: '/pass/serviceLoginAuth2/end',
        responses: [
          { status: 302, ok: false, headers: { location: 'https://evil.example.com/steal' }, setCookies: [], text: '' },
        ],
      },
    ],
    steps: [{ op: 'login', email: 'user@example.com', password: 'pw-8', deviceId: DEVICE_ID }],
  },
  {
    name: 'refresh_session_success',
    routes: [
      { match: '/pass/serviceLogin?', responses: [json({ code: 0, userId: '888009', ssecurity: SSEC, location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end', nonce: 42, cUserId: 'c_888009' })] },
      { match: '/pass/serviceLoginAuth2/end', responses: [stsSuccess()] },
    ],
    steps: [
      {
        op: 'refresh',
        credentials: {
          userId: '888009',
          ssecurity: '',
          serviceToken: '',
          passToken: 'pt_long_lived',
          deviceId: DEVICE_ID,
          region: 'cn',
        },
      },
    ],
  },
  {
    name: 'refresh_session_rejected',
    routes: [{ match: '/pass/serviceLogin?', responses: [json({ code: 70016, desc: 'token expired' })] }],
    steps: [
      {
        op: 'refresh',
        credentials: {
          userId: '888010',
          ssecurity: '',
          serviceToken: '',
          passToken: 'pt_dead',
          deviceId: DEVICE_ID,
          region: 'cn',
        },
      },
    ],
  },
  {
    name: 'otp_blind_verify_refused',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888012',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_blind&sid=miothealth',
          }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 8, options: [8] })] },
      {
        match: '/identity/auth/verifyEmail?_flag=8',
        method: 'GET',
        responses: [json({ code: 66108, desc: 'channel unavailable' })],
      },
      {
        match: '/identity/auth/sendEmailTicket?',
        method: 'POST',
        responses: [json({ code: 66108, desc: 'channel unavailable' })],
      },
    ],
    steps: [
      { op: 'login', email: 'user@example.com', password: 'pw-10', deviceId: DEVICE_ID },
      { op: 'verifyOtp', challengeFrom: 0, code: '444444' },
    ],
  },
  {
    name: 'otp_send_requires_captcha',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888013',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?context=ctx_cap&sid=miothealth',
          }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 4, options: [4] })] },
      { match: '/identity/auth/verifyPhone?_flag=4', method: 'GET', responses: [json({ code: 0, maskedPhone: '139****9000' })] },
      {
        match: '/identity/auth/sendPhoneTicket?',
        method: 'POST',
        responses: [json({ code: 87001, captchaUrl: '/pass/getCode?k=otp' }), json({ code: 0 })],
      },
      {
        match: '/pass/getCode',
        responses: [
          {
            status: 200,
            ok: true,
            headers: { ick: 'ick_otp' },
            setCookies: [],
            text: '',
            bytesBase64: 'b3RwLWNhcHRjaGE=',
          },
        ],
      },
    ],
    steps: [
      { op: 'login', email: '13900139000', password: 'pw-11', deviceId: DEVICE_ID },
      { op: 'sendOtp', challengeFrom: 0, channel: 'phone', captchaCode: 'WXYZ' },
    ],
  },
  {
    name: 'otp_attempt1_login_step2',
    routes: [
      { match: '/pass/serviceLogin?sid=miothealth', responses: [json(META)] },
      {
        match: '/pass/serviceLoginAuth2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888011',
            notificationUrl: 'https://account.xiaomi.com/identity/authStart?sid=miothealth',
          }),
        ],
      },
      {
        match: '/identity/authStart?',
        responses: [{ status: 200, ok: true, headers: {}, setCookies: [], text: '<html>authStart</html>' }],
      },
      { match: '/identity/list?', responses: [json({ flag: 8, options: [8] })] },
      { match: '/identity/auth/verifyEmail?_flag=8', method: 'GET', responses: [json({ code: 0, maskedEmail: 'u***@e.com' })] },
      { match: '/identity/auth/sendEmailTicket?', method: 'POST', responses: [json({ code: 0 })] },
      {
        match: '/identity/auth/verifyEmail?',
        method: 'POST',
        responses: [
          json(
            {
              code: 0,
              _sign: 'sign_step2',
              qs: '?sid=miothealth&_json=true',
              callback: 'https://sts-hlth.io.mi.com/healthapp/sts',
              userId: '888011',
              passToken: 'pt_inline',
            },
            { headers: { step1Token: 'st1_tok' } },
          ),
        ],
      },
      {
        match: '/pass/loginStep2',
        method: 'POST',
        responses: [
          json({
            code: 0,
            userId: '888011',
            ssecurity: 'c3NlY19zMg==',
            location: 'https://account.xiaomi.com/pass/serviceLoginAuth2/end',
            nonce: 555,
          }),
        ],
      },
      { match: '/pass/serviceLoginAuth2/end', responses: [stsSuccess()] },
    ],
    steps: [
      { op: 'login', email: 'user@example.com', password: 'pw-9', deviceId: DEVICE_ID },
      { op: 'verifyOtp', challengeFrom: 0, code: '333333' },
    ],
  },
];

const RECORDED_HEADERS = ['cookie', 'referer', 'content-type', 'x-requested-with', 'user-agent'];

function makeScriptedTransport(routes) {
  const counters = new Map();
  const requests = [];
  const transport = {
    async request(req) {
      const method = req.method ?? 'GET';
      const url = req.url;
      requests.push({
        method,
        url,
        headers: Object.fromEntries(
          Object.entries(req.headers ?? {})
            .map(([k, v]) => [k.toLowerCase(), v])
            .filter(([k]) => RECORDED_HEADERS.includes(k))
            .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)),
        ),
        body: req.body ?? null,
      });
      for (const route of routes) {
        if (!url.includes(route.match)) continue;
        if (route.method && route.method !== method) continue;
        const index = counters.get(route) ?? 0;
        counters.set(route, index + 1);
        const raw = route.responses[Math.min(index, route.responses.length - 1)];
        const out = {
          status: raw.status,
          ok: raw.ok,
          headers: Object.fromEntries(Object.entries(raw.headers ?? {}).map(([k, v]) => [k.toLowerCase(), v])),
          setCookies: raw.setCookies ?? [],
          text: raw.text ?? '',
        };
        if (raw.bytesBase64) {
          out.bytes = new Uint8Array(Buffer.from(raw.bytesBase64, 'base64'));
        }
        return out;
      }
      throw new Error(`unmatched request: ${method} ${url}`);
    },
  };
  return { transport, requests };
}

function normalizeText(text, ids) {
  return text
    .replace(/_dc=\d+/g, '_dc=<ts>')
    .replace(/wb_[0-9a-f]{24}/g, (m) => {
      if (!ids.has(m)) ids.set(m, `<id${ids.size + 1}>`);
      return ids.get(m);
    });
}

function normalizeValue(value, ids) {
  if (typeof value === 'string') return normalizeText(value, ids);
  if (Array.isArray(value)) return value.map((v) => normalizeValue(v, ids));
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, normalizeValue(v, ids)]));
  }
  return value;
}

/**
 * 递归按键排序，使序列化文本的键序与 Swift 侧 `MiJSON.jsonString()` 完全一致。
 * 占位符按「文本首次出现顺序」编号，两侧必须先有相同的键序才可比。
 */
function sortKeysDeep(value) {
  if (Array.isArray(value)) return value.map(sortKeysDeep);
  if (value && typeof value === 'object') {
    return Object.fromEntries(
      Object.keys(value)
        .sort()
        .map((k) => [k, sortKeysDeep(value[k])]),
    );
  }
  return value;
}

function outcomeOf(fn) {
  try {
    return { kind: 'value', value: fn() };
  } catch (err) {
    return { kind: 'error', name: err?.name ?? 'Error', message: String(err?.message ?? err) };
  }
}

async function runFlow(scenario) {
  const { transport, requests } = makeScriptedTransport(scenario.routes);
  const store = new challengeMod.InMemoryAuthChallengeStore();
  const options = { store };
  const challenges = [];
  const rawOutcomes = [];

  for (const step of scenario.steps) {
    if (step.op === 'login') {
      const captcha =
        step.captchaFrom === undefined
          ? undefined
          : { challengeId: challenges[step.captchaFrom].challengeId, code: step.captchaCode };
      let outcome;
      try {
        const result = await passport.loginWithPassword(
          step.email,
          step.password,
          step.deviceId,
          captcha,
          transport,
          options,
        );
        outcome =
          result.status === 'success'
            ? { kind: 'credentials', value: result.credentials }
            : { kind: 'challenge', value: result.challenge };
      } catch (err) {
        outcome = { kind: 'error', name: err?.name ?? 'Error', message: String(err?.message ?? err) };
      }
      if (outcome.kind === 'challenge') challenges[rawOutcomes.length] = outcome.value;
      rawOutcomes.push(outcome);
      continue;
    }

    if (step.op === 'sendOtp') {
      const challengeId = challenges[step.challengeFrom].challengeId;
      try {
        const result = await otp.sendEmailOtp(challengeId, transport, {
          ...options,
          channel: step.channel,
          captchaCode: step.captchaCode,
          allowChannelFallback: step.allowChannelFallback ?? false,
        });
        rawOutcomes.push({ kind: 'sendOtp', value: result });
      } catch (err) {
        rawOutcomes.push({ kind: 'error', name: err?.name ?? 'Error', message: String(err?.message ?? err) });
      }
      continue;
    }

    if (step.op === 'verifyOtp') {
      const challengeId = challenges[step.challengeFrom].challengeId;
      try {
        const creds = await otp.verifyEmailOtp(challengeId, step.code, transport, options);
        rawOutcomes.push({ kind: 'credentials', value: creds });
      } catch (err) {
        rawOutcomes.push({ kind: 'error', name: err?.name ?? 'Error', message: String(err?.message ?? err) });
      }
      continue;
    }

    if (step.op === 'refresh') {
      try {
        const creds = await sts.refreshSession(step.credentials, transport);
        rawOutcomes.push({ kind: 'credentials', value: creds });
      } catch (err) {
        rawOutcomes.push({ kind: 'error', name: err?.name ?? 'Error', message: String(err?.message ?? err) });
      }
      continue;
    }

    throw new Error(`unknown flow op ${step.op}`);
  }

  const ids = new Map();
  // 与 Swift 侧同构：先按键排序序列化整份 {requests, outcomes}，再在文本上编号。
  // 这样占位符编号顺序只取决于键序，不再受 JS 对象插入顺序影响。
  const sortedText = JSON.stringify(sortKeysDeep({ requests, outcomes: rawOutcomes }));
  return JSON.parse(normalizeText(sortedText, ids));
}

const flowVectors = [];
for (const scenario of flowScenarios) {
  const expected = await runFlow(scenario);
  flowVectors.push({
    name: scenario.name,
    routes: scenario.routes,
    steps: scenario.steps,
    expected,
  });
}

// ---------------------------------------------------------------- write

const vectors = {
  source: 'D:/Projects/miband-pulse/packages/core/src/miclient/auth',
  note: '虚构样本，用于 Swift 原生登录流程移植的逐字段一致性验证',
  pure: {
    constants: constantsVectors,
    cookieJar: cookieVectors,
    extractHeaderOrCookie: headerOrCookieVectors,
    sts: stsVectors,
    otp: otpVectors,
    challengeStore: challengeStoreVectors,
  },
  flows: flowVectors,
};

const out = resolve(here, '../Tests/Golden/auth_vectors.json');
writeFileSync(out, JSON.stringify(vectors, null, 2) + '\n', 'utf8');
rmSync(tmp, { recursive: true, force: true });
console.log('wrote', out);
console.log(
  'flows:',
  flowVectors.map((f) => `${f.name}(${f.expected.requests.length}req/${f.expected.outcomes.length}out)`).join(' '),
);
