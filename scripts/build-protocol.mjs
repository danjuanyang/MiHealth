import { build } from 'esbuild';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join, resolve } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..');
const refRoot = resolve(root, '..', '参考项目', 'miband-pulse');
const resources = join(root, 'Resources');
mkdirSync(resources, { recursive: true });

const banner = readFileSync(join(here, 'jscore-polyfills.js'), 'utf8');
const outfile = join(resources, 'miprotocol.js');

await build({
  entryPoints: [join(here, 'protocol-entry.ts')],
  bundle: true,
  format: 'iife',
  platform: 'neutral',
  target: ['es2020'],
  minify: false,
  legalComments: 'eof',
  outfile,
  banner: { js: banner },
  logLevel: 'info',
});

// Keep the upstream license next to the bundled code (CC BY-NC-SA 4.0).
writeFileSync(join(resources, 'LICENSE-miband-pulse.txt'), readFileSync(join(refRoot, 'LICENSE'), 'utf8'));
console.log(`[build-protocol] wrote ${outfile}`);
