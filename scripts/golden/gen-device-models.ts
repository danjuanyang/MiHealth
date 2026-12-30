// 生成设备型号黄金向量：从参考实现 miband-pulse 的 core 包导出 sanitizeDeviceModel /
// resolveWearableModelName / parsePrimaryWearableModel 的计算结果。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-device-models.ts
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
  sanitizeDeviceModel,
  resolveWearableModelName,
  parsePrimaryWearableModel,
  XIAOMI_WEARABLE_MODELS,
} = core;

if (
  typeof sanitizeDeviceModel !== 'function' ||
  typeof resolveWearableModelName !== 'function' ||
  typeof parsePrimaryWearableModel !== 'function'
) {
  throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载设备型号函数（MIHEALTH_REF=${ref}）`);
}

// 固定输入（纯合成，不含任何用户数据）
// sanitize：混合类型输入（非字符串、空串、超长、虚拟来源、PII 形态、合法型号）
const sanitizeInputs: unknown[] = [
  'miwear.watch.q66gln',
  '  MIWEAR.WATCH.M66NFC  ',
  'Mijia.Watch.O62',
  'lchz.watch.n65bgl',
  'hmpace.watch.v7',
  'hmpace.watch.v6nfc',
  'miwear.watch.r66gl',
  'mihlth.xiaomi.fitness.phone',
  'mihlth.xiaomi.fitness.app',
  'mihlth.xiaomi.fitness.manually',
  'hlth.gen_123456',
  '9876543210',
  'AA:BB:CC:DD:EE:FF',
  "Chieh-Min's Band",
  'miwear.watch.q66gl.extra',
  '',
  '   ',
  null,
  undefined,
  42,
  true,
  { model: 'miwear.watch.q66gln' },
  'a.b.c',
  'ab.cd.ef',
  'miwear.watch.' + 'x'.repeat(33),
  'miwear.watch.' + 'x'.repeat(32),
  'mihlth.xiaomi.fitness.manually',
  'miwear.watch.q66nfc',
  'miwear.watch.o66u',
  'foo.watch.q66cn',
  'miwear.band.q66cn',
  'miwear.watch.lteo62',
];

// resolve：覆盖精确表、系列规则、地区/版本后缀、hmpace 规则、回退 slug 与非法输入
const resolveInputs: (string | null | undefined)[] = [
  ...sanitizeInputs.filter((v): v is string => typeof v === 'string'),
  'miwear.watch.l66',
  'miwear.watch.l67',
  'miwear.watch.m66',
  'miwear.watch.m66gl',
  'miwear.watch.m66dsn',
  'miwear.watch.m66tc',
  'miwear.watch.m66nfc',
  'lchz.watch.m67',
  'lchz.watch.m67ys',
  'mijia.watch.m69',
  'mijia.watch.m69bas',
  'miwear.watch.n66cn',
  'miwear.watch.n66gln',
  'miwear.watch.n66tc',
  'miwear.watch.n66gl',
  'miwear.watch.n67cn',
  'miwear.watch.n67gl',
  'miwear.watch.n67gln',
  'miwear.watch.n69cn',
  'miwear.watch.n69gl',
  'miwear.watch.o66cn',
  'miwear.watch.o66gl',
  'miwear.watch.o66glp',
  'miwear.watch.o6610',
  'miwear.watch.o66lj',
  'miwear.watch.o66nfc',
  'miwear.watch.o66gln',
  'miwear.watch.o66tc',
  'miwear.watch.o66glt',
  'miwear.watch.p67cn',
  'miwear.watch.p67gl',
  'miwear.watch.p67gln',
  'miwear.watch.p67tc',
  'miwear.watch.q66cn',
  'miwear.watch.q66gl',
  'miwear.watch.q66ys',
  'miwear.watch.q66nfc',
  'miwear.watch.q66gln',
  'miwear.watch.q66tc',
  'miwear.watch.q66u',
  'lchz.watch.m65',
  'lchz.watch.m65s',
  'lchz.watch.m65sm',
  'lchz.watch.m65a',
  'lchz.watch.m65ac',
  'lchz.watch.m65ai',
  'lchz.watch.m65sa',
  'lchz.watch.n65',
  'lchz.watch.n65gl',
  'lchz.watch.n65acn',
  'lchz.watch.n65agl',
  'lchz.watch.n65ain',
  'lchz.watch.n65bgl',
  'lchz.watch.n65cn',
  'miwear.watch.o65',
  'miwear.watch.o65w',
  'miwear.watch.o65m',
  'mijia.watch.o65',
  'mijia.watch.o65w',
  'mijia.watch.o65m',
  'miwear.watch.p65',
  'miwear.watch.p65cn',
  'miwear.watch.p65gl',
  'miwear.watch.p65n',
  'miwear.watch.p65nfc',
  'miwear.watch.p65gln',
  'miwear.watch.p65in',
  'mijia.watch.p65gln',
  'mijia.watch.l61',
  'mijia.watch.l61tw',
  'mijia.watch.l61w',
  'mijia.watch.m61',
  'mijia.watch.m61c',
  'mijia.watch.m61w',
  'mijia.watch.m61wl',
  'mijia.watch.m61twl',
  'lchz.watch.n62',
  'mijia.watch.n62',
  'mijia.watch.n62w',
  'mijia.watch.n62w2',
  'mijia.watch.n62lte',
  'mijia.watch.n62car',
  'mijia.watch.n62cg',
  'mijia.watch.n62s',
  'mijia.watch.n62sgl',
  'mijia.watch.o62',
  'mijia.watch.o62gl',
  'mijia.watch.o62lte',
  'mijia.watch.o62m',
  'mijia.watch.lteo62',
  'miwear.watch.o63',
  'miwear.watch.o63w',
  'miwear.watch.o63gl',
  'miwear.watch.o61',
  'miwear.watch.o61w',
  'miwear.watch.o61lte',
  'miwear.watch.o61gl',
  'miwear.watch.o61gllte',
  'miwear.watch.p62',
  'miwear.watch.p62g',
  'miwear.watch.p62lte',
  'miwear.watch.p62m',
  'miwear.watch.p62gl',
  'mijia.watch.ltep62',
  'miwear.watch.q63',
  // 系列规则变体
  'miwear.watch.m66n',
  'miwear.watch.m66nfc',
  'miwear.watch.m66gln',
  'miwear.watch.m66inn',
  'miwear.watch.m66tc',
  'miwear.watch.m66glt',
  'miwear.watch.m66cnt',
  'miwear.watch.m66gltc',
  'miwear.watch.q66u',
  'miwear.watch.q66glu',
  'miwear.watch.o61lte',
  'miwear.watch.o61esim',
  'miwear.watch.o61car',
  'miwear.watch.o61cg',
  'miwear.watch.o61m',
  'miwear.watch.o61glm',
  'miwear.watch.o61gllte',
  'miwear.watch.o61cnlte',
  'lchz.watch.n65ain',
  'lchz.watch.n65bgl',
  'lchz.watch.n65bcn',
  'mijia.watch.n62sgl',
  'mijia.watch.lteo62',
  'miwear.watch.lte',
  'miwear.watch.lteq66',
  'miwear.watch.lteq66gln',
  'miwear.watch.lteq6',
  'miwear.watch.lteo61',
  'miwear.watch.lten65bgl',
  // 未收录但合法：回退清洗后的 slug
  'miwear.watch.r66gl',
  'foo.watch.q66cn',
  'miwear.band.q66cn',
  'miwear.watch.z99',
  'hmpace.watch.z1',
  'hmpace.watch.v5',
  'miwear.watch',
  'miwear.watch.q66cn.x',
  'hmpace.watch.v7nfc',
  'hmpace.watch.v7gln',
  'hmspace.watch.v7',
  // 非法 / 虚拟 / PII
  null,
  undefined,
  '',
  'mihlth.xiaomi.fitness.phone',
  'hlth.gen_1',
  '9876543210',
];

// parsePrimaryWearableModel：条目数组（仅公开 model/status/时间戳）
const parseInputs: Array<Array<Record<string, unknown>>> = [
  [],
  [
    { model: 'mihlth.xiaomi.fitness.phone', status: 2, update_time: 9999 },
    { model: 'miwear.watch.m66nfc', status: 2, update_time: 5000 },
    { model: 'miwear.watch.q66gln', status: 1, update_time: 3000 },
    { model: 'mihlth.xiaomi.fitness.app', status: 1, update_time: 9999, create_time: 99999 },
  ],
  [
    { model: 'miwear.watch.m66gl', status: 2, update_time: 1000 },
    { model: 'miwear.watch.n66gl', status: 2, update_time: 2000 },
    { model: 'miwear.watch.o66gl', status: 0, update_time: 3000 },
  ],
  [
    { model: 'miwear.watch.n66gl', status: '1', create_time: '500' },
    { model: 'miwear.watch.o66gl', status: '2', create_time: '900' },
  ],
  [
    { model: 'miwear.watch.n66gl', status: 1, update_time: 500, create_time: 700 },
    { model: 'miwear.watch.o66gl', status: 1, update_time: 600, create_time: 100 },
  ],
  [
    { model: 'miwear.watch.n66gl', status: 1, update_time: null, create_time: undefined },
    { model: 'miwear.watch.o66gl', status: 1 },
  ],
  [
    { model: '9876543210', status: 1, update_time: 9999 },
    { model: 'AA:BB:CC:DD:EE:FF', status: 1, update_time: 8888 },
    { model: 'lchz.watch.n65bgl', status: 2, update_time: 1 },
  ],
  [
    { model: 'lchz.watch.n65bgl', status: 1.5, update_time: 10 },
    { model: 'lchz.watch.m65sm', status: 1.0, update_time: 20 },
    { model: 'lchz.watch.m65a', status: '1', update_time: '15' },
  ],
  [
    { model: '  Miwear.Watch.Q66GLN  ', status: 2, update_time: 100 },
    { model: 'miwear.watch.q66glt', status: 2, update_time: 100 },
  ],
  [
    { model: null, status: 1, update_time: 999 },
    { status: 1, update_time: 1000 },
    { model: { name: 'x' }, status: 1, update_time: 2000 },
    { model: 'miwear.watch.o63w', status: true },
  ],
  [
    { model: 'miwear.watch.o63w', status: 1, update_time: -5, create_time: -10 },
    { model: 'miwear.watch.o61', status: 1, update_time: -20, create_time: -1 },
  ],
  [
    { model: 'hmpace.watch.v6nfc', status: 1, update_time: 111 },
    { model: 'hmpace.watch.v7', status: 1, update_time: 111, create_time: 111 },
  ],
];

const sanitizeVectors = sanitizeInputs.map((input) => ({
  input: input === undefined ? null : input,
  inputIsUndefined: input === undefined,
  expected: sanitizeDeviceModel(input),
}));

const resolveVectors = resolveInputs.map((input) => ({
  input: input === undefined ? null : input,
  inputIsUndefined: input === undefined,
  expected: resolveWearableModelName(input),
}));

const parsePrimary = parseInputs.map((sources) => ({
  sources,
  expected: parsePrimaryWearableModel(sources),
}));

const fixture = {
  modelCount: Object.keys(XIAOMI_WEARABLE_MODELS).length,
  models: XIAOMI_WEARABLE_MODELS,
  sanitize: sanitizeVectors,
  resolve: resolveVectors,
  parsePrimary,
};

const outPath = resolve(__dirname, 'fixtures/device-models.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath} (${fixture.modelCount} models, ${sanitizeVectors.length} sanitize, ${resolveVectors.length} resolve, ${parsePrimary.length} parsePrimary)`);
