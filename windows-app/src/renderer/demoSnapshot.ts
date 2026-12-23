import { Arrangement, SoundItem, StackLane, Tonality, VideoAnalysis, VideoThumbnail } from '../core/models';

function drawDemoFrame(w: number, h: number, shot: number, timeSec: number): string {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  const g = c.getContext('2d')!;

  if (shot === 1) {
    const grad = g.createLinearGradient(0, 0, 0, h);
    grad.addColorStop(0, '#070b1c');
    grad.addColorStop(1, '#121b36');
    g.fillStyle = grad;
    g.fillRect(0, 0, w, h);

    g.fillStyle = 'rgba(218, 228, 255, 0.85)';
    g.beginPath();
    g.arc(w * 0.76, h * 0.25, h * 0.08, 0, Math.PI * 2);
    g.fill();

    const cols = 14;
    for (let i = 0; i < cols; i++) {
      const bw = w / cols - 4;
      const bh = h * (0.28 + ((i * 37) % 10) * 0.042);
      const bx = i * (w / cols) + 2;
      const by = h - bh;
      g.fillStyle = '#0a0d16';
      g.fillRect(bx, by, bw, bh);
      g.fillStyle = 'rgba(237, 189, 107, 0.48)';
      for (let wy = by + 8; wy < h - 10; wy += 12) {
        for (let wx = bx + 6; wx < bx + bw - 6; wx += 10) {
          if ((wx + wy + i) % 3 !== 0) g.fillRect(wx, wy, 4, 6);
        }
      }
    }
  } else if (shot === 2) {
    const grad = g.createLinearGradient(0, 0, w, h);
    grad.addColorStop(0, '#12091c');
    grad.addColorStop(0.5, '#1f1030');
    grad.addColorStop(1, '#081b29');
    g.fillStyle = grad;
    g.fillRect(0, 0, w, h);

    for (let i = 0; i < 18; i++) {
      g.strokeStyle = i % 2 === 0 ? 'rgba(89, 209, 250, 0.72)' : 'rgba(237, 189, 107, 0.68)';
      g.lineWidth = 2 + (i % 3);
      const y = (h * (i + 1)) / 19;
      g.beginPath();
      g.moveTo(w * 0.08, y);
      g.lineTo(w * (0.55 + ((i * 19) % 40) * 0.01), y + (y - h / 2) * 0.25);
      g.stroke();
    }
  } else if (shot === 3) {
    const grad = g.createRadialGradient(w / 2, h / 2, 10, w / 2, h / 2, w * 0.6);
    grad.addColorStop(0, '#133848');
    grad.addColorStop(1, '#060c12');
    g.fillStyle = grad;
    g.fillRect(0, 0, w, h);

    for (let r = 1; r <= 5; r++) {
      g.strokeStyle = `rgba(89, 209, 250, ${0.55 - r * 0.08})`;
      g.lineWidth = 2;
      g.beginPath();
      g.arc(w / 2, h / 2, r * (h * 0.085), 0, Math.PI * 2);
      g.stroke();
    }
  } else {
    const grad = g.createRadialGradient(w / 2, h / 2, 10, w / 2, h / 2, w * 0.65);
    grad.addColorStop(0, '#2a2010');
    grad.addColorStop(1, '#09090c');
    g.fillStyle = grad;
    g.fillRect(0, 0, w, h);

    g.strokeStyle = 'rgba(237, 189, 107, 0.6)';
    g.lineWidth = 2;
    g.strokeRect(w * 0.18, h * 0.28, w * 0.64, h * 0.44);

    g.fillStyle = '#EDBD6B';
    g.font = `bold ${Math.round(h * 0.095)}px "Segoe UI", sans-serif`;
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    g.fillText('TONECUT', w / 2, h * 0.45);

    g.fillStyle = '#A7A7B3';
    g.font = `600 ${Math.round(h * 0.046)}px "Segoe UI", sans-serif`;
    g.fillText(`MULTIPLY SOUND 4000+ SFX · ${timeSec.toFixed(1)}s`, w / 2, h * 0.58);
  }

  return c.toDataURL('image/jpeg', 0.85);
}

export function buildSnapshotDemoState(): {
  items: SoundItem[];
  personalRoots: string[];
  analysis: VideoAnalysis;
  heroFrameUrl: string;
  stack: StackLane[];
  arrangement: Arrangement;
  syntheticPeaks: Map<string, number[]>;
} {
  const mkVariants = (stem: string) => {
    const out: Record<number, string> = {};
    for (let r = 0; r < 12; r++) out[r] = `C:\\MultiplySound_SFX\\${stem}_${r}.wav`;
    return out;
  };

  // Highlighted top items from the real Multiply Sound 12-Tone Library
  const featured: SoundItem[] = [
    {
      id: 'm3',
      name: 'Sonar Melodic Hit',
      rawName: 'Sonar Melodic Hit',
      pack: 'FILM SCORE SOUND PACK pt 2',
      categoryID: 'p2:Melodic Hits',
      category: 'Melodic Hits',
      order: 1,
      categoryOrder: 1,
      tonality: 'minor',
      isOneShot: true,
      variants: mkVariants('Sonar_Melodic_Hit'),
      duration: 4.2,
      sampleRate: 48000,
    },
    {
      id: 'm4',
      name: 'Melodic Riser — Fly Over',
      rawName: 'Melodic Riser — Fly Over',
      pack: 'FILM SCORE SOUND PACK pt 2',
      categoryID: 'p2:Melodic Risers',
      category: 'Melodic Risers',
      order: 2,
      categoryOrder: 2,
      tonality: 'minor',
      isOneShot: true,
      variants: mkVariants('Riser_Fly_Over'),
      duration: 3.8,
      sampleRate: 48000,
    },
    {
      id: 'm9',
      name: 'Swoosh Sonar Tonal Transition',
      rawName: 'Swoosh Sonar Tonal Transition',
      pack: 'FILM SCORE SOUND PACK pt 2',
      categoryID: 'p2:Melodic Transitions',
      category: 'Melodic Transitions',
      order: 3,
      categoryOrder: 3,
      tonality: 'unspecified',
      isOneShot: true,
      variants: mkVariants('Swoosh_Sonar_Transition'),
      duration: 2.6,
      sampleRate: 48000,
    },
    {
      id: 'm2',
      name: 'Sub Groove Story Loop 120bpm',
      rawName: 'Sub Groove Story Loop 120bpm',
      pack: 'Multiply Sound - Film Score Collection Vol 3',
      categoryID: 'p3:Story Loops',
      category: 'Story Loops',
      order: 4,
      categoryOrder: 1,
      tonality: 'both',
      bpm: 120,
      isOneShot: false,
      variants: mkVariants('Sub_Groove_120'),
      duration: 16.0,
      sampleRate: 48000,
    },
    {
      id: 'm1',
      name: 'Low Aerial Obsidian Drone',
      rawName: 'Low Aerial Obsidian Drone',
      pack: 'FILM SCORE SOUND PACK pt 1',
      categoryID: 'p1:Pads & Drones',
      category: 'Pads & Drones',
      order: 5,
      categoryOrder: 1,
      tonality: 'minor',
      isOneShot: false,
      variants: mkVariants('Low_Aerial_Drone'),
      duration: 32.0,
      sampleRate: 48000,
    },
    {
      id: 'm10',
      name: 'Felt Piano Warm Melody',
      rawName: 'Felt Piano Warm Melody',
      pack: 'FILM SCORE SOUND PACK pt 1',
      categoryID: 'p1:Riffs & Melodies',
      category: 'Riffs & Melodies',
      order: 6,
      categoryOrder: 2,
      tonality: 'unspecified',
      isOneShot: false,
      variants: mkVariants('Felt_Piano'),
      duration: 24.0,
      sampleRate: 48000,
    },
    {
      id: 'm11',
      name: 'Driving Electric Bass Pulse',
      rawName: 'Driving Electric Bass Pulse',
      pack: 'FILM SCORE SOUND PACK pt 1',
      categoryID: 'p1:Rhythms',
      category: 'Rhythms',
      order: 7,
      categoryOrder: 3,
      tonality: 'minor',
      bpm: 120,
      isOneShot: false,
      variants: mkVariants('Driving_Electric_Bass'),
      duration: 16.0,
      sampleRate: 48000,
    },
    {
      id: 'm12',
      name: 'Double Cello Chord Progression',
      rawName: 'Double Cello Chord Progression',
      pack: 'Multiply Sound - Film Score Collection Vol 3',
      categoryID: 'p3:Chord Progressions',
      category: 'Chord Progressions',
      order: 8,
      categoryOrder: 2,
      tonality: 'minor',
      bpm: 110,
      isOneShot: false,
      variants: mkVariants('Double_Cello_Prog'),
      duration: 20.0,
      sampleRate: 48000,
    },
    {
      id: 'm13',
      name: 'CHPTRS Piano Chord Swell',
      rawName: 'CHPTRS Piano Chord Swell',
      pack: 'Multiply Sound CHPTRS Film',
      categoryID: 'p4:CHPTRS Hits & Swells',
      category: 'CHPTRS Hits & Swells',
      order: 9,
      categoryOrder: 1,
      tonality: 'minor',
      isOneShot: true,
      variants: mkVariants('CHPTRS_Piano_Chord'),
      duration: 12.0,
      sampleRate: 48000,
    },
    {
      id: 'm14',
      name: 'Bass Moog Sub Impact',
      rawName: 'Bass Moog Sub Impact',
      pack: 'Multiply Sound - Film Score Collection Vol 3',
      categoryID: 'p3:Tonal Hits',
      category: 'Tonal Hits',
      order: 10,
      categoryOrder: 3,
      tonality: 'unspecified',
      isOneShot: true,
      variants: mkVariants('Bass_Moog_Impact'),
      duration: 8.5,
      sampleRate: 48000,
    },
    {
      id: 'm15',
      name: 'Cloud Light Ambient Pad',
      rawName: 'Cloud Light Ambient Pad',
      pack: 'Multiply Sound CHPTRS Film',
      categoryID: 'p4:Textures & Drones',
      category: 'Textures & Drones',
      order: 11,
      categoryOrder: 2,
      tonality: 'major',
      isOneShot: false,
      variants: mkVariants('Cloud_Light_Pad'),
      duration: 48.0,
      sampleRate: 48000,
    },
    {
      id: 'my:1',
      name: 'Hyper Whoosh Cut Transition',
      rawName: 'Hyper Whoosh Cut Transition',
      pack: 'Kho SFX Cá Nhân',
      categoryID: 'my:Whooshes & Booms',
      category: 'Whooshes & Booms',
      order: 12,
      categoryOrder: 1,
      tonality: 'atonal',
      isOneShot: true,
      variants: {},
      singlePath: 'D:\\KhoSFX\\Hyper_Whoosh_Cut.wav',
      duration: 2.0,
      sampleRate: 48000,
    },
    {
      id: 'my:2',
      name: 'Boom TRex Cinema Impact',
      rawName: 'Boom TRex Cinema Impact',
      pack: 'Kho SFX Cá Nhân',
      categoryID: 'my:Whooshes & Booms',
      category: 'Whooshes & Booms',
      order: 13,
      categoryOrder: 1,
      tonality: 'atonal',
      isOneShot: true,
      variants: {},
      singlePath: 'D:\\KhoSFX\\Boom_TRex_Impact.wav',
      duration: 3.4,
      sampleRate: 48000,
    },
    {
      id: 'my:3',
      name: 'Night City Rain Foley',
      rawName: 'Night City Rain Foley',
      pack: 'Multiply Sound CHPTRS Film',
      categoryID: 'p4:Foley & FX',
      category: 'Foley & FX',
      order: 14,
      categoryOrder: 3,
      tonality: 'atonal',
      isOneShot: false,
      variants: {},
      singlePath: 'C:\\MultiplySound_SFX\\Rain_Foley.wav',
      duration: 36.0,
      sampleRate: 48000,
    },
  ];

  // Populate full realistic Multiply Sound 12-tone pack counts (~356 multi-key sets -> 4,180+ tonal SFX files!)
  const packSpecs: Array<{
    pack: string;
    catID: string;
    cat: string;
    catOrder: number;
    count: number;
    tonal: Tonality;
    bpm?: number;
  }> = [
    { pack: 'FILM SCORE SOUND PACK pt 1', catID: 'p1:Pads & Drones', cat: 'Pads & Drones', catOrder: 1, count: 24, tonal: 'minor' },
    { pack: 'FILM SCORE SOUND PACK pt 1', catID: 'p1:Riffs & Melodies', cat: 'Riffs & Melodies', catOrder: 2, count: 26, tonal: 'major' },
    { pack: 'FILM SCORE SOUND PACK pt 1', catID: 'p1:Rhythms', cat: 'Rhythms', catOrder: 3, count: 24, tonal: 'minor', bpm: 120 },
    { pack: 'FILM SCORE SOUND PACK pt 1', catID: 'p1:Drums', cat: 'Drums', catOrder: 4, count: 32, tonal: 'unspecified', bpm: 120 },
    { pack: 'FILM SCORE SOUND PACK pt 2', catID: 'p2:Melodic Hits', cat: 'Melodic Hits', catOrder: 1, count: 28, tonal: 'minor' },
    { pack: 'FILM SCORE SOUND PACK pt 2', catID: 'p2:Melodic Risers', cat: 'Melodic Risers', catOrder: 2, count: 26, tonal: 'minor' },
    { pack: 'FILM SCORE SOUND PACK pt 2', catID: 'p2:Melodic Transitions', cat: 'Melodic Transitions', catOrder: 3, count: 22, tonal: 'unspecified' },
    { pack: 'FILM SCORE SOUND PACK pt 2', catID: 'p2:Clicks & Clocks', cat: 'Clicks & Clocks', catOrder: 4, count: 14, tonal: 'unspecified', bpm: 120 },
    { pack: 'Multiply Sound - Film Score Collection Vol 3', catID: 'p3:Story Loops', cat: 'Story Loops', catOrder: 1, count: 42, tonal: 'both', bpm: 120 },
    { pack: 'Multiply Sound - Film Score Collection Vol 3', catID: 'p3:Chord Progressions', cat: 'Chord Progressions', catOrder: 2, count: 22, tonal: 'minor' },
    { pack: 'Multiply Sound - Film Score Collection Vol 3', catID: 'p3:Tonal Hits', cat: 'Tonal Hits', catOrder: 3, count: 26, tonal: 'minor' },
    { pack: 'Multiply Sound CHPTRS Film', catID: 'p4:CHPTRS Hits & Swells', cat: 'CHPTRS Hits & Swells', catOrder: 1, count: 30, tonal: 'minor' },
    { pack: 'Multiply Sound CHPTRS Film', catID: 'p4:Textures & Drones', cat: 'Textures & Drones', catOrder: 2, count: 28, tonal: 'major' },
  ];

  const items: SoundItem[] = [...featured];
  let seq = 100;
  for (const sp of packSpecs) {
    for (let k = 1; k <= sp.count; k++) {
      seq++;
      items.push({
        id: `bg_${seq}`,
        name: `${sp.cat} ${k}`,
        rawName: `${sp.cat} ${k}`,
        pack: sp.pack,
        categoryID: sp.catID,
        category: sp.cat,
        order: seq,
        categoryOrder: sp.catOrder,
        tonality: sp.tonal,
        bpm: sp.bpm,
        isOneShot: sp.cat.includes('Hit') || sp.cat.includes('Riser') || sp.cat.includes('Transition'),
        variants: mkVariants(`${sp.cat}_${k}`),
        duration: 14.0,
        sampleRate: 48000,
      });
    }
  }

  const filmstrip: VideoThumbnail[] = [];
  for (let i = 0; i < 10; i++) {
    const t = i * 1.5 + 0.5;
    const shot = t < 3.8 ? 1 : t < 7.6 ? 2 : t < 11.8 ? 3 : 4;
    filmstrip.push({
      id: `ft_${i}`,
      time: t,
      dataUrl: drawDemoFrame(320, 180, shot, t),
    });
  }

  const heroFrameUrl = drawDemoFrame(960, 540, 1, 2.4);

  const audioPeaks = Array.from({ length: 160 }, (_, i) => {
    const beat = Math.abs(Math.sin(i * 0.36));
    const accent = Math.abs(i - 40) < 4 || Math.abs(i - 80) < 4 || Math.abs(i - 125) < 5 ? 0.96 : 0.35;
    return Math.min(1, 0.16 + beat * 0.45 + accent * 0.38);
  });

  const analysis: VideoAnalysis = {
    filePath: 'D:\\Projects\\Trailer_ToneCut_4K.mp4',
    fileName: 'Trailer_ToneCut_4K.mp4',
    duration: 15.0,
    width: 1920,
    height: 1080,
    fps: 30,
    hasAudio: true,
    audioPeaks,
    meanAudioRMS: 0.08,
    detectedMusicKey: { root: 9, mode: 'minor' },
    detectedMusicBPM: 120,
    events: [
      { id: 'ev1', time: 3.8, kind: 'cut', strength: 0.86, detail: 'Chuyển cảnh sang cao tốc Neon' },
      { id: 'ev2', time: 6.1, kind: 'motionPeak', strength: 0.78, detail: 'Lia máy tốc độ cao' },
      { id: 'ev3', time: 7.6, kind: 'cut', strength: 0.91, detail: 'Cắt cảnh mạnh vào tâm chấn' },
      { id: 'ev4', time: 11.8, kind: 'titleCard', strength: 0.96, detail: 'Hiện Logo ToneCut' },
      { id: 'ev5', time: 11.9, kind: 'flash', strength: 0.88, detail: 'Chớp sáng điểm chốt Logo' },
    ],
    shots: [
      { id: 'sh1', index: 1, start: 0, end: 3.8, viTags: ['ban đêm', 'đô thị'], motion: 0.25, brightness: 0.22, summary: 'Cảnh 1: Toàn cảnh thành phố đêm', keyframeTime: 1.9 },
      { id: 'sh2', index: 2, start: 3.8, end: 7.6, viTags: ['hành động nhanh', 'neon'], motion: 0.78, brightness: 0.44, summary: 'Cảnh 2: Cao tốc hành động', keyframeTime: 5.5 },
      { id: 'sh3', index: 3, start: 7.6, end: 11.8, viTags: ['căng thẳng', 'cao trào'], motion: 0.64, brightness: 0.36, summary: 'Cảnh 3: Cao trào dồn nhịp', keyframeTime: 9.7 },
      { id: 'sh4', index: 4, start: 11.8, end: 15.0, viTags: ['tiêu đề / logo'], motion: 0.1, brightness: 0.31, summary: 'Cảnh 4: Logo kết', keyframeTime: 13.2 },
    ],
    filmstrip,
    dominantViTags: ['ban đêm', 'hành động nhanh', 'tiêu đề / logo'],
    overviewSummary: '4 cảnh quay · 3 điểm cắt · 1 cảnh tiêu đề/logo',
  };

  const stack: StackLane[] = [
    {
      id: 'ln1',
      itemID: 'my:3',
      offset: 0,
      volume: 0.46,
      muted: false,
      length: 15.0,
      fadeIn: 1.2,
      fadeOut: 2.0,
      note: 'Rain Foley phủ không gian đêm đô thị xuyên suốt 4 cảnh.',
    },
    {
      id: 'ln2',
      itemID: 'm1',
      offset: 0,
      volume: 0.56,
      muted: false,
      length: 14.8,
      fadeIn: 1.5,
      fadeOut: 2.2,
      note: '[Multiply Sound 12 Tone] Low Aerial Drone tông Am giữ nền điện ảnh.',
    },
    {
      id: 'ln3',
      itemID: 'm9',
      offset: 2.85,
      volume: 0.82,
      muted: false,
      length: 2.2,
      fadeIn: 0.08,
      fadeOut: 0.5,
      note: '[Multiply Sound 12 Tone] Swoosh Sonar Transition (Am) lướt đúng vết cắt 0:03.8.',
    },
    {
      id: 'ln4',
      itemID: 'm2',
      offset: 3.8,
      volume: 0.76,
      muted: false,
      length: 8.0,
      fadeIn: 0.2,
      fadeOut: 0.8,
      note: '[Multiply Sound 12 Tone] Sub Groove Story Loop (Am · 120 BPM) đẩy nhịp Cảnh 2–3.',
    },
    {
      id: 'ln5',
      itemID: 'm4',
      offset: 8.0,
      volume: 0.85,
      muted: false,
      length: 3.8,
      fadeIn: 0.6,
      fadeOut: null,
      note: '[Multiply Sound 12 Tone] Melodic Riser — Fly Over (Am) dâng đỉnh trúng Logo 0:11.8.',
    },
    {
      id: 'ln6',
      itemID: 'm3',
      offset: 11.8,
      volume: 0.94,
      muted: false,
      length: 3.1,
      fadeIn: null,
      fadeOut: 1.0,
      note: '[Multiply Sound 12 Tone] Sonar Melodic Hit (Am) nổ đúng khung hình Logo ToneCut.',
    },
  ];

  const arrangement: Arrangement = {
    id: 'arr_demo',
    title: 'Bản phối từ Kho 4.000+ SFX 12 Tone Multiply Sound',
    summary: 'Đã rút 6 lớp Riser, Melodic Hit, Tonal Transition, Story Loop & Drone đúng tông A Minor (120 BPM) từ kho hơn 4.000+ SFX Multiply Sound khớp chuẩn từng khung hình.',
    key: { root: 9, mode: 'minor' },
    bpm: 120,
    duration: 15.0,
    sections: analysis.shots.map((s) => ({
      id: s.id,
      name: `Cảnh ${s.index}`,
      start: s.start,
      end: s.end,
      energy: Math.min(1, 0.3 + s.motion * 0.7),
      description: s.viTags.join(', '),
    })),
    lanes: stack,
    engine: 'ChatGPT Vision · gpt-5-mini',
    prompt: 'Nhấn mạnh whoosh chuyển cảnh và melodic hit đúng tông Am ở logo cuối',
  };

  const syntheticPeaks = new Map<string, number[]>();
  featured.forEach((it, idx) => {
    const arr = Array.from({ length: 140 }, (_, b) => {
      const x = b / 140;
      if (it.category.includes('Riser')) return Math.min(1, 0.08 + Math.pow(x, 2.2) * 0.92);
      if (it.isOneShot) return Math.min(1, Math.exp(-x * 4.0) * (0.78 + 0.22 * Math.sin(b * 1.7)) + 0.06);
      return Math.min(1, 0.28 + 0.45 * Math.abs(Math.sin(b * 0.28 + idx)) + 0.2 * Math.abs(Math.cos(b * 0.8)));
    });
    syntheticPeaks.set(it.id, arr);
  });

  return {
    items,
    personalRoots: ['D:\\KhoSFX\\Kho SFX Cá Nhân'],
    analysis,
    heroFrameUrl,
    stack,
    arrangement,
    syntheticPeaks,
  };
}
