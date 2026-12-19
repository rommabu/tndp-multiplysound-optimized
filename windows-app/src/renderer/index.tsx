import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import {
  AIEngine,
  anyPath,
  Arrangement,
  availableRoots,
  camelotCode,
  categoryColor,
  ComposeSourceMode,
  dominantKey,
  effectiveLaneLength,
  formatTime,
  formatTimePrecise,
  keyName,
  keyShortName,
  MusicalKey,
  packDisplayName,
  PITCH_IS_BLACK,
  PITCH_NAMES,
  pitchName,
  ReferenceAnalysis,
  relativeKey,
  ReleaseManifest,
  RemoteConfig,
  resolveSound,
  SoundItem,
  StackLane,
  subdominantKey,
  tonalityLabel,
  VideoAnalysis,
  VideoEvent,
  VideoSFXDensity,
  VideoSFXMode,
} from '../core/models';
import {
  composeCloudMusic,
  composeCloudVideoSFX,
  composeOfflineMusic,
  composeOfflineVideoSFX,
  parsePromptIntent,
} from '../core/composer';
import { buildFCPXML, FCPXMLClip } from '../core/fcpxml';
import { analyzeVideoFile, audioEngine, filePathToMediaUrl, MixLaneSpec } from './audioEngine';
import { buildSnapshotDemoState } from './demoSnapshot';

interface BootData {
  version: string;
  build: number;
  githubRepo: string;
  dropboxLibraryUrl: string;
  settings: Record<string, unknown>;
  remoteConfig: RemoteConfig;
  keys: {
    hasOpenAI: boolean;
    maskedOpenAI: string;
    hasDeepSeek: boolean;
    maskedDeepSeek: string;
    hasGemini: boolean;
    maskedGemini: string;
  };
}

declare global {
  interface Window {
    fcxpAPI: {
      platform: string;
      getInitialBootData: () => Promise<BootData>;
      saveSettings: (patch: Record<string, unknown>) => Promise<Record<string, unknown>>;
      getSecret: (provider: string) => Promise<string>;
      setSecret: (provider: string, value: string) => Promise<{ hasKey: boolean; masked: string; clean: string }>;
      readClipboard: () => Promise<string>;
      writeClipboard: (text: string) => Promise<void>;
      scanLibraries: (rootPath: string, personalRoots: string[]) => Promise<{ mainExists: boolean; items: SoundItem[] }>;
      readFileBuffer: (filePath: string) => Promise<Uint8Array>;
      chooseLibraryFolder: () => Promise<string | null>;
      choosePersonalFolders: () => Promise<string[]>;
      chooseArchivesAndExtract: () => Promise<{ dest: string; ok: number; total: number; logs: string[] } | null>;
      chooseReferenceFile: () => Promise<string | null>;
      chooseVideoFile: () => Promise<string | null>;
      saveWavFile: (defaultName: string, bytes: Uint8Array) => Promise<string | null>;
      saveFcpxmlFile: (defaultName: string, xmlContent: string) => Promise<string | null>;
      exportVideoWithSFX: (opts: {
        videoPath: string;
        defaultName: string;
        wavBytes: Uint8Array | null;
        videoVolume: number;
        videoMuted: boolean;
      }) => Promise<string | null>;
      exportSingleSound: (srcPath: string) => Promise<string | null>;
      exportAllKeys: (name: string, paths: string[]) => Promise<string | null>;
      revealInExplorer: (filePath: string) => Promise<void>;
      openExternal: (url: string) => Promise<void>;
      startNativeDrag: (filePath: string) => void;
      syncRemoteConfig: () => Promise<RemoteConfig>;
      checkForUpdates: () => Promise<{ hasUpdate: boolean; currentVersion: string; release?: ReleaseManifest }>;
      installUpdate: (downloadUrl: string, assetName: string, sha256?: string) => Promise<boolean>;
      onUpdateProgress: (cb: (prog: { stage: string; percent: number }) => void) => () => void;
      windowControl: (action: 'minimize' | 'maximize' | 'close') => void;
    };
  }
}

type NavView =
  | { kind: 'video' }
  | { kind: 'composer' }
  | { kind: 'stack' }
  | { kind: 'setup' }
  | { kind: 'all' }
  | { kind: 'favorites' }
  | { kind: 'recents' }
  | { kind: 'category'; categoryID: string }
  | { kind: 'pack'; pack: string };

const BUILTIN_PRESETS = [
  { icon: '🎬', title: 'Trailer hành động', prompt: 'Intro 30 giây hành động dồn dập, có đoạn trầm lắng ở giữa rồi bùng nổ cao trào, kết bằng cú hit hiện logo' },
  { icon: '🕵️', title: 'Kịch tính / Hồi hộp', prompt: 'Nhạc nền 40 giây căng thẳng bí ẩn, có tiếng đồng hồ tích tắc và riser tăng dần ở cuối' },
  { icon: '🌌', title: 'Điện ảnh sâu lắng', prompt: 'Bản phối 45 giây trầm lắng cảm xúc, piano và ambient mở rộng không gian' },
  { icon: '🌅', title: 'Truyền cảm hứng', prompt: 'Nhạc mở đầu 30 giây tươi sáng, ấm áp và hy vọng cho video du lịch / phóng sự' },
  { icon: '👻', title: 'Kinh dị u tối', prompt: 'Không gian 35 giây u ám rùng rợn, drone trầm và cú jump-scare ở cuối' },
];

const OPENAI_MODELS = ['gpt-5-mini', 'gpt-5', 'gpt-4.1-mini', 'gpt-4.1', 'gpt-4o', 'o4-mini'];
const DEEPSEEK_MODELS = ['deepseek-flash', 'deepseek-chat', 'deepseek-reasoner'];
const GEMINI_MODELS = ['gemini-2.5-flash', 'gemini-2.5-pro', 'gemini-2.0-flash'];

// ================= WAVEFORM CANVAS COMPONENT =================
const WaveformCanvas: React.FC<{
  filePath: string;
  synthetic?: number[];
  color: string;
  height?: number;
  progress?: number;
  onScrub?: (frac: number) => void;
}> = ({ filePath, synthetic, color, height = 28, progress = 0, onScrub }) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const [peaks, setPeaks] = useState<number[]>(synthetic || []);

  useEffect(() => {
    let alive = true;
    if (synthetic && synthetic.length > 0) {
      setPeaks(synthetic);
      return;
    }
    if (!filePath) return;
    audioEngine.getPeaks(filePath, 110).then((p) => {
      if (alive) setPeaks(p);
    });
    return () => {
      alive = false;
    };
  }, [filePath, synthetic]);

  useEffect(() => {
    const c = canvasRef.current;
    if (!c) return;
    const dpr = window.devicePixelRatio || 1;
    const w = c.clientWidth || 180;
    const h = height;
    c.width = Math.floor(w * dpr);
    c.height = Math.floor(h * dpr);
    const ctx = c.getContext('2d');
    if (!ctx) return;
    ctx.scale(dpr, dpr);
    ctx.clearRect(0, 0, w, h);

    const bars = peaks.length > 0 ? peaks : Array.from({ length: 64 }, () => 0.16);
    const barW = Math.max(1.5, w / bars.length - 1.1);
    const mid = h / 2;

    for (let i = 0; i < bars.length; i++) {
      const frac = i / bars.length;
      const amp = Math.max(0.08, bars[i]) * (h * 0.44);
      const x = i * (w / bars.length);
      ctx.fillStyle = progress > 0 && frac <= progress ? '#FFFFFF' : color;
      ctx.globalAlpha = progress > 0 && frac <= progress ? 0.95 : 0.76;
      ctx.beginPath();
      ctx.roundRect(x, mid - amp, barW, amp * 2, 1);
      ctx.fill();
    }

    if (progress > 0 && progress < 1) {
      ctx.globalAlpha = 1;
      ctx.fillStyle = '#EDBD6B';
      ctx.fillRect(progress * w - 1, 0, 2, h);
    }
  }, [peaks, color, height, progress]);

  return (
    <canvas
      ref={canvasRef}
      style={{ width: '100%', height: `${height}px`, display: 'block', cursor: onScrub ? 'pointer' : 'default' }}
      onClick={(e) => {
        if (!onScrub || !canvasRef.current) return;
        e.stopPropagation();
        const rect = canvasRef.current.getBoundingClientRect();
        const f = Math.max(0, Math.min(0.99, (e.clientX - rect.left) / Math.max(1, rect.width)));
        onScrub(f);
      }}
    />
  );
};

// ================= MAIN APP =================
const App: React.FC = () => {
  const params = useMemo(() => new URLSearchParams(window.location.search), []);
  const isSnapshotMode = params.get('snapshot') === '1';
  const snapshotScenario = params.get('scenario') || 'video';

  const [boot, setBoot] = useState<BootData | null>(null);
  const [rootPath, setRootPath] = useState<string>('');
  const [personalRoots, setPersonalRoots] = useState<string[]>([]);
  const [hiddenPacks, setHiddenPacks] = useState<string[]>([]);
  const [items, setItems] = useState<SoundItem[]>([]);
  const [mainExists, setMainExists] = useState<boolean>(false);
  const [isScanning, setIsScanning] = useState<boolean>(false);
  const [syntheticPeaks, setSyntheticPeaks] = useState<Map<string, number[]>>(new Map());

  // Navigation & Filters
  const [nav, setNav] = useState<NavView>(() =>
    isSnapshotMode
      ? snapshotScenario === 'composer'
        ? { kind: 'composer' }
        : snapshotScenario === 'library'
        ? { kind: 'all' }
        : snapshotScenario === 'stack'
        ? { kind: 'stack' }
        : { kind: 'video' }
      : { kind: 'all' }
  );
  const [search, setSearch] = useState<string>('');
  const [tonalityFilter, setTonalityFilter] = useState<'all' | 'major' | 'minor' | 'any'>('all');
  const [bpmFilter, setBpmFilter] = useState<string>('all');
  const [sortMode, setSortMode] = useState<'default' | 'name' | 'short' | 'long'>('default');
  const [showInspector, setShowInspector] = useState<boolean>(true);

  // Musical Project State
  const [projectKey, setProjectKey] = useState<MusicalKey>({ root: 9, mode: 'minor' });
  const [relativeMatch, setRelativeMatch] = useState<boolean>(true);
  const [selectedID, setSelectedID] = useState<string | null>(null);
  const [keyOverrides, setKeyOverrides] = useState<Record<string, number | null>>({});
  const [favorites, setFavorites] = useState<string[]>([]);
  const [recents, setRecents] = useState<string[]>([]);

  // Reference Track
  const [refAnalysis, setRefAnalysis] = useState<ReferenceAnalysis | null>(null);
  const [refName, setRefName] = useState<string | null>(null);

  // AI Settings
  const [aiEngine, setAiEngine] = useState<AIEngine>('auto');
  const [openAIModel, setOpenAIModel] = useState<string>('gpt-5-mini');
  const [openAIBaseURL, setOpenAIBaseURL] = useState<string>('');
  const [deepSeekModel, setDeepSeekModel] = useState<string>('deepseek-flash');
  const [deepSeekBaseURL, setDeepSeekBaseURL] = useState<string>('');
  const [deepSeekThinking, setDeepSeekThinking] = useState<boolean>(false);
  const [geminiModel, setGeminiModel] = useState<string>('gemini-2.5-flash');
  const [keyState, setKeyState] = useState({
    hasOpenAI: false,
    maskedOpenAI: '',
    hasDeepSeek: false,
    maskedDeepSeek: '',
    hasGemini: false,
    maskedGemini: '',
  });
  const [inlineKeyInput, setInlineKeyInput] = useState<string>('');

  // Multi-library Compose Source
  const [composeSourceMode, setComposeSourceMode] = useState<ComposeSourceMode>('allBlend');
  const [composeDisabledPacks, setComposeDisabledPacks] = useState<string[]>([]);

  // AI Music Composer State
  const [prompt, setPrompt] = useState<string>(
    'Intro 30 giây hành động dồn dập, có đoạn trầm lắng ở giữa rồi bùng nổ cao trào, kết bằng cú hit hiện logo'
  );
  const [composeDuration, setComposeDuration] = useState<number>(30);
  const [lockProjectKey, setLockProjectKey] = useState<boolean>(false);
  const [isComposing, setIsComposing] = useState<boolean>(false);
  const [composerResult, setComposerResult] = useState<Arrangement | null>(null);
  const [prevStackBackup, setPrevStackBackup] = useState<StackLane[] | null>(null);

  // Stack & Video AI SFX Studio State
  const [stack, setStack] = useState<StackLane[]>([]);
  const [stackBPM, setStackBPM] = useState<number>(120);
  const [snapGrid, setSnapGrid] = useState<boolean>(true);
  const [snapVideoCuts, setSnapVideoCuts] = useState<boolean>(true);
  const [pxPerSec, setPxPerSec] = useState<number>(52);
  const [playhead, setPlayhead] = useState<number>(0);

  const [videoAnalysis, setVideoAnalysis] = useState<VideoAnalysis | null>(null);
  const [videoAnalyzeProgress, setVideoAnalyzeProgress] = useState<{ msg: string; prog: number } | null>(null);
  const [videoSFXMode, setVideoSFXMode] = useState<VideoSFXMode>('sfxAndAmbience');
  const [videoSFXDensity, setVideoSFXDensity] = useState<VideoSFXDensity>('balanced');
  const [videoHint, setVideoHint] = useState<string>('');
  const [keepExistingLanes, setKeepExistingLanes] = useState<boolean>(false);
  const [videoResult, setVideoResult] = useState<Arrangement | null>(null);
  const [videoVolume, setVideoVolume] = useState<number>(0.85);
  const [videoMuted, setVideoMuted] = useState<boolean>(false);
  const [isVideoPlaying, setIsVideoPlaying] = useState<boolean>(false);
  const [videoLoop, setVideoLoop] = useState<boolean>(false);
  const [demoHeroFrame, setDemoHeroFrame] = useState<string | null>(null);
  const videoElRef = useRef<HTMLVideoElement | null>(null);
  const timelineHeadersRef = useRef<HTMLDivElement | null>(null);

  // Modals & Notifications
  const [showAISettings, setShowAISettings] = useState<boolean>(false);
  const [showUpdateModal, setShowUpdateModal] = useState<boolean>(false);
  const [remoteConfig, setRemoteConfig] = useState<RemoteConfig>({ config_version: 1 });
  const [dismissedAnnouncement, setDismissedAnnouncement] = useState<string>('');
  const [availableUpdate, setAvailableUpdate] = useState<ReleaseManifest | null>(null);
  const [updateProgress, setUpdateProgress] = useState<{ stage: string; percent: number } | null>(null);
  const [extractLogs, setExtractLogs] = useState<string[]>([]);
  const [toast, setToast] = useState<string | null>(null);
  const [, forceAudioTick] = useState<number>(0);

  const showToast = useCallback((msg: string) => {
    setToast(msg);
    setTimeout(() => {
      setToast((cur) => (cur === msg ? null : cur));
    }, 3400);
  }, []);

  const persist = useCallback((patch: Record<string, unknown>) => {
    window.fcxpAPI?.saveSettings(patch).catch(() => {});
  }, []);

  // Audio Engine reactive listener & playhead animation
  useEffect(() => {
    audioEngine.onStateChange = () => forceAudioTick((n) => n + 1);
    const timer = setInterval(() => {
      if (audioEngine.isPreviewPlaying) {
        forceAudioTick((n) => n + 1);
      }
      if (videoElRef.current && !videoElRef.current.paused) {
        setPlayhead(videoElRef.current.currentTime);
      } else if (audioEngine.isStackPlaying) {
        setPlayhead(audioEngine.getStackTime());
      }
    }, 45);
    return () => clearInterval(timer);
  }, []);

  // Boot & Initial Scan (or Snapshot Demo Mode)
  useEffect(() => {
    if (isSnapshotMode) {
      const demo = buildSnapshotDemoState();
      setBoot({
        version: '1.2.0',
        build: 12,
        githubRepo: 'rommabu/tndp-multiplysound-optimized',
        dropboxLibraryUrl:
          'https://multiplysound.com/',
        settings: {},
        remoteConfig: { config_version: 1 },
        keys: {
          hasOpenAI: true,
          maskedOpenAI: 'sk-proj••••9a4F',
          hasDeepSeek: true,
          maskedDeepSeek: 'sk-c9b9••••f1b1',
          hasGemini: false,
          maskedGemini: '',
        },
      });
      setKeyState({
        hasOpenAI: true,
        maskedOpenAI: 'sk-proj••••9a4F',
        hasDeepSeek: true,
        maskedDeepSeek: 'sk-c9b9••••f1b1',
        hasGemini: false,
        maskedGemini: '',
      });
      setItems(demo.items);
      setMainExists(true);
      setPersonalRoots(demo.personalRoots);
      setSelectedID(demo.items[2].id);
      setSyntheticPeaks(demo.syntheticPeaks);
      setVideoAnalysis(demo.analysis);
      setDemoHeroFrame(demo.heroFrameUrl);
      setStack(demo.stack);
      setVideoResult(demo.arrangement);
      setComposerResult(demo.arrangement);
      setPlayhead(3.8);
      setPxPerSec(46);
      setNav(
        snapshotScenario === 'composer'
          ? { kind: 'composer' }
          : snapshotScenario === 'library'
          ? { kind: 'all' }
          : snapshotScenario === 'stack'
          ? { kind: 'stack' }
          : { kind: 'video' }
      );
      return;
    }

    (async () => {
      const data = await window.fcxpAPI.getInitialBootData();
      setBoot(data);
      setRemoteConfig(data.remoteConfig || { config_version: 1 });
      setKeyState(data.keys);

      const s = data.settings || {};
      const rp = String(s.rootPath || '');
      const prs = Array.isArray(s.personalRoots) ? (s.personalRoots as string[]) : [];
      setRootPath(rp);
      setPersonalRoots(prs);
      if (Array.isArray(s.hiddenPacks)) setHiddenPacks(s.hiddenPacks as string[]);
      if (Array.isArray(s.favorites)) setFavorites(s.favorites as string[]);
      if (Array.isArray(s.recents)) setRecents(s.recents as string[]);
      if (s.projectKey && typeof s.projectKey === 'object') setProjectKey(s.projectKey as MusicalKey);
      if (typeof s.relativeMatch === 'boolean') setRelativeMatch(s.relativeMatch);
      if (typeof s.aiEngine === 'string') setAiEngine(s.aiEngine as AIEngine);
      if (typeof s.openAIModel === 'string') setOpenAIModel(s.openAIModel);
      if (typeof s.openAIBaseURL === 'string') setOpenAIBaseURL(s.openAIBaseURL);
      if (typeof s.deepSeekModel === 'string') setDeepSeekModel(s.deepSeekModel);
      if (typeof s.deepSeekBaseURL === 'string') setDeepSeekBaseURL(s.deepSeekBaseURL);
      if (typeof s.deepSeekThinking === 'boolean') setDeepSeekThinking(s.deepSeekThinking);
      if (typeof s.geminiModel === 'string') setGeminiModel(s.geminiModel);
      if (typeof s.composeSourceMode === 'string') setComposeSourceMode(s.composeSourceMode as ComposeSourceMode);
      if (Array.isArray(s.composeDisabledPacks)) setComposeDisabledPacks(s.composeDisabledPacks as string[]);
      if (typeof s.videoSFXMode === 'string') setVideoSFXMode(s.videoSFXMode as VideoSFXMode);
      if (typeof s.videoSFXDensity === 'string') setVideoSFXDensity(s.videoSFXDensity as VideoSFXDensity);
      if (Array.isArray(s.stack)) setStack(s.stack as StackLane[]);

      setIsScanning(true);
      const scan = await window.fcxpAPI.scanLibraries(rp, prs);
      setMainExists(scan.mainExists);
      setItems(scan.items);
      if (scan.items.length > 0) {
        setSelectedID(scan.items[0].id);
        setNav({ kind: 'all' });
      } else {
        setNav({ kind: 'setup' });
      }
      setIsScanning(false);

      // Background silent remote_config + OTA check
      window.fcxpAPI
        .syncRemoteConfig()
        .then((rc) => {
          if (rc) setRemoteConfig(rc);
        })
        .catch(() => {});
      window.fcxpAPI
        .checkForUpdates()
        .then((res) => {
          if (res.hasUpdate && res.release) setAvailableUpdate(res.release);
        })
        .catch(() => {});
    })();

    const unsub = window.fcxpAPI?.onUpdateProgress((prog) => setUpdateProgress(prog));
    return () => {
      unsub?.();
    };
  }, [isSnapshotMode, snapshotScenario]);

  const rescanAll = useCallback(
    async (nextRoot: string, nextPersonal: string[]) => {
      setIsScanning(true);
      const scan = await window.fcxpAPI.scanLibraries(nextRoot, nextPersonal);
      setMainExists(scan.mainExists);
      setItems(scan.items);
      if (scan.items.length > 0 && !selectedID) setSelectedID(scan.items[0].id);
      setIsScanning(false);
      return scan.items;
    },
    [selectedID]
  );

  // Derived Collections
  const itemsById = useMemo(() => {
    const m = new Map<string, SoundItem>();
    for (const it of items) m.set(it.id, it);
    return m;
  }, [items]);

  const visibleItems = useMemo(
    () => items.filter((i) => !hiddenPacks.includes(i.pack)),
    [items, hiddenPacks]
  );

  const totalTonalFiles = useMemo(
    () => items.reduce((acc, it) => acc + Math.max(1, Object.keys(it.variants).length), 0),
    [items]
  );

  const visibleTonalFiles = useMemo(
    () => visibleItems.reduce((acc, it) => acc + Math.max(1, Object.keys(it.variants).length), 0),
    [visibleItems]
  );

  const packGroups = useMemo(() => {
    const map = new Map<string, Map<string, { id: string; name: string; count: number; order: number }>>();
    for (const it of visibleItems) {
      if (!map.has(it.pack)) map.set(it.pack, new Map());
      const cmap = map.get(it.pack)!;
      const fileCount = Math.max(1, Object.keys(it.variants).length);
      const cur = cmap.get(it.categoryID);
      if (cur) cur.count += fileCount;
      else cmap.set(it.categoryID, { id: it.categoryID, name: it.category, count: fileCount, order: it.categoryOrder });
    }
    return Array.from(map.entries()).map(([pack, cmap]) => ({
      pack,
      isPersonal: Array.from(cmap.keys()).some((k) => k.startsWith('my:')),
      categories: Array.from(cmap.values()).sort((a, b) => a.order - b.order || a.name.localeCompare(b.name)),
    }));
  }, [visibleItems]);

  const allPackNames = useMemo(() => Array.from(new Set(items.map((i) => i.pack))), [items]);

  const composePool = useMemo(() => {
    if (composeSourceMode === 'addedOnly') {
      const added = items.filter((i) => i.id.startsWith('my:'));
      return added.length > 0 ? added : items;
    }
    if (composeSourceMode === 'customPacks') {
      const filtered = items.filter((i) => !composeDisabledPacks.includes(i.pack));
      return filtered.length > 0 ? filtered : items;
    }
    return items;
  }, [items, composeSourceMode, composeDisabledPacks]);

  const filteredSounds = useMemo(() => {
    let base = visibleItems;
    if (nav.kind === 'favorites') base = base.filter((i) => favorites.includes(i.id));
    else if (nav.kind === 'recents') {
      const idxMap = new Map(recents.map((id, idx) => [id, idx]));
      base = base.filter((i) => idxMap.has(i.id)).sort((a, b) => (idxMap.get(a.id) ?? 0) - (idxMap.get(b.id) ?? 0));
    } else if (nav.kind === 'category') base = base.filter((i) => i.categoryID === nav.categoryID);
    else if (nav.kind === 'pack') base = base.filter((i) => i.pack === nav.pack);

    if (tonalityFilter === 'major') base = base.filter((i) => i.tonality === 'major' || i.tonality === 'both' || i.tonality === 'unspecified');
    else if (tonalityFilter === 'minor') base = base.filter((i) => i.tonality === 'minor' || i.tonality === 'both' || i.tonality === 'unspecified');
    else if (tonalityFilter === 'any') base = base.filter((i) => i.tonality === 'atonal' || i.tonality === 'anyKey');

    if (bpmFilter === 'slow') base = base.filter((i) => i.bpm && i.bpm < 100);
    else if (bpmFilter === 'mid') base = base.filter((i) => i.bpm && i.bpm >= 100 && i.bpm <= 125);
    else if (bpmFilter === 'fast') base = base.filter((i) => i.bpm && i.bpm > 125);

    const q = search.trim().toLowerCase();
    if (q) {
      base = base.filter(
        (i) =>
          i.name.toLowerCase().includes(q) ||
          i.category.toLowerCase().includes(q) ||
          i.pack.toLowerCase().includes(q) ||
          (i.subcategory && i.subcategory.toLowerCase().includes(q))
      );
    }

    if (sortMode === 'name') base = [...base].sort((a, b) => a.name.localeCompare(b.name));
    else if (sortMode === 'short') base = [...base].sort((a, b) => a.duration - b.duration);
    else if (sortMode === 'long') base = [...base].sort((a, b) => b.duration - a.duration);

    return base;
  }, [visibleItems, nav, tonalityFilter, bpmFilter, search, sortMode, favorites, recents]);

  const selectedItem = useMemo(
    () => (selectedID ? itemsById.get(selectedID) || null : filteredSounds[0] || null),
    [selectedID, itemsById, filteredSounds]
  );

  // Resolve effective active AI provider
  const activeEngineStatus = useMemo(() => {
    if (aiEngine === 'offline') return { provider: 'offline' as const, label: 'Offline', needsKey: null };
    if (aiEngine === 'chatgpt') {
      return { provider: 'openai' as const, label: `ChatGPT · ${openAIModel}`, needsKey: keyState.hasOpenAI ? null : 'openai' as const };
    }
    if (aiEngine === 'deepseek') {
      return { provider: 'deepseek' as const, label: `DeepSeek · ${deepSeekModel}`, needsKey: keyState.hasDeepSeek ? null : 'deepseek' as const };
    }
    if (aiEngine === 'gemini') {
      return { provider: 'gemini' as const, label: `Gemini · ${geminiModel}`, needsKey: keyState.hasGemini ? null : 'gemini' as const };
    }
    // Auto mode: ChatGPT -> DeepSeek -> Gemini -> Offline
    if (keyState.hasOpenAI) return { provider: 'openai' as const, label: `ChatGPT · ${openAIModel}`, needsKey: null };
    if (keyState.hasDeepSeek) return { provider: 'deepseek' as const, label: `DeepSeek · ${deepSeekModel}`, needsKey: null };
    if (keyState.hasGemini) return { provider: 'gemini' as const, label: `Gemini · ${geminiModel}`, needsKey: null };
    return { provider: 'offline' as const, label: 'Offline (Tự động)', needsKey: null };
  }, [aiEngine, openAIModel, deepSeekModel, geminiModel, keyState]);

  // Actions
  const handleSelectAndPreview = (it: SoundItem, autoPlay = true) => {
    setSelectedID(it.id);
    const res = resolveSound(it, projectKey, relativeMatch, keyOverrides[it.id]);
    if (autoPlay && res.path) {
      audioEngine.playPreview(res.path, 0);
      const nextRec = [it.id, ...recents.filter((r) => r !== it.id)].slice(0, 40);
      setRecents(nextRec);
      persist({ recents: nextRec });
    }
  };

  const toggleFavorite = (id: string) => {
    const next = favorites.includes(id) ? favorites.filter((f) => f !== id) : [id, ...favorites];
    setFavorites(next);
    persist({ favorites: next });
  };

  const addSoundToStack = (it: SoundItem, atOffset?: number) => {
    const off = atOffset != null ? Math.max(0, Math.round(atOffset * 100) / 100) : 0;
    const next: StackLane[] = [
      ...stack,
      {
        id: Math.random().toString(36).slice(2, 10),
        itemID: it.id,
        offset: off,
        volume: 0.8,
        muted: false,
        keyOverride: keyOverrides[it.id] ?? null,
      },
    ];
    setStack(next);
    persist({ stack: next });
    showToast(`Đã thêm "${it.name}" vào Stack (${formatTimePrecise(off)})`);
  };

  const buildMixSpecs = useCallback(
    (lanes: StackLane[]): MixLaneSpec[] => {
      const out: MixLaneSpec[] = [];
      for (const l of lanes) {
        if (l.muted) continue;
        const it = itemsById.get(l.itemID);
        if (!it) continue;
        const res = resolveSound(it, projectKey, relativeMatch, l.keyOverride);
        if (!res.path) continue;
        out.push({
          filePath: res.path,
          offset: l.offset,
          volume: l.volume,
          length: l.length,
          fadeIn: l.fadeIn,
          fadeOut: l.fadeOut,
        });
      }
      return out;
    },
    [itemsById, projectKey, relativeMatch]
  );

  // Synced Video + Stack Playback
  const toggleVideoAndStackPlayback = async () => {
    const v = videoElRef.current;
    if (isVideoPlaying) {
      v?.pause();
      audioEngine.stopStack();
      setIsVideoPlaying(false);
      return;
    }
    const startAt = v ? (v.currentTime >= (videoAnalysis?.duration ?? 0) - 0.1 ? 0 : v.currentTime) : playhead;
    if (v) {
      v.currentTime = startAt;
      v.muted = videoMuted;
      v.volume = videoVolume;
      await v.play().catch(() => {});
    }
    const specs = buildMixSpecs(stack);
    await audioEngine.playStack(specs, startAt, videoAnalysis?.duration ?? 0);
    setIsVideoPlaying(true);
  };

  const seekVideoAndPlayhead = (t: number) => {
    const maxD = Math.max(
      videoAnalysis?.duration ?? 0,
      stack.reduce((m, l) => {
        const it = itemsById.get(l.itemID);
        return Math.max(m, l.offset + effectiveLaneLength(l, it?.duration ?? 2));
      }, 10)
    );
    const clamped = Math.max(0, Math.min(maxD, t));
    setPlayhead(clamped);
    if (videoElRef.current) {
      videoElRef.current.currentTime = Math.min(videoElRef.current.duration || clamped, clamped);
    }
    if (isVideoPlaying || audioEngine.isStackPlaying) {
      audioEngine.playStack(buildMixSpecs(stack), clamped, videoAnalysis?.duration ?? 0);
    }
  };

  // Load Video File & Auto-Recognize Cuts/Shots/Audio
  const handleLoadVideoPath = async (fp: string) => {
    audioEngine.stopAll();
    setIsVideoPlaying(false);
    setDemoHeroFrame(null);
    setNav({ kind: 'video' });
    setVideoAnalyzeProgress({ msg: 'Đang khởi tạo bộ nhận dạng video…', prog: 0.04 });
    try {
      const ana = await analyzeVideoFile(fp, (msg, prog) => setVideoAnalyzeProgress({ msg, prog }));
      setVideoAnalysis(ana);
      setPlayhead(0);
      if (ana.detectedMusicKey) {
        setProjectKey(ana.detectedMusicKey);
      }
      if (ana.detectedMusicBPM) {
        setStackBPM(ana.detectedMusicBPM);
      }
      showToast(`Đã nhận dạng video: ${ana.shots.length} cảnh · ${ana.events.filter((e) => e.kind === 'cut').length} điểm cắt`);
    } catch (err) {
      showToast(`Lỗi đọc video: ${(err as Error).message}`);
    } finally {
      setVideoAnalyzeProgress(null);
    }
  };

  // Run AI Video SFX Analysis & Placement
  const handleRunVideoAISFX = async () => {
    if (!videoAnalysis) {
      const picked = await window.fcxpAPI.chooseVideoFile();
      if (picked) await handleLoadVideoPath(picked);
      return;
    }
    if (composePool.length === 0) {
      showToast('Chưa có âm thanh trong thư viện! Hãy chọn hoặc thêm kho SFX trước.');
      return;
    }

    setIsComposing(true);
    setPrevStackBackup(stack);
    const preferAdded = composeSourceMode === 'allBlend';

    try {
      let arr: Arrangement;
      const prov = activeEngineStatus.provider;
      if (prov !== 'offline' && !activeEngineStatus.needsKey) {
        const apiKey = await window.fcxpAPI.getSecret(prov);
        try {
          arr = await composeCloudVideoSFX({
            provider: prov,
            apiKey,
            model: prov === 'openai' ? openAIModel : prov === 'deepseek' ? deepSeekModel : geminiModel,
            baseURL: prov === 'openai' ? openAIBaseURL : prov === 'deepseek' ? deepSeekBaseURL : undefined,
            thinking: deepSeekThinking,
            analysis: videoAnalysis,
            mode: videoSFXMode,
            density: videoSFXDensity,
            hint: videoHint,
            preferAdded,
            systemAppend: remoteConfig.video_sfx_system_append,
            items: composePool,
          });
        } catch (cloudErr) {
          arr = composeOfflineVideoSFX(videoAnalysis, composePool, videoSFXMode, videoSFXDensity, videoHint, preferAdded);
          arr.notice = `AI đám mây bận (${(cloudErr as Error).message}) — đã chuyển sang Offline Video AI.`;
        }
      } else {
        arr = composeOfflineVideoSFX(videoAnalysis, composePool, videoSFXMode, videoSFXDensity, videoHint, preferAdded);
      }

      const nextLanes = keepExistingLanes ? [...stack, ...arr.lanes] : arr.lanes;
      setVideoResult(arr);
      setProjectKey(arr.key);
      setStackBPM(arr.bpm);
      setStack(nextLanes);
      persist({ stack: nextLanes, projectKey: arr.key });
      showToast(`Đã đặt ${arr.lanes.length} lớp SFX khớp khung hình bên dưới Video!`);
    } finally {
      setIsComposing(false);
    }
  };

  // Run AI Music Composer
  const handleRunMusicComposer = async () => {
    if (composePool.length === 0) {
      showToast('Chưa có âm thanh trong thư viện! Hãy chọn hoặc thêm kho nhạc/SFX trước.');
      return;
    }
    setIsComposing(true);
    setPrevStackBackup(stack);
    const preferAdded = composeSourceMode === 'allBlend';
    const forcedKey = lockProjectKey ? projectKey : null;

    try {
      let arr: Arrangement;
      const prov = activeEngineStatus.provider;
      if (prov !== 'offline' && !activeEngineStatus.needsKey) {
        const apiKey = await window.fcxpAPI.getSecret(prov);
        try {
          arr = await composeCloudMusic({
            provider: prov,
            apiKey,
            model: prov === 'openai' ? openAIModel : prov === 'deepseek' ? deepSeekModel : geminiModel,
            baseURL: prov === 'openai' ? openAIBaseURL : prov === 'deepseek' ? deepSeekBaseURL : undefined,
            thinking: deepSeekThinking,
            prompt,
            duration: composeDuration,
            forcedKey,
            forcedBPM: null,
            preferAdded,
            systemAppend: remoteConfig.composer_system_append,
            items: composePool,
          });
        } catch (cloudErr) {
          arr = composeOfflineMusic(prompt, composePool, { duration: composeDuration, forcedKey, preferAdded });
          arr.notice = `AI đám mây gặp lỗi (${(cloudErr as Error).message}) — đã tự động phối bằng Offline Composer.`;
        }
      } else {
        arr = composeOfflineMusic(prompt, composePool, { duration: composeDuration, forcedKey, preferAdded });
      }

      setComposerResult(arr);
      setProjectKey(arr.key);
      setStackBPM(arr.bpm);
      setStack(arr.lanes);
      persist({ stack: arr.lanes, projectKey: arr.key });
      await audioEngine.playStack(buildMixSpecs(arr.lanes), 0);
      showToast(`Đã phối "${arr.title}" (${arr.lanes.length} lớp âm thanh)`);
    } finally {
      setIsComposing(false);
    }
  };

  // Export Handlers (24-bit WAV, FCPXML 1.9, Video MP4 + SFX)
  const handleExportWAV = async (lanesToExport = stack, defaultStem = 'TNDP_FCXPVN_Mix') => {
    const specs = buildMixSpecs(lanesToExport);
    if (specs.length === 0) {
      showToast('Stack đang trống — chưa có lớp âm thanh để xuất WAV.');
      return;
    }
    showToast('Đang render WAV 24-bit / 48 kHz + Peak Limiter…');
    const wavBytes = await audioEngine.renderMixToWavBytes(specs, 48000);
    const saved = await window.fcxpAPI.saveWavFile(`${defaultStem}_${keyShortName(projectKey)}.wav`, wavBytes);
    if (saved) showToast('✓ Đã xuất file WAV 24-bit thành công!');
  };

  const handleExportFCPXML = async (lanesToExport = stack, includeVideo = false) => {
    const clips: FCPXMLClip[] = [];
    for (const l of lanesToExport) {
      if (l.muted) continue;
      const it = itemsById.get(l.itemID);
      if (!it) continue;
      const res = resolveSound(it, projectKey, relativeMatch, l.keyOverride);
      if (!res.path) continue;
      clips.push({
        filePath: res.path,
        name: it.name,
        offset: l.offset,
        length: effectiveLaneLength(l, it.duration),
        fileDuration: it.duration,
        volume: l.volume,
        fadeIn: l.fadeIn ?? 0,
        fadeOut: l.fadeOut ?? 0,
      });
    }
    if (clips.length === 0 && (!includeVideo || !videoAnalysis)) {
      showToast('Chưa có lớp âm thanh nào để xuất FCPXML.');
      return;
    }
    const xml = buildFCPXML(
      videoAnalysis && includeVideo ? `SFX_${videoAnalysis.fileName}` : `TNDP_FCXPVN_${keyShortName(projectKey)}`,
      clips,
      stackBPM,
      includeVideo && videoAnalysis
        ? {
            filePath: videoAnalysis.filePath,
            duration: videoAnalysis.duration,
            width: videoAnalysis.width,
            height: videoAnalysis.height,
            fps: videoAnalysis.fps,
            hasAudio: videoAnalysis.hasAudio && !videoMuted,
            volume: videoMuted ? 0 : videoVolume,
          }
        : undefined
    );
    const saved = await window.fcxpAPI.saveFcpxmlFile('TNDP_x_FCXPVN_Timeline.fcpxml', xml);
    if (saved) showToast('✓ Đã xuất Timeline FCPXML 1.9 (mở trực tiếp trong Resolve / Premiere / FCP)!');
  };

  const handleExportVideoWithSFX = async () => {
    if (!videoAnalysis) return;
    const specs = buildMixSpecs(stack);
    showToast('Đang render SFX 24-bit & ghép vào Video MP4…');
    const wavBytes = specs.length > 0 ? await audioEngine.renderMixToWavBytes(specs, 48000) : null;
    const stem = videoAnalysis.fileName.replace(/\.[^.]+$/, '');
    try {
      const out = await window.fcxpAPI.exportVideoWithSFX({
        videoPath: videoAnalysis.filePath,
        defaultName: `${stem}_AI_SFX.mp4`,
        wavBytes,
        videoVolume,
        videoMuted,
      });
      if (out) showToast('✓ Đã xuất Video MP4 kèm toàn bộ SFX!');
    } catch (err) {
      showToast(`Lỗi xuất video: ${(err as Error).message}`);
    }
  };

  const saveApiKeyQuick = async (provider: 'openai' | 'deepseek' | 'gemini', raw: string) => {
    const res = await window.fcxpAPI.setSecret(provider, raw);
    setKeyState((prev) => ({
      ...prev,
      ...(provider === 'openai' ? { hasOpenAI: res.hasKey, maskedOpenAI: res.masked } : {}),
      ...(provider === 'deepseek' ? { hasDeepSeek: res.hasKey, maskedDeepSeek: res.masked } : {}),
      ...(provider === 'gemini' ? { hasGemini: res.hasKey, maskedGemini: res.masked } : {}),
    }));
    setInlineKeyInput('');
    showToast(res.hasKey ? `✓ Đã lưu API Key (${res.masked})` : 'Đã xoá API Key');
  };

  // Interactive Drag/Trim for Stack Lanes (with Magnetic Snap to Video Cuts & BPM Grid)
  const startLaneDrag = (e: React.MouseEvent, lane: StackLane, mode: 'move' | 'trim', fileDur: number) => {
    e.stopPropagation();
    e.preventDefault();
    const startX = e.clientX;
    const origOffset = lane.offset;
    const origLen = effectiveLaneLength(lane, fileDur);
    const beatSec = 60 / Math.max(40, stackBPM);
    const cutPoints = videoAnalysis ? videoAnalysis.events.map((ev) => ev.time) : [];

    const onMove = (ev: MouseEvent) => {
      const dt = (ev.clientX - startX) / pxPerSec;
      if (mode === 'move') {
        let nextOff = Math.max(0, origOffset + dt);
        if (snapVideoCuts && cutPoints.length > 0) {
          const nearCut = cutPoints.find((c) => Math.abs(c - nextOff) <= 0.18);
          if (nearCut != null) nextOff = nearCut;
        } else if (snapGrid) {
          const nearGrid = Math.round(nextOff / beatSec) * beatSec;
          if (Math.abs(nearGrid - nextOff) <= 0.1) nextOff = nearGrid;
        }
        nextOff = Math.round(nextOff * 100) / 100;
        setStack((prev) => prev.map((l) => (l.id === lane.id ? { ...l, offset: nextOff } : l)));
      } else {
        const nextLen = Math.max(0.25, Math.min(fileDur, Math.round((origLen + dt) * 100) / 100));
        setStack((prev) =>
          prev.map((l) => (l.id === lane.id ? { ...l, length: nextLen >= fileDur - 0.04 ? null : nextLen } : l))
        );
      }
    };

    const onUp = () => {
      window.removeEventListener('mousemove', onMove);
      window.removeEventListener('mouseup', onUp);
      setStack((latest) => {
        persist({ stack: latest });
        return latest;
      });
    };

    window.addEventListener('mousemove', onMove);
    window.addEventListener('mouseup', onUp);
  };

  // Timeline total duration & ticks
  const timelineDuration = useMemo(() => {
    const stackEnd = stack.reduce((m, l) => {
      const it = itemsById.get(l.itemID);
      return Math.max(m, l.offset + effectiveLaneLength(l, it?.duration ?? 3));
    }, 0);
    return Math.max(14, (videoAnalysis?.duration ?? 0) + 1.5, stackEnd + 2);
  }, [stack, itemsById, videoAnalysis]);

  const rulerStep = pxPerSec >= 75 ? 1 : pxPerSec >= 35 ? 2 : 5;
  const rulerTicks = useMemo(() => {
    const out: number[] = [];
    for (let t = 0; t <= timelineDuration; t += rulerStep) out.push(t);
    return out;
  }, [timelineDuration, rulerStep]);

  // Render Synchronized Stack Timeline Component (shared between Video AI SFX bottom dock & full Stack view)
  const renderTimelineDock = (withVideoTracks: boolean) => {
    const stageWidth = Math.max(760, Math.ceil(timelineDuration * pxPerSec));
    return (
      <div className="stack-dock">
        <div className="stack-toolbar">
          <div className="stack-toolbar-group">
            <span style={{ fontWeight: 700, color: 'var(--gold)', display: 'flex', alignItems: 'center', gap: 6 }}>
              🥞 {withVideoTracks ? 'Stack dưới Video' : 'Stack (Xếp lớp đa kênh)'}
            </span>
            <span className="nav-badge gold">{stack.length} lớp</span>
            {!withVideoTracks && (
              <button
                className="btn btn-gold"
                onClick={() => {
                  if (audioEngine.isStackPlaying) audioEngine.stopStack();
                  else audioEngine.playStack(buildMixSpecs(stack), 0);
                }}
              >
                {audioEngine.isStackPlaying ? '■ Dừng' : '▶ Phát Stack'}
              </button>
            )}
            {selectedItem && (
              <button
                className="btn"
                onClick={() => addSoundToStack(selectedItem, playhead)}
                title="Chèn âm thanh đang chọn vào đúng vị trí con trỏ thời gian"
              >
                + Thêm SFX tại {formatTimePrecise(playhead)}
              </button>
            )}
            {withVideoTracks && (
              <label style={{ display: 'inline-flex', alignItems: 'center', gap: 4, fontSize: 11.5, color: 'var(--text-secondary)', cursor: 'pointer' }}>
                <input type="checkbox" checked={snapVideoCuts} onChange={(e) => setSnapVideoCuts(e.target.checked)} />
                Bắt điểm cắt
              </label>
            )}
            <label style={{ display: 'inline-flex', alignItems: 'center', gap: 4, fontSize: 11.5, color: 'var(--text-secondary)', cursor: 'pointer' }}>
              <input type="checkbox" checked={snapGrid} onChange={(e) => setSnapGrid(e.target.checked)} />
              Bắt nhịp ({stackBPM} BPM)
            </label>
          </div>

          <div className="stack-toolbar-group">
            <button
              className="btn"
              style={{ padding: '4px 8px', fontSize: 11 }}
              onClick={() => {
                const dur = Math.max(8, videoAnalysis?.duration ?? 20);
                setPxPerSec(Math.max(18, Math.min(110, Math.floor(720 / dur))));
              }}
            >
              Vừa khung
            </button>
            <span style={{ fontSize: 11, color: 'var(--text-muted)' }}>🔍</span>
            <input
              type="range"
              min={16}
              max={130}
              value={pxPerSec}
              onChange={(e) => setPxPerSec(Number(e.target.value))}
              style={{ width: 78 }}
            />

            {withVideoTracks && videoAnalysis && (
              <button className="btn btn-cyan" onClick={handleExportVideoWithSFX}>
                🎬 Xuất Video kèm SFX…
              </button>
            )}
            {!withVideoTracks && videoAnalysis && (
              <button className="btn" onClick={() => setNav({ kind: 'video' })}>
                🎬 Xem cùng Video
              </button>
            )}
            <button className="btn" onClick={() => handleExportFCPXML(stack, withVideoTracks)}>
              🎞 FCPXML
            </button>
            <button className="btn" onClick={() => handleExportWAV(stack)}>
              💾 Xuất WAV
            </button>
            {stack.length > 0 && (
              <button
                className="btn"
                style={{ color: 'var(--danger)' }}
                onClick={() => {
                  setPrevStackBackup(stack);
                  setStack([]);
                  persist({ stack: [] });
                }}
              >
                🗑
              </button>
            )}
          </div>
        </div>

        <div className="timeline-split">
          {/* Left Synchronized Headers */}
          <div className="timeline-headers">
            <div className="th-ruler">
              <span>Thời gian</span>
              <span style={{ color: 'var(--gold)', fontWeight: 700 }}>{keyShortName(projectKey)}</span>
            </div>

            {withVideoTracks && (
              <>
                <div className="th-filmstrip">
                  <div style={{ fontSize: 11.5, fontWeight: 700, color: 'var(--cyan)' }}>🎞 Hình ảnh & Điểm cắt</div>
                  <div style={{ fontSize: 10.5, color: 'var(--text-secondary)' }}>
                    {videoAnalysis
                      ? `${videoAnalysis.shots.length} cảnh · ${videoAnalysis.events.length} mốc AI`
                      : 'Chưa nạp video'}
                  </div>
                </div>
                <div className="th-orig-audio">
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                    <span style={{ fontSize: 11, fontWeight: 600, color: 'var(--emerald)' }}>🔊 Âm thanh gốc Video</span>
                    <button
                      className={`mute-btn ${videoMuted ? 'muted' : ''}`}
                      onClick={() => {
                        const m = !videoMuted;
                        setVideoMuted(m);
                        if (videoElRef.current) videoElRef.current.muted = m;
                      }}
                    >
                      M
                    </button>
                  </div>
                  <input
                    type="range"
                    min={0}
                    max={1}
                    step={0.02}
                    value={videoMuted ? 0 : videoVolume}
                    onChange={(e) => {
                      const v = Number(e.target.value);
                      setVideoVolume(v);
                      setVideoMuted(v === 0);
                      if (videoElRef.current) {
                        videoElRef.current.volume = v;
                        videoElRef.current.muted = v === 0;
                      }
                    }}
                    style={{ width: '100%', height: 4 }}
                  />
                </div>
              </>
            )}

            <div className="th-lanes-scroll" ref={timelineHeadersRef}>
              {stack.map((lane) => {
                const it = itemsById.get(lane.itemID);
                const col = categoryColor(it?.category || '');
                return (
                  <div className="th-lane" key={lane.id}>
                    <div className="th-lane-bar" style={{ background: col }} />
                    <div className="th-lane-top">
                      <span className="th-lane-name" title={it?.name || lane.itemID}>
                        {it?.name || 'Âm thanh'}
                      </span>
                      <button
                        className="mini-action"
                        style={{ width: 18, height: 18, fontSize: 11 }}
                        onClick={() => {
                          const next = stack.filter((x) => x.id !== lane.id);
                          setStack(next);
                          persist({ stack: next });
                        }}
                      >
                        ✕
                      </button>
                    </div>
                    <div className="th-lane-controls">
                      <button
                        className={`mute-btn ${lane.muted ? 'muted' : ''}`}
                        onClick={() => {
                          const next = stack.map((x) => (x.id === lane.id ? { ...x, muted: !x.muted } : x));
                          setStack(next);
                          persist({ stack: next });
                        }}
                      >
                        M
                      </button>
                      <input
                        type="range"
                        min={0}
                        max={1.15}
                        step={0.02}
                        value={lane.volume}
                        onChange={(e) => {
                          const v = Number(e.target.value);
                          setStack((prev) => prev.map((x) => (x.id === lane.id ? { ...x, volume: v } : x)));
                        }}
                        style={{ flex: 1, height: 4 }}
                      />
                      <span style={{ fontSize: 10, fontFamily: 'var(--font-mono)', color: 'var(--text-muted)' }}>
                        {lane.offset.toFixed(1)}s
                      </span>
                    </div>
                  </div>
                );
              })}
            </div>
          </div>

          {/* Right Scrollable Multi-Track Canvas */}
          <div
            className="timeline-canvas-scroll"
            onScroll={(e) => {
              if (timelineHeadersRef.current) {
                timelineHeadersRef.current.scrollTop = e.currentTarget.scrollTop;
              }
            }}
            onDragOver={(e) => e.preventDefault()}
            onDrop={(e) => {
              const sid = e.dataTransfer.getData('application/x-fcxp-sound');
              if (sid) {
                const it = itemsById.get(sid);
                if (it) {
                  const rect = e.currentTarget.getBoundingClientRect();
                  const sec = Math.max(0, (e.clientX - rect.left + e.currentTarget.scrollLeft) / pxPerSec);
                  addSoundToStack(it, sec);
                }
              }
            }}
          >
            <div className="timeline-stage" style={{ width: stageWidth }}>
              {/* Playhead vertical cursor */}
              <div className="playhead-line" style={{ left: playhead * pxPerSec }}>
                <div className="playhead-cap" />
              </div>

              {/* Time Ruler */}
              <div
                className="tr-ruler"
                onMouseDown={(e) => {
                  const rect = e.currentTarget.getBoundingClientRect();
                  const scrub = (clientX: number) => {
                    const sec = Math.max(0, (clientX - rect.left) / pxPerSec);
                    seekVideoAndPlayhead(sec);
                  };
                  scrub(e.clientX);
                  const mv = (ev: MouseEvent) => scrub(ev.clientX);
                  const up = () => {
                    window.removeEventListener('mousemove', mv);
                    window.removeEventListener('mouseup', up);
                  };
                  window.addEventListener('mousemove', mv);
                  window.addEventListener('mouseup', up);
                }}
              >
                {rulerTicks.map((t) => (
                  <div className="ruler-tick" key={t} style={{ left: t * pxPerSec }}>
                    {formatTime(t)}
                  </div>
                ))}
              </div>

              {/* Video Filmstrip + Cut Markers + Original Audio Envelope */}
              {withVideoTracks && (
                <>
                  <div
                    className="tr-filmstrip"
                    onClick={(e) => {
                      const rect = e.currentTarget.getBoundingClientRect();
                      seekVideoAndPlayhead((e.clientX - rect.left) / pxPerSec);
                    }}
                  >
                    {videoAnalysis?.filmstrip.map((th, idx) => {
                      const count = videoAnalysis.filmstrip.length;
                      const segW = (videoAnalysis.duration * pxPerSec) / Math.max(1, count);
                      return (
                        <img
                          key={th.id}
                          src={th.dataUrl}
                          className="film-thumb"
                          style={{ left: idx * segW, width: Math.max(24, segW - 2) }}
                          alt=""
                        />
                      );
                    })}
                    {videoAnalysis?.events.map((ev) => {
                      const col =
                        ev.kind === 'titleCard'
                          ? '#B18CFF'
                          : ev.kind === 'flash'
                          ? '#EDBD6B'
                          : ev.kind === 'motionPeak'
                          ? '#29D19E'
                          : '#59D1FA';
                      const sym =
                        ev.kind === 'titleCard' ? 'Aa' : ev.kind === 'flash' ? '⚡' : ev.kind === 'motionPeak' ? '💨' : '✂';
                      return (
                        <div
                          key={ev.id}
                          className="cut-marker"
                          style={{ left: ev.time * pxPerSec, background: col }}
                          title={`${formatTimePrecise(ev.time)} — ${ev.detail}`}
                          onClick={(e) => {
                            e.stopPropagation();
                            seekVideoAndPlayhead(ev.time);
                          }}
                        >
                          <div className="cut-marker-badge" style={{ background: col }}>
                            {sym}
                          </div>
                        </div>
                      );
                    })}
                  </div>

                  <div className="tr-orig-audio">
                    {videoAnalysis && videoAnalysis.hasAudio && (
                      <div style={{ width: videoAnalysis.duration * pxPerSec, height: '100%', padding: '4px 0' }}>
                        <WaveformCanvas
                          filePath=""
                          synthetic={videoAnalysis.audioPeaks}
                          color="#29D19E"
                          height={34}
                        />
                      </div>
                    )}
                  </div>
                </>
              )}

              {/* SFX & Music Stack Lanes */}
              {stack.length === 0 ? (
                <div style={{ padding: '26px 20px', color: 'var(--text-muted)', fontSize: 12.5 }}>
                  ✨ Bấm <b>"AI Phân tích & Thêm SFX"</b> phía trên để AI tự đặt các lớp SFX khớp điểm cắt video, hoặc bấm nút <b>+</b> ở Thư viện để xếp lớp vào dòng thời gian này.
                </div>
              ) : (
                stack.map((lane) => {
                  const it = itemsById.get(lane.itemID);
                  if (!it) return null;
                  const col = categoryColor(it.category);
                  const len = effectiveLaneLength(lane, it.duration);
                  const res = resolveSound(it, projectKey, relativeMatch, lane.keyOverride);
                  const clipW = Math.max(26, len * pxPerSec);
                  return (
                    <div className="tr-lane" key={lane.id}>
                      <div
                        className={`lane-clip ${lane.muted ? 'muted' : ''}`}
                        style={{
                          left: lane.offset * pxPerSec,
                          width: clipW,
                          background: `linear-gradient(180deg, ${col}36 0%, ${col}18 100%)`,
                          borderColor: `${col}99`,
                        }}
                        title={lane.note ? `${it.name}\n💡 ${lane.note}` : it.name}
                        onMouseDown={(e) => startLaneDrag(e, lane, 'move', it.duration)}
                        onClick={() => setSelectedID(it.id)}
                      >
                        <div className="lane-clip-label">
                          {it.name} {lane.note ? `· ${lane.note}` : ''}
                        </div>
                        <div style={{ position: 'absolute', left: 0, right: 0, bottom: 2, pointerEvents: 'none' }}>
                          <WaveformCanvas
                            filePath={res.path}
                            synthetic={syntheticPeaks.get(it.id)}
                            color={col}
                            height={24}
                          />
                        </div>
                        <div
                          className="lane-trim-handle"
                          title="Kéo cạnh phải để cắt độ dài (trim)"
                          onMouseDown={(e) => startLaneDrag(e, lane, 'trim', it.duration)}
                        />
                      </div>
                    </div>
                  );
                })
              )}
            </div>
          </div>
        </div>
      </div>
    );
  };

  const intentPreview = useMemo(() => parsePromptIntent(prompt), [prompt]);
  const allPresets = useMemo(
    () => [...BUILTIN_PRESETS, ...(remoteConfig.extra_composer_presets || [])],
    [remoteConfig.extra_composer_presets]
  );

  return (
    <div className="app-shell">
      {/* ================= UNIFIED TITLEBAR ================= */}
      <header className="titlebar">
        <div className="titlebar-left">
          <div className="brand-badge">
            <div className="brand-logo">♪</div>
            <div className="brand-titles">
              <div className="brand-name">TNDP x FCXPVN x Multiplysound</div>
              <div className="brand-sub">
                {isScanning
                  ? 'Đang quét thư viện…'
                  : `${totalTonalFiles.toLocaleString('vi-VN')} file SFX 12 tone (${items.length} bộ âm) · tông dự án ${keyName(projectKey)}`}
              </div>
            </div>
          </div>
        </div>

        {toast && <div className="titlebar-toast">{toast}</div>}

        <div className="titlebar-right">
          {availableUpdate && (
            <button className="ota-pill" onClick={() => setShowUpdateModal(true)}>
              ⬇️ Cập nhật v{availableUpdate.version}
            </button>
          )}

          <div
            className="top-key-pill"
            onClick={() => setNav({ kind: 'all' })}
            title="Tông dự án hiện tại — toàn bộ thư viện 12 tông tự động khớp theo tông này"
          >
            <span>♪ {keyName(projectKey)}</span>
            <span className="top-key-camelot">{camelotCode(projectKey)}</span>
          </div>

          <button
            className="icon-btn"
            title="Dừng toàn bộ âm thanh đang phát"
            onClick={() => {
              audioEngine.stopAll();
              if (videoElRef.current) videoElRef.current.pause();
              setIsVideoPlaying(false);
            }}
          >
            ■
          </button>

          <button
            className={`icon-btn ${showInspector ? 'active' : ''}`}
            title="Ẩn / Hiện bảng Chi tiết & Đàn Piano 12 tông"
            onClick={() => setShowInspector((v) => !v)}
          >
            ◨
          </button>

          <div className="win-controls">
            <button className="win-btn" title="Thu nhỏ" onClick={() => window.fcxpAPI.windowControl('minimize')}>
              —
            </button>
            <button className="win-btn" title="Phóng to / Khôi phục" onClick={() => window.fcxpAPI.windowControl('maximize')}>
              ▢
            </button>
            <button className="win-btn close" title="Đóng ứng dụng" onClick={() => window.fcxpAPI.windowControl('close')}>
              ✕
            </button>
          </div>
        </div>
      </header>

      {/* ================= 3-COLUMN STUDIO WORKSPACE ================= */}
      <div className="workspace">
        {/* LEFT SIDEBAR */}
        <aside className="sidebar">
          <div className="sidebar-search">
            <div className="search-box">
              <span className="search-icon">🔍</span>
              <input
                type="text"
                placeholder="Tìm âm thanh, SFX, nhạc nền…"
                value={search}
                onChange={(e) => {
                  setSearch(e.target.value);
                  if (nav.kind === 'video' || nav.kind === 'composer' || nav.kind === 'stack' || nav.kind === 'setup') {
                    setNav({ kind: 'all' });
                  }
                }}
              />
              {search && (
                <button className="search-clear" onClick={() => setSearch('')}>
                  ✕
                </button>
              )}
            </div>
          </div>

          <div className="sidebar-scroll">
            <div className="nav-section">
              <div className="nav-header">
                <span>Sáng tác</span>
              </div>
              <button
                className={`nav-item ${nav.kind === 'video' ? 'active-cyan' : ''}`}
                onClick={() => setNav({ kind: 'video' })}
              >
                <span className="nav-item-left">
                  <span>🎬</span>
                  <span className="nav-item-label">Video AI SFX</span>
                </span>
                <span className="nav-badge cyan">AI</span>
              </button>

              <button
                className={`nav-item ${nav.kind === 'composer' ? 'active' : ''}`}
                onClick={() => setNav({ kind: 'composer' })}
              >
                <span className="nav-item-left">
                  <span>✨</span>
                  <span className="nav-item-label">AI Soạn nhạc</span>
                </span>
                <span className="nav-badge gold">AI</span>
              </button>

              <button
                className={`nav-item ${nav.kind === 'stack' ? 'active' : ''}`}
                onClick={() => setNav({ kind: 'stack' })}
              >
                <span className="nav-item-left">
                  <span>🥞</span>
                  <span className="nav-item-label">Stack (xếp lớp)</span>
                </span>
                <span className="nav-badge">{stack.length}</span>
              </button>
            </div>

            <div className="nav-section">
              <div className="nav-header">
                <span>Thư viện</span>
              </div>
              <button
                className={`nav-item ${nav.kind === 'all' ? 'active' : ''}`}
                onClick={() => setNav({ kind: 'all' })}
              >
                <span className="nav-item-left">
                  <span>🎵</span>
                  <span className="nav-item-label">Tất cả âm thanh</span>
                </span>
                <span className="nav-badge">{visibleTonalFiles.toLocaleString('vi-VN')}</span>
              </button>
              <button
                className={`nav-item ${nav.kind === 'favorites' ? 'active' : ''}`}
                onClick={() => setNav({ kind: 'favorites' })}
              >
                <span className="nav-item-left">
                  <span style={{ color: 'var(--gold)' }}>★</span>
                  <span className="nav-item-label">Yêu thích</span>
                </span>
                <span className="nav-badge">{favorites.length}</span>
              </button>
              <button
                className={`nav-item ${nav.kind === 'recents' ? 'active' : ''}`}
                onClick={() => setNav({ kind: 'recents' })}
              >
                <span className="nav-item-left">
                  <span>🕘</span>
                  <span className="nav-item-label">Nghe gần đây</span>
                </span>
                <span className="nav-badge">{recents.length}</span>
              </button>
            </div>

            {/* Per-Pack Categories */}
            {packGroups
              .filter((g) => !g.isPersonal)
              .map((g) => (
                <div className="nav-section" key={g.pack}>
                  <div className="nav-header">
                    <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                      {packDisplayName(g.pack)}
                    </span>
                    <button
                      className="nav-header-btn"
                      title="Ẩn bộ thư viện này"
                      onClick={() => {
                        const next = [...hiddenPacks, g.pack];
                        setHiddenPacks(next);
                        persist({ hiddenPacks: next });
                      }}
                    >
                      👁
                    </button>
                  </div>
                  {g.categories.map((cat) => (
                    <button
                      key={cat.id}
                      className={`nav-item ${nav.kind === 'category' && nav.categoryID === cat.id ? 'active' : ''}`}
                      onClick={() => setNav({ kind: 'category', categoryID: cat.id })}
                    >
                      <span className="nav-item-left">
                        <span className="cat-dot" style={{ background: categoryColor(cat.name) }} />
                        <span className="nav-item-label">{cat.name}</span>
                      </span>
                      <span className="nav-badge">{cat.count}</span>
                    </button>
                  ))}
                </div>
              ))}

            {/* Kho của tôi (Personal Custom Folders) */}
            <div className="nav-section">
              <div className="nav-header">
                <span>Kho của tôi</span>
              </div>
              {packGroups
                .filter((g) => g.isPersonal)
                .map((g) => (
                  <div key={g.pack} style={{ marginBottom: 4 }}>
                    <div className="nav-header" style={{ paddingTop: 2, color: 'var(--gold)' }}>
                      <span>📁 {g.pack}</span>
                      <button
                        className="nav-header-btn"
                        title="Gỡ thư mục này khỏi Kho của tôi"
                        onClick={async () => {
                          const next = personalRoots.filter((p) => !p.endsWith(g.pack));
                          setPersonalRoots(next);
                          persist({ personalRoots: next });
                          await rescanAll(rootPath, next);
                        }}
                      >
                        ✕
                      </button>
                    </div>
                    {g.categories.map((cat) => (
                      <button
                        key={cat.id}
                        className={`nav-item ${nav.kind === 'category' && nav.categoryID === cat.id ? 'active' : ''}`}
                        onClick={() => setNav({ kind: 'category', categoryID: cat.id })}
                      >
                        <span className="nav-item-left">
                          <span className="cat-dot" style={{ background: categoryColor(cat.name) }} />
                          <span className="nav-item-label">{cat.name}</span>
                        </span>
                        <span className="nav-badge">{cat.count}</span>
                      </button>
                    ))}
                  </div>
                ))}

              <button
                className="add-folder-btn"
                onClick={async () => {
                  const dirs = await window.fcxpAPI.choosePersonalFolders();
                  if (dirs.length > 0) {
                    const next = Array.from(new Set([...personalRoots, ...dirs]));
                    setPersonalRoots(next);
                    persist({ personalRoots: next });
                    await rescanAll(rootPath, next);
                    showToast(`Đã thêm ${dirs.length} thư mục vào Kho của tôi!`);
                  }
                }}
              >
                <span>＋</span>
                <span>Thêm kho nhạc / SFX…</span>
              </button>
            </div>

            {/* Hidden Packs */}
            {hiddenPacks.length > 0 && (
              <div className="nav-section">
                <div className="nav-header">
                  <span>Đã ẩn ({hiddenPacks.length})</span>
                </div>
                {hiddenPacks.map((hp) => (
                  <div
                    key={hp}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      padding: '4px 8px',
                      fontSize: 11.5,
                      color: 'var(--text-muted)',
                    }}
                  >
                    <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                      {packDisplayName(hp)}
                    </span>
                    <button
                      className="nav-header-btn"
                      style={{ color: 'var(--gold)' }}
                      onClick={() => {
                        const next = hiddenPacks.filter((x) => x !== hp);
                        setHiddenPacks(next);
                        persist({ hiddenPacks: next });
                      }}
                    >
                      Hiện
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>

          <div className="sidebar-footer">
            <button
              className="nav-item"
              onClick={async () => {
                const fp = await window.fcxpAPI.chooseReferenceFile();
                if (fp) {
                  showToast('Đang phân tích tông (Key) & nhịp (BPM) bài hát…');
                  const ana = await audioEngine.loadAndAnalyzeReference(fp);
                  setRefAnalysis(ana);
                  setRefName(fp.split(/[/\\]/).pop() || fp);
                  setProjectKey(ana.key);
                  if (ana.bpm) setStackBPM(ana.bpm);
                  persist({ projectKey: ana.key });
                  setNav({ kind: 'all' });
                  showToast(`Đã dò tông: ${keyName(ana.key)} (${Math.round(ana.confidence * 100)}%)`);
                }
              }}
            >
              <span className="nav-item-left">
                <span>🎯</span>
                <span>Dò tông bài hát…</span>
              </span>
            </button>

            <button className={`nav-item ${nav.kind === 'setup' ? 'active' : ''}`} onClick={() => setNav({ kind: 'setup' })}>
              <span className="nav-item-left">
                <span>📦</span>
                <span>Cài đặt & tải thư viện…</span>
              </span>
            </button>

            <button className="nav-item" onClick={() => setShowAISettings(true)}>
              <span className="nav-item-left">
                <span>🤖</span>
                <span>Cài đặt AI (API Key)…</span>
              </span>
            </button>

            <button className="nav-item" onClick={() => setShowUpdateModal(true)}>
              <span className="nav-item-left">
                <span>🔄</span>
                <span>Kiểm tra cập nhật…</span>
              </span>
              <span className="nav-badge">v{boot?.version || '1.2.0'}</span>
            </button>
          </div>
        </aside>

        {/* ================= CENTER WORKSPACE ================= */}
        <main className="center-pane">
          {remoteConfig.announcement && remoteConfig.announcement !== dismissedAnnouncement && (
            <div className="announcement-bar">
              <span>📣 {remoteConfig.announcement}</span>
              <button
                className="nav-header-btn"
                onClick={() => setDismissedAnnouncement(remoteConfig.announcement || '')}
              >
                ✕
              </button>
            </div>
          )}

          {/* 1. SETUP & LIBRARY DOWNLOAD VIEW */}
          {nav.kind === 'setup' && (
            <div className="setup-wrap">
              <div className="setup-card">
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                  <div>
                    <h2 style={{ fontSize: 20, fontWeight: 800, color: 'var(--gold)' }}>
                      Thiết lập thư viện TNDP x FCXPVN x Multiplysound
                    </h2>
                    <p style={{ fontSize: 12.5, color: 'var(--text-secondary)', marginTop: 4 }}>
                      Tải bộ thư viện 12 tông chuẩn hoặc kết nối bất kỳ thư mục nhạc nền & SFX nào trên máy tính của bạn.
                    </p>
                  </div>
                  {items.length > 0 && (
                    <button className="btn" onClick={() => setNav({ kind: 'all' })}>
                      ← Quay lại Studio
                    </button>
                  )}
                </div>

                <div className="setup-step" style={{ borderColor: 'var(--gold-border)', background: 'rgba(237,189,107,0.07)' }}>
                  <div>
                    <div style={{ fontWeight: 700, fontSize: 13.5, color: 'var(--gold-bright)' }}>
                      1. Tải Kho hơn 4.000+ SFX đủ 12 Tone của Multiply Sound (Dropbox)
                    </div>
                    <div style={{ fontSize: 12, color: 'var(--text-secondary)', marginTop: 2 }}>
                      Trọn bộ hơn 4.000+ file SFX & nhạc điện ảnh (Riser, Hit, Transition, Story Loop, Pad/Drone, Boom, Whoosh…) thu âm thật đủ 12 tone (C → B). Tải từ Dropbox rồi giải nén ở bước 2.
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: 6 }}>
                    <button
                      className="btn btn-gold"
                      onClick={() =>
                        window.fcxpAPI.openExternal(
                          boot?.dropboxLibraryUrl ||
                            'https://multiplysound.com/'
                        )
                      }
                    >
                      🛒 Mua thư viện (Multiply Sound)
                    </button>
                    <button
                      className="btn"
                      onClick={() => {
                        window.fcxpAPI.writeClipboard(
                          boot?.dropboxLibraryUrl ||
                            'https://multiplysound.com/'
                        );
                        showToast('Đã copy link cửa hàng Multiply Sound!');
                      }}
                    >
                      Copy link
                    </button>
                  </div>
                </div>

                <div className="setup-step">
                  <div>
                    <div style={{ fontWeight: 700, fontSize: 13.5 }}>2. Giải nén tự động các gói âm thanh (.zip)</div>
                    <div style={{ fontSize: 12, color: 'var(--text-secondary)', marginTop: 2 }}>
                      Chọn một hoặc nhiều file .zip vừa tải về, ứng dụng sẽ tự giải nén và quét toàn bộ 12 tông nhạc.
                    </div>
                  </div>
                  <button
                    className="btn"
                    onClick={async () => {
                      const res = await window.fcxpAPI.chooseArchivesAndExtract();
                      if (res) {
                        setExtractLogs(res.logs);
                        setRootPath(res.dest);
                        persist({ rootPath: res.dest });
                        const scanned = await rescanAll(res.dest, personalRoots);
                        showToast(`Đã giải nén ${res.ok}/${res.total} gói (${scanned.length} âm thanh)!`);
                        if (scanned.length > 0) setNav({ kind: 'all' });
                      }
                    }}
                  >
                    📦 Chọn file .zip & Giải nén…
                  </button>
                </div>

                <div className="setup-step">
                  <div>
                    <div style={{ fontWeight: 700, fontSize: 13.5 }}>3. Chọn thư mục Thư viện gốc đã giải nén</div>
                    <div style={{ fontSize: 11.5, color: 'var(--text-muted)', marginTop: 2, fontFamily: 'var(--font-mono)' }}>
                      Hiện tại: {rootPath || '(Chưa chọn)'} {mainExists ? '✓ Đã kết nối' : ''}
                    </div>
                  </div>
                  <button
                    className="btn"
                    onClick={async () => {
                      const dir = await window.fcxpAPI.chooseLibraryFolder();
                      if (dir) {
                        setRootPath(dir);
                        persist({ rootPath: dir });
                        const scanned = await rescanAll(dir, personalRoots);
                        showToast(`Đã nạp ${scanned.length} âm thanh!`);
                        if (scanned.length > 0) setNav({ kind: 'all' });
                      }
                    }}
                  >
                    📂 Chọn thư mục…
                  </button>
                </div>

                <div className="setup-step">
                  <div>
                    <div style={{ fontWeight: 700, fontSize: 13.5 }}>4. Thêm Kho nhạc / SFX cá nhân bất kỳ</div>
                    <div style={{ fontSize: 12, color: 'var(--text-secondary)', marginTop: 2 }}>
                      App tự động phân loại 11 nhóm (Whoosh, Boom, Hit, Riser, Ambience, Foley…) và phối chung với AI!
                    </div>
                  </div>
                  <button
                    className="btn"
                    onClick={async () => {
                      const dirs = await window.fcxpAPI.choosePersonalFolders();
                      if (dirs.length > 0) {
                        const next = Array.from(new Set([...personalRoots, ...dirs]));
                        setPersonalRoots(next);
                        persist({ personalRoots: next });
                        const scanned = await rescanAll(rootPath, next);
                        if (scanned.length > 0) setNav({ kind: 'all' });
                      }
                    }}
                  >
                    ＋ Thêm kho riêng…
                  </button>
                </div>

                {extractLogs.length > 0 && (
                  <div style={{ background: 'var(--bg-input)', padding: 10, borderRadius: 8, fontSize: 11.5, fontFamily: 'var(--font-mono)' }}>
                    {extractLogs.map((l, idx) => (
                      <div key={idx}>{l}</div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          )}

          {/* 2. VIDEO AI SFX STUDIO (WITH STACK DIRECTLY BELOW VIDEO!) */}
          {nav.kind === 'video' && (
            <div className="video-studio">
              <div className="video-top-split">
                {/* Top-Left: Video Monitor */}
                <div
                  className="video-monitor-card"
                  onDragOver={(e) => e.preventDefault()}
                  onDrop={(e) => {
                    e.preventDefault();
                    const f = e.dataTransfer.files?.[0] as (File & { path?: string }) | undefined;
                    if (f?.path) handleLoadVideoPath(f.path);
                  }}
                >
                  <div className="video-stage">
                    {videoAnalysis ? (
                      <>
                        <div className="video-hud-top">
                          <span className="video-hud-pill">
                            <b>{videoAnalysis.fileName}</b>
                            {videoAnalysis.dominantViTags.length > 0 && (
                              <span style={{ color: 'var(--text-secondary)', marginLeft: 6 }}>
                                · {videoAnalysis.dominantViTags.join(', ')}
                              </span>
                            )}
                          </span>
                          <span className="video-hud-pill" style={{ fontFamily: 'var(--font-mono)' }}>
                            {videoAnalysis.width}×{videoAnalysis.height} · {Math.round(videoAnalysis.fps)}fps
                          </span>
                        </div>

                        {demoHeroFrame ? (
                          <img
                            src={demoHeroFrame}
                            alt="Video Preview"
                            style={{ width: '100%', height: '100%', objectFit: 'contain' }}
                          />
                        ) : (
                          <video
                            ref={videoElRef}
                            src={filePathToMediaUrl(videoAnalysis.filePath)}
                            playsInline
                            loop={videoLoop}
                            onEnded={() => {
                              if (!videoLoop) {
                                setIsVideoPlaying(false);
                                audioEngine.stopStack();
                              }
                            }}
                          />
                        )}

                        <div className="video-hud-time">
                          {formatTimePrecise(playhead)} / {formatTimePrecise(videoAnalysis.duration)}
                        </div>
                      </>
                    ) : (
                      <div
                        className="video-dropzone"
                        onClick={async () => {
                          const fp = await window.fcxpAPI.chooseVideoFile();
                          if (fp) handleLoadVideoPath(fp);
                        }}
                      >
                        <div style={{ fontSize: 34 }}>🎬</div>
                        <div style={{ fontSize: 14.5, fontWeight: 700, color: 'var(--cyan)' }}>
                          Thả Video vào đây hoặc bấm để chọn Video (MP4 / MOV / MKV)
                        </div>
                        <div style={{ fontSize: 12, color: 'var(--text-secondary)', maxWidth: 380 }}>
                          App tự động quét khung hình, bắt điểm chuyển cảnh (Hard Cut), chuyển động nhanh, tiêu đề/logo và dùng AI đặt các lớp SFX trực quan ngay ở Stack bên dưới.
                        </div>
                      </div>
                    )}
                  </div>

                  <div className="video-transport-bar">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
                      <button className="icon-btn" title="Về đầu video" onClick={() => seekVideoAndPlayhead(0)}>
                        ⏮
                      </button>
                      <button
                        className="icon-btn"
                        title="Lùi 1 khung hình"
                        onClick={() => seekVideoAndPlayhead(playhead - 1 / (videoAnalysis?.fps || 30))}
                      >
                        ◀
                      </button>
                      <button
                        className="btn btn-gold"
                        style={{ padding: '5px 14px' }}
                        disabled={!videoAnalysis}
                        onClick={toggleVideoAndStackPlayback}
                      >
                        {isVideoPlaying ? '⏸ Tạm dừng' : '▶ Phát'}
                      </button>
                      <button
                        className="icon-btn"
                        title="Tiến 1 khung hình"
                        onClick={() => seekVideoAndPlayhead(playhead + 1 / (videoAnalysis?.fps || 30))}
                      >
                        ▶
                      </button>
                      <button
                        className={`icon-btn ${videoLoop ? 'active' : ''}`}
                        title="Lặp lại Video + Stack"
                        onClick={() => {
                          const lv = !videoLoop;
                          setVideoLoop(lv);
                          audioEngine.loopStack = lv;
                        }}
                      >
                        🔁
                      </button>
                    </div>

                    <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                      <span style={{ fontSize: 12, color: 'var(--text-secondary)' }}>{videoMuted ? '🔇' : '🔊'}</span>
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.02}
                        value={videoMuted ? 0 : videoVolume}
                        onChange={(e) => {
                          const v = Number(e.target.value);
                          setVideoVolume(v);
                          setVideoMuted(v === 0);
                          if (videoElRef.current) {
                            videoElRef.current.volume = v;
                            videoElRef.current.muted = v === 0;
                          }
                        }}
                        style={{ width: 72 }}
                      />
                      <button
                        className="btn"
                        style={{ padding: '4px 9px', fontSize: 11.5 }}
                        onClick={async () => {
                          const fp = await window.fcxpAPI.chooseVideoFile();
                          if (fp) handleLoadVideoPath(fp);
                        }}
                      >
                        Đổi…
                      </button>
                      {videoAnalysis && (
                        <button
                          className="icon-btn"
                          style={{ width: 24, height: 24 }}
                          onClick={() => {
                            audioEngine.stopStack();
                            setIsVideoPlaying(false);
                            setVideoAnalysis(null);
                            setDemoHeroFrame(null);
                          }}
                        >
                          ✕
                        </button>
                      )}
                    </div>
                  </div>
                </div>

                {/* Top-Right: AI Video Recognition & SFX Placement Controls */}
                <div className="video-ai-card">
                  <div className="ai-card-top">
                    <div style={{ fontWeight: 700, fontSize: 13.5, display: 'flex', alignItems: 'center', gap: 6 }}>
                      <span>✨</span>
                      <span>{videoAnalysis ? videoAnalysis.fileName : 'AI Nhận dạng Video & Phối SFX'}</span>
                    </div>
                    <button
                      className="tag-pill gold"
                      style={{ cursor: 'pointer' }}
                      onClick={() => setShowAISettings(true)}
                      title="Bấm để cấu hình API Key ChatGPT / DeepSeek / Gemini"
                    >
                      ● {activeEngineStatus.label} ⚙️
                    </button>
                  </div>

                  {/* Recognition Status & Jump Chips */}
                  <div className="progress-wrap">
                    <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 11.5 }}>
                      <span style={{ color: 'var(--cyan)', fontWeight: 600 }}>
                        {videoAnalyzeProgress
                          ? videoAnalyzeProgress.msg
                          : videoAnalysis
                          ? `✓ Hoàn tất nhận dạng: ${videoAnalysis.overviewSummary}`
                          : 'Chờ nạp video để nhận dạng cảnh quay & điểm cắt…'}
                      </span>
                      <span style={{ fontFamily: 'var(--font-mono)', color: 'var(--text-secondary)' }}>
                        {videoAnalyzeProgress ? `${Math.round(videoAnalyzeProgress.prog * 100)}%` : videoAnalysis ? '100%' : '0%'}
                      </span>
                    </div>
                    <div className="progress-track">
                      <div
                        className="progress-fill"
                        style={{
                          width: `${videoAnalyzeProgress ? Math.round(videoAnalyzeProgress.prog * 100) : videoAnalysis ? 100 : 0}%`,
                        }}
                      />
                    </div>
                    {videoAnalysis && videoAnalysis.events.length > 0 && (
                      <div className="jump-strip">
                        <span style={{ fontSize: 10.5, color: 'var(--text-muted)', flexShrink: 0 }}>Nhảy tới:</span>
                        {videoAnalysis.events.slice(0, 8).map((ev: VideoEvent) => (
                          <button
                            key={ev.id}
                            className="jump-chip"
                            onClick={() => seekVideoAndPlayhead(ev.time)}
                            title={ev.detail}
                          >
                            {ev.kind === 'titleCard' ? 'Aa' : ev.kind === 'flash' ? '⚡' : ev.kind === 'motionPeak' ? '💨' : '✂'}{' '}
                            {formatTimePrecise(ev.time)}
                          </button>
                        ))}
                      </div>
                    )}
                  </div>

                  {/* Mode & Density */}
                  <div className="ai-controls-row" style={{ justifyContent: 'space-between' }}>
                    <div>
                      <div style={{ fontSize: 10.5, color: 'var(--text-muted)', marginBottom: 3 }}>Kiểu ghép âm thanh</div>
                      <div className="seg-group">
                        {(
                          [
                            ['sfxOnly', 'Chỉ thêm SFX'],
                            ['sfxAndAmbience', 'SFX + Không gian'],
                            ['fullScoreAndSFX', 'SFX + Nhạc nền'],
                          ] as Array<[VideoSFXMode, string]>
                        ).map(([m, lbl]) => (
                          <button
                            key={m}
                            className={`seg-btn ${videoSFXMode === m ? 'active' : ''}`}
                            onClick={() => {
                              setVideoSFXMode(m);
                              persist({ videoSFXMode: m });
                            }}
                          >
                            {lbl}
                          </button>
                        ))}
                      </div>
                    </div>

                    <div>
                      <div style={{ fontSize: 10.5, color: 'var(--text-muted)', marginBottom: 3 }}>Mật độ SFX</div>
                      <div className="seg-group">
                        {(
                          [
                            ['subtle', 'Tinh tế'],
                            ['balanced', 'Vừa phải'],
                            ['cinematic', 'Dày / Điện ảnh'],
                          ] as Array<[VideoSFXDensity, string]>
                        ).map(([d, lbl]) => (
                          <button
                            key={d}
                            className={`seg-btn ${videoSFXDensity === d ? 'active' : ''}`}
                            onClick={() => {
                              setVideoSFXDensity(d);
                              persist({ videoSFXDensity: d });
                            }}
                          >
                            {lbl}
                          </button>
                        ))}
                      </div>
                    </div>
                  </div>

                  {/* Source Pool & Engine Selector */}
                  <div className="ai-controls-row">
                    <span style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>Kho SFX/Nhạc:</span>
                    <select
                      className="select-pill"
                      value={composeSourceMode}
                      onChange={(e) => {
                        const m = e.target.value as ComposeSourceMode;
                        setComposeSourceMode(m);
                        persist({ composeSourceMode: m });
                      }}
                    >
                      <option value="allBlend">
                        Kết hợp tất cả kho ({totalTonalFiles.toLocaleString('vi-VN')} SFX · 12 tone)
                      </option>
                      <option value="addedOnly">Chỉ kho thêm vào</option>
                      <option value="customPacks">Chọn từng kho…</option>
                    </select>

                    <select
                      className="select-pill"
                      value={aiEngine}
                      onChange={(e) => {
                        const eng = e.target.value as AIEngine;
                        setAiEngine(eng);
                        persist({ aiEngine: eng });
                      }}
                    >
                      <option value="auto">AI: Tự động</option>
                      <option value="chatgpt">ChatGPT (Vision)</option>
                      <option value="deepseek">DeepSeek 4.1 Flash</option>
                      <option value="gemini">Google Gemini (Vision)</option>
                      <option value="offline">Offline Video AI</option>
                    </select>
                  </div>

                  <input
                    className="hint-input"
                    type="text"
                    placeholder="Ghi chú thêm cho AI (tuỳ chọn: vd nhấn mạnh whoosh chuyển cảnh, thêm boom ở logo cuối…)"
                    value={videoHint}
                    onChange={(e) => setVideoHint(e.target.value)}
                  />

                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
                    <label style={{ display: 'inline-flex', alignItems: 'center', gap: 5, fontSize: 11.5, color: 'var(--text-secondary)', cursor: 'pointer' }}>
                      <input
                        type="checkbox"
                        checked={keepExistingLanes}
                        onChange={(e) => setKeepExistingLanes(e.target.checked)}
                      />
                      Giữ lớp cũ (chồng thêm)
                    </label>

                    <div style={{ display: 'flex', gap: 6 }}>
                      {prevStackBackup && (
                        <button
                          className="btn"
                          onClick={() => {
                            setStack(prevStackBackup);
                            persist({ stack: prevStackBackup });
                            setPrevStackBackup(null);
                          }}
                        >
                          ↩ Hoàn tác
                        </button>
                      )}
                      <button className="btn btn-gold" disabled={isComposing} onClick={handleRunVideoAISFX}>
                        {isComposing ? '⏳ AI đang phân tích & đặt SFX…' : '✨ AI Phân tích & Thêm SFX'}
                      </button>
                    </div>
                  </div>

                  {videoResult && (
                    <div className="ai-summary-mini">
                      <div style={{ display: 'flex', alignItems: 'center', gap: 6, marginBottom: 2 }}>
                        <b style={{ color: 'var(--gold)' }}>{videoResult.title}</b>
                        <span className="tag-pill cyan">{videoResult.engine}</span>
                        <span className="tag-pill">
                          {keyShortName(videoResult.key)} · {videoResult.bpm} BPM
                        </span>
                      </div>
                      <div>{videoResult.summary}</div>
                    </div>
                  )}
                </div>
              </div>

              {/* Bottom Half: Synchronized Multi-Track Stack Directly Below Video */}
              {renderTimelineDock(true)}
            </div>
          )}

          {/* 3. AI MUSIC COMPOSER VIEW */}
          {nav.kind === 'composer' && (
            <div className="composer-scroll">
              <div className="panel-card">
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                  <div>
                    <h2 style={{ fontSize: 17, fontWeight: 800, color: 'var(--gold)' }}>
                      ✨ AI Soạn nhạc đa thư viện (Multi-Library Film Score Composer)
                    </h2>
                    <p style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                      Mô tả cảnh phim bằng tiếng Việt — AI tự chọn tông, căn đỉnh Riser khớp điểm nổ Hit và phối nhiều lớp từ cả thư viện chính lẫn Kho của tôi.
                    </p>
                  </div>
                  <button className="btn" onClick={() => setShowAISettings(true)}>
                    ⚙️ Cài đặt AI
                  </button>
                </div>

                <textarea
                  className="prompt-textarea"
                  value={prompt}
                  onChange={(e) => setPrompt(e.target.value)}
                  placeholder="Mô tả cảm xúc, bối cảnh, thời lượng… (vd: Intro 30 giây hành động kịch tính, lắng ở giữa rồi bùng nổ cao trào hiện logo)"
                />

                <div className="preset-chips">
                  {allPresets.map((p, idx) => (
                    <button
                      key={idx}
                      className="preset-chip"
                      onClick={() => {
                        setPrompt(p.prompt);
                        const parsed = parsePromptIntent(p.prompt);
                        setComposeDuration(parsed.duration);
                      }}
                    >
                      {p.icon} {p.title}
                    </button>
                  ))}
                </div>

                {intentPreview.matched.length > 0 && (
                  <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap', fontSize: 11.5 }}>
                    <span style={{ color: 'var(--text-muted)' }}>Hiểu là:</span>
                    {intentPreview.matched.map((t) => (
                      <span key={t} className="tag-pill gold">
                        {t}
                      </span>
                    ))}
                    <span className="tag-pill">Gợi ý: {intentPreview.mode === 'minor' ? 'Thứ (Minor)' : 'Trưởng (Major)'}</span>
                  </div>
                )}

                {/* AI Brain Selector */}
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: 10 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <span style={{ fontSize: 12, fontWeight: 600, color: 'var(--text-secondary)' }}>Bộ não AI:</span>
                    <div className="seg-group">
                      <button className={`seg-btn ${aiEngine === 'auto' ? 'active' : ''}`} onClick={() => { setAiEngine('auto'); persist({ aiEngine: 'auto' }); }}>
                        Tự động
                      </button>
                      <button className={`seg-btn ${aiEngine === 'chatgpt' ? 'active-emerald' : ''}`} onClick={() => { setAiEngine('chatgpt'); persist({ aiEngine: 'chatgpt' }); }}>
                        ChatGPT {keyState.hasOpenAI ? '✓' : ''}
                      </button>
                      <button className={`seg-btn ${aiEngine === 'deepseek' ? 'active-cyan' : ''}`} onClick={() => { setAiEngine('deepseek'); persist({ aiEngine: 'deepseek' }); }}>
                        DeepSeek {keyState.hasDeepSeek ? '✓' : ''}
                      </button>
                      <button className={`seg-btn ${aiEngine === 'gemini' ? 'active' : ''}`} onClick={() => { setAiEngine('gemini'); persist({ aiEngine: 'gemini' }); }}>
                        Gemini {keyState.hasGemini ? '✓' : ''}
                      </button>
                      <button className={`seg-btn ${aiEngine === 'offline' ? 'active' : ''}`} onClick={() => { setAiEngine('offline'); persist({ aiEngine: 'offline' }); }}>
                        Offline
                      </button>
                    </div>
                  </div>

                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <label style={{ fontSize: 12, color: 'var(--text-secondary)', display: 'flex', alignItems: 'center', gap: 6 }}>
                      Thời lượng: <b style={{ color: 'var(--gold)' }}>{composeDuration}s</b>
                      <input
                        type="range"
                        min={10}
                        max={120}
                        step={5}
                        value={composeDuration}
                        onChange={(e) => setComposeDuration(Number(e.target.value))}
                        style={{ width: 95 }}
                      />
                    </label>

                    <label style={{ fontSize: 12, color: 'var(--text-secondary)', display: 'flex', alignItems: 'center', gap: 5, cursor: 'pointer' }}>
                      <input type="checkbox" checked={lockProjectKey} onChange={(e) => setLockProjectKey(e.target.checked)} />
                      Khoá tông {keyShortName(projectKey)}
                    </label>
                  </div>
                </div>

                {/* Inline 1-Click API Key Paste when selected Cloud Engine has no saved key */}
                {activeEngineStatus.needsKey && (
                  <div className="provider-box" style={{ borderColor: 'var(--gold-border)' }}>
                    <div style={{ fontSize: 12, fontWeight: 600, color: 'var(--gold-bright)' }}>
                      🔑 Nhập hoặc dán nhanh API Key cho {activeEngineStatus.needsKey === 'openai' ? 'ChatGPT (OpenAI)' : activeEngineStatus.needsKey === 'deepseek' ? 'DeepSeek 4.1 Flash' : 'Google Gemini'}:
                    </div>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <input
                        className="hint-input"
                        type="password"
                        placeholder="sk-..."
                        value={inlineKeyInput}
                        onChange={(e) => setInlineKeyInput(e.target.value)}
                      />
                      <button
                        className="btn btn-gold"
                        onClick={async () => {
                          const txt = inlineKeyInput.trim() || (await window.fcxpAPI.readClipboard());
                          if (txt && activeEngineStatus.needsKey) {
                            await saveApiKeyQuick(activeEngineStatus.needsKey, txt);
                          }
                        }}
                      >
                        📋 Dán & Lưu
                      </button>
                    </div>
                  </div>
                )}

                {/* Multi-Library Source Mode */}
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: 8 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <span style={{ fontSize: 12, fontWeight: 600, color: 'var(--text-secondary)' }}>Kho nhạc khi soạn:</span>
                    <div className="seg-group">
                      <button
                        className={`seg-btn ${composeSourceMode === 'allBlend' ? 'active' : ''}`}
                        onClick={() => {
                          setComposeSourceMode('allBlend');
                          persist({ composeSourceMode: 'allBlend' });
                        }}
                      >
                        Kết hợp tất cả kho
                      </button>
                      <button
                        className={`seg-btn ${composeSourceMode === 'addedOnly' ? 'active' : ''}`}
                        onClick={() => {
                          setComposeSourceMode('addedOnly');
                          persist({ composeSourceMode: 'addedOnly' });
                        }}
                      >
                        Chỉ kho thêm vào
                      </button>
                      <button
                        className={`seg-btn ${composeSourceMode === 'customPacks' ? 'active' : ''}`}
                        onClick={() => {
                          setComposeSourceMode('customPacks');
                          persist({ composeSourceMode: 'customPacks' });
                        }}
                      >
                        Chọn từng kho…
                      </button>
                    </div>
                    <span className="tag-pill">
                      {composePool.reduce((a, i) => a + Math.max(1, Object.keys(i.variants).length), 0).toLocaleString('vi-VN')} SFX 12 tone sẵn sàng
                    </span>
                  </div>

                  <button className="btn btn-gold" style={{ padding: '8px 20px', fontSize: 13.5 }} disabled={isComposing} onClick={handleRunMusicComposer}>
                    {isComposing ? '⏳ AI đang phối nhạc…' : '✨ Soạn nhạc ngay'}
                  </button>
                </div>

                {composeSourceMode === 'customPacks' && (
                  <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, paddingTop: 4 }}>
                    {allPackNames.map((pk) => {
                      const enabled = !composeDisabledPacks.includes(pk);
                      return (
                        <label key={pk} className="rel-chip" style={{ display: 'inline-flex', alignItems: 'center', gap: 5 }}>
                          <input
                            type="checkbox"
                            checked={enabled}
                            onChange={() => {
                              const next = enabled
                                ? [...composeDisabledPacks, pk]
                                : composeDisabledPacks.filter((x) => x !== pk);
                              setComposeDisabledPacks(next);
                              persist({ composeDisabledPacks: next });
                            }}
                          />
                          {packDisplayName(pk)}
                        </label>
                      );
                    })}
                  </div>
                )}
              </div>

              {/* Composer Result Card */}
              {composerResult && (
                <div className="panel-card">
                  <div style={{ display: 'flex', alignItems: 'flex-start', justifyContent: 'space-between', gap: 10 }}>
                    <div>
                      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                        <h3 style={{ fontSize: 16.5, fontWeight: 800, color: 'var(--text-primary)' }}>{composerResult.title}</h3>
                        <span className="tag-pill cyan">{composerResult.engine}</span>
                        <span className="tag-pill gold">
                          {keyName(composerResult.key)} · {composerResult.bpm} BPM · {Math.round(composerResult.duration)}s
                        </span>
                        {composerResult.tokenUsage && (
                          <span className="tag-pill">{composerResult.tokenUsage.total} tokens</span>
                        )}
                      </div>
                      <p style={{ fontSize: 12.5, color: 'var(--text-secondary)', marginTop: 4 }}>{composerResult.summary}</p>
                      {composerResult.notice && (
                        <p style={{ fontSize: 11.5, color: 'var(--gold)', marginTop: 3 }}>⚠ {composerResult.notice}</p>
                      )}
                    </div>

                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                      <button
                        className="btn btn-gold"
                        onClick={() => {
                          if (audioEngine.isStackPlaying) audioEngine.stopStack();
                          else audioEngine.playStack(buildMixSpecs(composerResult.lanes), 0);
                        }}
                      >
                        {audioEngine.isStackPlaying ? '■ Dừng' : '▶ Nghe thử'}
                      </button>
                      <button className="btn" onClick={() => setNav({ kind: 'stack' })}>
                        🥞 Mở trong Stack
                      </button>
                      <button className="btn" onClick={() => handleExportWAV(composerResult.lanes, composerResult.title)}>
                        💾 Xuất WAV
                      </button>
                      <button className="btn" onClick={() => handleExportFCPXML(composerResult.lanes, false)}>
                        🎞 FCPXML
                      </button>
                      <button className="btn" onClick={handleRunMusicComposer}>
                        🎲 Bản khác
                      </button>
                    </div>
                  </div>

                  {/* Section Energy Structure */}
                  {composerResult.sections.length > 0 && (
                    <div className="sections-bar">
                      {composerResult.sections.map((sec) => (
                        <div
                          key={sec.id}
                          className="section-block"
                          style={{
                            flex: Math.max(1, sec.end - sec.start),
                            background: `rgba(237, 189, 107, ${0.08 + sec.energy * 0.25})`,
                          }}
                        >
                          <div style={{ fontSize: 11, fontWeight: 700, color: 'var(--gold-bright)' }}>
                            {sec.name} ({Math.round(sec.start)}s–{Math.round(sec.end)}s)
                          </div>
                          <div style={{ fontSize: 10.5, color: 'var(--text-secondary)', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                            {sec.description}
                          </div>
                        </div>
                      ))}
                    </div>
                  )}

                  {/* Per-Layer AI Reasoning */}
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 5 }}>
                    {composerResult.lanes.map((l) => {
                      const it = itemsById.get(l.itemID);
                      return (
                        <div
                          key={l.id}
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'space-between',
                            padding: '6px 10px',
                            borderRadius: 7,
                            background: 'var(--bg-card)',
                            fontSize: 12,
                          }}
                        >
                          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                            <span className="cat-dot" style={{ background: categoryColor(it?.category || '') }} />
                            <span style={{ fontFamily: 'var(--font-mono)', color: 'var(--gold)', fontSize: 11 }}>
                              {formatTimePrecise(l.offset)}
                            </span>
                            <b>{it?.name || l.itemID}</b>
                            {it && <span className="tag-pill">{packDisplayName(it.pack)}</span>}
                          </div>
                          <span style={{ color: 'var(--text-secondary)', fontSize: 11.5 }}>{l.note}</span>
                        </div>
                      );
                    })}
                  </div>
                </div>
              )}
            </div>
          )}

          {/* 4. FULL-HEIGHT STACK MULTI-TRACK VIEW */}
          {nav.kind === 'stack' && renderTimelineDock(false)}

          {/* 5. 12-KEY SOUND LIBRARY BROWSER VIEW */}
          {(nav.kind === 'all' || nav.kind === 'favorites' || nav.kind === 'recents' || nav.kind === 'category' || nav.kind === 'pack') && (
            <>
              {/* Top 12-Key Harmonic Bar */}
              <div className="key-bar">
                <div className="key-hero">
                  <div>
                    <div className="key-hero-label">Tông dự án</div>
                    <div className="key-hero-value">
                      <span className="key-big">{keyShortName(projectKey)}</span>
                      <span className="key-camelot">{camelotCode(projectKey)}</span>
                    </div>
                  </div>
                </div>

                <div className="pitch-strip">
                  {PITCH_NAMES.map((nm, idx) => (
                    <button
                      key={nm}
                      className={`pitch-btn ${PITCH_IS_BLACK[idx] ? 'black-key' : ''} ${projectKey.root === idx ? 'active' : ''}`}
                      onClick={() => {
                        const next = { ...projectKey, root: idx };
                        setProjectKey(next);
                        persist({ projectKey: next });
                      }}
                    >
                      {nm}
                    </button>
                  ))}
                </div>

                <div className="seg-group">
                  <button
                    className={`seg-btn ${projectKey.mode === 'major' ? 'active' : ''}`}
                    onClick={() => {
                      const next: MusicalKey = { ...projectKey, mode: 'major' };
                      setProjectKey(next);
                      persist({ projectKey: next });
                    }}
                  >
                    Major
                  </button>
                  <button
                    className={`seg-btn ${projectKey.mode === 'minor' ? 'active' : ''}`}
                    onClick={() => {
                      const next: MusicalKey = { ...projectKey, mode: 'minor' };
                      setProjectKey(next);
                      persist({ projectKey: next });
                    }}
                  >
                    Minor
                  </button>
                </div>

                <div className="rel-box">
                  <label style={{ display: 'inline-flex', alignItems: 'center', gap: 5, cursor: 'pointer' }}>
                    <input
                      type="checkbox"
                      checked={relativeMatch}
                      onChange={(e) => {
                        setRelativeMatch(e.target.checked);
                        persist({ relativeMatch: e.target.checked });
                      }}
                    />
                    Khớp tương đối
                  </label>
                  <span>Liên quan:</span>
                  {[relativeKey(projectKey), dominantKey(projectKey), subdominantKey(projectKey)].map((rk, i) => (
                    <button
                      key={i}
                      className="rel-chip"
                      onClick={() => {
                        setProjectKey(rk);
                        persist({ projectKey: rk });
                      }}
                    >
                      {keyShortName(rk)}
                    </button>
                  ))}
                </div>
              </div>

              {/* Filter & Sort Bar */}
              <div className="filter-bar">
                <div className="filter-title">
                  <h2>
                    {nav.kind === 'favorites'
                      ? 'Yêu thích'
                      : nav.kind === 'recents'
                      ? 'Nghe gần đây'
                      : nav.kind === 'category'
                      ? filteredSounds[0]?.category || 'Danh mục'
                      : 'Tất cả âm thanh'}
                  </h2>
                  <span className="filter-count">
                    {filteredSounds
                      .reduce((a, i) => a + Math.max(1, Object.keys(i.variants).length), 0)
                      .toLocaleString('vi-VN')}{' '}
                    file SFX các tone ({filteredSounds.length} bộ âm)
                  </span>
                </div>

                <div className="filter-controls">
                  <div className="seg-group">
                    {(
                      [
                        ['all', 'Tất cả'],
                        ['major', 'Major'],
                        ['minor', 'Minor'],
                        ['any', 'Mọi tông'],
                      ] as const
                    ).map(([k, lbl]) => (
                      <button
                        key={k}
                        className={`seg-btn ${tonalityFilter === k ? 'active' : ''}`}
                        onClick={() => setTonalityFilter(k)}
                      >
                        {lbl}
                      </button>
                    ))}
                  </div>

                  <select className="select-pill" value={bpmFilter} onChange={(e) => setBpmFilter(e.target.value)}>
                    <option value="all">BPM: Tất cả</option>
                    <option value="slow">Chậm (&lt; 100)</option>
                    <option value="mid">Vừa (100–125)</option>
                    <option value="fast">Nhanh (&gt; 125)</option>
                  </select>

                  <select
                    className="select-pill"
                    value={sortMode}
                    onChange={(e) => setSortMode(e.target.value as 'default' | 'name' | 'short' | 'long')}
                  >
                    <option value="default">Sắp xếp: Mặc định</option>
                    <option value="name">Tên A → Z</option>
                    <option value="short">Ngắn → Dài</option>
                    <option value="long">Dài → Ngắn</option>
                  </select>
                </div>
              </div>

              {/* Sound Rows List (capped to 250 visible rows for instant 60fps rendering) */}
              <div className="sound-list">
                {filteredSounds.slice(0, 250).map((it) => {
                  const res = resolveSound(it, projectKey, relativeMatch, keyOverrides[it.id]);
                  const col = categoryColor(it.category);
                  const isPlayingThis = audioEngine.isPreviewPlaying && audioEngine.previewPath === res.path;
                  const isFav = favorites.includes(it.id);
                  const rootsCount = availableRoots(it).length;

                  return (
                    <div
                      key={it.id}
                      className={`sound-row ${selectedItem?.id === it.id ? 'selected' : ''}`}
                      draggable
                      onDragStart={(e) => {
                        e.dataTransfer.setData('application/x-fcxp-sound', it.id);
                        if (res.path) {
                          window.fcxpAPI.startNativeDrag(res.path);
                        }
                      }}
                      onClick={() => handleSelectAndPreview(it, true)}
                    >
                      <button
                        className="play-circle"
                        style={{
                          background: isPlayingThis ? col : `${col}26`,
                          color: isPlayingThis ? '#111' : col,
                        }}
                        onClick={(e) => {
                          e.stopPropagation();
                          setSelectedID(it.id);
                          if (res.path) audioEngine.togglePreview(res.path);
                        }}
                      >
                        {isPlayingThis ? '■' : '▶'}
                      </button>

                      <div className="sound-meta">
                        <div className="sound-title">{it.name}</div>
                        <div className="sound-sub">
                          <span className="cat-dot" style={{ background: col, width: 6, height: 6 }} />
                          <span>{it.category}</span>
                          {it.id.startsWith('my:') && <span style={{ color: 'var(--gold)' }}>· {it.pack}</span>}
                        </div>
                      </div>

                      <div className="sound-pills">
                        {res.root != null ? (
                          <span className={`tag-pill ${res.isRelative ? 'rel' : 'gold'}`}>
                            {res.isRelative ? '≈ ' : ''}
                            {pitchName(res.root)}
                            {it.tonality === 'minor' ? 'm' : ''}
                            {rootsCount > 1 ? ` · ${rootsCount} tone` : ''}
                          </span>
                        ) : (
                          <span className="tag-pill">{tonalityLabel(it.tonality)}</span>
                        )}
                        <span className="tag-pill">{it.bpm ? `${it.bpm} BPM` : '∞ Tự do'}</span>
                      </div>

                      <WaveformCanvas
                        filePath={res.path}
                        synthetic={syntheticPeaks.get(it.id)}
                        color={col}
                        height={26}
                        progress={isPlayingThis ? audioEngine.getPreviewProgress() : 0}
                        onScrub={(frac) => {
                          setSelectedID(it.id);
                          if (res.path) audioEngine.playPreview(res.path, frac);
                        }}
                      />

                      <div className="sound-dur">{formatTime(it.duration)}</div>

                      <div className="row-actions" onClick={(e) => e.stopPropagation()}>
                        <button
                          className={`mini-action ${isFav ? 'fav' : ''}`}
                          title="Yêu thích"
                          onClick={() => toggleFavorite(it.id)}
                        >
                          {isFav ? '★' : '☆'}
                        </button>
                        <button
                          className="mini-action"
                          title="Thêm vào Stack"
                          onClick={() => addSoundToStack(it)}
                        >
                          ＋
                        </button>
                      </div>
                    </div>
                  );
                })}
              </div>

              {/* Bottom Reference Track Key/BPM Detector Dock */}
              <div
                className="ref-dock"
                onDragOver={(e) => e.preventDefault()}
                onDrop={async (e) => {
                  e.preventDefault();
                  const f = e.dataTransfer.files?.[0] as (File & { path?: string }) | undefined;
                  if (f?.path) {
                    const ana = await audioEngine.loadAndAnalyzeReference(f.path);
                    setRefAnalysis(ana);
                    setRefName(f.name);
                    setProjectKey(ana.key);
                    persist({ projectKey: ana.key });
                  }
                }}
              >
                {refAnalysis ? (
                  <>
                    <div className="ref-dock-left">
                      <button className="btn btn-gold" onClick={() => audioEngine.toggleReference()}>
                        {audioEngine.isRefPlaying ? '⏸' : '▶'}
                      </button>
                      <div>
                        <div className="ref-text-title">
                          🎵 {refName} — Dò được tông <span style={{ color: 'var(--gold)' }}>{keyName(refAnalysis.key)}</span> (
                          {Math.round(refAnalysis.confidence * 100)}%)
                          {refAnalysis.bpm ? ` · ${refAnalysis.bpm} BPM` : ''}
                        </div>
                        <div className="ref-text-sub" style={{ display: 'flex', gap: 6, marginTop: 2 }}>
                          <span>Gợi ý khác:</span>
                          {refAnalysis.candidates.slice(0, 3).map((c, idx) => (
                            <button
                              key={idx}
                              className="rel-chip"
                              onClick={() => {
                                setProjectKey(c.key);
                                persist({ projectKey: c.key });
                              }}
                            >
                              {keyShortName(c.key)}
                            </button>
                          ))}
                        </div>
                      </div>
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.02}
                        defaultValue={0.6}
                        onChange={(e) => audioEngine.setRefVolume(Number(e.target.value))}
                        style={{ width: 80 }}
                      />
                      <button
                        className="icon-btn"
                        onClick={() => {
                          audioEngine.clearReference();
                          setRefAnalysis(null);
                          setRefName(null);
                        }}
                      >
                        ✕
                      </button>
                    </div>
                  </>
                ) : (
                  <>
                    <div className="ref-dock-left">
                      <span className="ref-icon">🎚️</span>
                      <div>
                        <div className="ref-text-title">Thả bài nhạc nền vào đây để tự dò Tông (Key) + BPM</div>
                        <div className="ref-text-sub">
                          App tự động đổi toàn bộ thư viện 12 tông sang đúng tông bài nhạc và phát song song để bạn nghe thử SFX chồng lên.
                        </div>
                      </div>
                    </div>
                    <button
                      className="btn"
                      onClick={async () => {
                        const fp = await window.fcxpAPI.chooseReferenceFile();
                        if (fp) {
                          const ana = await audioEngine.loadAndAnalyzeReference(fp);
                          setRefAnalysis(ana);
                          setRefName(fp.split(/[/\\]/).pop() || fp);
                          setProjectKey(ana.key);
                          persist({ projectKey: ana.key });
                        }
                      }}
                    >
                      Chọn file…
                    </button>
                  </>
                )}
              </div>
            </>
          )}
        </main>

        {/* ================= RIGHT INSPECTOR (WAVEFORM + 12-NOTE PIANO + DRAG TO PREMIERE/RESOLVE) ================= */}
        {showInspector && selectedItem && (() => {
          const res = resolveSound(selectedItem, projectKey, relativeMatch, keyOverrides[selectedItem.id]);
          const col = categoryColor(selectedItem.category);
          const roots = availableRoots(selectedItem);
          const isPlayingSel = audioEngine.isPreviewPlaying && audioEngine.previewPath === res.path;
          const whiteNotes = [0, 2, 4, 5, 7, 9, 11];
          const blackNotes: Array<{ pc: number; leftPct: number }> = [
            { pc: 1, leftPct: 9.5 },
            { pc: 3, leftPct: 23.8 },
            { pc: 6, leftPct: 52.4 },
            { pc: 8, leftPct: 66.7 },
            { pc: 10, leftPct: 81.0 },
          ];

          return (
            <aside className="inspector">
              <div className="insp-header">
                <div className="insp-badge" style={{ background: col }}>
                  ♪
                </div>
                <div className="insp-title-box">
                  <div className="insp-title">{selectedItem.name}</div>
                  <div className="insp-cat">{selectedItem.category}</div>
                  <div className="insp-pack">{packDisplayName(selectedItem.pack)}</div>
                </div>
                <button
                  className={`mini-action ${favorites.includes(selectedItem.id) ? 'fav' : ''}`}
                  style={{ fontSize: 17 }}
                  onClick={() => toggleFavorite(selectedItem.id)}
                >
                  {favorites.includes(selectedItem.id) ? '★' : '☆'}
                </button>
              </div>

              <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
                <span className="tag-pill gold">{tonalityLabel(selectedItem.tonality)}</span>
                <span className="tag-pill">{selectedItem.isOneShot ? 'One-shot' : 'Âm dài / Loop'}</span>
                <span className="tag-pill">⏱ {formatTime(selectedItem.duration)}</span>
                <span className="tag-pill">{(selectedItem.sampleRate / 1000).toFixed(1)} kHz</span>
              </div>

              <div className="insp-wave-box">
                <WaveformCanvas
                  filePath={res.path}
                  synthetic={syntheticPeaks.get(selectedItem.id)}
                  color={col}
                  height={92}
                  progress={isPlayingSel ? audioEngine.getPreviewProgress() : 0}
                  onScrub={(f) => res.path && audioEngine.playPreview(res.path, f)}
                />
              </div>

              <div className="insp-transport">
                <button
                  className="play-circle"
                  style={{ width: 38, height: 38, background: col, color: '#111', fontSize: 13 }}
                  onClick={() => res.path && audioEngine.togglePreview(res.path)}
                >
                  {isPlayingSel ? '■' : '▶'}
                </button>
                <span style={{ fontFamily: 'var(--font-mono)', fontSize: 12, color: 'var(--text-secondary)' }}>
                  {formatTime(selectedItem.duration)}
                </span>
                <button
                  className={`icon-btn ${audioEngine.loopPreview ? 'active' : ''}`}
                  onClick={() => {
                    audioEngine.loopPreview = !audioEngine.loopPreview;
                    forceAudioTick((n) => n + 1);
                  }}
                  title="Lặp lại"
                >
                  🔁
                </button>
                <input
                  type="range"
                  min={0}
                  max={1}
                  step={0.02}
                  defaultValue={0.9}
                  onChange={(e) => {
                    audioEngine.previewVolume = Number(e.target.value);
                  }}
                  style={{ flex: 1 }}
                />
              </div>

              {/* 12-Note Interactive Piano Keyboard */}
              {roots.length > 0 ? (
                <div className="piano-card">
                  <div className="piano-head">
                    <span>🎹 Chọn tông ({roots.length}/12 tông sẵn có)</span>
                    {keyOverrides[selectedItem.id] != null && (
                      <button
                        className="nav-header-btn"
                        style={{ color: 'var(--gold)' }}
                        onClick={() => setKeyOverrides((p) => ({ ...p, [selectedItem.id]: null }))}
                      >
                        Theo dự án
                      </button>
                    )}
                  </div>
                  <div className="piano-keys">
                    {whiteNotes.map((pc) => {
                      const avail = roots.includes(pc);
                      const active = res.root === pc;
                      return (
                        <div
                          key={pc}
                          className={`piano-white ${avail ? 'avail' : ''} ${active ? 'active' : ''}`}
                          onClick={() => {
                            if (!avail) return;
                            setKeyOverrides((p) => ({ ...p, [selectedItem.id]: pc }));
                            const pth = selectedItem.variants[pc];
                            if (pth) audioEngine.playPreview(pth, 0);
                          }}
                        >
                          {pitchName(pc)}
                        </div>
                      );
                    })}
                    {blackNotes.map(({ pc, leftPct }) => {
                      const avail = roots.includes(pc);
                      const active = res.root === pc;
                      return (
                        <div
                          key={pc}
                          className={`piano-black ${avail ? 'avail' : ''} ${active ? 'active' : ''}`}
                          style={{ left: `${leftPct}%` }}
                          onClick={() => {
                            if (!avail) return;
                            setKeyOverrides((p) => ({ ...p, [selectedItem.id]: pc }));
                            const pth = selectedItem.variants[pc];
                            if (pth) audioEngine.playPreview(pth, 0);
                          }}
                        >
                          {pitchName(pc)}
                        </div>
                      );
                    })}
                  </div>
                </div>
              ) : (
                <div className="piano-card" style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                  ✓ Âm thanh này không cố định cao độ — ghép khớp với mọi tông nhạc dự án.
                </div>
              )}

              {/* Drag Directly to Premiere / DaVinci Resolve / CapCut PC */}
              <div
                className="drag-nle-card"
                draggable
                onDragStart={(e) => {
                  e.dataTransfer.setData('application/x-fcxp-sound', selectedItem.id);
                  if (res.path) window.fcxpAPI.startNativeDrag(res.path);
                }}
              >
                <span style={{ fontSize: 22 }}>🖐️</span>
                <div>
                  <div style={{ fontWeight: 700, fontSize: 12.5, color: '#a8f0b4' }}>Kéo thẻ này vào Timeline dựng phim</div>
                  <div style={{ fontSize: 11, color: 'var(--text-secondary)' }}>
                    Premiere Pro · DaVinci Resolve · CapCut PC · Explorer
                  </div>
                </div>
              </div>

              <div style={{ fontSize: 10.5, fontWeight: 700, color: 'var(--text-muted)', letterSpacing: 0.6 }}>⚡ THAO TÁC NHANH</div>
              <div className="insp-actions-grid">
                <button className="btn" onClick={() => addSoundToStack(selectedItem, playhead)}>
                  🥞 Thêm vào Stack
                </button>
                <button
                  className="btn"
                  onClick={() => res.path && window.fcxpAPI.revealInExplorer(res.path)}
                >
                  📂 Mở trong Explorer
                </button>
                <button
                  className="btn"
                  onClick={async () => {
                    if (res.path) {
                      const out = await window.fcxpAPI.exportSingleSound(res.path);
                      if (out) showToast('✓ Đã sao chép file âm thanh!');
                    }
                  }}
                >
                  📥 Sao chép tới…
                </button>
                <button
                  className="btn"
                  onClick={() => {
                    if (res.path) {
                      window.fcxpAPI.writeClipboard(res.path);
                      showToast('Đã copy đường dẫn file!');
                    }
                  }}
                >
                  🔗 Copy đường dẫn
                </button>
                {roots.length > 1 && (
                  <button
                    className="btn"
                    style={{ gridColumn: '1 / -1' }}
                    onClick={async () => {
                      const paths = roots.map((r) => selectedItem.variants[r]).filter(Boolean);
                      const out = await window.fcxpAPI.exportAllKeys(selectedItem.name, paths);
                      if (out) showToast(`✓ Đã xuất đủ ${paths.length} tông!`);
                    }}
                  >
                    🎹 Xuất trọn bộ {roots.length} tông…
                  </button>
                )}
              </div>

              <div style={{ fontSize: 11, fontFamily: 'var(--font-mono)', color: 'var(--text-muted)', wordBreak: 'break-all' }}>
                {(res.path || anyPath(selectedItem)).split(/[/\\]/).pop()}
              </div>
            </aside>
          );
        })()}
      </div>

      {/* ================= AI SETTINGS MODAL (ChatGPT · DeepSeek 4.1 Flash · Gemini) ================= */}
      {showAISettings && (
        <div className="modal-backdrop" onClick={() => setShowAISettings(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <h3 style={{ fontSize: 16.5, fontWeight: 800, color: 'var(--gold)' }}>
                🤖 Cài đặt AI (ChatGPT · DeepSeek 4.1 Flash · Gemini)
              </h3>
              <button className="icon-btn" onClick={() => setShowAISettings(false)}>
                ✕
              </button>
            </div>
            <p style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
              API Key được lưu an toàn cục bộ trên máy bạn (không bao giờ gửi đi nơi khác ngoài hãng AI bạn chọn). Nếu không nhập key, chế độ <b>Offline AI</b> vẫn hoạt động miễn phí 100%.
            </p>

            {/* 1. ChatGPT / OpenAI */}
            <div className="provider-box">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <b style={{ color: 'var(--emerald)', fontSize: 13.5 }}>🟢 ChatGPT (OpenAI API · Hỗ trợ Vision đọc khung hình Video)</b>
                <span className="tag-pill">{keyState.hasOpenAI ? `Đã lưu: ${keyState.maskedOpenAI}` : 'Chưa nhập key'}</span>
              </div>
              <div style={{ display: 'flex', gap: 6 }}>
                <select
                  className="select-pill"
                  value={openAIModel}
                  onChange={(e) => {
                    setOpenAIModel(e.target.value);
                    persist({ openAIModel: e.target.value });
                  }}
                >
                  {Array.from(new Set([...(remoteConfig.recommended_models?.openai_models || []), ...OPENAI_MODELS])).map((m) => (
                    <option key={m} value={m}>
                      Model: {m}
                    </option>
                  ))}
                </select>
                <input
                  className="hint-input"
                  placeholder="Base URL tuỳ chọn (mặc định https://api.openai.com/v1)"
                  value={openAIBaseURL}
                  onChange={(e) => {
                    setOpenAIBaseURL(e.target.value);
                    persist({ openAIBaseURL: e.target.value });
                  }}
                />
              </div>
              <div style={{ display: 'flex', gap: 6 }}>
                <button
                  className="btn btn-emerald"
                  onClick={async () => {
                    const clip = await window.fcxpAPI.readClipboard();
                    if (clip) await saveApiKeyQuick('openai', clip);
                  }}
                >
                  📋 Dán API Key từ Clipboard & Lưu
                </button>
                {keyState.hasOpenAI && (
                  <button className="btn" onClick={() => saveApiKeyQuick('openai', '')}>
                    Xoá key
                  </button>
                )}
              </div>
            </div>

            {/* 2. DeepSeek 4.1 Flash */}
            <div className="provider-box">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <b style={{ color: 'var(--cyan)', fontSize: 13.5 }}>🔵 DeepSeek 4.1 Flash (Tốc độ cao · Chi phí cực rẻ)</b>
                <span className="tag-pill">{keyState.hasDeepSeek ? `Đã lưu: ${keyState.maskedDeepSeek}` : 'Chưa nhập key'}</span>
              </div>
              <div style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
                <select
                  className="select-pill"
                  value={deepSeekModel}
                  onChange={(e) => {
                    setDeepSeekModel(e.target.value);
                    persist({ deepSeekModel: e.target.value });
                  }}
                >
                  {Array.from(new Set([...(remoteConfig.recommended_models?.deepseek_models || []), ...DEEPSEEK_MODELS])).map((m) => (
                    <option key={m} value={m}>
                      Model: {m}
                    </option>
                  ))}
                </select>
                <input
                  className="hint-input"
                  placeholder="Base URL tuỳ chọn (mặc định https://api.deepseek.com)"
                  value={deepSeekBaseURL}
                  onChange={(e) => {
                    setDeepSeekBaseURL(e.target.value);
                    persist({ deepSeekBaseURL: e.target.value });
                  }}
                />
                <label style={{ display: 'inline-flex', alignItems: 'center', gap: 4, fontSize: 11.5, whiteSpace: 'nowrap' }}>
                  <input
                    type="checkbox"
                    checked={deepSeekThinking}
                    onChange={(e) => {
                      setDeepSeekThinking(e.target.checked);
                      persist({ deepSeekThinking: e.target.checked });
                    }}
                  />
                  Thinking
                </label>
              </div>
              <div style={{ display: 'flex', gap: 6 }}>
                <button
                  className="btn btn-cyan"
                  onClick={async () => {
                    const clip = await window.fcxpAPI.readClipboard();
                    if (clip) await saveApiKeyQuick('deepseek', clip);
                  }}
                >
                  📋 Dán API Key từ Clipboard & Lưu
                </button>
                {keyState.hasDeepSeek && (
                  <button className="btn" onClick={() => saveApiKeyQuick('deepseek', '')}>
                    Xoá key
                  </button>
                )}
              </div>
            </div>

            {/* 3. Google Gemini */}
            <div className="provider-box">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <b style={{ color: 'var(--purple)', fontSize: 13.5 }}>🟣 Google Gemini (Có gói Free Tier · Hỗ trợ Vision)</b>
                <span className="tag-pill">{keyState.hasGemini ? `Đã lưu: ${keyState.maskedGemini}` : 'Chưa nhập key'}</span>
              </div>
              <div style={{ display: 'flex', gap: 6 }}>
                <select
                  className="select-pill"
                  value={geminiModel}
                  onChange={(e) => {
                    setGeminiModel(e.target.value);
                    persist({ geminiModel: e.target.value });
                  }}
                >
                  {GEMINI_MODELS.map((m) => (
                    <option key={m} value={m}>
                      Model: {m}
                    </option>
                  ))}
                </select>
                <button
                  className="btn"
                  onClick={async () => {
                    const clip = await window.fcxpAPI.readClipboard();
                    if (clip) await saveApiKeyQuick('gemini', clip);
                  }}
                >
                  📋 Dán API Key từ Clipboard & Lưu
                </button>
                {keyState.hasGemini && (
                  <button className="btn" onClick={() => saveApiKeyQuick('gemini', '')}>
                    Xoá key
                  </button>
                )}
              </div>
            </div>

            <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
              <button className="btn btn-gold" onClick={() => setShowAISettings(false)}>
                Hoàn tất
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ================= OTA AUTO-UPDATER & REMOTE CONFIG MODAL ================= */}
      {showUpdateModal && (
        <div className="modal-backdrop" onClick={() => setShowUpdateModal(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <h3 style={{ fontSize: 16.5, fontWeight: 800, color: 'var(--gold)' }}>
                🔄 Cập nhật trực tiếp TNDP x FCXPVN x Multiplysound (OTA)
              </h3>
              <button className="icon-btn" onClick={() => setShowUpdateModal(false)}>
                ✕
              </button>
            </div>

            <div className="provider-box">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <div>
                  <div style={{ fontWeight: 700, fontSize: 13.5 }}>Phiên bản hiện tại: v{boot?.version || '1.2.0'}</div>
                  <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>
                    Nguồn phát hành chính thức: github.com/{boot?.githubRepo || 'rommabu/tndp-multiplysound-optimized'}
                  </div>
                </div>
                <button
                  className="btn"
                  onClick={async () => {
                    try {
                      showToast('Đang kiểm tra bản cập nhật trên GitHub…');
                      const res = await window.fcxpAPI.checkForUpdates();
                      if (res.hasUpdate && res.release) {
                        setAvailableUpdate(res.release);
                        showToast(`Đã tìm thấy bản mới v${res.release.version}!`);
                      } else {
                        showToast(`Bạn đang dùng bản mới nhất (v${res.currentVersion})!`);
                      }
                    } catch (err) {
                      showToast(`Không kiểm tra được: ${(err as Error).message}`);
                    }
                  }}
                >
                  🔍 Kiểm tra ngay
                </button>
              </div>

              {availableUpdate && (
                <div style={{ marginTop: 8, padding: 10, borderRadius: 8, background: 'rgba(41,209,158,0.1)', border: '1px solid rgba(41,209,158,0.35)' }}>
                  <div style={{ fontWeight: 700, color: 'var(--emerald)' }}>
                    🎉 Có bản cập nhật mới v{availableUpdate.version} ({availableUpdate.asset_name})
                  </div>
                  {availableUpdate.notes && (
                    <div style={{ fontSize: 11.5, color: 'var(--text-secondary)', marginTop: 4, whiteSpace: 'pre-wrap' }}>
                      {availableUpdate.notes}
                    </div>
                  )}
                  {updateProgress ? (
                    <div style={{ marginTop: 8 }}>
                      <div style={{ fontSize: 11.5, marginBottom: 4 }}>
                        {updateProgress.stage} ({updateProgress.percent}%)
                      </div>
                      <div className="progress-track">
                        <div className="progress-fill" style={{ width: `${updateProgress.percent}%` }} />
                      </div>
                    </div>
                  ) : (
                    <button
                      className="btn btn-emerald"
                      style={{ marginTop: 8 }}
                      onClick={async () => {
                        try {
                          await window.fcxpAPI.installUpdate(
                            availableUpdate.download_url,
                            availableUpdate.asset_name,
                            availableUpdate.sha256
                          );
                        } catch (err) {
                          setUpdateProgress(null);
                          showToast(`Lỗi cập nhật: ${(err as Error).message}`);
                        }
                      }}
                    >
                      ⬇️ Cập nhật tự động 1 chạm & Khởi động lại
                    </button>
                  )}
                </div>
              )}
            </div>

            <div className="provider-box">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <div>
                  <div style={{ fontWeight: 700, fontSize: 13 }}>☁️ Cấu hình AI & Preset đám mây (Hot Remote Config)</div>
                  <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>
                    Tự động nhận danh sách Model AI mới, Preset soạn nhạc mới và luật phân loại SFX mà không cần cài lại app (v{remoteConfig.config_version}).
                  </div>
                </div>
                <button
                  className="btn"
                  onClick={async () => {
                    try {
                      const rc = await window.fcxpAPI.syncRemoteConfig();
                      setRemoteConfig(rc);
                      showToast(`✓ Đã đồng bộ cấu hình AI đám mây (v${rc.config_version})!`);
                    } catch (err) {
                      showToast(`Lỗi đồng bộ: ${(err as Error).message}`);
                    }
                  }}
                >
                  🔄 Đồng bộ ngay
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

const rootEl = document.getElementById('root');
if (rootEl) {
  createRoot(rootEl).render(<App />);
}
