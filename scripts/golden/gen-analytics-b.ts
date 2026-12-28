// 生成统计内核 B 黄金向量（Sleep / Stress / Fitness / QueryPlanner / DashboardHelpers /
// DailyOverview / Trends）。所有 expected 均由参考实现 miband-pulse 的 core 包现场调用产出。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-analytics-b.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const core: any = await import(pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href);
const dh: any = await import(
  pathToFileURL(resolve(refAbs, 'packages/core/src/analytics/dashboardHelpers.ts')).href
);
const qp: any = await import(
  pathToFileURL(resolve(refAbs, 'packages/core/src/analytics/queryPlanner.ts')).href
);

const required: Record<string, unknown> = {
  computeDailyOverview: core.computeDailyOverview,
  buildDailyOverview: core.buildDailyOverview,
  computeTrends: core.computeTrends,
  buildTrends: core.buildTrends,
  calculateSleepNeed: core.calculateSleepNeed,
  evaluateBreathStatus: core.evaluateBreathStatus,
  calculateSleepRegularity: core.calculateSleepRegularity,
  calculateOvernightHrDip: core.calculateOvernightHrDip,
  calculateSleepAnalysis: core.calculateSleepAnalysis,
  clipOverlappingDurationMin: core.clipOverlappingDurationMin,
  classifyStressLevel: core.classifyStressLevel,
  deriveAutonomicStressSamples: core.deriveAutonomicStressSamples,
  calculateDailyStress: core.calculateDailyStress,
  downsampleStress: core.downsampleStress,
  resolveDailyStress: core.resolveDailyStress,
  calculateStressHrvCorrelation: core.calculateStressHrvCorrelation,
  aggregateVo2MaxEwma: core.aggregateVo2MaxEwma,
  evaluateWorkoutVo2Detailed: core.evaluateWorkoutVo2Detailed,
  estimateWorkoutVo2Max: core.estimateWorkoutVo2Max,
  calculateCardioFitness: core.calculateCardioFitness,
  buildCardioFitnessSeries: core.buildCardioFitnessSeries,
  isHillyForVo2: core.isHillyForVo2,
  runningOxygenCostCoef: core.runningOxygenCostCoef,
  shiftIsoDate: core.shiftIsoDate,
  planDailyQueryWindow: qp.planDailyQueryWindow,
  planTrendsQueryWindow: qp.planTrendsQueryWindow,
  mergeMissingHrMaps: qp.mergeMissingHrMaps,
  assembleDailySpo2FromBatch: qp.assembleDailySpo2FromBatch,
  assembleTrendsSpo2FromBatch: qp.assembleTrendsSpo2FromBatch,
  isPartialDayForHr: dh.isPartialDayForHr,
  getPrimaryOvernightEpisode: dh.getPrimaryOvernightEpisode,
  buildPrimaryOvernightMap: dh.buildPrimaryOvernightMap,
  getEpisodeWindow: dh.getEpisodeWindow,
  mergeEpisodeStages: dh.mergeEpisodeStages,
  extractHrvFromPrimaryEpisode: dh.extractHrvFromPrimaryEpisode,
  getOvernightEpisodeAvgHr: dh.getOvernightEpisodeAvgHr,
  groupSleepRowsByDate: dh.groupSleepRowsByDate,
  extractSleepIntervalsForDate: dh.extractSleepIntervalsForDate,
  extractSleepEnvelopeIntervalsForDate: dh.extractSleepEnvelopeIntervalsForDate,
  sliceSpO2ByTimestampRange: dh.sliceSpO2ByTimestampRange,
  meanValidRhr: dh.meanValidRhr,
  findMissingRhrDateSpans: dh.findMissingRhrDateSpans,
  averageSpo2: dh.averageSpo2,
  medianRecoverySpo2: dh.medianRecoverySpo2,
  resolveRestingHr: dh.resolveRestingHr,
  downsampleHr: dh.downsampleHr,
  resolveActiveCalories: dh.resolveActiveCalories,
  summarizeWorkoutSpO2: dh.summarizeWorkoutSpO2,
  resolveActiveWeatherLocationKey: dh.resolveActiveWeatherLocationKey,
  scopeWorkoutsWeatherToProfile: dh.scopeWorkoutsWeatherToProfile,
  attachWorkoutVo2Estimates: dh.attachWorkoutVo2Estimates,
  extractEpisodeTzOffsetMin: dh.extractEpisodeTzOffsetMin,
  collectDailyTzOffsets: dh.collectDailyTzOffsets,
  extractOvernightBreathRate: dh.extractOvernightBreathRate,
  dedupeWorkoutRows: dh.dedupeWorkoutRows,
};
for (const [name, fn] of Object.entries(required)) {
  if (typeof fn !== 'function') {
    throw new Error(`mihealth-golden: 无法从 ${refAbs} 加载 ${name}（MIHEALTH_REF=${ref}）`);
  }
}

type Dict = Record<string, any>;
const fixture: Dict = {};

/**
 * JSON 安全的输入副本：NaN/±Infinity 序列化为字符串 "NaN"/"Infinity"/"-Infinity"，
 * undefined 对象属性省略（等价 Swift nil）。
 */
const safe = (v: unknown): any => {
  if (typeof v === 'number') {
    if (Number.isNaN(v)) return 'NaN';
    if (v === Infinity) return 'Infinity';
    if (v === -Infinity) return '-Infinity';
    return v;
  }
  if (Array.isArray(v)) return v.map(safe);
  if (v instanceof Map) {
    const o: Dict = {};
    for (const [k, val] of v.entries()) o[String(k)] = safe(val);
    return o;
  }
  if (v && typeof v === 'object') {
    const o: Dict = {};
    for (const [k, val] of Object.entries(v as Dict)) {
      if (val !== undefined) o[k] = safe(val);
    }
    return o;
  }
  return v;
};

/** 构造睡眠行（与参考 StoredSleepRow 对齐：SleepSession 字段 + date）。 */
const sleepRow = (over: Dict = {}): Dict => ({
  startTime: 1750000000,
  endTime: 1750028800,
  inBedStart: 1750000000,
  inBedEnd: 1750028800,
  inBedStartTs: null,
  inBedEndTs: null,
  durationMin: 480,
  deepMin: 110,
  lightMin: 250,
  remMin: 100,
  awakeMin: 20,
  efficiency: 96,
  stages: [],
  avgHrvMs: null,
  minHrvMs: null,
  maxHrvMs: null,
  hrvAnalysisTimeSec: null,
  avgHr: null,
  breathRate: null,
  breathQuality: null,
  tzIn15Min: 32,
  tzOffsetMin: 480,
  date: '2026-06-15',
  ...over,
});

/** 构造运动行（StoredWorkoutRow = WorkoutRecord & { date }）。 */
const workoutRow = (over: Dict = {}): Dict => ({
  startTime: 1750000000,
  endTime: 1750001800,
  sportKey: 'outdoor_running',
  category: 'running',
  sportType: 1,
  durationSec: 1800,
  distanceM: 5000,
  calories: 320,
  avgHr: 150,
  maxHr: 172,
  minHr: 110,
  avgPaceSecPerKm: 360,
  maxSpeedKmh: 13.5,
  steps: 5200,
  avgCadence: 170,
  zonesSec: { warmup: 120, fatBurn: 300, aerobic: 900, anaerobic: 420, extreme: 60 },
  elevationGainM: null,
  elevationLossM: null,
  aerobicEffect: 3.4,
  anaerobicEffect: 1.1,
  recoveryTimeHours: 24,
  avgStrideCm: 110,
  avgGroundContactMs: 240,
  tzOffsetMin: 480,
  weatherTempC: null,
  weatherHumidityPct: null,
  weatherDewPointC: null,
  weatherCityId: null,
  date: '2026-06-15',
  ...over,
});

/** 构造 HR 样本。 */
const hr = (timestamp: number, bpm: number, over: Dict = {}): Dict => ({
  timestamp,
  bpm,
  source: 'band',
  tzOffsetMin: 480,
  ...over,
});

/** 构造 SpO2 样本。 */
const spo2 = (timestamp: number, value: number): Dict => ({ timestamp, value, tzOffsetMin: 480 });

/** 构造预测压力样本。 */
const stress = (timestamp: number, value: number, source = 'device'): Dict => ({
  timestamp,
  value,
  source,
  tzOffsetMin: 480,
});

const defaultProfile = (over: Dict = {}): Dict => ({
  age: 35,
  sex: 'male',
  customMaxHr: null,
  heightCm: 175,
  weightKg: 70,
  baseSleepNeedMin: 450,
  stepGoal: 8000,
  syncIntervalMinutes: 60,
  language: 'zh-CN',
  stressSource: 'autonomic',
  weatherHeatAdjust: false,
  weatherLat: null,
  weatherLon: null,
  weatherTzOffsetMin: null,
  ...over,
});

const TZ = 'Asia/Shanghai';
const END = '2026-06-15';
const shift = (d: string, n: number) => core.shiftIsoDate(d, n);
const fixedNowSec = Math.floor(Date.UTC(2026, 5, 15, 2, 30, 0) / 1000); // 2026-06-15 10:30 Asia/Shanghai

// ---------- 1) calculateSleepNeed ----------
{
  const cases = [
    { name: 'base_only', baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'debt_40pct_capped_90', baseNeedMin: 450, priorSleepDeficitMin: 300, priorStrainPct: 0 },
    { name: 'debt_round_half_up', baseNeedMin: 450, priorSleepDeficitMin: 63, priorStrainPct: 0 },
    { name: 'strain_above_40', baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 80 },
    { name: 'strain_capped_45', baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 100 },
    { name: 'debt_and_strain', baseNeedMin: 480, priorSleepDeficitMin: 120, priorStrainPct: 70 },
    { name: 'strain_below_40_zero', baseNeedMin: 420, priorSleepDeficitMin: 0, priorStrainPct: 40 },
  ];
  fixture.calculateSleepNeed = cases.map((c) => ({
    name: c.name,
    input: safe({ baseNeedMin: c.baseNeedMin, priorSleepDeficitMin: c.priorSleepDeficitMin, priorStrainPct: c.priorStrainPct }),
    expected: core.calculateSleepNeed(c.baseNeedMin, c.priorSleepDeficitMin, c.priorStrainPct),
  }));
  console.log(`calculateSleepNeed: ${fixture.calculateSleepNeed.length}`);
}

// ---------- 2) evaluateBreathStatus ----------
{
  const base7 = [14, 15, 14, 16, 15, 14, 15];
  const cases = [
    { name: 'both_null', breathRate: null, breathQuality: null, baselineBreathRates: [] },
    { name: 'low_below_10', breathRate: 9.5, breathQuality: 85, baselineBreathRates: base7 },
    { name: 'elevated_absolute_21', breathRate: 21, breathQuality: 80, baselineBreathRates: base7 },
    { name: 'normal_14', breathRate: 14, breathQuality: 85, baselineBreathRates: base7 },
    { name: 'watch_quality_lt_70', breathRate: 15, breathQuality: 65, baselineBreathRates: base7 },
    { name: 'watch_absolute_20', breathRate: 20, breathQuality: 85, baselineBreathRates: base7 },
    { name: 'watch_personal_z', breathRate: 18.5, breathQuality: 85, baselineBreathRates: base7 },
    { name: 'elevated_personal_z', breathRate: 19.5, breathQuality: 85, baselineBreathRates: base7 },
    { name: 'baseline_3_days_only', breathRate: 19, breathQuality: 85, baselineBreathRates: [14, 15, 14] },
    { name: 'quality_only', breathRate: null, breathQuality: 75, baselineBreathRates: [] },
  ];
  fixture.evaluateBreathStatus = cases.map((c) => ({
    name: c.name,
    input: safe({ breathRate: c.breathRate, breathQuality: c.breathQuality, baselineBreathRates: c.baselineBreathRates }),
    expected: core.evaluateBreathStatus(c.breathRate, c.breathQuality, c.baselineBreathRates),
  }));
  console.log(`evaluateBreathStatus: ${fixture.evaluateBreathStatus.length}`);
}

// ---------- 3) calculateSleepRegularity ----------
{
  const mkNight = (date: string, startTime: number, endTime: number, tzOffsetMin: number | null = 480) => ({
    date,
    startTime,
    endTime,
    tzOffsetMin,
  });
  const dayBase = Math.floor(Date.UTC(2026, 5, 1, 0, 0, 0) / 1000); // 2026-06-01 00:00 UTC
  // Build 7 nights: bedtime local ~23:00 (+480 -> UTC 15:00), wake local ~07:00 (UTC 23:00).
  const nights: Dict[] = [];
  for (let i = 0; i < 7; i++) {
    const date = shift('2026-06-07', i); // wake dates Jun 7..Jun 13
    const bedOffsetMin = i % 2 === 0 ? -45 : 40;
    const wakeOffsetMin = i % 2 === 0 ? 30 : -25;
    const bedUtc = dayBase + i * 86400 + 15 * 3600 + bedOffsetMin * 60;
    const wakeUtc = dayBase + i * 86400 + 23 * 3600 + wakeOffsetMin * 60;
    nights.push(mkNight(date, bedUtc, wakeUtc, 480));
  }
  const cases: Array<{ name: string; nights: Dict[]; timeZone: string }> = [
    { name: 'seven_nights_consistent_moderate', nights, timeZone: TZ },
    { name: 'too_few_three', nights: nights.slice(0, 3), timeZone: TZ },
    {
      name: 'irregular_wide_spread',
      nights: nights.map((n, i) => ({
        ...n,
        startTime: n.startTime + (i - 3) * 3600 * 2,
        endTime: n.endTime + (i - 3) * 3600,
      })),
      timeZone: TZ,
    },
    {
      name: 'weekend_shift_social_jetlag',
      nights: nights.map((n, i) => (i % 7 === 5 || i % 7 === 6 ? { ...n, startTime: n.startTime + 5400, endTime: n.endTime + 5400 } : n)),
      timeZone: TZ,
    },
    {
      name: 'fallback_timezone_no_offset',
      nights: nights.map((n) => ({ ...n, tzOffsetMin: null })),
      timeZone: TZ,
    },
    {
      name: 'invalid_rows_filtered',
      nights: [...nights.slice(0, 4), mkNight('2026-06-14', 100, 50, 480), mkNight('2026-06-14', 200, 200, 480)],
      timeZone: TZ,
    },
    {
      name: 'more_than_14_takes_last_14',
      nights: Array.from({ length: 16 }, (_, i) => {
        const date = shift('2026-05-25', i);
        return mkNight(date, dayBase + i * 86400 + 15 * 3600 + (i % 3) * 600, dayBase + i * 86400 + 23 * 3600, 480);
      }),
      timeZone: TZ,
    },
  ];
  fixture.calculateSleepRegularity = cases.map((c) => ({
    name: c.name,
    input: safe({ overnightNights: c.nights, timeZone: c.timeZone }),
    expected: core.calculateSleepRegularity(c.nights, c.timeZone),
  }));
  console.log(`calculateSleepRegularity: ${fixture.calculateSleepRegularity.length}`);
}

// ---------- 4) calculateOvernightHrDip ----------
{
  const start = Math.floor(Date.UTC(2026, 5, 14, 15, 0, 0) / 1000); // local 23:00 +480
  const buildSamples = (bpmAt: (i: number, ts: number) => number | null, stepSec = 300, h = 8) => {
    const out: Dict[] = [];
    const end = start + h * 3600;
    for (let ts = start + stepSec; ts < end; ts += stepSec) {
      const bpm = bpmAt(Math.floor((ts - start) / stepSec), ts);
      if (bpm != null) out.push(hr(ts, bpm));
    }
    return out;
  };
  const earlyCurve = (i: number) => {
    const frac = i / 96;
    const base = 58 + 10 * Math.abs(frac - 0.2) * 2;
    return Math.round(base + (i % 5) - 2);
  };
  const lateCurve = (i: number) => {
    const frac = i / 96;
    const base = 58 + 10 * Math.abs(frac - 0.85) * 2;
    return Math.round(base + (i % 5) - 2);
  };
  const spikyCurve = (i: number) => {
    // Single-sample dip in early half should be smoothed away by 3-bin median.
    if (i === 10) return 42;
    return i % 10 === 0 ? 62 : 66 + (i % 4);
  };
  const cases: Array<{ name: string; hrSamples: Dict[]; sleepStartSec: number; sleepEndSec: number }> = [
    { name: 'short_window_lt_3h', hrSamples: buildSamples(earlyCurve), sleepStartSec: start, sleepEndSec: start + 2 * 3600 },
    { name: 'early_nadir', hrSamples: buildSamples(earlyCurve), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
    { name: 'late_nadir', hrSamples: buildSamples(lateCurve), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
    { name: 'mid_nadir', hrSamples: buildSamples((i) => 60 + Math.round(6 * Math.abs(i / 96 - 0.62) * 2)), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
    { name: 'too_few_samples', hrSamples: buildSamples(earlyCurve, 3600, 4), sleepStartSec: start, sleepEndSec: start + 4 * 3600 },
    { name: 'sparse_30min_cadence_single_sample_bins', hrSamples: buildSamples(earlyCurve, 1800, 8), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
    { name: 'second_half_missing_coverage', hrSamples: buildSamples(earlyCurve).filter((s) => s.timestamp < start + 4 * 3600), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
    { name: 'spike_smoothed_out', hrSamples: buildSamples(spikyCurve), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
    { name: 'invalid_bpm_filtered', hrSamples: buildSamples((i) => (i % 7 === 0 ? 250 : earlyCurve(i))), sleepStartSec: start, sleepEndSec: start + 8 * 3600 },
  ];
  fixture.calculateOvernightHrDip = cases.map((c) => ({
    name: c.name,
    input: safe({ hrSamples: c.hrSamples, sleepStartSec: c.sleepStartSec, sleepEndSec: c.sleepEndSec }),
    expected: core.calculateOvernightHrDip(c.hrSamples, c.sleepStartSec, c.sleepEndSec),
  }));
  console.log(`calculateOvernightHrDip: ${fixture.calculateOvernightHrDip.length}`);
}

// ---------- 5) calculateSleepAnalysis ----------
{
  const base = Math.floor(Date.UTC(2026, 5, 14, 15, 0, 0) / 1000); // local 23:00 Jun 14 (+480)
  const day = '2026-06-15';
  const stagesFor = (start: number, deep: number, light: number, rem: number, awake: number): Dict[] => {
    const out: Dict[] = [];
    let t = start;
    const push = (mins: number, stage: number) => {
      if (mins <= 0) return;
      out.push({ startTime: t, endTime: t + mins * 60, stage });
      t += mins * 60;
    };
    push(light, 2);
    push(deep, 3);
    push(rem, 4);
    push(awake, 5);
    push(light, 2);
    return out;
  };
  const fullNight = sleepRow({
    startTime: base,
    endTime: base + 480 * 60,
    inBedStart: base,
    inBedEnd: base + 480 * 60,
    inBedStartTs: base - 15 * 60,
    inBedEndTs: base + 495 * 60,
    durationMin: 480,
    deepMin: 105,
    lightMin: 265,
    remMin: 90,
    awakeMin: 20,
    efficiency: 96,
    stages: stagesFor(base, 105, 265, 90, 20),
    avgHrvMs: 62,
    minHrvMs: 45,
    maxHrvMs: 80,
    avgHr: 56,
    breathRate: 14.5,
    breathQuality: 86,
    date: day,
  });
  // Split overnight: 160m + 30m gap + 270m
  const splitA = sleepRow({
    startTime: base,
    endTime: base + 160 * 60,
    inBedStart: base,
    inBedEnd: base + 160 * 60,
    durationMin: 160,
    deepMin: 45,
    lightMin: 90,
    remMin: 15,
    awakeMin: 10,
    efficiency: 94,
    stages: stagesFor(base, 45, 90, 15, 10),
    avgHrvMs: 60,
    date: day,
  });
  const splitB = sleepRow({
    startTime: base + 190 * 60,
    endTime: base + 460 * 60,
    inBedStart: base + 190 * 60,
    inBedEnd: base + 460 * 60,
    durationMin: 270,
    deepMin: 60,
    lightMin: 150,
    remMin: 50,
    awakeMin: 10,
    efficiency: 96,
    stages: stagesFor(base + 190 * 60, 60, 150, 50, 10),
    date: day,
  });
  // Nap only (45m)
  const nap = sleepRow({
    startTime: base + 600 * 60,
    endTime: base + 645 * 60,
    inBedStart: base + 600 * 60,
    inBedEnd: base + 645 * 60,
    durationMin: 45,
    deepMin: 5,
    lightMin: 35,
    remMin: 5,
    awakeMin: 0,
    efficiency: 97,
    stages: stagesFor(base + 600 * 60, 5, 35, 5, 0),
    tzOffsetMin: 480,
    date: day,
  });
  // Overnight without stages payload (mins only)
  const unstaged = sleepRow({
    startTime: base,
    endTime: base + 420 * 60,
    inBedStart: base,
    inBedEnd: base + 420 * 60,
    durationMin: 420,
    deepMin: 90,
    lightMin: 240,
    remMin: 80,
    awakeMin: 10,
    efficiency: 98,
    stages: [],
    breathRate: 13,
    breathQuality: 90,
    date: day,
  });
  // Duplicate overlapping streams (dedupe path)
  const dupA = sleepRow({
    startTime: base,
    endTime: base + 400 * 60,
    inBedStart: base,
    inBedEnd: base + 400 * 60,
    durationMin: 400,
    deepMin: 80,
    lightMin: 240,
    remMin: 70,
    awakeMin: 10,
    efficiency: 97,
    stages: stagesFor(base, 80, 240, 70, 10),
    avgHrvMs: null,
    hrvAnalysisTimeSec: null,
    date: day,
  });
  const dupB = sleepRow({
    startTime: base + 10 * 60,
    endTime: base + 405 * 60,
    inBedStart: base + 10 * 60,
    inBedEnd: base + 405 * 60,
    durationMin: 395,
    deepMin: 0,
    lightMin: 0,
    remMin: 0,
    awakeMin: 0,
    efficiency: 0,
    stages: [],
    avgHrvMs: 58,
    minHrvMs: 40,
    maxHrvMs: 75,
    avgHr: 57,
    date: day,
  });
  const cases: Array<{ name: string; sessions: Dict[]; baseNeedMin: number; priorSleepDeficitMin: number; priorStrainPct: number }> = [
    { name: 'full_night', sessions: [fullNight], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'full_night_with_debt_and_strain', sessions: [fullNight], baseNeedMin: 450, priorSleepDeficitMin: 60, priorStrainPct: 80 },
    { name: 'empty', sessions: [], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'split_overnight', sessions: [splitA, splitB], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'overnight_plus_nap', sessions: [fullNight, nap], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'nap_only', sessions: [nap], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'stages_missing', sessions: [unstaged], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    { name: 'duplicate_overlapping_streams', sessions: [dupA, dupB], baseNeedMin: 450, priorSleepDeficitMin: 0, priorStrainPct: 0 },
    {
      name: 'long_sol_and_many_awakenings',
      sessions: [
        sleepRow({
          ...fullNight,
          inBedStartTs: base - 120 * 60,
          durationMin: 400,
          deepMin: 40,
          lightMin: 260,
          remMin: 60,
          awakeMin: 40,
          efficiency: 82,
          stages: stagesFor(base, 40, 260, 60, 40).concat([
            { startTime: base + 400 * 60, endTime: base + 415 * 60, stage: 5 },
            { startTime: base + 415 * 60, endTime: base + 460 * 60, stage: 2 },
          ]),
          endTime: base + 460 * 60,
          inBedEnd: base + 460 * 60,
        }),
      ],
      baseNeedMin: 450,
      priorSleepDeficitMin: 0,
      priorStrainPct: 0,
    },
  ];
  fixture.calculateSleepAnalysis = cases.map((c) => ({
    name: c.name,
    input: safe({
      sessions: c.sessions,
      baseNeedMin: c.baseNeedMin,
      priorSleepDeficitMin: c.priorSleepDeficitMin,
      priorStrainPct: c.priorStrainPct,
    }),
    expected: core.calculateSleepAnalysis(c.sessions, c.baseNeedMin, c.priorSleepDeficitMin, c.priorStrainPct),
  }));
  console.log(`calculateSleepAnalysis: ${fixture.calculateSleepAnalysis.length}`);
}

// ---------- 6) clipOverlappingDurationMin ----------
{
  const base = 1750000000;
  const cases = [
    { name: 'single', rows: [sleepRow({ startTime: base, endTime: base + 480 * 60, durationMin: 480 })] },
    {
      name: 'overlapping_clipped',
      rows: [
        sleepRow({ startTime: base, endTime: base + 480 * 60, durationMin: 480 }),
        sleepRow({ startTime: base + 60 * 60, endTime: base + 540 * 60, durationMin: 480 }),
      ],
    },
    { name: 'disjoint_sum', rows: [sleepRow({ startTime: base, endTime: base + 100 * 60, durationMin: 100 }), sleepRow({ startTime: base + 3600 * 5, endTime: base + 3600 * 5 + 200 * 60, durationMin: 200 })] },
    { name: 'empty', rows: [] },
  ];
  fixture.clipOverlappingDurationMin = cases.map((c) => ({
    name: c.name,
    input: safe({ rows: c.rows }),
    expected: core.clipOverlappingDurationMin(c.rows),
  }));
  console.log(`clipOverlappingDurationMin: ${fixture.clipOverlappingDurationMin.length}`);
}

// ---------- 7) classifyStressLevel ----------
{
  const cases = [1, 29, 30, 59, 60, 79, 80, 100].map((score) => ({
    name: `score_${score}`,
    score,
  }));
  fixture.classifyStressLevel = cases.map((c) => ({
    name: c.name,
    input: safe({ score: c.score }),
    expected: core.classifyStressLevel(c.score),
  }));
  console.log(`classifyStressLevel: ${fixture.classifyStressLevel.length}`);
}

// ---------- 8) deriveAutonomicStressSamples ----------
{
  const t0 = Math.floor(Date.UTC(2026, 5, 15, 0, 0, 0) / 1000); // 08:00 local (+480)
  const mkHr = (count: number, stepSec: number, bpmAt: (i: number) => number, start = t0) => {
    const out: Dict[] = [];
    for (let i = 0; i < count; i++) out.push(hr(start + i * stepSec, bpmAt(i)));
    return out;
  };
  const steady = mkHr(48, 300, (i) => 62 + (i % 4));
  const calmBase = {
    baselineRhrBpm: 55,
    age: 35,
    customMaxHr: null,
  };
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'invalid_rhr_null', input: { hrSamples: steady, baselineRhrBpm: null, age: 35 } },
    { name: 'invalid_rhr_low', input: { hrSamples: steady, baselineRhrBpm: 20, age: 35 } },
    { name: 'too_few_samples', input: { ...calmBase, hrSamples: steady.slice(0, 2) } },
    { name: 'steady_calm_15min_bins', input: { ...calmBase, hrSamples: steady } },
    { name: 'elevated_day_stress', input: { ...calmBase, hrSamples: mkHr(48, 300, (i) => 88 + (i % 6)) } },
    { name: 'sparse_30min_cadence', input: { ...calmBase, hrSamples: mkHr(24, 1800, (i) => 70 + (i % 5)) } },
    { name: 'very_sparse_60min_cadence', input: { ...calmBase, hrSamples: mkHr(12, 3600, (i) => 75 + (i % 4)) } },
    {
      name: 'sleep_interval_excluded',
      input: {
        ...calmBase,
        hrSamples: steady,
        sleepIntervals: [{ startTime: t0, endTime: t0 + 4 * 3600 }],
      },
    },
    {
      name: 'workout_excluded_with_epoc',
      input: {
        ...calmBase,
        hrSamples: mkHr(48, 300, (i) => (i >= 10 && i < 16 ? 150 : 64 + (i % 4))),
        workouts: [{ startTime: t0 + 10 * 300, endTime: t0 + 16 * 300 }],
      },
    },
    {
      name: 'unlogged_exercise_steps_filtered',
      input: {
        ...calmBase,
        hrSamples: mkHr(48, 300, (i) => (i >= 12 && i < 18 ? 140 + (i % 5) : 64 + (i % 4))),
        hourlySteps: [
          { ts: Math.floor((t0 + 12 * 300) / 3600) * 3600, steps: 3500 },
        ],
      },
    },
    {
      name: 'walking_step_lift_compensation',
      input: {
        ...calmBase,
        hrSamples: mkHr(48, 300, (i) => 76 + (i % 4)),
        hourlySteps: [{ ts: Math.floor((t0 + 10 * 300) / 3600) * 3600, steps: 900 }],
      },
    },
    { name: 'custom_max_hr', input: { baselineRhrBpm: 55, age: 35, customMaxHr: 200, hrSamples: steady } },
  ];
  fixture.deriveAutonomicStressSamples = cases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.deriveAutonomicStressSamples(c.input),
  }));
  console.log(`deriveAutonomicStressSamples: ${fixture.deriveAutonomicStressSamples.length}`);
}

// ---------- 9) calculateDailyStress ----------
{
  const t0 = Math.floor(Date.UTC(2026, 5, 15, 0, 0, 0) / 1000);
  const mk = (count: number, stepSec: number, valueAt: (i: number) => number, start = t0) => {
    const out: Dict[] = [];
    for (let i = 0; i < count; i++) out.push(stress(start + i * stepSec, valueAt(i)));
    return out;
  };
  const mixed = mk(36, 300, (i) => [25, 35, 45, 55, 65, 72, 85, 95][i % 8]);
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'empty', input: { samples: [], sleepIntervals: [], options: {} } },
    { name: 'single_sample', input: { samples: [stress(t0, 50)], sleepIntervals: [], options: {} } },
    { name: 'mixed_zones_default_cadence', input: { samples: mixed, sleepIntervals: [], options: {} } },
    {
      name: 'mixed_zones_nominal_step_15',
      input: { samples: mixed, sleepIntervals: [], options: { source: 'autonomic', nominalStepMin: 15 } },
    },
    {
      name: 'sleep_excluded',
      input: {
        samples: mk(24, 300, (i) => 30 + i),
        sleepIntervals: [{ startTime: t0, endTime: t0 + 2 * 3600 }],
        options: {},
      },
    },
    {
      name: 'sleep_only_falls_back_to_all',
      input: {
        samples: mk(3, 300, () => 40),
        sleepIntervals: [{ startTime: t0, endTime: t0 + 10 * 3600 }],
        options: {},
      },
    },
    { name: 'long_gap_splits_cadence', input: { samples: mk(6, 300, (i) => 50 + i).concat(mk(6, 300, (i) => 70 + i, t0 + 6 * 3600)), sleepIntervals: [], options: {} } },
    { name: 'invalid_values_filtered', input: { samples: [stress(t0, 0), stress(t0 + 300, 150), ...mk(5, 300, (i) => 50 + i, t0 + 600)], sleepIntervals: [], options: {} } },
    { name: 'source_device_explicit', input: { samples: mixed, sleepIntervals: [], options: { source: 'device' } } },
  ];
  fixture.calculateDailyStress = cases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.calculateDailyStress(c.input.samples, c.input.sleepIntervals, c.input.options),
  }));
  console.log(`calculateDailyStress: ${fixture.calculateDailyStress.length}`);
}

// ---------- 10) downsampleStress ----------
{
  const t0 = Math.floor(Date.UTC(2026, 5, 15, 0, 0, 0) / 1000);
  const many = Array.from({ length: 260 }, (_, i) => stress(t0 + i * 60, 20 + ((i * 7) % 70)));
  const few = Array.from({ length: 20 }, (_, i) => stress(t0 + i * 300, 30 + i));
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'no_downsample', input: { samples: few, maxPoints: 180, sleepIntervals: [] } },
    { name: 'downsample_260_to_180', input: { samples: many, maxPoints: 180, sleepIntervals: [] } },
    { name: 'downsample_custom_50', input: { samples: many, maxPoints: 50, sleepIntervals: [] } },
    { name: 'sleep_excluded', input: { samples: many, maxPoints: 40, sleepIntervals: [{ startTime: t0, endTime: t0 + 3 * 3600 }] } },
    { name: 'empty', input: { samples: [], maxPoints: 180, sleepIntervals: [] } },
  ];
  fixture.downsampleStress = cases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.downsampleStress(c.input.samples, c.input.maxPoints, c.input.sleepIntervals),
  }));
  console.log(`downsampleStress: ${fixture.downsampleStress.length}`);
}

// ---------- 11) resolveDailyStress ----------
{
  const t0 = Math.floor(Date.UTC(2026, 5, 15, 0, 0, 0) / 1000);
  const hrSamples = Array.from({ length: 48 }, (_, i) => hr(t0 + i * 300, 64 + (i % 6)));
  const deviceSamples = Array.from({ length: 24 }, (_, i) => stress(t0 + i * 300, 35 + ((i * 5) % 50)));
  const base = {
    deviceSamples,
    sleepIntervals: [],
    sleepEnvelopes: [],
    hrSamples,
    baselineRhrBpm: 55,
    age: 35,
    customMaxHr: null,
    workouts: [],
    hourlySteps: [],
  };
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'autonomic_default', input: { ...base, preference: undefined } },
    { name: 'autonomic_explicit', input: { ...base, preference: 'autonomic' } },
    { name: 'device_preference', input: { ...base, preference: 'device' } },
    { name: 'autonomic_fallback_to_device_when_sparse', input: { ...base, preference: 'autonomic', hrSamples: hrSamples.slice(0, 2) } },
    { name: 'device_sleep_filter', input: { ...base, preference: 'device', sleepIntervals: [{ startTime: t0, endTime: t0 + 3600 * 2 }] } },
  ];
  fixture.resolveDailyStress = cases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.resolveDailyStress(c.input),
  }));
  console.log(`resolveDailyStress: ${fixture.resolveDailyStress.length}`);
}

// ---------- 12) calculateStressHrvCorrelation ----------
{
  const mkDays = (stressVals: number[], hrvVals: number[], startDate = '2026-06-01'): Dict[] =>
    stressVals.map((s, i) => ({
      date: shift(startDate, i),
      stressAvg: s,
      hrvMs: i < hrvVals.length ? hrvVals[i] : null,
    }));
  const highContrast = mkDays(
    [30, 32, 35, 70, 72, 75, 78, 80, 30, 32, 70, 75],
    [70, 68, 72, 55, 52, 50, 53, 54, 69, 71, 56, 52],
  );
  const lowContrast = mkDays(
    [50, 52, 51, 53, 50, 52],
    [60, 61, 60, 61, 60, 61],
  );
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'insufficient_pairs', input: { days: highContrast.slice(0, 5) } },
    { name: 'high_contrast_45_split', input: { days: highContrast } },
    { name: 'low_contrast_returns_null', input: { days: lowContrast.concat(mkDays([48, 49, 51], [60, 61, 60], '2026-06-07')) } },
    {
      name: 'median_threshold_fallback',
      input: {
        days: mkDays(
          [10, 12, 14, 16, 18, 20, 22, 24, 26, 28],
          [50, 51, 52, 50, 49, 48, 47, 46, 45, 44],
        ),
      },
    },
    {
      name: 'unpaired_missing_hrv_breaks_chain',
      input: {
        days: mkDays(
          [30, 32, 70, 72, 30, 70, 71, 33, 34, 72],
          [70, 68, null, 52, 50, 53, 54, 69, 71, 56],
        ),
      },
    },
    { name: 'empty', input: { days: [] } },
  ];
  fixture.calculateStressHrvCorrelation = cases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.calculateStressHrvCorrelation(c.input.days),
  }));
  console.log(`calculateStressHrvCorrelation: ${fixture.calculateStressHrvCorrelation.length}`);
}

// ---------- 13) aggregateVo2MaxEwma / runningOxygenCostCoef / isHillyForVo2 ----------
{
  const cases = [
    { name: 'empty', values: [] },
    { name: 'single', values: [42.5] },
    { name: 'two_mean_anchor', values: [40, 46] },
    { name: 'step_clamped_up', values: [40, 41, 60, 60] },
    { name: 'step_clamped_down', values: [50, 51, 30, 30] },
    { name: 'progressive_gain', values: [40, 41, 42, 43, 44.5, 46, 47.2, 48.9, 49.5, 51] },
  ];
  fixture.aggregateVo2MaxEwma = cases.map((c) => ({
    name: c.name,
    input: safe({ values: c.values }),
    expected: core.aggregateVo2MaxEwma(c.values),
  }));
  console.log(`aggregateVo2MaxEwma: ${fixture.aggregateVo2MaxEwma.length}`);

  const speeds = [60, 90, 100, 120, 133.9, 134, 150, 200, 350];
  fixture.runningOxygenCostCoef = speeds.map((s) => ({
    name: `speed_${s}`,
    input: safe({ speedMPerMin: s }),
    expected: core.runningOxygenCostCoef(s),
  }));
  console.log(`runningOxygenCostCoef: ${fixture.runningOxygenCostCoef.length}`);

  const hillyCases: Array<{ name: string; input: Dict }> = [
    { name: 'no_distance', input: { distanceM: null, elevationGainM: 60, elevationLossM: 50, mode: 'running' } },
    { name: 'no_elevation_fields', input: { distanceM: 5000, elevationGainM: null, elevationLossM: null, mode: 'running' } },
    { name: 'flat_noise_under_threshold', input: { distanceM: 5000, elevationGainM: 40, elevationLossM: 35, mode: 'running' } },
    { name: 'hilly_running_gain', input: { distanceM: 5000, elevationGainM: 160, elevationLossM: 150, mode: 'running' } },
    { name: 'hilly_walking_loss', input: { distanceM: 2000, elevationGainM: 30, elevationLossM: 60, mode: 'walking' } },
    { name: 'net_grade_one_way_climb', input: { distanceM: 3000, elevationGainM: 120, elevationLossM: 20, mode: 'running' } },
    { name: 'gps_spike_gt_distance_ignored', input: { distanceM: 2000, elevationGainM: 5000, elevationLossM: 10, mode: 'running' } },
    { name: 'negative_elevation_ignored', input: { distanceM: 5000, elevationGainM: -30, elevationLossM: -10, mode: 'running' } },
    { name: 'walking_borderline_26m_per_km', input: { distanceM: 1000, elevationGainM: 26, elevationLossM: null, mode: 'walking' } },
  ];
  fixture.isHillyForVo2 = hillyCases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.isHillyForVo2(
      { distanceM: c.input.distanceM, elevationGainM: c.input.elevationGainM, elevationLossM: c.input.elevationLossM },
      c.input.mode,
    ),
  }));
  console.log(`isHillyForVo2: ${fixture.isHillyForVo2.length}`);
}

// ---------- 14) evaluateWorkoutVo2Detailed / estimateWorkoutVo2Max ----------
{
  const ctx = { actualAge: 35, sex: 'male', maxHrUsed: 187, restingHrUsed: 55, weightKg: 70, applyHeatAdjustment: false };
  const run = workoutRow();
  const cases: Array<{ name: string; w: Dict; ctx: Dict }> = [
    { name: 'flat_run_basic', w: run, ctx },
    { name: 'flat_run_heat_adjusted', w: workoutRow({ weatherTempC: 31, weatherDewPointC: 24, weatherHumidityPct: 70 }), ctx: { ...ctx, applyHeatAdjustment: true } },
    { name: 'flat_run_heat_not_applied_when_flag_false', w: workoutRow({ weatherTempC: 31, weatherDewPointC: 24, weatherHumidityPct: 70 }), ctx },
    { name: 'slow_jog_oxygen_cost_ramp', w: workoutRow({ distanceM: 2400, durationSec: 1800, avgPaceSecPerKm: 750 }), ctx },
    { name: 'trail_run_not_eligible', w: workoutRow({ sportKey: 'trail_running', category: 'running' }), ctx },
    { name: 'indoor_run_not_eligible', w: workoutRow({ sportKey: 'indoor_running', category: 'running' }), ctx },
    { name: 'treadmill_not_eligible', w: workoutRow({ sportKey: 'treadmill', category: 'running' }), ctx },
    { name: 'low_cadence_rejected', w: workoutRow({ avgCadence: 100 }), ctx },
    { name: 'zone_coverage_insufficient', w: workoutRow({ zonesSec: { warmup: 300, fatBurn: 300, aerobic: 300, anaerobic: 0, extreme: 0 }, durationSec: 1800 }), ctx },
    { name: 'too_short_duration', w: workoutRow({ durationSec: 800, distanceM: 4000 }), ctx },
    { name: 'too_short_distance', w: workoutRow({ distanceM: 1400 }), ctx },
    { name: 'hrr_too_low', w: workoutRow({ avgHr: 120 }), ctx },
    { name: 'hrr_too_high', w: workoutRow({ avgHr: 186 }), ctx },
    { name: 'hilly_run_excluded_by_elevation', w: workoutRow({ elevationGainM: 200, elevationLossM: 190 }), ctx },
    { name: 'walk_basic', w: workoutRow({ sportKey: 'outdoor_walking', category: 'walking', durationSec: 1800, distanceM: 2700, avgHr: 115, avgCadence: 120, zonesSec: { warmup: 300, fatBurn: 600, aerobic: 600, anaerobic: 0, extreme: 0 } }), ctx },
    { name: 'walk_under_18', w: workoutRow({ sportKey: 'outdoor_walking', category: 'walking', durationSec: 1800, distanceM: 2700, avgHr: 115, avgCadence: 120, zonesSec: { warmup: 300, fatBurn: 600, aerobic: 600, anaerobic: 0, extreme: 0 } }), ctx: { ...ctx, actualAge: 16 } },
    { name: 'walk_no_weight', w: workoutRow({ sportKey: 'outdoor_walking', category: 'walking', durationSec: 1800, distanceM: 2700, avgHr: 115, avgCadence: 120, zonesSec: { warmup: 300, fatBurn: 600, aerobic: 600, anaerobic: 0, extreme: 0 } }), ctx: { ...ctx, weightKg: null } },
    { name: 'walk_other_sex', w: workoutRow({ sportKey: 'outdoor_walking', category: 'walking', durationSec: 1800, distanceM: 2700, avgHr: 115, avgCadence: 120, zonesSec: { warmup: 300, fatBurn: 600, aerobic: 600, anaerobic: 0, extreme: 0 } }), ctx: { ...ctx, sex: 'other' } },
    { name: 'walk_hilly_excluded', w: workoutRow({ sportKey: 'outdoor_walking', category: 'walking', durationSec: 1800, distanceM: 2700, avgHr: 115, zonesSec: { warmup: 300, fatBurn: 600, aerobic: 600, anaerobic: 0, extreme: 0 }, elevationGainM: 80, elevationLossM: 75 }), ctx },
    { name: 'missing_avg_hr', w: workoutRow({ avgHr: null }), ctx },
    { name: 'resting_hr_invalid', w: run, ctx: { ...ctx, restingHrUsed: 25 } },
  ];
  fixture.evaluateWorkoutVo2Detailed = cases.map((c) => ({
    name: c.name,
    input: safe({ w: c.w, ctx: c.ctx }),
    expected: core.evaluateWorkoutVo2Detailed(c.w, c.ctx),
  }));
  fixture.estimateWorkoutVo2Max = cases.slice(0, 12).map((c) => ({
    name: c.name,
    input: safe({ w: c.w, ctx: c.ctx }),
    expected: core.estimateWorkoutVo2Max(c.w, c.ctx),
  }));
  console.log(`evaluateWorkoutVo2Detailed: ${fixture.evaluateWorkoutVo2Detailed.length}, estimateWorkoutVo2Max: ${fixture.estimateWorkoutVo2Max.length}`);
}

// ---------- 15) calculateCardioFitness ----------
{
  const mkRun = (date: string, startTime: number, dist = 5000, dur = 1800, avgHr = 150, over: Dict = {}) =>
    workoutRow({ date, startTime, endTime: startTime + dur, durationSec: dur, distanceM: dist, avgHr, avgPaceSecPerKm: Math.round(dur / (dist / 1000)), ...over });
  const mkWalk = (date: string, startTime: number, dist = 2700, dur = 1500, avgHr = 112, over: Dict = {}) =>
    workoutRow({
      date, startTime, endTime: startTime + dur, durationSec: dur, distanceM: dist, avgHr, avgCadence: 120,
      sportKey: 'outdoor_walking', category: 'walking',
      zonesSec: { warmup: 300, fatBurn: 600, aerobic: 500, anaerobic: 0, extreme: 0 },
      ...over,
    });
  const t0 = Math.floor(Date.UTC(2026, 4, 1, 0, 0, 0) / 1000);
  const runs6 = Array.from({ length: 6 }, (_, i) => mkRun(shift('2026-05-10', i * 3), t0 + i * 86400 * 3, 5000 + i * 100, 1800 - i * 20, 150 - i));
  const walk6 = Array.from({ length: 6 }, (_, i) => mkWalk(shift('2026-05-10', i * 3), t0 + i * 86400 * 3, 2700, 1500 - i * 10, 112 - i));
  const mkInput = (over: Dict = {}) => ({
    age: 35, sex: 'male', customMaxHr: null, weightKg: 70, restingHrBaseline: 55,
    workouts: runs6, applyHeatAdjustment: false, ...over,
  });
  const hillyWorkouts = Array.from({ length: 12 }, (_, i) =>
    mkRun(shift('2026-05-01', i), t0 + i * 86400, 5000, 1800, 150, { elevationGainM: 200, elevationLossM: 190 }),
  );
  const heatRuns = Array.from({ length: 4 }, (_, i) =>
    mkRun(shift('2026-05-20', i), t0 + i * 86400, 5000, 1800, 150, { weatherTempC: 32, weatherDewPointC: 25, weatherHumidityPct: 70 }),
  );
  const dupRuns = [mkRun('2026-06-01', t0, 5000, 1800, 150, { sportKey: 'running', category: 'running', calories: null }), mkRun('2026-06-01', t0 + 2, 5000, 1802, 149)];
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'male_runs_basic', input: mkInput() },
    { name: 'female_runs_basic', input: mkInput({ sex: 'female' }) },
    { name: 'other_runs_basic', input: mkInput({ sex: 'other' }) },
    { name: 'male_walks_fallback', input: mkInput({ workouts: walk6 }) },
    { name: 'female_walks_fallback', input: mkInput({ sex: 'female', workouts: walk6 }) },
    { name: 'runs_preferred_over_walks', input: mkInput({ workouts: [...runs6, ...walk6] }) },
    { name: 'hilly_excluded_count', input: mkInput({ workouts: [...runs6, ...hillyWorkouts] }) },
    { name: 'all_hilly_insufficient', input: mkInput({ workouts: hillyWorkouts }) },
    { name: 'missing_rhr_insufficient', input: mkInput({ restingHrBaseline: null }) },
    { name: 'invalid_rhr_insufficient', input: mkInput({ restingHrBaseline: 20 }) },
    { name: 'no_workouts_insufficient', input: mkInput({ workouts: [] }) },
    { name: 'heat_adjustment_applied', input: mkInput({ workouts: heatRuns, applyHeatAdjustment: true }) },
    { name: 'heat_adjustment_disabled', input: mkInput({ workouts: heatRuns, applyHeatAdjustment: false }) },
    { name: 'custom_max_hr', input: mkInput({ customMaxHr: 200 }) },
    { name: 'dedupe_overlapping_runs', input: mkInput({ workouts: dupRuns }) },
    { name: 'weight_missing_runs_ok', input: mkInput({ weightKg: null }) },
    { name: 'young_athlete_age_clamp', input: mkInput({ age: 15 }) },
  ];
  fixture.calculateCardioFitness = cases.map((c) => ({
    name: c.name,
    input: safe(c.input),
    expected: core.calculateCardioFitness(c.input),
  }));
  console.log(`calculateCardioFitness: ${fixture.calculateCardioFitness.length}`);
}

// ---------- 16) buildCardioFitnessSeries ----------
{
  const t0 = Math.floor(Date.UTC(2026, 4, 1, 0, 0, 0) / 1000);
  const rhrByDate: Dict = {};
  const mkRun = (date: string, daysFromT0: number, over: Dict = {}) => {
    rhrByDate[date] = 'rhr' in over ? over.rhr : 55;
    const startTime = t0 + daysFromT0 * 86400;
    return workoutRow({
      date, startTime, endTime: startTime + 1800, durationSec: 1800, distanceM: 5000, avgHr: 150,
      avgPaceSecPerKm: 360, ...over,
    });
  };
  const workouts = [
    mkRun('2026-05-10', 0, { rhr: 56 }),
    mkRun('2026-05-13', 3, { rhr: 55, distanceM: 5200, durationSec: 1800 }),
    mkRun('2026-05-16', 6, { rhr: 54, weatherTempC: 30, weatherDewPointC: 22, weatherHumidityPct: 65 }),
    mkRun('2026-05-20', 10, { rhr: 55, distanceM: 6000, durationSec: 1800, avgHr: 152 }),
    mkWalk('2026-05-22', 12, 2700, 1500, 112),
    mkRun('2026-05-25', 15, { rhr: 55, elevationGainM: 200, elevationLossM: 190 }),
    mkRun('2026-05-28', 18, { rhr: null, distanceM: 5000, durationSec: 1800 }),
    mkRun('2026-06-10', 40, { rhr: 55, distanceM: 5100, durationSec: 1800 }),
  ];
  function mkWalk(date: string, daysFromT0: number, dist: number, dur: number, avgHr: number): Dict {
    rhrByDate[date] = 55;
    const startTime = t0 + daysFromT0 * 86400;
    return workoutRow({
      date, startTime, endTime: startTime + dur, durationSec: dur, distanceM: dist, avgHr, avgCadence: 120,
      sportKey: 'outdoor_walking', category: 'walking',
      zonesSec: { warmup: 300, fatBurn: 600, aerobic: 500, anaerobic: 0, extreme: 0 },
    });
  }
  const walkOnly = [mkWalk('2026-05-22', 12, 2700, 1500, 112), mkWalk('2026-05-29', 19, 2800, 1500, 110)];
  const mkInput = (over: Dict = {}) => ({
    age: 35, sex: 'male', customMaxHr: null, weightKg: 70,
    workouts,
    resolveRhrForDate: (date: string) => rhrByDate[date] ?? null,
    resolveMaxHrForDate: undefined,
    rangeStart: '2026-05-15', endDate: '2026-06-15',
    preferredMethod: undefined, applyHeatAdjustment: false,
    ...over,
  });
  const inputBase = mkInput();
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'default_running_series', input: inputBase },
    { name: 'range_subset', input: { ...inputBase, rangeStart: '2026-06-01', endDate: '2026-06-15' } },
    { name: 'preferred_walking', input: { ...inputBase, preferredMethod: 'walking_calibrated' } },
    { name: 'walking_only_falls_back_to_walks', input: { ...inputBase, workouts: walkOnly } },
    { name: 'preferred_running_explicit', input: { ...inputBase, preferredMethod: 'running_calibrated' } },
    { name: 'preferred_insufficient_falls_back_to_runs', input: { ...inputBase, preferredMethod: 'insufficient' } },
    { name: 'end_date_excludes_future', input: { ...inputBase, endDate: '2026-05-25' } },
    { name: 'heat_adjustment_enabled', input: { ...inputBase, applyHeatAdjustment: true } },
    { name: 'custom_max_hr_resolver', input: { ...inputBase, resolveMaxHrForDate: () => 192 } },
    { name: 'no_qualifying_workouts', input: { ...inputBase, workouts: [], resolveRhrForDate: () => 55 } },
  ];
  fixture.buildCardioFitnessSeries = cases.map((c) => {
    // 输出中的函数字段不能进 JSON：input 携带 rhrByDate 映射与固定 maxHr 常量供 Swift 重建闭包。
    const inp = c.input;
    const out = safe(inp);
    delete out.resolveRhrForDate;
    delete out.resolveMaxHrForDate;
    return {
      name: c.name,
      input: {
        ...out,
        rhrByDate: safe(rhrByDate),
        fixedMaxHr: inp.resolveMaxHrForDate ? inp.resolveMaxHrForDate('2026-06-15') : null,
      },
      expected: core.buildCardioFitnessSeries(inp),
    };
  });
  console.log(`buildCardioFitnessSeries: ${fixture.buildCardioFitnessSeries.length}`);
}

// ---------- 17) QueryPlanner: planDailyQueryWindow / planTrendsQueryWindow ----------
{
  const dailyCases: Array<{ name: string; targetDate: string; timeZone: string; nowSec: number }> = [
    { name: 'fixed_target_2026_06_15', targetDate: '2026-06-15', timeZone: TZ, nowSec: fixedNowSec },
    { name: 'empty_target_falls_back_to_today', targetDate: '', timeZone: TZ, nowSec: fixedNowSec },
    { name: 'utc_timezone_cross_midnight', targetDate: '2026-06-15', timeZone: 'UTC', nowSec: Math.floor(Date.UTC(2026, 5, 15, 23, 30, 0) / 1000) },
    { name: 'new_york_dst', targetDate: '2026-03-10', timeZone: 'America/New_York', nowSec: Math.floor(Date.UTC(2026, 2, 10, 12, 0, 0) / 1000) },
    { name: 'target_before_today', targetDate: '2026-05-01', timeZone: TZ, nowSec: fixedNowSec },
    { name: 'target_after_today', targetDate: '2026-07-20', timeZone: TZ, nowSec: fixedNowSec },
  ];
  fixture.planDailyQueryWindow = dailyCases.map((c) => ({
    name: c.name,
    input: safe({ targetDate: c.targetDate, timeZone: c.timeZone, nowSec: c.nowSec }),
    expected: qp.planDailyQueryWindow(c.targetDate, c.timeZone, c.nowSec),
  }));
  console.log(`planDailyQueryWindow: ${fixture.planDailyQueryWindow.length}`);

  const trendsCases: Array<{ name: string; days: number; endDate: string; timeZone: string; nowSec: number }> = [
    { name: 'days_7', days: 7, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'days_30', days: 30, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'days_90_max', days: 90, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'days_3_clamped_to_7', days: 3, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'days_120_clamped_to_90', days: 120, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'days_non_integer_rounds', days: 14.6, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'days_nan_defaults_30', days: Number.NaN, endDate: END, timeZone: TZ, nowSec: fixedNowSec },
    { name: 'utc_end_of_day', days: 14, endDate: END, timeZone: 'UTC', nowSec: Math.floor(Date.UTC(2026, 5, 15, 22, 0, 0) / 1000) },
  ];
  fixture.planTrendsQueryWindow = trendsCases.map((c) => ({
    name: c.name,
    input: safe({ days: c.days, endDate: c.endDate, timeZone: c.timeZone, nowSec: c.nowSec }),
    expected: qp.planTrendsQueryWindow(c.days, c.endDate, c.timeZone, c.nowSec),
  }));
  console.log(`planTrendsQueryWindow: ${fixture.planTrendsQueryWindow.length}`);
}

// ---------- 18) QueryPlanner: mergeMissingHrMaps / assemble*Spo2FromBatch ----------
{
  const t0 = Math.floor(Date.UTC(2026, 5, 14, 15, 0, 0) / 1000); // local 23:00 Jun 14
  const primaryMap = new Map<string, Dict[]>([
    ['2026-06-14', [sleepRow({ startTime: t0, endTime: t0 + 8 * 3600, date: '2026-06-14' })]],
    ['2026-06-15', [sleepRow({ startTime: t0 + 86400, endTime: t0 + 86400 + 7 * 3600, date: '2026-06-15' })]],
  ]);
  const batched = [
    spo2(t0 - 600, 96),
    spo2(t0 + 3600, 97),
    spo2(t0 + 7200, 95),
    spo2(t0 + 86400 + 3600, 98),
    spo2(t0 + 86400 + 7200, 96),
    spo2(t0 + 86400 + 9 * 3600, 94),
  ];
  const rawTodayWorkouts = [workoutRow({ startTime: t0 + 86400 + 10 * 3600, endTime: t0 + 86400 + 10 * 3600 + 1800, date: '2026-06-15' })];
  const daily = qp.assembleDailySpo2FromBatch(
    batched,
    { startTime: t0 + 86400, endTime: t0 + 86400 + 7 * 3600 },
    ['2026-06-13', '2026-06-14', '2026-06-15'],
    primaryMap,
    rawTodayWorkouts,
  );
  const dailyNoWindow = qp.assembleDailySpo2FromBatch(batched, null, ['2026-06-14'], primaryMap, []);
  const trends = qp.assembleTrendsSpo2FromBatch(batched, ['2026-06-14', '2026-06-15'], primaryMap, rawTodayWorkouts);
  fixture.assembleDailySpo2FromBatch = [
    {
      name: 'with_window_and_baseline_dates',
      input: safe({
        batchedSpo2: batched,
        overnightWindow: { startTime: t0 + 86400, endTime: t0 + 86400 + 7 * 3600 },
        baselineDates: ['2026-06-13', '2026-06-14', '2026-06-15'],
        primaryEpisodeByDate: primaryMap,
        rawTodayWorkouts,
      }),
      expected: safe(daily),
    },
    {
      name: 'null_window_empty_workouts',
      input: safe({
        batchedSpo2: batched,
        overnightWindow: null,
        baselineDates: ['2026-06-14'],
        primaryEpisodeByDate: primaryMap,
        rawTodayWorkouts: [],
      }),
      expected: safe(dailyNoWindow),
    },
  ];
  fixture.assembleTrendsSpo2FromBatch = [
    {
      name: 'eval_dates_and_range_workouts',
      input: safe({
        batchedSpo2: batched,
        evalDates: ['2026-06-14', '2026-06-15'],
        primaryEpisodeByDate: primaryMap,
        rawRangeWorkouts: rawTodayWorkouts,
      }),
      expected: safe(trends),
    },
  ];
  // mergeMissingHrMaps：原地变更（输入为既有 map + 额外 maps），expected 为合并后的最终 map。
  const baseHr = new Map<string, Dict[]>([['2026-06-14', [hr(t0, 60)]]]);
  const extraMaps = [
    new Map<string, Dict[]>([
      ['2026-06-14', [hr(t0 + 300, 99)]],
      ['2026-06-13', [hr(t0 - 86400, 58)]],
    ]),
    new Map<string, Dict[]>([['2026-06-13', [hr(t0 - 86400 + 60, 77)]], ['2026-06-15', [hr(t0 + 86400, 61)]]]),
  ];
  qp.mergeMissingHrMaps(baseHr, extraMaps);
  fixture.mergeMissingHrMaps = [
    {
      name: 'missing_dates_filled_existing_kept',
      input: safe({ hrByDate: new Map<string, Dict[]>([['2026-06-14', [hr(t0, 60)]]]), extraMaps }),
      expected: safe(baseHr),
    },
    {
      name: 'empty_base',
      input: safe({ hrByDate: new Map(), extraMaps }),
      expected: (() => {
        const m = new Map();
        qp.mergeMissingHrMaps(m, extraMaps);
        return safe(m);
      })(),
    },
  ];
  console.log(`assembleDailySpo2FromBatch: ${fixture.assembleDailySpo2FromBatch.length}, assembleTrendsSpo2FromBatch: ${fixture.assembleTrendsSpo2FromBatch.length}, mergeMissingHrMaps: ${fixture.mergeMissingHrMaps.length}`);
}

// ---------- 19) DashboardHelpers ----------
{
  const t0 = Math.floor(Date.UTC(2026, 5, 14, 15, 0, 0) / 1000); // local 23:00 Jun 14 (+480)
  const day = '2026-06-15';
  const stages = (start: number, mins: [number, number][], firstStage = 2): Dict[] => {
    let t = start;
    const out: Dict[] = [];
    let stage = firstStage;
    for (const [m, s] of mins) {
      out.push({ startTime: t, endTime: t + m * 60, stage: s > 0 ? s : stage });
      t += m * 60;
      stage = stage === 2 ? 3 : 2;
    }
    return out;
  };
  const primaryNightRows = [
    sleepRow({ startTime: t0, endTime: t0 + 480 * 60, durationMin: 480, deepMin: 100, lightMin: 280, remMin: 80, awakeMin: 20, efficiency: 95, stages: stages(t0, [[100, 2], [120, 3], [80, 4], [10, 5], [170, 2]]), avgHrvMs: 60, minHrvMs: 42, maxHrvMs: 85, avgHr: 56, breathRate: 14.5, breathQuality: 88, date: day }),
    sleepRow({ startTime: t0 + 300, endTime: t0 + 480 * 60 + 300, durationMin: 478, deepMin: 0, lightMin: 0, remMin: 0, awakeMin: 0, efficiency: 0, stages: [], avgHrvMs: 64, minHrvMs: 44, maxHrvMs: 90, avgHr: 54, breathRate: 15.5, breathQuality: 80, date: day }),
  ];
  const napRow = sleepRow({ startTime: t0 + 720 * 60, endTime: t0 + 765 * 60, durationMin: 45, deepMin: 5, lightMin: 35, remMin: 5, awakeMin: 0, efficiency: 97, stages: stages(t0 + 720 * 60, [[35, 2], [5, 3], [5, 4]]), date: day });
  const shortRow = sleepRow({ startTime: t0 - 86400, endTime: t0 - 86400 + 120 * 60, durationMin: 120, deepMin: 20, lightMin: 90, remMin: 10, awakeMin: 0, efficiency: 95, stages: [], date: '2026-06-14' });

  const helperCases: Dict = {};

  // isPartialDayForHr
  helperCases.isPartialDayForHr = [
    { name: 'not_today', input: { date: '2026-06-14', todayInTz: '2026-06-15', hrSamples: [], nowHourInTz: 10 } },
    { name: 'today_lt2_samples_before_20h', input: { date: '2026-06-15', todayInTz: '2026-06-15', hrSamples: [hr(t0, 60)], nowHourInTz: 10 } },
    { name: 'today_short_span_partial', input: { date: '2026-06-15', todayInTz: '2026-06-15', hrSamples: [hr(t0, 60), hr(t0 + 3600, 62)], nowHourInTz: 10 } },
    { name: 'today_long_span_full', input: { date: '2026-06-15', todayInTz: '2026-06-15', hrSamples: [hr(t0, 60), hr(t0 + 17 * 3600, 62)], nowHourInTz: 10 } },
    { name: 'today_after_20h_always_full', input: { date: '2026-06-15', todayInTz: '2026-06-15', hrSamples: [], nowHourInTz: 21 } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: dh.isPartialDayForHr(c.input.date, c.input.todayInTz, c.input.hrSamples, c.input.nowHourInTz) }));

  // getPrimaryOvernightEpisode / getEpisodeWindow / mergeEpisodeStages
  helperCases.getPrimaryOvernightEpisode = [
    { name: 'longest_episode', rows: [primaryNightRows[0], napRow] },
    { name: 'nap_only_null', rows: [napRow] },
    { name: 'split_night_merged', rows: [shortRow, sleepRow({ startTime: t0 - 86400 + 180 * 60, endTime: t0 - 86400 + 480 * 60, durationMin: 300, date: '2026-06-14' })] },
    { name: 'empty_null', rows: [] },
  ].map((c) => ({ ...c, input: safe({ rows: c.rows }), expected: safe(dh.getPrimaryOvernightEpisode(c.rows)) }));
  helperCases.getEpisodeWindow = [
    { name: 'primary', rows: primaryNightRows },
    { name: 'single', rows: [napRow] },
  ].map((c) => ({ ...c, input: safe({ rows: c.rows }), expected: safe(dh.getEpisodeWindow(c.rows)) }));
  helperCases.mergeEpisodeStages = [
    { name: 'fills_awake_gap', rows: [sleepRow({ startTime: t0, endTime: t0 + 3600, stages: [{ startTime: t0, endTime: t0 + 1200, stage: 2 }, { startTime: t0 + 2000, endTime: t0 + 3600, stage: 3 }] })] },
    { name: 'short_gap_not_filled', rows: [sleepRow({ startTime: t0, endTime: t0 + 3600, stages: [{ startTime: t0, endTime: t0 + 1790, stage: 2 }, { startTime: t0 + 1800, endTime: t0 + 3600, stage: 3 }] })] },
    { name: 'empty', rows: [sleepRow({ stages: [] })] },
  ].map((c) => ({ ...c, input: safe({ rows: c.rows }), expected: safe(dh.mergeEpisodeStages(c.rows)) }));

  // extractHrvFromPrimaryEpisode / getOvernightEpisodeAvgHr / extractOvernightBreathRate
  helperCases.extractHrvFromPrimaryEpisode = [
    { name: 'weighted_avg_and_range', primaryEp: primaryNightRows },
    { name: 'null_ep', primaryEp: null },
    { name: 'no_valid_hrv', primaryEp: [sleepRow({ avgHrvMs: 2, minHrvMs: 1, maxHrvMs: 3 })] },
  ].map((c) => ({ ...c, input: safe({ primaryEp: c.primaryEp }), expected: safe(dh.extractHrvFromPrimaryEpisode(c.primaryEp)) }));
  helperCases.getOvernightEpisodeAvgHr = [
    { name: 'weighted', rows: [primaryNightRows[0], { ...primaryNightRows[0], avgHr: 60 }] },
    { name: 'no_valid', rows: [sleepRow({ avgHr: 20 })] },
    { name: 'short_only', rows: [napRow] },
  ].map((c) => ({ ...c, input: safe({ rows: c.rows }), expected: dh.getOvernightEpisodeAvgHr(c.rows) }));
  helperCases.extractOvernightBreathRate = [
    { name: 'weighted', primaryEp: primaryNightRows },
    { name: 'null_ep', primaryEp: null },
    { name: 'no_valid', primaryEp: [sleepRow({ breathRate: 50 })] },
  ].map((c) => ({ ...c, input: safe({ primaryEp: c.primaryEp }), expected: dh.extractOvernightBreathRate(c.primaryEp) }));

  // 将 JSON 友好对象转为 JS Map（参考 API 使用 Map<string, T> / Map<string, number>）
  const asMap = <T,>(o: Record<string, T> | Map<string, T>): Map<string, T> => {
    if (o instanceof Map) return o as Map<string, T>;
    return new Map(Object.entries(o));
  };

  // groupSleepRowsByDate / buildPrimaryOvernightMap / extractSleepIntervalsForDate / extractSleepEnvelopeIntervalsForDate / extractEpisodeTzOffsetMin
  const sleepRowsForGroup = [primaryNightRows[0], napRow, sleepRow({ startTime: t0 - 86400, endTime: t0 - 86400 + 420 * 60, durationMin: 420, date: '2026-06-14', tzOffsetMin: -300 })];
  const grouped = dh.groupSleepRowsByDate(sleepRowsForGroup);
  helperCases.groupSleepRowsByDate = [{ name: 'groups_by_wake_date', input: { sleepRows: sleepRowsForGroup }, expected: safe(grouped) }]
    .map((c) => ({ ...c, input: safe(c.input), expected: c.expected }));
  const sleepByDateMap = grouped;
  helperCases.buildPrimaryOvernightMap = [{ name: 'from_grouped', input: { sleepByDate: sleepByDateMap }, expected: safe(dh.buildPrimaryOvernightMap(asMap(sleepByDateMap))) }]
    .map((c) => ({ ...c, input: safe(c.input), expected: c.expected }));
  helperCases.extractSleepIntervalsForDate = [
    { name: 'date_with_next_day', input: { date: day, sleepByDate: sleepByDateMap } },
    { name: 'date_without_stages', input: { date: '2026-06-14', sleepByDate: { '2026-06-14': [sleepRow({ startTime: t0 - 86400, endTime: t0 - 86400 + 420 * 60, date: '2026-06-14' })] } } },
    { name: 'missing_date', input: { date: '2026-01-01', sleepByDate: sleepByDateMap } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: safe(dh.extractSleepIntervalsForDate(c.input.date, asMap(c.input.sleepByDate))) }));
  helperCases.extractSleepEnvelopeIntervalsForDate = [
    { name: 'date_with_next_day', input: { date: day, sleepByDate: sleepByDateMap } },
    { name: 'missing_date', input: { date: '2026-01-01', sleepByDate: sleepByDateMap } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: safe(dh.extractSleepEnvelopeIntervalsForDate(c.input.date, asMap(c.input.sleepByDate))) }));
  helperCases.extractEpisodeTzOffsetMin = [
    { name: 'latest_end_valid', rows: [sleepRow({ tzOffsetMin: 480, endTime: t0 + 100 }), sleepRow({ tzOffsetMin: -300, endTime: t0 + 200 })] },
    { name: 'all_invalid', rows: [sleepRow({ tzOffsetMin: -900 }), sleepRow({ tzOffsetMin: 900 })] },
    { name: 'empty', rows: [] },
  ].map((c) => ({ ...c, input: safe({ rows: c.rows }), expected: dh.extractEpisodeTzOffsetMin(c.rows) }));

  // sliceSpO2ByTimestampRange / meanValidRhr / averageSpo2 / medianRecoverySpo2 / downsampleHr
  const spo2Sorted = [spo2(100, 96), spo2(200, 97), spo2(300, 98), spo2(400, 95), spo2(500, 99)];
  helperCases.sliceSpO2ByTimestampRange = [
    { name: 'middle_range', samples: spo2Sorted, startTs: 200, endTs: 400 },
    { name: 'empty_result', samples: spo2Sorted, startTs: 600, endTs: 700 },
    { name: 'end_lt_start', samples: spo2Sorted, startTs: 400, endTs: 200 },
    { name: 'empty_samples', samples: [], startTs: 0, endTs: 100 },
  ].map((c) => ({ ...c, input: safe({ samples: c.samples, startTs: c.startTs, endTs: c.endTs }), expected: dh.sliceSpO2ByTimestampRange(c.samples, c.startTs, c.endTs) }));
  helperCases.meanValidRhr = [
    { name: 'mix_valid_invalid', vals: [20, 50, 52, 131, 54] },
    { name: 'all_invalid', vals: [20, 131] },
    { name: 'empty', vals: [] },
    { name: 'rounding', vals: [51, 52, 52] },
  ].map((c) => ({ ...c, input: safe({ vals: c.vals }), expected: dh.meanValidRhr(c.vals) }));
  helperCases.averageSpo2 = [
    { name: 'normal', vals: [96, 97, 95] },
    { name: 'empty', vals: [] },
    { name: 'rounding', vals: [96, 97, 97] },
  ].map((c) => ({ ...c, input: safe({ vals: c.vals }), expected: dh.averageSpo2(c.vals) }));
  helperCases.medianRecoverySpo2 = [
    { name: 'odd_sorted_mix', vals: [97, 94, 96, 98, 95] },
    { name: 'even', vals: [96, 95, 97, 94] },
    { name: 'too_few', vals: [96, 95] },
  ].map((c) => ({ ...c, input: safe({ vals: c.vals }), expected: dh.medianRecoverySpo2(c.vals) }));
  const manyHr = Array.from({ length: 500 }, (_, i) => hr(t0 + i * 60, 60 + (i % 30)));
  helperCases.downsampleHr = [
    { name: 'no_downsample', samples: manyHr.slice(0, 20), maxPoints: 180 },
    { name: 'downsample_500_to_180', samples: manyHr, maxPoints: 180 },
    { name: 'downsample_custom_50', samples: manyHr, maxPoints: 50 },
    { name: 'empty', samples: [], maxPoints: 180 },
  ].map((c) => ({ ...c, input: safe({ samples: c.samples, maxPoints: c.maxPoints }), expected: safe(dh.downsampleHr(c.samples, c.maxPoints)) }));

  // resolveRestingHr / findMissingRhrDateSpans
  const nightHrSamples = Array.from({ length: 400 }, (_, i) => hr(t0 + i * 120, 50 + (i % 15)));
  helperCases.resolveRestingHr = [
    { name: 'explicit_valid', input: { date: day, explicitRhrMap: { [day]: 52 }, sessions: [], hrSamples: [] } },
    { name: 'explicit_invalid_falls_to_sleep', input: { date: day, explicitRhrMap: { [day]: 20 }, sessions: [primaryNightRows[0]], hrSamples: [] } },
    { name: 'hr_p10_fallback', input: { date: day, explicitRhrMap: {}, sessions: [], hrSamples: nightHrSamples } },
    { name: 'too_little_coverage', input: { date: day, explicitRhrMap: {}, sessions: [], hrSamples: nightHrSamples.slice(0, 11) } },
    { name: 'none', input: { date: day, explicitRhrMap: {}, sessions: [], hrSamples: [] } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: dh.resolveRestingHr(c.input.date, asMap(c.input.explicitRhrMap), c.input.sessions, c.input.hrSamples) }));
  const baselineDates = ['2026-06-10', '2026-06-11', '2026-06-12', '2026-06-13', '2026-06-14', '2026-06-15'];
  helperCases.findMissingRhrDateSpans = [
    { name: 'spans_and_tail_cutoff', input: { baselineDates, hrFetchStart: '2026-06-14', rhrMap: { '2026-06-11': 52, '2026-06-12': 20 }, sleepByDate: {} } },
    { name: 'sleep_hr_fills', input: { baselineDates, hrFetchStart: '2026-06-14', rhrMap: {}, sleepByDate: { '2026-06-10': [primaryNightRows[0]] } } },
    { name: 'none_missing', input: { baselineDates: ['2026-06-10'], hrFetchStart: '2026-06-14', rhrMap: { '2026-06-10': 50 }, sleepByDate: {} } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: safe(dh.findMissingRhrDateSpans(c.input.baselineDates, c.input.hrFetchStart, asMap(c.input.rhrMap), asMap(c.input.sleepByDate))) }));

  // resolveActiveCalories / summarizeWorkoutSpO2 / resolveActiveWeatherLocationKey / scopeWorkoutsWeatherToProfile
  const fullDayHr = Array.from({ length: 240 }, (_, i) => hr(t0 + i * 60, 60 + (i % 20)));
  const sparseHr = Array.from({ length: 20 }, (_, i) => hr(t0 + i * 60, 60 + (i % 20)));
  const wk = workoutRow({ startTime: t0 + 100 * 60, endTime: t0 + 130 * 60, calories: 300, date: day });
  helperCases.resolveActiveCalories = [
    { name: 'hr_full_coverage', input: { hr: fullDayHr, profile: defaultProfile(), restingHr: 55, deviceKcal: 200, calibratedVo2Max: null, sleepIntervals: [], dailySteps: 8000, dayWorkouts: [] } },
    { name: 'sparse_hr_device_wins', input: { hr: sparseHr, profile: defaultProfile(), restingHr: 55, deviceKcal: 900, calibratedVo2Max: null, sleepIntervals: [], dailySteps: 2000, dayWorkouts: [] } },
    { name: 'no_hr_device', input: { hr: [], profile: defaultProfile(), restingHr: 55, deviceKcal: 450, calibratedVo2Max: null, sleepIntervals: [], dailySteps: 0, dayWorkouts: [] } },
    { name: 'no_hr_no_device', input: { hr: [], profile: defaultProfile(), restingHr: 55, deviceKcal: 0, calibratedVo2Max: null, sleepIntervals: [], dailySteps: 0, dayWorkouts: [] } },
    { name: 'unmonitored_workout_calories', input: { hr: [], profile: defaultProfile(), restingHr: 55, deviceKcal: 100, calibratedVo2Max: null, sleepIntervals: [], dailySteps: 0, dayWorkouts: [wk] } },
    { name: 'no_weight_falls_back_device', input: { hr: fullDayHr, profile: defaultProfile({ weightKg: null }), restingHr: 55, deviceKcal: 500, calibratedVo2Max: null, sleepIntervals: [], dailySteps: 5000, dayWorkouts: [] } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: safe(dh.resolveActiveCalories(c.input.hr, c.input.profile, c.input.restingHr, c.input.deviceKcal, c.input.calibratedVo2Max, c.input.sleepIntervals, c.input.dailySteps, c.input.dayWorkouts)) }));
  helperCases.summarizeWorkoutSpO2 = [
    { name: 'with_values', w: workoutRow(), vals: [96, 97, 95] },
    { name: 'empty_values', w: workoutRow(), vals: [] },
  ].map((c) => ({ ...c, input: safe({ w: c.w, windowVals: c.vals }), expected: safe(dh.summarizeWorkoutSpO2(c.w, c.vals)) }));
  helperCases.resolveActiveWeatherLocationKey = [
    { name: 'enabled_valid', profile: defaultProfile({ weatherHeatAdjust: true, weatherLat: 25.04, weatherLon: 121.53, weatherTzOffsetMin: 480 }) },
    { name: 'disabled', profile: defaultProfile({ weatherHeatAdjust: false, weatherLat: 25.04, weatherLon: 121.53 }) },
    { name: 'invalid_coords', profile: defaultProfile({ weatherHeatAdjust: true, weatherLat: 200, weatherLon: 121.53 }) },
  ].map((c) => ({ ...c, input: safe({ profile: c.profile }), expected: dh.resolveActiveWeatherLocationKey(c.profile) }));
  const weatherProf = defaultProfile({ weatherHeatAdjust: true, weatherLat: 25.04, weatherLon: 121.53, weatherTzOffsetMin: 480 });
  const key = dh.resolveActiveWeatherLocationKey(weatherProf);
  const weatherWorkouts = [
    workoutRow({ startTime: t0, endTime: t0 + 1800, weatherTempC: 28, weatherHumidityPct: 70, weatherDewPointC: 22, weatherCityId: key }),
    workoutRow({ startTime: t0 + 3600, endTime: t0 + 5400, weatherTempC: 28, weatherHumidityPct: 70, weatherDewPointC: 22, weatherCityId: 'stale-key' }),
    workoutRow({ startTime: t0 + 7200, endTime: t0 + 9000, weatherCityId: null }),
  ];
  helperCases.scopeWorkoutsWeatherToProfile = [
    { name: 'scoped_to_active_key', input: { workouts: weatherWorkouts, profile: weatherProf } },
    { name: 'weather_disabled_clears', input: { workouts: weatherWorkouts, profile: defaultProfile() } },
  ].map((c) => ({ ...c, input: safe(c.input), expected: safe(dh.scopeWorkoutsWeatherToProfile(c.input.workouts, c.input.profile)) }));

  // attachWorkoutVo2Estimates / collectDailyTzOffsets
  const summaryWorkouts = [
    { ...workoutRow({ startTime: t0, endTime: t0 + 1800, date: day, weatherTempC: 30, weatherDewPointC: 22, weatherHumidityPct: 65, weatherCityId: key }), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null },
    { ...workoutRow({ startTime: t0 + 7200, endTime: t0 + 9000, date: day, sportKey: 'outdoor_walking', category: 'walking', distanceM: 2700, avgHr: 112, avgCadence: 120, zonesSec: { warmup: 300, fatBurn: 600, aerobic: 500, anaerobic: 0, extreme: 0 } }), spo2Avg: null, spo2Min: null, spo2Max: null, vo2MaxEstimate: null },
  ];
  helperCases.attachWorkoutVo2Estimates = [
    {
      name: 'with_rhr_no_maxhr_resolver',
      input: { workouts: summaryWorkouts, profile: weatherProf, hasRhr: true, hasMaxHr: false, maxHr: null },
      call: () => dh.attachWorkoutVo2Estimates(summaryWorkouts, weatherProf, () => 55, undefined),
    },
    {
      name: 'with_rhr_and_maxhr_resolver',
      input: { workouts: summaryWorkouts, profile: weatherProf, hasRhr: true, hasMaxHr: true, maxHr: 192 },
      call: () => dh.attachWorkoutVo2Estimates(summaryWorkouts, weatherProf, () => 55, () => 192),
    },
    {
      name: 'null_rhr_skips_vo2',
      input: { workouts: summaryWorkouts, profile: weatherProf, hasRhr: false, hasMaxHr: false, maxHr: null },
      call: () => dh.attachWorkoutVo2Estimates(summaryWorkouts, weatherProf, () => null, undefined),
    },
  ].map((c) => ({ name: c.name, input: safe(c.input), expected: safe(c.call()) }));
  const tzWorkouts = [
    workoutRow({ date: '2026-06-14', startTime: t0, endTime: t0 + 1800, tzOffsetMin: 480 }),
    workoutRow({ date: '2026-06-14', startTime: t0 + 3600, endTime: t0 + 5400, tzOffsetMin: -300 }),
    workoutRow({ date: '2026-06-15', startTime: t0 + 86400, endTime: t0 + 86400 + 1800, tzOffsetMin: 900 }),
  ];
  helperCases.collectDailyTzOffsets = [
    {
      name: 'prefers_primary_then_sessions_then_workouts',
      input: {
        dates: ['2026-06-13', '2026-06-14', '2026-06-15'],
        sleepByDate: safe(sleepByDateMap),
        primaryEpisodeByDate: { '2026-06-15': [sleepRow({ tzOffsetMin: 540, endTime: t0 + 100 })] },
        workouts: tzWorkouts,
      },
      call: () => dh.collectDailyTzOffsets(['2026-06-13', '2026-06-14', '2026-06-15'], asMap(sleepByDateMap), new Map([['2026-06-15', [sleepRow({ tzOffsetMin: 540, endTime: t0 + 100 })]]]), tzWorkouts),
    },
  ].map((c) => ({ name: c.name, input: safe(c.input), expected: safe(c.call()) }));

  // dedupeWorkoutRows
  helperCases.dedupeWorkoutRows = [
    { name: 'overlapping_keeps_richest', rows: [workoutRow({ startTime: t0, endTime: t0 + 1800 }), workoutRow({ startTime: t0 + 2, endTime: t0 + 1802, calories: null, avgHr: null })] },
    { name: 'disjoint_keeps_both', rows: [workoutRow({ startTime: t0, endTime: t0 + 1800 }), workoutRow({ startTime: t0 + 7200, endTime: t0 + 9000 })] },
    { name: 'empty', rows: [] },
  ].map((c) => ({ ...c, input: safe({ rows: c.rows }), expected: safe(dh.dedupeWorkoutRows(c.rows)) }));

  fixture.dashboardHelpers = helperCases;
  for (const [k, v] of Object.entries(helperCases)) {
    console.log(`dashboardHelpers.${k}: ${(v as any[]).length}`);
  }
}

// ---------- 20) End-to-end: computeDailyOverview / computeTrends snapshots ----------
{
  // 本地 (+480) 时间转 epoch 秒
  const localTs = (date: string, hh: number, mm = 0): number => {
    const parts = date.split('-').map(Number);
    return Math.floor(Date.UTC(parts[0], parts[1] - 1, parts[2], hh, mm, 0) / 1000) - 480 * 60;
  };
  const stagesSeq = (start: number, blocks: Array<[number, number]>): Dict[] => {
    let t = start;
    const out: Dict[] = [];
    for (const [mins, stage] of blocks) {
      out.push({ startTime: t, endTime: t + mins * 60, stage });
      t += mins * 60;
    }
    return out;
  };
  const mkNight = (wakeDate: string, opts: Dict = {}): Dict => {
    const start = localTs(shift(wakeDate, -1), 23, opts.bedMin ?? 0);
    const dur = opts.dur ?? 480;
    const deep = opts.deep ?? 105;
    const light = opts.light ?? 265;
    const rem = opts.rem ?? 90;
    const awake = opts.awake ?? 20;
    const eff = opts.eff ?? 96;
    return sleepRow({
      startTime: start,
      endTime: start + dur * 60,
      inBedStart: start,
      inBedEnd: start + dur * 60,
      inBedStartTs: opts.sol != null ? start - opts.sol * 60 : null,
      inBedEndTs: start + dur * 60,
      durationMin: dur,
      deepMin: deep,
      lightMin: light,
      remMin: rem,
      awakeMin: awake,
      efficiency: eff,
      stages: opts.noStages ? [] : stagesSeq(start, [[light - 20, 2], [deep, 3], [rem, 4], [awake, 5], [20, 2]]),
      avgHrvMs: opts.hrv === undefined ? 62 : opts.hrv,
      minHrvMs: opts.hrv === undefined || opts.hrv === null ? null : opts.hrv - 15,
      maxHrvMs: opts.hrv === undefined || opts.hrv === null ? null : opts.hrv + 18,
      hrvAnalysisTimeSec: 1200,
      avgHr: opts.avgHr === undefined ? 56 : opts.avgHr,
      breathRate: opts.breathRate === undefined ? 14.5 : opts.breathRate,
      breathQuality: opts.breathQuality === undefined ? 86 : opts.breathQuality,
      tzOffsetMin: 480,
      date: wakeDate,
    });
  };
  const mkDayHr = (date: string, base = 60, count = 96, endHr = 22): Dict[] => {
    const out: Dict[] = [];
    for (let i = 0; i < count; i++) {
      out.push(hr(localTs(date, 6, 0) + i * 600, base + (i % 8) + Math.round((endHr / 10) * (i % 5))));
    }
    return out;
  };

  // 构造 60 天基线 + 当日数据
  const profile = defaultProfile({ age: 35, sex: 'male', weightKg: 70, heightCm: 175, baseSleepNeedMin: 450, stepGoal: 8000 });
  const buildBase = (effectiveDate: string, opts: Dict = {}) => {
    const sleepByDateRaw: Record<string, Dict[]> = {};
    const primaryEpisodeByDateRaw: Record<string, Dict[]> = {};
    const rhrMapRaw: Record<string, number> = {};
    const hrByDateRaw: Record<string, Dict[]> = {};
    const spo2MapRaw: Record<string, number[]> = {};
    const baselineOvernightRaw: Record<string, number[]> = {};
    for (let i = 1; i <= 60; i++) {
      const d = shift(effectiveDate, -i);
      const night = mkNight(d, {
        hrv: 58 + (i % 7),
        avgHr: 54 + (i % 5),
        bedMin: (i % 3) * 10,
        dur: 470 + (i % 4) * 5,
      });
      sleepByDateRaw[d] = [night];
      primaryEpisodeByDateRaw[d] = [night];
      if (i % 5 !== 0) rhrMapRaw[d] = 52 + (i % 4);
      if (i <= 14) {
        hrByDateRaw[d] = mkDayHr(d, 58 + (i % 3)); // 仅最近 14 天保留 HR（load 需要）
      }
      spo2MapRaw[d] = [96, 97, 98, 95 + (i % 3)];
      baselineOvernightRaw[d] = [96, 97, 95 + (i % 4)];
    }
    const effective = effectiveDate;
    const todayNight = mkNight(effective, { hrv: 66, avgHr: 55, sol: 12, dur: 480 });
    sleepByDateRaw[effective] = [todayNight];
    primaryEpisodeByDateRaw[effective] = [todayNight];
    rhrMapRaw[effective] = 51;
    hrByDateRaw[effective] = opts.todayHr ?? mkDayHr(effective, 60);
    spo2MapRaw[effective] = [97, 96, 98];
    const todayStress = opts.todayStress ?? [];
    const stepsMapRaw: Record<string, number> = { [effective]: opts.todaySteps ?? 8200 };
    const hourlyStepsRaw: Dict[] = [
      { ts: localTs(effective, 8, 0), steps: 600 },
      { ts: localTs(effective, 12, 0), steps: 1400 },
      { ts: localTs(effective, 18, 0), steps: 2100 },
    ];
    const caloriesMapRaw: Record<string, number> = { [effective]: opts.deviceKcal ?? 420 };
    const workouts = opts.workouts ?? [];
    const todayWorkoutsRaw = workouts.filter((w) => w.date === effective);
    const overnightWindow = { startTime: todayNight.startTime, endTime: todayNight.endTime };
    const spo2Samples = [
      spo2(todayNight.startTime + 3600, 97),
      spo2(todayNight.startTime + 7200, 96),
      spo2(todayNight.startTime + 10800, 98),
    ];
    const assembledToday = qp.assembleDailySpo2FromBatch(
      spo2Samples,
      overnightWindow,
      Object.keys(baselineOvernightRaw).sort(),
      new Map(Object.entries(primaryEpisodeByDateRaw)),
      todayWorkoutsRaw,
    );
    const snapshot = {
      effectiveDate: effective,
      timeZone: TZ,
      todayInTz: effective,
      nowHourInTz: opts.nowHour ?? 10,
      profile: opts.profile ?? profile,
      sleepRows: opts.sleepRows ?? [todayNight, ...Object.values(sleepByDateRaw).flat()].filter((r) => r.date >= shift(effective, -60)),
      sleepByDate: new Map(Object.entries(sleepByDateRaw)),
      primaryEpisodeByDate: new Map(Object.entries(primaryEpisodeByDateRaw)),
      rhrMap: new Map(Object.entries(rhrMapRaw)),
      hrByDate: new Map(Object.entries(hrByDateRaw)),
      spo2Map: new Map(Object.entries(spo2MapRaw)),
      overnightSpo2Vals: opts.overnightSpo2Vals ?? [97, 96, 98],
      baselineOvernightSpo2ByDate: opts.baselineOvernightSpo2ByDate === false ? undefined : new Map(Object.entries(baselineOvernightRaw)),
      todayStressSamples: todayStress,
      stepsMap: new Map(Object.entries(stepsMapRaw)),
      todayHourlySteps: opts.hourlySteps ?? hourlyStepsRaw,
      caloriesMap: new Map(Object.entries(caloriesMapRaw)),
      allRecentWorkouts: workouts,
      todayWorkouts: assembledToday.todayWorkouts,
    };
    return snapshot;
  };

  const runWorkout = workoutRow({
    date: END,
    startTime: localTs(END, 7, 30),
    endTime: localTs(END, 8, 0),
    durationSec: 1800,
    distanceM: 5000,
    avgHr: 152,
    maxHr: 174,
    minHr: 110,
    avgCadence: 170,
    sportKey: 'outdoor_running',
    category: 'running',
    calories: 320,
  });
  const oldWorkout = workoutRow({
    date: shift(END, -3),
    startTime: localTs(shift(END, -3), 18, 0),
    endTime: localTs(shift(END, -3), 18, 30),
    durationSec: 1800,
    distanceM: 4800,
    avgHr: 150,
    maxHr: 170,
    minHr: 108,
    avgCadence: 168,
    sportKey: 'outdoor_running',
    category: 'running',
    calories: 300,
  });
  const stormStress = Array.from({ length: 30 }, (_, i) => stress(localTs(END, 8, 0) + i * 600, 55 + (i % 25)));

  // 空数据快照（全部空）
  const emptySnapshot = {
    effectiveDate: END,
    timeZone: TZ,
    todayInTz: END,
    nowHourInTz: 10,
    profile,
    sleepRows: [],
    sleepByDate: new Map(),
    primaryEpisodeByDate: new Map(),
    rhrMap: new Map(),
    hrByDate: new Map(),
    spo2Map: new Map(),
    overnightSpo2Vals: [],
    baselineOvernightSpo2ByDate: new Map(),
    todayStressSamples: [],
    stepsMap: new Map(),
    todayHourlySteps: [],
    caloriesMap: new Map(),
    allRecentWorkouts: [],
    todayWorkouts: [],
  };

  const overviewScenarios = [
    { name: 'normal_day', snapshot: buildBase(END, { workouts: [runWorkout, oldWorkout], todaySteps: 8200 }) },
    { name: 'empty_data', snapshot: emptySnapshot },
    {
      name: 'device_stress_and_heat_weather',
      snapshot: buildBase(END, {
        workouts: [
          workoutRow({
            ...runWorkout,
            weatherTempC: 31,
            weatherDewPointC: 24,
            weatherHumidityPct: 70,
            weatherCityId: '25.0,121.5',
          }),
        ],
        profile: defaultProfile({
          age: 35,
          sex: 'male',
          weightKg: 70,
          heightCm: 175,
          stressSource: 'device',
          weatherHeatAdjust: true,
          weatherLat: 25.04,
          weatherLon: 121.53,
          weatherTzOffsetMin: 480,
        }),
        todayStress: stormStress,
        nowHour: 21,
      }),
    },
  ];
  fixture.computeDailyOverview = overviewScenarios.map((s) => {
    const expected = core.computeDailyOverview(s.snapshot);
    return { name: s.name, input: safe(s.snapshot), expected: safe(expected) };
  });
  console.log(`computeDailyOverview: ${fixture.computeDailyOverview.length}`);
}

// ---------- 21) End-to-end: computeTrends snapshots ----------
{
  const localTs = (date: string, hh: number, mm = 0): number => {
    const parts = date.split('-').map(Number);
    return Math.floor(Date.UTC(parts[0], parts[1] - 1, parts[2], hh, mm, 0) / 1000) - 480 * 60;
  };
  const stagesSeq = (start: number, blocks: Array<[number, number]>): Dict[] => {
    let t = start;
    const out: Dict[] = [];
    for (const [mins, stage] of blocks) {
      out.push({ startTime: t, endTime: t + mins * 60, stage });
      t += mins * 60;
    }
    return out;
  };
  const mkNight = (wakeDate: string, opts: Dict = {}): Dict => {
    const start = localTs(shift(wakeDate, -1), 23, opts.bedMin ?? 0);
    const dur = opts.dur ?? 480;
    const deep = opts.deep ?? 105;
    const light = opts.light ?? 265;
    const rem = opts.rem ?? 90;
    const awake = opts.awake ?? 20;
    const eff = opts.eff ?? 96;
    return sleepRow({
      startTime: start,
      endTime: start + dur * 60,
      inBedStart: start,
      inBedEnd: start + dur * 60,
      inBedStartTs: start - 10 * 60,
      inBedEndTs: start + dur * 60,
      durationMin: dur,
      deepMin: deep,
      lightMin: light,
      remMin: rem,
      awakeMin: awake,
      efficiency: eff,
      stages: stagesSeq(start, [[light + rem - 30, 2], [deep, 3], [30, 4]]),
      avgHrvMs: opts.hrv === undefined ? 62 : opts.hrv,
      minHrvMs: opts.hrv === undefined || opts.hrv === null ? null : opts.hrv - 15,
      maxHrvMs: opts.hrv === undefined || opts.hrv === null ? null : opts.hrv + 18,
      hrvAnalysisTimeSec: 1200,
      avgHr: opts.avgHr === undefined ? 56 : opts.avgHr,
      breathRate: opts.breathRate === undefined ? 14.5 : opts.breathRate,
      breathQuality: opts.breathQuality === undefined ? 86 : opts.breathQuality,
      tzOffsetMin: 480,
      date: wakeDate,
    });
  };
  const mkDayHr = (date: string, endHr: number, base = 60, count = 48): Dict[] => {
    const out: Dict[] = [];
    for (let i = 0; i < count; i++) {
      const frac = i / Math.max(1, count - 1);
      out.push(hr(localTs(date, 8, 0) + i * 1200, Math.round(base + frac * endHr + (i % 4))));
    }
    return out;
  };

  const profile = defaultProfile({ age: 35, sex: 'male', weightKg: 70, heightCm: 175, baseSleepNeedMin: 450, stepGoal: 8000 });
  const endDate = END;
  const evalDates = Array.from({ length: 31 }, (_, i) => shift(endDate, -(30 - i)));
  const allDates = Array.from({ length: 91 }, (_, i) => shift(endDate, -(90 - i)));

  const buildSnapshot = (opts: Dict = {}) => {
    const sleepByDateRaw: Record<string, Dict[]> = {};
    const primaryRaw: Record<string, Dict[]> = {};
    const rhrRaw: Record<string, number> = {};
    const hrRaw: Record<string, Dict[]> = {};
    const spo2Raw: Record<string, number[]> = {};
    const overnightRaw: Record<string, number[]> = {};
    const stressRaw: Record<string, Dict[]> = {};
    const stepsRaw: Record<string, number> = {};
    const hourlyRaw: Record<string, Dict[]> = {};
    const caloriesRaw: Record<string, number> = {};
    const workouts: Dict[] = [];
    const emptyAll = opts.emptyAll === true;

    if (!emptyAll) {
      for (let idx = 0; idx < allDates.length; idx++) {
        const d = allDates[idx];
        const i = idx + 1;
        const night = mkNight(d, {
          hrv: 56 + (i % 8),
          avgHr: 54 + (i % 5),
          dur: 465 + (i % 5) * 5,
          deep: 96 + (i % 5) * 3,
          rem: 84 + (i % 4) * 3,
          bedMin: (i % 3) * 12,
        });
        sleepByDateRaw[d] = [night];
        primaryRaw[d] = [night];
        rhrRaw[d] = 51 + (i % 5);
        // 只给最近 70 天 HR（其余日期只有 RHR/sleep）
        if (idx >= allDates.length - 70) {
          hrRaw[d] = mkDayHr(d, 40 + (i % 4) * 10, 58 + (i % 3));
        }
        spo2Raw[d] = [96, 97, 98];
        overnightRaw[d] = [96, 97, 97 + (i % 2)];
        stepsRaw[d] = 6000 + (i % 10) * 400;
        hourlyRaw[d] = [
          { ts: localTs(d, 8, 0), steps: 500 + (i % 4) * 100 },
          { ts: localTs(d, 16, 0), steps: 1800 + (i % 5) * 200 },
        ];
        caloriesRaw[d] = 380 + (i % 6) * 30;
        if (idx % 3 === 0) {
          const isRun = (idx % 6) === 0;
          const start = localTs(d, 18, 0);
          workouts.push(
            isRun
              ? workoutRow({
                  date: d,
                  startTime: start,
                  endTime: start + 1800,
                  durationSec: 1800,
                  distanceM: 4800 + (i % 4) * 150,
                  avgHr: 148 + (i % 6),
                  maxHr: 170,
                  minHr: 108,
                  avgCadence: 168,
                  sportKey: 'outdoor_running',
                  category: 'running',
                  calories: 300 + (i % 5) * 10,
                })
              : workoutRow({
                  date: d,
                  startTime: start,
                  endTime: start + 1500,
                  durationSec: 1500,
                  distanceM: 2700,
                  avgHr: 112 + (i % 3),
                  avgCadence: 120,
                  sportKey: 'outdoor_walking',
                  category: 'walking',
                  zonesSec: { warmup: 300, fatBurn: 600, aerobic: 500, anaerobic: 0, extreme: 0 },
                  calories: 140,
                }),
          );
        }
        if (idx % 2 === 0 && idx >= allDates.length - 9) {
          stressRaw[d] = Array.from({ length: 20 }, (_, k) =>
            stress(localTs(d, 9, 0) + k * 600, 40 + ((k + i) % 40)),
          );
        }
      }
    }

    const sleepByDate = new Map(Object.entries(sleepByDateRaw));
    const primaryEpisodeByDate = new Map(Object.entries(primaryRaw));
    const rhrMap = new Map(Object.entries(rhrRaw));
    const hrByDate = new Map(Object.entries(hrRaw));
    const spo2Map = new Map(Object.entries(spo2Raw));
    const overnightSpo2ByDate = new Map(Object.entries(overnightRaw));
    const stressByDate = new Map(Object.entries(stressRaw));
    const stepsMap = new Map(Object.entries(stepsRaw));
    const hourlyStepsByDate = new Map(Object.entries(hourlyRaw));
    const caloriesMap = new Map(Object.entries(caloriesRaw));

    const datesForRange = opts.clampedDays ? Array.from({ length: opts.clampedDays }, (_, i) => shift(endDate, -(opts.clampedDays - 1 - i))) : evalDates;
    const rawRangeWorkouts = workouts.filter((w) => w.date >= datesForRange[0] && w.date <= endDate);
    const batchedSpo2: Dict[] = [];
    for (const d of evalDates) {
      const ep = primaryRaw[d];
      if (ep) {
        const night = ep[0];
        batchedSpo2.push(spo2(night.startTime + 3600, 97), spo2(night.startTime + 7200, 96), spo2(night.startTime + 10800, 98));
      }
    }
    const assembled = qp.assembleTrendsSpo2FromBatch(
      batchedSpo2,
      evalDates,
      primaryEpisodeByDate,
      rawRangeWorkouts,
    );
    return {
      clampedDays: opts.clampedDays ?? 7,
      endDate,
      todayInTz: opts.todayInTz ?? endDate,
      nowHourInTz: opts.nowHour ?? 10,
      evalDates,
      profile: opts.profile ?? profile,
      sleepByDate,
      primaryEpisodeByDate,
      rhrMap,
      hrByDate,
      spo2Map,
      overnightSpo2ByDate: assembled.overnightSpo2ByDate,
      stressByDate,
      stepsMap,
      hourlyStepsByDate,
      caloriesMap,
      allWorkouts: workouts,
      rangeWorkouts: assembled.rangeWorkouts,
    };
  };

  const emptySnapshot = {
    clampedDays: 7,
    endDate,
    todayInTz: endDate,
    nowHourInTz: 10,
    evalDates,
    profile,
    sleepByDate: new Map(),
    primaryEpisodeByDate: new Map(),
    rhrMap: new Map(),
    hrByDate: new Map(),
    spo2Map: new Map(),
    overnightSpo2ByDate: new Map(),
    stressByDate: new Map(),
    stepsMap: new Map(),
    hourlyStepsByDate: new Map(),
    caloriesMap: new Map(),
    allWorkouts: [],
    rangeWorkouts: [],
  };

  const trendsScenarios = [
    { name: 'thirty_day_default', snapshot: buildSnapshot({ clampedDays: 30 }) },
    { name: 'empty_data', snapshot: emptySnapshot },
    {
      name: 'device_stress_with_heat_profile',
      snapshot: buildSnapshot({
        clampedDays: 14,
        profile: defaultProfile({
          age: 35,
          sex: 'female',
          weightKg: 58,
          heightCm: 163,
          baseSleepNeedMin: 450,
          stressSource: 'device',
          weatherHeatAdjust: true,
          weatherLat: 25.04,
          weatherLon: 121.53,
          weatherTzOffsetMin: 480,
        }),
      }),
    },
  ];
  fixture.computeTrends = trendsScenarios.map((s) => ({
    name: s.name,
    input: safe(s.snapshot),
    expected: safe(core.computeTrends(s.snapshot)),
  }));
  console.log(`computeTrends: ${fixture.computeTrends.length}`);
}

// ---------- 22) End-to-end: buildDailyOverview / buildTrends 假 PulseDataReader ----------
{
  const localTs = (date: string, hh: number, mm = 0): number => {
    const parts = date.split('-').map(Number);
    return Math.floor(Date.UTC(parts[0], parts[1] - 1, parts[2], hh, mm, 0) / 1000) - 480 * 60;
  };
  const stagesSeq = (start: number, blocks: Array<[number, number]>): Dict[] => {
    let t = start;
    const out: Dict[] = [];
    for (const [mins, stage] of blocks) {
      out.push({ startTime: t, endTime: t + mins * 60, stage });
      t += mins * 60;
    }
    return out;
  };
  const mkNight = (wakeDate: string, opts: Dict = {}): Dict => {
    const start = localTs(shift(wakeDate, -1), 23, opts.bedMin ?? 0);
    const dur = opts.dur ?? 480;
    const deep = opts.deep ?? 105;
    const light = opts.light ?? 265;
    const rem = opts.rem ?? 90;
    const awake = opts.awake ?? 20;
    const eff = opts.eff ?? 96;
    return sleepRow({
      startTime: start,
      endTime: start + dur * 60,
      inBedStart: start,
      inBedEnd: start + dur * 60,
      inBedStartTs: start - 10 * 60,
      inBedEndTs: start + dur * 60,
      durationMin: dur,
      deepMin: deep,
      lightMin: light,
      remMin: rem,
      awakeMin: awake,
      efficiency: eff,
      stages: stagesSeq(start, [[light + rem - 30, 2], [deep, 3], [30, 4]]),
      avgHrvMs: opts.hrv === undefined ? 62 : opts.hrv,
      minHrvMs: opts.hrv === undefined || opts.hrv === null ? null : opts.hrv - 15,
      hrvAnalysisTimeSec: 1200,
      avgHr: opts.avgHr === undefined ? 56 : opts.avgHr,
      breathRate: opts.breathRate === undefined ? 14.5 : opts.breathRate,
      breathQuality: opts.breathQuality === undefined ? 86 : opts.breathQuality,
      tzOffsetMin: 480,
      date: wakeDate,
    });
  };
  const mkDayHr = (date: string, endHr: number, base = 60, count = 48): Dict[] => {
    const out: Dict[] = [];
    for (let i = 0; i < count; i++) {
      const frac = i / Math.max(1, count - 1);
      out.push(hr(localTs(date, 8, 0) + i * 1200, Math.round(base + frac * endHr + (i % 4))));
    }
    return out;
  };

  const profile = defaultProfile({ age: 35, sex: 'male', weightKg: 70, heightCm: 175, baseSleepNeedMin: 450, stepGoal: 8000 });
  const days = 45;
  const sleepRows: Dict[] = [];
  const rhrMap: Record<string, number> = {};
  const hrByDate: Record<string, Dict[]> = {};
  const spo2Map: Record<string, number[]> = {};
  const stressByDate: Record<string, Dict[]> = {};
  const stepsMap: Record<string, number> = {};
  const hourlyStepsByDate: Record<string, Dict[]> = {};
  const caloriesMap: Record<string, number> = {};
  const workouts: Dict[] = [];
  const batchedSpo2: Dict[] = [];
  for (let i = 0; i < days; i++) {
    const d = shift(END, -(days - 1 - i));
    const night = mkNight(d, { hrv: 56 + (i % 8), avgHr: 54 + (i % 5), dur: 465 + (i % 5) * 5, bedMin: (i % 3) * 12 });
    night.maxHrvMs = 76 + (i % 6);
    sleepRows.push(night);
    rhrMap[d] = 51 + (i % 5);
    hrByDate[d] = mkDayHr(d, 40 + (i % 4) * 10, 58 + (i % 3));
    spo2Map[d] = [96, 97, 98];
    batchedSpo2.push(
      spo2(night.startTime + 3600, 96 + (i % 2)),
      spo2(night.startTime + 7200, 97),
      spo2(night.startTime + 10800, 95 + (i % 3)),
    );
    stepsMap[d] = 6000 + (i % 10) * 400;
    hourlyStepsByDate[d] = [
      { ts: localTs(d, 8, 0), steps: 500 + (i % 4) * 100 },
      { ts: localTs(d, 16, 0), steps: 1800 + (i % 5) * 200 },
    ];
    caloriesMap[d] = 380 + (i % 6) * 30;
    if (i % 3 === 0) {
      const start = localTs(d, 18, 0);
      workouts.push(
        workoutRow({
          date: d,
          startTime: start,
          endTime: start + 1800,
          durationSec: 1800,
          distanceM: 4800 + (i % 4) * 150,
          avgHr: 148 + (i % 6),
          maxHr: 170,
          minHr: 108,
          avgCadence: 168,
          sportKey: 'outdoor_running',
          category: 'running',
          calories: 300 + (i % 5) * 10,
        }),
      );
    }
    if (i >= days - 3) {
      stressByDate[d] = Array.from({ length: 16 }, (_, k) =>
        stress(localTs(d, 9, 0) + k * 900, 35 + ((k + i * 3) % 45)),
      );
    }
  }
  // 额外今日运动（与 last workout 不重叠）
  const todayStart = localTs(END, 7, 0);
  workouts.push(
    workoutRow({
      date: END,
      startTime: todayStart,
      endTime: todayStart + 1800,
      durationSec: 1800,
      distanceM: 5000,
      avgHr: 152,
      maxHr: 174,
      minHr: 110,
      avgCadence: 170,
      sportKey: 'outdoor_running',
      category: 'running',
      calories: 320,
    }),
  );
  batchedSpo2.sort((a, b) => a.timestamp - b.timestamp);

  const data = {
    profile,
    sleepRows,
    rhrMap,
    hrByDate,
    spo2Map,
    stressByDate,
    stepsMap,
    hourlyStepsByDate,
    caloriesMap,
    workouts,
    batchedSpo2,
  };
  const dateOf = (ts: number) => core.formatDateInTz(ts, TZ);
  const listByRange = (o: Record<string, any>, s: string, e: string) => {
    const out = new Map<string, any>();
    for (const [k, v] of Object.entries(o)) if (k >= s && k <= e) out.set(k, v);
    return out;
  };
  const makeReader = () => ({
    getUserProfile: () => data.profile,
    getSleepSessionsByDateRange: (s: string, e: string) => data.sleepRows.filter((r) => r.date >= s && r.date <= e),
    getRestingHrRange: (s: string, e: string) => listByRange(data.rhrMap, s, e),
    getHeartRateByDateRange: (s: string, e: string) => listByRange(data.hrByDate, s, e),
    getSpO2ByDateRange: (s: string, e: string) => listByRange(data.spo2Map, s, e),
    getSpO2SamplesByTimestampRange: (startTs: number, endTs: number) =>
      data.batchedSpo2.filter((x) => x.timestamp >= startTs && x.timestamp <= endTs).map((x) => x.value),
    getSpO2SamplesWithTimestampsByDateRange: (s: string, e: string) =>
      data.batchedSpo2.filter((x) => {
        const d = dateOf(x.timestamp);
        return d >= s && d <= e;
      }),
    getStressByDateRange: (s: string, e: string) => listByRange(data.stressByDate, s, e),
    getStepsByDateRange: (s: string, e: string) => listByRange(data.stepsMap, s, e),
    getHourlyStepsByDateRange: (s: string, e: string) => listByRange(data.hourlyStepsByDate, s, e),
    getCaloriesByDateRange: (s: string, e: string) => listByRange(data.caloriesMap, s, e),
    getWorkoutsByDateRange: (s: string, e: string) => data.workouts.filter((w) => w.date >= s && w.date <= e),
  });

  // 参考 buildDailyOverview / buildTrends 内部调用 plan*QueryWindow(targetDate, timeZone) 不传 nowSec，
  // 依赖 Date.now()；生成端临时冻结 Date.now，Swift 侧注入同一个 fixedNowSec。
  const realNow = Date.now;
  const fixedMs = fixedNowSec * 1000;
  Date.now = () => fixedMs;
  try {
    const dailyReader = makeReader();
    const dailyOverview = core.buildDailyOverview(dailyReader, END, TZ);
    const trendsReader = makeReader();
    const trends7 = core.buildTrends(trendsReader, 7, END, 'u', TZ);
    fixture.buildDailyOverview = [
      {
        name: 'fake_reader_fixed_now',
        input: safe({ data, targetDate: END, timeZone: TZ, nowSec: fixedNowSec }),
        expected: safe(dailyOverview),
      },
    ];
    fixture.buildTrends = [
      {
        name: 'fake_reader_fixed_now_days7',
        input: safe({ data, days: 7, endDate: END, timeZone: TZ, nowSec: fixedNowSec }),
        expected: safe(trends7),
      },
    ];
  } finally {
    Date.now = realNow;
  }
  console.log(`buildDailyOverview: ${fixture.buildDailyOverview.length}, buildTrends: ${fixture.buildTrends.length}`);
}

const outPath = resolve(__dirname, 'fixtures/analytics-b.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture), 'utf8');
console.log(`wrote ${outPath}`);
