/**
 * Generates golden reference outputs from the original miband-pulse TypeScript core.
 * Bundled and executed by scripts/export-golden.mjs on Windows (no npm install needed).
 */
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { computeStats, calculateRecovery } from '../../参考项目/miband-pulse/packages/core/src/analytics/recovery.js';
import { calculateSleepAnalysis } from '../../参考项目/miband-pulse/packages/core/src/analytics/sleep.js';
import { calculateDailyStrain, estimateMaxHr } from '../../参考项目/miband-pulse/packages/core/src/analytics/strain.js';
import {
  calculateTrainingLoad,
  calculateTargetStrain,
  type DailyLoadEntry,
} from '../../参考项目/miband-pulse/packages/core/src/analytics/trainingLoad.js';
import { calculateBmrKcal } from '../../参考项目/miband-pulse/packages/core/src/analytics/energy.js';
import type { StoredSleepRow } from '../../参考项目/miband-pulse/packages/core/src/storage/types.js';
import type { HeartRateSample } from '../../参考项目/miband-pulse/packages/core/src/domain/types.js';

const here = dirname(fileURLToPath(import.meta.url));
const outPath = resolve(here, '..', 'Tests', 'Fixtures', 'golden.json');

const DAY = 86_400;
const BASE_TS = Date.UTC(2026, 11, 26, 0, 0, 0) / 1000; // 2026-12-26 00:00 UTC

function isoDate(offsetDays: number): string {
  return new Date((BASE_TS + offsetDays * DAY) * 1000).toISOString().slice(0, 10);
}

function sleepRow(date: string, startOffsetSec: number, durationMin: number, hrv: number | null): StoredSleepRow {
  const start = BASE_TS + startOffsetSec;
  const end = start + durationMin * 60;
  const deep = Math.round(durationMin * 0.22);
  const rem = Math.round(durationMin * 0.24);
  const light = durationMin - deep - rem - 12;
  return {
    date,
    startTime: start,
    endTime: end,
    inBedStartTs: start - 10 * 60,
    inBedEndTs: end + 5 * 60,
    durationMin,
    deepMin: deep,
    lightMin: light,
    remMin: rem,
    awakeMin: 12,
    efficiency: 93,
    stages: [
      { startTime: start, endTime: start + deep * 60, stage: 3 },
      { startTime: start + deep * 60, endTime: start + (deep + light) * 60, stage: 2 },
      { startTime: start + (deep + light) * 60, endTime: end, stage: 4 },
    ],
    avgHrvMs: hrv,
    minHrvMs: hrv != null ? hrv - 8 : null,
    maxHrvMs: hrv != null ? hrv + 9 : null,
    hrvAnalysisTimeSec: start,
    avgHr: 56,
    breathRate: 14.5,
    breathQuality: 90,
    tzOffsetMin: 480,
  };
}

function hrSamples(dayOffset: number, withWorkout: boolean): HeartRateSample[] {
  const out: HeartRateSample[] = [];
  const dayStart = BASE_TS + dayOffset * DAY;
  for (let m = 0; m < 1440; m++) {
    const ts = dayStart + m * 60;
    let bpm = 58 + Math.round(4 * Math.sin(m / 90));
    if (withWorkout && m >= 540 && m < 600) bpm = 148 + Math.round(6 * Math.sin((m - 540) / 8));
    out.push({ timestamp: ts, bpm, source: 'heart_rate' });
  }
  return out;
}

function loadEntries(days: number, seed: number): DailyLoadEntry[] {
  const out: DailyLoadEntry[] = [];
  for (let i = 0; i < days; i++) {
    const rawTrimp = Math.round(60 + 35 * Math.sin((i + seed) / 3.1) + (i % 7 === 0 ? 45 : 0));
    out.push({
      date: isoDate(i - days + 1),
      rawTrimp,
      strainPct: Math.min(100, Math.round(rawTrimp / 3)),
      aerobicMin: i % 5 === 0 ? 35 : 10,
      hasHrData: true,
    });
  }
  return out;
}

const fullBaselineHrv = Array.from({ length: 60 }, (_, i) => 52 + 6 * Math.sin(i / 4.5) + (i % 9 === 0 ? 22 : 0));
const fullBaselineRhr = Array.from({ length: 60 }, (_, i) => 57 + 2.5 * Math.cos(i / 5.2) + (i % 13 === 0 ? -6 : 0));
const shortBaselineHrv = Array.from({ length: 7 }, (_, i) => 50 + i);
const shortBaselineRhr = Array.from({ length: 7 }, (_, i) => 60 - i * 0.5);

const profile = { age: 32, sex: 'male' as const, weightKg: 70, heightCm: 175, customMaxHr: null };

function buildCase(name: string, opts: {
  hrv: number | null;
  rhr: number | null;
  sleepScore: number | null;
  spo2: number | null;
  baseHrv: number[];
  baseRhr: number[];
  sleep: StoredSleepRow[];
  hr: HeartRateSample[];
  load: DailyLoadEntry[];
}) {
  const recovery = calculateRecovery({
    hrvMs: opts.hrv,
    restingHrBpm: opts.rhr,
    sleepScore: opts.sleepScore,
    spo2Avg: opts.spo2,
    baselineHrvValues: opts.baseHrv,
    baselineRhrValues: opts.baseRhr,
  });
  const strain = calculateDailyStrain(opts.hr, {
    age: profile.age,
    sex: profile.sex,
    customMaxHr: null,
    restingHr: opts.rhr ?? 60,
  });
  const sleep = calculateSleepAnalysis(opts.sleep, 450, 30, strain.strainPct);
  const trainingLoad = calculateTrainingLoad(opts.load);
  const targetStrain = calculateTargetStrain({
    recoveryScore: recovery.score,
    recoveryZone: recovery.zone,
    currentStrainPct: strain.strainPct,
    trainingLoad,
  });
  return {
    name,
    input: {
      hrvMs: opts.hrv,
      restingHrBpm: opts.rhr,
      sleepScore: opts.sleepScore,
      spo2Avg: opts.spo2,
      baselineHrvValues: opts.baseHrv,
      baselineRhrValues: opts.baseRhr,
      sleepRows: opts.sleep,
      baseNeedMin: 450,
      priorSleepDeficitMin: 30,
      hrSamples: opts.hr,
      strainOptions: { age: profile.age, sex: profile.sex, customMaxHr: null, restingHr: opts.rhr ?? 60 },
      loadEntries: opts.load,
      targetInput: {
        recoveryScore: recovery.score,
        recoveryZone: recovery.zone,
        currentStrainPct: strain.strainPct,
        trainingLoad,
      },
    },
    expected: {
      statsHrv: computeStats(opts.baseHrv, 0.12),
      statsRhr: computeStats(opts.baseRhr, 2.5),
      estimateMaxHr: estimateMaxHr(profile.age),
      bmrKcal: calculateBmrKcal(profile),
      recovery,
      strain,
      sleep,
      trainingLoad,
      targetStrain,
    },
  };
}

const cases = [
  buildCase('full60', {
    hrv: 62, rhr: 54, sleepScore: 86, spo2: 97,
    baseHrv: fullBaselineHrv, baseRhr: fullBaselineRhr,
    sleep: [sleepRow('2026-12-26', 23 * 3600 - 8 * 3600, 460, 62)],
    hr: hrSamples(0, true),
    load: loadEntries(56, 1),
  }),
  buildCase('short7', {
    hrv: 48, rhr: 62, sleepScore: 71, spo2: 96,
    baseHrv: shortBaselineHrv, baseRhr: shortBaselineRhr,
    sleep: [sleepRow('2026-12-26', 23 * 3600 - 8 * 3600, 410, 48)],
    hr: hrSamples(0, false),
    load: loadEntries(7, 3),
  }),
  buildCase('missing', {
    hrv: null, rhr: null, sleepScore: null, spo2: null,
    baseHrv: [], baseRhr: [],
    sleep: [],
    hr: [],
    load: [],
  }),
];

mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify({ version: 'miband-pulse-0.2.7', cases }, null, 2), 'utf8');
console.log(`[export-golden] wrote ${outPath}`);
