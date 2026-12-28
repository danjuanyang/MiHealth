// 生成用户档案归一化黄金向量：从参考实现 miband-pulse 的 core 包导出 `normalizeUserProfilePatch` 计算结果。
// 运行：cd scripts/golden && MIHEALTH_REF=../../../miband-pulse npx tsx gen-profile.ts
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const ref = process.env.MIHEALTH_REF ?? '../../../miband-pulse';
const refAbs = process.env.MIHEALTH_REF ? resolve(process.cwd(), ref) : resolve(__dirname, ref);
const refIndexUrl = pathToFileURL(resolve(refAbs, 'packages/core/src/index.ts')).href;

const core: any = await import(refIndexUrl);

const { normalizeUserProfilePatch } = core;
if (typeof normalizeUserProfilePatch !== 'function') {
  throw new Error(`mihealth-golden: 无法从 ${refIndexUrl} 加载 normalizeUserProfilePatch（MIHEALTH_REF=${ref}）`);
}

// 与 Swift `UserProfileSettings.defaultProfile` 对齐的当前值（language 统一 zh-CN）。
const BASE = {
  age: 30,
  sex: 'male',
  customMaxHr: null,
  heightCm: null,
  weightKg: null,
  baseSleepNeedMin: 450,
  stepGoal: 8000,
  syncIntervalMinutes: 60,
  language: 'zh-CN',
  stressSource: 'autonomic',
  weatherHeatAdjust: false,
  weatherLat: null,
  weatherLon: null,
  weatherTzOffsetMin: null,
};

const FILLED = {
  age: 42,
  sex: 'female',
  customMaxHr: 185,
  heightCm: 165,
  weightKg: 58.5,
  baseSleepNeedMin: 480,
  stepGoal: 10000,
  syncIntervalMinutes: 30,
  language: 'en',
  stressSource: 'device',
  weatherHeatAdjust: true,
  weatherLat: 25.0,
  weatherLon: 121.6,
  weatherTzOffsetMin: 480,
};

type Profile = typeof BASE;
type PartialProfile = Partial<Profile>;

const cases: Array<{ current: Profile; partial: PartialProfile; expected: Profile }> = [];
const add = (current: Profile, partial: PartialProfile) => {
  cases.push({ current, partial, expected: normalizeUserProfilePatch(current, partial) as Profile });
};

// ---- 空 patch：全部保留 ----
add(BASE, {});
add(FILLED, {});

// ---- age 边界 ----
for (const age of [9, 10, 110, 111, -5, 0]) {
  add(BASE, { age });
  add(FILLED, { age });
}

// ---- sex ----
for (const sex of ['male', 'female', 'other', 'robot', '', 'Male']) {
  add(BASE, { sex });
  add(FILLED, { sex: sex === 'female' ? 'male' : sex });
}

// ---- customMaxHr 边界 + null ----
add(FILLED, { customMaxHr: 120 });
add(FILLED, { customMaxHr: 230 });
add(FILLED, { customMaxHr: 119 });
add(FILLED, { customMaxHr: 231 });
add(BASE, { customMaxHr: 180 });
add(FILLED, { customMaxHr: null });
add(BASE, { customMaxHr: null });

// ---- heightCm 边界 + null ----
add(FILLED, { heightCm: 100 });
add(FILLED, { heightCm: 250 });
add(FILLED, { heightCm: 99 });
add(FILLED, { heightCm: 251 });
add(BASE, { heightCm: 175 });
add(FILLED, { heightCm: null });
add(BASE, { heightCm: null });

// ---- weightKg 边界 + 1 位小数 + null ----
for (const weightKg of [29.9, 30, 250, 250.1, 72.36, 72.35, 72.34, 72.4, 0, -1]) {
  add(BASE, { weightKg });
  add(FILLED, { weightKg });
}
add(FILLED, { weightKg: null });
add(BASE, { weightKg: null });

// ---- baseSleepNeedMin 边界 ----
for (const baseSleepNeedMin of [239, 240, 720, 721, 0]) {
  add(BASE, { baseSleepNeedMin });
  add(FILLED, { baseSleepNeedMin });
}

// ---- stepGoal 边界 ----
for (const stepGoal of [999, 1000, 50000, 50001, 0]) {
  add(BASE, { stepGoal });
  add(FILLED, { stepGoal });
}

// ---- syncIntervalMinutes 边界 ----
for (const syncIntervalMinutes of [-1, 0, 1, 1440, 1441]) {
  add(BASE, { syncIntervalMinutes });
  add(FILLED, { syncIntervalMinutes });
}

// ---- language ----
for (const language of ['zh-TW', 'zh-CN', 'en', 'ja', 'fr', 'ZH-CN']) {
  add(BASE, { language });
  add(FILLED, { language });
}

// ---- stressSource ----
for (const stressSource of ['autonomic', 'device', 'invalid', '']) {
  add(BASE, { stressSource });
  add(FILLED, { stressSource });
}

// ---- 天气位置联动 ----
// 开启 + 合法坐标（含 0.1° 取整）
add(BASE, { weatherHeatAdjust: true, weatherLat: 25.0478, weatherLon: 121.5319, weatherTzOffsetMin: 480 });
add(BASE, { weatherHeatAdjust: true, weatherLat: 25.033964, weatherLon: 121.564468, weatherTzOffsetMin: 480 });
add(BASE, { weatherHeatAdjust: true, weatherLat: -33.8688, weatherLon: 151.2093, weatherTzOffsetMin: 600 });
add(BASE, { weatherHeatAdjust: true, weatherLat: -90, weatherLon: -180, weatherTzOffsetMin: -720 });
add(BASE, { weatherHeatAdjust: true, weatherLat: 90, weatherLon: 180, weatherTzOffsetMin: 840 });
// 关闭热补偿 → 清空
add(FILLED, { weatherHeatAdjust: false });
add(BASE, { weatherHeatAdjust: false, weatherLat: 25.0, weatherLon: 121.6, weatherTzOffsetMin: 480 });
// 开启但坐标非法/缺失
add(BASE, { weatherHeatAdjust: true });
add(FILLED, { weatherLat: 91.0 });
add(FILLED, { weatherLon: 180.1 });
add(FILLED, { weatherLat: -90.1 });
add(FILLED, { weatherLon: -180.1 });
add(FILLED, { weatherLat: null });
add(FILLED, { weatherLon: null });
add(FILLED, { weatherLat: null, weatherLon: null });
// 只改 lat 保留当前 lon（.unset 路径）
add(FILLED, { weatherLat: 26.1234 });
add(FILLED, { weatherLon: 120.1234 });
// 显式 null 清空（关闭联动）
add(FILLED, { weatherLon: null });
add(FILLED, { weatherTzOffsetMin: null });
add(BASE, { weatherHeatAdjust: true, weatherLat: 25.0, weatherLon: 121.6, weatherTzOffsetMin: null });
// tz 偏移边界与越界保留旧值
add(FILLED, { weatherTzOffsetMin: -720 });
add(FILLED, { weatherTzOffsetMin: 840 });
add(FILLED, { weatherTzOffsetMin: -721 });
add(FILLED, { weatherTzOffsetMin: 841 });
add(BASE, { weatherHeatAdjust: true, weatherLat: 25.0, weatherLon: 121.6, weatherTzOffsetMin: -721 });
add(BASE, { weatherHeatAdjust: true, weatherLat: 25.0, weatherLon: 121.6, weatherTzOffsetMin: 841 });
// 仅改 weatherHeatAdjust 为 true，沿用当前已存的合法坐标
add({ ...FILLED, weatherHeatAdjust: false }, { weatherHeatAdjust: true });
add({ ...BASE, weatherLat: 25.0, weatherLon: 121.6, weatherTzOffsetMin: 480 }, { weatherHeatAdjust: true });

// ---- 组合 patch（多字段混合 + 幂等性）----
add(FILLED, {
  age: 33,
  customMaxHr: 190,
  weightKg: 70.26,
  language: 'zh-TW',
  stressSource: 'autonomic',
  weatherHeatAdjust: false,
  weatherLat: 30.0,
});
add(FILLED, {
  sex: 'other',
  heightCm: 170,
  baseSleepNeedMin: 420,
  stepGoal: 15000,
  syncIntervalMinutes: 15,
  weatherLat: 26.0,
  weatherLon: 119.0,
  weatherTzOffsetMin: 480,
});

// 幂等性：对每个 expected 再应用同一 patch 应得相同结果
const normalizedCases = cases.map(({ current, partial, expected }) => ({ current, partial, expected }));
for (const c of cases) {
  const again = normalizeUserProfilePatch(c.expected, c.partial);
  if (JSON.stringify(again) !== JSON.stringify(c.expected)) {
    throw new Error(`normalizeUserProfilePatch 非幂等: ${JSON.stringify({ partial: c.partial, expected: c.expected, again })}`);
  }
}

const fixture = { cases: normalizedCases };

const outPath = resolve(__dirname, 'fixtures/profile.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(fixture, null, 2) + '\n', 'utf8');
console.log(`wrote ${outPath} (${normalizedCases.length} cases)`);
