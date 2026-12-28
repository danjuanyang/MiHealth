// 生成统计内核 A 黄金向量（Recovery / HealthMonitor / Strain / Energy / TrainingLoad / Travel / Comparison）。
// 所有 expected 均由参考实现 miband-pulse 的 core 包现场调用产出。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-analytics-a.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;

const core: any = await import(refIndexUrl);

const {
  computeStats,
  calculateRecovery,
  calculateHrvStatus,
  calculateHealthMonitor,
  estimateMaxHr,
  resolveEffectiveMaxHr,
  resolveEffectiveMaxHrForDate,
  calculateDailyStrain,
  calculateBmrKcal,
  estimateFriendMedianVo2,
  keytelKcalPerMin,
  calculateHrEnergy,
  calculateTrainingLoad,
  calculateTargetStrain,
  circularTzShiftMin,
  formatUtcOffset,
  createInactiveTravelStatus,
  calculateTravelStatus,
  computePeriodComparison,
} = core;

const required: Record<string, unknown> = {
  computeStats,
  calculateRecovery,
  calculateHrvStatus,
  calculateHealthMonitor,
  estimateMaxHr,
  resolveEffectiveMaxHr,
  resolveEffectiveMaxHrForDate,
  calculateDailyStrain,
  calculateBmrKcal,
  estimateFriendMedianVo2,
  keytelKcalPerMin,
  calculateHrEnergy,
  calculateTrainingLoad,
  calculateTargetStrain,
  circularTzShiftMin,
  formatUtcOffset,
  createInactiveTravelStatus,
  calculateTravelStatus,
  computePeriodComparison,
};
for (const [name, fn] of Object.entries(required)) {
  if (typeof fn !== 'function') {
    throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载 ${name}（MIHEALTH_REF=${ref}）`);
  }
}

type Dict = Record<string, any>;
const fixture: Dict = {};

/**
 * JSON 安全的输入副本：NaN/±Infinity 序列化为字符串 "NaN"/"Infinity"/"-Infinity"，
 * 让 Swift 侧能还原为 Double.nan（可选字段的 NaN 在 Swift 解码为 .nan，分支等价于 JS）；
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
  if (v && typeof v === 'object') {
    const o: Dict = {};
    for (const [k, val] of Object.entries(v as Dict)) {
      if (val !== undefined) o[k] = safe(val);
    }
    return o;
  }
  return v;
};

// ---------- 1) computeStats ----------
{
  const make = (name: string, values: number[], minStd: number) => ({
    name,
    values: safe(values),
    minStd,
    expected: computeStats(values, minStd),
  });
  fixture.computeStats = [
    make('empty', [], 2.5),
    make('single', [60], 2.5),
    make('two_sample_variance_n_minus_1', [50, 60], 2.5),
    make('std_floor_minStd', [60, 60, 60, 60], 2.5),
    make('six_values_no_winsorization', [50, 52, 54, 56, 58, 90], 2.5),
    make('seven_values_mad_winsorized_outlier', [50, 51, 52, 51, 50, 52, 120], 2.5),
    make('seven_values_zero_mad_robust_sigma_floor', [55, 55, 55, 55, 55, 55, 55], 0.12),
    make('hrv_ln_values_minStd_0_12', [60, 62, 64, 61, 63, 65, 62, 66, 60, 64].map(Math.log), 0.12),
    make('large_spread_minStd_5', [40, 60, 80, 50, 70, 45, 75], 5),
  ];
  console.log(`computeStats: ${fixture.computeStats.length}`);
}

// ---------- 2) calculateRecovery ----------
{
  const baseHrv14 = [64, 66, 62, 68, 65, 63, 67, 65, 64, 66, 63, 65, 67, 64];
  const baseRhr14 = [51, 52, 50, 53, 51, 52, 51, 52, 50, 52, 51, 53, 51, 52];
  const cases: Array<{ name: string; input: Dict }> = [
    {
      name: 'normal_green',
      input: {
        hrvMs: 70,
        restingHrBpm: 49,
        sleepScore: 85,
        spo2Avg: 97.2,
        baselineHrvValues: baseHrv14,
        baselineRhrValues: baseRhr14,
      },
    },
    {
      name: 'normal_yellow_fatigue',
      input: {
        hrvMs: 56,
        restingHrBpm: 55,
        sleepScore: 65,
        spo2Avg: 96.5,
        baselineHrvValues: baseHrv14,
        baselineRhrValues: baseRhr14,
      },
    },
    {
      name: 'red_illness_with_low_spo2_and_nan_baseline_entries',
      input: {
        hrvMs: 40,
        restingHrBpm: 64,
        sleepScore: 50,
        spo2Avg: 91.3,
        baselineHrvValues: [...baseHrv14, NaN, 400, 2],
        baselineRhrValues: [...baseRhr14, NaN, 20, 140],
      },
    },
    {
      name: 'calibrating_few_baseline_days',
      input: {
        hrvMs: 55,
        restingHrBpm: 54,
        sleepScore: 85,
        baselineHrvValues: [80],
        baselineRhrValues: [52],
      },
    },
    {
      name: 'upgrade_non_hrv_band_omit_placeholder',
      input: {
        hrvMs: 45,
        restingHrBpm: 58,
        sleepScore: 75,
        baselineHrvValues: [62, 64, 63, 65, 61],
        baselineRhrValues: [54],
      },
    },
    {
      name: 'missing_hrv_awaiting_sleep_pending',
      input: {
        hrvMs: null,
        restingHrBpm: null,
        sleepScore: null,
        baselineHrvValues: baseHrv14,
        baselineRhrValues: baseRhr14,
      },
    },
    {
      name: 'only_sleep_pending',
      input: {
        hrvMs: null,
        restingHrBpm: null,
        sleepScore: 72,
        baselineHrvValues: [],
        baselineRhrValues: [],
      },
    },
    {
      name: 'bimodal_baseline_geometric_mean_sign',
      input: {
        hrvMs: 67,
        restingHrBpm: 54,
        sleepScore: 80,
        baselineHrvValues: [40, 40, 40, 100, 100, 100, 70],
        baselineRhrValues: [54, 54, 54, 54, 54, 54, 54],
      },
    },
    {
      name: 'jet_lag_protection_damps_negative_z',
      input: {
        hrvMs: 50,
        restingHrBpm: 58,
        sleepScore: 80,
        baselineHrvValues: baseHrv14,
        baselineRhrValues: baseRhr14,
        jetLagProtection: true,
      },
    },
    {
      name: 'jet_lag_protection_positive_z_untouched',
      input: {
        hrvMs: 75,
        restingHrBpm: 48,
        sleepScore: 90,
        baselineHrvValues: baseHrv14,
        baselineRhrValues: baseRhr14,
        jetLagProtection: true,
      },
    },
    {
      name: 'out_of_range_hrv_rhr_and_nan_sleep',
      input: {
        hrvMs: 4.9,
        restingHrBpm: 131,
        sleepScore: NaN,
        spo2Avg: 0,
        baselineHrvValues: [3, 2, 400, 500, 100, 100, 100],
        baselineRhrValues: [10, 20, 131, 140, 60, 60, 60],
      },
    },
    {
      name: 'spo2_penalty_cap_15',
      input: {
        hrvMs: 64,
        restingHrBpm: 52,
        sleepScore: 90,
        spo2Avg: 89,
        baselineHrvValues: baseHrv14,
        baselineRhrValues: baseRhr14,
      },
    },
    {
      name: 'boundary_spo2_94_no_penalty_rhr_component_70',
      input: {
        hrvMs: 64,
        restingHrBpm: 52,
        sleepScore: 90,
        spo2Avg: 94,
        baselineHrvValues: [64, 64, 64, 64, 64, 64, 64, 64],
        baselineRhrValues: [52, 52, 52],
      },
    },
    {
      name: 'hrv_valid_but_zero_baseline_placeholder_70',
      input: {
        hrvMs: 64,
        restingHrBpm: 52,
        sleepScore: 70,
        baselineHrvValues: [600, 1, 2],
        baselineRhrValues: baseRhr14,
      },
    },
    {
      name: 'three_baseline_days_uses_z_score',
      input: {
        hrvMs: 60,
        restingHrBpm: 54,
        sleepScore: 70,
        baselineHrvValues: [60, 62, 64],
        baselineRhrValues: [52, 53, 54],
      },
    },
  ];
  fixture.recovery = cases.map(({ name, input }) => ({
    name,
    input: safe(input),
    expected: calculateRecovery(input),
  }));
  console.log(`recovery: ${fixture.recovery.length}`);
}

// ---------- 3) calculateHrvStatus ----------
{
  const base20 = Array.from({ length: 20 }, (_, i) => 60 + ((i % 5) - 2) * 2);
  const cases: Array<{ name: string; recent: number[]; base: number[] }> = [
    { name: 'balanced', recent: [59, 61, 60, 62, 60], base: base20 },
    { name: 'unbalanced_low', recent: [54, 55, 54, 55, 54], base: base20 },
    { name: 'low', recent: [48, 49, 48, 50, 48], base: base20 },
    { name: 'unbalanced_high', recent: [72, 74, 73, 72, 73], base: base20 },
    { name: 'calibrating_few_7d', recent: [60, 61], base: base20 },
    { name: 'calibrating_few_60d', recent: [60, 61, 62], base: base20.slice(0, 10) },
    { name: 'empty_arrays', recent: [], base: [] },
    { name: 'invalid_values_filtered', recent: [4, 301, NaN, 60, 61, 62], base: [...base20, 500, 3, NaN] },
    { name: 'mixed_valid_only_baseline', recent: [350, 4], base: base20 },
    { name: 'exactly_three_7d_and_fourteen_base', recent: [50, 51, 52], base: base20.slice(0, 14) },
  ];
  fixture.hrvStatus = cases.map(({ name, recent, base }) => ({
    name,
    recent7dHrvValues: safe(recent),
    baseline60dHrvValues: safe(base),
    expected: calculateHrvStatus(recent, base),
  }));
  console.log(`hrvStatus: ${fixture.hrvStatus.length}`);
}

// ---------- 4) calculateHealthMonitor ----------
{
  const baselineRhr = [51, 52, 50, 53, 51, 52, 51, 52, 50, 52, 51, 53, 51, 52];
  const baselineHrv = [64, 66, 62, 68, 65, 63, 67, 65, 64, 66, 63, 65, 67, 64];
  const baselineSpo2 = [97, 97.5, 96.8, 97.2, 97, 96.9, 97.1, 97.3, 96.6, 97.4];
  const baselineBreath = [14.2, 14.5, 14.8, 14.1, 14.6, 14.4, 14.9, 14.3, 14.7, 14.5];
  const cases: Array<{ name: string; input: Dict }> = [
    {
      name: 'calibrating_short_baseline',
      input: {
        restingHrBpm: 62,
        hrvMs: 40,
        baselineRhrValues: [52, 51, 53, 52],
        baselineHrvValues: [65, 64, 66, 63],
      },
    },
    {
      name: 'alert_rhr_hrv_strain',
      input: {
        restingHrBpm: 60,
        hrvMs: 45,
        overnightSpo2Median: 97,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'alert_low_spo2_only',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 93.2,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'watch_single_rhr_spike',
      input: {
        restingHrBpm: 58,
        hrvMs: 65,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'normal_all_signals',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 97,
        breathRate: 14.5,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineSpo2Values: baselineSpo2,
        baselineBreathRateValues: baselineBreath,
      },
    },
    {
      name: 'no_data_all_null',
      input: {
        restingHrBpm: null,
        hrvMs: null,
        overnightSpo2Median: null,
        breathRate: null,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'hrv_elevated_rhr_normal_watch',
      input: {
        restingHrBpm: 52,
        hrvMs: 46,
        overnightSpo2Median: 97,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'spo2_elevated_borderline_94_9',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 94.9,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'spo2_personal_drop_alert_95',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 94.6,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineSpo2Values: [97.5, 97.2, 97.4, 97.1, 97.6, 97.3, 97.5],
      },
    },
    {
      name: 'breath_rate_absolute_alert_21',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 97,
        breathRate: 21.2,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineBreathRateValues: baselineBreath,
      },
    },
    {
      name: 'breath_rate_elevated_20',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 97,
        breathRate: 20.0,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineBreathRateValues: baselineBreath,
      },
    },
    {
      name: 'breath_rate_elevated_personal_z',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 97,
        breathRate: 16.8,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineBreathRateValues: [14.4, 14.5, 14.6, 14.7, 14.5, 14.6, 14.4],
      },
    },
    {
      name: 'breath_rate_alert_personal_spike',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 97,
        breathRate: 17.5,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineBreathRateValues: [14.4, 14.5, 14.6, 14.7, 14.5, 14.6, 14.4],
      },
    },
    {
      name: 'rhr_marginal_alert_watch_without_jetlag',
      input: {
        restingHrBpm: 57,
        hrvMs: 65,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'jet_lag_suppresses_marginal_watch_rhr',
      input: {
        restingHrBpm: 57,
        hrvMs: 65,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        jetLagProtection: true,
      },
    },
    {
      name: 'jet_lag_keeps_strong_watch_rhr_z25',
      input: {
        restingHrBpm: 62,
        hrvMs: 65,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        jetLagProtection: true,
      },
    },
    {
      name: 'jet_lag_keeps_hrv_strong_drop_watch',
      input: {
        restingHrBpm: 52,
        hrvMs: 44,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        jetLagProtection: true,
      },
    },
    {
      name: 'jet_lag_suppresses_hrv_alert_with_normal_rhr',
      input: {
        restingHrBpm: 52,
        hrvMs: 50,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        jetLagProtection: true,
      },
    },
    {
      name: 'hrv_alert_watch_without_jetlag',
      input: {
        restingHrBpm: 52,
        hrvMs: 50,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'two_alerts_but_not_rhr_hrv_pair',
      input: {
        restingHrBpm: 58,
        hrvMs: 64,
        overnightSpo2Median: 93,
        breathRate: 22,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'rhr_z25_plus_two_flagged_alert',
      input: {
        restingHrBpm: 58,
        hrvMs: 54,
        overnightSpo2Median: 98,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'out_of_range_inputs_ignored',
      input: {
        restingHrBpm: 29,
        hrvMs: 301,
        overnightSpo2Median: 69.9,
        breathRate: 41,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
      },
    },
    {
      name: 'spo2_three_samples_no_baseline_evaluated',
      input: {
        restingHrBpm: 52,
        hrvMs: 64,
        overnightSpo2Median: 96,
        baselineRhrValues: baselineRhr,
        baselineHrvValues: baselineHrv,
        baselineSpo2Values: [97],
      },
    },
  ];
  fixture.healthMonitor = cases.map(({ name, input }) => ({
    name,
    input: safe(input),
    expected: calculateHealthMonitor(input),
  }));
  console.log(`healthMonitor: ${fixture.healthMonitor.length}`);
}

// ---------- 5) estimateMaxHr / resolveEffectiveMaxHr / resolveEffectiveMaxHrForDate ----------
{
  const mk = (date: string | null, durationSec: number, maxHr: number | null, zonesSec?: Dict | null) => ({
    date,
    durationSec,
    maxHr,
    zonesSec,
  });
  const briefSpikeZones = { warmup: 600, fatBurn: 900, aerobic: 295, anaerobic: 0, extreme: 5 };
  const sustainedHardZones = { warmup: 180, fatBurn: 300, aerobic: 900, anaerobic: 360, extreme: 60 };
  const emptyZones = { warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 };

  const estCases: Array<{ name: string; age: number; customMaxHr?: number | null }> = [
    { name: 'age_30_tanaka_187', age: 30 },
    { name: 'age_12_clamp_low', age: 12 },
    { name: 'age_5_clamped_to_12', age: 5 },
    { name: 'age_100_clamp_high', age: 100 },
    { name: 'age_150_clamped_to_100', age: 150 },
    { name: 'age_NaN_fallback_30', age: NaN },
    { name: 'custom_valid_181', age: 30, customMaxHr: 181 },
    { name: 'custom_boundary_120', age: 30, customMaxHr: 120 },
    { name: 'custom_boundary_230', age: 30, customMaxHr: 230 },
    { name: 'custom_too_low_119', age: 30, customMaxHr: 119 },
    { name: 'custom_too_high_231', age: 30, customMaxHr: 231 },
    { name: 'custom_nan_ignored', age: 30, customMaxHr: NaN },
    { name: 'custom_null', age: 30, customMaxHr: null },
  ];
  fixture.estimateMaxHr = estCases.map(({ name, age, customMaxHr }) => ({
    name,
    age: safe(age),
    customMaxHr: customMaxHr === undefined ? null : safe(customMaxHr),
    expected: estimateMaxHr(age, customMaxHr === undefined ? undefined : customMaxHr),
  }));

  const resCases: Array<{ name: string; age: number; customMaxHr: number | null; workouts: Dict[] }> = [
    { name: 'no_workouts', age: 30, customMaxHr: null, workouts: [] },
    { name: 'single_high_workout_ignored', age: 30, customMaxHr: null, workouts: [mk('2026-06-10', 1800, 205)] },
    {
      name: 'two_high_use_second_highest',
      age: 30,
      customMaxHr: null,
      workouts: [mk('2026-06-10', 1800, 201), mk('2026-06-09', 1800, 196), mk('2026-06-08', 1800, 170)],
    },
    {
      name: 'short_and_invalid_ignored',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-06-10', 1800, 201),
        mk('2026-06-09', 540, 199),
        mk('2026-06-08', 1800, null),
        mk('2026-06-07', 1800, NaN),
        mk('2026-06-06', 1800, 260),
        mk('2026-06-05', 600, 195),
      ],
    },
    { name: 'never_below_tanaka', age: 30, customMaxHr: null, workouts: [mk('2026-06-10', 1800, 175), mk('2026-06-09', 1800, 172)] },
    { name: 'custom_overrides', age: 30, customMaxHr: 181, workouts: [mk('2026-06-10', 1800, 201), mk('2026-06-09', 1800, 199)] },
    { name: 'invalid_custom_ignored', age: 30, customMaxHr: 90, workouts: [mk('2026-06-10', 1800, 201), mk('2026-06-09', 1800, 196)] },
    { name: 'cap_tanaka_plus_25', age: 30, customMaxHr: null, workouts: [mk('2026-06-10', 1800, 239), mk('2026-06-09', 1800, 238)] },
    { name: 'cap_220_at_age_12', age: 12, customMaxHr: null, workouts: [mk('2026-06-10', 1800, 239), mk('2026-06-09', 1800, 238)] },
    {
      name: 'brief_optical_spikes_rejected',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-06-10', 1800, 204, briefSpikeZones),
        mk('2026-06-09', 1800, 204, briefSpikeZones),
      ],
    },
    {
      name: 'brief_spike_plus_sustained_only_one',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-06-10', 1800, 204, briefSpikeZones),
        mk('2026-06-09', 1800, 196, sustainedHardZones),
      ],
    },
    {
      name: 'unpopulated_zones_treated_as_absent',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-06-10', 1800, 198, emptyZones),
        mk('2026-06-09', 1800, 196, sustainedHardZones),
      ],
    },
    {
      name: 'partial_zones_missing_fields',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-06-10', 1800, 198, { anaerobic: 40, extreme: 30 }),
        mk('2026-06-09', 1800, 197, null),
      ],
    },
    {
      name: 'zones_below_60s_total_treated_as_absent',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-06-10', 1800, 199, { warmup: 20, extreme: 10 }),
        mk('2026-06-09', 1800, 197, { warmup: 10 }),
      ],
    },
    {
      name: 'age_nan_fallback_tanaka_187',
      age: NaN,
      customMaxHr: null,
      workouts: [mk('2026-06-10', 1800, 201), mk('2026-06-09', 1800, 199)],
    },
    { name: 'duration_nan_ignored', age: 30, customMaxHr: null, workouts: [mk('2026-06-10', NaN, 205), mk('2026-06-09', NaN, 204)] },
  ];
  fixture.resolveEffectiveMaxHr = resCases.map(({ name, age, customMaxHr, workouts }) => ({
    name,
    age: safe(age),
    customMaxHr,
    workouts: safe(workouts),
    expected: resolveEffectiveMaxHr(age, customMaxHr, workouts),
  }));

  const dateCases: Array<{ name: string; age: number; customMaxHr: number | null; workouts: Dict[]; date: string }> = [
    {
      name: 'old_and_future_excluded',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-04-01', 1800, 201),
        mk('2026-04-02', 1800, 199),
        mk('2026-06-20', 1800, 198),
      ],
      date: '2026-06-10',
    },
    {
      name: 'both_april_in_window',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-04-01', 1800, 201),
        mk('2026-04-02', 1800, 199),
        mk('2026-06-20', 1800, 198),
      ],
      date: '2026-05-30',
    },
    {
      name: 'window_start_boundary_inclusive',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-04-11', 1800, 201), // 2026-06-10 - 60 = 2026-04-11
        mk('2026-06-10', 1800, 199),
      ],
      date: '2026-06-10',
    },
    {
      name: 'window_start_minus_one_excluded',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk('2026-04-10', 1800, 201),
        mk('2026-06-10', 1800, 199),
      ],
      date: '2026-06-10',
    },
    {
      name: 'workout_missing_date_ignored',
      age: 30,
      customMaxHr: null,
      workouts: [
        mk(null, 1800, 210),
        mk('2026-06-10', 1800, 200),
        mk('2026-06-09', 1800, 198),
      ],
      date: '2026-06-10',
    },
    { name: 'empty_workouts', age: 30, customMaxHr: null, workouts: [], date: '2026-06-10' },
    {
      name: 'custom_override_still_wins',
      age: 30,
      customMaxHr: 175,
      workouts: [mk('2026-06-10', 1800, 201), mk('2026-06-09', 1800, 199)],
      date: '2026-06-10',
    },
  ];
  fixture.resolveEffectiveMaxHrForDate = dateCases.map(({ name, age, customMaxHr, workouts, date }) => ({
    name,
    age: safe(age),
    customMaxHr,
    workouts: safe(workouts),
    date,
    expected: resolveEffectiveMaxHrForDate(age, customMaxHr, workouts, date),
  }));
  console.log(
    `maxHr: est ${fixture.estimateMaxHr.length}, resolve ${fixture.resolveEffectiveMaxHr.length}, forDate ${fixture.resolveEffectiveMaxHrForDate.length}`,
  );
}

// ---------- 6) calculateDailyStrain ----------
{
  const base = 1765200000;
  const mkSamples = (bpm: number, count: number, start = base, step = 60): Dict[] =>
    Array.from({ length: count }, (_, i) => ({ timestamp: start + i * step, bpm }));
  const ladder = [122, 136, 150, 164, 175].flatMap((bpm, zIdx) =>
    Array.from({ length: 10 }, (_, m) => ({ timestamp: base + (zIdx * 10 + m) * 60, bpm })),
  );
  const cases: Array<{ name: string; samples: Dict[]; options: Dict }> = [
    { name: 'empty_samples', samples: [], options: { age: 30, sex: 'male' } },
    { name: 'walking_below_zone1', samples: mkSamples(115, 30), options: { age: 35, sex: 'male', restingHr: 50 } },
    { name: 'karvonen_ladder_five_zones', samples: ladder, options: { age: 35, sex: 'male', restingHr: 50 } },
    {
      name: 'hard_interval_male',
      samples: mkSamples(165, 45),
      options: { age: 30, sex: 'male', customMaxHr: 190, restingHr: 55 },
    },
    {
      name: 'hard_interval_female_other',
      samples: mkSamples(160, 30),
      options: { age: 40, sex: 'female', restingHr: 58 },
    },
    {
      name: 'other_sex_default_rhr',
      samples: mkSamples(140, 20),
      options: { age: 30, sex: 'other' },
    },
    {
      name: 'dirty_unsorted_dedup_and_out_of_range',
      samples: [
        { timestamp: base + 120, bpm: 150 },
        { timestamp: base, bpm: 80 },
        { timestamp: base + 60, bpm: NaN },
        { timestamp: NaN, bpm: 120 },
        { timestamp: base + 120, bpm: 160 },
        { timestamp: base + 180, bpm: 5 },
        { timestamp: base + 240, bpm: 130 },
        { timestamp: base + 300, bpm: 300 },
      ],
      options: { age: 30, sex: 'male', restingHr: 55, customMaxHr: 190 },
    },
    {
      name: 'off_wrist_gap_900s_vs_901s',
      samples: [
        { timestamp: base, bpm: 150 },
        { timestamp: base + 60, bpm: 150 },
        { timestamp: base + 960, bpm: 150 },
        { timestamp: base + 1900, bpm: 150 },
        { timestamp: base + 2000, bpm: 150 },
      ],
      options: { age: 30, sex: 'male', restingHr: 60 },
    },
    {
      name: 'periodic_5min_gap_midpoint_hr',
      samples: mkSamples(140, 6, base, 300),
      options: { age: 35, sex: 'male', restingHr: 52 },
    },
    {
      name: 'one_second_burst',
      samples: mkSamples(170, 3, base, 1),
      options: { age: 30, sex: 'male' },
    },
    {
      name: 'rhr_invalid_falls_back_60',
      samples: mkSamples(130, 10),
      options: { age: 30, sex: 'male', restingHr: 20 },
    },
    {
      name: 'custom_max_hr_invalid_uses_tanaka',
      samples: mkSamples(150, 10),
      options: { age: 30, sex: 'male', customMaxHr: 50, restingHr: 55 },
    },
    {
      name: 'all_invalid_samples_returns_empty_result',
      samples: [
        { timestamp: base, bpm: 10 },
        { timestamp: base + 60, bpm: 250 },
        { timestamp: -1, bpm: 120 },
      ],
      options: { age: 30, sex: 'male', restingHr: 55 },
    },
    {
      name: 'long_duration_saturates_strain_index',
      samples: mkSamples(178, 180),
      options: { age: 25, sex: 'male', restingHr: 48, customMaxHr: 195 },
    },
  ];
  fixture.strain = cases.map(({ name, samples, options }) => ({
    name,
    samples: safe(samples),
    options: safe(options),
    expected: calculateDailyStrain(samples, options),
  }));
  console.log(`strain: ${fixture.strain.length}`);
}

// ---------- 7) Energy ----------
{
  const bmrCases: Array<{ name: string; profile: Dict }> = [
    { name: 'male_175_70_30', profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 } },
    { name: 'female_160_55_35', profile: { age: 35, sex: 'female', heightCm: 160, weightKg: 55 } },
    { name: 'other_170_65_40', profile: { age: 40, sex: 'other', heightCm: 170, weightKg: 65 } },
    { name: 'missing_height', profile: { age: 30, sex: 'male', heightCm: null, weightKg: 70 } },
    { name: 'missing_weight', profile: { age: 30, sex: 'male', heightCm: 175, weightKg: null } },
    { name: 'zero_height', profile: { age: 30, sex: 'male', heightCm: 0, weightKg: 70 } },
    { name: 'negative_weight', profile: { age: 30, sex: 'male', heightCm: 175, weightKg: -5 } },
    { name: 'age_clamped_low_5', profile: { age: 5, sex: 'male', heightCm: 175, weightKg: 70 } },
    { name: 'age_clamped_high_120', profile: { age: 120, sex: 'female', heightCm: 175, weightKg: 70 } },
    { name: 'age_nan_fallback_30', profile: { age: NaN, sex: 'male', heightCm: 175, weightKg: 70 } },
    { name: 'height_nan_invalid', profile: { age: 30, sex: 'male', heightCm: NaN, weightKg: 70 } },
    { name: 'weight_infinite_invalid', profile: { age: 30, sex: 'male', heightCm: 175, weightKg: Infinity } },
  ];
  fixture.bmr = bmrCases.map(({ name, profile }) => ({
    name,
    profile: safe(profile),
    expected: calculateBmrKcal(profile),
  }));

  const vo2Cases: Array<{ name: string; age: number; sex: string }> = [
    { name: 'male_30', age: 30, sex: 'male' },
    { name: 'female_30', age: 30, sex: 'female' },
    { name: 'other_30', age: 30, sex: 'other' },
    { name: 'male_12_clamp', age: 12, sex: 'male' },
    { name: 'male_5_clamped_to_12', age: 5, sex: 'male' },
    { name: 'female_100', age: 100, sex: 'female' },
    { name: 'other_60', age: 60, sex: 'other' },
    { name: 'age_nan_fallback_30', age: NaN, sex: 'male' },
    { name: 'unknown_sex_other_midpoint', age: 25, sex: 'unknown' },
    { name: 'female_100_floor_15', age: 100, sex: 'female' },
  ];
  fixture.friendVo2 = vo2Cases.map(({ name, age, sex }) => ({
    name,
    age: safe(age),
    sex,
    expected: estimateFriendMedianVo2(age, sex),
  }));

  const keytelCases: Array<{ name: string; args: [number, number, number, string, number | null | undefined] }> = [
    { name: 'male_default_vo2', args: [145, 70, 35, 'male', null] },
    { name: 'male_calibrated_52', args: [145, 70, 35, 'male', 52] },
    { name: 'female_default_vo2', args: [140, 55, 35, 'female', null] },
    { name: 'female_heavy', args: [140, 95, 35, 'female', null] },
    { name: 'other_midpoint', args: [120, 70, 50, 'other', null] },
    { name: 'female_age_12', args: [120, 35, 12, 'female', null] },
    { name: 'female_age_85', args: [120, 45, 85, 'female', null] },
    { name: 'male_110kg_75y', args: [120, 110, 75, 'male', null] },
    { name: 'vo2_below_20_fallback', args: [130, 65, 40, 'male', 19.9] },
    { name: 'vo2_above_85_fallback', args: [130, 65, 40, 'male', 85.1] },
    { name: 'vo2_boundary_20', args: [130, 65, 40, 'male', 20] },
    { name: 'vo2_boundary_85', args: [130, 65, 40, 'female', 85] },
    { name: 'vo2_nan_fallback', args: [130, 65, 40, 'male', NaN] },
    { name: 'hr_below_flex', args: [80, 70, 30, 'male', null] },
    { name: 'undefined_vo2', args: [150, 70, 30, 'male', undefined] },
  ];
  fixture.keytel = keytelCases.map(({ name, args }) => ({
    name,
    hr: safe(args[0]),
    weightKg: args[1],
    age: safe(args[2]),
    sex: args[3],
    vo2Max: args[4] === undefined ? null : safe(args[4]),
    expected: keytelKcalPerMin(args[0], args[1], args[2], args[3], args[4]),
  }));

  const start = 1765200000;
  const mkHr = (bpm: number, count: number, startTs = start, step = 60): Dict[] =>
    Array.from({ length: count }, (_, i) => ({ timestamp: startTs + i * step, bpm }));
  const sleepHr = Array.from({ length: 180 }, (_, i) => ({ timestamp: start + i * 60, bpm: 105 }));
  const bikeStart = start + 10 * 3600;
  const bikeEnd = bikeStart + 40 * 60;
  const dayHr = Array.from({ length: 300 }, (_, i) => {
    const ts = start + 8 * 3600 + i * 60;
    const inBike = ts >= bikeStart && ts <= bikeEnd;
    return { timestamp: ts, bpm: inBike ? 132 : 70 };
  });
  const flexCases = [
    { name: 'below_flex_97', samples: mkHr(97, 60, 1765350000), profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 60, vo2: null, steps: 6000, sleep: null, nonStep: null },
    { name: 'at_flex_98', samples: mkHr(98, 60, 1765350000), profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 60, vo2: null, steps: 6000, sleep: null, nonStep: null },
    { name: 'mid_ramp_104', samples: mkHr(104, 60, 1765350000), profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 60, vo2: null, steps: 6000, sleep: null, nonStep: null },
    { name: 'full_ramp_115', samples: mkHr(115, 60, 1765350000), profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 60, vo2: null, steps: 6000, sleep: null, nonStep: null },
    { name: 'sleep_excluded_all_zero', samples: sleepHr, profile: { age: 35, sex: 'male', heightCm: 175, weightKg: 75 }, rhr: 52, vo2: null, steps: null, sleep: [{ startTime: start, endTime: start + 180 * 60 }], nonStep: null },
    { name: 'sleep_not_excluded', samples: sleepHr, profile: { age: 35, sex: 'male', heightCm: 175, weightKg: 75 }, rhr: 52, vo2: null, steps: null, sleep: null, nonStep: null },
    { name: 'non_step_workout_bike_interval', samples: dayHr, profile: { age: 35, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 51, vo2: 35, steps: 5000, sleep: [], nonStep: [{ startTime: bikeStart, endTime: bikeEnd }] },
    { name: 'bike_interval_without_non_step', samples: dayHr, profile: { age: 35, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 51, vo2: 35, steps: 5000, sleep: [], nonStep: null },
    { name: 'dirty_samples_unsorted_dedup_nan', samples: [
      { timestamp: 1765350000, bpm: 80 },
      { timestamp: 1765350060, bpm: NaN },
      { timestamp: NaN, bpm: 120 },
      { timestamp: 1765350120, bpm: 5 },
      { timestamp: 1765350180, bpm: 130 },
      { timestamp: 1765350000, bpm: 110 },
    ], profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 55, vo2: null, steps: 3000, sleep: null, nonStep: null },
    { name: 'all_off_wrist_single_sample', samples: [{ timestamp: start, bpm: 120 }], profile: { age: 30, sex: 'female', heightCm: null, weightKg: 60 }, rhr: null, vo2: null, steps: 8000, sleep: null, nonStep: null },
    { name: 'missing_weight_returns_null', samples: mkHr(120, 10), profile: { age: 30, sex: 'male', heightCm: 175, weightKg: null }, rhr: 55, vo2: null, steps: 1000, sleep: null, nonStep: null },
    { name: 'zero_weight_returns_null', samples: mkHr(120, 10), profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 0 }, rhr: 55, vo2: null, steps: 1000, sleep: null, nonStep: null },
    { name: 'empty_samples_returns_null', samples: [], profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 55, vo2: null, steps: 1000, sleep: null, nonStep: null },
    { name: 'invalid_only_samples_returns_null', samples: [{ timestamp: start, bpm: 10 }, { timestamp: -5, bpm: 120 }], profile: { age: 30, sex: 'male', heightCm: 175, weightKg: 70 }, rhr: 55, vo2: null, steps: 1000, sleep: null, nonStep: null },
    { name: 'rhr_invalid_fallback_60_and_missing_height', samples: mkHr(130, 20), profile: { age: 50, sex: 'other', heightCm: null, weightKg: 65 }, rhr: 150, vo2: 999, steps: 0, sleep: null, nonStep: null },
    { name: 'periodic_15min_gap_off_wrist', samples: Array.from({ length: 6 }, (_, i) => ({ timestamp: start + i * 900, bpm: 140 })), profile: { age: 40, sex: 'male', heightCm: 180, weightKg: 80, customMaxHr: 190 }, rhr: 55, vo2: 48, steps: 4000, sleep: null, nonStep: null },
    { name: 'multiday_coverage_dedup_same_ts', samples: Array.from({ length: 100 }, (_, i) => ({ timestamp: start + i * 300, bpm: 125 })), profile: { age: 28, sex: 'female', heightCm: 165, weightKg: 58, customMaxHr: 200 }, rhr: 50, vo2: null, steps: 12000, sleep: null, nonStep: null },
  ];
  fixture.hrEnergy = flexCases.map((c) => ({
    name: c.name,
    samples: safe(c.samples),
    profile: safe(c.profile),
    restingHr: safe(c.rhr),
    calibratedVo2Max: c.vo2,
    sleepIntervals: c.sleep === null ? null : safe(c.sleep),
    dailySteps: safe(c.steps),
    nonStepWorkoutIntervals: c.nonStep === null ? null : safe(c.nonStep),
    expected: calculateHrEnergy(c.samples, c.profile, c.rhr, c.vo2, c.sleep === null ? undefined : c.sleep, c.steps, c.nonStep === null ? undefined : c.nonStep),
  }));
  console.log(
    `energy: bmr ${fixture.bmr.length}, friendVo2 ${fixture.friendVo2.length}, keytel ${fixture.keytel.length}, hrEnergy ${fixture.hrEnergy.length}`,
  );
}

// ---------- 8) calculateTrainingLoad ----------
{
  const days = (n: number, startIso: string, make: (i: number, date: string) => Dict): Dict[] => {
    const out: Dict[] = [];
    const [y, m, d] = startIso.split('-').map(Number);
    for (let i = 0; i < n; i++) {
      const dt = new Date(Date.UTC(y, m - 1, d + i));
      const iso = dt.toISOString().slice(0, 10);
      out.push({ date: iso, ...make(i, iso) });
    }
    return out;
  };
  const worn = (trimp: number, aerobic: number, extra: Dict = {}) => ({ rawTrimp: trimp, strainPct: 50, aerobicMin: aerobic, hasHrData: true, ...extra });
  const nonWorn = { rawTrimp: 0, strainPct: 0, aerobicMin: 0, hasHrData: false };

  const cases: Array<{ name: string; entries: Dict[] }> = [
    { name: 'empty', entries: [] },
    { name: 'all_non_wear', entries: days(5, '2026-11-01', () => nonWorn) },
    {
      name: 'sparse_one_worn_day_13_non_wear_calibrating',
      entries: [
        { date: '2026-11-01', ...worn(50, 35) },
        ...days(13, '2026-11-02', () => nonWorn),
      ],
    },
    {
      name: 'five_day_non_wear_gap_pause_decay',
      entries: [
        ...days(16, '2026-11-01', () => worn(50, 30)),
        ...days(5, '2026-11-17', () => nonWorn),
        ...days(7, '2026-11-22', () => worn(50, 30)),
      ],
    },
    {
      name: 'seven_worn_days_tautological_acwr_null',
      entries: days(7, '2026-12-01', () => worn(35, 20)),
    },
    {
      name: 'twelve_worn_days_early_ratio_calibrating',
      entries: [
        ...days(5, '2026-12-01', () => worn(25, 15)),
        ...days(7, '2026-12-06', () => worn(35, 20)),
      ],
    },
    {
      name: 'fourteen_worn_days_partial_morning',
      entries: [
        ...days(13, '2026-12-01', () => worn(40, 25)),
        { date: '2026-12-14', ...worn(5, 0, { isPartialDay: true }) },
      ],
    },
    {
      name: 'fifty_six_days_rising_overreaching',
      entries: days(40, '2026-10-01', () => worn(20, 15)).concat(
        days(16, '2026-11-10', () => worn(80, 45)),
      ),
    },
    {
      name: 'forty_days_constant_productive',
      entries: days(40, '2026-10-01', () => worn(40, 25)),
    },
    {
      name: 'undertraining_low_drop',
      entries: days(20, '2026-11-01', () => worn(25, 10)).concat(
        days(3, '2026-11-21', () => worn(5, 0)),
      ),
    },
    {
      name: 'long_non_wear_ten_days_decays',
      entries: [
        ...days(20, '2026-10-25', () => worn(50, 30)),
        ...days(10, '2026-11-14', () => nonWorn),
        ...days(7, '2026-11-24', () => worn(50, 30)),
      ],
    },
    {
      name: 'more_than_56_entries_truncated',
      entries: days(70, '2026-09-01', (i) => worn(30 + (i % 5) * 5, 20)),
    },
    {
      name: 'partial_day_with_no_hr_keeps_totals',
      entries: [
        ...days(14, '2026-12-01', () => worn(40, 25)),
        { date: '2026-12-15', rawTrimp: 0, strainPct: 0, aerobicMin: 0, hasHrData: false, isPartialDay: true },
      ],
    },
    {
      name: 'partial_day_completed_higher_keeps_current_ewma',
      entries: [
        ...days(14, '2026-12-01', () => worn(40, 25)),
        { date: '2026-12-15', rawTrimp: 120, strainPct: 80, aerobicMin: 60, hasHrData: true, isPartialDay: true },
      ],
    },
    {
      name: 'nonfinite_and_negative_trimp_and_aerobic',
      entries: days(16, '2026-12-01', (i) =>
        i === 3
          ? worn(NaN, NaN)
          : i === 4
            ? worn(-10, -5)
            : worn(30, 20),
      ),
    },
    {
      name: 'day_8_morning_acwr_still_null',
      entries: days(8, '2026-12-01', () => worn(45, 30)),
    },
    {
      name: 'twenty_day_high_acute_overreaching',
      entries: days(16, '2026-11-01', () => worn(10, 5)).concat(
        days(4, '2026-11-17', () => worn(120, 60)),
      ),
    },
  ];
  fixture.trainingLoad = cases.map(({ name, entries }) => ({
    name,
    entries: safe(entries),
    expected: calculateTrainingLoad(entries),
  }));
  console.log(`trainingLoad: ${fixture.trainingLoad.length}`);
}

// ---------- 9) calculateTargetStrain ----------
{
  const mkLoad = (overrides: Dict = {}): Dict => ({
    acuteTrimp7d: 50,
    chronicTrimp28d: 50,
    acwr: 1.0,
    status: 'maintaining',
    activeSpanDays: 20,
    wornDays: 20,
    calibrating: false,
    weeklyTrimpTotal: 350,
    weeklyAerobicMin: 160,
    weeklyAerobicGoalMin: 150,
    ...overrides,
  });
  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'green_score_88_in_zone_done', input: { recoveryScore: 88, recoveryZone: 'green', currentStrainPct: 60, trainingLoad: mkLoad() } },
    { name: 'green_score_88_below_green_push', input: { recoveryScore: 88, recoveryZone: 'green', currentStrainPct: 20, trainingLoad: mkLoad() } },
    { name: 'green_score_70_below_green_push', input: { recoveryScore: 70, recoveryZone: 'green', currentStrainPct: 10, trainingLoad: mkLoad() } },
    { name: 'green_score_70_above_target', input: { recoveryScore: 70, recoveryZone: 'green', currentStrainPct: 85, trainingLoad: mkLoad() } },
    { name: 'green_undertraining_boost_below', input: { recoveryScore: 80, recoveryZone: 'green', currentStrainPct: 20, trainingLoad: mkLoad({ status: 'undertraining' }) } },
    { name: 'green_undertraining_boost_in_zone', input: { recoveryScore: 80, recoveryZone: 'green', currentStrainPct: 60, trainingLoad: mkLoad({ status: 'undertraining' }) } },
    { name: 'green_overreaching_capped_below', input: { recoveryScore: 80, recoveryZone: 'green', currentStrainPct: 10, trainingLoad: mkLoad({ status: 'overreaching' }) } },
    { name: 'green_overreaching_capped_in_zone', input: { recoveryScore: 80, recoveryZone: 'green', currentStrainPct: 55, trainingLoad: mkLoad({ status: 'overreaching' }) } },
    { name: 'yellow_steady_below', input: { recoveryScore: 55, recoveryZone: 'yellow', currentStrainPct: 10, trainingLoad: mkLoad() } },
    { name: 'yellow_steady_in_zone', input: { recoveryScore: 55, recoveryZone: 'yellow', currentStrainPct: 40, trainingLoad: mkLoad() } },
    { name: 'yellow_above_target', input: { recoveryScore: 55, recoveryZone: 'yellow', currentStrainPct: 60, trainingLoad: mkLoad() } },
    { name: 'yellow_overreaching_capped_below', input: { recoveryScore: 55, recoveryZone: 'yellow', currentStrainPct: 10, trainingLoad: mkLoad({ status: 'overreaching' }) } },
    { name: 'red_recover_below', input: { recoveryScore: 20, recoveryZone: 'red', currentStrainPct: 5, trainingLoad: mkLoad() } },
    { name: 'red_in_zone_not_in_zone_done', input: { recoveryScore: 20, recoveryZone: 'red', currentStrainPct: 20, trainingLoad: mkLoad() } },
    { name: 'red_overreaching_no_extra_cap', input: { recoveryScore: 20, recoveryZone: 'red', currentStrainPct: 30, trainingLoad: mkLoad({ status: 'overreaching' }) } },
    { name: 'red_health_alert_capped', input: { recoveryScore: 20, recoveryZone: 'red', currentStrainPct: 10, trainingLoad: mkLoad(), healthAlert: true } },
    { name: 'yellow_health_alert_rest', input: { recoveryScore: 55, recoveryZone: 'yellow', currentStrainPct: 12, trainingLoad: mkLoad(), healthAlert: true } },
    { name: 'green_health_alert_rest', input: { recoveryScore: 90, recoveryZone: 'green', currentStrainPct: 5, trainingLoad: mkLoad(), healthAlert: true } },
    { name: 'green_health_alert_above_target_takes_precedence', input: { recoveryScore: 90, recoveryZone: 'green', currentStrainPct: 80, trainingLoad: mkLoad(), healthAlert: true } },
    { name: 'calibrating_moderate_below', input: { recoveryScore: null, recoveryZone: 'calibrating', currentStrainPct: 10, trainingLoad: mkLoad() } },
    { name: 'calibrating_in_zone', input: { recoveryScore: null, recoveryZone: 'calibrating', currentStrainPct: 45, trainingLoad: mkLoad() } },
    { name: 'calibrating_above_target', input: { recoveryScore: null, recoveryZone: 'calibrating', currentStrainPct: 70, trainingLoad: mkLoad() } },
    { name: 'pending_awaiting_sleep_with_health_alert', input: { recoveryScore: null, recoveryZone: 'pending', currentStrainPct: 0, trainingLoad: mkLoad(), healthAlert: true } },
    { name: 'green_score_85_boundary', input: { recoveryScore: 85, recoveryZone: 'green', currentStrainPct: 55, trainingLoad: mkLoad() } },
    { name: 'green_score_84_9_boundary', input: { recoveryScore: 84.9, recoveryZone: 'green', currentStrainPct: 55, trainingLoad: mkLoad() } },
  ];
  fixture.targetStrain = cases.map(({ name, input }) => ({
    name,
    input: safe(input),
    expected: calculateTargetStrain(input),
  }));
  console.log(`targetStrain: ${fixture.targetStrain.length}`);
}

// ---------- 10) Travel ----------
{
  const tpeToLa = [
    { date: '2026-12-01', tzOffsetMin: 480 },
    { date: '2026-12-02', tzOffsetMin: 480 },
    { date: '2026-12-03', tzOffsetMin: 480 },
    { date: '2026-12-04', tzOffsetMin: -480 },
    { date: '2026-12-05', tzOffsetMin: -480 },
  ];
  const laToTpe = [
    { date: '2026-12-01', tzOffsetMin: -480 },
    { date: '2026-12-02', tzOffsetMin: -480 },
    { date: '2026-12-03', tzOffsetMin: 480 },
  ];
  const layoverTrip = [
    { date: '2026-12-01', tzOffsetMin: 480 },
    { date: '2026-12-02', tzOffsetMin: 480 },
    { date: '2026-12-03', tzOffsetMin: 240 },
    { date: '2026-12-04', tzOffsetMin: 0 },
  ];
  const cases: Array<{ name: string; dailyOffsets: Dict[]; effectiveDate: string }> = [
    { name: 'taipei_to_la_active_day1', dailyOffsets: tpeToLa, effectiveDate: '2026-12-05' },
    {
      name: 'taipei_to_la_expired_day7',
      dailyOffsets: [...tpeToLa, { date: '2026-12-10', tzOffsetMin: -480 }, { date: '2026-12-11', tzOffsetMin: -480 }],
      effectiveDate: '2026-12-11',
    },
    { name: 'la_to_taipei_westward', dailyOffsets: laToTpe, effectiveDate: '2026-12-03' },
    {
      name: 'tokyo_1h_never_triggers',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: 540 },
      ],
      effectiveDate: '2026-12-03',
    },
    {
      name: 'single_day_glitch_never_triggers',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: -300 },
        { date: '2026-12-04', tzOffsetMin: 480 },
      ],
      effectiveDate: '2026-12-04',
    },
    { name: 'layover_dubai_to_london', dailyOffsets: layoverTrip, effectiveDate: '2026-12-04' },
    { name: 'empty_offsets', dailyOffsets: [], effectiveDate: '2026-12-04' },
    { name: 'empty_effective_date', dailyOffsets: tpeToLa, effectiveDate: '' },
    {
      name: 'fewer_than_three_after_filter',
      dailyOffsets: [
        { date: '2026-12-04', tzOffsetMin: -480 },
        { date: '2026-12-05', tzOffsetMin: -480 },
        { date: '2026-12-06', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-05',
    },
    {
      name: 'duplicate_dates_latest_wins_and_future_ignored',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: 480 },
        { date: '2026-12-04', tzOffsetMin: -480 },
        { date: '2026-12-05', tzOffsetMin: -480 },
        { date: '2026-12-06', tzOffsetMin: 0 },
      ],
      effectiveDate: '2026-12-04',
    },
    {
      name: 'stale_latest_beyond_two_days',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-06',
    },
    {
      name: 'stale_exactly_two_days_still_active',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-05',
    },
    {
      name: 'invalid_offsets_filtered',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-01', tzOffsetMin: 900 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: -900 },
        { date: '2026-12-04', tzOffsetMin: -480 },
        { date: '2026-12-05', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-05',
    },
    {
      name: 'fractional_offset_rounded_latest_wins',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480.4 },
        { date: '2026-12-02', tzOffsetMin: 480.2 },
        { date: '2026-12-03', tzOffsetMin: -479.6 },
        { date: '2026-12-04', tzOffsetMin: -480.1 },
      ],
      effectiveDate: '2026-12-04',
    },
    {
      name: 'half_hour_dest_india_eastward',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 0 },
        { date: '2026-12-02', tzOffsetMin: 0 },
        { date: '2026-12-03', tzOffsetMin: 330 },
        { date: '2026-12-04', tzOffsetMin: 330 },
      ],
      effectiveDate: '2026-12-04',
    },
    {
      name: 'origin_only_one_day_not_established',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: -480 },
        { date: '2026-12-03', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-03',
    },
    {
      name: 'arrival_idx_zero_no_prior',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: -480 },
        { date: '2026-12-02', tzOffsetMin: -480 },
        { date: '2026-12-03', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-03',
    },
    {
      name: 'dst_one_hour_variance_matches_origin',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 60 },
        { date: '2026-12-02', tzOffsetMin: 60 },
        { date: '2026-12-03', tzOffsetMin: 0 },
        { date: '2026-12-04', tzOffsetMin: 480 },
        { date: '2026-12-05', tzOffsetMin: 480 },
      ],
      effectiveDate: '2026-12-05',
    },
    {
      name: 'date_diff_ex_plus_nine_days_after_arrival',
      dailyOffsets: [
        { date: '2026-12-01', tzOffsetMin: 480 },
        { date: '2026-12-02', tzOffsetMin: 480 },
        { date: '2026-12-03', tzOffsetMin: -480 },
      ],
      effectiveDate: '2026-12-12',
    },
  ];
  fixture.travel = cases.map(({ name, dailyOffsets, effectiveDate }) => ({
    name,
    dailyOffsets: safe(dailyOffsets),
    effectiveDate,
    expected: calculateTravelStatus(dailyOffsets, effectiveDate),
  }));

  const shiftCases: Array<[number, number]> = [
    [480, -480],
    [-480, 480],
    [480, 0],
    [480, 540],
    [0, 0],
    [0, 840],
    [840, -720],
    [-720, 840],
    [480, 480],
    [-300, -315],
    [-300, -316],
  ];
  fixture.circularTzShift = shiftCases.map(([origin, current]) => ({
    originOffsetMin: origin,
    currentOffsetMin: current,
    expected: circularTzShiftMin(origin, current),
  }));

  const utcCases = [480, -480, 330, 0, 345, -210, 60, -60, 840, -720, 479.6, -479.5, 0.4, -0.4, 59.4, 59.5];
  fixture.formatUtcOffset = utcCases.map((v) => ({
    offsetMin: safe(v),
    expected: formatUtcOffset(v),
  }));
  fixture.inactiveTravel = { expected: createInactiveTravelStatus() };
  console.log(
    `travel: cases ${fixture.travel.length}, circular ${fixture.circularTzShift.length}, utc ${fixture.formatUtcOffset.length}`,
  );
}

// ---------- 11) computePeriodComparison ----------
{
  const targetDate = '2026-12-13';
  const mkPoint = (date: string, overrides: Dict = {}): Dict => ({
    date,
    recoveryScore: 76,
    hrvMs: 64,
    restingHrBpm: 52,
    sleepDurationMin: 430,
    spo2Avg: 97.2,
    steps: 7800,
    activeCalories: 540,
    strainPct: 50,
    rawTrimp: 55,
    stressAvg: 40,
    ...overrides,
  });
  const shift = (iso: string, delta: number): string => {
    const [y, m, d] = iso.split('-').map(Number);
    return new Date(Date.UTC(y, m - 1, d + delta)).toISOString().slice(0, 10);
  };

  const full30: Dict[] = [];
  for (let i = 30; i >= 1; i--) {
    const isRecent7 = i <= 7;
    full30.push(mkPoint(shift(targetDate, -i), {
      recoveryScore: isRecent7 ? 79 : 75,
      hrvMs: isRecent7 ? 64 : 62,
      restingHrBpm: isRecent7 ? 52 : 53,
      sleepDurationMin: isRecent7 ? 432 : 420,
      spo2Avg: 97.1,
      steps: isRecent7 ? 7900 : 7300,
      activeCalories: isRecent7 ? 580 : 520,
      strainPct: isRecent7 ? 54 : 48,
      stressAvg: isRecent7 ? 42 : 44,
    }));
  }
  const full30WithToday: Dict[] = [
    ...full30,
    mkPoint(targetDate, {
      recoveryScore: 88,
      hrvMs: 70,
      restingHrBpm: 49,
      sleepDurationMin: 460,
      spo2Avg: 96.8,
      steps: 4200,
      activeCalories: 310,
      strainPct: 22,
      stressAvg: 34,
    }),
  ];

  const cases: Array<{ name: string; input: Dict }> = [
    { name: 'full_30_days_target_today', input: { targetDate, isTargetToday: true, dailyPoints: full30WithToday } },
    { name: 'full_30_days_target_past', input: { targetDate, isTargetToday: false, dailyPoints: full30WithToday } },
    {
      name: 'sparse_missing_target_fields_excluded_metrics',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          mkPoint(targetDate, {
            recoveryScore: null,
            hrvMs: null,
            sleepDurationMin: 0,
            spo2Avg: null,
            stressAvg: null,
          }),
        ],
      },
    },
    {
      name: 'empty_daily_points',
      input: { targetDate, isTargetToday: false, dailyPoints: [] },
    },
    {
      name: 'target_point_absent_all_excluded_stress_silent',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: full30, // no target row
      },
    },
    {
      name: 'nap_only_days_below_180_excluded_from_sleep',
      input: {
        targetDate,
        isTargetToday: false,
        dailyPoints: [
          ...full30,
          mkPoint(shift(targetDate, -3), { sleepDurationMin: 90 }),
          mkPoint(targetDate, { sleepDurationMin: 420 }),
        ],
      },
    },
    {
      name: 'strain_zero_with_raw_trimp_positive_uses_zero',
      input: {
        targetDate,
        isTargetToday: false,
        dailyPoints: [
          ...full30,
          mkPoint(targetDate, { strainPct: 0, rawTrimp: 25 }),
        ],
      },
    },
    {
      name: 'strain_zero_and_raw_trimp_zero_excluded',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          ...full30,
          mkPoint(targetDate, { strainPct: 0, rawTrimp: 0 }),
        ],
      },
    },
    {
      name: 'out_of_range_values_filtered',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          mkPoint(shift(targetDate, -1), { hrvMs: 4, restingHrBpm: 20, spo2Avg: 69, stressAvg: 0, steps: 0, activeCalories: 0 }),
          mkPoint(shift(targetDate, -2), { hrvMs: 301, restingHrBpm: 131, spo2Avg: 101, stressAvg: 101, steps: -5, activeCalories: -1 }),
          mkPoint(targetDate, { hrvMs: 60, restingHrBpm: 52, spo2Avg: 97, stressAvg: 35, steps: 5000, activeCalories: 300 }),
        ],
      },
    },
    {
      name: 'hrv_geometric_mean_and_boundary_deadbands',
      input: {
        targetDate,
        isTargetToday: false,
        dailyPoints: [
          mkPoint(shift(targetDate, -1), { recoveryScore: 78, hrvMs: 50, restingHrBpm: 51, sleepDurationMin: 440, spo2Avg: 97.0, steps: 8000, activeCalories: 500, strainPct: 50, stressAvg: 40 }),
          mkPoint(shift(targetDate, -2), { recoveryScore: 78, hrvMs: 80, restingHrBpm: 51, sleepDurationMin: 440, spo2Avg: 97.0, steps: 8000, activeCalories: 500, strainPct: 50, stressAvg: 40 }),
          mkPoint(targetDate, { recoveryScore: 80, hrvMs: 65, restingHrBpm: 50, sleepDurationMin: 450, spo2Avg: 97.5, steps: 8300, activeCalories: 530, strainPct: 53, stressAvg: 38 }),
        ],
      },
    },
    {
      name: 'hrv_invalid_values_only_target',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          mkPoint(shift(targetDate, -1), { hrvMs: 5 }),
          mkPoint(targetDate, { hrvMs: 64 }),
        ],
      },
    },
    {
      name: 'duplicate_date_last_wins_and_empty_date_ignored',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          mkPoint('', { recoveryScore: 10 }),
          mkPoint(shift(targetDate, -1), { recoveryScore: 70 }),
          mkPoint(shift(targetDate, -1), { recoveryScore: 74 }),
          mkPoint(targetDate, { recoveryScore: 80 }),
        ],
      },
    },
    {
      name: 'window_inclusive_boundaries_d7_d30',
      input: {
        targetDate,
        isTargetToday: false,
        dailyPoints: [
          mkPoint(shift(targetDate, -30), { recoveryScore: 60 }), // included in 30d
          mkPoint(shift(targetDate, -31), { recoveryScore: 99 }), // excluded
          mkPoint(shift(targetDate, -7), { recoveryScore: 66 }), // included in 7d & 30d
          mkPoint(shift(targetDate, -8), { recoveryScore: 70 }), // 30d only
          mkPoint(shift(targetDate, -1), { recoveryScore: 72 }),
          mkPoint(shift(targetDate, 1), { recoveryScore: 50 }), // future excluded
          mkPoint(targetDate, { recoveryScore: 80 }),
        ],
      },
    },
    {
      name: 'stress_historical_present_target_missing_goes_excluded',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          mkPoint(shift(targetDate, -1), { stressAvg: 40 }),
          mkPoint(targetDate, { stressAvg: null }),
        ],
      },
    },
    {
      name: 'stress_historical_absent_target_missing_silent',
      input: {
        targetDate,
        isTargetToday: true,
        dailyPoints: [
          mkPoint(shift(targetDate, -1), { stressAvg: null }),
          mkPoint(targetDate, { stressAvg: null }),
        ],
      },
    },
    {
      name: 'deadband_exact_boundary_not_neutral',
      input: {
        targetDate,
        isTargetToday: false,
        dailyPoints: [
          mkPoint(shift(targetDate, -1), { recoveryScore: 78, hrvMs: 63, restingHrBpm: 51, spo2Avg: 97.5, steps: 7800, activeCalories: 500, strainPct: 47, stressAvg: 40, sleepDurationMin: 430 }),
          mkPoint(targetDate, { recoveryScore: 80, hrvMs: 64, restingHrBpm: 52, spo2Avg: 97.5, steps: 8100, activeCalories: 530, strainPct: 50, stressAvg: 42, sleepDurationMin: 440 }),
        ],
      },
    },
  ];
  fixture.comparison = cases.map(({ name, input }) => ({
    name,
    input: safe(input),
    expected: computePeriodComparison(input),
  }));
  console.log(`comparison: ${fixture.comparison.length}`);
}

const outPath = resolve(__dirname, 'fixtures/analytics-a.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath}`);
