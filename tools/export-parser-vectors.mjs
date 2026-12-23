/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 解析器导出一致性测试向量。
 * 用法：node --experimental-strip-types tools/export-parser-vectors.mjs [原项目 core/src 路径]
 *
 * 做法：把 parsers.ts 依赖的少量 TS 源文件复制到临时目录，并把 `from '...js'` 改写为 `.ts`，
 * 以便 Node 的类型剥离直接加载（不需要在原项目安装依赖或构建）。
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
  'miclient/parsers.ts',
  'miclient/types.ts',
  'miclient/deviceModels.ts',
  'domain/dedupe.ts',
  'domain/types.ts',
  'time/index.ts',
];
for (const rel of FILES) {
  const src = readFileSync(resolve(coreSrc, rel), 'utf8');
  let rewritten = src.replace(/(from\s+['"][^'"]+)\.js(['"])/g, '$1.ts$2');
  // parsers.ts 用普通 import 引入纯类型，Node 类型剥离不会擦除，需显式改成 `import type`。
  rewritten = rewritten.replace(
    /import\s+\{([^}]*)\}\s+from\s+(['"][^'"]*\/types\.ts['"])/g,
    'import type {$1} from $2',
  );
  const dest = resolve(tmp, rel);
  mkdirSync(dirname(dest), { recursive: true });
  writeFileSync(dest, rewritten, 'utf8');
}

const parsers = await import(pathToFileURL(resolve(tmp, 'miclient/parsers.ts')).href);
const dedupe = await import(pathToFileURL(resolve(tmp, 'domain/dedupe.ts')).href);
const deviceModels = await import(pathToFileURL(resolve(tmp, 'miclient/deviceModels.ts')).href);

const TZ = 'Asia/Shanghai';
const j = (obj) => JSON.stringify(obj);

// ---------- 时区归一化 ----------
const normalizeTzOffsetMin = [
  { zoneOffsetSec: 28800, tzIn15Min: null, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: 28800 }) },
  { zoneOffsetSec: null, tzIn15Min: 32, expected: parsers.normalizeTzOffsetMin({ tzIn15Min: 32 }) },
  { zoneOffsetSec: 0, tzIn15Min: 36, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: 0, tzIn15Min: 36 }) },
  { zoneOffsetSec: -28800, tzIn15Min: 0, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: -28800, tzIn15Min: 0 }) },
  { zoneOffsetSec: 28801, tzIn15Min: 32, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: 28801, tzIn15Min: 32 }) },
  { zoneOffsetSec: null, tzIn15Min: 60, expected: parsers.normalizeTzOffsetMin({ tzIn15Min: 60 }) },
  { zoneOffsetSec: 0, tzIn15Min: 0, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: 0, tzIn15Min: 0 }) },
  { zoneOffsetSec: 50400, tzIn15Min: null, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: 50400 }) },
  { zoneOffsetSec: -43200, tzIn15Min: null, expected: parsers.normalizeTzOffsetMin({ zoneOffsetSec: -43200 }) },
];

// ---------- 心率 ----------
const heartRateEntries = [
  { key: 'heart_rate', time: 1797985800, value: j({ bpm: 72, time: 1797985800 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'heart_rate', time: 1797985860, value: j({ hr: 80.6 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'heart_rate', time: 1797985920, value: j({ bpm: 300, time: 1797985920 }), sid: 'miwear.watch.q66gln' },
  { key: 'heart_rate', time: 1797985980, value: '{not json', sid: 'miwear.watch.q66gln' },
  { key: 'heart_rate', time: 0, value: j({ bpm: 70, time: 0 }), sid: 'miwear.watch.q66gln' },
  { key: 'heart_rate', time: 1797986040, value: j({ bpm: 65, time: 1797986040, timezone: 32 }), sid: 'miwear.watch.q66gln', zoneOffset: 0 },
  { key: 'heart_rate', time: 1797986100, value: j({ bpm: 24, time: 1797986100 }), sid: 'miwear.watch.q66gln' },
  { key: 'single_heart_rate', time: 1797985800, value: j({ bpm: 99, time: 1797985800 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
];

// ---------- 静息心率 ----------
const restingHrEntries = [
  { key: 'resting_heart_rate', time: 1797985800, value: j({ bpm: 58, date_time: 1797985800 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'resting_heart_rate', time: 1797990000, value: j({ bpm: 61, date_time: 1797990000 }), sid: 'hlth.gen_mirror.phone', zoneOffset: 28800 },
  { key: 'resting_heart_rate', time: 1797900000, value: j({ bpm: 55, date_time: 1797900000 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'resting_heart_rate', time: 1797903600, value: j({ bpm: 57, date_time: 1797903600 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'resting_heart_rate', time: 1797907200, value: j({ bpm: 200, date_time: 1797907200 }), sid: 'miwear.watch.q66gln' },
  { key: 'resting_heart_rate', time: 1797910800, value: j({ bpm: 29, date_time: 1797910800 }), sid: 'miwear.watch.q66gln' },
];

// ---------- 睡眠 ----------
const sleepEntries = [
  {
    key: 'sleep',
    time: 1797955200,
    value: j({
      bedtime: 1797955200,
      wake_up_time: 1797984000,
      bed_timestamp: 1797953400,
      out_bed_timestamp: 1797984600,
      duration: 420,
      sleep_deep_duration: 90,
      sleep_light_duration: 240,
      sleep_rem_duration: 60,
      sleep_awake_duration: 30,
      sleep_efficiency: 88,
      avg_hrv: 45.36,
      min_hrv: 30,
      max_hrv: 70,
      hrv_analysis_timestamp: 1797980000,
      avg_hr: 58,
      avg_breath_rate: 14.6,
      breath_quality: 82,
      timezone: 32,
      items: [
        { start_time: 1797955200, end_time: 1797958800, state: 2 },
        { start_time: 1797958800, end_time: 1797962400, state: 3 },
        { start_time: 1797962520, end_time: 1797966000, state: 4 },
      ],
    }),
    sid: 'miwear.watch.q66gln',
    zoneOffset: 28800,
  },
  {
    key: 'sleep',
    time: 1797955200,
    value: j({
      bedtime: 1797955200,
      wake_up_time: 1797984000,
      duration: 420,
      avg_hrv: 50.2,
      avg_hr: 60,
      items: [],
    }),
    sid: 'mihlth.xiaomi.fitness.phone',
    zoneOffset: 28800,
  },
  {
    key: 'watch_night_sleep',
    time: 1797872400,
    value: j({
      bedtime: 1797872400,
      wake_up_time: 1797901200,
      duration: 400,
      items: [],
    }),
    sid: 'miwear.watch.q66gln',
    zoneOffset: 28800,
  },
  {
    key: 'sleep',
    time: 1797872400,
    value: j({
      bedtime: 1797872400,
      wake_up_time: 1797901200,
      duration: 400,
      sleep_deep_duration: 80,
      sleep_light_duration: 260,
      sleep_rem_duration: 60,
      sleep_awake_duration: 20,
      avg_hrv: 41.25,
      avg_hr: 55,
      avg_breath_rate: 15.2,
      items: [{ start_time: 1797872400, end_time: 1797876000, state: 3 }],
    }),
    sid: 'mihlth.xiaomi.fitness.phone',
    zoneOffset: 28800,
  },
  { key: 'sleep', time: 1797800000, value: j({ bedtime: 1797800000, wake_up_time: 1797800000 }), sid: 'miwear.watch.q66gln' },
  { key: 'other_sleep', time: 1797800000, value: j({ bedtime: 1797800000, wake_up_time: 1797803600 }), sid: 'miwear.watch.q66gln' },
  { key: 'watch_daytime_sleep', time: 1797810000, value: j({ start_time: 1797810000, end_time: 1797811800, duration: 30, items: [] }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
];

// ---------- 血氧 ----------
const spo2Entries = [
  { key: 'spo2', time: 1797985800, value: j({ spo2: 97, time: 1797985800 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'spo2', time: 1797985860, value: j({ value: 95.4, time: 1797985860 }), sid: 'miwear.watch.q66gln' },
  { key: 'spo2', time: 1797985920, value: j({ spo2: 60, time: 1797985920 }), sid: 'miwear.watch.q66gln' },
  { key: 'spo2', time: 1797985980, value: j({ spo2: 101, time: 1797985980 }), sid: 'miwear.watch.q66gln' },
  { key: 'spo2', time: 1797985800, value: j({ spo2: 98, time: 1797985800 }), sid: 'miwear.watch.q66gln' },
];

// ---------- 压力 ----------
const stressEntries = [
  { key: 'stress', time: 1797985800, value: j({ stress: 35, time: 1797985800 }), sid: 'miwear.watch.q66gln', zoneOffset: 28800 },
  { key: 'stress', time: 1797985800, value: j({ stress: 40, time: 1797985800 }), sid: 'hlth.gen_mirror.phone' },
  { key: 'single_stress', time: 1797985860, value: j({ value: 0, time: 1797985860 }), sid: 'miwear.watch.q66gln' },
  { key: 'single_stress', time: 1797985920, value: j({ score: 255, time: 1797985920 }), sid: 'miwear.watch.q66gln' },
  { key: 'single_stress', time: 1797985980, value: j({ score: 62.7, time: 1797985980 }), sid: 'miwear.watch.q66gln' },
  { key: 'stress', time: 1797986040, value: j({ stress: 20, time: 1797986040 }), sid: 'hlth.gen_mirror.phone' },
  { key: 'stress', time: 1797986040, value: j({ stress: 25, time: 1797986040 }), sid: 'miwear.watch.q66gln' },
];

// ---------- 步数 / 卡路里（小时聚合） ----------
const stepsEntries = [
  { key: 'steps', time: 1797985800, value: j({ steps: 100, time: 1797985800 }), sid: 'wearableA', zoneOffset: 28800 },
  { key: 'steps', time: 1797985900, value: j({ steps: 50, time: 1797985900 }), sid: 'wearableA', zoneOffset: 28800 },
  { key: 'steps', time: 1797985800, value: j({ steps: 60, time: 1797985800 }), sid: 'wearableA', zoneOffset: 28800 },
  { key: 'steps', time: 1797985820, value: j({ steps: 200, time: 1797985820 }), sid: 'wearableB', zoneOffset: 28800 },
  { key: 'steps', time: 1797985840, value: j({ steps: 999, time: 1797985840 }), sid: 'app.phone', zoneOffset: 28800 },
  { key: 'steps', time: 1797987600, value: j({ steps: 300, time: 1797987600 }), sid: 'app.phone', zoneOffset: 0 },
  { key: 'steps', time: 1797987660, value: j({ steps: -5, time: 1797987660 }), sid: 'wearableA', zoneOffset: 28800 },
  { key: 'steps', time: 1797991200, value: j({ step: 120, time: 1797991200 }), sid: 'wearableA', zoneOffset: 28800 },
];

const caloriesEntries = [
  { key: 'calories', time: 1797985800, value: j({ calories: 12.4, time: 1797985800 }), sid: 'wearableA', zoneOffset: 28800 },
  { key: 'calories', time: 1797985900, value: j({ cal: 8, time: 1797985900 }), sid: 'wearableA', zoneOffset: 28800 },
  { key: 'calories', time: 1797987600, value: j({ calorie: 30, time: 1797987600 }), sid: 'app.phone', zoneOffset: 28800 },
];

// ---------- 运动记录 ----------
const sportRecords = [
  {
    key: 'outdoor_running',
    category: 'running',
    time: 1797900000,
    value: j({
      start_time: 1797900000,
      end_time: 1797903600,
      duration: 3600,
      distance: 10000.4,
      calories: 600.6,
      avg_hrm: 150,
      max_hrm: 175,
      min_hrm: 120,
      avg_pace: 360,
      max_speed: 15.24,
      steps: 8000,
      avg_cadence: 170,
      sport_type: 8,
      rise_height: 120.55,
      fall_height: 100.44,
      aerobic_effect: 3.55,
      anaerobic_effect: 1.24,
      recover_time: 24,
      avg_stride: 1.2,
      avg_ground_contact_time: 250,
      hrm_warm_up_duration: 600,
      hrm_fat_burning_duration: 900,
      hrm_aerobic_duration: 1200,
      hrm_anaerobic_duration: 600,
      hrm_extreme_duration: 300,
      zone_offset: 28800,
    }),
    sid: 'miwear.watch.q66gln',
  },
  {
    key: 'running',
    category: 'running',
    time: 1797900002,
    value: j({ start_time: 1797900002, end_time: 1797903602, duration: 3600, distance: 9900 }),
    sid: 'app.phone',
  },
  { key: 'walking', category: 'walking', time: 1797800000, value: j({ start_time: 1797800000 }), sid: 'miwear.watch.q66gln' },
  {
    key: 'indoor_running',
    category: 'running',
    time: 1797810000,
    value: j({
      start_time: 1797810000,
      duration: 1800,
      avg_stride: 95,
      aerobic_effect: 6.5,
      avg_ground_contact_time: 900,
      recovery_time: 200,
      elevation_gain: 20000,
    }),
    sid: 'miwear.watch.q66gln',
  },
];

// ---------- 去重 ----------
const baseSleep = (over) => ({
  startTime: 0,
  endTime: 0,
  inBedStart: 0,
  inBedEnd: 0,
  inBedStartTs: null,
  inBedEndTs: null,
  durationMin: 0,
  deepMin: 0,
  lightMin: 0,
  remMin: 0,
  awakeMin: 0,
  efficiency: 0,
  stages: [],
  avgHrvMs: null,
  minHrvMs: null,
  maxHrvMs: null,
  hrvAnalysisTimeSec: null,
  avgHr: null,
  breathRate: null,
  breathQuality: null,
  tzIn15Min: null,
  tzOffsetMin: null,
  ...over,
});

const dedupeSleepInput = [
  baseSleep({ startTime: 1000, endTime: 4600, inBedStart: 1000, inBedEnd: 4600, durationMin: 60, avgHr: 55 }),
  baseSleep({
    startTime: 1000,
    endTime: 2800,
    inBedStart: 1000,
    inBedEnd: 2800,
    durationMin: 30,
    deepMin: 10,
    lightMin: 20,
    efficiency: 90,
    stages: [{ startTime: 1000, endTime: 2800, stage: 3 }],
    avgHrvMs: 40,
  }),
  baseSleep({
    startTime: 2800,
    endTime: 4600,
    inBedStart: 2800,
    inBedEnd: 4600,
    durationMin: 30,
    deepMin: 5,
    lightMin: 20,
    remMin: 5,
    efficiency: 85,
    stages: [{ startTime: 2800, endTime: 4600, stage: 2 }],
  }),
];

// ---------- 机型 ----------
const sanitizeCases = [
  'miwear.watch.q66gln',
  'MIWEAR.WATCH.Q66GLN',
  'hlth.gen_mirror',
  'mihlth.xiaomi.fitness.phone',
  'miwear.watch.q66gln.phone',
  'miwear.watch.q66gln.app',
  'miwear.watch.q66gln.manually',
  'miwear.watch.' + 'x'.repeat(40),
  '12345',
  'miwear.watch.q66gln.extra',
  'a.b.c',
  'miwear..q66gln',
];

const primarySources = [
  { model: 'miwear.watch.q66gln', status: 0, update_time: 100, create_time: 50 },
  { model: 'miwear.watch.o66cn', status: 1, update_time: 50, create_time: 10 },
  { model: 'hlth.gen_mirror', status: 1, update_time: 999 },
  { model: 'miwear.watch.n66gl', status: 1, update_time: 50, create_time: 20 },
];

const resolveCases = [
  'miwear.watch.q66gln',
  'miwear.watch.q66u',
  'miwear.watch.p65gln',
  'mijia.watch.n62lte',
  'miwear.watch.lteo62',
  'hmpace.watch.v7nfc',
  'hmpace.watch.v6',
  'unknown.vendor.x1',
  'miwear.watch.zz9',
  null,
];

const vectors = {
  source: 'D:/Projects/miband-pulse/packages/core/src/{miclient/parsers.ts,domain/dedupe.ts,miclient/deviceModels.ts}',
  note: '虚构样本，用于 Swift 原生移植逐字段一致性验证',
  normalizeTzOffsetMin,
  heartRate: { entries: heartRateEntries, expected: parsers.parseHeartRateSamples(heartRateEntries) },
  restingHr: { timeZone: TZ, entries: restingHrEntries, expected: parsers.parseRestingHeartRateSamples(restingHrEntries, TZ) },
  sleep: { entries: sleepEntries, expected: parsers.parseSleepSessions(sleepEntries) },
  spo2: { entries: spo2Entries, expected: parsers.parseSpO2Samples(spo2Entries) },
  stress: { entries: stressEntries, expected: parsers.parseStressSamples(stressEntries) },
  steps: { timeZone: TZ, entries: stepsEntries, expected: parsers.parseStepsRecords(stepsEntries, TZ) },
  calories: { timeZone: TZ, entries: caloriesEntries, expected: parsers.parseCaloriesRecords(caloriesEntries, TZ) },
  sport: { records: sportRecords, expected: parsers.parseSportRecords(sportRecords) },
  dedupeSleep: { input: dedupeSleepInput, expected: dedupe.dedupeSleepRecords(dedupeSleepInput) },
  deviceModels: {
    sanitize: sanitizeCases.map((raw) => ({ raw, expected: deviceModels.sanitizeDeviceModel(raw) })),
    primary: { sources: primarySources, expected: deviceModels.parsePrimaryWearableModel(primarySources) },
    resolve: resolveCases.map((raw) => ({ raw, expected: deviceModels.resolveWearableModelName(raw) })),
  },
};

const out = resolve(here, '../Tests/Golden/parser_vectors.json');
writeFileSync(out, JSON.stringify(vectors, null, 2) + '\n', 'utf8');
rmSync(tmp, { recursive: true, force: true });
console.log('wrote', out);
