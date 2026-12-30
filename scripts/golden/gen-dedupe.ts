// 生成去重合并与 SQL 行编解码黄金向量：直接动态 import 参考实现 miband-pulse 的权威模块
// （`domain/dedupe.ts`、`storage/sqlCodec.ts` 未从 `core/src/index.ts` 转出，故按文件路径导入）。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-dedupe.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;
const refDedupeUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/domain/dedupe.ts')).href;
const refCodecUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/storage/sqlCodec.ts')).href;

const core: any = await import(refIndexUrl);
const dedupeMod: any = await import(refDedupeUrl);
const codecMod: any = await import(refCodecUrl);

const {
  mergedIntervalSec,
  sleepRecordsOverlap,
  donateSleepSignals,
  donateSleepStagesIfMissing,
  dedupeSleepRecords,
  workoutRichnessScore,
  clusterAndMergeWorkouts,
  dedupeStoredWorkouts,
} = dedupeMod;
const {
  encodeSleepParams,
  encodeWorkoutParams,
  encodeHeartRateParams,
  encodeRestingHrParams,
  encodeSpO2Params,
  encodeStressParams,
  encodeStepsParams,
  encodeCaloriesParams,
  mapSleepRow,
  mapWorkoutRow,
  mergeSleepRowInMemory,
  mergeWorkoutRowInMemory,
  buildMetricUpsertSpecs,
} = codecMod;

const loaded: Record<string, unknown> = {
  mergedIntervalSec,
  sleepRecordsOverlap,
  donateSleepSignals,
  donateSleepStagesIfMissing,
  dedupeSleepRecords,
  workoutRichnessScore,
  clusterAndMergeWorkouts,
  dedupeStoredWorkouts,
  encodeSleepParams,
  encodeWorkoutParams,
  encodeHeartRateParams,
  encodeRestingHrParams,
  encodeSpO2Params,
  encodeStressParams,
  encodeStepsParams,
  encodeCaloriesParams,
  mapSleepRow,
  mapWorkoutRow,
  mergeSleepRowInMemory,
  mergeWorkoutRowInMemory,
  buildMetricUpsertSpecs,
};
for (const [name, fn] of Object.entries(loaded)) {
  if (typeof fn !== 'function') {
    throw new Error(`mihealth-golden: 无法从 ${ref} 加载 ${name}`);
  }
}
if (typeof core.formatDateWithTzOffset !== 'function') {
  throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载 formatDateWithTzOffset`);
}

// ---------- 固定合成数据（不含任何真实用户数据） ----------
const T0 = 1765300000; // 2025-12-09T19:46:40Z
const TZ = 'Asia/Shanghai';

type Dict = Record<string, any>;

const emptySleep = (overrides: Dict): Dict => ({
  startTime: T0,
  endTime: T0 + 420 * 60,
  inBedStart: T0,
  inBedEnd: T0 + 420 * 60,
  inBedStartTs: null,
  inBedEndTs: null,
  durationMin: 420,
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
  tzOffsetMin: 480,
  ...overrides,
});

// StoredSleepRow 形状（参考 Omit<SleepSession, 'inBedStart' | 'inBedEnd' | 'tzIn15Min'> & { date }）
const storedSleep = (overrides: Dict): Dict => {
  const { inBedStart: _a, inBedEnd: _b, tzIn15Min: _c, ...rest } = emptySleep(overrides);
  return { ...rest, date: '2025-12-10', ...overrides };
};

const emptyWorkout = (overrides: Dict): Dict => ({
  startTime: T0 + 7200,
  endTime: T0 + 7200 + 1800,
  sportKey: 'outdoor_running',
  category: 'running',
  sportType: 1,
  durationSec: 1800,
  distanceM: null,
  calories: null,
  avgHr: null,
  maxHr: null,
  minHr: null,
  avgPaceSecPerKm: null,
  maxSpeedKmh: null,
  steps: null,
  avgCadence: null,
  zonesSec: { warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 },
  elevationGainM: null,
  elevationLossM: null,
  aerobicEffect: null,
  anaerobicEffect: null,
  recoveryTimeHours: null,
  avgStrideCm: null,
  avgGroundContactMs: null,
  tzOffsetMin: 480,
  weatherTempC: null,
  weatherHumidityPct: null,
  weatherDewPointC: null,
  weatherCityId: null,
  ...overrides,
});

const storedWorkout = (overrides: Dict, date = '2025-12-10'): Dict => ({
  ...emptyWorkout(overrides),
  date,
});

const fixture: Dict = {};

// 1) mergedIntervalSec
{
  const sets: Array<Array<{ start: number; end: number }>> = [
    [],
    [{ start: 10, end: 10 }, { start: 20, end: 10 }],
    [{ start: 0, end: 60 }],
    [
      { start: 100, end: 200 }, { start: 150, end: 300 }, { start: 400, end: 450 },
      { start: 440, end: 500 }, { start: 600, end: 600 },
    ],
    [{ start: 50, end: 100 }, { start: 0, end: 50 }, { start: 120, end: 130 }],
  ];
  fixture.mergedIntervalSec = {
    cases: sets.map((intervals) => ({ intervals, expected: mergedIntervalSec(intervals) })),
  };
}

// 2) sleepRecordsOverlap
{
  const pairs: Array<[Dict, Dict]> = [
    [emptySleep({}), emptySleep({})],
    [emptySleep({ startTime: T0, endTime: T0 + 600 }), emptySleep({ startTime: T0 + 1200, endTime: T0 + 1800 })],
    [emptySleep({ startTime: T0, endTime: T0 + 600 }), emptySleep({ startTime: T0 + 360, endTime: T0 + 960 })],
    [emptySleep({ startTime: T0, endTime: T0 + 600 }), emptySleep({ startTime: T0 + 310, endTime: T0 + 910 })],
    [emptySleep({ startTime: T0, endTime: T0 + 60 }), emptySleep({ startTime: T0 + 300, endTime: T0 + 360 })],
    [emptySleep({ startTime: T0, endTime: T0 + 60 }), emptySleep({ startTime: T0 + 301, endTime: T0 + 361 })],
    [emptySleep({ startTime: T0, endTime: T0 + 600 }), emptySleep({ startTime: T0 + 300, endTime: T0 + 900 })],
    [emptySleep({ startTime: T0, endTime: T0 + 600 }), emptySleep({ startTime: T0 + 600, endTime: T0 + 1200 })],
  ];
  fixture.sleepRecordsOverlap = {
    cases: pairs.map(([a, b]) => ({ a, b, expected: sleepRecordsOverlap(a, b) })),
  };
}

// 3) donateSleepSignals / donateSleepStagesIfMissing
{
  const target = emptySleep({
    startTime: T0,
    endTime: T0 + 420 * 60,
    inBedStart: T0,
    inBedEnd: T0 + 420 * 60,
    durationMin: 420,
  });
  const donor = emptySleep({
    startTime: T0 - 60,
    endTime: T0 + 420 * 60 + 120,
    inBedStart: T0 - 60,
    inBedEnd: T0 + 420 * 60 + 120,
    durationMin: 420,
    avgHrvMs: 62.5,
    minHrvMs: 40,
    maxHrvMs: 90,
    hrvAnalysisTimeSec: T0 + 3600,
    avgHr: 52,
    breathRate: 14.5,
    breathQuality: 88,
    tzIn15Min: 32,
    tzOffsetMin: 480,
    inBedStartTs: T0 - 60,
    inBedEndTs: T0 + 420 * 60 + 120,
  });
  donateSleepSignals(target, donor);
  fixture.donateSleepSignals = { target, donor, expected: target };

  // donor 的 inBedStartTs 晚于 target.startTime 且 start 差 601s；inBedEndTs 晚 601s 超窗口 → 均不捐赠
  const t2 = emptySleep({ inBedStart: T0, inBedEnd: T0 + 420 * 60 });
  const d2 = emptySleep({
    startTime: T0 + 601,
    endTime: T0 + 420 * 60 + 601,
    inBedStartTs: T0 + 601,
    inBedEndTs: T0 + 420 * 60 + 601,
  });
  donateSleepSignals(t2, d2);
  fixture.donateSleepSignalsOutOfWindow = { target: t2, donor: d2, expected: t2 };
}
{
  const target = storedSleep({
    startTime: T0 + 30 * 60,
    endTime: T0 + 150 * 60,
    durationMin: 120,
    avgHrvMs: 66,
  });
  const donor = storedSleep({
    startTime: T0,
    endTime: T0 + 420 * 60,
    durationMin: 420,
    deepMin: 95,
    lightMin: 225,
    remMin: 100,
    awakeMin: 10,
    efficiency: 96,
    stages: [
      { startTime: T0, endTime: T0 + 3600, stage: 3 },
      { startTime: T0 + 3600, endTime: T0 + 7200, stage: 2 },
    ],
    date: '2025-12-11',
  });
  donateSleepStagesIfMissing(target, donor);
  fixture.donateSleepStagesIfMissing = { target, donor, expected: target };
}

// 4) dedupeStoredSleepRows 场景
{
  const scenarios: Array<{ name: string; input: Dict[]; expected: Dict[] }> = [];
  const add = (name: string, input: Dict[]) => {
    scenarios.push({ name, input, expected: dedupeSleepRecords(input) });
  };

  add('empty', []);
  add('single', [storedSleep({})]);

  // 重叠两行：带 stage 的完整夜 + 带 HRV 的短碎片（短碎片捐赠 HRV，不截断整夜）
  add('overlap_fragment_donates_hrv', [
    storedSleep({
      startTime: T0,
      endTime: T0 + 420 * 60,
      durationMin: 420,
      deepMin: 95,
      lightMin: 225,
      remMin: 100,
      awakeMin: 10,
      efficiency: 96,
      stages: [
        { startTime: T0, endTime: T0 + 7200, stage: 3 },
        { startTime: T0 + 7200, endTime: T0 + 420 * 60, stage: 2 },
      ],
      avgHrvMs: null,
    }),
    storedSleep({
      startTime: T0 + 60 * 60,
      endTime: T0 + 180 * 60,
      durationMin: 120,
      avgHrvMs: 68.5,
      hrvAnalysisTimeSec: T0 + 180 * 60,
      minHrvMs: 55,
      maxHrvMs: 82,
      avgHr: 51,
      inBedStartTs: T0 + 60 * 60,
      inBedEndTs: T0 + 180 * 60,
    }),
  ]);

  // 重叠两行：stage 缺失由 donor 补全（带 stage 的主行 + 有 HRV/HR/呼吸 的镜像行）
  add('overlap_stage_missing_donated', [
    storedSleep({
      startTime: T0,
      endTime: T0 + 420 * 60,
      durationMin: 420,
      avgHrvMs: 64,
      avgHr: 54,
      breathRate: 14.2,
      breathQuality: 90,
    }),
    storedSleep({
      startTime: T0,
      endTime: T0 + 420 * 60,
      durationMin: 420,
      deepMin: 90,
      lightMin: 230,
      remMin: 100,
      awakeMin: 15,
      efficiency: 94,
      stages: [
        { startTime: T0, endTime: T0 + 3600, stage: 3 },
        { startTime: T0 + 3600, endTime: T0 + 7200, stage: 2 },
        { startTime: T0 + 7200, endTime: T0 + 10800, stage: 4 },
      ],
    }),
  ]);

  // 非重叠保留（两段独立睡眠，间隔 > 2h）
  add('non_overlapping_kept', [
    storedSleep({ startTime: T0, endTime: T0 + 60 * 60, durationMin: 60, date: '2025-12-10' }),
    storedSleep({
      startTime: T0 + 360 * 60,
      endTime: T0 + 780 * 60,
      durationMin: 420,
      deepMin: 95,
      lightMin: 225,
      remMin: 100,
      efficiency: 96,
      stages: [{ startTime: T0 + 360 * 60, endTime: T0 + 480 * 60, stage: 3 }],
      date: '2025-12-10',
    }),
  ]);

  // 睡眠多段聚类：三个互相重叠的行聚为一簇
  add('multi_row_cluster', [
    storedSleep({
      startTime: T0,
      endTime: T0 + 480 * 60,
      durationMin: 480,
      deepMin: 100,
      lightMin: 260,
      remMin: 120,
      awakeMin: 10,
      efficiency: 96,
      stages: [{ startTime: T0, endTime: T0 + 3600, stage: 3 }],
      avgHr: 52,
    }),
    storedSleep({
      startTime: T0 + 2 * 60,
      endTime: T0 + 470 * 60,
      durationMin: 468,
      avgHrvMs: 61.2,
      minHrvMs: 44,
      maxHrvMs: 79,
      avgHr: 53,
    }),
    storedSleep({
      startTime: T0 + 5 * 60,
      endTime: T0 + 300 * 60,
      durationMin: 295,
      avgHrvMs: 59,
      breathRate: 13.8,
      breathQuality: 85,
      inBedStartTs: T0 - 120,
      inBedEndTs: T0 + 480 * 60 + 60,
    }),
  ]);

  // 跨段摘要抑制：无 stage 的整夜摘要 + 两个互不相交的 staged 短段 → 摘要被抑制，短段保留并获捐赠 HRV
  add('spanning_summary_suppressed', [
    storedSleep({
      startTime: T0,
      endTime: T0 + 420 * 60,
      durationMin: 420,
      avgHrvMs: 60,
    }),
    storedSleep({
      startTime: T0,
      endTime: T0 + 120 * 60,
      durationMin: 120,
      deepMin: 30,
      lightMin: 70,
      remMin: 20,
      stages: [{ startTime: T0, endTime: T0 + 3600, stage: 3 }],
    }),
    storedSleep({
      startTime: T0 + 150 * 60,
      endTime: T0 + 420 * 60,
      durationMin: 270,
      deepMin: 60,
      lightMin: 150,
      remMin: 60,
      stages: [{ startTime: T0 + 150 * 60, endTime: T0 + 180 * 60, stage: 2 }],
    }),
  ]);

  // H-CORE-2：整夜（staged, 480m, 无 HRV）+ 短 HRV 片段（60m）→ 保留整夜并继承 HRV
  add('full_night_vs_short_hrv_fragment', [
    storedSleep({
      startTime: 1765320000,
      endTime: 1765320000 + 480 * 60,
      durationMin: 480,
      deepMin: 100,
      lightMin: 260,
      remMin: 120,
      awakeMin: 10,
      efficiency: 96,
      stages: [{ startTime: 1765320000, endTime: 1765323600, stage: 3 }],
      avgHrvMs: null,
      avgHr: 52,
    }),
    storedSleep({
      startTime: 1765320000,
      endTime: 1765320000 + 60 * 60,
      durationMin: 60,
      avgHrvMs: 68,
      minHrvMs: 55,
      maxHrvMs: 82,
      hrvAnalysisTimeSec: 1765320000 + 1800,
    }),
  ]);

  // 聚类内参考时长（85% 门槛）：100m 无 stage 无 HRV / 88m 无 stage 有 HRV / 80m 有 stage
  add('near_full_threshold_ranking', [
    storedSleep({ startTime: 1765320000, endTime: 1765320000 + 100 * 60, durationMin: 100, deepMin: 25, lightMin: 55, remMin: 20, stages: [], avgHrvMs: null }),
    storedSleep({ startTime: 1765320000, endTime: 1765320000 + 88 * 60, durationMin: 88, deepMin: 0, lightMin: 0, remMin: 0, stages: [], avgHrvMs: 60 }),
    storedSleep({ startTime: 1765320000, endTime: 1765320000 + 80 * 60, durationMin: 80, deepMin: 0, lightMin: 0, remMin: 0, stages: [{ startTime: 1765320000, endTime: 1765320000 + 600, stage: 3 }], avgHrvMs: null }),
  ]);

  // 分夜两段 + 整夜摘要（physiology-fixes：摘要被抑制，保留两段）
  add('split_night_with_full_summary', [
    storedSleep({ startTime: T0, endTime: T0 + 480 * 60, durationMin: 480, date: '2025-12-11' }),
    storedSleep({ startTime: T0, endTime: T0 + 240 * 60, durationMin: 240, deepMin: 0, lightMin: 0, remMin: 0, date: '2025-12-11' }),
    storedSleep({ startTime: T0 + 90 * 60, endTime: T0 + 420 * 60, durationMin: 330, deepMin: 0, lightMin: 0, remMin: 0, date: '2025-12-11' }),
  ]);

  fixture.dedupeStoredSleepRows = { scenarios };
}

// 5) workoutRichnessScore
{
  const cases: Array<{ record: Dict; phone: boolean; expected: number }> = [];
  const add = (record: Dict, phone: boolean) => {
    cases.push({ record, phone, expected: workoutRichnessScore(record, phone) });
  };
  add(emptyWorkout({}), false);
  add(emptyWorkout({}), true);
  add(
    emptyWorkout({
      avgHr: 150, maxHr: 170, distanceM: 5000, calories: 350, avgPaceSecPerKm: 360,
      steps: 4500, elevationGainM: 40, aerobicEffect: 3.2, recoveryTimeHours: 24,
      avgStrideCm: 110,
      zonesSec: { warmup: 60, fatBurn: 300, aerobic: 840, anaerobic: 600, extreme: 0 },
    }),
    false,
  );
  add(emptyWorkout({ anaerobicEffect: 1.5, elevationLossM: 30, avgGroundContactMs: 240 }), true);
  add(emptyWorkout({ maxHr: 160, calories: 200, maxSpeedKmh: 10, minHr: 100 }), false);
  fixture.workoutRichnessScore = { cases };
}

// 6) dedupeStoredWorkouts 场景（内部即 clusterAndMergeWorkouts，richness = workoutRichnessScore(record, false)）
{
  const bandRun = storedWorkout({
    startTime: T0 + 7200,
    endTime: T0 + 7200 + 1800,
    sportKey: 'outdoor_running',
    category: 'running',
    avgHr: 152,
    maxHr: 170,
    minHr: 115,
    avgCadence: 155,
    zonesSec: { warmup: 60, fatBurn: 300, aerobic: 1000, anaerobic: 440, extreme: 0 },
    aerobicEffect: 3.4,
  });
  const phoneGps = storedWorkout(
    {
      startTime: T0 + 7200 + 120,
      endTime: T0 + 7200 + 1800 + 120,
      sportKey: 'running',
      category: 'running',
      durationSec: 1800,
      distanceM: 5000,
      calories: 340,
      avgPaceSecPerKm: 360,
      maxSpeedKmh: 12.5,
      elevationGainM: 42,
      elevationLossM: 38,
      avgStrideCm: 108,
      avgGroundContactMs: 245,
      weatherTempC: 21.5,
      weatherHumidityPct: 65,
      weatherDewPointC: 14.8,
      weatherCityId: 'taipei',
    },
    '2025-12-11',
  );

  const scenarios: Array<{ name: string; input: Dict[]; expected: Dict[] }> = [];
  const add = (name: string, input: Dict[]) => {
    scenarios.push({ name, input, expected: dedupeStoredWorkouts(input) });
  };
  add('empty', []);
  add('single', [bandRun]);
  add('same_sport_overlap_keep_richest', [bandRun, phoneGps]);
  add('same_sport_overlap_reversed_input', [phoneGps, bandRun]);
  add('different_sport_overlap_merged', [
    storedWorkout({ startTime: T0 + 7200, endTime: T0 + 7200 + 1800, sportKey: 'walking', category: 'walking', durationSec: 1800, avgHr: 110 }),
    storedWorkout({ startTime: T0 + 7200 + 100, endTime: T0 + 7200 + 1900, sportKey: 'outdoor_walking', category: 'walking', durationSec: 1800, steps: 3000, calories: 120 }),
  ]);
  add('non_overlapping_desc_order', [
    storedWorkout({ startTime: T0, endTime: T0 + 1800, sportKey: 'outdoor_running', category: 'running', avgHr: 140, distanceM: 4000 }),
    storedWorkout({ startTime: T0 + 7200, endTime: T0 + 7200 + 1800, sportKey: 'outdoor_running', category: 'running', avgHr: 150, distanceM: 5000 }),
  ]);
  add('overlap_below_threshold_kept_separate', [
    storedWorkout({ startTime: T0, endTime: T0 + 1800, sportKey: 'outdoor_running', category: 'running', avgHr: 140 }),
    storedWorkout({ startTime: T0 + 600, endTime: T0 + 2400, sportKey: 'outdoor_running', category: 'running', avgHr: 150 }),
  ]);
  add('zero_end_fallback_duration', [
    storedWorkout({ startTime: T0, endTime: T0, durationSec: 1800, sportKey: 'outdoor_running', category: 'running', avgHr: 140 }),
    storedWorkout({ startTime: T0 + 60, endTime: T0 + 60, durationSec: 1800, sportKey: 'running', category: 'running', distanceM: 5000 }),
  ]);
  fixture.dedupeStoredWorkouts = { scenarios };
}

// 7) encode*Params（与 TS 输出逐元素一致，含 null 占位）
{
  const sleepEncInput = emptySleep({
    startTime: T0,
    endTime: T0 + 420 * 60,
    durationMin: 420,
    deepMin: 95,
    lightMin: 225,
    remMin: 100,
    awakeMin: 10,
    efficiency: 96,
    stages: [
      { startTime: T0, endTime: T0 + 3600, stage: 3 },
      { startTime: T0 + 3600, endTime: T0 + 7200, stage: 2 },
    ],
    avgHrvMs: 62.4,
    minHrvMs: 41.2,
    maxHrvMs: 88,
    hrvAnalysisTimeSec: T0 + 3600,
    avgHr: 52,
    breathRate: 14.3,
    breathQuality: 88,
    inBedStartTs: T0 - 120,
    inBedEndTs: T0 + 420 * 60 + 60,
    tzOffsetMin: 480,
  });
  const workoutEncInput = emptyWorkout({
    avgHr: 152,
    maxHr: 170,
    minHr: 115,
    distanceM: 5000,
    calories: 340,
    steps: 4500,
    avgCadence: 155,
    zonesSec: { warmup: 60, fatBurn: 300, aerobic: 840, anaerobic: 600, extreme: 0 },
    elevationGainM: 42,
    elevationLossM: 38,
    aerobicEffect: 3.4,
    anaerobicEffect: 1.2,
    recoveryTimeHours: 24,
    avgStrideCm: 108,
    avgGroundContactMs: 245,
    tzOffsetMin: 480,
    weatherTempC: 21.5,
    weatherHumidityPct: 65,
    weatherDewPointC: 14.8,
    weatherCityId: 'taipei',
  });
  const hr = { timestamp: T0, bpm: 72 };
  const hrExplicit = { timestamp: T0, bpm: 72, source: 'band', tzOffsetMin: -480 };
  const rhr = { date: '2025-12-10', timestamp: T0, bpm: 54, tzOffsetMin: 480 };
  const spo2 = { timestamp: T0, value: 97 };
  const stress = { timestamp: T0, value: 35 };
  const stressExplicit = { timestamp: T0, value: 35, source: 'device', tzOffsetMin: 480 };
  const steps = { timestamp: T0, steps: 1200 };
  const calories = { timestamp: T0, calories: 320 };
  const sleepMin = emptySleep({ stages: [], tzOffsetMin: null });

  fixture.encodeParams = {
    timeZone: TZ,
    sleep: {
      input: sleepEncInput,
      expected: encodeSleepParams(sleepEncInput, TZ),
      stagesJSON: JSON.stringify(sleepEncInput.stages),
    },
    sleepMinimal: { input: sleepMin, expected: encodeSleepParams(sleepMin, TZ) },
    workout: {
      input: workoutEncInput,
      expected: encodeWorkoutParams(workoutEncInput, TZ),
      zonesJSON: JSON.stringify(workoutEncInput.zonesSec),
    },
    workoutMinimal: (() => {
      const w = emptyWorkout({});
      return { input: w, expected: encodeWorkoutParams(w, TZ) };
    })(),
    heartRate: { input: hr, expected: encodeHeartRateParams(hr, TZ) },
    heartRateExplicit: { input: hrExplicit, expected: encodeHeartRateParams(hrExplicit, TZ) },
    restingHr: { input: rhr, expected: encodeRestingHrParams(rhr) },
    spo2: { input: spo2, expected: encodeSpO2Params(spo2, TZ) },
    stress: { input: stress, expected: encodeStressParams(stress, TZ) },
    stressExplicit: { input: stressExplicit, expected: encodeStressParams(stressExplicit, TZ) },
    steps: { input: steps, expected: encodeStepsParams(steps, TZ) },
    calories: { input: calories, expected: encodeCaloriesParams(calories, TZ) },
  };
}

// 8) mapSleepRow / mapWorkoutRow（含非法 JSON、null、缺失可选列）
{
  const sleepInputs: Dict[] = [
    {
      start_ts: T0, end_ts: T0 + 420 * 60, date: '2025-12-10', duration_min: 420,
      deep_min: 90, light_min: 230, rem_min: 100, awake_min: 10, efficiency: 95,
      stages_json: JSON.stringify([{ startTime: T0, endTime: T0 + 3600, stage: 3 }]),
      avg_hrv: 62.5, min_hrv: 40, max_hrv: 88, hrv_ts: T0 + 3600, avg_hr: 52,
      in_bed_start_ts: T0 - 120, in_bed_end_ts: T0 + 420 * 60 + 60,
      breath_rate: 14.5, breath_quality: 88, tz_offset_min: 480,
    },
    {
      start_ts: 1000, end_ts: 2000, date: '2025-12-10', duration_min: 420,
      deep_min: 90, light_min: 230, rem_min: 100, awake_min: 10, efficiency: 95,
      stages_json: 'null', avg_hrv: null, min_hrv: null, max_hrv: null,
      hrv_ts: null, avg_hr: null,
    },
    {
      start_ts: 1000, end_ts: 2000, date: '2025-12-10', duration_min: 10,
      deep_min: 0, light_min: 0, rem_min: 0, awake_min: 5, efficiency: 40,
      stages_json: '{bad json', avg_hrv: null, min_hrv: null, max_hrv: null,
      hrv_ts: null, avg_hr: null, breath_rate: null, breath_quality: null, tz_offset_min: null,
    },
    {
      start_ts: 1000, end_ts: 2000, date: '2025-12-10', duration_min: 10,
      deep_min: 0, light_min: 0, rem_min: 0, awake_min: 0, efficiency: 0,
      stages_json: '{"not":"array"}', avg_hrv: null, min_hrv: null, max_hrv: null,
      hrv_ts: null, avg_hr: null,
    },
  ];
  const workoutInputs: Dict[] = [
    {
      start_ts: T0 + 7200, end_ts: T0 + 7200 + 1800, date: '2025-12-10',
      sport_key: 'outdoor_running', category: 'running', sport_type: 1, duration_sec: 1800,
      distance_m: 5000, calories: 340, avg_hr: 152, max_hr: 170, min_hr: 115,
      avg_pace: 360, max_speed: 12.5, steps: 4500, avg_cadence: 155,
      zones_json: JSON.stringify({ warmup: 60, fatBurn: 300, aerobic: 840, anaerobic: 600, extreme: 0 }),
      elevation_gain_m: 42, elevation_loss_m: 38, aerobic_effect: 3.4, anaerobic_effect: 1.2,
      recovery_time_hours: 24, avg_stride_cm: 108, avg_ground_contact_ms: 245,
      tz_offset_min: 480, weather_temp_c: 21.5, weather_humidity_pct: 65,
      weather_dew_point_c: 14.8, weather_city_id: 'taipei',
    },
    {
      start_ts: T0, end_ts: T0 + 600, date: '2025-12-10',
      sport_key: 'walking', category: 'walking', sport_type: null, duration_sec: 600,
      distance_m: null, calories: null, avg_hr: null, max_hr: null, min_hr: null,
      avg_pace: null, max_speed: null, steps: null, avg_cadence: null,
      zones_json: JSON.stringify({ aerobic: 120 }),
    },
    {
      start_ts: T0, end_ts: T0 + 600, date: '2025-12-10',
      sport_key: 'walking', category: 'walking', sport_type: null, duration_sec: 600,
      distance_m: null, calories: null, avg_hr: null, max_hr: null, min_hr: null,
      avg_pace: null, max_speed: null, steps: null, avg_cadence: null,
      zones_json: 'not-json',
    },
    {
      start_ts: T0, end_ts: T0 + 600, date: '2025-12-10',
      sport_key: 'walking', category: 'walking', sport_type: null, duration_sec: 600,
      distance_m: null, calories: null, avg_hr: null, max_hr: null, min_hr: null,
      avg_pace: null, max_speed: null, steps: null, avg_cadence: null,
      zones_json: '[]',
    },
  ];
  // 说明：参考 mapSleepRow 不产生 inBedStart/inBedEnd/tzIn15Min；Swift 侧按裁定取
  // inBedStart=startTime、inBedEnd=endTime、tzIn15Min=nil，测试中把这三字段单列断言。
  fixture.mapRows = {
    sleep: sleepInputs.map((input) => ({ input, expected: mapSleepRow(input) })),
    workout: workoutInputs.map((input) => ({ input, expected: mapWorkoutRow(input) })),
  };
}

// 9) mergeSleepRowInMemory / mergeWorkoutRowInMemory
{
  const sleepCases: Dict[] = [
    { name: 'no_existing', existing: null, incoming: emptySleep({
      startTime: T0, endTime: T0 + 420 * 60, durationMin: 420, deepMin: 95, lightMin: 225,
      remMin: 100, awakeMin: 10, efficiency: 96,
      stages: [{ startTime: T0, endTime: T0 + 3600, stage: 3 }],
      avgHrvMs: 60, tzOffsetMin: 480,
    }) },
    {
      name: 'full_night_kept_against_short_hrv_fragment',
      existing: storedSleep({
        startTime: 1765320000, endTime: 1765320000 + 480 * 60, durationMin: 480,
        deepMin: 100, lightMin: 260, remMin: 120, awakeMin: 10, efficiency: 96,
        stages: [{ startTime: 1765320000, endTime: 1765323600, stage: 3 }],
        avgHrvMs: null, avgHr: 52, tzOffsetMin: null,
      }),
      incoming: emptySleep({
        startTime: 1765320000, endTime: 1765320000 + 60 * 60, inBedStart: 1765320000,
        inBedEnd: 1765320000 + 60 * 60, durationMin: 60,
        avgHrvMs: 68, minHrvMs: 55, maxHrvMs: 82, hrvAnalysisTimeSec: 1765320000 + 1800,
        tzOffsetMin: 480,
      }),
    },
    {
      name: 'incoming_full_night_replaces_truncated',
      existing: storedSleep({ startTime: T0, endTime: T0 + 60 * 60, durationMin: 60, tzOffsetMin: 480, date: '2025-12-10' }),
      incoming: emptySleep({
        startTime: T0, endTime: T0 + 420 * 60, inBedStart: T0, inBedEnd: T0 + 420 * 60,
        durationMin: 420, deepMin: 95, lightMin: 225, remMin: 100, awakeMin: 10, efficiency: 96,
        stages: [{ startTime: T0, endTime: T0 + 3600, stage: 3 }], avgHr: 54, tzOffsetMin: 480,
      }),
    },
    {
      name: 'staged_not_downgraded_by_unstaged',
      existing: storedSleep({
        startTime: T0, endTime: T0 + 420 * 60, durationMin: 420, deepMin: 95, lightMin: 225,
        remMin: 100, awakeMin: 10, efficiency: 96, avgHrvMs: 60,
        stages: [{ startTime: T0, endTime: T0 + 3600, stage: 3 }],
      }),
      incoming: emptySleep({
        startTime: T0, endTime: T0 + 420 * 60, inBedStart: T0, inBedEnd: T0 + 420 * 60,
        durationMin: 420, avgHrvMs: 64, tzOffsetMin: 480,
      }),
    },
    {
      name: 'date_kept_when_existing_has_tz',
      existing: storedSleep({ startTime: T0, endTime: T0 + 420 * 60, durationMin: 420, tzOffsetMin: 480, date: '2025-12-09' }),
      incoming: emptySleep({ startTime: T0, endTime: T0 + 420 * 60, inBedStart: T0, inBedEnd: T0 + 420 * 60, durationMin: 420, tzOffsetMin: null }),
    },
    {
      name: 'truncation_below_85_percent_keeps_existing_core',
      existing: storedSleep({
        startTime: T0, endTime: T0 + 480 * 60, durationMin: 480, deepMin: 100, lightMin: 260,
        remMin: 120, awakeMin: 10, efficiency: 96, tzOffsetMin: 480, date: '2025-12-10',
      }),
      incoming: emptySleep({
        startTime: T0, endTime: T0 + 300 * 60, inBedStart: T0, inBedEnd: T0 + 300 * 60,
        durationMin: 300, deepMin: 50, lightMin: 150, remMin: 80, awakeMin: 5, efficiency: 90,
        stages: [{ startTime: T0, endTime: T0 + 1800, stage: 2 }], tzOffsetMin: 480,
      }),
    },
  ];
  const workoutCases: Dict[] = [
    {
      name: 'no_existing',
      existing: null,
      incoming: emptyWorkout({
        avgHr: 152, maxHr: 170, minHr: 115, distanceM: 5000, calories: 340, steps: 4500,
        avgCadence: 155,
        zonesSec: { warmup: 60, fatBurn: 300, aerobic: 840, anaerobic: 600, extreme: 0 },
        elevationGainM: 42, elevationLossM: 38, aerobicEffect: 3.4, anaerobicEffect: 1.2,
        recoveryTimeHours: 24, avgStrideCm: 108, avgGroundContactMs: 245, tzOffsetMin: 480,
        weatherTempC: 21.5, weatherHumidityPct: 65, weatherDewPointC: 14.8, weatherCityId: 'taipei',
      }),
    },
    {
      name: 'sparse_incoming_keeps_existing_telemetry',
      existing: storedWorkout({
        startTime: T0 + 7200, endTime: T0 + 7200 + 1800, distanceM: 5000, avgHr: 152,
        zonesSec: { warmup: 60, fatBurn: 300, aerobic: 1000, anaerobic: 440, extreme: 0 },
        elevationGainM: 42, aerobicEffect: 3.4, tzOffsetMin: 480, weatherTempC: 21.5,
        weatherHumidityPct: 65, weatherDewPointC: 14.8, weatherCityId: 'taipei',
      }, '2025-12-10'),
      incoming: emptyWorkout({
        startTime: T0 + 7200, endTime: T0 + 7200 + 1800, distanceM: null, avgHr: null,
        tzOffsetMin: null,
      }),
    },
    {
      name: 'incoming_duration_zero_keeps_existing_end',
      existing: storedWorkout({
        startTime: T0, endTime: T0 + 1800, durationSec: 1800, sportKey: 'outdoor_running',
        category: 'running', tzOffsetMin: 480, date: '2025-12-10',
      }),
      incoming: emptyWorkout({
        startTime: T0, endTime: T0, durationSec: 0, sportKey: 'outdoor_running',
        category: 'running', tzOffsetMin: 480, distanceM: 3000,
      }),
    },
    {
      name: 'date_kept_when_existing_has_tz',
      existing: storedWorkout({
        startTime: T0, endTime: T0 + 1800, sportKey: 'outdoor_running', category: 'running',
        tzOffsetMin: 480,
      }, '2025-12-09'),
      incoming: emptyWorkout({
        startTime: T0, endTime: T0 + 1800, sportKey: 'outdoor_running', category: 'running',
        tzOffsetMin: null, calories: 300,
      }),
    },
  ];
  fixture.mergeInMemory = {
    timeZone: TZ,
    sleep: sleepCases.map((c) => ({
      ...c,
      expected: mergeSleepRowInMemory(c.existing ?? undefined, c.incoming, TZ),
    })),
    workout: workoutCases.map((c) => ({
      ...c,
      expected: mergeWorkoutRowInMemory(c.existing ?? undefined, c.incoming, TZ),
    })),
  };
}

// 10) 列顺序 / Upsert 规格（供 Swift 测试核对 SleepRowSQL/WorkoutRowSQL/MetricUpsertSpecs）
{
  const standalone = buildMetricUpsertSpecs(false);
  const extractCols = (sql: string) => {
    const m = sql.match(/INSERT INTO [a-z_]+ \(([^)]*)\)/);
    if (!m) throw new Error(`no column list in: ${sql}`);
    return m[1].split(', ');
  };
  fixture.sqlSpecs = {
    sleepColumns: extractCols(standalone.sleep.singleRowSql),
    workoutColumns: extractCols(standalone.workouts.singleRowSql),
    emptyWorkoutZonesJSON: JSON.stringify({ warmup: 0, fatBurn: 0, aerobic: 0, anaerobic: 0, extreme: 0 }),
    sleepSingleRowSql: standalone.sleep.singleRowSql,
    workoutSingleRowSql: standalone.workouts.singleRowSql,
    colsPerRow: {
      heartRate: standalone.heartRate.colsPerRow,
      restingHr: standalone.restingHr.colsPerRow,
      sleep: standalone.sleep.colsPerRow,
      spo2: standalone.spo2.colsPerRow,
      stress: standalone.stress.colsPerRow,
      steps: standalone.steps.colsPerRow,
      calories: standalone.calories.colsPerRow,
      workouts: standalone.workouts.colsPerRow,
    },
  };
}

// 自检：空 zones 常量与 TS 一致
if (fixture.sqlSpecs.emptyWorkoutZonesJSON !== '{"warmup":0,"fatBurn":0,"aerobic":0,"anaerobic":0,"extreme":0}') {
  throw new Error('emptyWorkoutZonesJSON 与 Swift SqlCodec.emptyWorkoutZonesJSON 不一致');
}

void clusterAndMergeWorkouts;

const outPath = resolve(__dirname, 'fixtures/dedupe.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath}`);
