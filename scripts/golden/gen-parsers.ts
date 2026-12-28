// 生成 8 路小米数据解析器（MiParsers）黄金向量：直接动态 import 参考实现 miband-pulse 的
// `packages/core/src/index.ts`（re-export `miclient/parsers.ts`），用确定性合成输入调用参考解析函数，
// 把输出写入 `fixtures/parsers.json`。
// 运行：cd scripts/golden && npx tsx gen-parsers.ts
// （MIHEALTH_REF 默认 ../../../miband-pulse；显式设置时相对当前目录解析。）
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;

const core: any = await import(refIndexUrl);

const {
  normalizeTzOffsetMin,
  parseHeartRateSamples,
  parseRestingHeartRateSamples,
  parseSleepSessions,
  parseSpO2Samples,
  parseStressSamples,
  parseStepsRecords,
  parseCaloriesRecords,
  parseSportRecords,
} = core;

const fns: Record<string, unknown> = {
  normalizeTzOffsetMin,
  parseHeartRateSamples,
  parseRestingHeartRateSamples,
  parseSleepSessions,
  parseSpO2Samples,
  parseStressSamples,
  parseStepsRecords,
  parseCaloriesRecords,
  parseSportRecords,
};
for (const [name, fn] of Object.entries(fns)) {
  if (typeof fn !== 'function') {
    throw new Error(`mihealth-golden: 无法从 ${ref} 加载 ${name}`);
  }
}

// ---------- 固定合成数据（不含任何真实用户数据） ----------
const T0 = 1765300000; // 2025-12-09T19:46:40Z
const TZ = 'Asia/Taipei';
const H = 3600;

type Dict = Record<string, any>;
interface Entry {
  key?: string;
  time: number;
  value: string;
  sid?: string;
  zoneOffset?: number;
}
interface SportEntry {
  key: string;
  category?: string;
  time: number;
  value: string;
  sid?: string;
  zoneOffset?: number;
}

/** 构造 RawFitnessEntry（可选字段仅在提供时写入，避免 undefined 键）。 */
const entry = (
  time: number,
  payload: unknown,
  opts: { key?: string; sid?: string; zoneOffset?: number; raw?: string } = {},
): Entry => {
  const e: Entry = {
    time,
    value: opts.raw !== undefined ? opts.raw : JSON.stringify(payload),
  };
  if (opts.key !== undefined) e.key = opts.key;
  if (opts.sid !== undefined) e.sid = opts.sid;
  if (opts.zoneOffset !== undefined) e.zoneOffset = opts.zoneOffset;
  return e;
};

const sportEntry = (
  time: number,
  payload: unknown,
  opts: { key: string; category?: string; sid?: string; zoneOffset?: number; raw?: string },
): SportEntry => {
  const e: SportEntry = {
    key: opts.key,
    time,
    value: opts.raw !== undefined ? opts.raw : JSON.stringify(payload),
  };
  if (opts.category !== undefined) e.category = opts.category;
  if (opts.sid !== undefined) e.sid = opts.sid;
  if (opts.zoneOffset !== undefined) e.zoneOffset = opts.zoneOffset;
  return e;
};

interface Case {
  fn: string;
  name: string;
  entries: Array<Entry | SportEntry>;
  timeZone: string | null;
  expected: unknown;
}

const cases: Case[] = [];
const add = (
  fn: string,
  name: string,
  entries: Array<Entry | SportEntry>,
  timeZone: string | null,
  expected: unknown,
) => {
  cases.push({ fn, name, entries, timeZone, expected });
};

// ---------- 0) normalizeTzOffsetMin ----------
const normalizeCases: Array<{
  zoneOffset: number | null;
  tzIn15Min: number | null;
  tzOffsetMin: number | null;
  expected: number | null;
}> = [];
const addNorm = (zoneOffset: number | null, tzIn15Min: number | null, tzOffsetMin: number | null) => {
  // 参考仅接受 zoneOffsetSec（秒）与 tzIn15Min（15 分钟刻度）；tzOffsetMin 为简报扩展的第三参数，
  // 按 Swift normalizeTzOffsetMin 的三源合并语义模拟（参考层级 base = fromSec ?? from15Min，再与分钟候选合并）。
  const base: number | null = normalizeTzOffsetMin({ zoneOffsetSec: zoneOffset, tzIn15Min });
  const fromMin = tzOffsetMin != null && tzOffsetMin >= -720 && tzOffsetMin <= 840 ? tzOffsetMin : null;
  let expected: number | null;
  if (base != null && fromMin != null) {
    if (base === 0 && fromMin !== 0) expected = fromMin;
    else if (fromMin === 0 && base !== 0) expected = base;
    else expected = base;
  } else {
    expected = base ?? fromMin;
  }
  normalizeCases.push({ zoneOffset, tzIn15Min, tzOffsetMin, expected });
};
addNorm(28800, null, null);
addNorm(-28800, null, null);
addNorm(19800, null, null);
addNorm(20700, null, null);
addNorm(0, 32, null);
addNorm(28800, 0, null);
addNorm(0, 0, null);
addNorm(28800, 32, null);
addNorm(999999, 200, null);
addNorm(null, 32, null);
addNorm(null, -32, null);
addNorm(null, 36, null);
addNorm(null, -48, null);
addNorm(null, 56, null);
addNorm(null, 57, null);
addNorm(900, null, null); // 15 min
addNorm(450, null, null); // 非法：不是 900 秒的整数倍
addNorm(-43200, null, null);
addNorm(50400, null, null);
addNorm(50400 + 900, null, null); // 越界
addNorm(null, null, null);
addNorm(null, null, 480);
addNorm(null, null, 900); // 越界分钟
addNorm(null, 0, 480); // tzIn15Min=0，第三参数兜底
addNorm(0, 0, 480); // 参考返回 0；Swift 同理优先 base=0
addNorm(28800, 0, null);
addNorm(28800, -32, null);
addNorm(28800, null, 0);
addNorm(28800, null, -480);
addNorm(null, 32, 0);
addNorm(0, 32, 0);

// ---------- 1) parseHeartRateSamples ----------
{
  // 1a. 正常：bpm / hr 别名、字符串数值、重复时间戳覆盖、entry.time 兜底
  let entries: Entry[] = [
    entry(T0, { time: T0, bpm: 71.6 }, { key: 'heart_rate', sid: 'miwear.watch.q66gln' }),
    entry(T0 + 60, { time: T0 + 60, hr: 145 }, { key: 'heart_rate' }),
    entry(T0 + 60, { time: T0 + 60, bpm: '148' }, { key: 'heart_rate' }),
    entry(T0 + 120, { bpm: 88 }, { sid: 'miwear.watch.q66gln' }), // 缺 time → entry.time
    entry(T0 + 180, { time: String(T0 + 180), bpm: ' 72.4 ' }, { key: 'single_heart_rate' }),
  ];
  add('parseHeartRateSamples', 'normal_aliases_and_dedupe_ts', entries, TZ, parseHeartRateSamples(entries));

  // 1b. 越界/缺失字段/非法 JSON
  entries = [
    entry(T0, { time: T0, bpm: 25 }, { key: 'heart_rate' }),
    entry(T0 + 60, { time: T0 + 60, bpm: 240 }, { key: 'heart_rate' }),
    entry(T0 + 120, { time: T0 + 120, bpm: 24 }, { key: 'heart_rate' }),
    entry(T0 + 180, { time: T0 + 180, bpm: 241 }, { key: 'heart_rate' }),
    entry(T0 + 240, { time: T0 + 240, bpm: 0 }, { key: 'heart_rate' }),
    entry(T0 + 300, { time: T0 + 300 }, { key: 'heart_rate' }),
    entry(T0 + 360, null, { raw: '{bad json' }),
    entry(0, { bpm: 70 }, { key: 'heart_rate' }),
    entry(-5, { bpm: 70 }, { key: 'heart_rate' }),
    entry(T0 + 420, { time: -1, bpm: 70 }, { key: 'heart_rate' }),
    entry(T0 + 480, { time: T0 + 480, bpm: null }, { key: 'heart_rate' }),
    entry(T0 + 540, [1, 2, 3], { raw: '[1,2,3]' }), // JSON 数组非对象
  ];
  add('parseHeartRateSamples', 'ranges_and_malformed', entries, TZ, parseHeartRateSamples(entries));

  // 1c. 时区归一化：封装 zoneOffset（秒）、payload zone_offset、timezone 刻度、固件默认 0
  entries = [
    entry(T0, { time: T0, bpm: 70 }, { key: 'heart_rate', zoneOffset: 28800 }),
    entry(T0 + 60, { time: T0 + 60, bpm: 72 }, { key: 'heart_rate', zoneOffset: -28800 }),
    entry(T0 + 120, { time: T0 + 120, bpm: 74, timezone: 36 }, { key: 'heart_rate' }),
    entry(T0 + 180, { time: T0 + 180, bpm: 76, tz: -32 }, { key: 'heart_rate' }),
    entry(T0 + 240, { time: T0 + 240, bpm: 78, zone_offset: 19800 }, { key: 'heart_rate' }),
    entry(T0 + 300, { time: T0 + 300, bpm: 80 }, { key: 'heart_rate', zoneOffset: 0 }),
    entry(T0 + 360, { time: T0 + 360, bpm: 82, timezone: 0, zone_offset: 28800 }, { key: 'heart_rate', zoneOffset: 0 }),
    entry(T0 + 420, { time: T0 + 420, bpm: 84, zone_offset: 450 }, { key: 'heart_rate' }), // 非法秒（非 900 倍数）
  ];
  add('parseHeartRateSamples', 'timezone_normalization', entries, TZ, parseHeartRateSamples(entries));

  // 1d. 乱序输入按 timestamp 升序输出
  entries = [
    entry(T0 + 600, { time: T0 + 600, bpm: 90 }, { key: 'heart_rate' }),
    entry(T0, { time: T0, bpm: 60 }, { key: 'heart_rate' }),
    entry(T0 + 300, { time: T0 + 300, bpm: 75 }, { key: 'heart_rate' }),
  ];
  add('parseHeartRateSamples', 'sorted_output', entries, TZ, parseHeartRateSamples(entries));

  // 1e. 空数组
  add('parseHeartRateSamples', 'empty', [], TZ, parseHeartRateSamples([]));
}

// ---------- 2) parseRestingHeartRateSamples ----------
{
  // 2a. 正常：date_time / time 别名、字符串数值
  let entries: Entry[] = [
    entry(T0, { date_time: T0, bpm: 52 }, { key: 'resting_heart_rate', sid: 'miwear.watch.q66gln' }),
    entry(T0 + 86400, { time: T0 + 86400, hr: 54.5 }, { key: 'resting_latest' }),
  ];
  add('parseRestingHeartRateSamples', 'normal_date_time_and_time', entries, TZ, parseRestingHeartRateSamples(entries, TZ));

  // 2b. 同一天：手环优先于手机流；同级取最新时间戳
  const day = T0; // Asia/Taipei 2025-12-10 03:46:40
  entries = [
    entry(day, { time: day, bpm: 58 }, { key: 'resting_heart_rate', sid: 'mihlth.xiaomi.fitness.phone' }),
    entry(day + 300, { time: day + 300, bpm: 55 }, { key: 'resting_heart_rate', sid: 'miwear.watch.q66gln' }),
    entry(day + 600, { time: day + 600, bpm: 57 }, { key: 'resting_heart_rate', sid: 'xiaomiwear_app' }),
    entry(day + 900, { time: day + 900, bpm: 56 }, { key: 'resting_heart_rate', sid: 'miwear.watch.q66gln' }),
  ];
  add('parseRestingHeartRateSamples', 'wearable_preferred_over_phone', entries, TZ, parseRestingHeartRateSamples(entries, TZ));

  // 2c. 越界（29/131）、零时间戳、非法 JSON、缺 bpm
  entries = [
    entry(T0, { time: T0, bpm: 30 }, { key: 'resting_heart_rate' }),
    entry(T0 + 86400, { time: T0 + 86400, bpm: 130 }, { key: 'resting_heart_rate' }),
    entry(T0 + 2 * 86400, { time: T0 + 2 * 86400, bpm: 29 }, { key: 'resting_heart_rate' }),
    entry(T0 + 3 * 86400, { time: T0 + 3 * 86400, bpm: 131 }, { key: 'resting_heart_rate' }),
    entry(T0 + 4 * 86400, { time: T0 + 4 * 86400 }, { key: 'resting_heart_rate' }),
    entry(0, { bpm: 55 }, { key: 'resting_heart_rate' }),
    entry(T0 + 5 * 86400, null, { raw: 'not-json' }),
  ];
  add('parseRestingHeartRateSamples', 'ranges_and_malformed', entries, TZ, parseRestingHeartRateSamples(entries, TZ));

  // 2d. 时区：封装 zoneOffset -28800 将 LA 晚间归到前一日本地日期（fallback Asia/Taipei）
  const laEveningSec = Math.floor(Date.parse('2026-12-09T05:30:00Z') / 1000);
  entries = [
    entry(laEveningSec, { bpm: 53, time: laEveningSec }, { key: 'resting_heart_rate', zoneOffset: -28800 }),
    entry(laEveningSec, { bpm: 60, time: laEveningSec, timezone: 32 }, { key: 'resting_heart_rate' }),
  ];
  add('parseRestingHeartRateSamples', 'timezone_local_date', entries, TZ, parseRestingHeartRateSamples(entries, TZ));

  // 2e. timeZone 为 null（Swift 侧回退 Asia/Taipei）
  entries = [
    entry(T0, { time: T0, bpm: 51 }, { key: 'resting_heart_rate' }),
  ];
  add('parseRestingHeartRateSamples', 'null_timezone_fallback', entries, null, parseRestingHeartRateSamples(entries, undefined));

  // 2f. 空数组
  add('parseRestingHeartRateSamples', 'empty', [], TZ, parseRestingHeartRateSamples([], TZ));
}

// ---------- 3) parseSleepSessions ----------
{
  const bedtime = 1765209600; // 2025-12-09T00:00:00Z
  const wake = bedtime + 7 * H + 30 * 60;

  // 3a. 完整 Mi Band 11 载荷：stages 含 gap 补清醒、bed_timestamp/out_bed_timestamp、HRV/HR/呼吸率/呼吸质量、时区
  let entries: Entry[] = [
    entry(
      wake,
      {
        bedtime,
        wake_up_time: wake,
        bed_timestamp: bedtime - 600,
        out_bed_timestamp: wake + 300,
        duration: 417,
        sleep_duration: 480,
        sleep_efficiency: 98,
        sleep_deep_duration: 82,
        sleep_light_duration: 220,
        sleep_rem_duration: 115,
        sleep_awake_duration: 0,
        avg_hr: 58,
        avg_hrv: 36,
        min_hrv: 42,
        max_hrv: 95,
        hrv_analysis_timestamp: wake,
        avg_breath_rate: 14.36,
        breath_quality: 88,
        timezone: 32,
        zone_offset: 28800,
        items: [
          { start_time: bedtime, end_time: bedtime + 3600, state: 2 },
          { start_time: bedtime + 3660, end_time: bedtime + 7200, state: 3 }, // 60s gap → awake
          { start_time: bedtime + 7200, end_time: bedtime + 10800, state: 4 },
          { start_time: bedtime + 10800, end_time: bedtime + 10820, state: 5 }, // 20s gap 不补
          { start_time: bedtime + 10820, end_time: bedtime + 14400, state: 2 },
        ],
      },
      { key: 'sleep', sid: 'miwear.watch.q66gln' },
    ),
  ];
  add('parseSleepSessions', 'full_miband11_payload', entries, TZ, parseSleepSessions(entries));

  // 3b. 缺失字段：仅 bedtime/wake_up_time/duration → 效率推导、阶段分钟从 items 计算
  entries = [
    entry(
      bedtime,
      {
        bedtime,
        wake_up_time: bedtime + 420 * 60,
        duration: 400,
        items: [
          { start_time: bedtime, end_time: bedtime + 90 * 60, stage: 3 },
          { start_time: bedtime + 90 * 60, end_time: bedtime + 320 * 60, stage: 2 },
          { start_time: bedtime + 320 * 60, end_time: bedtime + 420 * 60, stage: 4 },
        ],
      },
      { key: 'watch_night_sleep', sid: 'miwear.watch.q66gln' },
    ),
  ];
  add('parseSleepSessions', 'missing_fields_derived', entries, TZ, parseSleepSessions(entries));

  // 3c. 负哨兵、越界 HRV/HR/呼吸率、无效 items、非睡眠 key、非法 JSON、duration=0 回退
  entries = [
    entry(
      bedtime,
      {
        bedtime,
        wake_up_time: bedtime + 400 * 60,
        duration: 0,
        sleep_deep_duration: -1,
        sleep_light_duration: -1,
        sleep_rem_duration: -1,
        sleep_awake_duration: -1,
        sleep_efficiency: 150, // 越界 → 推导
        avg_hrv: 400, // > 300 → null
        min_hrv: 4, // < 5 → null
        max_hrv: 300, // 边界合法
        avg_hr: 221, // > 220 → null
        avg_breath_rate: 5.9, // < 6 → null
        breath_quality: 0, // < 1 → null
        items: [
          { start_time: bedtime, end_time: bedtime + 60 * 60, state: 3 },
          { start_time: bedtime + 60 * 60, end_time: bedtime + 200 * 60, state: 2 },
          null,
          'oops',
          { start_time: bedtime, end_time: bedtime, state: 3 }, // end == start
          { start_time: -10, end_time: bedtime, state: 3 },
        ],
      },
      { key: 'watch_daytime_sleep', sid: 'miwear.watch.q66gln' },
    ),
    entry(bedtime, { bedtime, wake_up_time: bedtime + 60 * 60, duration: 60 }, { key: 'heart_rate' }),
    entry(bedtime, null, { key: 'sleep', raw: '{not json' }),
    entry(bedtime, { bedtime: 0, wake_up_time: bedtime + 60 * 60, duration: 60 }, { key: 'sleep' }),
    entry(bedtime, { bedtime: bedtime + 600, wake_up_time: bedtime + 600, duration: 60 }, { key: 'sleep' }),
    entry(
      bedtime,
      {
        bedtime,
        wake_up_time: bedtime + 420 * 60,
        duration: 400,
        bed_timestamp: 0, // 0 忽略
        out_bed_timestamp: bedtime + 420 * 60 + 13 * H, // 超出 12h 窗口忽略
        sleep_deep_duration: 0,
        sleep_light_duration: 0,
        sleep_rem_duration: 0,
        sleep_awake_duration: 0,
        sleep_efficiency: 0,
      },
      { key: 'sleep', sid: 'miwear.watch.q66gln' },
    ),
  ];
  add('parseSleepSessions', 'sentinels_invalid_and_fallbacks', entries, TZ, parseSleepSessions(entries));

  // 3d. 手机镜像合并：手环未分期 + 手机提供 stages → 捐赠给手环；并保留独立手机睡眠
  const t1 = 1765100000;
  entries = [
    entry(
      t1,
      { bedtime: t1, wake_up_time: t1 + 400 * 60, duration: 400 },
      { key: 'sleep', sid: 'mihlth.xiaomi.fitness.phone' },
    ),
    entry(
      t1 + 86400,
      { bedtime: t1 + 86400, wake_up_time: t1 + 86400 + 420 * 60, duration: 420, avg_hrv: 64 },
      { key: 'watch_night_sleep', sid: 'miwear.watch.q66gln' },
    ),
    entry(
      t1 + 86400,
      {
        bedtime: t1 + 86400,
        wake_up_time: t1 + 86400 + 420 * 60,
        duration: 420,
        sleep_deep_duration: 90,
        sleep_light_duration: 230,
        sleep_rem_duration: 100,
        sleep_awake_duration: 15,
      },
      { key: 'sleep', sid: 'mihlth.xiaomi.fitness.phone' },
    ),
  ];
  add('parseSleepSessions', 'phone_mirror_donates_stages', entries, TZ, parseSleepSessions(entries));

  // 3e. 跨段摘要抑制：两个不相交手环片段 + 覆盖整夜的手机摘要；摘要 HRV 捐赠给片段
  const base = 1765300000;
  entries = [
    entry(
      base,
      {
        bedtime: base,
        wake_up_time: base + 120 * 60,
        duration: 120,
        sleep_deep_duration: 30,
        sleep_light_duration: 70,
        sleep_rem_duration: 20,
      },
      { key: 'watch_night_sleep', sid: 'miwear.band.10' },
    ),
    entry(
      base + 150 * 60,
      {
        bedtime: base + 150 * 60,
        wake_up_time: base + 420 * 60,
        duration: 270,
        sleep_deep_duration: 60,
        sleep_light_duration: 150,
        sleep_rem_duration: 60,
      },
      { key: 'watch_night_sleep', sid: 'miwear.band.10' },
    ),
    entry(
      base,
      { bedtime: base, wake_up_time: base + 420 * 60, duration: 420, avg_hrv: 62 },
      { key: 'sleep', sid: 'mihlth.xiaomi.fitness.phone' },
    ),
  ];
  add('parseSleepSessions', 'split_night_spanning_phone_summary', entries, TZ, parseSleepSessions(entries));

  // 3f. 两个重叠手环流合并：较短者捐赠 HRV，较长者提供 avg_hr 与时长；sleep_efficiency 0 哨兵被忽略
  entries = [
    entry(
      wake,
      {
        bedtime,
        wake_up_time: wake,
        bed_timestamp: 0,
        out_bed_timestamp: wake,
        duration: 417,
        sleep_deep_duration: 80,
        sleep_light_duration: 230,
        sleep_rem_duration: 107,
        avg_hr: 0,
        avg_hrv: 55,
        min_hrv: 0,
        max_hrv: 0,
      },
      { key: 'sleep', sid: 'xiaomi.watch.miband11' },
    ),
    entry(
      wake + 30,
      {
        bedtime: bedtime + 20,
        wake_up_time: wake + 30,
        duration: 422,
        sleep_deep_duration: 82,
        sleep_light_duration: 233,
        sleep_rem_duration: 107,
        avg_hr: 54,
      },
      { key: 'watch_night_sleep', sid: 'xiaomi.watch.miband11' },
    ),
  ];
  add('parseSleepSessions', 'overlapping_wearable_streams_merge', entries, TZ, parseSleepSessions(entries));

  // 3g. 时区：LA 晚间（封装 zoneOffset -28800）+ 负 timezone 刻度、tzIn15Min 非整数
  const laEveningSec = Math.floor(Date.parse('2026-12-09T05:30:00Z') / 1000);
  entries = [
    entry(
      laEveningSec,
      {
        bedtime: laEveningSec - 8 * H,
        wake_up_time: laEveningSec,
        duration: 460,
        sleep_deep_duration: 100,
        sleep_light_duration: 260,
        sleep_rem_duration: 100,
        sleep_awake_duration: 20,
        timezone: -32,
      },
      { key: 'sleep', zoneOffset: -28800 },
    ),
    entry(
      laEveningSec + 86400,
      {
        bedtime: laEveningSec + 86400 - 7 * H,
        wake_up_time: laEveningSec + 86400,
        duration: 410,
        timezone: 32.5,
      },
      { key: 'sleep' },
    ),
  ];
  add('parseSleepSessions', 'timezone_fields', entries, TZ, parseSleepSessions(entries));

  // 3h. 空数组
  add('parseSleepSessions', 'empty', [], TZ, parseSleepSessions([]));
}

// ---------- 4) parseSpO2Samples ----------
{
  let entries: Entry[] = [
    entry(T0, { time: T0, spo2: 98 }, { key: 'spo2' }),
    entry(T0 + 60, { time: T0 + 60, value: '97.6' }, { key: 'spo2' }),
    entry(T0 + 120, { spo2: 95 }, { key: 'spo2' }), // 缺 time → entry.time
    entry(T0, { time: T0, spo2: 96 }, { key: 'spo2' }), // 同时间戳覆盖
  ];
  add('parseSpO2Samples', 'normal_and_dedupe_ts', entries, TZ, parseSpO2Samples(entries));

  entries = [
    entry(T0, { time: T0, spo2: 70 }, { key: 'spo2' }),
    entry(T0 + 60, { time: T0 + 60, spo2: 100 }, { key: 'spo2' }),
    entry(T0 + 120, { time: T0 + 120, spo2: 69 }, { key: 'spo2' }),
    entry(T0 + 180, { time: T0 + 180, spo2: 101 }, { key: 'spo2' }),
    entry(T0 + 240, { time: T0 + 240, spo2: 0 }, { key: 'spo2' }),
    entry(T0 + 300, { time: T0 + 300 }, { key: 'spo2' }),
    entry(T0 + 360, null, { key: 'spo2', raw: '{bad' }),
    entry(0, { spo2: 97 }, { key: 'spo2' }),
  ];
  add('parseSpO2Samples', 'ranges_and_malformed', entries, TZ, parseSpO2Samples(entries));

  entries = [
    entry(T0, { time: T0, spo2: 97, timezone: 36 }, { key: 'spo2' }),
    entry(T0 + 60, { time: T0 + 60, spo2: 96 }, { key: 'spo2', zoneOffset: 28800 }),
    entry(T0 + 120, { time: T0 + 120, spo2: 95, zone_offset: 19800 }, { key: 'spo2' }),
  ];
  add('parseSpO2Samples', 'timezone', entries, TZ, parseSpO2Samples(entries));

  add('parseSpO2Samples', 'empty', [], TZ, parseSpO2Samples([]));
}

// ---------- 5) parseStressSamples ----------
{
  let entries: Entry[] = [
    entry(T0, { time: T0, stress: 35 }, { key: 'stress' }),
    entry(T0 + 60, { time: T0 + 60, value: '42.4' }, { key: 'single_stress' }),
    entry(T0 + 120, { time: T0 + 120, score: 80 }, { key: 'stress' }),
    entry(T0 + 180, { stress: 50 }, { sid: 'miwear.watch.q66gln' }), // 缺 time → entry.time
  ];
  add('parseStressSamples', 'normal_aliases', entries, TZ, parseStressSamples(entries));

  // 同时间戳：手机流先到 → 手环覆盖；手环先到 → 手机忽略；同级后者覆盖（参考 existing.phone === phone）
  entries = [
    entry(T0, { time: T0, stress: 60 }, { key: 'stress', sid: 'mihlth.xiaomi.fitness.phone' }),
    entry(T0, { time: T0, stress: 55 }, { key: 'stress', sid: 'miwear.watch.q66gln' }),
    entry(T0 + 60, { time: T0 + 60, stress: 70 }, { key: 'stress', sid: 'miwear.watch.q66gln' }),
    entry(T0 + 60, { time: T0 + 60, stress: 75 }, { key: 'stress', sid: 'hlth.gen_phone' }),
    entry(T0 + 120, { time: T0 + 120, stress: 20 }, { key: 'stress', sid: 'xiaomiwear_app' }),
    entry(T0 + 120, { time: T0 + 120, stress: 30 }, { key: 'stress', sid: 'xiaomiwear_app_manually' }),
  ];
  add('parseStressSamples', 'wearable_preferred_and_same_stream_override', entries, TZ, parseStressSamples(entries));

  entries = [
    entry(T0, { time: T0, stress: 1 }, { key: 'stress' }),
    entry(T0 + 60, { time: T0 + 60, stress: 100 }, { key: 'stress' }),
    entry(T0 + 120, { time: T0 + 120, stress: 0 }, { key: 'stress' }),
    entry(T0 + 180, { time: T0 + 180, stress: 255 }, { key: 'stress' }),
    entry(T0 + 240, { time: T0 + 240, stress: 101 }, { key: 'stress' }),
    entry(T0 + 300, { time: T0 + 300 }, { key: 'stress' }),
    entry(T0 + 360, null, { key: 'stress', raw: 'oops' }),
    entry(-1, { stress: 40 }, { key: 'stress' }),
  ];
  add('parseStressSamples', 'ranges_and_malformed', entries, TZ, parseStressSamples(entries));

  add('parseStressSamples', 'empty', [], TZ, parseStressSamples([]));
}

// ---------- 6) parseStepsRecords ----------
{
  // 6a. 正常聚合：同 sid 同 ts 取 max，同小时多 ts 求和；字段别名 step / steps
  const h = 3600;
  let entries: Entry[] = [
    entry(h + 60, { time: h + 60, steps: 100 }, { key: 'steps', sid: '900123456' }),
    entry(h + 60, { time: h + 60, steps: 120 }, { key: 'steps', sid: '900123456' }), // 同 ts 取 max=120
    entry(h + 1800, { time: h + 1800, step: '200' }, { key: 'steps', sid: '900123456' }),
    entry(h + 3600, { time: h + 3600, steps: 300 }, { key: 'steps', sid: '900123456' }),
    entry(h + 60, { steps: 50 }, { key: 'steps', sid: '900123456' }), // 缺 time → entry.time=h+60，同 ts max(120,50)=120
  ];
  add('parseStepsRecords', 'hourly_aggregation', entries, TZ, parseStepsRecords(entries, TZ));

  // 6b. 手环优先于手机/app；离腕 0 手环不覆盖手机步数；不同手环 sid 取最大流而非相加
  entries = [
    entry(h + 60, { steps: 0, time: h + 60 }, { sid: 'miwear.band.10' }),
    entry(h + 120, { steps: 1200, time: h + 120 }, { sid: 'mihlth.xiaomi.fitness.phone' }),
    entry(h + 3700, { steps: 800, time: h + 3700 }, { sid: 'miwear.band.a' }),
    entry(h + 3760, { steps: 500, time: h + 3760 }, { sid: 'miwear.band.b' }),
    entry(h + 7200, { steps: 400, time: h + 7200 }, { sid: 'xiaomiwear_app' }),
    entry(h + 7200, { steps: 450, time: h + 7200 }, { sid: 'hlth.gen_phone' }),
    entry(h + 7200, { steps: 350, time: h + 7200 }, { sid: '900123456' }),
  ];
  add('parseStepsRecords', 'stream_priority_by_sid', entries, TZ, parseStepsRecords(entries, TZ));

  // 6c. 时区：半小时间区（Asia/Kolkata +5:30）手机默认 0 对齐手环；真实 UTC+0 保留；封装 -28800
  const tsIst = Math.floor(Date.parse('2026-04-10T10:15:00Z') / 1000);
  entries = [
    entry(tsIst, { steps: 300, time: tsIst, timezone: 0 }, { sid: 'hlth.phone.1' }),
    entry(tsIst, { steps: 350, time: tsIst, timezone: 22 }, { sid: 'miwear.watch.q66gln' }),
  ];
  add('parseStepsRecords', 'timezone_half_hour_phone_alignment', entries, 'Asia/Kolkata', parseStepsRecords(entries, 'Asia/Kolkata'));

  const tsLondon = Math.floor(Date.parse('2026-04-10T08:15:00Z') / 1000);
  const tsTokyo = tsLondon + 10 * h;
  entries = [
    entry(tsLondon, { steps: 400, time: tsLondon, timezone: 0 }, { sid: 'miwear.watch.q66gln' }),
    entry(tsLondon, { steps: 380, time: tsLondon, timezone: 0 }, { sid: 'hlth.phone.1' }),
    entry(tsTokyo, { steps: 500, time: tsTokyo, timezone: 36 }, { sid: 'miwear.watch.q66gln' }),
  ];
  add('parseStepsRecords', 'timezone_genuine_utc0_preserved', entries, 'Europe/London', parseStepsRecords(entries, 'Europe/London'));

  const laEveningSec = Math.floor(Date.parse('2026-12-09T05:30:00Z') / 1000);
  entries = [
    entry(laEveningSec, { steps: 500, time: laEveningSec }, { key: 'steps', zoneOffset: -28800 }),
  ];
  add('parseStepsRecords', 'timezone_envelope_offset', entries, TZ, parseStepsRecords(entries, TZ));

  // 6d. 越界/非法行：负步数、缺值、非法 JSON、零时间戳
  entries = [
    entry(h + 60, { steps: -5, time: h + 60 }),
    entry(h + 120, { time: h + 120 }),
    entry(h + 180, null, { raw: 'bad json' }),
    entry(0, { steps: 100 }, { key: 'steps' }),
    entry(h + 240, { steps: 0, time: h + 240 }, { key: 'steps' }), // 0 合法
    entry(h + 300, { steps: 33.6, time: h + 300 }, { key: 'steps' }), // 舍入 34
  ];
  add('parseStepsRecords', 'invalid_rows', entries, TZ, parseStepsRecords(entries, TZ));

  // 6e. timeZone 为 null（Swift 默认 nil → UTC 整点对齐）
  entries = [
    entry(T0 + 130, { steps: 100, time: T0 + 130 }, { key: 'steps' }),
    entry(T0 + 3700, { steps: 200, time: T0 + 3700 }, { key: 'steps' }),
  ];
  add('parseStepsRecords', 'null_timezone', entries, null, parseStepsRecords(entries, undefined));

  // 6f. 空数组
  add('parseStepsRecords', 'empty', [], TZ, parseStepsRecords([], TZ));
}

// ---------- 7) parseCaloriesRecords ----------
{
  const h = 3600;
  let entries: Entry[] = [
    entry(h + 60, { time: h + 60, calories: 12 }, { key: 'calories', sid: '900123456' }),
    entry(h + 60, { time: h + 60, calories: 12 }, { key: 'calories', sid: '900123456' }), // 重复 ts 不双计
    entry(h + 1800, { time: h + 1800, calorie: 18.4 }, { key: 'calories', sid: '900123456' }),
    entry(h + 3600, { time: h + 3600, cal: '20' }, { key: 'calories', sid: '900123456' }),
  ];
  add('parseCaloriesRecords', 'normal_aliases', entries, TZ, parseCaloriesRecords(entries, TZ));

  entries = [
    entry(h + 60, { time: h + 60, calories: 10 }, { sid: '900123456' }),
    entry(h + 60, { time: h + 60, calories: 14 }, { sid: 'xiaomiwear_app' }),
    entry(h + 3700, { time: h + 3700, calories: 14 }, { sid: 'xiaomiwear_app' }),
  ];
  add('parseCaloriesRecords', 'wearable_preferred_over_phone', entries, TZ, parseCaloriesRecords(entries, TZ));

  entries = [
    entry(h + 60, { time: h + 60, calories: -1 }),
    entry(h + 120, { time: h + 120 }),
    entry(h + 180, null, { raw: '{bad' }),
    entry(0, { calories: 5 }),
    entry(h + 240, { time: h + 240, calories: 0 }, { key: 'calories' }),
  ];
  add('parseCaloriesRecords', 'invalid_rows', entries, TZ, parseCaloriesRecords(entries, TZ));

  entries = [
    entry(T0 + 130, { calories: 8, time: T0 + 130 }, { key: 'calories', zoneOffset: 28800 }),
    entry(T0 + 3660, { calories: 9, time: T0 + 3660 }, { key: 'calories', zoneOffset: 28800 }),
  ];
  add('parseCaloriesRecords', 'timezone_envelope_offset', entries, TZ, parseCaloriesRecords(entries, TZ));

  add('parseCaloriesRecords', 'empty', [], TZ, parseCaloriesRecords([], TZ));
}

// ---------- 8) parseSportRecords ----------
{
  const startSec = Math.floor(Date.parse('2026-12-10T01:00:00Z') / 1000);

  // 8a. 完整字段：hr 区间、海拔、训练效果、恢复时间、步幅（米→厘米）、触地时间、配速、最大速度、sport_type
  let entries: SportEntry[] = [
    sportEntry(
      startSec,
      {
        start_time: startSec,
        end_time: startSec + 1800,
        duration: 1800,
        distance: 5200.4,
        calories: 380.6,
        avg_hrm: 146,
        max_hrm: 167,
        min_hrm: 119,
        avg_pace: 596,
        max_speed: 9.86,
        steps: 3665,
        avg_cadence: 131,
        sport_type: 1,
        rise_height: 170.54,
        fall_height: 168.22,
        train_effect: 3.64,
        anaerobic_effect: 1.25,
        recover_time: 24,
        avg_stride: 1.08, // 米 → 108 cm
        avg_ground_contact_time: 246,
        hrm_warm_up_duration: 33,
        hrm_fat_burning_duration: 332,
        hrm_aerobic_duration: 455,
        hrm_anaerobic_duration: 850,
        hrm_extreme_duration: 0,
        timezone: 36,
      },
      { key: 'outdoor_running', category: 'running', sid: 'miwear.watch.q66gln' },
    ),
  ];
  add('parseSportRecords', 'full_fields', entries, TZ, parseSportRecords(entries));

  // 8b. 单位归一与边界：步幅 cm 透传、训练效果 0/5.1 越界、海拔越界、触地时间边界、HR 哨兵 255、缺 duration 用 end_time-time
  entries = [
    sportEntry(
      startSec + 7200,
      {
        start_time: startSec + 7200,
        end_time: startSec + 7200 + 600,
        distance: 0,
        calories: 0,
        avg_hrm: 255,
        max_hrm: 255,
        min_hrm: 20,
        avg_pace: 0,
        max_speed: 0,
        steps: 0,
        avg_cadence: 0,
        rise_height: -1,
        fall_height: 10001,
        aerobic_effect: 0,
        anaerobic_effect: 5.1,
        recover_time: 0,
        avg_stride: 108, // cm → 108
        avg_ground_contact_time: 600,
        sport_type: 3.6,
        hrm_warm_up_duration: -10,
        hrm_fat_burning_duration: 121.5,
      },
      { key: 'outdoor_walking', category: 'walking' },
    ),
    sportEntry(
      startSec + 14400,
      {
        start_time: startSec + 14400,
        end_time: startSec + 14400 + 300,
        duration: 0,
        aerobic_effect: 5.0,
        anaerobic_effect: 0.04, // round1 → 0 → null
        recover_time: 168,
        avg_stride: 0.29, // < 0.3 → null
        avg_ground_contact_time: 99,
        avg_stride_length: 30, // 第二个键在 avg_stride 缺失时才生效
      },
      { key: 'cycling', category: 'cycling' },
    ),
    sportEntry(
      startSec + 21600,
      {
        start_time: startSec + 21600,
        end_time: startSec + 21600 + 900,
        avg_stride_length: 2.5, // 米边界 → 250 cm
        ground_contact_time: 100,
        elevation_gain: 120.5,
        elevation_loss: 50.25,
        training_effect: 2.25,
        recovery_time: 169, // > 168 → null
        sport_type: 2,
      },
      { key: 'walking', category: 'walking' },
    ),
  ];
  add('parseSportRecords', 'units_and_boundaries', entries, TZ, parseSportRecords(entries));

  // 8c. 同 key 同 startTime 去重：richness 高者胜出并接受捐赠（手环有 HR/区间，手机有 GPS 距离/卡路里）
  const bandRun: SportEntry = sportEntry(
    startSec,
    {
      start_time: startSec,
      duration: 1800,
      avg_hrm: 152,
      max_hrm: 170,
      min_hrm: 115,
      avg_cadence: 155,
      hrm_warm_up_duration: 60,
      hrm_fat_burning_duration: 300,
      hrm_aerobic_duration: 1000,
      hrm_anaerobic_duration: 440,
      aerobic_effect: 3.4,
    },
    { key: 'outdoor_running', category: 'outdoor_running', sid: 'miwear.watch.q66gln' },
  );
  const phoneGps: SportEntry = sportEntry(
    startSec,
    {
      start_time: startSec,
      duration: 1800,
      distance: 5000,
      calories: 340,
      avg_pace: 360,
      max_speed: 12.5,
      rise_height: 42,
      fall_height: 38,
      avg_stride: 108,
      avg_ground_contact_time: 245,
    },
    { key: 'outdoor_running', category: 'outdoor_running', sid: 'mihlth.xiaomi.fitness.app' },
  );
  add('parseSportRecords', 'same_key_richer_wins_donates', [bandRun, phoneGps], TZ, parseSportRecords([bandRun, phoneGps]));
  add('parseSportRecords', 'same_key_reversed_input', [phoneGps, bandRun], TZ, parseSportRecords([phoneGps, bandRun]));

  // 8d. 重叠镜像聚类：手环 outdoor_running at t 与手机 running at t+2 → 合并为手环并捐赠 GPS
  const mirrorEntries: SportEntry[] = [
    sportEntry(
      startSec,
      {
        start_time: startSec,
        duration: 1800,
        distance: 5000,
        avg_hrm: 150,
        calories: 380,
        hrm_aerobic_duration: 900,
      },
      { key: 'outdoor_running', category: 'outdoor_running', sid: 'miwear.watch.q66gln' },
    ),
    sportEntry(
      startSec + 2,
      {
        start_time: startSec + 2,
        duration: 1800,
        distance: 4950,
        calories: 370,
        avg_pace: 365,
      },
      { key: 'running', category: 'running', sid: 'mihlth.xiaomi.fitness.app' },
    ),
  ];
  add('parseSportRecords', 'overlapping_mirror_cluster', mirrorEntries, TZ, parseSportRecords(mirrorEntries));

  // 8e. 非重叠记录按 startTime 降序输出；空 key / 空 category 回退
  entries = [
    sportEntry(
      startSec,
      { start_time: startSec, end_time: startSec + 1200, duration: 1200 },
      { key: 'walking', category: 'walking' },
    ),
    sportEntry(
      startSec + 7200,
      { start_time: startSec + 7200, end_time: startSec + 7200 + 600, duration: 600 },
      { key: '', category: 'cycling' },
    ),
    sportEntry(
      startSec + 14400,
      { start_time: startSec + 14400, duration: 300, avg_hr: 100, avg_hrm: 110 },
      { key: '  fun_run  ', category: '', sid: ' miwear.watch.q66gln ' },
    ),
  ];
  add('parseSportRecords', 'non_overlapping_desc_and_key_fallback', entries, TZ, parseSportRecords(entries));

  // 8f. 时区：固件封装 zoneOffset 0 + payload zone_offset 28800 → 480；timezone 刻度；非法行
  entries = [
    sportEntry(
      1765240000,
      {
        start_time: 1765240000,
        end_time: 1765241800,
        duration: 1800,
        zone_offset: 28800,
      },
      { key: 'outdoor_running', category: 'outdoor_running', zoneOffset: 0 },
    ),
    sportEntry(
      1765240000 + 7200,
      {
        start_time: 1765240000 + 7200,
        end_time: 1765240000 + 7200 + 600,
        timezone: -32,
      },
      { key: 'outdoor_running', category: 'outdoor_running' },
    ),
    sportEntry(0, { start_time: 0, duration: 600 }, { key: 'run', category: 'run' }),
    sportEntry(1765240000 + 14400, { start_time: 1765240000 + 14400, duration: 0, end_time: 1765240000 + 14400 }, { key: 'run' }),
    sportEntry(1765240000 + 21600, null, { key: 'run', raw: '{bad json' }),
  ];
  add('parseSportRecords', 'timezone_and_invalid_rows', entries, TZ, parseSportRecords(entries));

  // 8g. 空数组
  add('parseSportRecords', 'empty', [], TZ, parseSportRecords([]));
}

const fixture = {
  timeZone: TZ,
  normalizeTz: normalizeCases,
  cases,
};

for (const c of cases) {
  if (!Array.isArray(c.expected)) {
    throw new Error(`mihealth-golden: case ${c.fn}/${c.name} expected 非数组`);
  }
}

const outPath = resolve(__dirname, 'fixtures/parsers.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');

const fnCounts: Record<string, number> = {};
for (const c of cases) fnCounts[c.fn] = (fnCounts[c.fn] ?? 0) + 1;
console.log(`wrote ${outPath}`);
console.log(`cases=${cases.length} normalizeTz=${normalizeCases.length}`);
console.log(JSON.stringify(fnCounts));
