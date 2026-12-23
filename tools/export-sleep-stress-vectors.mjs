/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 统计内核导出一致性测试向量（M3-2）。
 * 用法：node --experimental-strip-types tools/export-sleep-stress-vectors.mjs [原项目 core/src 路径]
 *
 * 覆盖模块：analytics/{sleep,stress}.ts（含依赖的 recovery/strain/energy/time/domain.dedupe）
 * 做法与 export-analytics-vectors.mjs 相同：把依赖的少量 TS 源文件复制到临时目录，
 * 把 `from '...js'` 改写为 `.ts`、纯类型 import 改 `import type`，用 Node 类型剥离直接运行原版实现。
 * 所有输入均为虚构样本，不含真实账号、凭证或设备标识。
 */
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const coreSrc = process.argv[2] ?? resolve(here, '../../miband-pulse/packages/core/src');

const tmp = mkdtempSync(join(tmpdir(), 'mihealth-ts2-'));
const FILES = [
  'analytics/sleep.ts',
  'analytics/stress.ts',
  'analytics/recovery.ts',
  'analytics/strain.ts',
  'analytics/energy.ts',
  'domain/dedupe.ts',
  'domain/types.ts',
  'time/index.ts',
];
for (const rel of FILES) {
  const src = readFileSync(resolve(coreSrc, rel), 'utf8');
  let rewritten = src.replace(/(from\s+['"][^'"]+)\.js(['"])/g, '$1.ts$2');
  // 值导入但实际是类型的情况（Node 类型剥离不会擦除普通 import）
  rewritten = rewritten.replace(
    /import\s+\{([^}]*)\}\s+from\s+(['"][^'"]*\/types\.ts['"])/g,
    'import type {$1} from $2',
  );
  rewritten = rewritten.replace(
    /import\s+\{\s*SleepInterval\s*\}\s+from\s+(['"][^'"]*energy\.ts['"])/g,
    'import type { SleepInterval } from $1',
  );
  const dest = resolve(tmp, rel);
  mkdirSync(dirname(dest), { recursive: true });
  writeFileSync(dest, rewritten, 'utf8');
}

const sleep = await import(pathToFileURL(resolve(tmp, 'analytics/sleep.ts')).href);
const stress = await import(pathToFileURL(resolve(tmp, 'analytics/stress.ts')).href);

// ---------- 确定性伪随机样本（线性同余），仅用于生成输入 ----------
function lcg(seed) {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

function hrSamples(seed, count, startTs, stepSec, minBpm, maxBpm) {
  const rnd = lcg(seed);
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push({
      timestamp: startTs + i * stepSec,
      bpm: Math.round(minBpm + rnd() * (maxBpm - minBpm)),
    });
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

function hourlySteps(dayStartTs, stepsPerHour) {
  return stepsPerHour.map((steps, h) => ({ ts: dayStartTs + h * 3600, steps }));
}

// ================= sleep =================
const NIGHT = 1797985800; // 虚构基准 epoch 秒

function sleepRow(o) {
  return {
    startTime: o.startTime,
    endTime: o.endTime,
    date: o.date ?? '2026-12-23',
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

const stage = (start, end, st) => ({ startTime: start, endTime: end, stage: st });

// 完整一夜：含 2 段清醒与 1 个 120 秒分期缺口
const fullNightStages = [
  stage(NIGHT, NIGHT + 3600, 2),
  stage(NIGHT + 3600, NIGHT + 7200, 3),
  stage(NIGHT + 7200, NIGHT + 7800, 5),
  stage(NIGHT + 7800, NIGHT + 12600, 4),
  stage(NIGHT + 12600, NIGHT + 13000, 5),
  stage(NIGHT + 13000, NIGHT + 20400, 2),
  // 120 秒缺口 → 合并时补 stage 5
  stage(NIGHT + 20520, NIGHT + 28800, 4),
];

const fullNight = sleepRow({
  startTime: NIGHT,
  endTime: NIGHT + 28800,
  durationMin: 470,
  deepMin: 95,
  lightMin: 250,
  remMin: 110,
  awakeMin: 28,
  efficiency: 92,
  stages: fullNightStages,
  avgHrvMs: 52,
  minHrvMs: 38,
  maxHrvMs: 71,
  hrvAnalysisTimeSec: 1798014600,
  avgHr: 54,
  inBedStartTs: NIGHT - 900,
  inBedEndTs: NIGHT + 29100,
  breathRate: 15.4,
  breathQuality: 86,
  tzOffsetMin: 480,
});

const noStagesNight = sleepRow({
  startTime: NIGHT,
  endTime: NIGHT + 27000,
  durationMin: 450,
  efficiency: 90,
  tzOffsetMin: 480,
});

const shortNight = sleepRow({
  startTime: NIGHT,
  endTime: NIGHT + 14400,
  durationMin: 235,
  deepMin: 40,
  lightMin: 150,
  remMin: 40,
  awakeMin: 20,
  efficiency: 84,
  stages: [stage(NIGHT, NIGHT + 7200, 2), stage(NIGHT + 7200, NIGHT + 14400, 4)],
  inBedStartTs: NIGHT - 3600,
  tzOffsetMin: 480,
});

const napRow = sleepRow({
  startTime: NIGHT + 43200,
  endTime: NIGHT + 45900,
  durationMin: 45,
  deepMin: 10,
  lightMin: 30,
  remMin: 5,
  awakeMin: 0,
  efficiency: 96,
  stages: [stage(NIGHT + 43200, NIGHT + 45900, 2)],
  tzOffsetMin: 480,
});

const splitA = sleepRow({
  startTime: NIGHT,
  endTime: NIGHT + 9600,
  durationMin: 160,
  deepMin: 40,
  lightMin: 90,
  remMin: 30,
  awakeMin: 10,
  efficiency: 88,
  stages: [stage(NIGHT, NIGHT + 4800, 3), stage(NIGHT + 4800, NIGHT + 9600, 2)],
  tzOffsetMin: 480,
});

const splitB = sleepRow({
  startTime: NIGHT + 11400,
  endTime: NIGHT + 27600,
  durationMin: 270,
  deepMin: 60,
  lightMin: 150,
  remMin: 60,
  awakeMin: 12,
  efficiency: 91,
  stages: [stage(NIGHT + 11400, NIGHT + 19000, 2), stage(NIGHT + 19000, NIGHT + 27600, 4)],
  avgHrvMs: 47,
  breathRate: 16.2,
  tzOffsetMin: 480,
});

// 与 fullNight 重叠、缺少分期但带 HRV/呼吸的镜像记录（跨次同步产生）
const mirrorNight = sleepRow({
  startTime: NIGHT + 120,
  endTime: NIGHT + 28680,
  durationMin: 465,
  avgHrvMs: 49,
  avgHr: 56,
  breathRate: 17.8,
  breathQuality: 72,
  tzOffsetMin: 480,
});

// 跨越多段的汇总记录（应被 spanning 抑制）
const spanningRow = sleepRow({
  startTime: NIGHT,
  endTime: NIGHT + 28800,
  durationMin: 480,
  deepMin: 0,
  lightMin: 0,
  remMin: 0,
  awakeMin: 0,
  efficiency: 0,
  stages: [],
  tzOffsetMin: 480,
});

const dedupeCases = [
  { name: 'empty', rows: [] },
  { name: 'single', rows: [fullNight] },
  { name: 'overlapping_mirror', rows: [fullNight, mirrorNight] },
  { name: 'spanning_summary', rows: [spanningRow, splitA, splitB] },
  {
    name: 'three_way_cluster',
    rows: [
      fullNight,
      mirrorNight,
      sleepRow({
        startTime: NIGHT + 300,
        endTime: NIGHT + 28000,
        durationMin: 460,
        deepMin: 80,
        lightMin: 240,
        remMin: 100,
        awakeMin: 25,
        efficiency: 90,
        stages: [stage(NIGHT + 300, NIGHT + 28000, 2)],
        tzOffsetMin: 480,
      }),
    ],
  },
  { name: 'disjoint_untouched', rows: [splitA, napRow] },
];

const groupCases = [
  { name: 'empty', rows: [] },
  { name: 'single', rows: [fullNight] },
  { name: 'split_night_merged', rows: [splitA, splitB] },
  { name: 'nap_then_overnight_not_merged', rows: [napRow, fullNight] },
  {
    name: 'transitive_chain_guard',
    rows: [
      sleepRow({ startTime: NIGHT, endTime: NIGHT + 3600, durationMin: 60, efficiency: 95 }),
      sleepRow({ startTime: NIGHT + 5400, endTime: NIGHT + 9000, durationMin: 60, efficiency: 95 }),
      sleepRow({ startTime: NIGHT + 10800, endTime: NIGHT + 14400, durationMin: 60, efficiency: 95 }),
      sleepRow({ startTime: NIGHT + 16200, endTime: NIGHT + 19800, durationMin: 60, efficiency: 95 }),
    ],
  },
  { name: 'overlapping_rows_deduped_first', rows: [fullNight, mirrorNight, splitB] },
];

const sleepNeedCases = [
  { baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { baseNeedMin: 450, priorSleepDeficitMin: 120, priorStrainPct: 0 },
  { baseNeedMin: 450, priorSleepDeficitMin: 400, priorStrainPct: 0 },
  { baseNeedMin: 450, priorSleepDeficitMin: -60, priorStrainPct: 0 },
  { baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 40 },
  { baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 70 },
  { baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 100 },
  { baseNeedMin: 420, priorSleepDeficitMin: 45.5, priorStrainPct: 55.5 },
  { baseNeedMin: 480, priorSleepDeficitMin: 30, priorStrainPct: 41 },
];

const clipCases = [
  { name: 'empty', rows: [] },
  { name: 'single', rows: [fullNight] },
  { name: 'overlapping', rows: [fullNight, mirrorNight] },
  { name: 'disjoint', rows: [splitA, splitB] },
  { name: 'nested', rows: [spanningRow, splitA, splitB] },
];

const breathCases = [
  { name: 'both_null', breathRate: null, breathQuality: null, baseline: [] },
  { name: 'low', breathRate: 9.4, breathQuality: 90, baseline: [] },
  { name: 'normal_no_baseline', breathRate: 15, breathQuality: 88, baseline: [] },
  { name: 'elevated_absolute', breathRate: 21.5, breathQuality: 85, baseline: [] },
  { name: 'watch_absolute', breathRate: 20.4, breathQuality: 90, baseline: [] },
  { name: 'watch_quality', breathRate: 14, breathQuality: 65, baseline: [] },
  { name: 'baseline_too_few', breathRate: 18, breathQuality: 90, baseline: [15, 15.5, 16] },
  {
    name: 'z_elevated',
    breathRate: 19,
    breathQuality: 90,
    baseline: [14.8, 15, 15.2, 14.9, 15.1, 15.3, 14.7, 15, 15.2],
  },
  {
    name: 'z_watch',
    breathRate: 17.5,
    breathQuality: 90,
    baseline: [14.8, 15, 15.2, 14.9, 15.1, 15.3, 14.7, 15, 15.2],
  },
  {
    name: 'z_normal',
    breathRate: 15.4,
    breathQuality: 90,
    baseline: [14.8, 15, 15.2, 14.9, 15.1, 15.3, 14.7, 15, 15.2],
  },
  {
    name: 'out_of_range_baseline_filtered',
    breathRate: 16,
    breathQuality: null,
    baseline: [3, 60, 15, 15.4, 14.8, 15.2, 15.1, 14.9, 15.3, 15],
  },
];

function regularityNight(date, bedOffsetSec, durationSec, tzOffsetMin) {
  const startTime = NIGHT + bedOffsetSec;
  return {
    date,
    startTime,
    endTime: startTime + durationSec,
    tzOffsetMin: tzOffsetMin ?? null,
  };
}

const consistentNights = Array.from({ length: 14 }, (_, i) =>
  regularityNight(`2026-12-${String(10 + i).padStart(2, '0')}`, i * 86400 + (i % 3) * 600, 28800, 480),
);

const irregularNights = Array.from({ length: 10 }, (_, i) =>
  regularityNight(`2026-12-${String(14 + i).padStart(2, '0')}`, i * 86400 + ((i * 7919) % 14400) - 3600, 25200 + ((i * 131) % 9000), 480),
);

const jetlagNights = [
  regularityNight('2026-12-14', 0, 27000, 480), // 周一
  regularityNight('2026-12-15', 86400, 27000, 480),
  regularityNight('2026-12-16', 172800, 27000, 480),
  regularityNight('2026-12-17', 259200, 27000, 480),
  regularityNight('2026-12-18', 345600 + 5400, 30600, 480), // 周五
  regularityNight('2026-12-19', 432000 + 7200, 32400, 480), // 周六
  regularityNight('2026-12-20', 518400 + 7200, 32400, 480), // 周日
];

const travelNights = [
  regularityNight('2026-12-17', 0, 28800, 480),
  regularityNight('2026-12-18', 86400, 28800, 480),
  regularityNight('2026-12-19', 172800, 28800, 480),
  regularityNight('2026-12-20', 259200, 28800, 480),
  regularityNight('2026-12-21', 345600, 28800, 0),
  regularityNight('2026-12-22', 432000, 28800, 0),
  regularityNight('2026-12-23', 518400, 28800, 0),
];

const regularityCases = [
  { name: 'empty', nights: [], timeZone: 'Asia/Shanghai' },
  { name: 'too_few', nights: consistentNights.slice(0, 3), timeZone: 'Asia/Shanghai' },
  { name: 'consistent', nights: consistentNights, timeZone: 'Asia/Shanghai' },
  { name: 'irregular', nights: irregularNights, timeZone: 'Asia/Shanghai' },
  { name: 'social_jetlag', nights: jetlagNights, timeZone: 'Asia/Shanghai' },
  { name: 'cross_timezone', nights: travelNights, timeZone: 'Asia/Shanghai' },
  { name: 'sliced_to_last_14', nights: [...consistentNights, ...irregularNights], timeZone: 'Asia/Shanghai' },
  {
    name: 'invalid_entries_filtered',
    nights: [
      ...consistentNights.slice(0, 6),
      { date: '2026-12-30', startTime: NIGHT + 999999, endTime: NIGHT + 999999, tzOffsetMin: 480 },
      { date: '2026-12-31', startTime: NIGHT + 900000, endTime: NIGHT + 800000, tzOffsetMin: 480 },
    ],
    timeZone: 'Asia/Shanghai',
  },
  {
    name: 'invalid_date_skipped_for_jetlag',
    nights: [
      ...jetlagNights.slice(0, 5),
      { date: 'bad-date', startTime: NIGHT + 500000, endTime: NIGHT + 528800, tzOffsetMin: 480 },
      ...jetlagNights.slice(5),
    ],
    timeZone: 'Asia/Shanghai',
  },
  { name: 'no_tz_offset_uses_timezone', nights: consistentNights.map((n) => ({ ...n, tzOffsetMin: null })), timeZone: 'Asia/Shanghai' },
  { name: 'utc_timezone', nights: consistentNights.map((n) => ({ ...n, tzOffsetMin: null })), timeZone: 'UTC' },
];

const dipStart = NIGHT;
const dipEnd = NIGHT + 28800;

function dipSamples(seed, count, stepSec, minBpm, maxBpm) {
  return hrSamples(seed, count, dipStart, stepSec, minBpm, maxBpm);
}

// 早期低谷：前 1/3 心率最低
const earlyDip = hrSamples(41, 480, dipStart, 60, 58, 62).map((s, i) => ({
  timestamp: s.timestamp,
  bpm: i < 160 ? 48 : 58,
}));

const hrDipCases = [
  { name: 'span_too_short', samples: hrSamples(42, 60, dipStart, 60, 50, 60), sleepStartSec: dipStart, sleepEndSec: dipStart + 7200 },
  { name: 'too_few_samples', samples: hrSamples(43, 8, dipStart, 3600, 50, 60), sleepStartSec: dipStart, sleepEndSec: dipEnd },
  { name: 'dense_early_nadir', samples: earlyDip, sleepStartSec: dipStart, sleepEndSec: dipEnd },
  { name: 'dense_random', samples: dipSamples(44, 480, 60, 48, 70), sleepStartSec: dipStart, sleepEndSec: dipEnd },
  { name: 'sparse_30min', samples: dipSamples(45, 16, 1800, 50, 62), sleepStartSec: dipStart, sleepEndSec: dipEnd },
  { name: 'sparse_10min', samples: dipSamples(46, 48, 600, 50, 62), sleepStartSec: dipStart, sleepEndSec: dipEnd },
  {
    name: 'second_half_missing',
    samples: hrSamples(47, 200, dipStart, 60, 50, 60),
    sleepStartSec: dipStart,
    sleepEndSec: dipEnd,
  },
  {
    name: 'first_half_missing',
    samples: hrSamples(48, 200, dipStart + 15000, 60, 50, 60),
    sleepStartSec: dipStart,
    sleepEndSec: dipEnd,
  },
  {
    name: 'late_nadir',
    samples: hrSamples(49, 480, dipStart, 60, 58, 62).map((s, i) => ({
      timestamp: s.timestamp,
      bpm: i > 400 ? 46 : 60,
    })),
    sleepStartSec: dipStart,
    sleepEndSec: dipEnd,
  },
  {
    name: 'out_of_range_filtered',
    samples: [
      ...hrSamples(50, 240, dipStart, 60, 52, 60),
      { timestamp: dipStart + 1000, bpm: 10 },
      { timestamp: dipStart + 2000, bpm: 300 },
      { timestamp: dipEnd + 60, bpm: 50 },
      { timestamp: dipStart - 60, bpm: 50 },
    ],
    sleepStartSec: dipStart,
    sleepEndSec: dipEnd,
  },
  { name: 'empty_samples', samples: [], sleepStartSec: dipStart, sleepEndSec: dipEnd },
];

const sleepAnalysisCases = [
  { name: 'empty', sessions: [], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'full_night', sessions: [fullNight], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'full_night_with_debt_and_strain', sessions: [fullNight], baseNeedMin: 450, priorSleepDeficitMin: 90, priorStrainPct: 75 },
  { name: 'no_stages', sessions: [noStagesNight], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'short_night', sessions: [shortNight], baseNeedMin: 450, priorSleepDeficitMin: 60, priorStrainPct: 50 },
  { name: 'nap_only', sessions: [napRow], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'overnight_plus_nap', sessions: [fullNight, napRow], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'split_night', sessions: [splitA, splitB], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'overlapping_duplicates', sessions: [fullNight, mirrorNight], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'spanning_summary', sessions: [spanningRow, splitA, splitB], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  { name: 'custom_base_need', sessions: [fullNight], baseNeedMin: 400, priorSleepDeficitMin: 0, priorStrainPct: 0 },
  {
    name: 'zero_efficiency_rows',
    sessions: [sleepRow({ startTime: NIGHT, endTime: NIGHT + 21600, durationMin: 360, deepMin: 60, lightMin: 200, remMin: 80, awakeMin: 20, efficiency: 0 })],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'no_awake_no_stages',
    sessions: [sleepRow({ startTime: NIGHT, endTime: NIGHT + 25200, durationMin: 420, efficiency: 100 })],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'high_latency_and_awakenings',
    sessions: [
      sleepRow({
        startTime: NIGHT,
        endTime: NIGHT + 28800,
        durationMin: 420,
        deepMin: 70,
        lightMin: 240,
        remMin: 90,
        awakeMin: 60,
        efficiency: 80,
        stages: [
          stage(NIGHT, NIGHT + 3600, 2),
          stage(NIGHT + 3600, NIGHT + 5400, 5),
          stage(NIGHT + 5400, NIGHT + 10800, 2),
          stage(NIGHT + 10800, NIGHT + 12600, 5),
          stage(NIGHT + 12600, NIGHT + 18000, 3),
          stage(NIGHT + 18000, NIGHT + 19800, 5),
          stage(NIGHT + 19800, NIGHT + 28800, 4),
        ],
        inBedStartTs: NIGHT - 5400,
        tzOffsetMin: 480,
      }),
    ],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'latency_out_of_range',
    sessions: [
      sleepRow({
        startTime: NIGHT,
        endTime: NIGHT + 27000,
        durationMin: 430,
        deepMin: 80,
        lightMin: 240,
        remMin: 100,
        awakeMin: 10,
        efficiency: 90,
        stages: [stage(NIGHT, NIGHT + 27000, 2)],
        inBedStartTs: NIGHT - 20000,
        tzOffsetMin: 480,
      }),
    ],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'all_awake_stages',
    sessions: [
      sleepRow({
        startTime: NIGHT,
        endTime: NIGHT + 25200,
        durationMin: 400,
        awakeMin: 20,
        efficiency: 85,
        stages: [stage(NIGHT, NIGHT + 12600, 5), stage(NIGHT + 12600, NIGHT + 25200, 5)],
        tzOffsetMin: 480,
      }),
    ],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'breath_multi_segment',
    sessions: [
      sleepRow({
        startTime: NIGHT,
        endTime: NIGHT + 14400,
        durationMin: 230,
        deepMin: 50,
        lightMin: 130,
        remMin: 50,
        awakeMin: 10,
        efficiency: 90,
        breathRate: 14.2,
        breathQuality: 80,
        tzOffsetMin: 480,
      }),
      sleepRow({
        startTime: NIGHT + 15000,
        endTime: NIGHT + 28800,
        durationMin: 225,
        deepMin: 45,
        lightMin: 130,
        remMin: 50,
        awakeMin: 8,
        efficiency: 92,
        breathRate: 17.9,
        breathQuality: 95,
        tzOffsetMin: 480,
      }),
    ],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'invalid_breath_filtered',
    sessions: [
      sleepRow({
        startTime: NIGHT,
        endTime: NIGHT + 27000,
        durationMin: 440,
        deepMin: 90,
        lightMin: 240,
        remMin: 100,
        awakeMin: 15,
        efficiency: 91,
        breathRate: 60,
        breathQuality: 0,
        tzOffsetMin: 480,
      }),
    ],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
  {
    name: 'long_sleep_capped',
    sessions: [
      sleepRow({
        startTime: NIGHT,
        endTime: NIGHT + 43200,
        durationMin: 700,
        deepMin: 150,
        lightMin: 380,
        remMin: 160,
        awakeMin: 20,
        efficiency: 95,
        stages: [stage(NIGHT, NIGHT + 43200, 2)],
        tzOffsetMin: 480,
      }),
    ],
    baseNeedMin: 450,
    priorSleepDeficitMin: 0,
    priorStrainPct: 0,
  },
];

// ================= stress =================
const DAY = 1797985800; // 虚构本地日 00:00 的 epoch 秒

const classifyCases = [1, 15, 29, 30, 45, 59, 60, 79, 80, 100];

const deriveBase = {
  hrSamples: [],
  baselineRhrBpm: 55,
  age: 30,
  customMaxHr: null,
  sleepIntervals: [],
  workouts: [],
  hourlySteps: [],
};

const deriveCases = [
  { name: 'no_baseline', input: { ...deriveBase, hrSamples: hrSamples(61, 480, DAY + 28800, 60, 60, 90), baselineRhrBpm: null } },
  { name: 'invalid_baseline', input: { ...deriveBase, hrSamples: hrSamples(62, 480, DAY + 28800, 60, 60, 90), baselineRhrBpm: 200 } },
  { name: 'low_hrr', input: { ...deriveBase, hrSamples: hrSamples(63, 480, DAY + 28800, 60, 60, 90), baselineRhrBpm: 118, age: 90 } },
  { name: 'too_few_hr', input: { ...deriveBase, hrSamples: hrSamples(64, 2, DAY + 28800, 60, 60, 90) } },
  { name: 'dense_1min', input: { ...deriveBase, hrSamples: hrSamples(65, 600, DAY + 28800, 60, 62, 95) } },
  {
    name: 'dense_with_steps',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(66, 600, DAY + 28800, 60, 62, 95),
      hourlySteps: hourlySteps(DAY, [0, 0, 0, 0, 0, 0, 0, 0, 300, 800, 1200, 400, 200, 100, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    },
  },
  { name: 'periodic_5min', input: { ...deriveBase, hrSamples: hrSamples(67, 120, DAY + 28800, 300, 62, 95) } },
  { name: 'sparse_30min', input: { ...deriveBase, hrSamples: hrSamples(68, 24, DAY + 28800, 1800, 62, 95) } },
  {
    name: 'sleep_excluded',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(69, 1440, DAY, 60, 55, 95),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
    },
  },
  {
    name: 'workout_excluded',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(70, 600, DAY + 28800, 60, 62, 150),
      workouts: [{ startTime: DAY + 36000, endTime: DAY + 39600 }],
    },
  },
  {
    name: 'unlogged_exercise',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(71, 600, DAY + 28800, 60, 62, 150),
      hourlySteps: hourlySteps(DAY, [0, 0, 0, 0, 0, 0, 0, 0, 0, 4500, 5000, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    },
  },
  {
    name: 'walk_lift',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(72, 600, DAY + 28800, 60, 60, 72),
      hourlySteps: hourlySteps(DAY, [0, 0, 0, 0, 0, 0, 0, 0, 900, 900, 900, 900, 900, 900, 900, 900, 900, 900, 0, 0, 0, 0, 0, 0]),
    },
  },
  {
    name: 'all_excluded',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(73, 600, DAY + 28800, 60, 62, 95),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 86400 }],
    },
  },
  {
    name: 'single_valid_bin',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(74, 6, DAY + 28800, 60, 62, 95),
    },
  },
  {
    name: 'custom_max_hr',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(75, 600, DAY + 28800, 60, 62, 130),
      customMaxHr: 170,
    },
  },
  {
    name: 'invalid_hr_filtered',
    input: {
      ...deriveBase,
      hrSamples: [
        ...hrSamples(76, 600, DAY + 28800, 60, 62, 95),
        { timestamp: DAY + 30000, bpm: 10 },
        { timestamp: DAY + 30100, bpm: 300 },
        { timestamp: 0, bpm: 70 },
      ],
    },
  },
  {
    name: 'half_hour_timezone_steps',
    input: {
      ...deriveBase,
      hrSamples: hrSamples(77, 600, DAY + 28800, 60, 62, 95),
      hourlySteps: Array.from({ length: 24 }, (_, h) => ({ ts: DAY + 1800 + h * 3600, steps: h >= 8 && h <= 17 ? 700 : 0 })),
    },
  },
];

const dailyStressCases = [
  { name: 'empty', samples: [], sleepIntervals: [], options: {} },
  { name: 'single_sample', samples: [{ timestamp: DAY + 36000, value: 42, source: 'device' }], sleepIntervals: [], options: {} },
  { name: 'device_5min', samples: stressSamples(81, 180, DAY + 28800, 300, 20, 90), sleepIntervals: [], options: {} },
  { name: 'device_5min_source_autonomic', samples: stressSamples(82, 180, DAY + 28800, 300, 20, 90), sleepIntervals: [], options: { source: 'autonomic' } },
  {
    name: 'sleep_filtered',
    samples: stressSamples(83, 288, DAY, 300, 10, 90),
    sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
    options: {},
  },
  {
    name: 'all_in_sleep_falls_back',
    samples: stressSamples(84, 48, DAY, 300, 10, 40),
    sleepIntervals: [{ startTime: DAY, endTime: DAY + 86400 }],
    options: {},
  },
  {
    name: 'nominal_step_15',
    samples: stressSamples(85, 64, DAY + 28800, 900, 20, 95),
    sleepIntervals: [],
    options: { source: 'autonomic', nominalStepMin: 15 },
  },
  {
    name: 'nominal_step_60',
    samples: stressSamples(86, 16, DAY + 28800, 3600, 20, 95),
    sleepIntervals: [],
    options: { source: 'autonomic', nominalStepMin: 60 },
  },
  {
    name: 'big_gaps',
    samples: [
      { timestamp: DAY + 28800, value: 30, source: 'device' },
      { timestamp: DAY + 28800 + 7200, value: 70, source: 'device' },
      { timestamp: DAY + 28800 + 14400, value: 50, source: 'device' },
      { timestamp: DAY + 28800 + 14700, value: 55, source: 'device' },
    ],
    sleepIntervals: [],
    options: {},
  },
  {
    name: 'invalid_values_filtered',
    samples: [
      ...stressSamples(87, 60, DAY + 28800, 300, 20, 90),
      { timestamp: DAY + 28800, value: 0, source: 'device' },
      { timestamp: DAY + 28900, value: 101, source: 'device' },
      { timestamp: -5, value: 50, source: 'device' },
    ],
    sleepIntervals: [],
    options: {},
  },
  {
    name: 'unsorted_input',
    samples: stressSamples(88, 60, DAY + 28800, 300, 20, 90).reverse(),
    sleepIntervals: [],
    options: {},
  },
  {
    name: 'high_stress_dominant',
    samples: stressSamples(89, 120, DAY + 28800, 300, 75, 100),
    sleepIntervals: [],
    options: {},
  },
  {
    name: 'relaxed_dominant',
    samples: stressSamples(90, 120, DAY + 28800, 300, 1, 25),
    sleepIntervals: [],
    options: {},
  },
];

const downsampleCases = [
  { name: 'empty', samples: [], maxPoints: 180, sleepIntervals: [] },
  { name: 'below_limit', samples: stressSamples(91, 60, DAY + 28800, 300, 20, 90), maxPoints: 180, sleepIntervals: [] },
  { name: 'downsample', samples: stressSamples(92, 600, DAY + 28800, 60, 20, 90), maxPoints: 60, sleepIntervals: [] },
  { name: 'downsample_default_limit', samples: stressSamples(93, 400, DAY + 28800, 60, 20, 90), maxPoints: 180, sleepIntervals: [] },
  {
    name: 'sleep_filtered',
    samples: stressSamples(94, 400, DAY, 60, 20, 90),
    maxPoints: 50,
    sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
  },
];

const resolveCases = [
  {
    name: 'autonomic_preferred',
    input: {
      preference: 'autonomic',
      deviceSamples: stressSamples(101, 180, DAY + 28800, 300, 20, 90),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
      sleepEnvelopes: [{ startTime: DAY, endTime: DAY + 25200 }],
      hrSamples: hrSamples(102, 600, DAY + 28800, 60, 62, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: hourlySteps(DAY, Array.from({ length: 24 }, () => 300)),
      maxSeriesPoints: 180,
    },
  },
  {
    name: 'autonomic_falls_back_to_device',
    input: {
      preference: 'autonomic',
      deviceSamples: stressSamples(103, 180, DAY + 28800, 300, 20, 90),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
      sleepEnvelopes: [{ startTime: DAY, endTime: DAY + 25200 }],
      hrSamples: hrSamples(104, 10, DAY + 28800, 60, 62, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 180,
    },
  },
  {
    name: 'device_preferred',
    input: {
      preference: 'device',
      deviceSamples: stressSamples(105, 180, DAY + 28800, 300, 20, 90),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
      sleepEnvelopes: [],
      hrSamples: hrSamples(106, 600, DAY + 28800, 60, 62, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 180,
    },
  },
  {
    name: 'default_preference',
    input: {
      preference: null,
      deviceSamples: stressSamples(107, 180, DAY + 28800, 300, 20, 90),
      sleepIntervals: [],
      sleepEnvelopes: [],
      hrSamples: hrSamples(108, 600, DAY + 28800, 60, 62, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 30,
    },
  },
  {
    name: 'no_data',
    input: {
      preference: 'autonomic',
      deviceSamples: [],
      sleepIntervals: [],
      sleepEnvelopes: [],
      hrSamples: [],
      baselineRhrBpm: null,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 180,
    },
  },
  {
    name: 'sleep_envelope_preferred_over_stages',
    input: {
      preference: 'autonomic',
      deviceSamples: stressSamples(109, 60, DAY + 28800, 300, 20, 90),
      sleepIntervals: [{ startTime: DAY + 36000, endTime: DAY + 39600 }],
      sleepEnvelopes: [{ startTime: DAY, endTime: DAY + 25200 }],
      hrSamples: hrSamples(110, 1440, DAY, 60, 55, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 180,
    },
  },
  {
    name: 'sleep_envelope_null_falls_back_to_stages',
    input: {
      preference: 'autonomic',
      deviceSamples: stressSamples(111, 60, DAY + 28800, 300, 20, 90),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
      sleepEnvelopes: null,
      hrSamples: hrSamples(112, 1440, DAY, 60, 55, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 180,
    },
  },
  {
    name: 'sleep_envelope_empty_overrides_stages',
    input: {
      preference: 'autonomic',
      deviceSamples: stressSamples(113, 60, DAY + 28800, 300, 20, 90),
      sleepIntervals: [{ startTime: DAY, endTime: DAY + 25200 }],
      sleepEnvelopes: [],
      hrSamples: hrSamples(114, 1440, DAY, 60, 55, 95),
      baselineRhrBpm: 55,
      age: 30,
      customMaxHr: null,
      workouts: [],
      hourlySteps: [],
      maxSeriesPoints: 180,
    },
  },
];

function corrDays(specs) {
  return specs.map(([date, stressAvg, hrvMs]) => ({ date, stressAvg, hrvMs }));
}

const correlationCases = [
  {
    name: 'clear_contrast',
    days: corrDays([
      ['2026-12-01', 70, 40],
      ['2026-12-02', 75, 38],
      ['2026-12-03', 68, 42],
      ['2026-12-04', 30, 55],
      ['2026-12-05', 25, 58],
      ['2026-12-06', 35, 52],
      ['2026-12-07', 72, 39],
      ['2026-12-08', 28, 56],
      ['2026-12-09', 80, 36],
      ['2026-12-10', 32, 54],
    ]),
  },
  {
    name: 'too_few_pairs',
    days: corrDays([
      ['2026-12-01', 70, 40],
      ['2026-12-02', 30, 55],
      ['2026-12-03', 68, 42],
    ]),
  },
  {
    name: 'no_contrast',
    days: corrDays(
      Array.from({ length: 10 }, (_, i) => [`2026-12-${String(i + 1).padStart(2, '0')}`, 40 + (i % 3), 50]),
    ),
  },
  {
    name: 'median_fallback',
    days: corrDays(
      Array.from({ length: 12 }, (_, i) => [`2026-12-${String(i + 1).padStart(2, '0')}`, 60 + (i % 4) * 6, 40 + (i % 5)]),
    ),
  },
  {
    name: 'invalid_hrv_filtered',
    days: corrDays([
      ['2026-12-01', 70, 1],
      ['2026-12-02', 75, 400],
      ['2026-12-03', 68, null],
      ['2026-12-04', 30, 55],
      ['2026-12-05', 25, 58],
      ['2026-12-06', 35, 52],
      ['2026-12-07', 72, 39],
      ['2026-12-08', 28, 56],
      ['2026-12-09', 80, 36],
      ['2026-12-10', 32, 54],
      ['2026-12-11', 0, 50],
      ['2026-12-12', 101, 50],
    ]),
  },
  {
    name: 'missing_next_day',
    days: corrDays([
      ['2026-12-01', 70, null],
      ['2026-12-02', 75, null],
      ['2026-12-03', 68, null],
      ['2026-12-04', 30, null],
      ['2026-12-05', 25, null],
      ['2026-12-06', 35, null],
      ['2026-12-07', 72, null],
      ['2026-12-08', 28, null],
      ['2026-12-09', 80, null],
      ['2026-12-10', 32, null],
    ]),
  },
  { name: 'empty', days: [] },
];

const vectors = {
  source: 'D:/Projects/miband-pulse/packages/core/src/analytics/{sleep,stress}.ts',
  note: '虚构样本，用于 Swift 原生移植逐字段一致性验证',
  sleep: {
    dedupeStoredSleepRows: dedupeCases.map((c) => ({ name: c.name, rows: c.rows, expected: sleep.dedupeStoredSleepRows(c.rows) })),
    groupSleepEpisodes: groupCases.map((c) => ({ name: c.name, rows: c.rows, expected: sleep.groupSleepEpisodes(c.rows) })),
    calculateSleepNeed: sleepNeedCases.map((c) => ({ ...c, expected: sleep.calculateSleepNeed(c.baseNeedMin, c.priorSleepDeficitMin, c.priorStrainPct) })),
    clipOverlappingDurationMin: clipCases.map((c) => ({ name: c.name, rows: c.rows, expected: sleep.clipOverlappingDurationMin(c.rows) })),
    evaluateBreathStatus: breathCases.map((c) => ({
      name: c.name,
      breathRate: c.breathRate,
      breathQuality: c.breathQuality,
      baseline: c.baseline,
      expected: sleep.evaluateBreathStatus(c.breathRate, c.breathQuality, c.baseline),
    })),
    calculateSleepRegularity: regularityCases.map((c) => ({
      name: c.name,
      nights: c.nights,
      timeZone: c.timeZone,
      expected: sleep.calculateSleepRegularity(c.nights, c.timeZone),
    })),
    calculateOvernightHrDip: hrDipCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      sleepStartSec: c.sleepStartSec,
      sleepEndSec: c.sleepEndSec,
      expected: sleep.calculateOvernightHrDip(c.samples, c.sleepStartSec, c.sleepEndSec),
    })),
    calculateSleepAnalysis: sleepAnalysisCases.map((c) => ({
      name: c.name,
      sessions: c.sessions,
      baseNeedMin: c.baseNeedMin,
      priorSleepDeficitMin: c.priorSleepDeficitMin,
      priorStrainPct: c.priorStrainPct,
      expected: sleep.calculateSleepAnalysis(c.sessions, c.baseNeedMin, c.priorSleepDeficitMin, c.priorStrainPct),
    })),
  },
  stress: {
    classifyStressLevel: classifyCases.map((v) => ({ score: v, expected: stress.classifyStressLevel(v) })),
    deriveAutonomicStressSamples: deriveCases.map((c) => ({
      name: c.name,
      input: c.input,
      expected: stress.deriveAutonomicStressSamples(c.input),
    })),
    calculateDailyStress: dailyStressCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      sleepIntervals: c.sleepIntervals,
      options: c.options,
      expected: stress.calculateDailyStress(c.samples, c.sleepIntervals, c.options),
    })),
    downsampleStress: downsampleCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      maxPoints: c.maxPoints,
      sleepIntervals: c.sleepIntervals,
      expected: stress.downsampleStress(c.samples, c.maxPoints, c.sleepIntervals),
    })),
    resolveDailyStress: resolveCases.map((c) => ({
      name: c.name,
      input: c.input,
      expected: stress.resolveDailyStress(c.input),
    })),
    calculateStressHrvCorrelation: correlationCases.map((c) => ({
      name: c.name,
      days: c.days,
      expected: stress.calculateStressHrvCorrelation(c.days),
    })),
  },
};

const out = resolve(here, '../Tests/Golden/sleep_stress_vectors.json');
writeFileSync(out, JSON.stringify(vectors, null, 2) + '\n', 'utf8');
rmSync(tmp, { recursive: true, force: true });
console.log('wrote', out);
