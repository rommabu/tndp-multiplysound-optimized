import {
  Arrangement,
  ArrangementSection,
  availableRoots,
  effectiveLaneLength,
  formatTimePrecise,
  keyName,
  MusicalKey,
  parsePitchClass,
  PITCH_NAMES,
  pitchName,
  relativeKey,
  SoundItem,
  StackLane,
  TokenUsage,
  VideoAnalysis,
  VideoEvent,
  VideoSFXDensity,
  VideoSFXMode,
} from './models';

export type SoundRole =
  | 'pad'
  | 'melody'
  | 'rhythm'
  | 'drumLoop'
  | 'drumHit'
  | 'hit'
  | 'riser'
  | 'transition'
  | 'texture';

export function soundRoleOf(it: SoundItem): SoundRole {
  const c = it.category.toLowerCase();
  const s = (it.subcategory || '').toLowerCase();
  const n = it.name.toLowerCase();
  if (s.includes('foley') || c.includes('foley') || c.includes('ambien') || c.includes('chưa phân loại')) return 'texture';
  if (c.includes('boom') || s === 'booms') return 'drumHit';
  if (c.includes('whoosh')) return 'transition';
  if (c === 'music') {
    if (/(pad|drone|ambient|bed|chord|nền)/.test(n)) return 'pad';
    if (it.bpm && /(loop|pulse|arp|groove|beat|ostinato)/.test(n)) return 'rhythm';
    return 'melody';
  }
  if (s === 'fx') return n.includes('riser') ? 'riser' : 'transition';
  if (c.includes('hit')) return 'hit';
  if (c.includes('riser') || c.includes('swell')) {
    if (n.includes('swell') && !n.includes('riser')) return 'transition';
    return 'riser';
  }
  if (c.includes('transition')) return 'transition';
  if (c.includes('click') || c.includes('clock')) return 'texture';
  if (c.includes('drum')) return it.isOneShot ? 'drumHit' : 'drumLoop';
  if (c.includes('rhythm') || c.includes('story loop')) return 'rhythm';
  if (c.includes('pad') || c.includes('drone') || c.includes('texture') || c.includes('progression') || c.includes('chptrs')) return 'pad';
  if (c.includes('riff') || c.includes('melod')) return 'melody';

  if (n.includes('riser') || n.includes('uplifter')) return 'riser';
  if (/(whoosh|swoosh|swish|transition|swell)/.test(n)) return 'transition';
  if (/(boom|braam|explosion|slam)/.test(n)) return 'drumHit';
  if (/(hit|impact|stinger)/.test(n)) return 'hit';
  if (/(click|tick|clock|ambien|rain|wind)/.test(n)) return 'texture';
  if (/(pad|drone|atmos)/.test(n)) return 'pad';
  if (/(drum|taiko|perc)/.test(n)) return it.isOneShot ? 'drumHit' : 'drumLoop';
  if (it.bpm && /(loop|pulse|beat|rhythm)/.test(n)) return 'rhythm';
  return 'melody';
}

export function roleLabel(r: SoundRole): string {
  switch (r) {
    case 'pad': return 'pad/drone (sustained bed)';
    case 'melody': return 'melody/riff';
    case 'rhythm': return 'rhythmic tonal loop';
    case 'drumLoop': return 'drum loop';
    case 'drumHit': return 'drum one-shot';
    case 'hit': return 'melodic hit/impact';
    case 'riser': return 'riser (peak at END of file)';
    case 'transition': return 'transition swell/whoosh';
    case 'texture': return 'texture (clock/heartbeat/ambience)';
  }
}

const TAG_MAP: Array<[string, string[]]> = [
  ['piano', ['piano']], ['cello', ['cello', 'strings']], ['string', ['strings']], ['guitar', ['guitar']],
  ['synth', ['synth', 'electronic']], ['bass', ['bass', 'low']], ['sub', ['low', 'bass']], ['low', ['low', 'dark']],
  ['ghost', ['dark', 'eerie']], ['haunting', ['dark', 'eerie']], ['hollow', ['dark', 'eerie']],
  ['tension', ['tense', 'dark']], ['dusk', ['dark', 'calm']], ['cloud', ['airy', 'bright', 'calm']],
  ['dawn', ['bright', 'hopeful']], ['sunrise', ['bright', 'hopeful']], ['airy', ['airy', 'calm']],
  ['brass', ['epic', 'brass']], ['boom', ['epic', 'impact']], ['impact', ['impact']],
  ['war', ['epic', 'action', 'drums']], ['battle', ['epic', 'action']], ['tom', ['drums', 'epic']],
  ['clock', ['clock', 'time', 'tense']], ['tick', ['clock', 'time', 'tense']], ['heart', ['heartbeat', 'tense']],
  ['puls', ['pulse', 'action']], ['driving', ['action', 'pulse']], ['somber', ['sad', 'calm']],
  ['warm', ['calm', 'warm']], ['gentle', ['calm']], ['riser', ['rising']], ['whoosh', ['swell', 'action', 'rising']],
  ['braam', ['epic', 'impact', 'low', 'dark']], ['epic', ['epic']], ['trailer', ['epic', 'action']],
  ['action', ['action', 'pulse']], ['sad', ['sad', 'calm']], ['dark', ['dark', 'tense']],
  ['horror', ['dark', 'eerie', 'tense']], ['happy', ['bright', 'hopeful']], ['ambient', ['airy', 'calm', 'texture']],
  ['buồn', ['sad', 'calm']], ['kịch tính', ['tense', 'action']], ['hành động', ['action', 'pulse']],
  ['kinh dị', ['dark', 'eerie', 'tense']], ['lãng mạn', ['warm', 'hopeful']],
];

export function soundTagsOf(it: SoundItem): string[] {
  const blob = `${it.name} ${it.category} ${it.subcategory || ''}`.toLowerCase();
  const s = new Set<string>();
  for (const [kw, tags] of TAG_MAP) {
    if (blob.includes(kw)) tags.forEach((t) => s.add(t));
  }
  if (it.tonality === 'minor') s.add('dark');
  if (it.tonality === 'major') s.add('bright');
  return Array.from(s).sort();
}

export interface PromptIntent {
  duration: number;
  mode: 'major' | 'minor';
  bpm?: number;
  explicitKey?: MusicalKey;
  action: boolean;
  epic: boolean;
  tense: boolean;
  horror: boolean;
  sad: boolean;
  calm: boolean;
  happy: boolean;
  romantic: boolean;
  wantsQuietMiddle: boolean;
  wantsBuild: boolean;
  wantsLogoEnd: boolean;
  wantsClock: boolean;
  matched: string[];
}

export function parsePromptIntent(prompt: string): PromptIntent {
  const l = prompt.toLowerCase();
  let duration = 30;
  const secMatch = l.match(/(\d{1,3})\s*(giây|giay|sec|s\b)/);
  const minMatch = l.match(/(\d)\s*(phút|phut|min)/);
  if (secMatch) duration = Math.max(8, Math.min(180, parseInt(secMatch[1], 10)));
  else if (minMatch) duration = Math.max(15, Math.min(180, parseInt(minMatch[1], 10) * 60));

  const bpmM = l.match(/(\d{2,3})\s*bpm/);
  const bpm = bpmM ? parseInt(bpmM[1], 10) : undefined;

  const matched: string[] = [];
  const has = (words: string[], tag: string) => {
    if (words.some((w) => l.includes(w))) {
      matched.push(tag);
      return true;
    }
    return false;
  };

  const action = has(['hành động', 'action', 'rượt đuổi', 'tốc độ', 'thể thao', 'nhanh'], 'hành động');
  const epic = has(['hoành tráng', 'trailer', 'epic', 'hùng tráng', 'bùng nổ'], 'hoành tráng');
  const tense = has(['kịch tính', 'căng thẳng', 'hồi hộp', 'bí ẩn', 'suspense', 'gay cấn'], 'kịch tính');
  const horror = has(['kinh dị', 'rùng rợn', 'ma', 'ám ảnh', 'horror', 'u tối', 'u ám'], 'u ám');
  const sad = has(['buồn', 'sâu lắng', 'tâm trạng', 'cô đơn', 'sad'], 'buồn');
  const calm = has(['trầm lắng', 'nhẹ nhàng', 'êm', 'chill', 'calm', 'du lịch'], 'trầm lắng');
  const happy = has(['tươi sáng', 'vui', 'hy vọng', 'truyền cảm hứng', 'inspiring', 'phóng khoáng'], 'tươi sáng');
  const romantic = has(['lãng mạn', 'cưới', 'tình cảm', 'ấm áp', 'wedding'], 'lãng mạn');
  const wantsQuietMiddle = has(['khoảng trầm', 'trầm lắng ở giữa', 'khoảng lặng', 'chùng xuống', 'breakdown'], 'có đoạn lắng');
  const wantsBuild = has(['tăng dần', 'dồn dập', 'cao trào', 'bùng nổ', 'build'], 'cao trào');
  const wantsLogoEnd = has(['kết bằng', 'hiện logo', 'cú hit', 'jump-scare', 'outro'], 'kết bằng hit');
  const wantsClock = has(['đồng hồ', 'tích tắc', 'clock', 'tick', 'đếm ngược'], 'tích tắc');

  const mode: 'major' | 'minor' = (happy || romantic) && !horror && !tense && !sad ? 'major' : 'minor';
  return {
    duration,
    mode,
    bpm,
    action,
    epic,
    tense,
    horror,
    sad,
    calm,
    happy,
    romantic,
    wantsQuietMiddle,
    wantsBuild,
    wantsLogoEnd,
    wantsClock,
    matched,
  };
}

function uid(): string {
  return Math.random().toString(36).slice(2, 10) + Date.now().toString(36).slice(-4);
}

function isKeyCompatible(it: SoundItem, cueKey: MusicalKey): boolean {
  const roots = availableRoots(it);
  if (roots.length === 0 || it.tonality === 'atonal' || it.tonality === 'anyKey') return true;
  if (roots.length > 1) return true;
  const onlyRoot = roots[0];
  const targetRoot =
    (it.tonality === 'major' && cueKey.mode === 'minor') || (it.tonality === 'minor' && cueKey.mode === 'major')
      ? relativeKey(cueKey).root
      : cueKey.root;
  return onlyRoot === targetRoot;
}

// MARK: - Offline Music Composer

export function composeOfflineMusic(
  prompt: string,
  items: SoundItem[],
  opts: { duration?: number; forcedKey?: MusicalKey | null; forcedBPM?: number | null; preferAdded?: boolean }
): Arrangement {
  const intent = parsePromptIntent(prompt);
  const D = opts.duration ?? intent.duration;
  const mode = opts.forcedKey?.mode ?? intent.mode;

  let key: MusicalKey = opts.forcedKey || {
    root: mode === 'minor' ? [9, 2, 4, 0, 7][Math.floor(Math.random() * 5)] : [0, 2, 7, 5][Math.floor(Math.random() * 4)],
    mode,
  };

  if (!opts.forcedKey) {
    const votes = new Map<number, number>();
    for (const it of items) {
      const rts = availableRoots(it);
      if (rts.length === 1) {
        const r = rts[0];
        if ((it.tonality === 'minor' && mode === 'minor') || (it.tonality === 'major' && mode === 'major')) {
          votes.set(r, (votes.get(r) || 0) + 2);
        }
      }
    }
    if (votes.size > 0) {
      const best = Array.from(votes.entries()).sort((a, b) => b[1] - a[1])[0][0];
      key = { root: best, mode };
    }
  }

  const loopBPMs = Array.from(new Set(items.map((i) => i.bpm).filter((b): b is number => !!b))).sort((a, b) => a - b);
  const wantedBPM = opts.forcedBPM ?? intent.bpm ?? (intent.action || intent.epic || intent.wantsBuild ? 120 : intent.calm || intent.sad ? 90 : 110);
  const bpm = loopBPMs.length > 0
    ? loopBPMs.reduce((prev, curr) => (Math.abs(curr - wantedBPM) < Math.abs(prev - wantedBPM) ? curr : prev))
    : wantedBPM;

  const sections: ArrangementSection[] =
    D >= 20
      ? [
          { id: uid(), name: 'Mở màn', start: 0, end: Math.round(D * 0.25), energy: 0.35, description: 'Nền không gian mở đầu' },
          {
            id: uid(),
            name: intent.wantsQuietMiddle ? 'Trầm lắng' : 'Phát triển',
            start: Math.round(D * 0.25),
            end: Math.round(D * 0.55),
            energy: intent.wantsQuietMiddle ? 0.22 : 0.55,
            description: intent.wantsQuietMiddle ? 'Khoảng lắng cảm xúc trước cao trào' : 'Giai điệu & nhịp phát triển',
          },
          { id: uid(), name: 'Dồn dập', start: Math.round(D * 0.55), end: Math.round(D * 0.76), energy: 0.74, description: 'Nhịp & riser tăng tốc' },
          { id: uid(), name: 'Cao trào', start: Math.round(D * 0.76), end: D, energy: 0.96, description: 'Bùng nổ cao trào & điểm chốt' },
        ]
      : [
          { id: uid(), name: 'Mở đầu', start: 0, end: Math.round(D * 0.45), energy: 0.42, description: 'Thiết lập không khí' },
          { id: uid(), name: 'Cao trào', start: Math.round(D * 0.45), end: D, energy: 0.92, description: 'Đẩy nhịp & kết điểm nhấn' },
        ];

  const hasBoth = items.some((i) => i.id.startsWith('my:')) && items.some((i) => !i.id.startsWith('my:'));
  const used = new Set<string>();
  const lanes: StackLane[] = [];

  const preferTags = new Set<string>(
    intent.happy || intent.romantic
      ? ['bright', 'hopeful', 'warm', 'airy']
      : intent.horror
      ? ['dark', 'eerie', 'low', 'tense']
      : intent.action || intent.epic
      ? ['action', 'epic', 'pulse', 'drums', 'impact']
      : ['calm', 'piano', 'airy']
  );
  if (intent.wantsClock) preferTags.add('clock');

  function pick(roles: SoundRole[], maxDur?: number): SoundItem | null {
    let cands = items.filter(
      (it) => roles.includes(soundRoleOf(it)) && isKeyCompatible(it, key) && (!maxDur || it.duration <= maxDur + 0.2)
    );
    if (cands.length === 0 && maxDur) {
      cands = items.filter((it) => roles.includes(soundRoleOf(it)) && isKeyCompatible(it, key));
    }
    if (cands.length === 0) return null;
    const fresh = cands.filter((c) => !used.has(c.id));
    const pool = fresh.length > 0 ? fresh : cands;
    const scored = pool
      .map((it) => {
        const overlap = soundTagsOf(it).filter((t) => preferTags.has(t)).length;
        let sc = overlap * 2.1 + Math.random() * 1.4;
        if (opts.preferAdded !== false && hasBoth && it.id.startsWith('my:')) sc += 1.9;
        if (it.bpm && it.bpm === bpm) sc += 1.5;
        return { it, sc };
      })
      .sort((a, b) => b.sc - a.sc);
    const chosen = scored[0].it;
    used.add(chosen.id);
    return chosen;
  }

  function addLane(it: SoundItem, offset: number, length: number | null, volume: number, fi: number, fo: number, note: string) {
    if (offset >= D - 0.2) return;
    let eff = length ?? it.duration;
    if (offset + eff > D) {
      eff = D - offset;
      fo = Math.max(fo, Math.min(2.2, eff * 0.35));
    }
    if (eff < 0.25) return;
    const prefix = it.id.startsWith('my:') && !note.includes(it.pack) ? `[${it.pack}] ` : '';
    lanes.push({
      id: uid(),
      itemID: it.id,
      offset: Math.max(0, Math.round(offset * 100) / 100),
      volume,
      muted: false,
      length: eff < it.duration - 0.05 ? Math.round(eff * 100) / 100 : null,
      fadeIn: fi > 0 ? Math.min(fi, eff * 0.5) : null,
      fadeOut: fo > 0 ? Math.min(fo, eff * 0.5) : null,
      note: prefix + note,
    });
  }

  // 1. Pad bed
  const pad = pick(['pad', 'texture']);
  if (pad) {
    let t = 0;
    let first = true;
    while (t < D - 0.5) {
      const seg = Math.min(pad.duration, D - t);
      addLane(
        pad,
        t,
        seg < pad.duration ? seg : null,
        0.5,
        first ? Math.min(2.2, seg * 0.3) : 1.5,
        Math.min(2.5, seg * 0.35),
        first ? `Lớp nền (${pad.name}) phủ không gian toàn bài.` : `(nối tiếp) ${pad.name}`
      );
      first = false;
      if (pad.duration <= 2.5) break;
      t += Math.max(2, pad.duration - 2);
    }
  }

  // 2. Section layers
  sections.forEach((sec, idx) => {
    const segLen = sec.end - sec.start;
    if (sec.energy < 0.4) {
      const mel = pick(['melody']);
      if (mel) {
        addLane(mel, sec.start, Math.min(mel.duration, segLen + 1.2), 0.68, 0.6, 1.5, `${sec.name}: giai điệu ${mel.name} tạo chiều sâu cảm xúc.`);
      }
    } else if (sec.energy >= 0.7) {
      const rhy = pick(['rhythm', 'drumLoop']);
      if (rhy) {
        addLane(rhy, sec.start, Math.min(rhy.duration, segLen), 0.76, 0.3, 1.2, `${sec.name}: nhịp ${rhy.name} đẩy cao năng lượng.`);
      }
      if (sec.energy >= 0.88) {
        const drm = pick(['drumLoop', 'rhythm']);
        if (drm) {
          addLane(drm, sec.start, Math.min(drm.duration, segLen), 0.82, 0.2, 1.0, `${sec.name}: lớp trống dồn dập cho cao trào.`);
        }
      }
    } else {
      const mid = pick(['melody', 'rhythm']);
      if (mid) {
        addLane(mid, sec.start, Math.min(mid.duration, segLen), 0.68, 0.5, 1.3, `${sec.name}: lớp phát triển mạch nhạc.`);
      }
    }

    // Riser + Hit into high-energy sections
    if (idx > 0 && sec.energy >= 0.72) {
      const r = pick(['riser'], sec.start);
      if (r && sec.start >= r.duration) {
        addLane(r, sec.start - r.duration, null, 0.8, 0.8, 0, `Riser ${r.name} dâng đỉnh đúng điểm vào ${sec.name}.`);
      }
      const h = pick(['hit', 'drumHit'], 6);
      if (h) {
        addLane(h, sec.start, Math.min(h.duration, 4.5), 0.92, 0, 1.2, `${sec.name}: cú Hit ${h.name} mở màn cao trào.`);
      }
    } else if (idx > 0) {
      const tr = pick(['transition'], 5);
      if (tr) {
        addLane(tr, Math.max(0, sec.start - Math.min(1.0, tr.duration * 0.45)), Math.min(tr.duration, 3.5), 0.65, 0.1, 0.8, `Chuyển đoạn mượt sang ${sec.name}.`);
      }
    }
  });

  if (intent.wantsLogoEnd) {
    const endHit = pick(['hit', 'drumHit'], 5);
    if (endHit) {
      const pos = Math.max(0, D - Math.min(2.4, endHit.duration));
      addLane(endHit, pos, null, 0.95, 0, 0.8, `Cú chốt ${endHit.name} cuối bài để hiện Logo/Tiêu đề.`);
    }
  }

  // Ensure added library items are included when blending
  if (opts.preferAdded !== false && hasBoth && !lanes.some((l) => l.itemID.startsWith('my:'))) {
    const addedPool = items.filter((i) => i.id.startsWith('my:') && isKeyCompatible(i, key));
    const climax = sections[sections.length - 1];
    addedPool.slice(0, 2).forEach((cand, idx) => {
      const t = idx === 0 ? climax.start : Math.max(0, climax.start - Math.min(cand.duration, 2));
      addLane(cand, t, Math.min(cand.duration, 6), 0.78, 0.2, 1.0, `Điểm nhấn phối hợp từ kho riêng ${cand.pack}.`);
    });
  }

  lanes.sort((a, b) => a.offset - b.offset);

  return {
    id: uid(),
    title: `${intent.action ? 'Intro hành động' : intent.epic ? 'Trailer điện ảnh' : 'Bản phối'} – ${pitchName(key.root)}${key.mode === 'minor' ? 'm' : ''}`,
    summary: `Tông ${keyName(key)} · ${bpm} BPM · ${Math.round(D)} giây · ${lanes.length} lớp âm thanh.`,
    key,
    bpm,
    duration: D,
    sections,
    lanes,
    engine: 'Offline Composer',
    prompt,
  };
}

// MARK: - Video SFX Alignment & Offline Video Composer

export function alignVideoLayer(
  item: SoundItem,
  targetTime: number,
  alignment: string,
  requestedLength: number,
  videoDuration: number
): { offset: number; length: number | null; fadeIn: number | null; fadeOut: number | null } {
  const role = soundRoleOf(item);
  const effReq = requestedLength > 0.15 && requestedLength < item.duration - 0.05 ? requestedLength : item.duration;
  const a = alignment.toLowerCase();

  if (a === 'peak_at_end' || (a === 'auto' && role === 'riser')) {
    if (targetTime >= item.duration) {
      return { offset: Math.max(0, targetTime - item.duration), length: null, fadeIn: Math.min(1.2, item.duration * 0.25), fadeOut: null };
    }
    return { offset: 0, length: Math.min(item.duration, Math.max(0.8, targetTime)), fadeIn: 0.3, fadeOut: 0.25 };
  }
  if (a === 'center_on_cut' || (a === 'auto' && role === 'transition')) {
    const lead = Math.min(1.15, effReq * 0.45);
    const off = Math.max(0, targetTime - lead);
    return { offset: off, length: effReq < item.duration - 0.05 ? effReq : null, fadeIn: 0.08, fadeOut: Math.min(1.2, effReq * 0.35) };
  }
  if (a === 'hit_at_start' || (a === 'auto' && (role === 'hit' || role === 'drumHit'))) {
    const off = Math.max(0, Math.min(Math.max(0, videoDuration - 0.25), targetTime));
    return { offset: off, length: effReq < item.duration - 0.05 ? effReq : null, fadeIn: null, fadeOut: effReq < item.duration - 0.05 ? Math.min(1.2, effReq * 0.35) : null };
  }
  const off = Math.max(0, targetTime);
  return { offset: off, length: effReq < item.duration - 0.05 ? effReq : null, fadeIn: Math.min(1.5, effReq * 0.2), fadeOut: Math.min(2.0, effReq * 0.25) };
}

export function filterPoolForVideoMode(items: SoundItem[], mode: VideoSFXMode): SoundItem[] {
  if (mode === 'sfxOnly') {
    const sfx = items.filter((i) => ['hit', 'drumHit', 'riser', 'transition', 'texture'].includes(soundRoleOf(i)));
    return sfx.length >= 4 ? sfx : items;
  }
  if (mode === 'sfxAndAmbience') {
    const pool = items.filter((i) => ['hit', 'drumHit', 'riser', 'transition', 'texture', 'pad'].includes(soundRoleOf(i)));
    return pool.length >= 4 ? pool : items;
  }
  return items;
}

export function composeOfflineVideoSFX(
  analysis: VideoAnalysis,
  items: SoundItem[],
  mode: VideoSFXMode,
  density: VideoSFXDensity,
  hint: string,
  preferAdded = true
): Arrangement {
  const D = analysis.duration;
  const pool = filterPoolForVideoMode(items, mode);
  const avgLuma = analysis.shots.reduce((s, x) => s + x.brightness, 0) / Math.max(1, analysis.shots.length);
  const avgMotion = analysis.shots.reduce((s, x) => s + x.motion, 0) / Math.max(1, analysis.shots.length);
  const isDark = avgLuma < 0.38;
  const isAction = avgMotion > 0.36;

  const key: MusicalKey = analysis.detectedMusicKey || { root: isDark || isAction ? 9 : 0, mode: isDark || isAction ? 'minor' : 'major' };
  const bpm = analysis.detectedMusicBPM || (isAction ? 120 : 95);
  const hasBoth = pool.some((i) => i.id.startsWith('my:')) && pool.some((i) => !i.id.startsWith('my:'));
  const loudOrig = analysis.hasAudio && analysis.meanAudioRMS > 0.09;

  const used = new Set<string>();
  const lanes: StackLane[] = [];

  function pick(roles: SoundRole[], maxDur?: number): SoundItem | null {
    let cands = pool.filter((i) => roles.includes(soundRoleOf(i)) && isKeyCompatible(i, key) && (!maxDur || i.duration <= maxDur + 0.2));
    if (cands.length === 0 && maxDur) cands = pool.filter((i) => roles.includes(soundRoleOf(i)) && isKeyCompatible(i, key));
    if (cands.length === 0) return null;
    const fresh = cands.filter((c) => !used.has(c.id));
    const working = fresh.length > 0 ? fresh : cands;
    const ranked = working
      .map((it) => ({
        it,
        sc: (preferAdded && hasBoth && it.id.startsWith('my:') ? 2.0 : 0) + Math.random() * 1.5,
      }))
      .sort((a, b) => b.sc - a.sc);
    used.add(ranked[0].it.id);
    return ranked[0].it;
  }

  function placeAligned(it: SoundItem, targetTime: number, alignment: string, maxLen: number | undefined, vol: number, reason: string) {
    const al = alignVideoLayer(it, targetTime, alignment, maxLen ?? it.duration, D);
    if (al.offset >= D - 0.15) return;
    let eff = Math.min(al.length ?? it.duration, D - al.offset);
    if (maxLen) eff = Math.min(eff, maxLen);
    if (eff < 0.2) return;
    const prefix = it.id.startsWith('my:') && !reason.includes(it.pack) ? `[${it.pack}] ` : '';
    lanes.push({
      id: uid(),
      itemID: it.id,
      offset: Math.round(al.offset * 100) / 100,
      volume: vol,
      muted: false,
      length: eff < it.duration - 0.05 ? Math.round(eff * 100) / 100 : null,
      fadeIn: al.fadeIn ? Math.min(al.fadeIn, eff * 0.5) : null,
      fadeOut: al.fadeOut ? Math.min(al.fadeOut, eff * 0.5) : null,
      note: prefix + reason,
    });
  }

  if (mode === 'sfxAndAmbience' || mode === 'fullScoreAndSFX') {
    const bed = pick(['pad', 'texture']);
    if (bed) {
      placeAligned(bed, 0, 'bed', D, loudOrig ? 0.34 : 0.5, `Lớp không gian nền (${bed.name}) theo bối cảnh video.`);
    }
  }

  if (mode === 'fullScoreAndSFX') {
    for (const s of analysis.shots) {
      if (s.end - s.start >= 3.5) {
        const loop = s.motion >= 0.4 ? pick(['drumLoop', 'rhythm']) : pick(['melody']);
        if (loop) {
          placeAligned(loop, s.start, 'bed', s.end - s.start, loudOrig ? 0.42 : 0.65, `Lớp nhạc/nhịp theo năng lượng Cảnh ${s.index}.`);
        }
      }
    }
  }

  const maxEv = density === 'subtle' ? 6 : density === 'balanced' ? 12 : 20;
  const minSpace = density === 'cinematic' ? 0.65 : density === 'balanced' ? 1.1 : 1.7;
  const prio = (e: VideoEvent) =>
    (e.kind === 'titleCard' ? 3 : e.kind === 'flash' ? 2.5 : e.kind === 'cut' ? 1.8 : 1.5) + e.strength;

  const chosenEvents: VideoEvent[] = [];
  for (const ev of [...analysis.events].sort((a, b) => prio(b) - prio(a))) {
    if (chosenEvents.length >= maxEv) break;
    if (!chosenEvents.some((x) => Math.abs(x.time - ev.time) < minSpace)) chosenEvents.push(ev);
  }
  chosenEvents.sort((a, b) => a.time - b.time);

  if (chosenEvents.length === 0 && D >= 3) {
    chosenEvents.push({ id: uid(), time: Math.round(D * 0.5 * 10) / 10, kind: 'motionPeak', strength: 0.75, detail: 'Điểm nhấn giữa video' });
    chosenEvents.push({ id: uid(), time: Math.max(1, D - 1.5), kind: 'cut', strength: 0.85, detail: 'Điểm chốt cuối video' });
  }

  let risers = 0;
  const maxRisers = density === 'subtle' ? 1 : density === 'balanced' ? 2 : 4;

  for (const ev of chosenEvents) {
    if ((ev.kind === 'titleCard' || ev.kind === 'flash' || (ev.kind === 'cut' && ev.strength >= 0.72)) && risers < maxRisers && ev.time >= 1.5) {
      const r = pick(['riser'], Math.min(6, ev.time));
      if (r) {
        placeAligned(r, ev.time, 'peak_at_end', undefined, 0.78, `Riser dâng đỉnh trúng mốc ${formatTimePrecise(ev.time)} (${ev.detail}).`);
        risers++;
      }
    }
    if (ev.kind === 'titleCard' || ev.kind === 'flash') {
      const h = pick(['hit', 'drumHit'], 5.5);
      if (h) placeAligned(h, ev.time, 'hit_at_start', 4.0, 0.9, `Hit/Boom nhấn đúng khung hình tại ${formatTimePrecise(ev.time)}.`);
    } else {
      const tr = pick(['transition', 'drumHit', 'hit'], 4.5);
      if (tr) {
        const align = soundRoleOf(tr) === 'transition' ? 'center_on_cut' : 'hit_at_start';
        placeAligned(tr, ev.time, align, 3.2, 0.74, `SFX khớp chuyển cảnh/chuyển động tại ${formatTimePrecise(ev.time)}.`);
      }
    }
  }

  if (lanes.length === 0 && items.length > 0) {
    analysis.shots.slice(0, 3).forEach((s, i) => {
      placeAligned(items[i % items.length], s.start, 'bed', s.end - s.start, 0.65, `Lớp âm cho Cảnh ${s.index}.`);
    });
  }

  lanes.sort((a, b) => a.offset - b.offset);

  return {
    id: uid(),
    title: `SFX Video · ${analysis.fileName}`,
    summary: `Đã nhận dạng ${analysis.overviewSummary} và đặt ${lanes.length} lớp SFX khớp khung hình.`,
    key,
    bpm,
    duration: D,
    sections: analysis.shots.slice(0, 10).map((s) => ({
      id: s.id,
      name: `Cảnh ${s.index}`,
      start: s.start,
      end: s.end,
      energy: Math.max(0.2, Math.min(1, 0.25 + s.motion * 0.75)),
      description: s.viTags.join(', ') || 'Cảnh quay',
    })),
    lanes,
    engine: 'Offline Video AI',
    prompt: hint || `Phân tích video ${analysis.fileName}`,
  };
}

// MARK: - Cloud AI Catalog & JSON Prompts (ChatGPT · DeepSeek 4.1 Flash · Gemini)

function buildCatalog(items: SoundItem[], maxItems = 420): { json: string; map: Map<string, SoundItem> } {
  let pool = items;
  if (items.length > maxItems) {
    const added = items.filter((i) => i.id.startsWith('my:'));
    const mult = items.filter((i) => !i.id.startsWith('my:'));
    const addQuota = Math.min(added.length, Math.max(110, Math.floor(maxItems / 2)));
    const multQuota = Math.min(mult.length, maxItems - addQuota);
    pool = [...mult.slice(0, multQuota), ...added.slice(0, addQuota)];
  }
  const map = new Map<string, SoundItem>();
  const rows = pool.map((it, idx) => {
    const id = `s${idx + 1}`;
    map.set(id, it);
    const roots = availableRoots(it);
    const row: Record<string, unknown> = {
      id,
      name: it.name,
      pack: it.pack,
      source: it.id.startsWith('my:') ? 'user_added' : 'multiply',
      role: roleLabel(soundRoleOf(it)),
      tonality: it.tonality,
      duration: Math.round(it.duration * 10) / 10,
      tags: soundTagsOf(it),
    };
    if (roots.length === 1) {
      row.fixed_key = `${pitchName(roots[0])} ${it.tonality === 'minor' ? 'minor' : 'major'}`;
    }
    if (it.bpm) row.bpm = it.bpm;
    if (it.isOneShot) row.one_shot = true;
    return row;
  });
  return { json: JSON.stringify(rows), map };
}

function stripCodeFences(raw: string): string {
  let s = raw.trim();
  if (s.startsWith('```')) {
    const nl = s.indexOf('\n');
    if (nl !== -1) s = s.slice(nl + 1);
    const end = s.lastIndexOf('```');
    if (end !== -1) s = s.slice(0, end);
  }
  const b1 = s.indexOf('{');
  const b2 = s.lastIndexOf('}');
  if (b1 !== -1 && b2 > b1) s = s.slice(b1, b2 + 1);
  return s;
}

const MUSIC_SYSTEM_PROMPT = `You are an expert film-score arranger inside ToneCut. You build cinematic cues by LAYERING pre-recorded sounds from the user's libraries (both "multiply" multi-key packs and "user_added" custom folders).
Rules:
- Choose ONE cue key (key_root + key_mode) and bpm. Multi-key items automatically adapt to the cue key; atonal items fit any key; items with "fixed_key" must match the cue key (or relative major/minor).
- Risers peak at the VERY END of the file: place risers so start + duration == climax/hit start, and do not trim risers.
- Actively weave sounds from "source": "user_added" together with "source": "multiply" whenever both exist in the catalog!
- Use 6–14 layers. Write title, summary, section names/descriptions and layer reasons in vivid VIETNAMESE.
Return ONLY valid JSON:
{"title":"...","summary":"...","key_root":"A","key_mode":"minor","bpm":120,"duration":30,"sections":[{"name":"Mở màn","start":0,"end":10,"energy":0.4,"description":"..."}],"layers":[{"sound_id":"s1","start":0,"length":20,"volume":0.6,"fade_in":1.5,"fade_out":2.0,"reason":"..."}]}`;

const VIDEO_SYSTEM_PROMPT = `You are an award-winning film sound designer inside ToneCut. Analyze the video shots, keyframes, and exact cut/motion/flash/title timestamps, and place frame-accurate SFX layers.
Alignment rules for each layer:
- "hit_at_start": Hits, Booms, Clicks start RIGHT ON target_time.
- "peak_at_end": Risers end RIGHT ON target_time (app computes offset = target_time - duration).
- "center_on_cut": Whooshes, Transitions sweep across target_time.
- "bed": Ambience, Drones, Music start at target_time for length seconds.
Actively blend "user_added" and "multiply" packs when both exist. Write title, summary, sections, and reasons in vivid VIETNAMESE citing exact timestamps.
Return ONLY valid JSON:
{"title":"...","summary":"...","key_root":"A","key_mode":"minor","bpm":120,"sections":[{"name":"Cảnh 1","start":0,"end":4.0,"energy":0.4,"description":"..."}],"layers":[{"sound_id":"s1","target_time":4.0,"alignment":"center_on_cut","length":2.0,"volume":0.75,"fade_in":0.1,"fade_out":0.5,"reason":"..."}]}`;

export function normalizeDeepSeekKey(raw: string, baseURL = ''): string {
  const s = raw.trim().replace(/^["'`]|["'`]$/g, '').replace(/^bearer\s+/i, '').trim();
  const m = s.match(/sk-[A-Za-z0-9_-]{20,}/);
  if (m) return m[0];
  const isOfficial = !baseURL.trim() || baseURL.toLowerCase().includes('api.deepseek.com');
  if (isOfficial && /^[0-9a-fA-F]{32}$/.test(s)) return `sk-${s.toLowerCase()}`;
  return s;
}

export function normalizeOpenAIKey(raw: string): string {
  const s = raw.trim().replace(/^["'`]|["'`]$/g, '').replace(/^bearer\s+/i, '').trim();
  for (const re of [/sk-proj-[A-Za-z0-9_-]{20,}/, /sk-svcacct-[A-Za-z0-9_-]{20,}/, /sk-[A-Za-z0-9_-]{20,}/]) {
    const m = s.match(re);
    if (m) return m[0];
  }
  return s;
}

export async function callOpenAIChat(opts: {
  apiKey: string;
  model: string;
  baseURL?: string;
  system: string;
  userText: string;
  visionImages?: Array<{ label: string; base64: string }>;
}): Promise<{ text: string; usage?: TokenUsage }> {
  const key = normalizeOpenAIKey(opts.apiKey);
  let base = (opts.baseURL || '').trim() || (key.startsWith('sk-or-') ? 'https://openrouter.ai/api/v1' : 'https://api.openai.com/v1');
  base = base.replace(/\/+$/, '').replace(/\/chat\/completions$/i, '');
  if (base.toLowerCase() === 'https://api.openai.com') base += '/v1';

  const shortModel = opts.model.toLowerCase().split('/').pop() || '';
  const isReasoning = /^(o1|o3|o4|gpt-5|gpt-6)/.test(shortModel);

  const userContent: unknown =
    opts.visionImages && opts.visionImages.length > 0
      ? [
          { type: 'text', text: 'VIDEO KEYFRAMES:' },
          ...opts.visionImages.flatMap((img) => [
            { type: 'text', text: img.label },
            { type: 'image_url', image_url: { url: `data:image/jpeg;base64,${img.base64}`, detail: 'low' } },
          ]),
          { type: 'text', text: opts.userText },
        ]
      : opts.userText;

  const makeBody = (compatFallback: boolean) => {
    const b: Record<string, unknown> = {
      model: opts.model,
      messages: [
        { role: isReasoning && !compatFallback ? 'developer' : 'system', content: opts.system },
        { role: 'user', content: compatFallback ? opts.userText : userContent },
      ],
    };
    if (!compatFallback) {
      b.response_format = { type: 'json_object' };
      b.max_completion_tokens = isReasoning ? 16384 : 8192;
      if (isReasoning) b.reasoning_effort = 'low';
      else b.temperature = 0.85;
    } else {
      b.max_tokens = 8192;
    }
    return b;
  };

  let resp = await fetch(`${base}/chat/completions`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(makeBody(false)),
  });
  if (resp.status === 400 || resp.status === 422) {
    resp = await fetch(`${base}/chat/completions`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(makeBody(true)),
    });
  }
  const json = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(json?.error?.message || `OpenAI HTTP ${resp.status}`);
  }
  const text = json?.choices?.[0]?.message?.content || '';
  if (!text.trim()) throw new Error('Phản hồi ChatGPT rỗng');
  const u = json?.usage;
  return {
    text,
    usage: u ? { prompt: u.prompt_tokens || 0, output: u.completion_tokens || 0, total: u.total_tokens || 0 } : undefined,
  };
}

export async function callDeepSeekChat(opts: {
  apiKey: string;
  model: string;
  baseURL?: string;
  thinking?: boolean;
  system: string;
  userText: string;
}): Promise<{ text: string; usage?: TokenUsage }> {
  const key = normalizeDeepSeekKey(opts.apiKey, opts.baseURL);
  let base = (opts.baseURL || '').trim() || (key.startsWith('sk-or-') ? 'https://openrouter.ai/api/v1' : 'https://api.deepseek.com');
  base = base.replace(/\/+$/, '').replace(/\/(v1\/)?chat\/completions$/i, '');

  const isV4 = opts.model.toLowerCase().includes('flash') || opts.model.toLowerCase().includes('v4');
  const body: Record<string, unknown> = {
    model: opts.model,
    messages: [
      { role: 'system', content: opts.system },
      { role: 'user', content: opts.userText },
    ],
    response_format: { type: 'json_object' },
    max_tokens: isV4 ? 16384 : 8192,
  };
  if (isV4) body.thinking = { type: opts.thinking ? 'enabled' : 'disabled' };
  if (!opts.thinking && !opts.model.includes('reasoner')) body.temperature = 0.9;

  let resp = await fetch(`${base}/chat/completions`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  if (resp.status === 404 && !base.endsWith('/v1')) {
    resp = await fetch(`${base}/v1/chat/completions`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
  }
  if (resp.status === 400 || resp.status === 422) {
    delete body.thinking;
    delete body.response_format;
    resp = await fetch(`${base}/chat/completions`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
  }
  const json = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(json?.error?.message || `DeepSeek HTTP ${resp.status}`);
  }
  const text = json?.choices?.[0]?.message?.content || '';
  if (!text.trim()) throw new Error('Phản hồi DeepSeek rỗng');
  const u = json?.usage;
  return {
    text,
    usage: u ? { prompt: u.prompt_tokens || 0, output: u.completion_tokens || 0, total: u.total_tokens || 0 } : undefined,
  };
}

export async function callGeminiChat(opts: {
  apiKey: string;
  model: string;
  system: string;
  userText: string;
  visionImages?: Array<{ label: string; base64: string }>;
}): Promise<{ text: string; usage?: TokenUsage }> {
  const key = opts.apiKey.trim();
  const model = opts.model || 'gemini-2.5-flash';
  const parts: Array<Record<string, unknown>> = [];
  if (opts.visionImages && opts.visionImages.length > 0) {
    for (const img of opts.visionImages) {
      parts.push({ text: img.label });
      parts.push({ inlineData: { mimeType: 'image/jpeg', data: img.base64 } });
    }
  }
  parts.push({ text: opts.userText });

  const resp = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(key)}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: opts.system }] },
        contents: [{ role: 'user', parts }],
        generationConfig: { temperature: 0.9, responseMimeType: 'application/json' },
      }),
    }
  );
  const json = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    throw new Error(json?.error?.message || `Gemini HTTP ${resp.status}`);
  }
  const candParts: Array<{ text?: string; thought?: boolean }> = json?.candidates?.[0]?.content?.parts || [];
  const text = candParts
    .filter((p) => !p.thought)
    .map((p) => p.text || '')
    .join('');
  if (!text.trim()) throw new Error('Phản hồi Gemini rỗng');
  const u = json?.usageMetadata;
  return {
    text,
    usage: u
      ? {
          prompt: u.promptTokenCount || 0,
          output: u.candidatesTokenCount || 0,
          total: u.totalTokenCount || 0,
        }
      : undefined,
  };
}

export async function composeCloudMusic(opts: {
  provider: 'openai' | 'deepseek' | 'gemini';
  apiKey: string;
  model: string;
  baseURL?: string;
  thinking?: boolean;
  prompt: string;
  duration: number;
  forcedKey?: MusicalKey | null;
  forcedBPM?: number | null;
  preferAdded: boolean;
  systemAppend?: string;
  items: SoundItem[];
}): Promise<Arrangement> {
  const { json: catJSON, map } = buildCatalog(opts.items);
  const addedPacks = Array.from(new Set(opts.items.filter((i) => i.id.startsWith('my:')).map((i) => i.pack)));
  const hasMult = opts.items.some((i) => !i.id.startsWith('my:'));

  let constraints = `Target duration: ${Math.round(opts.duration)} seconds.`;
  if (opts.forcedKey) constraints += ` Key MUST be ${pitchName(opts.forcedKey.root)} ${opts.forcedKey.mode}.`;
  if (opts.forcedBPM) constraints += ` BPM MUST be ${opts.forcedBPM}.`;
  if (addedPacks.length > 0 && hasMult && opts.preferAdded) {
    constraints += ` MULTI-LIBRARY BLEND (MANDATORY): Weave 2–5 layers from user_added packs [${addedPacks.join(', ')}] together with multiply packs!`;
  }

  const userText = `USER DESCRIPTION:\n"""${opts.prompt}"""\n\nCONSTRAINTS: ${constraints}\n\nSOUND CATALOG (JSON):\n${catJSON}`;
  const system = opts.systemAppend ? `${MUSIC_SYSTEM_PROMPT}\n\n${opts.systemAppend}` : MUSIC_SYSTEM_PROMPT;

  const res =
    opts.provider === 'openai'
      ? await callOpenAIChat({ apiKey: opts.apiKey, model: opts.model, baseURL: opts.baseURL, system, userText })
      : opts.provider === 'deepseek'
      ? await callDeepSeekChat({ apiKey: opts.apiKey, model: opts.model, baseURL: opts.baseURL, thinking: opts.thinking, system, userText })
      : await callGeminiChat({ apiKey: opts.apiKey, model: opts.model, system, userText });

  const plan = JSON.parse(stripCodeFences(res.text));
  const root = parsePitchClass(String(plan.key_root || 'A')) ?? 9;
  const key: MusicalKey = opts.forcedKey || {
    root,
    mode: String(plan.key_mode || 'minor').toLowerCase().startsWith('maj') ? 'major' : 'minor',
  };
  const bpm = opts.forcedBPM || Number(plan.bpm) || 120;
  const D = opts.duration;

  const lanes: StackLane[] = [];
  for (const l of plan.layers || []) {
    const it = map.get(String(l.sound_id || l.id || ''));
    if (!it) continue;
    const start = Math.max(0, Number(l.start ?? l.offset ?? 0));
    if (start >= D - 0.2) continue;
    let eff = Number(l.length ?? it.duration) || it.duration;
    eff = Math.min(eff, it.duration, D - start);
    if (eff < 0.25) continue;
    lanes.push({
      id: uid(),
      itemID: it.id,
      offset: Math.round(start * 100) / 100,
      volume: Math.max(0.1, Math.min(1.15, Number(l.volume ?? 0.75))),
      muted: false,
      length: eff < it.duration - 0.05 ? Math.round(eff * 100) / 100 : null,
      fadeIn: Number(l.fade_in) > 0 ? Math.min(Number(l.fade_in), eff * 0.5) : null,
      fadeOut: Number(l.fade_out) > 0 ? Math.min(Number(l.fade_out), eff * 0.5) : null,
      note: String(l.reason || l.note || ''),
    });
  }
  if (lanes.length === 0) throw new Error('AI không trả về lớp âm thanh hợp lệ');
  lanes.sort((a, b) => a.offset - b.offset);

  const enginePrefix = opts.provider === 'openai' ? 'ChatGPT' : opts.provider === 'deepseek' ? 'DeepSeek' : 'Gemini';
  return {
    id: uid(),
    title: String(plan.title || 'Bản phối AI'),
    summary: String(plan.summary || ''),
    key,
    bpm,
    duration: D,
    sections: (plan.sections || []).map((s: Record<string, unknown>) => ({
      id: uid(),
      name: String(s.name || 'Đoạn'),
      start: Math.max(0, Number(s.start || 0)),
      end: Math.min(D, Number(s.end || D)),
      energy: Math.max(0, Math.min(1, Number(s.energy ?? 0.5))),
      description: String(s.description || ''),
    })),
    lanes,
    engine: `${enginePrefix} · ${opts.model}`,
    prompt: opts.prompt,
    tokenUsage: res.usage,
  };
}

export async function composeCloudVideoSFX(opts: {
  provider: 'openai' | 'deepseek' | 'gemini';
  apiKey: string;
  model: string;
  baseURL?: string;
  thinking?: boolean;
  analysis: VideoAnalysis;
  mode: VideoSFXMode;
  density: VideoSFXDensity;
  hint: string;
  preferAdded: boolean;
  systemAppend?: string;
  items: SoundItem[];
}): Promise<Arrangement> {
  const pool = filterPoolForVideoMode(opts.items, opts.mode);
  const { json: catJSON, map } = buildCatalog(pool);
  const a = opts.analysis;

  const reportLines: string[] = [
    `VIDEO: "${a.fileName}" | DURATION: ${a.duration.toFixed(2)}s | ${a.width}x${a.height} @ ${a.fps.toFixed(1)}fps`,
    `MODE: ${opts.mode} | DENSITY: ${opts.density}`,
    `SHOTS (${a.shots.length}):`,
    ...a.shots.map(
      (s) => `- Shot #${s.index} [${s.start.toFixed(2)}s -> ${s.end.toFixed(2)}s]: tags=[${s.viTags.join(', ')}] motion=${Math.round(s.motion * 100)}% luma=${Math.round(s.brightness * 100)}%`
    ),
    `DETECTED SYNC EVENTS (${a.events.length}):`,
    ...a.events.slice(0, 32).map((e) => `- t=${e.time.toFixed(2)}s | ${e.kind} | strength=${Math.round(e.strength * 100)}% | ${e.detail}`),
  ];
  if (opts.hint.trim()) reportLines.push(`USER HINT: """${opts.hint.trim()}"""`);
  reportLines.push(`\nSOUND CATALOG (JSON):\n${catJSON}`);

  const visionImages = a.shots
    .filter((s) => !!s.jpegBase64)
    .slice(0, 8)
    .map((s) => ({
      label: `[Shot #${s.index} at t=${s.keyframeTime.toFixed(2)}s]`,
      base64: s.jpegBase64!,
    }));

  const system = opts.systemAppend ? `${VIDEO_SYSTEM_PROMPT}\n\n${opts.systemAppend}` : VIDEO_SYSTEM_PROMPT;
  const userText = reportLines.join('\n');

  const res =
    opts.provider === 'openai'
      ? await callOpenAIChat({ apiKey: opts.apiKey, model: opts.model, baseURL: opts.baseURL, system, userText, visionImages })
      : opts.provider === 'deepseek'
      ? await callDeepSeekChat({ apiKey: opts.apiKey, model: opts.model, baseURL: opts.baseURL, thinking: opts.thinking, system, userText })
      : await callGeminiChat({ apiKey: opts.apiKey, model: opts.model, system, userText, visionImages });

  const plan = JSON.parse(stripCodeFences(res.text));
  const root = parsePitchClass(String(plan.key_root || 'A')) ?? (a.detectedMusicKey?.root ?? 9);
  const key: MusicalKey = {
    root,
    mode: String(plan.key_mode || 'minor').toLowerCase().startsWith('maj') ? 'major' : 'minor',
  };
  const bpm = Number(plan.bpm) || a.detectedMusicBPM || 120;
  const D = a.duration;

  const lanes: StackLane[] = [];
  for (const l of plan.layers || []) {
    const it = map.get(String(l.sound_id || l.id || ''));
    if (!it) continue;
    const al = alignVideoLayer(
      it,
      Number(l.target_time ?? l.start ?? 0),
      String(l.alignment || 'auto'),
      Number(l.length ?? it.duration),
      D
    );
    if (al.offset >= D - 0.15) continue;
    const eff = Math.min(al.length ?? it.duration, D - al.offset);
    if (eff < 0.2) continue;
    lanes.push({
      id: uid(),
      itemID: it.id,
      offset: Math.round(al.offset * 100) / 100,
      volume: Math.max(0.08, Math.min(1.15, Number(l.volume ?? 0.78))),
      muted: false,
      length: eff < it.duration - 0.05 ? Math.round(eff * 100) / 100 : null,
      fadeIn: Number(l.fade_in) > 0 ? Number(l.fade_in) : al.fadeIn,
      fadeOut: Number(l.fade_out) > 0 ? Number(l.fade_out) : al.fadeOut,
      note: String(l.reason || l.note || ''),
    });
  }
  if (lanes.length === 0) throw new Error('AI không trả về lớp SFX hợp lệ');
  lanes.sort((a, b) => a.offset - b.offset);

  const enginePrefix =
    opts.provider === 'openai'
      ? visionImages.length > 0
        ? 'ChatGPT Vision'
        : 'ChatGPT'
      : opts.provider === 'deepseek'
      ? 'DeepSeek'
      : 'Gemini Vision';

  return {
    id: uid(),
    title: String(plan.title || `SFX Video · ${a.fileName}`),
    summary: String(plan.summary || ''),
    key,
    bpm,
    duration: D,
    sections: (plan.sections || []).map((s: Record<string, unknown>) => ({
      id: uid(),
      name: String(s.name || 'Cảnh'),
      start: Math.max(0, Number(s.start || 0)),
      end: Math.min(D, Number(s.end || D)),
      energy: Math.max(0, Math.min(1, Number(s.energy ?? 0.5))),
      description: String(s.description || ''),
    })),
    lanes,
    engine: `${enginePrefix} · ${opts.model}`,
    prompt: opts.hint || a.fileName,
    tokenUsage: res.usage,
  };
}

export { PITCH_NAMES, effectiveLaneLength };
