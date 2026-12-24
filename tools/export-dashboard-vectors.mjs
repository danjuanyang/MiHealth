/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 统计内核导出一致性测试向量（M3-4 聚合层）。
 * 用法：node --experimental-strip-types tools/export-dashboard-vectors.mjs [原项目 core/src 路径]
 *
 * 覆盖模块：
 *  - weather/location.ts —— 粗粒度位置（~0.1°）与天气缓存键；
 *  - analytics/dashboardHelpers.ts —— 24 个聚合辅助纯函数；
 *  - analytics/queryPlanner.ts —— 查询窗口规划与 SpO2 批量装配；
 *  - analytics/dailyOverview.ts —— computeDailyOverview（今日总览纯函数）；
 *  - analytics/trends.ts —— computeTrends（趋势纯函数）。
 *
 * `buildDailyOverview` / `buildTrends` / `build*Async` 依赖 `PulseDataReader` 存储接口，
 * 不在一致性向量范围内（Swift 侧直接用 HealthStore 实现，并由冒烟测试覆盖）。
 *
 * Map 一律序列化成 `[[key, value], ...]` 键值对数组以保留 JS 的插入顺序——
 * 聚合层大量依赖 `for (const [k, v] of map.entries())` 的遍历顺序来做浮点累加。
 *
 * 做法与其它导出脚本相同：把依赖的 TS 源文件复制到临时目录，把 `from '...js'` 改写为 `.ts`、
 * 纯类型 import 改 `import type`，用 Node 类型剥离直接运行原版实现。
 * 所有输入均为虚构样本，不含真实账号、凭证或设备标识。
 */
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const coreSrc = process.argv[2] ?? resolve(here, '../../miband-pulse/packages/core/src');

const tmp = mkdtempSync(join(tmpdir(), 'mihealth-ts4-'));
const FILES = [
  'analytics/dashboardHelpers.ts',
  'analytics/dailyOverview.ts',
  'analytics/trends.ts',
  'analytics/queryPlanner.ts',
  'analytics/comparison.ts',
  'analytics/energy.ts',
  'analytics/fitness.ts',
  'analytics/healthMonitor.ts',
  'analytics/recovery.ts',
  'analytics/sleep.ts',
  'analytics/strain.ts',
  'analytics/stress.ts',
  'analytics/trainingLoad.ts',
  'analytics/travel.ts',
  'weather/heatStress.ts',
  'weather/location.ts',
  'storage/types.ts',
  'domain/dedupe.ts',
  'domain/types.ts',
  'time/index.ts',
];
for (const rel of FILES) {
  const src = readFileSync(resolve(coreSrc, rel), 'utf8');
  let rewritten = src.replace(/(from\s+['"][^'"]+)\.js(['"])/g, '$1.ts$2');
  // storage/types.ts 的导入混有值（DEFAULT_USER_ID）与类型，必须先拆开，
  // 否则后面的「types.ts 一律 type-only」规则会把 DEFAULT_USER_ID 变成仅类型导入。
  rewritten = rewritten.replace(
    /import\s*\{([^}]*)\}\s*from\s*(['"][^'"]*\/storage\/types\.ts['"])/g,
    (_m, names, mod) => {
      const parts = names
        .split(',')
        .map((s) => s.trim())
        .filter(Boolean);
      const values = parts.filter((p) => !p.startsWith('type '));
      const types = parts.filter((p) => p.startsWith('type ')).map((p) => p.slice(5).trim());
      const out = [];
      if (values.length > 0) out.push(`import { ${values.join(', ')} } from ${mod};`);
      if (types.length > 0) out.push(`import type { ${types.join(', ')} } from ${mod};`);
      return out.join('\n');
    },
  );
  // 值导入但实际是类型的情况（Node 类型剥离不会擦除普通 import）
  rewritten = rewritten.replace(
    /import\s+\{([^}]*)\}\s+from\s+(['"][^'"]*\/types\.ts['"])/g,
    'import type {$1} from $2',
  );
  rewritten = rewritten.replace(
    /import\s+\{\s*SleepInterval\s*\}\s+from\s+(['"][^'"]*energy\.ts['"])/g,
    'import type { SleepInterval } from $1',
  );
  rewritten = rewritten.replace(
    /import\s+\{\s*RecoveryResult\s*\}\s+from\s+(['"][^'"]*recovery\.ts['"])/g,
    'import type { RecoveryResult } from $1',
  );
  const dest = resolve(tmp, rel);
  mkdirSync(dirname(dest), { recursive: true });
  writeFileSync(dest, rewritten, 'utf8');
}

const location = await import(pathToFileURL(resolve(tmp, 'weather/location.ts')).href);
const helpers = await import(pathToFileURL(resolve(tmp, 'analytics/dashboardHelpers.ts')).href);
const planner = await import(pathToFileURL(resolve(tmp, 'analytics/queryPlanner.ts')).href);
const dailyOverview = await import(pathToFileURL(resolve(tmp, 'analytics/dailyOverview.ts')).href);
const trends = await import(pathToFileURL(resolve(tmp, 'analytics/trends.ts')).href);

// ---------- 确定性伪随机样本（线性同余），仅用于生成输入 ----------
function lcg(seed) {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

const BASE_DATE = '2026-12-23';
const TZ = 'Asia/Shanghai';
/** 固定「现在」：2026-12-23 21:30:00 +08:00。 */
const NOW_SEC = Math.floor(Date.UTC(2026, 11, 23, 13, 30, 0) / 1000);

function dateAt(deltaDays) {
  const [y, m, d] = BASE_DATE.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + deltaDays));
  const yy = dt.getUTCFullYear();
  const mm = String(dt.getUTCMonth() + 1).padStart(2, '0');
  const dd = String(dt.getUTCDate()).padStart(2, '0');
  return `${yy}-${mm}-${dd}`;
}

/** 某天 00:00 (+08:00) 的 epoch 秒。 */
function dayStartSec(isoDate) {
  const [y, m, d] = isoDate.split('-').map(Number);
  return Math.floor(Date.UTC(y, m - 1, d, -8, 0, 0) / 1000);
}

// ---------- Map ⇄ pairs ----------

function mapToPairs(map) {
  return [...map.entries()];
}

function pairsToMap(pairs) {
  return new Map(pairs);
}

// ---------- 样本构造器 ----------

function profile(o = {}) {
  return {
    age: o.age ?? 30,
    sex: o.sex ?? 'male',
    customMaxHr: o.customMaxHr ?? null,
    heightCm: o.heightCm ?? 172,
    weightKg: o.weightKg ?? 68,
    baseSleepNeedMin: o.baseSleepNeedMin ?? 450,
    stepGoal: o.stepGoal ?? 8000,
    syncIntervalMinutes: o.syncIntervalMinutes ?? 60,
    language: o.language ?? 'zh-CN',
    stressSource: o.stressSource ?? 'autonomic',
    weatherHeatAdjust: o.weatherHeatAdjust ?? false,
    weatherLat: o.weatherLat ?? null,
    weatherLon: o.weatherLon ?? null,
    weatherTzOffsetMin: o.weatherTzOffsetMin ?? null,
  };
}

function hrSamples(seed, count, startTs, stepSec, minBpm, maxBpm) {
  const rnd = lcg(seed);
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push({ timestamp: startTs + i * stepSec, bpm: Math.round(minBpm + rnd() * (maxBpm - minBpm)) });
  }
  return out;
}

function spo2Samples(seed, count, startTs, stepSec, minVal, maxVal) {
  const rnd = lcg(seed);
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push({ timestamp: startTs + i * stepSec, value: Math.round(minVal + rnd() * (maxVal - minVal)) });
  }
  return out;
}

function stressSamples(seed, count, startTs, stepSec, minVal, maxVal) {
  const rnd = lcg(seed);
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push({
      timestamp: startTs + i * stepSec,
      value: Math.round(minVal + rnd() * (maxVal - minVal)),
      source: 'device',
    });
  }
  return out;
}

function stage(start, end, st) {
  return { startTime: start, endTime: end, stage: st };
}

function sleepRow(o) {
  return {
    startTime: o.startTime,
    endTime: o.endTime,
    date: o.date,
    durationMin: o.durationMin,
    deepMin: o.deepMin ?? 0,
    lightMin: o.lightMin ?? 0,
    remMin: o.remMin ?? 0,
    awakeMin: o.awakeMin ?? 0,
    efficiency: o.efficiency ?? 0,
    stages: o.stages ?? [],
    avgHrvMs: o.avgHrvMs ?? null,
    minHrvMs: o.minHrvMs ?? null,
    maxHrvMs: o.maxHrvMs ?? null,
    hrvAnalysisTimeSec: o.hrvAnalysisTimeSec ?? null,
    avgHr: o.avgHr ?? null,
    inBedStartTs: o.inBedStartTs ?? null,
    inBedEndTs: o.inBedEndTs ?? null,
    breathRate: o.breathRate ?? null,
    breathQuality: o.breathQuality ?? null,
    tzOffsetMin: o.tzOffsetMin ?? null,
  };
}

/** 完整一夜（8 小时，23:00 → 07:00），含 2 段清醒与 1 个 120 秒分期缺口。 */
function fullNight(isoDate, o = {}) {
  const start = dayStartSec(isoDate) - 3600; // 前一天 23:00
  const end = start + 28800;
  const stages = o.stages ?? [
    stage(start, start + 3600, 2),
    stage(start + 3600, start + 7200, 3),
    stage(start + 7200, start + 7800, 5),
    stage(start + 7800, start + 12600, 4),
    stage(start + 12600, start + 13000, 5),
    stage(start + 13000, start + 20400, 2),
    stage(start + 20520, end, 4),
  ];
  return sleepRow({
    startTime: start,
    endTime: end,
    date: isoDate,
    durationMin: o.durationMin ?? 470,
    deepMin: o.deepMin ?? 95,
    lightMin: o.lightMin ?? 250,
    remMin: o.remMin ?? 110,
    awakeMin: o.awakeMin ?? 28,
    efficiency: o.efficiency ?? 92,
    stages,
    avgHrvMs: o.avgHrvMs ?? 52,
    minHrvMs: o.minHrvMs ?? 38,
    maxHrvMs: o.maxHrvMs ?? 71,
    hrvAnalysisTimeSec: o.hrvAnalysisTimeSec ?? 3600,
    avgHr: o.avgHr ?? 54,
    breathRate: o.breathRate ?? 14.5,
    breathQuality: o.breathQuality ?? 88,
    tzOffsetMin: o.tzOffsetMin ?? 480,
  });
}

function workoutRow(o) {
  return {
    startTime: o.startTime,
    endTime: o.endTime,
    sportKey: o.sportKey ?? 'running',
    category: o.category ?? 'running',
    sportType: o.sportType ?? 1,
    durationSec: o.durationSec,
    distanceM: o.distanceM ?? null,
    calories: o.calories ?? null,
    avgHr: o.avgHr ?? null,
    maxHr: o.maxHr ?? null,
    minHr: o.minHr ?? null,
    avgPaceSecPerKm: o.avgPaceSecPerKm ?? null,
    maxSpeedKmh: o.maxSpeedKmh ?? null,
    steps: o.steps ?? null,
    avgCadence: o.avgCadence ?? null,
    zonesSec: o.zonesSec ?? { warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 },
    elevationGainM: o.elevationGainM ?? null,
    elevationLossM: o.elevationLossM ?? null,
    aerobicEffect: o.aerobicEffect ?? null,
    anaerobicEffect: o.anaerobicEffect ?? null,
    recoveryTimeHours: o.recoveryTimeHours ?? null,
    avgStrideCm: o.avgStrideCm ?? null,
    avgGroundContactMs: o.avgGroundContactMs ?? null,
    tzOffsetMin: o.tzOffsetMin ?? 480,
    weatherTempC: o.weatherTempC ?? null,
    weatherHumidityPct: o.weatherHumidityPct ?? null,
    weatherDewPointC: o.weatherDewPointC ?? null,
    weatherCityId: o.weatherCityId ?? null,
    date: o.date,
  };
}

/** 一次标准跑步（40 分钟 / 8 km / 平均心率 150）。 */
function runWorkout(isoDate, o = {}) {
  const start = dayStartSec(isoDate) + 18 * 3600;
  const durationSec = o.durationSec ?? 2400;
  return workoutRow({
    startTime: start,
    endTime: start + durationSec,
    durationSec,
    distanceM: o.distanceM ?? 8000,
    calories: o.calories ?? 520,
    avgHr: o.avgHr ?? 150,
    maxHr: o.maxHr ?? 176,
    minHr: o.minHr ?? 96,
    avgPaceSecPerKm: o.avgPaceSecPerKm ?? 300,
    avgCadence: o.avgCadence ?? 170,
    zonesSec: o.zonesSec ?? { warmup: 300, fatBurn: 600, aerobic: 900, anaerobic: 400, extreme: 100 },
    elevationGainM: o.elevationGainM ?? 12,
    elevationLossM: o.elevationLossM ?? 10,
    date: isoDate,
    ...(o.weather ?? {}),
  });
}

function walkWorkout(isoDate, o = {}) {
  const start = dayStartSec(isoDate) + 12 * 3600;
  const durationSec = o.durationSec ?? 1800;
  return workoutRow({
    startTime: start,
    endTime: start + durationSec,
    sportKey: 'walking',
    category: 'walking',
    sportType: 2,
    durationSec,
    distanceM: o.distanceM ?? 3000,
    calories: o.calories ?? 180,
    avgHr: o.avgHr ?? 110,
    maxHr: o.maxHr ?? 128,
    minHr: o.minHr ?? 82,
    avgPaceSecPerKm: o.avgPaceSecPerKm ?? 600,
    avgCadence: o.avgCadence ?? 108,
    zonesSec: o.zonesSec ?? { warmup: 600, fatBurn: 900, aerobic: 300, anaerobic: 0, extreme: 0 },
    date: isoDate,
  });
}

function hourlySteps(isoDate, stepsPerHour) {
  const base = dayStartSec(isoDate);
  return stepsPerHour.map((steps, h) => ({ ts: base + h * 3600, steps }));
}

// ---------- 非有限数哨兵 + safe ----------

/**
 * `JSON.stringify` 会把 `NaN` / `±Infinity` 序列化成 `null`，而 TS 侧 `x == null` 与
 * `Number.isFinite(x)` 语义完全不同（`null` 是「缺失」，`NaN` 是「有值但非有限」）。
 * 这里统一用字符串哨兵编码，Swift 侧读取时还原成真正的非有限数。
 */
const NON_FINITE = new Map([
  [Number.NaN, '__NaN__'],
  [Number.POSITIVE_INFINITY, '__Infinity__'],
  [Number.NEGATIVE_INFINITY, '__-Infinity__'],
]);

function encodeNonFinite(_key, value) {
  if (typeof value === 'number' && !Number.isFinite(value)) {
    return NON_FINITE.get(value) ?? '__NaN__';
  }
  return value;
}

function safe(fn) {
  try {
    return { ok: true, value: fn() };
  } catch (err) {
    return { ok: false, error: String(err?.message ?? err) };
  }
}

// ================= weather/location =================

const roundCoarseCases = [
  25.04, 25.05, 25.06, 25.14, 25.15, -25.05, -25.04, 0, 0.04, 0.05, 121.564, 179.95, -179.95,
  12.3456789, Number.NaN, 1e-9,
];

const validLocCases = [
  { lat: 25.0, lon: 121.5 },
  { lat: -90, lon: -180 },
  { lat: 90, lon: 180 },
  { lat: 90.1, lon: 0 },
  { lat: 0, lon: 180.1 },
  { lat: null, lon: 121.5 },
  { lat: 25.0, lon: null },
  { lat: null, lon: null },
  { lat: undefined, lon: 121.5 },
  { lat: Number.NaN, lon: 121.5 },
  { lat: 25.0, lon: Number.POSITIVE_INFINITY },
  { lat: Number.NEGATIVE_INFINITY, lon: 0 },
];

const locKeyCases = [
  { lat: 25.03, lon: 121.56 },
  { lat: 25.05, lon: 121.55 },
  { lat: -25.04, lon: -121.56 },
  { lat: 0, lon: 0 },
  { lat: 25, lon: 121.5 },
  { lat: 25.049999, lon: 121.549999 },
];

const tzCompatCases = [
  { w: 480, l: 480 },
  { w: 480, l: 495 },
  { w: 480, l: 496 },
  { w: 480, l: 465 },
  { w: 480, l: 464 },
  { w: -480, l: 480 },
  { w: null, l: 480 },
  { w: 480, l: null },
  { w: null, l: null },
  { w: Number.NaN, l: 480 },
  { w: 480, l: Number.NaN },
  { w: Number.POSITIVE_INFINITY, l: 480 },
];

// ================= dashboardHelpers =================

// ---- isPartialDayForHr ----
const partialDayCases = [
  { name: 'not_today', date: dateAt(-1), today: BASE_DATE, hr: hrSamples(1, 40, 1000, 600, 60, 120), hour: 10 },
  { name: 'today_evening_hour', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(2, 40, 1000, 600, 60, 120), hour: 20 },
  { name: 'today_hour_19', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(3, 40, 1000, 600, 60, 120), hour: 19 },
  { name: 'today_no_samples', date: BASE_DATE, today: BASE_DATE, hr: [], hour: 10 },
  { name: 'today_one_sample', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(4, 1, 1000, 600, 60, 120), hour: 10 },
  { name: 'today_two_samples', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(5, 2, 1000, 600, 60, 120), hour: 10 },
  { name: 'today_span_16h', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(6, 10, 1000, 6400, 60, 120), hour: 10 },
  { name: 'today_span_15h59m', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(7, 10, 1000, 6390, 60, 120), hour: 10 },
  { name: 'today_unsorted', date: BASE_DATE, today: BASE_DATE, hr: hrSamples(8, 12, 1000, 3600, 60, 120).reverse(), hour: 10 },
  { name: 'empty_date', date: '', today: BASE_DATE, hr: hrSamples(9, 5, 1000, 600, 60, 120), hour: 10 },
];

// ---- getPrimaryOvernightEpisode / getOvernightEpisodeAvgHr / buildPrimaryOvernightMap ----
const nap = sleepRow({
  startTime: dayStartSec(BASE_DATE) + 13 * 3600,
  endTime: dayStartSec(BASE_DATE) + 14 * 3600,
  date: BASE_DATE,
  durationMin: 60,
  avgHrvMs: 40,
  avgHr: 58,
});

const splitNightA = sleepRow({
  startTime: dayStartSec(BASE_DATE) - 3600,
  endTime: dayStartSec(BASE_DATE) + 3 * 3600,
  date: BASE_DATE,
  durationMin: 240,
  avgHrvMs: 48,
  minHrvMs: 35,
  maxHrvMs: 66,
  avgHr: 55,
  tzOffsetMin: 480,
});
const splitNightB = sleepRow({
  startTime: dayStartSec(BASE_DATE) + 3 * 3600 + 300,
  endTime: dayStartSec(BASE_DATE) + 7 * 3600,
  date: BASE_DATE,
  durationMin: 235,
  avgHrvMs: 61,
  minHrvMs: 44,
  maxHrvMs: 80,
  avgHr: 52,
  tzOffsetMin: 480,
});

const primaryEpisodeCases = [
  { name: 'empty', sessions: [] },
  { name: 'single_full_night', sessions: [fullNight(BASE_DATE)] },
  { name: 'night_plus_nap', sessions: [fullNight(BASE_DATE), nap] },
  { name: 'nap_only', sessions: [nap] },
  { name: 'split_night', sessions: [splitNightA, splitNightB] },
  { name: 'split_night_plus_nap', sessions: [nap, splitNightB, splitNightA] },
  { name: 'two_nights', sessions: [fullNight(dateAt(-1)), fullNight(BASE_DATE)] },
  {
    name: 'no_hrv_no_hr',
    sessions: [sleepRow({ startTime: dayStartSec(BASE_DATE) - 3600, endTime: dayStartSec(BASE_DATE) + 7 * 3600, date: BASE_DATE, durationMin: 480 })],
  },
  {
    name: 'hr_out_of_range',
    sessions: [
      sleepRow({
        startTime: dayStartSec(BASE_DATE) - 3600,
        endTime: dayStartSec(BASE_DATE) + 7 * 3600,
        date: BASE_DATE,
        durationMin: 480,
        avgHr: 240,
      }),
    ],
  },
  {
    name: 'exact_180_min',
    sessions: [
      sleepRow({
        startTime: dayStartSec(BASE_DATE) - 3600,
        endTime: dayStartSec(BASE_DATE) + 2 * 3600,
        date: BASE_DATE,
        durationMin: 180,
        avgHr: 50,
      }),
    ],
  },
  {
    name: 'just_under_180_min',
    sessions: [
      sleepRow({
        startTime: dayStartSec(BASE_DATE) - 3600,
        endTime: dayStartSec(BASE_DATE) + 2 * 3600 - 60,
        date: BASE_DATE,
        durationMin: 179,
        avgHr: 50,
      }),
    ],
  },
];

const primaryMapCases = [
  { name: 'empty', sleepByDate: [] },
  {
    name: 'two_dates',
    sleepByDate: [
      [dateAt(-1), [fullNight(dateAt(-1))]],
      [BASE_DATE, [fullNight(BASE_DATE), nap]],
    ],
  },
  {
    name: 'nap_only_date',
    sleepByDate: [
      [BASE_DATE, [nap]],
      [dateAt(-1), [fullNight(dateAt(-1))]],
    ],
  },
  { name: 'empty_rows', sleepByDate: [[BASE_DATE, []]] },
];

// ---- getEpisodeWindow ----
const episodeWindowCases = [
  { name: 'empty', episode: [] },
  { name: 'single', episode: [fullNight(BASE_DATE)] },
  { name: 'two_overlapping', episode: [splitNightA, splitNightB] },
  { name: 'two_disjoint', episode: [fullNight(dateAt(-1)), fullNight(BASE_DATE)] },
];

// ---- mergeEpisodeStages ----
const mergeStageCases = [
  { name: 'empty', episode: [] },
  { name: 'single_stage', episode: [sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16, stages: [stage(1000, 2000, 2)] })] },
  { name: 'no_stages', episode: [sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16 })] },
  { name: 'contiguous', episode: [sleepRow({ startTime: 1000, endTime: 3000, date: BASE_DATE, durationMin: 33, stages: [stage(1000, 2000, 2), stage(2000, 3000, 3)] })] },
  { name: 'gap_60s', episode: [sleepRow({ startTime: 1000, endTime: 3060, date: BASE_DATE, durationMin: 34, stages: [stage(1000, 2000, 2), stage(2060, 3060, 3)] })] },
  { name: 'gap_59s', episode: [sleepRow({ startTime: 1000, endTime: 3059, date: BASE_DATE, durationMin: 34, stages: [stage(1000, 2000, 2), stage(2059, 3059, 3)] })] },
  { name: 'gap_300s', episode: [sleepRow({ startTime: 1000, endTime: 3300, date: BASE_DATE, durationMin: 38, stages: [stage(1000, 2000, 2), stage(2300, 3300, 4)] })] },
  {
    name: 'two_rows_unsorted',
    episode: [
      sleepRow({ startTime: 5000, endTime: 6000, date: BASE_DATE, durationMin: 16, stages: [stage(5000, 6000, 4)] }),
      sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16, stages: [stage(1000, 2000, 2)] }),
    ],
  },
  { name: 'full_night', episode: [fullNight(BASE_DATE)] },
];

// ---- extractHrvFromPrimaryEpisode ----
const hrvExtractCases = [
  { name: 'null', primaryEp: null },
  { name: 'empty', primaryEp: [] },
  { name: 'full_night', primaryEp: [fullNight(BASE_DATE)] },
  { name: 'split_night', primaryEp: [splitNightA, splitNightB] },
  { name: 'no_hrv', primaryEp: [sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133 })] },
  {
    name: 'hrv_out_of_range',
    primaryEp: [
      sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133, avgHrvMs: 4 }),
      sleepRow({ startTime: 9000, endTime: 18000, date: BASE_DATE, durationMin: 150, avgHrvMs: 301 }),
    ],
  },
  {
    name: 'hrv_nan',
    primaryEp: [sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133, avgHrvMs: Number.NaN })],
  },
  {
    name: 'zero_duration',
    primaryEp: [
      sleepRow({ startTime: 1000, endTime: 1000, date: BASE_DATE, durationMin: 0, avgHrvMs: 50, minHrvMs: 40, maxHrvMs: 60 }),
      sleepRow({ startTime: 1000, endTime: 5000, date: BASE_DATE, durationMin: 66, avgHrvMs: 60, minHrvMs: 50, maxHrvMs: 70 }),
    ],
  },
  {
    name: 'range_missing',
    primaryEp: [sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133, avgHrvMs: 55 })],
  },
  {
    name: 'range_partial',
    primaryEp: [
      sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133, avgHrvMs: 55, minHrvMs: 40 }),
      sleepRow({ startTime: 9000, endTime: 18000, date: BASE_DATE, durationMin: 150, avgHrvMs: 65, maxHrvMs: 80 }),
    ],
  },
  {
    name: 'range_nan',
    primaryEp: [
      sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133, avgHrvMs: 55, minHrvMs: Number.NaN, maxHrvMs: 70 }),
    ],
  },
];

// ---- groupSleepRowsByDate ----
const groupRowsCases = [
  { name: 'empty', sleepRows: [] },
  { name: 'single_night', sleepRows: [fullNight(BASE_DATE)] },
  { name: 'two_nights', sleepRows: [fullNight(dateAt(-1)), fullNight(BASE_DATE)] },
  { name: 'night_plus_nap', sleepRows: [fullNight(BASE_DATE), nap] },
  { name: 'split_night', sleepRows: [splitNightA, splitNightB] },
  { name: 'cross_midnight_dup', sleepRows: [fullNight(dateAt(-1)), fullNight(BASE_DATE), fullNight(BASE_DATE)] },
];

// ---- extractSleepIntervalsForDate / extractSleepEnvelopeIntervalsForDate ----
const sleepIntervalCases = [
  { name: 'no_rows', date: BASE_DATE, sleepByDate: [] },
  { name: 'full_night', date: BASE_DATE, sleepByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]] },
  {
    name: 'today_and_next',
    date: BASE_DATE,
    sleepByDate: [
      [BASE_DATE, [fullNight(BASE_DATE)]],
      [dateAt(1), [fullNight(dateAt(1))]],
    ],
  },
  { name: 'no_stages', date: BASE_DATE, sleepByDate: [[BASE_DATE, [sleepRow({ startTime: 1000, endTime: 9000, date: BASE_DATE, durationMin: 133 })]]] },
  {
    name: 'zero_length_row',
    date: BASE_DATE,
    sleepByDate: [[BASE_DATE, [sleepRow({ startTime: 1000, endTime: 1000, date: BASE_DATE, durationMin: 0 })]]],
  },
  {
    name: 'stages_with_awake',
    date: BASE_DATE,
    sleepByDate: [
      [
        BASE_DATE,
        [
          sleepRow({
            startTime: 1000,
            endTime: 5000,
            date: BASE_DATE,
            durationMin: 66,
            stages: [stage(1000, 2000, 2), stage(2000, 2500, 5), stage(2500, 3000, 3), stage(3000, 3000, 4)],
          }),
        ],
      ],
    ],
  },
  { name: 'invalid_date', date: 'not-a-date', sleepByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]] },
];

// ---- sliceSpO2ByTimestampRange ----
const spo2SliceSamples = spo2Samples(31, 40, 1000, 60, 92, 99);
const spo2SliceCases = [
  { name: 'empty', samples: [], start: 1000, end: 2000 },
  { name: 'full', samples: spo2SliceSamples, start: 0, end: 1e9 },
  { name: 'exact_first', samples: spo2SliceSamples, start: 1000, end: 1000 },
  { name: 'exact_last', samples: spo2SliceSamples, start: 3340, end: 3340 },
  { name: 'middle', samples: spo2SliceSamples, start: 1500, end: 1900 },
  { name: 'before_all', samples: spo2SliceSamples, start: 0, end: 999 },
  { name: 'after_all', samples: spo2SliceSamples, start: 4000, end: 5000 },
  { name: 'reversed', samples: spo2SliceSamples, start: 2000, end: 1000 },
  { name: 'equal_bounds_miss', samples: spo2SliceSamples, start: 1501, end: 1501 },
  { name: 'single_sample', samples: [{ timestamp: 1000, value: 97 }], start: 1000, end: 1000 },
  { name: 'negative_ts', samples: [{ timestamp: -100, value: 97 }, { timestamp: 0, value: 98 }], start: -100, end: 0 },
];

// ---- meanValidRhr / averageSpo2 / medianRecoverySpo2 ----
const meanRhrCases = [
  { name: 'empty', vals: [] },
  { name: 'all_valid', vals: [55, 60, 65] },
  { name: 'mixed', vals: [29, 30, 55, 130, 131] },
  { name: 'all_invalid', vals: [10, 200] },
  { name: 'nan', vals: [Number.NaN, 55] },
  { name: 'infinity', vals: [Number.POSITIVE_INFINITY, 60] },
  { name: 'boundary', vals: [30, 130] },
  { name: 'rounding', vals: [55.55, 55.55] },
];

const avgSpo2Cases = [
  { name: 'empty', vals: [] },
  { name: 'single', vals: [97] },
  { name: 'three', vals: [96, 97, 98] },
  { name: 'rounding', vals: [96.55, 97.55] },
  { name: 'nan', vals: [Number.NaN, 97] },
];

const medianSpo2Cases = [
  { name: 'empty', vals: [] },
  { name: 'one', vals: [97] },
  { name: 'two', vals: [96, 98] },
  { name: 'three', vals: [98, 96, 97] },
  { name: 'four', vals: [99, 96, 98, 97] },
  { name: 'outlier', vals: [97, 97, 97, 60] },
  { name: 'nan', vals: [Number.NaN, 97, 98] },
  { name: 'rounding', vals: [96.55, 97.55, 98.55] },
];

// ---- findMissingRhrDateSpans ----
const missingRhrCases = [
  {
    name: 'empty_baseline',
    baselineDates: [],
    hrFetchStart: dateAt(-30),
    rhrMap: [],
    sleepByDate: [],
  },
  {
    name: 'all_present',
    baselineDates: [dateAt(-3), dateAt(-2), dateAt(-1)],
    hrFetchStart: dateAt(-30),
    rhrMap: [
      [dateAt(-3), 55],
      [dateAt(-2), 56],
      [dateAt(-1), 57],
    ],
    sleepByDate: [],
  },
  {
    name: 'all_missing_single_span',
    baselineDates: [dateAt(-3), dateAt(-2), dateAt(-1)],
    hrFetchStart: dateAt(-30),
    rhrMap: [],
    sleepByDate: [],
  },
  {
    name: 'two_spans',
    baselineDates: [dateAt(-5), dateAt(-4), dateAt(-2), dateAt(-1)],
    hrFetchStart: dateAt(-30),
    rhrMap: [[dateAt(-3), 55]],
    sleepByDate: [],
  },
  {
    name: 'skipped_by_fetch_start',
    baselineDates: [dateAt(-5), dateAt(-4), dateAt(-3)],
    hrFetchStart: dateAt(-4),
    rhrMap: [],
    sleepByDate: [],
  },
  {
    name: 'invalid_rhr_values',
    baselineDates: [dateAt(-2), dateAt(-1)],
    hrFetchStart: dateAt(-30),
    rhrMap: [
      [dateAt(-2), 200],
      [dateAt(-1), 20],
    ],
    sleepByDate: [],
  },
  {
    name: 'covered_by_sleep_hr',
    baselineDates: [dateAt(-2), dateAt(-1)],
    hrFetchStart: dateAt(-30),
    rhrMap: [],
    sleepByDate: [[dateAt(-2), [fullNight(dateAt(-2))]]],
  },
  {
    name: 'nan_rhr',
    baselineDates: [dateAt(-2), dateAt(-1)],
    hrFetchStart: dateAt(-30),
    rhrMap: [[dateAt(-2), Number.NaN]],
    sleepByDate: [],
  },
];

// ---- resolveRestingHr ----
const denseHr = hrSamples(41, 480, dayStartSec(BASE_DATE), 60, 48, 150);
const sparseHr = hrSamples(42, 8, dayStartSec(BASE_DATE), 600, 48, 150);
const resolveRhrCases = [
  { name: 'explicit', date: BASE_DATE, rhrMap: [[BASE_DATE, 55]], sessions: [], hr: [] },
  { name: 'explicit_invalid', date: BASE_DATE, rhrMap: [[BASE_DATE, 200]], sessions: [], hr: [] },
  { name: 'explicit_boundary_low', date: BASE_DATE, rhrMap: [[BASE_DATE, 30]], sessions: [], hr: [] },
  { name: 'explicit_boundary_high', date: BASE_DATE, rhrMap: [[BASE_DATE, 130]], sessions: [], hr: [] },
  { name: 'explicit_nan', date: BASE_DATE, rhrMap: [[BASE_DATE, Number.NaN]], sessions: [], hr: [] },
  { name: 'from_sleep', date: BASE_DATE, rhrMap: [], sessions: [fullNight(BASE_DATE)], hr: [] },
  { name: 'sleep_hr_invalid', date: BASE_DATE, rhrMap: [], sessions: [nap], hr: [] },
  { name: 'from_hr_dense', date: BASE_DATE, rhrMap: [], sessions: [], hr: denseHr },
  { name: 'from_hr_sparse', date: BASE_DATE, rhrMap: [], sessions: [], hr: sparseHr },
  { name: 'hr_too_few', date: BASE_DATE, rhrMap: [], sessions: [], hr: hrSamples(43, 11, dayStartSec(BASE_DATE), 60, 50, 90) },
  { name: 'hr_short_span', date: BASE_DATE, rhrMap: [], sessions: [], hr: hrSamples(44, 30, dayStartSec(BASE_DATE), 60, 50, 90) },
  { name: 'hr_p10_out_of_range', date: BASE_DATE, rhrMap: [], sessions: [], hr: hrSamples(45, 480, dayStartSec(BASE_DATE), 60, 200, 240) },
  { name: 'nothing', date: BASE_DATE, rhrMap: [], sessions: [], hr: [] },
  { name: 'sleep_wins_over_hr', date: BASE_DATE, rhrMap: [], sessions: [fullNight(BASE_DATE)], hr: denseHr },
];

// ---- downsampleHr ----
const downsampleCases = [
  { name: 'empty', samples: [], maxPoints: 180 },
  { name: 'under_limit', samples: hrSamples(51, 10, 1000, 60, 60, 120), maxPoints: 180 },
  { name: 'at_limit', samples: hrSamples(52, 180, 1000, 60, 60, 120), maxPoints: 180 },
  { name: 'over_limit', samples: hrSamples(53, 1000, 1000, 60, 60, 120), maxPoints: 180 },
  { name: 'small_max', samples: hrSamples(54, 100, 1000, 60, 60, 120), maxPoints: 7 },
  { name: 'max_one', samples: hrSamples(55, 10, 1000, 60, 60, 120), maxPoints: 1 },
  { name: 'default_max', samples: hrSamples(56, 400, 1000, 60, 60, 120), maxPoints: undefined },
];

// ---- resolveActiveCalories ----
const activeCalCases = [
  {
    name: 'no_weight_falls_back_to_device',
    hr: denseHr,
    profile: profile({ weightKg: null }),
    restingHr: 55,
    deviceKcal: 420,
    calibratedVo2Max: null,
    sleepIntervals: [],
    dailySteps: 8000,
    dayWorkouts: [],
  },
  {
    name: 'dense_hr_calibrated',
    hr: denseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 420,
    calibratedVo2Max: 48,
    sleepIntervals: [{ startTime: dayStartSec(BASE_DATE) - 3600, endTime: dayStartSec(BASE_DATE) + 7 * 3600 }],
    dailySteps: 8000,
    dayWorkouts: [],
  },
  {
    name: 'dense_hr_no_vo2',
    hr: denseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 420,
    calibratedVo2Max: null,
    sleepIntervals: [],
    dailySteps: 0,
    dayWorkouts: [],
  },
  {
    name: 'sparse_hr_device_wins',
    hr: sparseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 900,
    calibratedVo2Max: null,
    sleepIntervals: [],
    dailySteps: 2000,
    dayWorkouts: [],
  },
  {
    name: 'sparse_hr_hr_wins',
    hr: sparseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 10,
    calibratedVo2Max: null,
    sleepIntervals: [],
    dailySteps: 12000,
    dayWorkouts: [],
  },
  {
    name: 'no_hr_no_device',
    hr: [],
    profile: profile(),
    restingHr: 55,
    deviceKcal: 0,
    calibratedVo2Max: null,
    sleepIntervals: [],
    dailySteps: 0,
    dayWorkouts: [],
  },
  {
    name: 'unmonitored_workout_calories',
    hr: hrSamples(61, 480, dayStartSec(BASE_DATE), 60, 50, 70),
    profile: profile(),
    restingHr: 55,
    deviceKcal: 100,
    calibratedVo2Max: 48,
    sleepIntervals: [],
    dailySteps: 3000,
    dayWorkouts: [runWorkout(BASE_DATE)],
  },
  {
    name: 'monitored_workout_calories',
    hr: denseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 100,
    calibratedVo2Max: 48,
    sleepIntervals: [],
    dailySteps: 3000,
    dayWorkouts: [runWorkout(BASE_DATE)],
  },
  {
    name: 'non_step_workout_excluded_from_neat',
    hr: denseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 100,
    calibratedVo2Max: 48,
    sleepIntervals: [],
    dailySteps: 9000,
    dayWorkouts: [
      workoutRow({
        startTime: dayStartSec(BASE_DATE) + 8 * 3600,
        endTime: dayStartSec(BASE_DATE) + 9 * 3600,
        sportKey: 'cycling',
        category: 'cycling',
        durationSec: 3600,
        distanceM: 20000,
        calories: 400,
        avgHr: 130,
        date: BASE_DATE,
      }),
    ],
  },
  {
    name: 'resting_hr_null',
    hr: denseHr,
    profile: profile(),
    restingHr: null,
    deviceKcal: 420,
    calibratedVo2Max: 48,
    sleepIntervals: [],
    dailySteps: 8000,
    dayWorkouts: [],
  },
  {
    name: 'undefined_optionals',
    hr: denseHr,
    profile: profile(),
    restingHr: 55,
    deviceKcal: 420,
    calibratedVo2Max: undefined,
    sleepIntervals: undefined,
    dailySteps: undefined,
    dayWorkouts: undefined,
  },
];

// ---- summarizeWorkoutSpO2 ----
const summarizeSpo2Cases = [
  { name: 'empty_window', w: runWorkout(BASE_DATE), windowVals: [] },
  { name: 'single', w: runWorkout(BASE_DATE), windowVals: [97] },
  { name: 'three', w: runWorkout(BASE_DATE), windowVals: [96, 97, 98] },
  { name: 'rounding', w: walkWorkout(BASE_DATE), windowVals: [96.55, 97.55] },
  { name: 'nan', w: walkWorkout(BASE_DATE), windowVals: [Number.NaN, 97] },
  { name: 'negative', w: walkWorkout(BASE_DATE), windowVals: [-1, 0] },
];

// ---- resolveActiveWeatherLocationKey / scopeWorkoutsWeatherToProfile ----
const weatherProfileCases = [
  { name: 'disabled', profile: profile() },
  { name: 'enabled_no_location', profile: profile({ weatherHeatAdjust: true }) },
  { name: 'enabled_valid', profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56, weatherTzOffsetMin: 480 }) },
  { name: 'enabled_invalid_lat', profile: profile({ weatherHeatAdjust: true, weatherLat: 91, weatherLon: 121.56 }) },
  { name: 'enabled_nan', profile: profile({ weatherHeatAdjust: true, weatherLat: Number.NaN, weatherLon: 121.56 }) },
  { name: 'enabled_rounding', profile: profile({ weatherHeatAdjust: true, weatherLat: 25.05, weatherLon: 121.55 }) },
  { name: 'disabled_with_location', profile: profile({ weatherHeatAdjust: false, weatherLat: 25.03, weatherLon: 121.56 }) },
];

const scopedWorkoutCases = [
  {
    name: 'weather_off_strips_all',
    profile: profile(),
    workouts: [runWorkout(BASE_DATE, { weather: { weatherTempC: 30, weatherHumidityPct: 70, weatherDewPointC: 24, weatherCityId: '25.0,121.6' } })],
  },
  {
    name: 'weather_on_matching_key',
    profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56 }),
    workouts: [runWorkout(BASE_DATE, { weather: { weatherTempC: 30, weatherHumidityPct: 70, weatherDewPointC: 24, weatherCityId: '25.0,121.6' } })],
  },
  {
    name: 'weather_on_mismatched_key',
    profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56 }),
    workouts: [runWorkout(BASE_DATE, { weather: { weatherTempC: 30, weatherHumidityPct: 70, weatherDewPointC: 24, weatherCityId: '24.0,121.6' } })],
  },
  {
    name: 'weather_on_missing_temp',
    profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56 }),
    workouts: [runWorkout(BASE_DATE, { weather: { weatherHumidityPct: 70, weatherCityId: '25.0,121.6' } })],
  },
  {
    name: 'no_weather_fields_untouched',
    profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56 }),
    workouts: [runWorkout(BASE_DATE)],
  },
  {
    name: 'partial_weather_fields',
    profile: profile(),
    workouts: [runWorkout(BASE_DATE, { weather: { weatherTempC: 30 } })],
  },
  { name: 'empty', profile: profile(), workouts: [] },
];

// ---- attachWorkoutVo2Estimates ----
const attachVo2Cases = [
  {
    name: 'no_workouts',
    workouts: [],
    profile: profile(),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'single_run',
    workouts: [{ ...runWorkout(BASE_DATE), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null }],
    profile: profile(),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'rhr_null_skips',
    workouts: [{ ...runWorkout(BASE_DATE), spo2Avg: 97, spo2Min: 95, spo2Max: 99, vo2MaxEstimate: null }],
    profile: profile(),
    resolveRhrForDate: () => null,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'with_max_hr_resolver',
    workouts: [
      { ...runWorkout(dateAt(-2)), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null },
      { ...runWorkout(BASE_DATE), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null },
    ],
    profile: profile(),
    resolveRhrForDate: (d) => (d === dateAt(-2) ? 52 : 56),
    resolveMaxHrForDate: (d) => (d === dateAt(-2) ? 185 : 190),
  },
  {
    name: 'walk_workout',
    workouts: [{ ...walkWorkout(BASE_DATE), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null }],
    profile: profile(),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'heat_adjusted',
    workouts: [
      {
        ...runWorkout(BASE_DATE, { weather: { weatherTempC: 33, weatherHumidityPct: 75, weatherDewPointC: 28, weatherCityId: '25.0,121.6' } }),
        spo2Avg: null,
        spo2Min: null,
        spo2Max: null,
        vo2MaxEstimate: null,
      },
    ],
    profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56, weatherTzOffsetMin: 480 }),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'weather_off_strips_heat',
    workouts: [
      {
        ...runWorkout(BASE_DATE, { weather: { weatherTempC: 33, weatherHumidityPct: 75, weatherDewPointC: 28, weatherCityId: '25.0,121.6' } }),
        spo2Avg: null,
        spo2Min: null,
        spo2Max: null,
        vo2MaxEstimate: null,
      },
    ],
    profile: profile(),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'hilly_excluded',
    workouts: [
      {
        ...runWorkout(BASE_DATE, { elevationGainM: 400, elevationLossM: 380, distanceM: 8000 }),
        spo2Avg: null,
        spo2Min: null,
        spo2Max: null,
        vo2MaxEstimate: null,
      },
    ],
    profile: profile(),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'age_clamped',
    workouts: [{ ...runWorkout(BASE_DATE), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null }],
    profile: profile({ age: 5 }),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'age_nan',
    workouts: [{ ...runWorkout(BASE_DATE), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null }],
    profile: profile({ age: Number.NaN }),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
  {
    name: 'custom_max_hr',
    workouts: [{ ...runWorkout(BASE_DATE), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null }],
    profile: profile({ customMaxHr: 185 }),
    resolveRhrForDate: () => 55,
    resolveMaxHrForDate: undefined,
  },
];

// ---- extractEpisodeTzOffsetMin ----
const tzEpisodeCases = [
  { name: 'empty', episode: [] },
  { name: 'single', episode: [fullNight(BASE_DATE)] },
  { name: 'all_null', episode: [sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16 })] },
  {
    name: 'last_valid_wins',
    episode: [
      sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16, tzOffsetMin: 480 }),
      sleepRow({ startTime: 2000, endTime: 3000, date: BASE_DATE, durationMin: 16, tzOffsetMin: -300 }),
      sleepRow({ startTime: 3000, endTime: 4000, date: BASE_DATE, durationMin: 16, tzOffsetMin: null }),
    ],
  },
  {
    name: 'unsorted',
    episode: [
      sleepRow({ startTime: 3000, endTime: 4000, date: BASE_DATE, durationMin: 16, tzOffsetMin: 60 }),
      sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16, tzOffsetMin: 480 }),
    ],
  },
  {
    name: 'invalid_offset',
    episode: [sleepRow({ startTime: 1000, endTime: 2000, date: BASE_DATE, durationMin: 16, tzOffsetMin: 900 })],
  },
];

// ---- collectDailyTzOffsets ----
const collectTzCases = [
  {
    name: 'empty',
    dates: [],
    sleepByDate: [],
    primaryEpisodeByDate: [],
    workouts: [],
  },
  {
    name: 'from_primary_episode',
    dates: [BASE_DATE],
    sleepByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]],
    primaryEpisodeByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]],
    workouts: [],
  },
  {
    name: 'from_sessions_fallback',
    dates: [BASE_DATE],
    sleepByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]],
    primaryEpisodeByDate: [],
    workouts: [],
  },
  {
    name: 'from_workouts_fallback',
    dates: [BASE_DATE],
    sleepByDate: [],
    primaryEpisodeByDate: [],
    workouts: [runWorkout(BASE_DATE)],
  },
  {
    name: 'workout_latest_wins',
    dates: [BASE_DATE],
    sleepByDate: [],
    primaryEpisodeByDate: [],
    workouts: [
      workoutRow({ startTime: 1000, endTime: 2000, durationSec: 1000, date: BASE_DATE, tzOffsetMin: 480 }),
      workoutRow({ startTime: 5000, endTime: 6000, durationSec: 1000, date: BASE_DATE, tzOffsetMin: -300 }),
      workoutRow({ startTime: 3000, endTime: 4000, durationSec: 1000, date: BASE_DATE, tzOffsetMin: 60 }),
    ],
  },
  {
    name: 'workout_invalid_tz_skipped',
    dates: [BASE_DATE],
    sleepByDate: [],
    primaryEpisodeByDate: [],
    workouts: [workoutRow({ startTime: 1000, endTime: 2000, durationSec: 1000, date: BASE_DATE, tzOffsetMin: null })],
  },
  {
    name: 'missing_date_omitted',
    dates: [dateAt(-1), BASE_DATE],
    sleepByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]],
    primaryEpisodeByDate: [],
    workouts: [],
  },
  {
    name: 'primary_overrides_sessions',
    dates: [BASE_DATE],
    sleepByDate: [[BASE_DATE, [fullNight(BASE_DATE, { tzOffsetMin: 480 })]]],
    primaryEpisodeByDate: [[BASE_DATE, [fullNight(BASE_DATE, { tzOffsetMin: -300 })]]],
    workouts: [runWorkout(BASE_DATE)],
  },
];

// ================= queryPlanner =================

const planDailyCases = [
  { name: 'today', targetDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'empty_target', targetDate: '', timeZone: TZ, nowSec: NOW_SEC },
  { name: 'past_date', targetDate: dateAt(-10), timeZone: TZ, nowSec: NOW_SEC },
  { name: 'future_date', targetDate: dateAt(5), timeZone: TZ, nowSec: NOW_SEC },
  { name: 'utc_timezone', targetDate: BASE_DATE, timeZone: 'UTC', nowSec: NOW_SEC },
  { name: 'new_york', targetDate: BASE_DATE, timeZone: 'America/New_York', nowSec: NOW_SEC },
  { name: 'midnight_boundary', targetDate: BASE_DATE, timeZone: TZ, nowSec: dayStartSec(BASE_DATE) },
  { name: 'before_midnight', targetDate: BASE_DATE, timeZone: TZ, nowSec: dayStartSec(BASE_DATE) - 1 },
  { name: 'leap_day', targetDate: '2024-03-01', timeZone: TZ, nowSec: NOW_SEC },
  { name: 'year_boundary', targetDate: '2026-01-02', timeZone: TZ, nowSec: NOW_SEC },
];

const planTrendsCases = [
  { name: 'seven_days', days: 7, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'thirty_days', days: 30, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'ninety_days', days: 90, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'below_min', days: 3, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'above_max', days: 365, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'nan_days', days: Number.NaN, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'fractional_days', days: 14.6, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'negative_days', days: -5, endDate: BASE_DATE, timeZone: TZ, nowSec: NOW_SEC },
  { name: 'utc', days: 30, endDate: BASE_DATE, timeZone: 'UTC', nowSec: NOW_SEC },
  { name: 'year_boundary', days: 30, endDate: '2026-01-05', timeZone: TZ, nowSec: NOW_SEC },
];

const mergeHrCases = [
  {
    name: 'no_extras',
    hrByDate: [[dateAt(-1), hrSamples(71, 5, 1000, 60, 60, 70)]],
    extraMaps: [],
  },
  {
    name: 'fills_missing',
    hrByDate: [[dateAt(-1), hrSamples(72, 5, 1000, 60, 60, 70)]],
    extraMaps: [
      [
        [dateAt(-3), hrSamples(73, 5, 1000, 60, 60, 70)],
        [dateAt(-2), hrSamples(74, 5, 1000, 60, 60, 70)],
      ],
    ],
  },
  {
    name: 'keeps_existing',
    hrByDate: [[dateAt(-1), hrSamples(75, 5, 1000, 60, 60, 70)]],
    extraMaps: [[[dateAt(-1), hrSamples(76, 9, 5000, 60, 90, 120)]]],
  },
  {
    name: 'second_extra_wins_first_missing',
    hrByDate: [],
    extraMaps: [
      [[dateAt(-2), hrSamples(77, 3, 1000, 60, 60, 70)]],
      [
        [dateAt(-2), hrSamples(78, 4, 2000, 60, 80, 90)],
        [dateAt(-1), hrSamples(79, 5, 3000, 60, 60, 70)],
      ],
    ],
  },
];

const batchSpo2 = spo2Samples(81, 600, dayStartSec(dateAt(-3)), 120, 93, 99);

const assembleDailyCases = [
  {
    name: 'no_window',
    batchedSpo2: batchSpo2,
    overnightWindow: null,
    baselineDates: [dateAt(-2), dateAt(-1)],
    primaryEpisodeByDate: [],
    rawTodayWorkouts: [],
  },
  {
    name: 'with_window',
    batchedSpo2: batchSpo2,
    overnightWindow: { startTime: dayStartSec(BASE_DATE) - 3600, endTime: dayStartSec(BASE_DATE) + 7 * 3600 },
    baselineDates: [dateAt(-2), dateAt(-1)],
    primaryEpisodeByDate: [
      [dateAt(-2), [fullNight(dateAt(-2))]],
      [dateAt(-1), [fullNight(dateAt(-1))]],
    ],
    rawTodayWorkouts: [runWorkout(BASE_DATE)],
  },
  {
    name: 'missing_episode',
    batchedSpo2: batchSpo2,
    overnightWindow: { startTime: dayStartSec(BASE_DATE) - 3600, endTime: dayStartSec(BASE_DATE) + 7 * 3600 },
    baselineDates: [dateAt(-2), dateAt(-1)],
    primaryEpisodeByDate: [[dateAt(-2), [fullNight(dateAt(-2))]]],
    rawTodayWorkouts: [],
  },
  {
    name: 'empty_spo2',
    batchedSpo2: [],
    overnightWindow: { startTime: 0, endTime: 1e9 },
    baselineDates: [dateAt(-1)],
    primaryEpisodeByDate: [[dateAt(-1), [fullNight(dateAt(-1))]]],
    rawTodayWorkouts: [runWorkout(BASE_DATE)],
  },
];

const assembleTrendsCases = [
  {
    name: 'empty',
    batchedSpo2: [],
    evalDates: [],
    primaryEpisodeByDate: [],
    rawRangeWorkouts: [],
  },
  {
    name: 'two_dates',
    batchedSpo2: batchSpo2,
    evalDates: [dateAt(-1), BASE_DATE],
    primaryEpisodeByDate: [
      [dateAt(-1), [fullNight(dateAt(-1))]],
      [BASE_DATE, [fullNight(BASE_DATE)]],
    ],
    rawRangeWorkouts: [runWorkout(dateAt(-1)), walkWorkout(BASE_DATE)],
  },
  {
    name: 'missing_primary',
    batchedSpo2: batchSpo2,
    evalDates: [dateAt(-1), BASE_DATE],
    primaryEpisodeByDate: [[BASE_DATE, [fullNight(BASE_DATE)]]],
    rawRangeWorkouts: [],
  },
];

// ================= 合成数据集（daily / trends 快照） =================

/**
 * 生成一段确定性的合成健康数据。`days` 为含 `endDate` 在内向前推的天数。
 * `missing` 控制各类数据的缺失比例，用来覆盖聚合层的回退分支。
 */
function synthDataset(o) {
  const endDate = o.endDate ?? BASE_DATE;
  const days = o.dataDays ?? 70;
  const seed = o.seed ?? 7;
  const rnd = lcg(seed);
  const missing = {
    sleep: o.missingSleep ?? 0,
    hr: o.missingHr ?? 0,
    rhr: o.missingRhr ?? 0,
    spo2: o.missingSpo2 ?? 0,
    stress: o.missingStress ?? 0,
    workout: o.missingWorkout ?? 0,
  };
  const hrPerDay = o.hrPerDay ?? 12;
  const withWeather = o.withWeather ?? false;

  const sleepRows = [];
  const rhrMap = new Map();
  const hrByDate = new Map();
  const spo2Map = new Map();
  const overnightSpo2ByDate = new Map();
  const stressByDate = new Map();
  const stepsMap = new Map();
  const hourlyStepsByDate = new Map();
  const caloriesMap = new Map();
  const allWorkouts = [];

  for (let i = 0; i < days; i++) {
    const date = shiftDate(endDate, -(days - 1 - i));
    const dayStart = dayStartSec(date);

    if (rnd() >= missing.sleep) {
      const night = fullNight(date, {
        avgHrvMs: Math.round(40 + rnd() * 30),
        minHrvMs: Math.round(30 + rnd() * 10),
        maxHrvMs: Math.round(65 + rnd() * 25),
        avgHr: Math.round(48 + rnd() * 12),
        breathRate: Math.round((12 + rnd() * 5) * 10) / 10,
        breathQuality: Math.round(70 + rnd() * 30),
      });
      sleepRows.push(night);
      if (rnd() < 0.2) {
        sleepRows.push(
          sleepRow({
            startTime: dayStart + 13 * 3600,
            endTime: dayStart + 13 * 3600 + 1800 + Math.round(rnd() * 1800),
            date,
            durationMin: 30 + Math.round(rnd() * 30),
            avgHrvMs: null,
            avgHr: 62,
          }),
        );
      }
    }

    if (rnd() >= missing.rhr) {
      rhrMap.set(date, Math.round(50 + rnd() * 12));
    }

    if (rnd() >= missing.hr) {
      const samples = [];
      for (let h = 0; h < hrPerDay; h++) {
        const bpm = Math.round(48 + rnd() * 100);
        samples.push({ timestamp: dayStart + h * 3600, bpm });
      }
      hrByDate.set(date, samples);
    }

    if (rnd() >= missing.spo2) {
      const vals = [];
      for (let k = 0; k < 12; k++) vals.push(Math.round(94 + rnd() * 5));
      spo2Map.set(date, vals);
      const overnight = [];
      for (let k = 0; k < 10; k++) overnight.push(Math.round(93 + rnd() * 6));
      overnightSpo2ByDate.set(date, overnight);
    }

    if (rnd() >= missing.stress) {
      const samples = [];
      for (let h = 0; h < 24; h++) {
        samples.push({
          timestamp: dayStart + h * 3600,
          value: Math.round(20 + rnd() * 60),
          source: 'device',
        });
      }
      stressByDate.set(date, samples);
    }

    stepsMap.set(date, Math.round(3000 + rnd() * 9000));
    hourlyStepsByDate.set(
      date,
      Array.from({ length: 24 }, (_, h) => ({ ts: dayStart + h * 3600, steps: Math.round(rnd() * 900) })),
    );
    caloriesMap.set(date, Math.round(150 + rnd() * 500));

    // 每周约 3 次运动，跑步与步行交替。
    if ((i % 2 === 0 || i === days - 1) && rnd() >= missing.workout) {
      const isRun = i % 4 === 0;
      const w = isRun
        ? runWorkout(date, {
            distanceM: Math.round(5000 + rnd() * 6000),
            durationSec: Math.round(1800 + rnd() * 1800),
            avgHr: Math.round(135 + rnd() * 30),
            maxHr: Math.round(165 + rnd() * 20),
            calories: Math.round(300 + rnd() * 400),
          })
        : walkWorkout(date, {
            distanceM: Math.round(2000 + rnd() * 3000),
            durationSec: Math.round(1200 + rnd() * 1500),
            avgHr: Math.round(100 + rnd() * 25),
            calories: Math.round(120 + rnd() * 200),
          });
      if (withWeather) {
        w.weatherTempC = Math.round(18 + rnd() * 18);
        w.weatherHumidityPct = Math.round(50 + rnd() * 40);
        w.weatherDewPointC = Math.round(12 + rnd() * 16);
        w.weatherCityId = '25.0,121.6';
      }
      allWorkouts.push(w);
    }
  }

  return {
    endDate,
    sleepRows,
    rhrMap,
    hrByDate,
    spo2Map,
    overnightSpo2ByDate,
    stressByDate,
    stepsMap,
    hourlyStepsByDate,
    caloriesMap,
    allWorkouts,
  };
}

function shiftDate(isoDate, deltaDays) {
  const [y, m, d] = isoDate.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + deltaDays));
  const yy = dt.getUTCFullYear();
  const mm = String(dt.getUTCMonth() + 1).padStart(2, '0');
  const dd = String(dt.getUTCDate()).padStart(2, '0');
  return `${yy}-${mm}-${dd}`;
}

/** 组装 `DailySnapshot`（与 `buildDailyOverview` 的取数顺序一致）。 */
function buildDailySnapshot(o) {
  const ds = synthDataset(o);
  const win = planner.planDailyQueryWindow(ds.endDate, TZ, NOW_SEC);
  const sleepByDate = helpers.groupSleepRowsByDate(ds.sleepRows);
  const primaryEpisodeByDate = helpers.buildPrimaryOvernightMap(sleepByDate);
  const primaryOvernightEp = primaryEpisodeByDate.get(win.effectiveDate);
  const overnightWindow = primaryOvernightEp ? helpers.getEpisodeWindow(primaryOvernightEp) : null;
  const rawTodayWorkouts = ds.allWorkouts.filter((w) => w.date === win.effectiveDate);
  const batchedSpo2 = [];
  for (const [date, vals] of ds.overnightSpo2ByDate.entries()) {
    const base = dayStartSec(date);
    vals.forEach((v, i) => batchedSpo2.push({ timestamp: base - 3600 + i * 600, value: v }));
  }
  batchedSpo2.sort((a, b) => a.timestamp - b.timestamp);
  const assembled = planner.assembleDailySpo2FromBatch(
    batchedSpo2,
    overnightWindow,
    win.baselineDates,
    primaryEpisodeByDate,
    rawTodayWorkouts,
  );
  const baselineSleepRows = ds.sleepRows.filter(
    (s) => s.date >= win.baselineStart && s.date <= win.effectiveDate,
  );
  const snapshot = {
    effectiveDate: win.effectiveDate,
    timeZone: TZ,
    todayInTz: win.todayInTz,
    nowHourInTz: win.nowHourInTz,
    profile: o.profile ?? profile(),
    sleepRows: baselineSleepRows,
    sleepByDate,
    primaryEpisodeByDate,
    rhrMap: ds.rhrMap,
    hrByDate: ds.hrByDate,
    spo2Map: ds.spo2Map,
    overnightSpo2Vals: assembled.overnightSpo2Vals,
    baselineOvernightSpo2ByDate: assembled.baselineOvernightSpo2ByDate,
    todayStressSamples: ds.stressByDate.get(win.effectiveDate) ?? [],
    stepsMap: ds.stepsMap,
    todayHourlySteps: ds.hourlyStepsByDate.get(win.effectiveDate) ?? [],
    caloriesMap: ds.caloriesMap,
    allRecentWorkouts: ds.allWorkouts,
    todayWorkouts: assembled.todayWorkouts,
  };
  return snapshot;
}

/** 组装 `TrendsSnapshot`（与 `buildTrends` 的取数顺序一致）。 */
function buildTrendsSnapshot(o) {
  const ds = synthDataset(o);
  const win = planner.planTrendsQueryWindow(o.days ?? 7, ds.endDate, TZ, NOW_SEC);
  const sleepByDate = helpers.groupSleepRowsByDate(ds.sleepRows);
  const primaryEpisodeByDate = helpers.buildPrimaryOvernightMap(sleepByDate);
  const rawRangeWorkouts = ds.allWorkouts.filter((w) => w.date >= win.dates[0] && w.date <= ds.endDate);
  const batchedSpo2 = [];
  for (const [date, vals] of ds.overnightSpo2ByDate.entries()) {
    const base = dayStartSec(date);
    vals.forEach((v, i) => batchedSpo2.push({ timestamp: base - 3600 + i * 600, value: v }));
  }
  batchedSpo2.sort((a, b) => a.timestamp - b.timestamp);
  const assembled = planner.assembleTrendsSpo2FromBatch(
    batchedSpo2,
    win.evalDates,
    primaryEpisodeByDate,
    rawRangeWorkouts,
  );
  return {
    clampedDays: win.clampedDays,
    endDate: ds.endDate,
    todayInTz: win.todayInTz,
    nowHourInTz: win.nowHourInTz,
    evalDates: win.evalDates,
    profile: o.profile ?? profile(),
    sleepByDate,
    primaryEpisodeByDate,
    rhrMap: ds.rhrMap,
    hrByDate: ds.hrByDate,
    spo2Map: ds.spo2Map,
    overnightSpo2ByDate: assembled.overnightSpo2ByDate,
    stressByDate: ds.stressByDate,
    stepsMap: ds.stepsMap,
    hourlyStepsByDate: ds.hourlyStepsByDate,
    caloriesMap: ds.caloriesMap,
    allWorkouts: ds.allWorkouts,
    rangeWorkouts: assembled.rangeWorkouts,
  };
}

const dailySnapshotCases = [
  { name: 'typical', snapshot: buildDailySnapshot({ dataDays: 70, seed: 7 }) },
  {
    name: 'sparse_data',
    snapshot: buildDailySnapshot({
      dataDays: 70,
      seed: 11,
      missingSleep: 0.5,
      missingHr: 0.5,
      missingRhr: 0.6,
      missingSpo2: 0.4,
      missingStress: 0.5,
      missingWorkout: 0.5,
    }),
  },
  {
    name: 'no_data',
    snapshot: buildDailySnapshot({
      dataDays: 70,
      seed: 13,
      missingSleep: 1,
      missingHr: 1,
      missingRhr: 1,
      missingSpo2: 1,
      missingStress: 1,
      missingWorkout: 1,
    }),
  },
  {
    name: 'weather_on',
    snapshot: buildDailySnapshot({
      dataDays: 70,
      seed: 17,
      withWeather: true,
      profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56, weatherTzOffsetMin: 480 }),
    }),
  },
  {
    name: 'device_stress',
    snapshot: buildDailySnapshot({ dataDays: 70, seed: 19, profile: profile({ stressSource: 'device' }) }),
  },
  {
    name: 'no_weight_no_height',
    snapshot: buildDailySnapshot({ dataDays: 70, seed: 23, profile: profile({ weightKg: null, heightCm: null }) }),
  },
  {
    name: 'custom_max_hr',
    snapshot: buildDailySnapshot({ dataDays: 70, seed: 29, profile: profile({ customMaxHr: 186, age: 42 }) }),
  },
];

const trendsSnapshotCases = [
  { name: 'seven_days', snapshot: buildTrendsSnapshot({ dataDays: 100, seed: 41, days: 7 }) },
  { name: 'thirty_days', snapshot: buildTrendsSnapshot({ dataDays: 100, seed: 43, days: 30 }) },
  { name: 'ninety_days', snapshot: buildTrendsSnapshot({ dataDays: 100, seed: 47, days: 90 }) },
  {
    name: 'sparse_data',
    snapshot: buildTrendsSnapshot({
      dataDays: 100,
      seed: 53,
      days: 7,
      missingSleep: 0.5,
      missingHr: 0.5,
      missingRhr: 0.6,
      missingSpo2: 0.4,
      missingStress: 0.5,
      missingWorkout: 0.5,
    }),
  },
  {
    name: 'no_data',
    snapshot: buildTrendsSnapshot({
      dataDays: 100,
      seed: 59,
      days: 30,
      missingSleep: 1,
      missingHr: 1,
      missingRhr: 1,
      missingSpo2: 1,
      missingStress: 1,
      missingWorkout: 1,
    }),
  },
  {
    name: 'weather_on',
    snapshot: buildTrendsSnapshot({
      dataDays: 100,
      seed: 61,
      days: 30,
      withWeather: true,
      profile: profile({ weatherHeatAdjust: true, weatherLat: 25.03, weatherLon: 121.56, weatherTzOffsetMin: 480 }),
    }),
  },
  {
    name: 'device_stress',
    snapshot: buildTrendsSnapshot({ dataDays: 100, seed: 67, days: 14, profile: profile({ stressSource: 'device' }) }),
  },
];

// ================= 序列化 + 写文件 =================

/** 把快照里的 Map 字段转成保序的键值对数组。 */
function serializeSnapshot(snapshot) {
  const out = {};
  for (const [key, value] of Object.entries(snapshot)) {
    out[key] = value instanceof Map ? mapToPairs(value) : value;
  }
  return out;
}

const vectors = {
  location: {
    roundCoarseCoord: roundCoarseCases.map((v) => ({ value: v, expected: safe(() => location.roundCoarseCoord(v)) })),
    isValidCoarseLocation: validLocCases.map((c, i) => ({
      name: `case_${i}`,
      lat: c.lat ?? null,
      lon: c.lon ?? null,
      expected: safe(() => location.isValidCoarseLocation(c.lat, c.lon)),
    })),
    buildWeatherLocationKey: locKeyCases.map((c, i) => ({
      name: `case_${i}`,
      lat: c.lat,
      lon: c.lon,
      expected: safe(() => location.buildWeatherLocationKey(c.lat, c.lon)),
    })),
    isWorkoutTimezoneCompatible: tzCompatCases.map((c, i) => ({
      name: `case_${i}`,
      workoutTzOffsetMin: c.w ?? null,
      locationTzOffsetMin: c.l ?? null,
      expected: safe(() => location.isWorkoutTimezoneCompatible(c.w, c.l)),
    })),
  },
  dashboardHelpers: {
    isPartialDayForHr: partialDayCases.map((c) => ({
      name: c.name,
      date: c.date,
      todayInTz: c.today,
      hrSamples: c.hr,
      nowHourInTz: c.hour,
      expected: safe(() => helpers.isPartialDayForHr(c.date, c.today, c.hr, c.hour)),
    })),
    getPrimaryOvernightEpisode: primaryEpisodeCases.map((c) => ({
      name: c.name,
      sessions: c.sessions,
      expected: safe(() => helpers.getPrimaryOvernightEpisode(c.sessions)),
    })),
    buildPrimaryOvernightMap: primaryMapCases.map((c) => ({
      name: c.name,
      sleepByDate: c.sleepByDate,
      expected: safe(() => mapToPairs(helpers.buildPrimaryOvernightMap(pairsToMap(c.sleepByDate)))),
    })),
    getEpisodeWindow: episodeWindowCases.map((c) => ({
      name: c.name,
      episode: c.episode,
      expected: safe(() => helpers.getEpisodeWindow(c.episode)),
    })),
    mergeEpisodeStages: mergeStageCases.map((c) => ({
      name: c.name,
      episode: c.episode,
      expected: safe(() => helpers.mergeEpisodeStages(c.episode)),
    })),
    extractHrvFromPrimaryEpisode: hrvExtractCases.map((c) => ({
      name: c.name,
      primaryEp: c.primaryEp,
      expected: safe(() => helpers.extractHrvFromPrimaryEpisode(c.primaryEp)),
    })),
    getOvernightEpisodeAvgHr: primaryEpisodeCases.map((c) => ({
      name: c.name,
      sessions: c.sessions,
      expected: safe(() => helpers.getOvernightEpisodeAvgHr(c.sessions)),
    })),
    groupSleepRowsByDate: groupRowsCases.map((c) => ({
      name: c.name,
      sleepRows: c.sleepRows,
      expected: safe(() => mapToPairs(helpers.groupSleepRowsByDate(c.sleepRows))),
    })),
    extractSleepIntervalsForDate: sleepIntervalCases.map((c) => ({
      name: c.name,
      date: c.date,
      sleepByDate: c.sleepByDate,
      expected: safe(() => helpers.extractSleepIntervalsForDate(c.date, pairsToMap(c.sleepByDate))),
    })),
    extractSleepEnvelopeIntervalsForDate: sleepIntervalCases.map((c) => ({
      name: c.name,
      date: c.date,
      sleepByDate: c.sleepByDate,
      expected: safe(() => helpers.extractSleepEnvelopeIntervalsForDate(c.date, pairsToMap(c.sleepByDate))),
    })),
    sliceSpO2ByTimestampRange: spo2SliceCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      startTs: c.start,
      endTs: c.end,
      expected: safe(() => helpers.sliceSpO2ByTimestampRange(c.samples, c.start, c.end)),
    })),
    meanValidRhr: meanRhrCases.map((c) => ({ name: c.name, vals: c.vals, expected: safe(() => helpers.meanValidRhr(c.vals)) })),
    findMissingRhrDateSpans: missingRhrCases.map((c) => ({
      name: c.name,
      baselineDates: c.baselineDates,
      hrFetchStart: c.hrFetchStart,
      rhrMap: c.rhrMap,
      sleepByDate: c.sleepByDate,
      expected: safe(() =>
        helpers.findMissingRhrDateSpans(
          c.baselineDates,
          c.hrFetchStart,
          pairsToMap(c.rhrMap),
          pairsToMap(c.sleepByDate),
        ),
      ),
    })),
    averageSpo2: avgSpo2Cases.map((c) => ({ name: c.name, vals: c.vals, expected: safe(() => helpers.averageSpo2(c.vals)) })),
    medianRecoverySpo2: medianSpo2Cases.map((c) => ({
      name: c.name,
      vals: c.vals,
      expected: safe(() => helpers.medianRecoverySpo2(c.vals)),
    })),
    resolveRestingHr: resolveRhrCases.map((c) => ({
      name: c.name,
      date: c.date,
      rhrMap: c.rhrMap,
      sessions: c.sessions,
      hrSamples: c.hr,
      expected: safe(() => helpers.resolveRestingHr(c.date, pairsToMap(c.rhrMap), c.sessions, c.hr)),
    })),
    downsampleHr: downsampleCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      maxPoints: c.maxPoints ?? null,
      expected: safe(() =>
        c.maxPoints === undefined ? helpers.downsampleHr(c.samples) : helpers.downsampleHr(c.samples, c.maxPoints),
      ),
    })),
    resolveActiveCalories: activeCalCases.map((c) => ({
      name: c.name,
      hr: c.hr,
      profile: c.profile,
      restingHr: c.restingHr,
      deviceKcal: c.deviceKcal,
      calibratedVo2Max: c.calibratedVo2Max ?? null,
      sleepIntervals: c.sleepIntervals ?? null,
      dailySteps: c.dailySteps ?? null,
      dayWorkouts: c.dayWorkouts ?? null,
      expected: safe(() =>
        helpers.resolveActiveCalories(
          c.hr,
          c.profile,
          c.restingHr,
          c.deviceKcal,
          c.calibratedVo2Max,
          c.sleepIntervals,
          c.dailySteps,
          c.dayWorkouts,
        ),
      ),
    })),
    summarizeWorkoutSpO2: summarizeSpo2Cases.map((c) => ({
      name: c.name,
      workout: c.w,
      windowVals: c.windowVals,
      expected: safe(() => helpers.summarizeWorkoutSpO2(c.w, c.windowVals)),
    })),
    resolveActiveWeatherLocationKey: weatherProfileCases.map((c) => ({
      name: c.name,
      profile: c.profile,
      expected: safe(() => helpers.resolveActiveWeatherLocationKey(c.profile)),
    })),
    scopeWorkoutsWeatherToProfile: scopedWorkoutCases.map((c) => ({
      name: c.name,
      profile: c.profile,
      workouts: c.workouts,
      expected: safe(() => helpers.scopeWorkoutsWeatherToProfile(c.workouts, c.profile)),
    })),
    attachWorkoutVo2Estimates: attachVo2Cases.map((c) => {
      const rhrByDate = {};
      const maxHrByDate = {};
      for (const w of c.workouts) {
        rhrByDate[w.date] = c.resolveRhrForDate(w.date);
        if (c.resolveMaxHrForDate) maxHrByDate[w.date] = c.resolveMaxHrForDate(w.date);
      }
      return {
        name: c.name,
        workouts: c.workouts,
        profile: c.profile,
        rhrByDate,
        maxHrByDate,
        expected: safe(() =>
          helpers.attachWorkoutVo2Estimates(c.workouts, c.profile, c.resolveRhrForDate, c.resolveMaxHrForDate),
        ),
      };
    }),
    extractEpisodeTzOffsetMin: tzEpisodeCases.map((c) => ({
      name: c.name,
      episode: c.episode,
      expected: safe(() => helpers.extractEpisodeTzOffsetMin(c.episode)),
    })),
    collectDailyTzOffsets: collectTzCases.map((c) => ({
      name: c.name,
      dates: c.dates,
      sleepByDate: c.sleepByDate,
      primaryEpisodeByDate: c.primaryEpisodeByDate,
      workouts: c.workouts,
      expected: safe(() =>
        helpers.collectDailyTzOffsets(
          c.dates,
          pairsToMap(c.sleepByDate),
          pairsToMap(c.primaryEpisodeByDate),
          c.workouts,
        ),
      ),
    })),
  },
  queryPlanner: {
    planDailyQueryWindow: planDailyCases.map((c) => ({
      name: c.name,
      targetDate: c.targetDate,
      timeZone: c.timeZone,
      nowSec: c.nowSec,
      expected: safe(() => planner.planDailyQueryWindow(c.targetDate, c.timeZone, c.nowSec)),
    })),
    planTrendsQueryWindow: planTrendsCases.map((c) => ({
      name: c.name,
      days: c.days,
      endDate: c.endDate,
      timeZone: c.timeZone,
      nowSec: c.nowSec,
      expected: safe(() => planner.planTrendsQueryWindow(c.days, c.endDate, c.timeZone, c.nowSec)),
    })),
    mergeMissingHrMaps: mergeHrCases.map((c) => ({
      name: c.name,
      hrByDate: c.hrByDate,
      extraMaps: c.extraMaps,
      expected: safe(() => {
        const target = pairsToMap(c.hrByDate);
        planner.mergeMissingHrMaps(target, c.extraMaps.map(pairsToMap));
        return mapToPairs(target);
      }),
    })),
    assembleDailySpo2FromBatch: assembleDailyCases.map((c) => ({
      name: c.name,
      batchedSpo2: c.batchedSpo2,
      overnightWindow: c.overnightWindow,
      baselineDates: c.baselineDates,
      primaryEpisodeByDate: c.primaryEpisodeByDate,
      rawTodayWorkouts: c.rawTodayWorkouts,
      expected: safe(() => {
        const r = planner.assembleDailySpo2FromBatch(
          c.batchedSpo2,
          c.overnightWindow,
          c.baselineDates,
          pairsToMap(c.primaryEpisodeByDate),
          c.rawTodayWorkouts,
        );
        return {
          overnightSpo2Vals: r.overnightSpo2Vals,
          baselineOvernightSpo2ByDate: mapToPairs(r.baselineOvernightSpo2ByDate),
          todayWorkouts: r.todayWorkouts,
        };
      }),
    })),
    assembleTrendsSpo2FromBatch: assembleTrendsCases.map((c) => ({
      name: c.name,
      batchedSpo2: c.batchedSpo2,
      evalDates: c.evalDates,
      primaryEpisodeByDate: c.primaryEpisodeByDate,
      rawRangeWorkouts: c.rawRangeWorkouts,
      expected: safe(() => {
        const r = planner.assembleTrendsSpo2FromBatch(
          c.batchedSpo2,
          c.evalDates,
          pairsToMap(c.primaryEpisodeByDate),
          c.rawRangeWorkouts,
        );
        return {
          overnightSpo2ByDate: mapToPairs(r.overnightSpo2ByDate),
          rangeWorkouts: r.rangeWorkouts,
        };
      }),
    })),
  },
  dailyOverview: {
    computeDailyOverview: dailySnapshotCases.map((c) => ({
      name: c.name,
      snapshot: serializeSnapshot(c.snapshot),
      expected: safe(() => dailyOverview.computeDailyOverview(c.snapshot)),
    })),
  },
  trends: {
    computeTrends: trendsSnapshotCases.map((c) => ({
      name: c.name,
      snapshot: serializeSnapshot(c.snapshot),
      expected: safe(() => trends.computeTrends(c.snapshot)),
    })),
  },
};

const out = resolve(here, '../Tests/Golden/dashboard_vectors.json');
writeFileSync(out, JSON.stringify(vectors, encodeNonFinite) + '\n', 'utf8');
rmSync(tmp, { recursive: true, force: true });
console.log('wrote', out);
for (const [group, fns] of Object.entries(vectors)) {
  console.log(
    group + ':',
    Object.entries(fns)
      .map(([fn, cases]) => `${fn}=${cases.length}`)
      .join(' '),
  );
}
