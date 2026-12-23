/**
 * 从原项目 `D:/Projects/miband-pulse` 的 TypeScript 统计内核导出一致性测试向量（M3-3）。
 * 用法：node --experimental-strip-types tools/export-fitness-vectors.mjs [原项目 core/src 路径]
 *
 * 覆盖模块：
 *  - analytics/trainingLoad.ts —— 训练负荷 ACWR + 每日目标负荷区间；
 *  - analytics/fitness.ts —— VO2max / 心肺适能 / 趋势序列（含依赖 weather/heatStress.ts）；
 *  - analytics/comparison.ts —— 目标日 vs 前 7/30 天基线对比表；
 *  - analytics/healthMonitor.ts —— 生理异常雷达。
 *
 * 做法与其它导出脚本相同：把依赖的少量 TS 源文件复制到临时目录，把 `from '...js'` 改写为 `.ts`、
 * 纯类型 import 改 `import type`，用 Node 类型剥离直接运行原版实现。
 * 所有输入均为虚构样本，不含真实账号、凭证或设备标识。
 */
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const coreSrc = process.argv[2] ?? resolve(here, '../../miband-pulse/packages/core/src');

const tmp = mkdtempSync(join(tmpdir(), 'mihealth-ts3-'));
const FILES = [
  'analytics/trainingLoad.ts',
  'analytics/fitness.ts',
  'analytics/comparison.ts',
  'analytics/healthMonitor.ts',
  'analytics/recovery.ts',
  'analytics/strain.ts',
  'weather/heatStress.ts',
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
  // trainingLoad.ts 只用到 RecoveryResult 的类型
  rewritten = rewritten.replace(
    /import\s+\{\s*RecoveryResult\s*\}\s+from\s+(['"][^'"]*recovery\.ts['"])/g,
    'import type { RecoveryResult } from $1',
  );
  const dest = resolve(tmp, rel);
  mkdirSync(dirname(dest), { recursive: true });
  writeFileSync(dest, rewritten, 'utf8');
}

const trainingLoad = await import(pathToFileURL(resolve(tmp, 'analytics/trainingLoad.ts')).href);
const fitness = await import(pathToFileURL(resolve(tmp, 'analytics/fitness.ts')).href);
const comparison = await import(pathToFileURL(resolve(tmp, 'analytics/comparison.ts')).href);
const healthMonitor = await import(pathToFileURL(resolve(tmp, 'analytics/healthMonitor.ts')).href);
const heatStress = await import(pathToFileURL(resolve(tmp, 'weather/heatStress.ts')).href);

// ---------- 确定性伪随机样本（线性同余），仅用于生成输入 ----------
function lcg(seed) {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

// ================= trainingLoad =================

const BASE_DATE = '2026-12-23';

function dateAt(deltaDays) {
  const [y, m, d] = BASE_DATE.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + deltaDays));
  const yy = dt.getUTCFullYear();
  const mm = String(dt.getUTCMonth() + 1).padStart(2, '0');
  const dd = String(dt.getUTCDate()).padStart(2, '0');
  return `${yy}-${mm}-${dd}`;
}

/** 生成一段每日负荷序列：days 天，其中 wearable 缺失日由 missingRatio 决定。 */
function loadSeries(seed, days, opts = {}) {
  const rnd = lcg(seed);
  const missingRatio = opts.missingRatio ?? 0;
  const baseTrimp = opts.baseTrimp ?? 60;
  const trimpJitter = opts.trimpJitter ?? 40;
  const aerobicBase = opts.aerobicBase ?? 30;
  const leadingMissing = opts.leadingMissing ?? 0;
  const tailMissing = opts.tailMissing ?? 0;
  const out = [];
  for (let i = 0; i < days; i++) {
    const isLeading = i < leadingMissing;
    const isTail = i >= days - tailMissing;
    const hasHrData = !isLeading && !isTail && rnd() >= missingRatio;
    const rawTrimp = hasHrData
      ? Math.max(0, Math.round(baseTrimp + (rnd() - 0.5) * 2 * trimpJitter))
      : 0;
    out.push({
      date: dateAt(i - days + 1),
      rawTrimp,
      strainPct: hasHrData ? Math.min(100, Math.round((rawTrimp / 180) * 100)) : 0,
      aerobicMin: hasHrData ? Math.round(aerobicBase + rnd() * 20) : 0,
      hasHrData,
    });
  }
  return out;
}

function withPartial(entries, isPartialDay = true) {
  if (entries.length === 0) return entries;
  const copy = entries.map((e) => ({ ...e }));
  copy[copy.length - 1].isPartialDay = isPartialDay;
  return copy;
}

const loadCases = [
  { name: 'empty', entries: [] },
  { name: 'no_hr_data', entries: loadSeries(11, 28, { missingRatio: 1 }) },
  { name: 'single_day', entries: loadSeries(12, 1) },
  { name: 'seven_days', entries: loadSeries(13, 7) },
  { name: 'fourteen_days', entries: loadSeries(14, 14) },
  { name: 'twenty_eight_days', entries: loadSeries(15, 28) },
  { name: 'fifty_six_days', entries: loadSeries(16, 56) },
  { name: 'ninety_days_window_clamped', entries: loadSeries(17, 90) },
  { name: 'leading_missing_10', entries: loadSeries(18, 40, { leadingMissing: 10 }) },
  { name: 'tail_missing_5', entries: loadSeries(19, 40, { tailMissing: 5 }) },
  { name: 'short_non_wear_gap', entries: loadSeries(20, 40, { missingRatio: 0.2 }) },
  { name: 'all_missing_but_one', entries: loadSeries(21, 28, { missingRatio: 1, tailMissing: 27 }).map((e, i) => (i === 0 ? { ...e, hasHrData: true, rawTrimp: 80, aerobicMin: 30, strainPct: 44 } : e)) },
  { name: 'zero_trimp_days', entries: loadSeries(22, 30).map((e, i) => (i % 3 === 0 ? { ...e, rawTrimp: 0 } : e)) },
  { name: 'negative_trimp', entries: loadSeries(23, 30).map((e, i) => (i % 5 === 0 ? { ...e, rawTrimp: -20 } : e)) },
  { name: 'huge_trimp', entries: loadSeries(24, 30).map((e, i) => (i % 7 === 0 ? { ...e, rawTrimp: 5000 } : e)) },
  { name: 'nan_trimp', entries: loadSeries(25, 30).map((e, i) => (i % 6 === 0 ? { ...e, rawTrimp: Number.NaN } : e)) },
  { name: 'partial_today', entries: withPartial(loadSeries(26, 30)) },
  { name: 'partial_today_zero_trimp', entries: withPartial(loadSeries(27, 30)).map((e, i, arr) => (i === arr.length - 1 ? { ...e, rawTrimp: 0, aerobicMin: 0, strainPct: 0, hasHrData: true } : e)) },
  { name: 'partial_today_no_hr', entries: withPartial(loadSeries(28, 30)).map((e, i, arr) => (i === arr.length - 1 ? { ...e, hasHrData: false } : e)) },
  { name: 'partial_single_day', entries: withPartial(loadSeries(29, 1)) },
  { name: 'high_load_overreaching', entries: loadSeries(30, 40, { baseTrimp: 150, trimpJitter: 30 }).map((e, i, arr) => (i >= arr.length - 7 ? { ...e, rawTrimp: 300 } : e)) },
  { name: 'low_load_undertraining', entries: loadSeries(31, 40, { baseTrimp: 60, trimpJitter: 20 }).map((e, i, arr) => (i >= arr.length - 7 ? { ...e, rawTrimp: 5 } : e)) },
  { name: 'long_non_wear_gap', entries: loadSeries(32, 60, { missingRatio: 0 }).map((e, i) => (i >= 20 && i < 32 ? { ...e, hasHrData: false, rawTrimp: 0, aerobicMin: 0, strainPct: 0 } : e)) },
];

// 目标负荷区间：覆盖全部分区 × 负荷状态 × 健康告警组合
const targetCases = [];
const zones = ['green', 'yellow', 'red', 'calibrating', 'pending'];
const statuses = ['calibrating', 'undertraining', 'maintaining', 'productive', 'overreaching'];
const scores = [null, 60, 84, 85, 99];
for (const recoveryZone of zones) {
  for (const status of statuses) {
    for (const healthAlert of [false, true]) {
      for (const recoveryScore of scores) {
        for (const currentStrainPct of [0, 20, 45, 70, 100]) {
          // 组合过多，抽样保留有代表性的子集
          if ((recoveryScore !== null && recoveryScore !== 85 && currentStrainPct !== 45) && !healthAlert) continue;
          targetCases.push({
            name: `${recoveryZone}_${status}_${healthAlert ? 'alert' : 'ok'}_${recoveryScore}_${currentStrainPct}`,
            input: {
              recoveryScore,
              recoveryZone,
              currentStrainPct,
              trainingLoad: {
                acuteTrimp7d: 50,
                chronicTrimp28d: 48,
                acwr: 1.04,
                status,
                activeSpanDays: 28,
                wornDays: 26,
                calibrating: status === 'calibrating',
                weeklyTrimpTotal: 320,
                weeklyAerobicMin: 140,
                weeklyAerobicGoalMin: 150,
              },
              healthAlert,
            },
          });
        }
      }
    }
  }
}

// ================= fitness =================

function workout(o) {
  return {
    startTime: o.startTime,
    endTime: o.endTime ?? o.startTime + o.durationSec,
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
    tzOffsetMin: o.tzOffsetMin ?? null,
    weatherTempC: o.weatherTempC ?? null,
    weatherHumidityPct: o.weatherHumidityPct ?? null,
    weatherDewPointC: o.weatherDewPointC ?? null,
    weatherCityId: o.weatherCityId ?? null,
  };
}

const T0 = 1798000000; // 虚构基准 epoch 秒

/** 一条合格的平地户外跑。 */
function flatRun(overrides = {}) {
  return workout({
    startTime: T0,
    durationSec: 2400,
    distanceM: 8000,
    avgHr: 150,
    avgCadence: 170,
    zonesSec: { warmup: 300, fatBurn: 600, aerobic: 900, anaerobic: 400, extreme: 100 },
    ...overrides,
  });
}

/** 一条合格的平地快走。 */
function flatWalk(overrides = {}) {
  return workout({
    startTime: T0,
    durationSec: 1800,
    distanceM: 3000,
    avgHr: 110,
    sportKey: 'walking',
    category: 'walking',
    ...overrides,
  });
}

const ewmaCases = [
  { name: 'empty', values: [] },
  { name: 'single', values: [42.5] },
  { name: 'two', values: [40, 50] },
  { name: 'three', values: [40, 50, 60] },
  { name: 'clamped_up', values: [40, 40, 90] },
  { name: 'clamped_down', values: [60, 60, 10] },
  { name: 'ten_sessions', values: [45, 46, 44, 47, 48, 46, 49, 50, 48, 51] },
  { name: 'noisy', values: [30, 70, 35, 75, 40, 80, 45, 85, 50, 90] },
  { name: 'negative', values: [-10, 20, 30] },
  { name: 'zero', values: [0, 0, 0] },
];

const hillyCases = [
  { name: 'no_distance', w: { distanceM: null, elevationGainM: 100, elevationLossM: 100 }, mode: 'running' },
  { name: 'zero_distance', w: { distanceM: 0, elevationGainM: 100, elevationLossM: 100 }, mode: 'running' },
  { name: 'nan_distance', w: { distanceM: Number.NaN, elevationGainM: 100, elevationLossM: 100 }, mode: 'running' },
  { name: 'no_elevation', w: { distanceM: 8000, elevationGainM: null, elevationLossM: null }, mode: 'running' },
  { name: 'flat_run', w: { distanceM: 8000, elevationGainM: 40, elevationLossM: 35 }, mode: 'running' },
  { name: 'hilly_run', w: { distanceM: 8000, elevationGainM: 400, elevationLossM: 380 }, mode: 'running' },
  { name: 'hilly_run_boundary_30', w: { distanceM: 10000, elevationGainM: 300, elevationLossM: 0 }, mode: 'running' },
  { name: 'hilly_run_boundary_31', w: { distanceM: 10000, elevationGainM: 310, elevationLossM: 0 }, mode: 'running' },
  { name: 'run_min_abs_49', w: { distanceM: 1000, elevationGainM: 49, elevationLossM: 0 }, mode: 'running' },
  { name: 'run_min_abs_50', w: { distanceM: 1000, elevationGainM: 50, elevationLossM: 0 }, mode: 'running' },
  { name: 'net_grade_run', w: { distanceM: 8000, elevationGainM: 300, elevationLossM: 100 }, mode: 'running' },
  { name: 'net_grade_run_boundary', w: { distanceM: 8000, elevationGainM: 160, elevationLossM: 0 }, mode: 'running' },
  { name: 'gps_spike_ignored', w: { distanceM: 8000, elevationGainM: 9000, elevationLossM: 9000 }, mode: 'running' },
  { name: 'negative_elevation', w: { distanceM: 8000, elevationGainM: -50, elevationLossM: -50 }, mode: 'running' },
  { name: 'over_10000', w: { distanceM: 8000, elevationGainM: 10001, elevationLossM: 0 }, mode: 'running' },
  { name: 'exactly_10000', w: { distanceM: 20000, elevationGainM: 10000, elevationLossM: 0 }, mode: 'running' },
  { name: 'nan_elevation', w: { distanceM: 8000, elevationGainM: Number.NaN, elevationLossM: null }, mode: 'running' },
  { name: 'flat_walk', w: { distanceM: 3000, elevationGainM: 30, elevationLossM: 28 }, mode: 'walking' },
  { name: 'hilly_walk', w: { distanceM: 3000, elevationGainM: 200, elevationLossM: 190 }, mode: 'walking' },
  { name: 'walk_boundary_25', w: { distanceM: 4000, elevationGainM: 100, elevationLossM: 0 }, mode: 'walking' },
  { name: 'walk_boundary_26', w: { distanceM: 4000, elevationGainM: 104, elevationLossM: 0 }, mode: 'walking' },
  { name: 'walk_min_abs_39', w: { distanceM: 1000, elevationGainM: 39, elevationLossM: 0 }, mode: 'walking' },
  { name: 'walk_min_abs_40', w: { distanceM: 1000, elevationGainM: 40, elevationLossM: 0 }, mode: 'walking' },
  { name: 'net_grade_walk', w: { distanceM: 3000, elevationGainM: 120, elevationLossM: 20 }, mode: 'walking' },
  { name: 'downhill_only', w: { distanceM: 8000, elevationGainM: 0, elevationLossM: 300 }, mode: 'running' },
];

const oxygenCostCases = [0, 60, 89, 90, 100, 120, 133, 133.9, 134, 134.1, 200, 350, 1000, -50, Number.NaN];

// 单次训练 VO2 评估：覆盖所有门槛与排除路径
const vo2EvalCases = [];
const baseCtx = { actualAge: 30, sex: 'male', maxHrUsed: 187, restingHrUsed: 55, weightKg: 70 };

function pushEval(name, w, ctxOverrides = {}, applyHeatAdjustment = false) {
  vo2EvalCases.push({
    name,
    workout: w,
    ctx: { ...baseCtx, ...ctxOverrides, applyHeatAdjustment },
  });
}

pushEval('flat_run_ok', flatRun());
pushEval('flat_run_heat', flatRun({ weatherTempC: 32, weatherHumidityPct: 70, weatherDewPointC: 26 }), {}, true);
pushEval('flat_run_heat_off', flatRun({ weatherTempC: 32, weatherHumidityPct: 70, weatherDewPointC: 26 }));
pushEval('run_no_avg_hr', flatRun({ avgHr: null }));
// 注意：Swift 侧 WorkoutRecord 的 avgHr / zonesSec 是 Int，无法表达 NaN，
// 因此不导出这两类非有限整数样本（TS 侧的 `Number.isFinite` 守卫在 Swift 侧由可选性覆盖）。
pushEval('run_zero_duration', flatRun({ durationSec: 0 }));
pushEval('run_negative_duration', flatRun({ durationSec: -100 }));
pushEval('run_no_distance', flatRun({ distanceM: null }));
pushEval('run_zero_distance', flatRun({ distanceM: 0 }));
pushEval('run_short_duration_899', flatRun({ durationSec: 899 }));
pushEval('run_duration_900', flatRun({ durationSec: 900 }));
pushEval('run_short_distance_1499', flatRun({ distanceM: 1499 }));
pushEval('run_distance_1500', flatRun({ distanceM: 1500 }));
pushEval('run_slow_speed_89', flatRun({ distanceM: 1500, durationSec: 1020 }));
pushEval('run_speed_90', flatRun({ distanceM: 1500, durationSec: 1000 }));
pushEval('run_fast_speed_351', flatRun({ distanceM: 10530, durationSec: 1800 }));
pushEval('run_speed_350', flatRun({ distanceM: 10500, durationSec: 1800 }));
pushEval('run_low_cadence_114', flatRun({ avgCadence: 114 }));
pushEval('run_cadence_115', flatRun({ avgCadence: 115 }));
pushEval('run_cadence_zero', flatRun({ avgCadence: 0 }));
pushEval('run_cadence_null', flatRun({ avgCadence: null }));
pushEval('run_low_hrr', flatRun({ avgHr: 120 }));
pushEval('run_high_hrr', flatRun({ avgHr: 186 }));
pushEval('run_hilly_excluded', flatRun({ elevationGainM: 400, elevationLossM: 380 }));
pushEval('run_zone_coverage_low', flatRun({ zonesSec: { warmup: 100, fatBurn: 100, aerobic: 0, anaerobic: 0, extreme: 0 } }));
pushEval('run_zone_coverage_ok', flatRun({ zonesSec: { warmup: 600, fatBurn: 700, aerobic: 400, anaerobic: 0, extreme: 0 } }));
pushEval('run_zone_all_zero', flatRun({ zonesSec: { warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 } }));
pushEval('run_trail', flatRun({ sportKey: 'trail_running', category: 'trail running' }));
pushEval('run_indoor', flatRun({ sportKey: 'indoor_running', category: 'indoor running' }));
pushEval('run_treadmill', flatRun({ sportKey: 'treadmill', category: 'treadmill running' }));
pushEval('run_mountain', flatRun({ sportKey: 'mountain_running', category: 'mountain running' }));
pushEval('run_cross_country', flatRun({ sportKey: 'cross_country', category: 'cross_country running' }));
pushEval('run_hike', flatRun({ sportKey: 'hike', category: 'running hike' }));
pushEval('run_walk_text', flatRun({ sportKey: 'walk_run', category: 'running walk' }));
pushEval('run_rhr_too_low', flatRun(), { restingHrUsed: 29 });
pushEval('run_rhr_too_close', flatRun(), { restingHrUsed: 167 });
pushEval('run_rhr_nan', flatRun(), { restingHrUsed: Number.NaN });
pushEval('run_age_17', flatRun(), { actualAge: 17 });
pushEval('run_age_18', flatRun(), { actualAge: 18 });

pushEval('walk_ok', flatWalk());
pushEval('walk_no_weight', flatWalk(), { weightKg: null });
pushEval('walk_weight_29', flatWalk(), { weightKg: 29 });
pushEval('walk_weight_30', flatWalk(), { weightKg: 30 });
pushEval('walk_weight_251', flatWalk(), { weightKg: 251 });
pushEval('walk_weight_250', flatWalk(), { weightKg: 250 });
pushEval('walk_weight_nan', flatWalk(), { weightKg: Number.NaN });
pushEval('walk_sex_female', flatWalk(), { sex: 'female' });
pushEval('walk_sex_other', flatWalk(), { sex: 'other' });
pushEval('walk_short_duration_899', flatWalk({ durationSec: 899 }));
pushEval('walk_short_distance_1599', flatWalk({ distanceM: 1599 }));
pushEval('walk_distance_1600', flatWalk({ distanceM: 1600 }));
pushEval('walk_slow_speed_82', flatWalk({ distanceM: 1600, durationSec: 1180 }));
pushEval('walk_speed_83', flatWalk({ distanceM: 1660, durationSec: 1200 }));
pushEval('walk_fast_speed_126', flatWalk({ distanceM: 3780, durationSec: 1800 }));
pushEval('walk_speed_125', flatWalk({ distanceM: 3750, durationSec: 1800 }));
pushEval('walk_low_hrr', flatWalk({ avgHr: 85 }));
pushEval('walk_high_hrr', flatWalk({ avgHr: 160 }));
pushEval('walk_hilly_excluded', flatWalk({ elevationGainM: 200, elevationLossM: 190 }));
pushEval('walk_indoor', flatWalk({ sportKey: 'indoor_walking', category: 'indoor walking' }));
pushEval('walk_treadmill', flatWalk({ sportKey: 'treadmill_walk', category: 'treadmill walk' }));
pushEval('walk_trail', flatWalk({ sportKey: 'trail_walk', category: 'trail walking' }));
pushEval('walk_mountain', flatWalk({ sportKey: 'mountain_walk', category: 'mountain walking' }));
pushEval('walk_hike', flatWalk({ sportKey: 'hike', category: 'walk hike' }));
pushEval('walk_zone_coverage_low', flatWalk({ zonesSec: { warmup: 100, fatBurn: 100, aerobic: 0, anaerobic: 0, extreme: 0 } }));
pushEval('walk_zone_coverage_ok', flatWalk({ zonesSec: { warmup: 400, fatBurn: 400, aerobic: 0, anaerobic: 0, extreme: 0 } }));
pushEval('other_sport_cycling', workout({ startTime: T0, durationSec: 2400, distanceM: 10000, avgHr: 140, sportKey: 'cycling', category: 'cycling' }));
pushEval('other_sport_swimming', workout({ startTime: T0, durationSec: 2400, distanceM: 2000, avgHr: 140, sportKey: 'swimming', category: 'swimming' }));

// 心肺适能汇总
const cardioCases = [];
function pushCardio(name, input) {
  cardioCases.push({ name, input });
}

/** 生成 n 条合格的跑步，startTime 递增。 */
function runSet(n, overrides = {}) {
  const out = [];
  for (let i = 0; i < n; i++) {
    out.push(flatRun({ startTime: T0 + i * 86400, avgHr: 145 + (i % 5), distanceM: 8000 + i * 100, ...overrides }));
  }
  return out;
}

function walkSet(n, overrides = {}) {
  const out = [];
  for (let i = 0; i < n; i++) {
    out.push(flatWalk({ startTime: T0 + i * 86400, avgHr: 105 + (i % 5), ...overrides }));
  }
  return out;
}

pushCardio('no_workouts', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: [] });
pushCardio('rhr_null', { age: 30, sex: 'male', restingHrBaseline: null, workouts: runSet(3) });
pushCardio('rhr_too_low', { age: 30, sex: 'male', restingHrBaseline: 29, workouts: runSet(3) });
pushCardio('rhr_too_close', { age: 30, sex: 'male', restingHrBaseline: 170, workouts: runSet(3) });
pushCardio('rhr_nan', { age: 30, sex: 'male', restingHrBaseline: Number.NaN, workouts: runSet(3) });
pushCardio('age_nan', { age: Number.NaN, sex: 'male', restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('age_5', { age: 5, sex: 'male', restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('age_12', { age: 12, sex: 'male', restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('age_150', { age: 150, sex: 'male', restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('age_30_5', { age: 30.5, sex: 'male', restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('custom_max_hr', { age: 30, sex: 'male', customMaxHr: 190, restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('custom_max_hr_too_low', { age: 30, sex: 'male', customMaxHr: 119, restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('custom_max_hr_too_high', { age: 30, sex: 'male', customMaxHr: 231, restingHrBaseline: 55, workouts: runSet(3) });
pushCardio('sex_female', { age: 30, sex: 'female', restingHrBaseline: 55, workouts: runSet(5) });
pushCardio('sex_other', { age: 30, sex: 'other', restingHrBaseline: 55, workouts: runSet(5) });
pushCardio('one_run', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: runSet(1) });
pushCardio('two_runs', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: runSet(2) });
pushCardio('ten_runs', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: runSet(10) });
pushCardio('fifteen_runs_capped', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: runSet(15) });
pushCardio('walks_only', { age: 30, sex: 'male', restingHrBaseline: 55, weightKg: 70, workouts: walkSet(4) });
pushCardio('walks_no_weight', { age: 30, sex: 'male', restingHrBaseline: 55, weightKg: null, workouts: walkSet(4) });
pushCardio('runs_and_walks', { age: 30, sex: 'male', restingHrBaseline: 55, weightKg: 70, workouts: [...runSet(3), ...walkSet(3)] });
pushCardio('all_hilly', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: runSet(4, { elevationGainM: 400, elevationLossM: 380 }) });
pushCardio('some_hilly', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: [...runSet(3), ...runSet(2, { elevationGainM: 400, elevationLossM: 380 }).map((w, i) => ({ ...w, startTime: T0 + (10 + i) * 86400 }))] });
pushCardio('duplicate_workouts', { age: 30, sex: 'male', restingHrBaseline: 55, workouts: [flatRun(), flatRun(), flatRun()] });
pushCardio('heat_adjusted', { age: 30, sex: 'male', restingHrBaseline: 55, applyHeatAdjustment: true, workouts: runSet(3, { weatherTempC: 33, weatherHumidityPct: 75, weatherDewPointC: 28 }) });
pushCardio('heat_not_adjusted', { age: 30, sex: 'male', restingHrBaseline: 55, applyHeatAdjustment: false, workouts: runSet(3, { weatherTempC: 33, weatherHumidityPct: 75, weatherDewPointC: 28 }) });
pushCardio('young_age_fit', { age: 20, sex: 'male', restingHrBaseline: 50, workouts: runSet(6) });
pushCardio('old_age', { age: 75, sex: 'female', restingHrBaseline: 60, weightKg: 60, workouts: walkSet(6) });

// 趋势序列
const seriesCases = [];
function pushSeries(name, input) {
  seriesCases.push({ name, input });
}

function datedRun(date, startTime, overrides = {}) {
  return { ...flatRun({ startTime, ...overrides }), date };
}
function datedWalk(date, startTime, overrides = {}) {
  return { ...flatWalk({ startTime, ...overrides }), date };
}

const RANGE_START = dateAt(-20);
const END_DATE = BASE_DATE;

pushSeries('empty', {
  age: 30,
  sex: 'male',
  workouts: [],
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('runs_in_range', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2, 3, 4].map((i) => datedRun(dateAt(-18 + i * 4), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('runs_before_range_seed_ewma', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2, 3, 4, 5].map((i) => datedRun(dateAt(-40 + i * 5), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('after_end_date_excluded', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2].map((i) => datedRun(dateAt(-2 + i * 2), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: dateAt(-5),
});
pushSeries('rhr_null_skipped', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2].map((i) => datedRun(dateAt(-10 + i * 3), T0 + i * 86400)),
  resolveRhrForDate: (d) => (d === dateAt(-10) ? null : 55),
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('rhr_nan_skipped', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2].map((i) => datedRun(dateAt(-10 + i * 3), T0 + i * 86400)),
  resolveRhrForDate: (d) => (d === dateAt(-7) ? Number.NaN : 55),
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('custom_max_hr_resolver', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2].map((i) => datedRun(dateAt(-10 + i * 3), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  resolveMaxHrForDate: (d) => (d < dateAt(-8) ? 185 : 190),
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('walks_preferred', {
  age: 30,
  sex: 'male',
  weightKg: 70,
  workouts: [0, 1, 2].map((i) => datedWalk(dateAt(-10 + i * 3), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
  preferredMethod: 'walking_calibrated',
});
pushSeries('runs_preferred_but_only_walks', {
  age: 30,
  sex: 'male',
  weightKg: 70,
  workouts: [0, 1, 2].map((i) => datedWalk(dateAt(-10 + i * 3), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
  preferredMethod: 'running_calibrated',
});
pushSeries('walks_preferred_but_only_runs', {
  age: 30,
  sex: 'male',
  workouts: [0, 1, 2].map((i) => datedRun(dateAt(-10 + i * 3), T0 + i * 86400)),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
  preferredMethod: 'walking_calibrated',
});
pushSeries('mixed_auto_prefers_runs', {
  age: 30,
  sex: 'male',
  weightKg: 70,
  workouts: [
    datedRun(dateAt(-12), T0),
    datedWalk(dateAt(-10), T0 + 86400),
    datedRun(dateAt(-8), T0 + 2 * 86400),
    datedWalk(dateAt(-6), T0 + 3 * 86400),
  ],
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('invalid_distance_skipped', {
  age: 30,
  sex: 'male',
  workouts: [
    datedRun(dateAt(-12), T0),
    datedRun(dateAt(-10), T0 + 86400, { distanceM: 0 }),
    datedRun(dateAt(-8), T0 + 2 * 86400),
  ],
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
});
pushSeries('with_weather', {
  age: 30,
  sex: 'male',
  workouts: [0, 1].map((i) =>
    datedRun(dateAt(-10 + i * 4), T0 + i * 86400, {
      weatherTempC: 30 - i * 15,
      weatherHumidityPct: 70,
      weatherDewPointC: 24 - i * 10,
    }),
  ),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
  applyHeatAdjustment: true,
});
pushSeries('heat_adjusted_flag', {
  age: 30,
  sex: 'male',
  workouts: [0, 1].map((i) =>
    datedRun(dateAt(-10 + i * 4), T0 + i * 86400, { weatherTempC: 34, weatherHumidityPct: 80, weatherDewPointC: 30 }),
  ),
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
  applyHeatAdjustment: true,
});
pushSeries('out_of_order_input', {
  age: 30,
  sex: 'male',
  workouts: [
    datedRun(dateAt(-6), T0 + 2 * 86400),
    datedRun(dateAt(-12), T0),
    datedRun(dateAt(-9), T0 + 86400),
  ],
  resolveRhrForDate: () => 55,
  rangeStart: RANGE_START,
  endDate: END_DATE,
});

// ================= comparison =================

function dailyPoint(date, o = {}) {
  return {
    date,
    recoveryScore: o.recoveryScore ?? null,
    hrvMs: o.hrvMs ?? null,
    restingHrBpm: o.restingHrBpm ?? null,
    sleepDurationMin: o.sleepDurationMin ?? 0,
    spo2Avg: o.spo2Avg ?? null,
    steps: o.steps ?? 0,
    activeCalories: o.activeCalories ?? 0,
    strainPct: o.strainPct ?? 0,
    rawTrimp: o.rawTrimp ?? null,
    stressAvg: o.stressAvg ?? null,
  };
}

function priorDays(count, overrides = {}) {
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push(
      dailyPoint(dateAt(-(count - i)), {
        recoveryScore: 70 + (i % 10),
        hrvMs: 50 + (i % 8),
        restingHrBpm: 55 + (i % 5),
        sleepDurationMin: 420 + (i % 60),
        spo2Avg: 96 + (i % 3),
        steps: 8000 + i * 200,
        activeCalories: 400 + i * 10,
        strainPct: 40 + (i % 20),
        rawTrimp: 80 + i,
        stressAvg: 35 + (i % 15),
        ...(typeof overrides === 'function' ? overrides(i) : overrides),
      }),
    );
  }
  return out;
}

const comparisonCases = [];
function pushComparison(name, input) {
  comparisonCases.push({ name, input });
}

pushComparison('empty', { targetDate: BASE_DATE, isTargetToday: true, dailyPoints: [] });
pushComparison('target_only', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [dailyPoint(BASE_DATE, { recoveryScore: 80, hrvMs: 55, restingHrBpm: 52, sleepDurationMin: 450, spo2Avg: 97, steps: 9000, activeCalories: 500, strainPct: 55, rawTrimp: 100, stressAvg: 40 })],
});
pushComparison('full_30d', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [...priorDays(30), dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 })],
});
pushComparison('full_30d_not_today', {
  targetDate: BASE_DATE,
  isTargetToday: false,
  dailyPoints: [...priorDays(30), dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 })],
});
pushComparison('seven_day_window_only', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [...priorDays(7), dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 })],
});
pushComparison('target_out_of_range_points', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    ...priorDays(30),
    dailyPoint(dateAt(-45), { recoveryScore: 10, hrvMs: 10, restingHrBpm: 120, sleepDurationMin: 100, spo2Avg: 80, steps: 100, activeCalories: 10, strainPct: 5, rawTrimp: 5, stressAvg: 90 }),
    dailyPoint(dateAt(5), { recoveryScore: 99, hrvMs: 99, restingHrBpm: 40, sleepDurationMin: 600, spo2Avg: 100, steps: 30000, activeCalories: 2000, strainPct: 99, rawTrimp: 300, stressAvg: 5 }),
    dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 }),
  ],
});
pushComparison('duplicate_dates_last_wins', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { recoveryScore: 10, hrvMs: 10, restingHrBpm: 120, sleepDurationMin: 100, spo2Avg: 80, steps: 100, activeCalories: 10, strainPct: 5, rawTrimp: 5, stressAvg: 90 }),
    dailyPoint(dateAt(-1), { recoveryScore: 80, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 450, spo2Avg: 97, steps: 9000, activeCalories: 500, strainPct: 60, rawTrimp: 100, stressAvg: 30 }),
    dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 }),
  ],
});
pushComparison('boundary_day_minus_7_8', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-8), { recoveryScore: 50, hrvMs: 40, restingHrBpm: 60, sleepDurationMin: 400, spo2Avg: 95, steps: 5000, activeCalories: 300, strainPct: 30, rawTrimp: 60, stressAvg: 50 }),
    dailyPoint(dateAt(-7), { recoveryScore: 60, hrvMs: 45, restingHrBpm: 58, sleepDurationMin: 410, spo2Avg: 96, steps: 6000, activeCalories: 350, strainPct: 35, rawTrimp: 70, stressAvg: 45 }),
    dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 }),
  ],
});
pushComparison('boundary_day_minus_30_31', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-31), { recoveryScore: 50, hrvMs: 40, restingHrBpm: 60, sleepDurationMin: 400, spo2Avg: 95, steps: 5000, activeCalories: 300, strainPct: 30, rawTrimp: 60, stressAvg: 50 }),
    dailyPoint(dateAt(-30), { recoveryScore: 60, hrvMs: 45, restingHrBpm: 58, sleepDurationMin: 410, spo2Avg: 96, steps: 6000, activeCalories: 350, strainPct: 35, rawTrimp: 70, stressAvg: 45 }),
    dailyPoint(BASE_DATE, { recoveryScore: 85, hrvMs: 60, restingHrBpm: 50, sleepDurationMin: 480, spo2Avg: 98, steps: 11000, activeCalories: 600, strainPct: 70, rawTrimp: 130, stressAvg: 30 }),
  ],
});
pushComparison('all_metrics_invalid', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { recoveryScore: Number.NaN, hrvMs: 4, restingHrBpm: 29, sleepDurationMin: 179, spo2Avg: 69, steps: 0, activeCalories: 0, strainPct: 0, rawTrimp: 0, stressAvg: 0 }),
    dailyPoint(BASE_DATE, { recoveryScore: Number.NaN, hrvMs: 4, restingHrBpm: 29, sleepDurationMin: 179, spo2Avg: 69, steps: 0, activeCalories: 0, strainPct: 0, rawTrimp: 0, stressAvg: 0 }),
  ],
});
pushComparison('hrv_out_of_range', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { hrvMs: 301 }),
    dailyPoint(dateAt(-2), { hrvMs: 4.9 }),
    dailyPoint(dateAt(-3), { hrvMs: 300 }),
    dailyPoint(dateAt(-4), { hrvMs: 5 }),
    dailyPoint(BASE_DATE, { hrvMs: 60 }),
  ],
});
pushComparison('rhr_out_of_range', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { restingHrBpm: 131 }),
    dailyPoint(dateAt(-2), { restingHrBpm: 29 }),
    dailyPoint(dateAt(-3), { restingHrBpm: 130 }),
    dailyPoint(dateAt(-4), { restingHrBpm: 30 }),
    dailyPoint(BASE_DATE, { restingHrBpm: 55 }),
  ],
});
pushComparison('spo2_out_of_range', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { spo2Avg: 101 }),
    dailyPoint(dateAt(-2), { spo2Avg: 69 }),
    dailyPoint(dateAt(-3), { spo2Avg: 100 }),
    dailyPoint(dateAt(-4), { spo2Avg: 70 }),
    dailyPoint(BASE_DATE, { spo2Avg: 97 }),
  ],
});
pushComparison('stress_out_of_range', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { stressAvg: 101 }),
    dailyPoint(dateAt(-2), { stressAvg: 0.9 }),
    dailyPoint(dateAt(-3), { stressAvg: 100 }),
    dailyPoint(dateAt(-4), { stressAvg: 1 }),
    dailyPoint(BASE_DATE, { stressAvg: 40 }),
  ],
});
pushComparison('stress_missing_today_but_historical', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [...priorDays(10), dailyPoint(BASE_DATE, { recoveryScore: 80, hrvMs: 55, restingHrBpm: 52, sleepDurationMin: 450, spo2Avg: 97, steps: 9000, activeCalories: 500, strainPct: 55, rawTrimp: 100 })],
});
pushComparison('stress_missing_everywhere', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [...priorDays(10, { stressAvg: null }), dailyPoint(BASE_DATE, { recoveryScore: 80, hrvMs: 55, restingHrBpm: 52, sleepDurationMin: 450, spo2Avg: 97, steps: 9000, activeCalories: 500, strainPct: 55, rawTrimp: 100 })],
});
pushComparison('strain_zero_with_trimp', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { strainPct: 0, rawTrimp: 50 }),
    dailyPoint(dateAt(-2), { strainPct: 0, rawTrimp: 0 }),
    dailyPoint(BASE_DATE, { strainPct: 0, rawTrimp: 60 }),
  ],
});
pushComparison('sleep_nap_only', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { sleepDurationMin: 179 }),
    dailyPoint(dateAt(-2), { sleepDurationMin: 180 }),
    dailyPoint(BASE_DATE, { sleepDurationMin: 60 }),
  ],
});
pushComparison('geomean_hrv_zeros', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    dailyPoint(dateAt(-1), { hrvMs: 0 }),
    dailyPoint(dateAt(-2), { hrvMs: 0 }),
    dailyPoint(BASE_DATE, { hrvMs: 60 }),
  ],
});
pushComparison('empty_date_string_skipped', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [dailyPoint('', { recoveryScore: 10 }), dailyPoint(BASE_DATE, { recoveryScore: 80 })],
});
pushComparison('target_missing_from_points', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: priorDays(10),
});
pushComparison('sentiment_deadbands', {
  targetDate: BASE_DATE,
  isTargetToday: false,
  dailyPoints: [
    ...priorDays(30, () => ({ recoveryScore: 70, hrvMs: 50, restingHrBpm: 55, sleepDurationMin: 420, spo2Avg: 96, steps: 8000, activeCalories: 400, strainPct: 40, rawTrimp: 80, stressAvg: 40 })),
    dailyPoint(BASE_DATE, { recoveryScore: 72, hrvMs: 51, restingHrBpm: 54, sleepDurationMin: 430, spo2Avg: 96.5, steps: 8300, activeCalories: 430, strainPct: 43, rawTrimp: 85, stressAvg: 38 }),
  ],
});
pushComparison('sentiment_beyond_deadbands', {
  targetDate: BASE_DATE,
  isTargetToday: false,
  dailyPoints: [
    ...priorDays(30, () => ({ recoveryScore: 70, hrvMs: 50, restingHrBpm: 55, sleepDurationMin: 420, spo2Avg: 96, steps: 8000, activeCalories: 400, strainPct: 40, rawTrimp: 80, stressAvg: 40 })),
    dailyPoint(BASE_DATE, { recoveryScore: 90, hrvMs: 70, restingHrBpm: 45, sleepDurationMin: 500, spo2Avg: 99, steps: 12000, activeCalories: 700, strainPct: 80, rawTrimp: 160, stressAvg: 20 }),
  ],
});
pushComparison('cumulative_today_below', {
  targetDate: BASE_DATE,
  isTargetToday: true,
  dailyPoints: [
    ...priorDays(30, () => ({ steps: 10000, activeCalories: 500, strainPct: 50, rawTrimp: 100 })),
    dailyPoint(BASE_DATE, { steps: 1000, activeCalories: 50, strainPct: 5, rawTrimp: 10 }),
  ],
});
pushComparison('cumulative_not_today_below', {
  targetDate: BASE_DATE,
  isTargetToday: false,
  dailyPoints: [
    ...priorDays(30, () => ({ steps: 10000, activeCalories: 500, strainPct: 50, rawTrimp: 100 })),
    dailyPoint(BASE_DATE, { steps: 1000, activeCalories: 50, strainPct: 5, rawTrimp: 10 }),
  ],
});

// ================= healthMonitor =================

function baseline(seed, count, base, jitter, opts = {}) {
  const rnd = lcg(seed);
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push(base + (rnd() - 0.5) * 2 * jitter);
  }
  if (opts.injectOutlier !== undefined) out[Math.floor(count / 2)] = opts.injectOutlier;
  return out;
}

const monitorCases = [];
function pushMonitor(name, input) {
  monitorCases.push({ name, input });
}

const rhrBase = baseline(101, 20, 55, 3);
const hrvBase = baseline(102, 20, 55, 6);
const spo2Base = baseline(103, 20, 96, 1);
const breathBase = baseline(104, 20, 15, 1);

pushMonitor('all_normal', {
  hrvMs: 55,
  restingHrBpm: 55,
  overnightSpo2Median: 96,
  breathRate: 15,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
  baselineBreathRateValues: breathBase,
});
pushMonitor('all_null', {
  hrvMs: null,
  restingHrBpm: null,
  baselineHrvValues: [],
  baselineRhrValues: [],
});
pushMonitor('rhr_alert_hrv_alert', {
  hrvMs: 25,
  restingHrBpm: 75,
  overnightSpo2Median: 96,
  breathRate: 15,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
  baselineBreathRateValues: breathBase,
});
pushMonitor('rhr_alert_only', {
  hrvMs: 55,
  restingHrBpm: 75,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('hrv_alert_only', {
  hrvMs: 25,
  restingHrBpm: 55,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('rhr_elevated_hrv_elevated', {
  hrvMs: 40,
  restingHrBpm: 62,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('low_spo2', {
  hrvMs: 55,
  restingHrBpm: 55,
  overnightSpo2Median: 92,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
});
pushMonitor('spo2_elevated', {
  hrvMs: 55,
  restingHrBpm: 55,
  overnightSpo2Median: 94.5,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
});
pushMonitor('spo2_personal_drop', {
  hrvMs: 55,
  restingHrBpm: 55,
  overnightSpo2Median: 94,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: baseline(105, 20, 98, 0.3),
});
pushMonitor('breath_alert_absolute', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 22,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineBreathRateValues: breathBase,
});
pushMonitor('breath_elevated_absolute', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 20,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineBreathRateValues: breathBase,
});
pushMonitor('breath_personal_spike', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 18,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineBreathRateValues: baseline(106, 20, 14, 0.3),
});
pushMonitor('breath_personal_elevated', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 16,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineBreathRateValues: baseline(107, 20, 14, 0.3),
});
pushMonitor('jetlag_protection_on', {
  hrvMs: 42,
  restingHrBpm: 62,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  jetLagProtection: true,
});
pushMonitor('jetlag_protection_off', {
  hrvMs: 42,
  restingHrBpm: 62,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  jetLagProtection: false,
});
pushMonitor('jetlag_rhr_extreme', {
  hrvMs: 55,
  restingHrBpm: 80,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  jetLagProtection: true,
});
pushMonitor('jetlag_hrv_extreme', {
  hrvMs: 20,
  restingHrBpm: 55,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  jetLagProtection: true,
});
pushMonitor('jetlag_breath_alert_kept', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 22,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineBreathRateValues: breathBase,
  jetLagProtection: true,
});
pushMonitor('insufficient_baseline', {
  hrvMs: 55,
  restingHrBpm: 55,
  baselineHrvValues: hrvBase.slice(0, 6),
  baselineRhrValues: rhrBase.slice(0, 6),
});
pushMonitor('baseline_exactly_7', {
  hrvMs: 55,
  restingHrBpm: 55,
  baselineHrvValues: hrvBase.slice(0, 7),
  baselineRhrValues: rhrBase.slice(0, 7),
});
pushMonitor('rhr_out_of_range', {
  hrvMs: 55,
  restingHrBpm: 131,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('rhr_below_range', {
  hrvMs: 55,
  restingHrBpm: 29,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('hrv_out_of_range', {
  hrvMs: 301,
  restingHrBpm: 55,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('hrv_below_range', {
  hrvMs: 4,
  restingHrBpm: 55,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('spo2_out_of_range', {
  hrvMs: 55,
  restingHrBpm: 55,
  overnightSpo2Median: 101,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
});
pushMonitor('breath_out_of_range', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 41,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineBreathRateValues: breathBase,
});
pushMonitor('nan_inputs', {
  hrvMs: Number.NaN,
  restingHrBpm: Number.NaN,
  overnightSpo2Median: Number.NaN,
  breathRate: Number.NaN,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
  baselineBreathRateValues: breathBase,
});
pushMonitor('baseline_with_outliers', {
  hrvMs: 55,
  restingHrBpm: 55,
  baselineHrvValues: baseline(108, 20, 55, 6, { injectOutlier: 250 }),
  baselineRhrValues: baseline(109, 20, 55, 3, { injectOutlier: 120 }),
});
pushMonitor('baseline_filtered_out_of_range', {
  hrvMs: 55,
  restingHrBpm: 55,
  baselineHrvValues: [...hrvBase, 4, 301, Number.NaN, 5, 300],
  baselineRhrValues: [...rhrBase, 29, 131, Number.NaN, 30, 130],
  baselineSpo2Values: [...spo2Base, 69, 101, Number.NaN, 70, 100],
  baselineBreathRateValues: [...breathBase, 5, 41, Number.NaN, 6, 40],
});
pushMonitor('two_alerts_rhr_spo2', {
  hrvMs: 55,
  restingHrBpm: 80,
  overnightSpo2Median: 92,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
  baselineSpo2Values: spo2Base,
});
pushMonitor('rhr_z25_two_flagged', {
  hrvMs: 40,
  restingHrBpm: 80,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('spo2_no_baseline', {
  hrvMs: 55,
  restingHrBpm: 55,
  overnightSpo2Median: 96,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});
pushMonitor('breath_no_baseline', {
  hrvMs: 55,
  restingHrBpm: 55,
  breathRate: 15,
  baselineHrvValues: hrvBase,
  baselineRhrValues: rhrBase,
});

// ================= heatStress（fitness 依赖） =================

const dewPointCases = [
  { tempC: 20, humidityPct: 50 },
  { tempC: 30, humidityPct: 80 },
  { tempC: 5, humidityPct: 20 },
  { tempC: 35, humidityPct: 100 },
  { tempC: 35, humidityPct: 4 },
  { tempC: 35, humidityPct: -10 },
  { tempC: 35, humidityPct: 150 },
  { tempC: 0, humidityPct: 55 },
  { tempC: -10, humidityPct: 90 },
  { tempC: 40, humidityPct: 55 },
  { tempC: 25.5, humidityPct: 63.7 },
];

const heatCases = [];
const temps = [-41, -40, -10, 0, 17.9, 18, 25, 30, 35, 40, 60, 61];
const dewVariants = [
  { label: 'none', dewPointC: null, humidityPct: null },
  { label: 'dew_-10', dewPointC: -10, humidityPct: null },
  { label: 'dew_0', dewPointC: 0, humidityPct: null },
  { label: 'dew_10', dewPointC: 10, humidityPct: null },
  { label: 'dew_20', dewPointC: 20, humidityPct: null },
  { label: 'dew_25', dewPointC: 25, humidityPct: null },
  { label: 'dew_30', dewPointC: 30, humidityPct: null },
  { label: 'dew_35', dewPointC: 35, humidityPct: null },
  { label: 'hum_30', dewPointC: null, humidityPct: 30 },
  { label: 'hum_55', dewPointC: null, humidityPct: 55 },
  { label: 'hum_80', dewPointC: null, humidityPct: 80 },
  { label: 'hum_100', dewPointC: null, humidityPct: 100 },
  { label: 'dew_nan', dewPointC: Number.NaN, humidityPct: 60 },
  { label: 'dew_and_hum', dewPointC: 20, humidityPct: 90 },
];
for (const tempC of temps) {
  for (const v of dewVariants) {
    heatCases.push({ name: `t${tempC}_${v.label}`, tempC, dewPointC: v.dewPointC, humidityPct: v.humidityPct });
  }
}
heatCases.push({ name: 'temp_null', tempC: null, dewPointC: 10, humidityPct: 50 });
heatCases.push({ name: 'temp_nan', tempC: Number.NaN, dewPointC: 10, humidityPct: 50 });
heatCases.push({ name: 'temp_undefined', tempC: undefined, dewPointC: 10, humidityPct: 50 });

// ---------------------------------------------------------------- write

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

const vectors = {
  trainingLoad: {
    calculateTrainingLoad: loadCases.map((c) => ({
      name: c.name,
      entries: c.entries,
      expected: safe(() => trainingLoad.calculateTrainingLoad(c.entries)),
    })),
    calculateTargetStrain: targetCases.map((c) => ({
      name: c.name,
      input: c.input,
      expected: safe(() => trainingLoad.calculateTargetStrain(c.input)),
    })),
  },
  fitness: {
    aggregateVo2MaxEwma: ewmaCases.map((c) => ({
      name: c.name,
      values: c.values,
      expected: safe(() => fitness.aggregateVo2MaxEwma(c.values)),
    })),
    isHillyForVo2: hillyCases.map((c) => ({
      name: c.name,
      workout: c.w,
      mode: c.mode,
      expected: safe(() => fitness.isHillyForVo2(c.w, c.mode)),
    })),
    runningOxygenCostCoef: oxygenCostCases.map((v) => ({
      speedMPerMin: v,
      expected: safe(() => fitness.runningOxygenCostCoef(v)),
    })),
    evaluateWorkoutVo2Detailed: vo2EvalCases.map((c) => ({
      name: c.name,
      workout: c.workout,
      ctx: c.ctx,
      expected: safe(() => fitness.evaluateWorkoutVo2Detailed(c.workout, c.ctx)),
    })),
    calculateCardioFitness: cardioCases.map((c) => ({
      name: c.name,
      input: c.input,
      expected: safe(() => fitness.calculateCardioFitness(c.input)),
    })),
    buildCardioFitnessSeries: seriesCases.map((c) => {
      // 函数型入参无法进 JSON，这里把 resolveRhrForDate / resolveMaxHrForDate 的返回值预先算好。
      const rhrByDate = {};
      const maxHrByDate = {};
      for (const w of c.input.workouts) {
        rhrByDate[w.date] = c.input.resolveRhrForDate ? c.input.resolveRhrForDate(w.date) : null;
        if (c.input.resolveMaxHrForDate) maxHrByDate[w.date] = c.input.resolveMaxHrForDate(w.date);
      }
      const { resolveRhrForDate, resolveMaxHrForDate, ...rest } = c.input;
      return {
        name: c.name,
        input: rest,
        rhrByDate,
        maxHrByDate,
        expected: safe(() => fitness.buildCardioFitnessSeries(c.input)),
      };
    }),
  },
  comparison: {
    computePeriodComparison: comparisonCases.map((c) => ({
      name: c.name,
      input: c.input,
      expected: safe(() => comparison.computePeriodComparison(c.input)),
    })),
  },
  healthMonitor: {
    calculateHealthMonitor: monitorCases.map((c) => ({
      name: c.name,
      input: c.input,
      expected: safe(() => healthMonitor.calculateHealthMonitor(c.input)),
    })),
  },
  heatStress: {
    estimateDewPointC: dewPointCases.map((c) => ({
      tempC: c.tempC,
      humidityPct: c.humidityPct,
      expected: safe(() => heatStress.estimateDewPointC(c.tempC, c.humidityPct)),
    })),
    evaluateHeatStress: heatCases.map((c) => ({
      name: c.name,
      tempC: c.tempC ?? null,
      dewPointC: c.dewPointC ?? null,
      humidityPct: c.humidityPct ?? null,
      expected: safe(() => heatStress.evaluateHeatStress(c.tempC, c.dewPointC, c.humidityPct)),
    })),
  },
};

const out = resolve(here, '../Tests/Golden/fitness_vectors.json');
writeFileSync(out, JSON.stringify(vectors, encodeNonFinite, 2) + '\n', 'utf8');
rmSync(tmp, { recursive: true, force: true });
console.log('wrote', out);
console.log(
  'trainingLoad:',
  vectors.trainingLoad.calculateTrainingLoad.length,
  '+',
  vectors.trainingLoad.calculateTargetStrain.length,
  '| fitness:',
  Object.values(vectors.fitness).map((v) => v.length).join('+'),
  '| comparison:',
  vectors.comparison.computePeriodComparison.length,
  '| healthMonitor:',
  vectors.healthMonitor.calculateHealthMonitor.length,
  '| heatStress:',
  vectors.heatStress.estimateDewPointC.length,
  '+',
  vectors.heatStress.evaluateHeatStress.length,
);
