/**
 * 从原 TypeScript 内核导出一致性样本（Golden Files），供 Swift 测试比对。
 *
 * 用法（在本机 Windows 执行，CI 中不需要原项目源码）：
 *   1. cd D:/Projects/miband-pulse && npm ci && npm run build -w @miband-pulse/core
 *   2. node D:/Projects/MiHealth/tools/export-golden.mjs
 *
 * 可选环境变量 MI_PULSE_ROOT 指定原项目路径。
 */
import { pathToFileURL } from 'node:url';
import { writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = process.env.MI_PULSE_ROOT || 'D:/Projects/miband-pulse';
const coreEntry = path.join(root, 'packages', 'core', 'dist', 'index.js');
const here = path.dirname(fileURLToPath(import.meta.url));
const goldenDir = path.resolve(here, '..', 'Tests', 'Golden');

let core;
try {
  core = await import(pathToFileURL(coreEntry).href);
} catch (error) {
  console.error(`无法加载原项目内核：${coreEntry}`);
  console.error('请先在原项目目录执行：npm ci && npm run build -w @miband-pulse/core');
  process.exit(1);
}

/** 逐模块扩展；每个样本的 output 必须来自原项目内核，不得手工计算。 */
const exports = [
  {
    file: 'recovery_baseline_stats.json',
    cases: [
      { name: 'empty', values: [], minStd: 4 },
      { name: 'single', values: [62], minStd: 4 },
      { name: 'small', values: [60, 62, 64], minStd: 4 },
      { name: 'normal', values: [58, 60, 61, 62, 63, 64, 65], minStd: 4 },
      {
        name: 'outlier_winsorized',
        values: [58, 60, 61, 62, 63, 64, 65, 95],
        minStd: 4
      }
    ].map((item) => ({
      ...item,
      output: core.computeStats(item.values, item.minStd)
    }))
  }
];

for (const group of exports) {
  const target = path.join(goldenDir, group.file);
  await writeFile(target, `${JSON.stringify(group.cases, null, 2)}\n`, 'utf8');
  console.log(`已导出 ${group.cases.length} 个样本 -> ${target}`);
}
