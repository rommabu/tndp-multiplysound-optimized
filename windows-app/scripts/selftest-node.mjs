import * as esbuild from 'esbuild';
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '..');
const outTest = path.join(os.tmpdir(), 'sfx_core_test.cjs');

const entryCode = `
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import { scanLibrary, scanPersonalFolder } from './src/core/scanner';
import { analyzeMonoSamples } from './src/core/keyDetector';
import { composeOfflineMusic, composeOfflineVideoSFX, normalizeDeepSeekKey, normalizeOpenAIKey } from './src/core/composer';
import { buildFCPXML } from './src/core/fcpxml';

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'sfx-selftest-'));
try {
  const pack1 = path.join(tmpRoot, 'MainLib', 'FILM SCORE SOUND PACK pt 1', '1. Pads', 'Dark Pad');
  const pack2 = path.join(tmpRoot, 'MainLib', 'FILM SCORE SOUND PACK pt 2', '1. Melodic Hits', 'Big Hit');
  const userDir = path.join(tmpRoot, 'MyCustomSFX');
  fs.mkdirSync(pack1, { recursive: true });
  fs.mkdirSync(pack2, { recursive: true });
  fs.mkdirSync(userDir, { recursive: true });

  const writeTestWav = (fp: string, freq: number, sec: number) => {
    const sr = 22050;
    const n = Math.floor(sr * sec);
    const buf = Buffer.alloc(44 + n * 2);
    buf.write('RIFF', 0);
    buf.writeUInt32LE(36 + n * 2, 4);
    buf.write('WAVE', 8);
    buf.write('fmt ', 12);
    buf.writeUInt32LE(16, 16);
    buf.writeUInt16LE(1, 20);
    buf.writeUInt16LE(1, 22);
    buf.writeUInt32LE(sr, 24);
    buf.writeUInt32LE(sr * 2, 28);
    buf.writeUInt16LE(2, 32);
    buf.writeUInt16LE(16, 34);
    buf.write('data', 36);
    buf.writeUInt32LE(n * 2, 40);
    for (let i = 0; i < n; i++) {
      const t = i / sr;
      const v = Math.round(
        12000 * (0.6 * Math.sin(2 * Math.PI * freq * t) + 0.3 * Math.sin(2 * Math.PI * freq * 1.1892 * t) + 0.25 * Math.sin(2 * Math.PI * freq * 1.4983 * t))
      );
      buf.writeInt16LE(Math.max(-32767, Math.min(32767, v)), 44 + i * 2);
    }
    fs.writeFileSync(fp, buf);
  };

  writeTestWav(path.join(pack1, 'Dark Pad (Am).wav'), 220, 8);
  writeTestWav(path.join(pack1, 'Dark Pad (Cm).wav'), 261.63, 8);
  writeTestWav(path.join(pack2, 'Big Hit (Am).wav'), 220, 2.2);
  writeTestWav(path.join(pack2, 'Big Hit (Cm).wav'), 261.63, 2.2);
  writeTestWav(path.join(userDir, 'Fast Cinematic Whoosh.wav'), 330, 1.5);
  writeTestWav(path.join(userDir, 'Suspense Tension Riser.wav'), 240, 3.0);
  writeTestWav(path.join(userDir, 'Dark Piano Loop Am 120bpm.wav'), 220, 6.0);

  const mainItems = scanLibrary(path.join(tmpRoot, 'MainLib'));
  const personalItems = scanPersonalFolder(userDir);
  if (mainItems.length !== 2) throw new Error('Expected 2 main items, got ' + mainItems.length);
  if (personalItems.length !== 3) throw new Error('Expected 3 personal items, got ' + personalItems.length);
  console.log('✓ [1/6] Multi-pack & Personal Folder Scanner OK:', mainItems.length, '+', personalItems.length);

  const sr = 11025;
  const mono = new Float32Array(sr * 5);
  for (let i = 0; i < mono.length; i++) {
    const t = i / sr;
    mono[i] = 0.6 * Math.sin(2 * Math.PI * 220 * t) + 0.35 * Math.sin(2 * Math.PI * 261.63 * t) + 0.3 * Math.sin(2 * Math.PI * 329.63 * t);
  }
  const keyRes = analyzeMonoSamples(mono, sr);
  if (keyRes.key.root !== 9) throw new Error('Expected root 9 (A), got ' + keyRes.key.root);
  console.log('✓ [2/6] Temperley Chroma FFT KeyDetector OK:', keyRes.key);

  const allItems = [...mainItems, ...personalItems];
  const musicArr = composeOfflineMusic('Intro 20 giây hành động kịch tính, kết bằng cú hit hiện logo', allItems, { preferAdded: true });
  if (musicArr.lanes.length < 3) throw new Error('Too few music lanes');
  if (!musicArr.lanes.some((l) => l.itemID.startsWith('my:'))) throw new Error('Did not blend user_added items');
  console.log('✓ [3/6] Multi-Library Music Composer OK:', musicArr.lanes.length, 'lanes');

  const videoArr = composeOfflineVideoSFX({
    filePath: 'C:\\\\Videos\\\\demo.mp4',
    fileName: 'demo.mp4',
    duration: 12,
    width: 1920,
    height: 1080,
    fps: 30,
    hasAudio: false,
    audioPeaks: [],
    meanAudioRMS: 0,
    events: [
      { id: 'e1', time: 4.0, kind: 'cut', strength: 0.85, detail: 'Hard cut' },
      { id: 'e2', time: 9.0, kind: 'titleCard', strength: 0.95, detail: 'Logo card' },
    ],
    shots: [
      { id: 's1', index: 1, start: 0, end: 4, viTags: ['ban đêm'], motion: 0.3, brightness: 0.2, summary: 'S1', keyframeTime: 2 },
      { id: 's2', index: 2, start: 4, end: 9, viTags: ['hành động'], motion: 0.7, brightness: 0.5, summary: 'S2', keyframeTime: 6.5 },
      { id: 's3', index: 3, start: 9, end: 12, viTags: ['tiêu đề / logo'], motion: 0.1, brightness: 0.3, summary: 'S3', keyframeTime: 10.5 },
    ],
    filmstrip: [],
    dominantViTags: ['ban đêm'],
    overviewSummary: '3 cảnh · 2 điểm cắt',
  }, allItems, 'sfxAndAmbience', 'balanced', '');
  if (videoArr.lanes.length < 3) throw new Error('Too few video SFX lanes');
  console.log('✓ [4/6] Video AI SFX Frame-Accurate Composer OK:', videoArr.lanes.length, 'lanes');

  const xml = buildFCPXML('ToneCut Test', [{
    filePath: 'C:\\\\SFX\\\\Fast Cinematic Whoosh.wav',
    name: 'Fast Cinematic Whoosh',
    offset: 3.5,
    length: 1.5,
    fileDuration: 1.5,
    volume: 0.8,
    fadeIn: 0.1,
    fadeOut: 0.3,
  }], 120, {
    filePath: 'C:\\\\Videos\\\\demo.mp4',
    duration: 12,
    width: 1920,
    height: 1080,
    fps: 30,
    hasAudio: true,
    volume: 0.85,
  });
  if (!xml.includes('file:///C:/Videos/demo.mp4') || !xml.includes('ToneCut')) {
    throw new Error('Windows file:/// URI or brand missing in FCPXML: ' + xml);
  }
  console.log('✓ [5/6] Windows Drive Path FCPXML 1.9 Exporter OK (file:///C:/...)');

  if (normalizeDeepSeekKey('c9b95b1234567890abcdef123456f1b1') !== 'sk-c9b95b1234567890abcdef123456f1b1') throw new Error('DeepSeek key fix failed');
  if (normalizeOpenAIKey('Bearer "sk-proj-AbCdEf1234567890_XyZ987654"') !== 'sk-proj-AbCdEf1234567890_XyZ987654') throw new Error('OpenAI key fix failed');
  console.log('✓ [6/6] ChatGPT & DeepSeek API Key Normalizers OK');
  console.log('ALL 6 WINDOWS CORE SELF-TESTS PASSED!');
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true });
}
`;

await esbuild.build({
  stdin: {
    contents: entryCode,
    resolveDir: root,
    loader: 'ts',
  },
  bundle: true,
  platform: 'node',
  target: 'node20',
  format: 'cjs',
  outfile: outTest,
});

const { execFileSync } = await import('child_process');
execFileSync(process.execPath, [outTest], { stdio: 'inherit' });
fs.rmSync(outTest, { force: true });
