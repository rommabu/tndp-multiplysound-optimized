import { analyzeMonoSamples } from '../core/keyDetector';
import { formatTimePrecise, ReferenceAnalysis, VideoAnalysis, VideoEvent, VideoShot, VideoThumbnail } from '../core/models';

export interface MixLaneSpec {
  filePath: string;
  offset: number;
  volume: number;
  length?: number | null;
  fadeIn?: number | null;
  fadeOut?: number | null;
}

function filePathToMediaUrl(fp: string): string {
  // Custom sfxmedia:// protocol registered in Electron main process for safe local audio/video streaming on Windows & macOS
  return `sfxmedia://local?path=${encodeURIComponent(fp)}`;
}

export { filePathToMediaUrl };

class BrowserAudioEngine {
  private ctx: AudioContext | null = null;
  private bufferCache = new Map<string, AudioBuffer>();
  private peaksCache = new Map<string, number[]>();

  // Preview state
  private previewSource: AudioBufferSourceNode | null = null;
  private previewGain: GainNode | null = null;
  private previewStartedAt = 0;
  private previewOffset = 0;
  public previewPath: string | null = null;
  public previewDuration = 0;
  public isPreviewPlaying = false;
  public loopPreview = false;
  public previewVolume = 0.9;

  // Reference track state
  private refAudio: HTMLAudioElement | null = null;
  public refPath: string | null = null;
  public isRefPlaying = false;
  public refVolume = 0.6;

  // Stack state
  private stackSources: AudioBufferSourceNode[] = [];
  private stackStartedAt = 0;
  private stackFrom = 0;
  private stackDuration = 0;
  private lastLanes: MixLaneSpec[] = [];
  private lastMinDur = 0;
  public isStackPlaying = false;
  public loopStack = false;

  public onStateChange?: () => void;

  private getContext(): AudioContext {
    if (!this.ctx) {
      this.ctx = new AudioContext();
    }
    if (this.ctx.state === 'suspended') {
      this.ctx.resume().catch(() => {});
    }
    return this.ctx;
  }

  async decodeFile(filePath: string): Promise<AudioBuffer> {
    if (this.bufferCache.has(filePath)) {
      return this.bufferCache.get(filePath)!;
    }
    const bytes = await window.appAPI.readFileBuffer(filePath);
    const ab = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    const ctx = this.getContext();
    const audioBuf = await ctx.decodeAudioData(ab.slice(0));
    if (this.bufferCache.size > 32) {
      const firstKey = this.bufferCache.keys().next().value;
      if (firstKey) this.bufferCache.delete(firstKey);
    }
    this.bufferCache.set(filePath, audioBuf);
    return audioBuf;
  }

  async getPeaks(filePath: string, buckets = 140): Promise<number[]> {
    const key = `${filePath}|${buckets}`;
    if (this.peaksCache.has(key)) return this.peaksCache.get(key)!;
    try {
      const buf = await this.decodeFile(filePath);
      const ch0 = buf.getChannelData(0);
      const ch1 = buf.numberOfChannels > 1 ? buf.getChannelData(1) : null;
      const out = new Array<number>(buckets).fill(0);
      const step = Math.max(1, Math.floor(ch0.length / buckets));
      let maxVal = 0.0001;
      for (let b = 0; b < buckets; b++) {
        const start = b * step;
        const end = Math.min(ch0.length, start + step);
        const stride = Math.max(1, Math.floor((end - start) / 64));
        let pk = 0;
        for (let i = start; i < end; i += stride) {
          const v = ch1 ? 0.5 * (Math.abs(ch0[i]) + Math.abs(ch1[i])) : Math.abs(ch0[i]);
          if (v > pk) pk = v;
        }
        out[b] = pk;
        if (pk > maxVal) maxVal = pk;
      }
      const norm = out.map((v) => v / maxVal);
      this.peaksCache.set(key, norm);
      return norm;
    } catch {
      const flat = new Array<number>(buckets).fill(0.15);
      this.peaksCache.set(key, flat);
      return flat;
    }
  }

  async playPreview(filePath: string, fromFraction = 0): Promise<void> {
    this.stopPreview(false);
    try {
      const buf = await this.decodeFile(filePath);
      const ctx = this.getContext();
      const src = ctx.createBufferSource();
      src.buffer = buf;
      const gain = ctx.createGain();
      gain.gain.value = this.previewVolume;
      src.connect(gain);
      gain.connect(ctx.destination);

      const startSec = Math.max(0, Math.min(0.995, fromFraction)) * buf.duration;
      this.previewPath = filePath;
      this.previewDuration = buf.duration;
      this.previewOffset = startSec;
      this.previewStartedAt = ctx.currentTime;
      this.previewSource = src;
      this.previewGain = gain;
      this.isPreviewPlaying = true;

      src.onended = () => {
        if (this.previewSource === src) {
          if (this.loopPreview && this.previewPath) {
            this.playPreview(this.previewPath, 0);
          } else {
            this.isPreviewPlaying = false;
            this.previewSource = null;
            this.onStateChange?.();
          }
        }
      };

      src.start(0, startSec);
      this.onStateChange?.();
    } catch {
      this.isPreviewPlaying = false;
      this.onStateChange?.();
    }
  }

  stopPreview(notify = true): void {
    if (this.previewSource) {
      this.previewSource.onended = null;
      try {
        this.previewSource.stop();
      } catch {}
      this.previewSource = null;
    }
    this.isPreviewPlaying = false;
    if (notify) this.onStateChange?.();
  }

  togglePreview(filePath: string): void {
    if (this.isPreviewPlaying && this.previewPath === filePath) {
      this.stopPreview();
    } else {
      this.playPreview(filePath, 0);
    }
  }

  getPreviewProgress(): number {
    if (!this.isPreviewPlaying || !this.ctx || this.previewDuration <= 0) return 0;
    const elapsed = this.previewOffset + (this.ctx.currentTime - this.previewStartedAt);
    return Math.max(0, Math.min(1, elapsed / this.previewDuration));
  }

  // Reference track
  async loadAndAnalyzeReference(filePath: string): Promise<ReferenceAnalysis> {
    if (this.refAudio) {
      this.refAudio.pause();
      this.refAudio = null;
    }
    const audio = new Audio(filePathToMediaUrl(filePath));
    audio.loop = true;
    audio.volume = this.refVolume;
    this.refAudio = audio;
    this.refPath = filePath;
    audio.play().then(() => {
      this.isRefPlaying = true;
      this.onStateChange?.();
    }).catch(() => {});

    const buf = await this.decodeFile(filePath);
    const sr = buf.sampleRate;
    const factor = Math.max(1, Math.round(sr / 11025));
    const outRate = sr / factor;
    const maxFrames = Math.min(buf.length, Math.floor(120 * sr));
    const ch0 = buf.getChannelData(0);
    const ch1 = buf.numberOfChannels > 1 ? buf.getChannelData(1) : null;
    const mono = new Float32Array(Math.floor(maxFrames / factor));
    for (let i = 0, j = 0; j < mono.length && i < maxFrames; i += factor, j++) {
      mono[j] = ch1 ? 0.5 * (ch0[i] + ch1[i]) : ch0[i];
    }
    return analyzeMonoSamples(mono, outRate);
  }

  toggleReference(): void {
    if (!this.refAudio) return;
    if (this.isRefPlaying) {
      this.refAudio.pause();
      this.isRefPlaying = false;
    } else {
      this.refAudio.play().catch(() => {});
      this.isRefPlaying = true;
    }
    this.onStateChange?.();
  }

  setRefVolume(v: number): void {
    this.refVolume = v;
    if (this.refAudio) this.refAudio.volume = v;
  }

  clearReference(): void {
    if (this.refAudio) {
      this.refAudio.pause();
      this.refAudio = null;
    }
    this.refPath = null;
    this.isRefPlaying = false;
    this.onStateChange?.();
  }

  // Multi-track Stack playback
  async playStack(lanes: MixLaneSpec[], from = 0, minDuration = 0): Promise<void> {
    this.stopPreview(false);
    this.stopStack(false);
    if (lanes.length === 0 && minDuration <= 0) return;

    const ctx = this.getContext();
    const buffers = await Promise.all(
      lanes.map(async (l) => {
        try {
          return { lane: l, buf: await this.decodeFile(l.filePath) };
        } catch {
          return null;
        }
      })
    );

    const startAt = ctx.currentTime + 0.05;
    let maxEnd = minDuration;

    for (const entry of buffers) {
      if (!entry) continue;
      const { lane, buf } = entry;
      const playLen = lane.length && lane.length > 0 ? Math.min(lane.length, buf.duration) : buf.duration;
      const laneEnd = lane.offset + playLen;
      if (laneEnd > maxEnd) maxEnd = laneEnd;
      if (laneEnd <= from + 0.02) continue;

      const src = ctx.createBufferSource();
      src.buffer = buf;
      const gain = ctx.createGain();
      const vol = Math.max(0, Math.min(1.3, lane.volume));
      const fi = lane.fadeIn && lane.fadeIn > 0 ? Math.min(lane.fadeIn, playLen * 0.5) : 0;
      const fo = lane.fadeOut && lane.fadeOut > 0 ? Math.min(lane.fadeOut, playLen * 0.5) : 0;

      const rel = lane.offset - from;
      if (rel >= 0) {
        const t0 = startAt + rel;
        if (fi > 0.01) {
          gain.gain.setValueAtTime(0.0001, t0);
          gain.gain.linearRampToValueAtTime(vol, t0 + fi);
        } else {
          gain.gain.setValueAtTime(vol, t0);
        }
        if (fo > 0.01) {
          gain.gain.setValueAtTime(vol, t0 + playLen - fo);
          gain.gain.linearRampToValueAtTime(0.0001, t0 + playLen);
        }
        src.connect(gain);
        gain.connect(ctx.destination);
        src.start(t0, 0, playLen);
      } else {
        const into = -rel;
        const rem = playLen - into;
        if (rem <= 0.02) continue;
        gain.gain.setValueAtTime(vol, startAt);
        if (fo > 0.01 && rem > fo) {
          gain.gain.setValueAtTime(vol, startAt + rem - fo);
          gain.gain.linearRampToValueAtTime(0.0001, startAt + rem);
        }
        src.connect(gain);
        gain.connect(ctx.destination);
        src.start(startAt, into, rem);
      }
      this.stackSources.push(src);
    }

    this.lastLanes = lanes;
    this.lastMinDur = minDuration;
    this.stackStartedAt = startAt;
    this.stackFrom = from;
    this.stackDuration = maxEnd;
    this.isStackPlaying = true;
    this.onStateChange?.();
  }

  getStackTime(): number {
    if (!this.isStackPlaying || !this.ctx) return this.stackFrom;
    const t = this.stackFrom + Math.max(0, this.ctx.currentTime - this.stackStartedAt);
    if (t >= this.stackDuration + 0.05) {
      if (this.loopStack) {
        this.playStack(this.lastLanes, 0, this.lastMinDur);
        return 0;
      } else {
        this.stopStack();
        return 0;
      }
    }
    return t;
  }

  stopStack(notify = true): void {
    for (const s of this.stackSources) {
      try {
        s.stop();
      } catch {}
    }
    this.stackSources = [];
    this.isStackPlaying = false;
    if (notify) this.onStateChange?.();
  }

  stopAll(): void {
    this.stopPreview(false);
    this.stopStack(false);
    if (this.refAudio && this.isRefPlaying) {
      this.refAudio.pause();
      this.isRefPlaying = false;
    }
    this.onStateChange?.();
  }

  // Offline 24-bit / 48 kHz WAV Mix Renderer with Peak Limiter
  async renderMixToWavBytes(lanes: MixLaneSpec[], sampleRate = 48000): Promise<Uint8Array> {
    const decoded = await Promise.all(
      lanes.map(async (l) => ({ lane: l, buf: await this.decodeFile(l.filePath) }))
    );
    let totalSec = 0.5;
    for (const { lane, buf } of decoded) {
      const len = lane.length && lane.length > 0 ? Math.min(lane.length, buf.duration) : buf.duration;
      totalSec = Math.max(totalSec, lane.offset + len + 0.25);
    }
    const totalFrames = Math.max(1, Math.ceil(totalSec * sampleRate));
    const offline = new OfflineAudioContext(2, totalFrames, sampleRate);

    // Master Peak Limiter (identical purpose to kAudioUnitSubType_PeakLimiter on macOS)
    const limiter = offline.createDynamicsCompressor();
    limiter.threshold.value = -1.5;
    limiter.knee.value = 0;
    limiter.ratio.value = 20;
    limiter.attack.value = 0.002;
    limiter.release.value = 0.08;
    limiter.connect(offline.destination);

    for (const { lane, buf } of decoded) {
      const playLen = lane.length && lane.length > 0 ? Math.min(lane.length, buf.duration) : buf.duration;
      const src = offline.createBufferSource();
      src.buffer = buf;
      const gain = offline.createGain();
      const vol = Math.max(0, Math.min(1.3, lane.volume));
      const t0 = Math.max(0, lane.offset);
      const fi = lane.fadeIn && lane.fadeIn > 0 ? Math.min(lane.fadeIn, playLen * 0.5) : 0;
      const fo = lane.fadeOut && lane.fadeOut > 0 ? Math.min(lane.fadeOut, playLen * 0.5) : 0;

      if (fi > 0.01) {
        gain.gain.setValueAtTime(0.0001, t0);
        gain.gain.linearRampToValueAtTime(vol, t0 + fi);
      } else {
        gain.gain.setValueAtTime(vol, t0);
      }
      if (fo > 0.01) {
        gain.gain.setValueAtTime(vol, t0 + playLen - fo);
        gain.gain.linearRampToValueAtTime(0.0001, t0 + playLen);
      }
      src.connect(gain);
      gain.connect(limiter);
      src.start(t0, 0, playLen);
    }

    const rendered = await offline.startRendering();
    return encodeWav24Bit(rendered);
  }
}

function encodeWav24Bit(buffer: AudioBuffer): Uint8Array {
  const numChannels = 2;
  const sampleRate = buffer.sampleRate;
  const numFrames = buffer.length;
  const bytesPerSample = 3; // 24-bit PCM
  const dataSize = numFrames * numChannels * bytesPerSample;
  const out = new Uint8Array(44 + dataSize);
  const view = new DataView(out.buffer);

  const writeStr = (off: number, s: string) => {
    for (let i = 0; i < s.length; i++) out[off + i] = s.charCodeAt(i);
  };

  writeStr(0, 'RIFF');
  view.setUint32(4, 36 + dataSize, true);
  writeStr(8, 'WAVE');
  writeStr(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, numChannels, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * numChannels * bytesPerSample, true);
  view.setUint16(32, numChannels * bytesPerSample, true);
  view.setUint16(34, 24, true);
  writeStr(36, 'data');
  view.setUint32(40, dataSize, true);

  const L = buffer.getChannelData(0);
  const R = buffer.numberOfChannels > 1 ? buffer.getChannelData(1) : L;

  let ptr = 44;
  for (let i = 0; i < numFrames; i++) {
    for (const sample of [L[i], R[i]]) {
      const clamped = Math.max(-1, Math.min(1, sample));
      let intVal = Math.round(clamped * 8388607);
      if (intVal < 0) intVal += 16777216;
      out[ptr] = intVal & 0xff;
      out[ptr + 1] = (intVal >> 8) & 0xff;
      out[ptr + 2] = (intVal >> 16) & 0xff;
      ptr += 3;
    }
  }
  return out;
}

export const audioEngine = new BrowserAudioEngine();

// MARK: - Video Recognition Engine (HTML5 Video + Offscreen Canvas Cut/Motion/Flash/Filmstrip + Audio Envelope)

export async function analyzeVideoFile(
  filePath: string,
  onProgress?: (msg: string, prog: number) => void
): Promise<VideoAnalysis> {
  onProgress?.('Đang đọc thông số video…', 0.05);
  const fileName = filePath.split(/[/\\]/).pop() || 'video.mp4';
  const video = document.createElement('video');
  video.src = filePathToMediaUrl(filePath);
  video.muted = true;
  video.playsInline = true;
  video.preload = 'auto';

  await new Promise<void>((resolve, reject) => {
    video.onloadedmetadata = () => resolve();
    video.onerror = () => reject(new Error('Không thể giải mã định dạng video này.'));
  });

  const duration = Math.max(0.2, video.duration);
  const width = video.videoWidth || 1920;
  const height = video.videoHeight || 1080;
  const fps = 30;

  const seekTo = (t: number) =>
    new Promise<void>((resolve) => {
      const clamped = Math.max(0, Math.min(duration - 0.02, t));
      if (Math.abs(video.currentTime - clamped) < 0.005 && video.readyState >= 2) {
        resolve();
        return;
      }
      const done = () => {
        video.removeEventListener('seeked', done);
        resolve();
      };
      video.addEventListener('seeked', done);
      video.currentTime = clamped;
    });

  // 1. Dense frame sampling for Hard Cuts, Motion Peaks & Flashes
  onProgress?.('Đang quét khung hình, phát hiện điểm cắt & chuyển động…', 0.15);
  const cw = 160;
  const ch = 90;
  const canvas = document.createElement('canvas');
  canvas.width = cw;
  canvas.height = ch;
  const ctx = canvas.getContext('2d', { willReadFrequently: true })!;

  const sampleCount = Math.min(180, Math.max(24, Math.round(duration * 5)));
  const step = duration / sampleCount;

  interface Metric {
    time: number;
    histDiff: number;
    motion: number;
    luma: number;
    lumaDelta: number;
    edgeContrast: number;
  }

  const metrics: Metric[] = [];
  let prevHist: Float32Array | null = null;
  let prevGrid: Float32Array | null = null;
  let prevLuma: number | null = null;

  for (let s = 0; s < sampleCount; s++) {
    const t = Math.min(duration - 0.03, s * step);
    await seekTo(t);
    ctx.drawImage(video, 0, 0, cw, ch);
    const img = ctx.getImageData(0, 0, cw, ch).data;

    const hist = new Float32Array(48);
    const gxN = 16;
    const gyN = 9;
    const grid = new Float32Array(gxN * gyN);
    const gridCnt = new Uint16Array(gxN * gyN);
    let lumaSum = 0;
    let centerEdges = 0;
    let pxCount = 0;

    for (let y = 0; y < ch; y += 2) {
      const gy = Math.min(gyN - 1, Math.floor((y * gyN) / ch));
      for (let x = 0; x < cw; x += 2) {
        const idx = (y * cw + x) * 4;
        const r = img[idx];
        const g = img[idx + 1];
        const b = img[idx + 2];
        hist[r >> 4] += 1;
        hist[16 + (g >> 4)] += 1;
        hist[32 + (b >> 4)] += 1;

        const l = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
        const cell = gy * gxN + Math.min(gxN - 1, Math.floor((x * gxN) / cw));
        grid[cell] += l;
        gridCnt[cell] += 1;
        lumaSum += l;
        pxCount++;

        if (x > cw * 0.2 && x < cw * 0.8 && y > ch * 0.2 && y < ch * 0.8 && x + 2 < cw) {
          const r2 = img[idx + 8];
          const l2 = (0.299 * r2 + 0.587 * img[idx + 9] + 0.114 * img[idx + 10]) / 255;
          if (Math.abs(l - l2) > 0.35) centerEdges++;
        }
      }
    }

    for (let i = 0; i < 48; i++) hist[i] /= Math.max(1, pxCount);
    for (let i = 0; i < grid.length; i++) if (gridCnt[i] > 0) grid[i] /= gridCnt[i];
    const luma = lumaSum / Math.max(1, pxCount);

    let histDiff = 0;
    let motion = 0;
    let lumaDelta = 0;
    if (prevHist && prevGrid && prevLuma !== null) {
      for (let i = 0; i < 48; i++) histDiff += Math.abs(hist[i] - prevHist[i]);
      histDiff *= 0.5;
      for (let i = 0; i < grid.length; i++) motion += Math.abs(grid[i] - prevGrid[i]);
      motion /= grid.length;
      lumaDelta = luma - prevLuma;
    }

    prevHist = hist;
    prevGrid = grid;
    prevLuma = luma;
    metrics.push({ time: t, histDiff, motion, luma, lumaDelta, edgeContrast: centerEdges / Math.max(1, pxCount) });

    if (s % 25 === 0) {
      onProgress?.('Đang quét khung hình & phát hiện điểm cắt…', 0.15 + 0.35 * (s / sampleCount));
    }
  }

  // Detect visual events
  const events: VideoEvent[] = [];
  const uid = () => Math.random().toString(36).slice(2, 10);

  if (metrics.length >= 4) {
    const diffs = metrics.slice(1).map((m) => m.histDiff).sort((a, b) => a - b);
    const med = diffs[Math.floor(diffs.length / 2)];
    const devs = diffs.map((d) => Math.abs(d - med)).sort((a, b) => a - b);
    const mad = Math.max(0.025, devs[Math.floor(devs.length / 2)]);
    const cutThresh = Math.max(0.22, Math.min(0.5, med + 3.2 * mad));

    let lastCut = -5;
    const cutIdx = new Set<number>();
    for (let i = 1; i < metrics.length - 1; i++) {
      const m = metrics[i];
      if (m.time < 0.22 || m.time > duration - 0.15) continue;
      const peak = m.histDiff >= metrics[i - 1].histDiff && m.histDiff >= metrics[i + 1].histDiff;
      const jump = m.histDiff >= cutThresh || (m.motion > 0.25 && Math.abs(m.lumaDelta) > 0.24);
      if (peak && jump && m.time - lastCut >= 0.36) {
        const strength = Math.min(1, Math.max(0.3, (m.histDiff - med) / Math.max(0.2, 0.75 - med)));
        events.push({
          id: uid(),
          time: Math.round(m.time * 100) / 100,
          kind: 'cut',
          strength,
          detail: strength > 0.72 ? 'Cắt cảnh mạnh (đổi khung hình lớn)' : 'Chuyển cảnh (hard cut)',
        });
        lastCut = m.time;
        cutIdx.add(i);
      }
    }

    let lastFlash = -5;
    for (let i = 1; i < metrics.length; i++) {
      const m = metrics[i];
      if (Math.abs(m.lumaDelta) >= 0.24 && m.time - lastFlash >= 0.75 && !cutIdx.has(i)) {
        events.push({
          id: uid(),
          time: Math.round(m.time * 100) / 100,
          kind: 'flash',
          strength: Math.min(1, Math.abs(m.lumaDelta) * 2.2),
          detail: m.lumaDelta > 0 ? 'Chớp sáng mạnh trên khung hình' : 'Sập tối đột ngột (impact drop)',
        });
        lastFlash = m.time;
      }
    }

    const cleanMot = metrics.map((m, i) => (cutIdx.has(i) ? (i > 0 ? metrics[i - 1].motion : 0) : m.motion));
    const meanMot = cleanMot.reduce((a, b) => a + b, 0) / Math.max(1, cleanMot.length);
    const motThresh = Math.max(0.065, meanMot * 1.65);
    let lastMot = -5;
    for (let i = 1; i < cleanMot.length - 1; i++) {
      const v = cleanMot[i];
      const t = metrics[i].time;
      if (v >= motThresh && v >= cleanMot[i - 1] && v >= cleanMot[i + 1] && t - lastMot >= 1.25) {
        if (!events.some((e) => e.kind === 'cut' && Math.abs(e.time - t) < 0.28)) {
          events.push({
            id: uid(),
            time: Math.round(t * 100) / 100,
            kind: 'motionPeak',
            strength: Math.min(1, v * 5),
            detail: 'Chuyển động nhanh / lia máy mạnh',
          });
          lastMot = t;
        }
      }
    }
  }

  // 2. Filmstrip & Shot Thumbnails
  onProgress?.('Đang tạo dải phim (filmstrip) & phân tích cảnh quay…', 0.6);
  const thumbCanvas = document.createElement('canvas');
  thumbCanvas.width = 320;
  thumbCanvas.height = 180;
  const tCtx = thumbCanvas.getContext('2d')!;

  const stripCount = Math.min(16, Math.max(8, Math.round(duration / 2)));
  const filmstrip: VideoThumbnail[] = [];
  for (let i = 0; i < stripCount; i++) {
    const t = Math.min(duration - 0.04, ((i + 0.5) * duration) / stripCount);
    await seekTo(t);
    tCtx.drawImage(video, 0, 0, 320, 180);
    filmstrip.push({ id: uid(), time: t, dataUrl: thumbCanvas.toDataURL('image/jpeg', 0.6) });
  }

  const cutTimes = events.filter((e) => e.kind === 'cut').map((e) => e.time).sort((a, b) => a - b);
  const bounds = [0];
  for (const c of cutTimes) {
    if (c - bounds[bounds.length - 1] >= 0.45 && duration - c >= 0.35) bounds.push(c);
  }
  bounds.push(duration);

  const shots: VideoShot[] = [];
  const tagFreq = new Map<string, number>();

  for (let i = 0; i < Math.min(20, bounds.length - 1); i++) {
    const sStart = bounds[i];
    const sEnd = bounds[i + 1];
    const mid = (sStart + sEnd) * 0.5;
    const slice = metrics.filter((m) => m.time >= sStart && m.time <= sEnd);
    const avgMot = slice.length > 0 ? Math.min(1, (slice.reduce((a, b) => a + b.motion, 0) / slice.length) * 5.5) : 0.2;
    const avgLum = slice.length > 0 ? slice.reduce((a, b) => a + b.luma, 0) / slice.length : 0.45;
    const avgEdge = slice.length > 0 ? slice.reduce((a, b) => a + b.edgeContrast, 0) / slice.length : 0;

    const viTags: string[] = [];
    if (avgLum < 0.22) viTags.push('tối / ban đêm');
    else if (avgLum > 0.68) viTags.push('sáng rực');
    else viTags.push('ánh sáng vừa');

    if (avgMot > 0.55) viTags.push('hành động nhanh');
    else if (avgMot < 0.14) viTags.push('khung hình tĩnh');

    // High sharp contrast on low-motion dark/solid background at intro/outro -> Title/Logo card!
    if (avgEdge > 0.045 && avgMot < 0.16 && (sStart < duration * 0.2 || sEnd > duration * 0.78)) {
      viTags.push('tiêu đề / logo');
      if (!events.some((e) => e.kind === 'titleCard' && Math.abs(e.time - sStart) < 1.2)) {
        events.push({
          id: uid(),
          time: Math.round(sStart * 100) / 100,
          kind: 'titleCard',
          strength: 0.9,
          detail: 'Khung hình tiêu đề / Logo nổi bật',
        });
      }
    }

    viTags.forEach((tg) => tagFreq.set(tg, (tagFreq.get(tg) || 0) + 1));

    await seekTo(mid);
    tCtx.drawImage(video, 0, 0, 320, 180);
    const dataUrl = thumbCanvas.toDataURL('image/jpeg', 0.62);
    const jpegBase64 = dataUrl.split(',')[1] || '';

    shots.push({
      id: uid(),
      index: i + 1,
      start: sStart,
      end: sEnd,
      viTags,
      motion: avgMot,
      brightness: avgLum,
      summary: `Cảnh ${i + 1} (${formatTimePrecise(sStart)}–${formatTimePrecise(sEnd)}): ${viTags.join(', ')}`,
      keyframeTime: mid,
      jpegBase64,
    });
  }

  // 3. Original Video Audio Envelope & Key Detection
  onProgress?.('Đang phân tích sóng âm gốc của video…', 0.85);
  let hasAudio = false;
  let audioPeaks: number[] = [];
  let meanAudioRMS = 0;
  let detectedMusicKey = undefined;
  let detectedMusicBPM = undefined;

  try {
    const audioBuf = await audioEngine.decodeFile(filePath);
    if (audioBuf && audioBuf.length > 100) {
      const ch0 = audioBuf.getChannelData(0);
      const bucketN = 200;
      const bStep = Math.max(1, Math.floor(ch0.length / bucketN));
      const pks = new Array<number>(bucketN).fill(0);
      let maxP = 0;
      let sumSq = 0;
      let cnt = 0;
      for (let b = 0; b < bucketN; b++) {
        const st = b * bStep;
        const en = Math.min(ch0.length, st + bStep);
        let pk = 0;
        for (let k = st; k < en; k += 8) {
          const v = Math.abs(ch0[k]);
          if (v > pk) pk = v;
          sumSq += ch0[k] * ch0[k];
          cnt++;
        }
        pks[b] = pk;
        if (pk > maxP) maxP = pk;
      }
      meanAudioRMS = cnt > 0 ? Math.sqrt(sumSq / cnt) : 0;
      if (maxP > 0.002) {
        hasAudio = true;
        audioPeaks = pks.map((v) => v / maxP);
        if (meanAudioRMS > 0.01 && audioBuf.duration >= 3.5) {
          const factor = Math.max(1, Math.round(audioBuf.sampleRate / 11025));
          const maxS = Math.min(ch0.length, Math.floor(45 * audioBuf.sampleRate));
          const mono = new Float32Array(Math.floor(maxS / factor));
          for (let i = 0, j = 0; j < mono.length; i += factor, j++) mono[j] = ch0[i];
          const ana = analyzeMonoSamples(mono, audioBuf.sampleRate / factor);
          if (ana.confidence >= 0.24) detectedMusicKey = ana.key;
          if (ana.bpm) detectedMusicBPM = ana.bpm;
        }
      }
    }
  } catch {
    hasAudio = false;
  }

  events.sort((a, b) => a.time - b.time);
  const dominantViTags = Array.from(tagFreq.entries())
    .sort((a, b) => b[1] - a[1])
    .slice(0, 4)
    .map((x) => x[0]);

  const cutN = events.filter((e) => e.kind === 'cut').length;
  const motN = events.filter((e) => e.kind === 'motionPeak').length;
  const overviewParts = [`${shots.length} cảnh quay`, `${cutN} điểm cắt`];
  if (motN > 0) overviewParts.push(`${motN} chuyển động mạnh`);
  if (dominantViTags.length > 0) overviewParts.push(dominantViTags.slice(0, 2).join(', '));

  video.src = '';
  onProgress?.('Hoàn tất nhận dạng video!', 1.0);

  return {
    filePath,
    fileName,
    duration,
    width,
    height,
    fps,
    hasAudio,
    audioPeaks,
    meanAudioRMS,
    detectedMusicKey,
    detectedMusicBPM,
    events,
    shots,
    filmstrip,
    dominantViTags,
    overviewSummary: overviewParts.join(' · '),
  };
}
