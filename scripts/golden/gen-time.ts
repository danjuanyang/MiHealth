// 生成时间工具黄金向量：从参考实现 miband-pulse 的 core 包导出 TimeUtil 等价函数计算结果。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-time.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
// MIHEALTH_REF 相对当前目录解析；默认值相对本脚本所在目录解析，两种运行方式都可靠。
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;

const core: any = await import(refIndexUrl);

const {
  isValidTzOffsetMin,
  formatDateInTz,
  formatDateWithTzOffset,
  floorToLocalHourSec,
  floorToLocalHourWithOffset,
  getLocalHourInTz,
  getLocalMinutesOfDay,
  getLocalMinutesWithOffset,
  shiftIsoDate,
  buildDateList,
} = core;

if (typeof formatDateInTz !== 'function' || typeof shiftIsoDate !== 'function') {
  throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载时间函数（MIHEALTH_REF=${ref}）`);
}

const epochOf = (isoUtc: string): number => Math.floor(Date.parse(isoUtc) / 1000);

// 固定时间戳（纯合成，不含任何用户数据）
const T_2023 = 1700000000; // 2023-11-14T22:13:20Z
const T_2025 = 1750000000; // 2025-06-15T15:06:40Z
const T_NEG = -1; // 1969-12-31T23:59:59Z
const T_NY_DST_SPRING_BEFORE = epochOf('2026-03-08T06:59:59Z'); // 01:59:59 EST
const T_NY_DST_SPRING_AFTER = epochOf('2026-03-08T07:00:00Z'); // 03:00:00 EDT
const T_NY_DST_SPRING_MID = epochOf('2026-03-08T06:30:00Z'); // 01:30:00 EST
const T_NY_DST_FALL_BEFORE = epochOf('2026-11-01T04:59:59Z'); // 00:59:59 EDT
const T_NY_DST_FALL_AFTER = epochOf('2026-11-01T05:00:00Z'); // 01:00:00 EST
const T_NY_DST_FALL_MID = epochOf('2026-11-01T05:30:00Z'); // 01:30:00 EST（回拨后）
const T_NY_DST_FALL_LATE = epochOf('2026-11-01T06:00:00Z'); // 01:00:00 EST（回拨后）
const T_CN_MIDNIGHT = epochOf('2026-01-01T16:00:00Z'); // Asia/Shanghai 2026-01-02 00:00:00
const T_UTC_MIDNIGHT = epochOf('2026-01-01T00:00:00Z'); // UTC 2026-01-01 00:00:00

const cases: Array<{ fn: string; args: unknown[]; expected: unknown }> = [];
const add = (fn: string, args: unknown[], expected: unknown) => {
  cases.push({ fn, args, expected });
};

// ---- isValidTzOffsetMin ----
for (const v of [-720, -480, 0, 480, 840, 330, -721, 841, null]) {
  add('isValidTzOffsetMin', [v], isValidTzOffsetMin(v));
}

// ---- formatDateInTz ----
add('formatDateInTz', [T_2023, 'Asia/Shanghai'], formatDateInTz(T_2023, 'Asia/Shanghai'));
add('formatDateInTz', [T_2023, 'America/New_York'], formatDateInTz(T_2023, 'America/New_York'));
add('formatDateInTz', [T_2023, 'UTC'], formatDateInTz(T_2023, 'UTC'));
add('formatDateInTz', [T_2023, 'Asia/Kolkata'], formatDateInTz(T_2023, 'Asia/Kolkata'));
add('formatDateInTz', [T_2023, 'Asia/Kathmandu'], formatDateInTz(T_2023, 'Asia/Kathmandu'));
add('formatDateInTz', [T_NY_DST_SPRING_BEFORE, 'America/New_York'], formatDateInTz(T_NY_DST_SPRING_BEFORE, 'America/New_York'));
add('formatDateInTz', [T_NY_DST_SPRING_AFTER, 'America/New_York'], formatDateInTz(T_NY_DST_SPRING_AFTER, 'America/New_York'));
add('formatDateInTz', [T_NY_DST_FALL_BEFORE, 'America/New_York'], formatDateInTz(T_NY_DST_FALL_BEFORE, 'America/New_York'));
add('formatDateInTz', [T_NY_DST_FALL_AFTER, 'America/New_York'], formatDateInTz(T_NY_DST_FALL_AFTER, 'America/New_York'));
add('formatDateInTz', [T_NEG, 'Asia/Shanghai'], formatDateInTz(T_NEG, 'Asia/Shanghai'));
add('formatDateInTz', [T_NEG, 'UTC'], formatDateInTz(T_NEG, 'UTC'));
add('formatDateInTz', [T_CN_MIDNIGHT, 'Asia/Shanghai'], formatDateInTz(T_CN_MIDNIGHT, 'Asia/Shanghai'));

// ---- formatDateWithTzOffset ----
for (const [ts, off, tz] of [
  [T_2023, 480, 'Asia/Shanghai'],
  [T_2023, -480, 'Asia/Taipei'],
  [T_2023, 0, 'Asia/Shanghai'],
  [T_2023, null, 'Asia/Shanghai'],
  [T_2023, 900, 'Asia/Shanghai'], // 越界 → 回退 fallbackTimeZone
  [T_2023, -721, 'UTC'], // 越界 → 回退 fallbackTimeZone
  [T_2023, 330, 'UTC'],
  [T_2025, -300, 'UTC'],
  [T_NY_DST_SPRING_BEFORE, -300, 'UTC'],
  [T_NY_DST_SPRING_AFTER, -240, 'UTC'],
  [T_NY_DST_FALL_BEFORE, -240, 'UTC'],
  [T_NY_DST_FALL_AFTER, -300, 'UTC'],
  [T_NEG, 480, 'UTC'],
  [T_NEG, -480, 'UTC'],
  [T_NEG, null, 'Asia/Kolkata'],
] as Array<[number, number | null, string]>) {
  add('formatDateWithTzOffset', [ts, off, tz], formatDateWithTzOffset(ts, off, tz));
}

// ---- floorToLocalHourSec ----
for (const [ts, tz] of [
  [T_2023, null],
  [T_2023, 'Asia/Shanghai'],
  [T_2023, 'UTC'],
  [T_2023, 'Asia/Kolkata'], // +5:30 半小时偏移
  [T_2023, 'Asia/Kathmandu'], // +5:45 45 分钟偏移
  [T_2023, 'America/New_York'],
  [T_NY_DST_SPRING_MID, 'America/New_York'],
  [T_NY_DST_FALL_MID, 'America/New_York'],
  [T_NY_DST_FALL_LATE, 'America/New_York'],
  [T_CN_MIDNIGHT, 'Asia/Shanghai'],
  [T_NEG, null],
  [T_NEG, 'UTC'],
  [T_NEG, 'Asia/Kolkata'],
  [T_NEG, 'America/New_York'],
] as Array<[number, string | null]>) {
  add('floorToLocalHourSec', [ts, tz], floorToLocalHourSec(ts, tz ?? undefined));
}

// ---- floorToLocalHourWithOffset ----
for (const [ts, off, tz] of [
  [T_2023, 480, null],
  [T_2023, -300, 'Asia/Taipei'],
  [T_2023, 330, 'UTC'],
  [T_2023, -480, 'UTC'],
  [T_2023, 0, 'Asia/Kolkata'],
  [T_2023, null, 'Asia/Kolkata'],
  [T_2023, 900, 'Asia/Shanghai'], // 越界 → 回退 floorToLocalHourSec
  [T_NY_DST_FALL_MID, -240, 'UTC'],
  [T_NY_DST_FALL_MID, -300, 'UTC'],
  [T_NEG, 480, null],
  [T_NEG, -480, null],
  [T_NEG, null, 'Asia/Kolkata'],
] as Array<[number, number | null, string | null]>) {
  add('floorToLocalHourWithOffset', [ts, off, tz], floorToLocalHourWithOffset(ts, off, tz ?? undefined));
}

// ---- getLocalHourInTz ----
for (const [ts, tz] of [
  [T_2023, 'Asia/Shanghai'],
  [T_2023, 'UTC'],
  [T_2023, 'Asia/Kolkata'],
  [T_2023, 'Asia/Kathmandu'],
  [T_2023, 'America/New_York'],
  [T_NY_DST_SPRING_BEFORE, 'America/New_York'],
  [T_NY_DST_SPRING_AFTER, 'America/New_York'],
  [T_NY_DST_FALL_AFTER, 'America/New_York'],
  [T_NY_DST_FALL_LATE, 'America/New_York'],
  [T_CN_MIDNIGHT, 'Asia/Shanghai'],
  [T_UTC_MIDNIGHT, 'UTC'],
  [T_NEG, 'UTC'],
  [T_NEG, 'Asia/Shanghai'],
] as Array<[number, string]>) {
  add('getLocalHourInTz', [ts, tz], getLocalHourInTz(ts, tz));
}

// ---- getLocalMinutesOfDay ----
for (const [ts, tz] of [
  [T_2023, 'Asia/Shanghai'],
  [T_2023, 'UTC'],
  [T_2023, 'Asia/Kolkata'],
  [T_2023, 'Asia/Kathmandu'],
  [T_2023, 'America/New_York'],
  [T_NY_DST_SPRING_MID, 'America/New_York'],
  [T_NY_DST_SPRING_AFTER, 'America/New_York'],
  [T_NY_DST_FALL_MID, 'America/New_York'],
  [T_CN_MIDNIGHT, 'Asia/Shanghai'],
  [T_UTC_MIDNIGHT, 'UTC'],
  [T_NEG, 'UTC'],
  [T_NEG, 'Asia/Shanghai'],
  [T_NEG, 'Asia/Kolkata'],
] as Array<[number, string]>) {
  add('getLocalMinutesOfDay', [ts, tz], getLocalMinutesOfDay(ts, tz));
}

// ---- getLocalMinutesWithOffset ----
for (const [ts, off, tz] of [
  [T_2023, 480, 'Asia/Shanghai'],
  [T_2023, -480, 'UTC'],
  [T_2023, 0, 'Asia/Shanghai'],
  [T_2023, 330, 'UTC'],
  [T_2023, 345, 'UTC'],
  [T_2023, null, 'Asia/Kolkata'],
  [T_2023, 900, 'Asia/Shanghai'], // 越界 → 回退 getLocalMinutesOfDay
  [T_2023, -721, 'UTC'],
  [T_NEG, 480, 'UTC'],
  [T_NEG, -480, 'UTC'],
  [T_NEG, 0, 'UTC'],
  [T_NEG, null, 'Asia/Shanghai'],
] as Array<[number, number | null, string]>) {
  add('getLocalMinutesWithOffset', [ts, off, tz], getLocalMinutesWithOffset(ts, off, tz));
}

// ---- shiftIsoDate ----
for (const [d, delta] of [
  ['2026-12-31', 1],
  ['2026-01-01', -1],
  ['2024-02-28', 1],
  ['2024-02-29', 1],
  ['2024-03-01', -1],
  ['2023-02-28', 1],
  ['2023-03-01', -1],
  ['2000-02-28', 1],
  ['1900-02-28', 1],
  ['2026-03-08', 0],
  ['2026-12-28', -365],
  ['2026-01-01', 365],
  ['2026-11-30', 5],
  ['2026-11-30', -30],
  ['2026-12-28', -400],
  ['2026-12-28', 400],
] as Array<[string, number]>) {
  add('shiftIsoDate', [d, delta], shiftIsoDate(d, delta));
}

// ---- buildDateList ----
for (const [end, count] of [
  ['2026-12-28', 7],
  ['2026-03-01', 3],
  ['2024-03-01', 3],
  ['2026-12-28', 1],
  ['2026-12-28', 0],
  ['2026-01-02', 5],
] as Array<[string, number]>) {
  add('buildDateList', [end, count], buildDateList(end, count));
}

const fixture = { cases };

const outPath = resolve(__dirname, 'fixtures/time.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath} (${cases.length} cases)`);
