/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 统计内核导出一致性测试向量（M3-1）。
 * 用法：node --experimental-strip-types tools/export-analytics-vectors.mjs [原项目 core/src 路径]
 *
 * 覆盖模块：analytics/{recovery,strain,energy,travel}.ts
 * 做法与 export-parser-vectors.mjs 相同：把依赖的少量 TS 源文件复制到临时目录，
 * 把 `from '...js'` 改写为 `.ts`、纯类型 import 改 `import type`，用 Node 类型剥离直接运行原版实现。
 * 所有输入均为虚构样本，不含真实账号、凭证或设备标识。
 */
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const coreSrc = process.argv[2] ?? resolve(here, '../../miband-pulse/packages/core/src');

const tmp = mkdtempSync(join(tmpdir(), 'mihealth-ts-'));
const FILES = [
  'analytics/recovery.ts',
  'analytics/strain.ts',
  'analytics/energy.ts',
  'analytics/travel.ts',
  'domain/types.ts',
  'time/index.ts',
];
for (const rel of FILES) {
  const src = readFileSync(resolve(coreSrc, rel), 'utf8');
  let rewritten = src.replace(/(from\s+['"][^'"]+)\.js(['"])/g, '$1.ts$2');
  rewritten = rewritten.replace(
    /import\s+\{([^}]*)\}\s+from\s+(['"][^'"]*\/types\.ts['"])/g,
    'import type {$1} from $2',
  );
  const dest = resolve(tmp, rel);
  mkdirSync(dirname(dest), { recursive: true });
  writeFileSync(dest, rewritten, 'utf8');
}

const recovery = await import(pathToFileURL(resolve(tmp, 'analytics/recovery.ts')).href);
const strain = await import(pathToFileURL(resolve(tmp, 'analytics/strain.ts')).href);
const energy = await import(pathToFileURL(resolve(tmp, 'analytics/energy.ts')).href);
const travel = await import(pathToFileURL(resolve(tmp, 'analytics/travel.ts')).href);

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

// ================= recovery =================
const computeStatsCases = [
  { values: [], minStd: 5 },
  { values: [50], minStd: 5 },
  { values: [50, 52], minStd: 5 },
  { values: [48, 50, 52, 54, 56, 58, 60], minStd: 5 },
  // 单个离群夜（发热/表带松动）不应抬高 std
  { values: [50, 51, 49, 52, 50, 48, 180], minStd: 5 },
  { values: [50, 51, 49, 52, 50, 48, 51, 49, 53, 47], minStd: 2.5 },
  { values: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], minStd: 0.12 },
  { values: [3.9, 3.95, 4.0, 4.05, 4.1], minStd: 0.12 },
];

const recoveryCases = [
  {
    name: 'baseline_established',
    input: {
      hrvMs: 52,
      restingHrBpm: 54,
      sleepScore: 82,
      spo2Avg: 97,
      baselineHrvValues: [48, 50, 52, 49, 51, 53, 47, 50, 52, 51],
      baselineRhrValues: [55, 56, 54, 57, 55, 53, 56, 55, 54, 56],
      jetLagProtection: false,
    },
  },
  {
    name: 'no_hrv',
    input: {
      hrvMs: null,
      restingHrBpm: 54,
      sleepScore: 75,
      spo2Avg: null,
      baselineHrvValues: [],
      baselineRhrValues: [55, 56, 54, 57, 55, 53, 56, 55],
      jetLagProtection: false,
    },
  },
  {
    name: 'awaiting_sleep',
    input: {
      hrvMs: null,
      restingHrBpm: null,
      sleepScore: null,
      spo2Avg: null,
      baselineHrvValues: [],
      baselineRhrValues: [],
      jetLagProtection: false,
    },
  },
  {
    name: 'first_day_fallback',
    input: {
      hrvMs: 45,
      restingHrBpm: 60,
      sleepScore: 70,
      spo2Avg: 96,
      baselineHrvValues: [],
      baselineRhrValues: [],
      jetLagProtection: false,
    },
  },
  {
    name: 'calibrating_few_days',
    input: {
      hrvMs: 45,
      restingHrBpm: 60,
      sleepScore: 70,
      spo2Avg: 98,
      baselineHrvValues: [48, 50],
      baselineRhrValues: [58, 59],
      jetLagProtection: false,
    },
  },
  {
    name: 'hrv_established_rhr_not',
    input: {
      hrvMs: 30,
      restingHrBpm: 60,
      sleepScore: 70,
      spo2Avg: 98,
      baselineHrvValues: [48, 50, 52, 49, 51, 53, 47],
      baselineRhrValues: [58, 59],
      jetLagProtection: false,
    },
  },
  {
    name: 'low_spo2_penalty',
    input: {
      hrvMs: 52,
      restingHrBpm: 54,
      sleepScore: 82,
      spo2Avg: 90,
      baselineHrvValues: [48, 50, 52, 49, 51, 53, 47, 50],
      baselineRhrValues: [55, 56, 54, 57, 55, 53, 56, 55],
      jetLagProtection: false,
    },
  },
  {
    name: 'jet_lag_protected',
    input: {
      hrvMs: 32,
      restingHrBpm: 66,
      sleepScore: 60,
      spo2Avg: 97,
      baselineHrvValues: [48, 50, 52, 49, 51, 53, 47, 50, 52, 51],
      baselineRhrValues: [55, 56, 54, 57, 55, 53, 56, 55, 54, 56],
      jetLagProtection: true,
    },
  },
  {
    name: 'severe_suppression',
    input: {
      hrvMs: 15,
      restingHrBpm: 78,
      sleepScore: 40,
      spo2Avg: 95,
      baselineHrvValues: [48, 50, 52, 49, 51, 53, 47, 50, 52, 51],
      baselineRhrValues: [55, 56, 54, 57, 55, 53, 56, 55, 54, 56],
      jetLagProtection: false,
    },
  },
  {
    name: 'out_of_range_inputs',
    input: {
      hrvMs: 400,
      restingHrBpm: 200,
      sleepScore: 80,
      spo2Avg: 97,
      baselineHrvValues: [1, 400, 50, 52, 49, 51, 53, 47],
      baselineRhrValues: [10, 200, 55, 56, 54, 57, 55, 53],
      jetLagProtection: false,
    },
  },
];

const hrvStatusCases = [
  { name: 'calibrating_few_7d', recent7d: [50, 51], baseline60d: Array.from({ length: 20 }, (_, i) => 48 + (i % 5)) },
  { name: 'calibrating_few_60d', recent7d: [50, 51, 52, 49, 50], baseline60d: Array.from({ length: 10 }, (_, i) => 48 + (i % 5)) },
  { name: 'balanced', recent7d: [50, 51, 49, 52, 50, 48, 51], baseline60d: Array.from({ length: 30 }, (_, i) => 47 + (i % 6)) },
  { name: 'low', recent7d: [25, 26, 24, 27, 25, 26, 24], baseline60d: Array.from({ length: 30 }, (_, i) => 47 + (i % 6)) },
  { name: 'unbalanced_low', recent7d: [38, 39, 37, 40, 38, 39, 37], baseline60d: Array.from({ length: 30 }, (_, i) => 47 + (i % 6)) },
  { name: 'unbalanced_high', recent7d: [80, 82, 79, 81, 83, 80, 82], baseline60d: Array.from({ length: 30 }, (_, i) => 47 + (i % 6)) },
  { name: 'empty', recent7d: [], baseline60d: [] },
];

// ================= strain =================
const estimateMaxHrCases = [
  { age: 30, customMaxHr: null },
  { age: 30, customMaxHr: 185 },
  { age: 30, customMaxHr: 119 },
  { age: 30, customMaxHr: 231 },
  { age: 30, customMaxHr: 180.6 },
  { age: 12, customMaxHr: null },
  { age: 100, customMaxHr: null },
  { age: 5, customMaxHr: null },
  { age: 150, customMaxHr: null },
  { age: 45, customMaxHr: 200 },
];

const wk = (date, durationSec, maxHr, zonesSec) => ({ date, durationSec, maxHr, zonesSec });

const resolveEffectiveMaxHrCases = [
  { name: 'custom_wins', age: 30, customMaxHr: 190, workouts: [wk('2026-12-01', 3600, 200, null)] },
  { name: 'no_workouts', age: 30, customMaxHr: null, workouts: [] },
  { name: 'single_peak_ignored', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 200, null)] },
  { name: 'two_peaks_raise', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 200, null), wk('2026-12-02', 3600, 196, null)] },
  { name: 'spike_excluded_by_second', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 210, null), wk('2026-12-02', 3600, 170, null), wk('2026-12-03', 3600, 172, null)] },
  { name: 'short_workouts_ignored', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 300, 200, null), wk('2026-12-02', 300, 198, null)] },
  { name: 'zones_reject_spike', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 200, { warmup: 600, fatBurn: 900, aerobic: 1200, anaerobic: 10, extreme: 5 }), wk('2026-12-02', 3600, 196, { warmup: 600, fatBurn: 900, aerobic: 1200, anaerobic: 10, extreme: 5 })] },
  { name: 'zones_accept_sustained', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 200, { warmup: 600, fatBurn: 900, aerobic: 900, anaerobic: 400, extreme: 200 }), wk('2026-12-02', 3600, 196, { warmup: 600, fatBurn: 900, aerobic: 900, anaerobic: 400, extreme: 200 })] },
  { name: 'all_zero_zones_treated_absent', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 200, { warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 }), wk('2026-12-02', 3600, 196, { warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 })] },
  { name: 'capped_by_rise', age: 60, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 210, null), wk('2026-12-02', 3600, 208, null)] },
  { name: 'capped_by_ceiling', age: 25, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 235, null), wk('2026-12-02', 3600, 232, null)] },
  { name: 'below_tanaka_ignored', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 150, null), wk('2026-12-02', 3600, 152, null)] },
  { name: 'invalid_max_hr', age: 30, customMaxHr: null, workouts: [wk('2026-12-01', 3600, 0, null), wk('2026-12-02', 3600, 250, null), wk('2026-12-03', 3600, null, null)] },
];

const resolveForDateCases = [
  {
    name: 'window_filter',
    age: 30,
    customMaxHr: null,
    date: '2026-12-23',
    workouts: [
      wk('2026-10-01', 3600, 200, null),
      wk('2026-10-02', 3600, 198, null),
      wk('2026-12-01', 3600, 190, null),
      wk('2026-12-02', 3600, 188, null),
      wk('2026-12-24', 3600, 205, null),
    ],
  },
  {
    name: 'future_only',
    age: 30,
    customMaxHr: null,
    date: '2026-12-23',
    workouts: [wk('2026-12-24', 3600, 205, null), wk('2026-12-25', 3600, 203, null)],
  },
  {
    name: 'boundary_60d',
    age: 30,
    customMaxHr: null,
    date: '2026-12-23',
    workouts: [wk('2026-10-24', 3600, 200, null), wk('2026-10-25', 3600, 198, null)],
  },
];

const strainCases = [
  { name: 'empty', samples: [], options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
  { name: 'rest_only', samples: hrSamples(11, 120, 1797985800, 60, 50, 58), options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
  { name: 'steady_run', samples: hrSamples(12, 90, 1797985800, 60, 140, 165), options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
  { name: 'female', samples: hrSamples(13, 90, 1797985800, 60, 140, 165), options: { age: 30, sex: 'female', customMaxHr: null, restingHr: 60 } },
  { name: 'other_sex', samples: hrSamples(14, 90, 1797985800, 60, 140, 165), options: { age: 30, sex: 'other', customMaxHr: null, restingHr: 60 } },
  { name: 'custom_max_hr', samples: hrSamples(15, 90, 1797985800, 60, 150, 185), options: { age: 30, sex: 'male', customMaxHr: 195, restingHr: 50 } },
  { name: 'invalid_rhr_fallback', samples: hrSamples(16, 60, 1797985800, 60, 100, 130), options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 200 } },
  { name: 'one_second_bursts', samples: hrSamples(17, 60, 1797985800, 1, 150, 170), options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
  { name: 'off_wrist_gaps', samples: hrSamples(18, 40, 1797985800, 1200, 100, 140), options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
  {
    name: 'unsorted_duplicates',
    samples: [
      { timestamp: 1797985800, bpm: 120 },
      { timestamp: 1797985860, bpm: 130 },
      { timestamp: 1797985800, bpm: 150 },
      { timestamp: 1797985920, bpm: 10 },
      { timestamp: 1797985980, bpm: 300 },
      { timestamp: 1797986040, bpm: 160 },
      { timestamp: -5, bpm: 120 },
    ],
    options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 },
  },
  { name: 'all_invalid', samples: [{ timestamp: 1797985800, bpm: 10 }, { timestamp: 1797985860, bpm: 300 }], options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
  { name: 'zone_sweep', samples: [60, 75, 90, 105, 120, 135, 150, 165, 180, 195].map((bpm, i) => ({ timestamp: 1797985800 + i * 60, bpm })), options: { age: 30, sex: 'male', customMaxHr: null, restingHr: 55 } },
];

// ================= energy =================
const energyProfiles = [
  { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
  { age: 30, sex: 'female', heightCm: 162, weightKg: 55, customMaxHr: null },
  { age: 30, sex: 'other', heightCm: 170, weightKg: 65, customMaxHr: null },
  { age: 30, sex: 'male', heightCm: null, weightKg: 70, customMaxHr: null },
  { age: 30, sex: 'male', heightCm: 175, weightKg: null, customMaxHr: null },
  { age: 30, sex: 'male', heightCm: 0, weightKg: 70, customMaxHr: null },
  { age: 5, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
  { age: 150, sex: 'female', heightCm: 160, weightKg: 50, customMaxHr: null },
  { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: 190 },
];

const bmrCases = energyProfiles.map((profile) => ({ profile, expected: energy.calculateBmrKcal(profile) }));

const friendVo2Cases = [
  { age: 30, sex: 'male' },
  { age: 30, sex: 'female' },
  { age: 30, sex: 'other' },
  { age: 12, sex: 'male' },
  { age: 100, sex: 'female' },
  { age: 5, sex: 'male' },
  { age: 150, sex: 'male' },
];

const keytelCases = [
  { hr: 60, weightKg: 70, age: 30, sex: 'male', vo2Max: null },
  { hr: 120, weightKg: 70, age: 30, sex: 'male', vo2Max: null },
  { hr: 150, weightKg: 70, age: 30, sex: 'male', vo2Max: 50 },
  { hr: 150, weightKg: 70, age: 30, sex: 'female', vo2Max: 42 },
  { hr: 150, weightKg: 70, age: 30, sex: 'other', vo2Max: 46 },
  { hr: 150, weightKg: 70, age: 30, sex: 'male', vo2Max: 10 },
  { hr: 150, weightKg: 70, age: 30, sex: 'male', vo2Max: 90 },
  { hr: 150, weightKg: 70, age: 30, sex: 'male', vo2Max: 20 },
  { hr: 150, weightKg: 70, age: 30, sex: 'male', vo2Max: 85 },
  { hr: 200, weightKg: 100, age: 60, sex: 'female', vo2Max: null },
];

const hrEnergyCases = [
  {
    name: 'no_weight',
    samples: hrSamples(21, 60, 1797985800, 60, 100, 140),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: null, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: null,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'empty_samples',
    samples: [],
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: null,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'below_flex',
    samples: hrSamples(22, 120, 1797985800, 60, 55, 70),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 8000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'steady_run_with_steps',
    samples: hrSamples(23, 90, 1797985800, 60, 140, 165),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: 48,
    sleepIntervals: null,
    dailySteps: 12000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'sleep_excluded',
    samples: hrSamples(24, 240, 1797985800, 60, 50, 110),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: [{ startTime: 1797985800, endTime: 1797993600 }],
    dailySteps: 6000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'non_step_workout',
    samples: hrSamples(25, 90, 1797985800, 60, 130, 160),
    profile: { age: 30, sex: 'female', heightCm: 162, weightKg: 55, customMaxHr: null },
    restingHr: 60,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 9000,
    nonStepWorkoutIntervals: [{ startTime: 1797985800, endTime: 1797991200 }],
  },
  {
    name: 'off_wrist_gaps',
    samples: hrSamples(26, 40, 1797985800, 1200, 110, 150),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 5000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'periodic_intervals',
    samples: hrSamples(27, 30, 1797985800, 300, 120, 160),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 7000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'invalid_rhr_fallback',
    samples: hrSamples(28, 90, 1797985800, 60, 120, 150),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 250,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 4000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'missing_height_fallback',
    samples: hrSamples(29, 90, 1797985800, 60, 120, 150),
    profile: { age: 30, sex: 'female', heightCm: null, weightKg: 55, customMaxHr: null },
    restingHr: 60,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 4000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'unsorted_duplicates',
    samples: [
      { timestamp: 1797985800, bpm: 120 },
      { timestamp: 1797985860, bpm: 130 },
      { timestamp: 1797985800, bpm: 150 },
      { timestamp: 1797985920, bpm: 10 },
      { timestamp: 1797985980, bpm: 300 },
      { timestamp: 1797986040, bpm: 160 },
    ],
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 3000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'all_invalid',
    samples: [{ timestamp: 1797985800, bpm: 10 }, { timestamp: 1797985860, bpm: 300 }],
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: null,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'flex_ramp_boundary',
    samples: [96, 97, 98, 100, 105, 108, 110, 115].map((bpm, i) => ({ timestamp: 1797985800 + i * 60, bpm })),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: null },
    restingHr: 55,
    calibratedVo2Max: null,
    sleepIntervals: null,
    dailySteps: 10000,
    nonStepWorkoutIntervals: null,
  },
  {
    name: 'custom_max_hr',
    samples: hrSamples(30, 90, 1797985800, 60, 150, 190),
    profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70, customMaxHr: 200 },
    restingHr: 50,
    calibratedVo2Max: 55,
    sleepIntervals: null,
    dailySteps: 11000,
    nonStepWorkoutIntervals: null,
  },
];

// ================= travel =================
const circularShiftCases = [
  { origin: 480, current: -480 },
  { origin: -480, current: 480 },
  { origin: 480, current: 0 },
  { origin: 0, current: 480 },
  { origin: 480, current: 540 },
  { origin: 540, current: 480 },
  { origin: -300, current: 300 },
  { origin: 480, current: 480 },
  { origin: 0, current: 0 },
  { origin: 720, current: -720 },
];

const formatUtcCases = [0, 480, -480, 330, -330, 60, -60, 45, -45, 840, -720, 1, -1];

const tz = (date, tzOffsetMin) => ({ date, tzOffsetMin });

const travelCases = [
  { name: 'empty', dailyOffsets: [], effectiveDate: '2026-12-23' },
  { name: 'too_few', dailyOffsets: [tz('2026-12-21', 480), tz('2026-12-22', 480)], effectiveDate: '2026-12-23' },
  {
    name: 'no_travel',
    dailyOffsets: [tz('2026-12-19', 480), tz('2026-12-20', 480), tz('2026-12-21', 480), tz('2026-12-22', 480), tz('2026-12-23', 480)],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'eastward_active',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480), tz('2026-12-18', 480),
      tz('2026-12-21', 0), tz('2026-12-22', 0), tz('2026-12-23', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'westward_active',
    dailyOffsets: [
      tz('2026-12-15', 0), tz('2026-12-16', 0), tz('2026-12-17', 0), tz('2026-12-18', 0),
      tz('2026-12-21', -480), tz('2026-12-22', -480), tz('2026-12-23', -480),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'date_line_eastward',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-21', -480), tz('2026-12-22', -480), tz('2026-12-23', -480),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'dst_flip_ignored',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-21', 540), tz('2026-12-22', 540), tz('2026-12-23', 540),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'stale_latest',
    dailyOffsets: [
      tz('2026-12-10', 480), tz('2026-12-11', 480), tz('2026-12-12', 480),
      tz('2026-12-13', 0), tz('2026-12-14', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'adapted_already',
    dailyOffsets: [
      tz('2026-12-10', 480), tz('2026-12-11', 480), tz('2026-12-12', 480),
      tz('2026-12-13', 0), tz('2026-12-14', 0), tz('2026-12-15', 0), tz('2026-12-16', 0),
      tz('2026-12-17', 0), tz('2026-12-18', 0), tz('2026-12-19', 0), tz('2026-12-20', 0),
      tz('2026-12-21', 0), tz('2026-12-22', 0), tz('2026-12-23', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'one_day_layover',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-18', 0),
      tz('2026-12-21', -480), tz('2026-12-22', -480), tz('2026-12-23', -480),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'single_day_glitch',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-18', 0),
      tz('2026-12-21', 480), tz('2026-12-22', 480), tz('2026-12-23', 480),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'future_entries_filtered',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-21', 0), tz('2026-12-22', 0), tz('2026-12-23', 0),
      tz('2026-12-24', -480), tz('2026-12-25', -480),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'invalid_offsets_filtered',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-18', 9999), tz('2026-12-19', -9999),
      tz('2026-12-21', 0), tz('2026-12-22', 0), tz('2026-12-23', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'duplicate_dates_last_wins',
    dailyOffsets: [
      tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480),
      tz('2026-12-21', 0), tz('2026-12-21', 0), tz('2026-12-22', 0), tz('2026-12-23', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'no_established_origin',
    dailyOffsets: [
      tz('2026-12-21', 480), tz('2026-12-22', 0), tz('2026-12-23', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'arrival_day',
    dailyOffsets: [
      tz('2026-12-17', 480), tz('2026-12-18', 480), tz('2026-12-19', 480),
      tz('2026-12-23', 0),
    ],
    effectiveDate: '2026-12-23',
  },
  {
    name: 'empty_effective_date',
    dailyOffsets: [tz('2026-12-15', 480), tz('2026-12-16', 480), tz('2026-12-17', 480)],
    effectiveDate: '',
  },
];

const vectors = {
  source: 'D:/Projects/miband-pulse/packages/core/src/analytics/{recovery,strain,energy,travel}.ts',
  note: '虚构样本，用于 Swift 原生移植逐字段一致性验证',
  recovery: {
    computeStats: computeStatsCases.map((c) => ({ ...c, expected: recovery.computeStats(c.values, c.minStd) })),
    calculateRecovery: recoveryCases.map((c) => ({ name: c.name, input: c.input, expected: recovery.calculateRecovery(c.input) })),
    calculateHrvStatus: hrvStatusCases.map((c) => ({
      name: c.name,
      recent7d: c.recent7d,
      baseline60d: c.baseline60d,
      expected: recovery.calculateHrvStatus(c.recent7d, c.baseline60d),
    })),
  },
  strain: {
    estimateMaxHr: estimateMaxHrCases.map((c) => ({ ...c, expected: strain.estimateMaxHr(c.age, c.customMaxHr) })),
    resolveEffectiveMaxHr: resolveEffectiveMaxHrCases.map((c) => ({
      name: c.name,
      age: c.age,
      customMaxHr: c.customMaxHr,
      workouts: c.workouts,
      expected: strain.resolveEffectiveMaxHr(c.age, c.customMaxHr, c.workouts),
    })),
    resolveEffectiveMaxHrForDate: resolveForDateCases.map((c) => ({
      name: c.name,
      age: c.age,
      customMaxHr: c.customMaxHr,
      date: c.date,
      workouts: c.workouts,
      expected: strain.resolveEffectiveMaxHrForDate(c.age, c.customMaxHr, c.workouts, c.date),
    })),
    calculateDailyStrain: strainCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      options: c.options,
      expected: strain.calculateDailyStrain(c.samples, c.options),
    })),
  },
  energy: {
    calculateBmrKcal: bmrCases,
    estimateFriendMedianVo2: friendVo2Cases.map((c) => ({ ...c, expected: energy.estimateFriendMedianVo2(c.age, c.sex) })),
    keytelKcalPerMin: keytelCases.map((c) => ({ ...c, expected: energy.keytelKcalPerMin(c.hr, c.weightKg, c.age, c.sex, c.vo2Max) })),
    calculateHrEnergy: hrEnergyCases.map((c) => ({
      name: c.name,
      samples: c.samples,
      profile: c.profile,
      restingHr: c.restingHr,
      calibratedVo2Max: c.calibratedVo2Max,
      sleepIntervals: c.sleepIntervals,
      dailySteps: c.dailySteps,
      nonStepWorkoutIntervals: c.nonStepWorkoutIntervals,
      expected: energy.calculateHrEnergy(
        c.samples,
        c.profile,
        c.restingHr,
        c.calibratedVo2Max,
        c.sleepIntervals,
        c.dailySteps,
        c.nonStepWorkoutIntervals,
      ),
    })),
  },
  travel: {
    circularTzShiftMin: circularShiftCases.map((c) => ({ ...c, expected: travel.circularTzShiftMin(c.origin, c.current) })),
    formatUtcOffset: formatUtcCases.map((v) => ({ offsetMin: v, expected: travel.formatUtcOffset(v) })),
    inactive: travel.createInactiveTravelStatus(),
    calculateTravelStatus: travelCases.map((c) => ({
      name: c.name,
      dailyOffsets: c.dailyOffsets,
      effectiveDate: c.effectiveDate,
      expected: travel.calculateTravelStatus(c.dailyOffsets, c.effectiveDate),
    })),
  },
};

const out = resolve(here, '../Tests/Golden/analytics_vectors.json');
writeFileSync(out, JSON.stringify(vectors, null, 2) + '\n', 'utf8');
rmSync(tmp, { recursive: true, force: true });
console.log('wrote', out);
