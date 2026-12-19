import * as esbuild from 'esbuild';
import * as fs from 'fs';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '..');
const dist = path.join(root, 'dist');

fs.mkdirSync(dist, { recursive: true });

await esbuild.build({
  entryPoints: [path.join(root, 'src/main/main.ts')],
  bundle: true,
  platform: 'node',
  target: 'node20',
  format: 'cjs',
  external: ['electron', 'ffmpeg-static'],
  outfile: path.join(dist, 'main.js'),
  sourcemap: false,
});

await esbuild.build({
  entryPoints: [path.join(root, 'src/main/scanWorker.ts')],
  bundle: true,
  platform: 'node',
  target: 'node20',
  format: 'cjs',
  external: ['electron'],
  outfile: path.join(dist, 'scanWorker.js'),
  sourcemap: false,
});

await esbuild.build({
  entryPoints: [path.join(root, 'src/main/preload.ts')],
  bundle: true,
  platform: 'node',
  target: 'node20',
  format: 'cjs',
  external: ['electron'],
  outfile: path.join(dist, 'preload.js'),
  sourcemap: false,
});

await esbuild.build({
  entryPoints: [path.join(root, 'src/renderer/index.tsx')],
  bundle: true,
  platform: 'browser',
  target: 'chrome128',
  format: 'iife',
  outfile: path.join(dist, 'renderer.js'),
  sourcemap: false,
});

fs.copyFileSync(path.join(root, 'src/renderer/index.html'), path.join(dist, 'index.html'));
fs.copyFileSync(path.join(root, 'src/renderer/styles.css'), path.join(dist, 'styles.css'));

// Sync update_config.json and remote_config.json from parent repo if present
for (const cfg of ['update_config.json', 'remote_config.json']) {
  const parentCfg = path.join(root, '..', cfg);
  if (fs.existsSync(parentCfg)) {
    fs.copyFileSync(parentCfg, path.join(root, cfg));
  }
}

console.log('✓ Compiled TNDP x FCXPVN x Multiplysound (Windows/Cross-Platform Electron) into dist/');
