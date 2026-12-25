import { build } from 'esbuild';
import { writeFileSync, unlinkSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join, resolve } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const tmp = join(here, '.golden-entry.bundle.mjs');

const result = await build({
  entryPoints: [join(here, 'golden-entry.ts')],
  bundle: true,
  format: 'esm',
  platform: 'node',
  target: ['node22'],
  write: false,
  logLevel: 'silent',
});
writeFileSync(tmp, result.outputFiles[0].text);
try {
  await import('file://' + tmp.replace(/\\/g, '/'));
} finally {
  unlinkSync(tmp);
}
