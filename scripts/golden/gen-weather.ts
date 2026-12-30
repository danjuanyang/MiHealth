// 生成天气热应激 / 粗粒度位置 / Open-Meteo 黄金向量：从参考实现 miband-pulse 的 core 包导出
// `estimateDewPointC`、`evaluateHeatStress`、`isOutdoorWorkoutForWeather`、`buildWeatherLocationKey`、
// `isWorkoutTimezoneCompatible`、`fetchOutdoorWorkoutWeather` 的计算结果。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-weather.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;

const core: any = await import(refIndexUrl);

const {
  estimateDewPointC,
  evaluateHeatStress,
  isOutdoorWorkoutForWeather,
  roundCoarseCoord,
  isValidCoarseLocation,
  buildWeatherLocationKey,
  isWorkoutTimezoneCompatible,
  fetchOutdoorWorkoutWeather,
} = core;

const required: Record<string, unknown> = {
  estimateDewPointC,
  evaluateHeatStress,
  isOutdoorWorkoutForWeather,
  roundCoarseCoord,
  isValidCoarseLocation,
  buildWeatherLocationKey,
  isWorkoutTimezoneCompatible,
  fetchOutdoorWorkoutWeather,
};
for (const [name, fn] of Object.entries(required)) {
  if (typeof fn !== 'function') {
    throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载 ${name}（MIHEALTH_REF=${ref}）`);
  }
}

type Dict = Record<string, any>;

const fixture: Dict = {};

// ---------- 1) estimateDewPointC ----------
{
  const inputs: Array<[number, number]> = [
    [-40, 50],
    [-10, 80],
    [0, 60],
    [18, 55],
    [18, 100],
    [20, 100],
    [25, 20],
    [25, 50],
    [30, 25],
    [30, 80],
    [30, 100],
    [30, 0], // 湿度下限夹取到 5
    [30, 150], // 湿度上限夹取到 100
    [35, 28],
    [40, 30],
    [60, 90],
  ];
  fixture.dewPoint = {
    cases: inputs.map(([tempC, humidityPct]) => ({
      tempC,
      humidityPct,
      expected: estimateDewPointC(tempC, humidityPct),
    })),
  };
}

// ---------- 2) evaluateHeatStress ----------
{
  // 参数顺序：tempC, dewPointC, humidityPct（JSON 中 null 表示 undefined/null）
  const inputs: Array<[number | null, number | null, number | null]> = [
    // 凉爽区间（< 18°C 或 sumF < 115）
    [-40, -40, null],
    [-40, null, 50],
    [-5, -10, null],
    [10, 5, null],
    [14, 9, null],
    [17.9, 16, null],
    // 恰好 18°C 但 sumF < 115 → cool（sumF = 114.4）
    [18, 7, null],
    [18, 10, null],
    // 18°C 且 sumF >= 115 → mild（sumF = 115.3）
    [18, 10.5, null],
    [20, 10, null],
    // mild 且 adjusted=false（speedFactor <= 1.005）
    [20, 11, null],
    // mild 且 adjusted=true
    [20, 11.5, null],
    [20, 11.6, null],
    [22, 13, null],
    // warm
    [25, 20, null],
    [24, 18, null],
    [22, 17, null],
    [24, 21, null], // sumF = 145 → hot
    [24, 20.9, null], // sumF ≈ 144.82 → warm
    // hot
    [30, 25, null],
    [27, 21, null],
    [28, 22, null],
    [29, 23, null], // sumF = 157.6 → hot
    [30, 24, null], // sumF = 161.2 → extreme
    // extreme 与 +8% 封顶
    [35, 28, null],
    [35, 28, 60], // 露点优先于湿度
    [42, 30, null],
    [50, 40, null],
    // 露点缺失：用湿度 % 回退
    [25, null, 20],
    [30, null, 25],
    [35, null, 28],
    [30, null, 80],
    [30, null, 100],
    // 露点与湿度均缺失：按 55% 估算
    [30, null, null],
    [25, null, null],
    [18, null, null],
    [30],
    // 超范围 → null
    [-40.1, 10, null],
    [-41, -40, null],
    [60.1, 30, null],
    [61, 40, null],
    [null, 20, null],
    [null, null, 50],
    [null, null, null],
  ];
  fixture.heatStress = {
    cases: inputs.map((row) => {
      const [tempC, dewPointC, humidityPct] = row;
      const dewArg = dewPointC === undefined ? undefined : dewPointC;
      const humArg = humidityPct === undefined ? undefined : humidityPct;
      return {
        // 缺省参数用 null 表示 undefined（Swift 中统一为 nil，语义等价）
        tempC: tempC ?? null,
        dewPointC: dewArg ?? null,
        humidityPct: humArg ?? null,
        expected: evaluateHeatStress(tempC, dewArg, humArg),
      };
    }),
  };
}

// ---------- 3) isOutdoorWorkoutForWeather ----------
{
  const pairs: Array<[string, string]> = [
    ['outdoor_running', 'running'],
    ['running', 'running'],
    ['outdoor_walking', 'walking'],
    ['walking', 'walking'],
    ['hiking', 'hiking'],
    ['outdoor_cycling', 'cycling'],
    ['cycling', 'cycling'],
    ['mountain_hiking', 'hiking'],
    ['trail_running', 'running'],
    ['climbing', 'climbing'],
    ['skiing', 'skiing'],
    ['rowing', 'rowing'],
    ['kayaking', 'kayaking'],
    ['indoor_running', 'running'],
    ['treadmill_running', 'running'],
    ['elliptical', 'fitness'],
    ['pool_swim', 'swimming'],
    ['swimming', 'swimming'],
    ['strength_training', 'strength'],
    ['yoga', 'yoga'],
    ['pilates', 'fitness'],
    ['badminton', 'badminton'],
    ['gym', 'fitness'],
    ['free_training', 'fitness'],
    ['jump_rope', 'rope'],
    ['boxing', 'boxing'],
    ['', 'running'],
    ['', ''],
    ['UNKNOWN_SPORT', 'other'],
    ['Outdoor_Running', 'Running'], // 大小写不敏感
    ['INDOOR_CYCLING', 'cycling'], // 室内关键字优先
    ['walk_indoor', 'walking'], // 同时含 indoor 与 walk → 室内优先
  ];
  fixture.outdoor = {
    cases: pairs.map(([sportKey, category]) => ({
      sportKey,
      category,
      expected: isOutdoorWorkoutForWeather({ sportKey, category }),
    })),
  };
}

// ---------- 4) location ----------
{
  const keys: Array<[number, number]> = [
    [25.033964, 121.564468],
    [25, 121.6],
    [-33.8688, 151.2093],
    [40.7128, -74.006],
    [51.5074, -0.1278],
    [0, 0],
    [-0.04, 0.04],
    [-0.05, 0.05],
    [-0.06, 0.06],
    [48.85, 2.35],
    [-22.9, -43.2],
    [89.96, 179.96],
    [-89.96, -179.96],
    [10.05, -10.05],
  ];
  const valid: Array<[number | null, number | null]> = [
    [25.0, 121.6],
    [-90, -180],
    [90, 180],
    [-90.0001, 0],
    [90.0001, 0],
    [0, -180.0001],
    [0, 180.0001],
    [null, 121.6],
    [25.0, null],
    [null, null],
  ];
  const round: number[] = [25.033964, 121.564468, -0.04, -0.05, -0.06, 10.05, -10.05, 0, 89.96, -89.96];
  const tz: Array<[number | null, number | null]> = [
    [480, 480],
    [540, 480],
    [-480, 480],
    [null, 480],
    [480, null],
    [null, null],
    [495, 480], // 差值 15 → 兼容
    [496, 480], // 差值 16 → 不兼容
    [465, 480], // 差值 15 → 兼容
    [464, 480], // 差值 16 → 不兼容
    [0, 0],
    [-300, -315],
    [-300, -316],
  ];
  fixture.location = {
    keys: keys.map(([lat, lon]) => ({ lat, lon, expected: buildWeatherLocationKey(lat, lon) })),
    valid: valid.map(([lat, lon]) => ({
      lat,
      lon,
      expected: isValidCoarseLocation(lat, lon),
    })),
    round: round.map((deg) => ({ deg, expected: roundCoarseCoord(deg) })),
    timezone: tz.map(([workoutTz, locationTz]) => ({
      workoutTz,
      locationTz,
      expected: isWorkoutTimezoneCompatible(workoutTz, locationTz),
    })),
  };
}

// ---------- 5) fetchOutdoorWorkoutWeather（mock httpGetJson） ----------
{
  const T_BASE = Math.floor(Date.parse('2026-12-20T12:00:00Z') / 1000);
  const NOW = T_BASE;
  const DAY = 86400;

  const emptyWorkout = (overrides: Dict): Dict => ({
    startTime: T_BASE,
    endTime: T_BASE + 1800,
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

  const runAt = (isoUtc: string, overrides: Dict = {}): Dict => {
    const start = Math.floor(Date.parse(isoUtc) / 1000);
    return emptyWorkout({ startTime: start, endTime: start + 1800, ...overrides });
  };

  type Scenario = {
    name: string;
    location: Dict | null;
    workouts: Dict[];
    nowSec: number;
    timeoutMs?: number;
    archive?: { error: true } | { error: false; payload: unknown };
    forecast?: { error: true } | { error: false; payload: unknown };
    expected: Dict[];
    expectedCalls: Array<{ kind: 'archive' | 'forecast'; url: string; timeoutMs: number }>;
  };

  const scenarios: Scenario[] = [];

  const addScenario = async (s: Scenario) => {
    const calls: Array<{ kind: 'archive' | 'forecast'; url: string; timeoutMs: number }> = [];
    const mockGet = async (url: string, timeoutMs: number) => {
      const kind = url.includes('archive-api.open-meteo.com') ? 'archive' : 'forecast';
      calls.push({ kind, url, timeoutMs });
      const spec = kind === 'archive' ? s.archive : s.forecast;
      if (!spec) throw new Error(`no mock payload for ${kind}`);
      if (spec.error) throw new Error(`mock ${kind} failure`);
      return spec.payload;
    };
    const updates = await fetchOutdoorWorkoutWeather({
      location: s.location,
      workouts: s.workouts as any,
      nowSec: s.nowSec,
      timeoutMs: s.timeoutMs,
      httpGetJson: mockGet,
    });
    s.expected = updates;
    s.expectedCalls = calls;
    scenarios.push(s);
  };

  // 共享的 payload 时间戳：2026-12-01T10:00Z（archive）与 2026-12-18T10:00Z / 2026-12-19T10:00Z（forecast）
  const TS_1201_10 = Math.floor(Date.parse('2026-12-01T10:00:00Z') / 1000);
  const TS_1218_10 = Math.floor(Date.parse('2026-12-18T10:00:00Z') / 1000);
  const TS_1219_10 = Math.floor(Date.parse('2026-12-19T10:00:00Z') / 1000);

  const archivePayload = {
    hourly: {
      time: [TS_1201_10],
      temperature_2m: [25.4],
      relative_humidity_2m: [78],
      dew_point_2m: [21.3],
    },
  };
  const forecastPayload = {
    hourly: {
      time: [TS_1218_10, TS_1219_10],
      temperature_2m: [21.26, 16.2],
      relative_humidity_2m: [70.4, 64],
      dew_point_2m: [15.55, 9.4],
    },
  };

  // (a) location 为 null → 不请求，返回 []
  await addScenario({
    name: 'location_null',
    location: null,
    workouts: [runAt('2026-12-01T10:00:00Z')],
    nowSec: NOW,
    expected: [],
    expectedCalls: [],
  });

  // (b) 非法坐标 → 不请求
  await addScenario({
    name: 'location_invalid',
    location: { lat: 95, lon: 121.6 },
    workouts: [runAt('2026-12-01T10:00:00Z')],
    nowSec: NOW,
    expected: [],
    expectedCalls: [],
  });

  // (c) 参考测试同款：archive + recent 混合，跳过室内/异地时区/已缓存
  await addScenario({
    name: 'mixed_archive_recent_filters',
    location: { lat: 25.033964, lon: 121.564468, tzOffsetMin: 480 },
    workouts: [
      runAt('2026-12-01T10:00:00Z'), // archive candidate
      runAt('2026-12-19T10:00:00Z'), // forecast candidate
      runAt('2026-12-18T10:00:00Z', { sportKey: 'indoor_running' }), // 室内 → 跳过
      runAt('2026-12-17T10:00:00Z', { tzOffsetMin: 540 }), // 东京时区 → 跳过
      runAt('2026-12-16T10:00:00Z', { weatherCityId: '25.0,121.6', weatherTempC: 18 }), // 已缓存 → 跳过
    ],
    nowSec: NOW,
    archive: { error: false, payload: archivePayload },
    forecast: { error: false, payload: forecastPayload },
  });

  // (d) 仅 archive 候选 → 只请求 archive
  await addScenario({
    name: 'archive_only',
    location: { lat: 25.033964, lon: 121.564468, tzOffsetMin: 480 },
    workouts: [runAt('2026-12-01T10:00:00Z'), runAt('2026-11-20T08:00:00Z')],
    nowSec: NOW,
    archive: { error: false, payload: archivePayload },
  });

  // (e) 仅 forecast 候选 → 只请求 forecast（含自定义 timeoutMs）
  await addScenario({
    name: 'forecast_only_custom_timeout',
    location: { lat: 25.0, lon: 121.6, tzOffsetMin: 480 },
    workouts: [runAt('2026-12-19T10:00:00Z')],
    nowSec: NOW,
    timeoutMs: 3500,
    forecast: { error: false, payload: forecastPayload },
  });

  // (f) archive 失败、forecast 成功 → 仅 recent 更新
  await addScenario({
    name: 'archive_fails_forecast_ok',
    location: { lat: 25.033964, lon: 121.564468, tzOffsetMin: 480 },
    workouts: [runAt('2026-12-01T10:00:00Z'), runAt('2026-12-19T10:00:00Z')],
    nowSec: NOW,
    archive: { error: true },
    forecast: { error: false, payload: forecastPayload },
  });

  // (g) 两个请求都失败 → []
  await addScenario({
    name: 'both_fail',
    location: { lat: 25.033964, lon: 121.564468, tzOffsetMin: 480 },
    workouts: [runAt('2026-12-01T10:00:00Z'), runAt('2026-12-19T10:00:00Z')],
    nowSec: NOW,
    archive: { error: true },
    forecast: { error: true },
  });

  // (h) 空 payload / 无 hourly → []
  await addScenario({
    name: 'empty_payload',
    location: { lat: 25.0, lon: 121.6, tzOffsetMin: 480 },
    workouts: [runAt('2026-12-01T10:00:00Z')],
    nowSec: NOW,
    archive: { error: false, payload: {} },
  });

  // (i) 时间边界：未来 / 超过 120 天 / startTime <= 0 / 缓存 cityId 匹配但 temp 为 null
  const TS_OLD_LIMIT = NOW - 120 * DAY; // 恰好 120 天前 → 保留
  const TS_TOO_OLD = NOW - 120 * DAY - 1; // 120 天 + 1s → 排除
  await addScenario({
    name: 'time_window_and_cache_filters',
    location: { lat: 25.0, lon: 121.6, tzOffsetMin: 480 },
    workouts: [
      emptyWorkout({ startTime: TS_OLD_LIMIT, endTime: TS_OLD_LIMIT + 1800 }), // 保留（archive）
      emptyWorkout({ startTime: TS_TOO_OLD, endTime: TS_TOO_OLD + 1800 }), // 太旧 → 排除
      emptyWorkout({ startTime: NOW + 60, endTime: NOW + 1860 }), // 未来 → 排除
      emptyWorkout({ startTime: 0, endTime: 1800 }), // startTime <= 0 → 排除
      // cityId 匹配但 weatherTempC 为 null → 仍需补全（recent）
      runAt('2026-12-19T10:00:00Z', { weatherCityId: '25.0,121.6', weatherTempC: null }),
    ],
    nowSec: NOW,
    archive: {
      error: false,
      payload: {
        hourly: {
          time: [TS_OLD_LIMIT],
          temperature_2m: [10.0],
          relative_humidity_2m: [50],
          dew_point_2m: [1.0],
        },
      },
    },
    forecast: { error: false, payload: forecastPayload },
  });

  // (j) 样本匹配：乱序/重复 ts/无效条目/null 时间、舍入与夹取、平局保留较晚样本、null 湿度/露点
  {
    const S = TS_1219_10;
    await addScenario({
      name: 'sample_matching_and_parsing',
      location: { lat: 25.0, lon: 121.6, tzOffsetMin: null },
      workouts: [
        // 中点 10:15 → 最近样本 10:00（31.04→31.0, 85.4→85, 25.0）
        runAt('2026-12-19T10:00:00Z'),
        // 中点 11:00 恰好命中样本 11:00（29.0, 120.6→夹取 100, -0.06→-0.1）
        emptyWorkout({ startTime: S + 3600, endTime: S + 3600 }),
        // 中点 = S+4500，与 S+3600 / S+5400 等距 → 平局保留较晚样本（27.2, null, null）
        emptyWorkout({ startTime: S + 4500 - 600, endTime: S + 4500 + 600 }),
        // 中点 12:15 → 命中样本 12:00（22.26→22.3, 70, 18.05→18.1）
        emptyWorkout({ startTime: S + 7200, endTime: S + 7200 + 1800 }),
      ],
      nowSec: NOW,
      forecast: {
        error: false,
        payload: {
          hourly: {
            // 乱序 + 无效条目（null 温度、字符串温度、null 时间→Number(null)=0 为合法 ts）
            time: [
              S + 7200,
              S,
              S + 10800,
              S + 5400,
              S + 3600,
              null,
              S + 18000,
            ],
            temperature_2m: [22.26, 31.04, null, 27.2, 29.0, 20.0, 'not-a-number'],
            relative_humidity_2m: [70, 85.4, 50, null, 120.6, 60, 60],
            dew_point_2m: [18.05, 25.0, 10.0, null, -0.06, 5.0, 5.0],
          },
        },
      },
    });
  }

  // (k) 中点取整与 5400s 边界 + 无 endTime（endTime == startTime 回退 startTime）
  {
    const S = Math.floor(Date.parse('2026-12-19T10:00:00Z') / 1000);
    await addScenario({
      name: 'midpoint_rounding_and_gap_boundary',
      location: { lat: 25.0, lon: 121.6, tzOffsetMin: null },
      workouts: [
        // 中点 = S + 5400（与样本差 5400 → 匹配）
        emptyWorkout({ startTime: S + 5400 - 600, endTime: S + 5400 + 600 }),
        // 中点 = S + 5401 → 不匹配
        emptyWorkout({ startTime: S + 5401 - 600, endTime: S + 5401 + 600 }),
        // 无时长（endTime == startTime）→ 用 startTime 匹配（S + 100）
        emptyWorkout({ startTime: S + 100, endTime: S + 100 }),
        // 奇数时长，中点 .5 → JS Math.round 向 +∞：start S-1002, end S+1 → 中点 S-500.5 → S-500（匹配）
        emptyWorkout({ startTime: S - 1002, endTime: S + 1 }),
        // endTime < startTime → 用 startTime（S - 5400 → 匹配）
        emptyWorkout({ startTime: S - 5400, endTime: S - 7200 }),
      ],
      nowSec: NOW,
      forecast: {
        error: false,
        payload: {
          hourly: {
            time: [S],
            temperature_2m: [28.0],
            relative_humidity_2m: [80],
            dew_point_2m: [25.0],
          },
        },
      },
    });
  }

  // (l) 露点/湿度数组缺失 → 对应字段为 null
  await addScenario({
    name: 'missing_humidity_and_dew_arrays',
    location: { lat: 25.0, lon: 121.6, tzOffsetMin: 480 },
    workouts: [runAt('2026-12-19T10:00:00Z')],
    nowSec: NOW,
    forecast: {
      error: false,
      payload: {
        hourly: {
          time: [TS_1219_10],
          temperature_2m: [16.2],
        },
      },
    },
  });

  // (m) 时区兼容性：workout 无 tzOffset → 允许；±15 边界；16 分钟 → 排除
  await addScenario({
    name: 'timezone_compatibility',
    location: { lat: 25.0, lon: 121.6, tzOffsetMin: 480 },
    workouts: [
      runAt('2026-12-19T09:00:00Z', { tzOffsetMin: null }), // allowed
      runAt('2026-12-19T09:00:00Z', { tzOffsetMin: 495 }), // |495-480|=15 allowed
      runAt('2026-12-19T09:00:00Z', { tzOffsetMin: 496 }), // 16 → skip
    ],
    nowSec: NOW,
    forecast: { error: false, payload: forecastPayload },
  });

  // (n) 负坐标（南纬/西经）：URL 使用负数字面量，缓存键为负数格式
  {
    const T_SYD = Math.floor(Date.parse('2026-12-19T00:00:00Z') / 1000);
    await addScenario({
      name: 'negative_coordinates',
      location: { lat: -33.8688, lon: -70.6693, tzOffsetMin: -240 },
      workouts: [emptyWorkout({ startTime: T_SYD, endTime: T_SYD + 1800, tzOffsetMin: -240 })],
      nowSec: NOW,
      forecast: {
        error: false,
        payload: {
          hourly: {
            time: [T_SYD],
            temperature_2m: [23.0],
            relative_humidity_2m: [65],
            dew_point_2m: [16.0],
          },
        },
      },
    });
  }

  fixture.fetch = { scenarios };
  console.log(`fetch scenarios: ${scenarios.length}`);
}

const outPath = resolve(__dirname, 'fixtures/weather.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath}`);
