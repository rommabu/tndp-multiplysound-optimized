import { contextBridge, ipcRenderer } from 'electron';

const api = {
  platform: process.platform,
  getInitialBootData: () => ipcRenderer.invoke('get-boot-data'),
  saveSettings: (patch: Record<string, unknown>) => ipcRenderer.invoke('save-settings', patch),
  getSecret: (provider: string) => ipcRenderer.invoke('get-secret', provider),
  setSecret: (provider: string, value: string) => ipcRenderer.invoke('set-secret', provider, value),
  readClipboard: () => ipcRenderer.invoke('read-clipboard'),
  writeClipboard: (text: string) => ipcRenderer.invoke('write-clipboard', text),
  scanLibraries: (rootPath: string, personalRoots: string[]) =>
    ipcRenderer.invoke('scan-libraries', rootPath, personalRoots),
  readFileBuffer: (filePath: string): Promise<Uint8Array> => ipcRenderer.invoke('read-file-buffer', filePath),
  chooseLibraryFolder: () => ipcRenderer.invoke('choose-library-folder'),
  choosePersonalFolders: () => ipcRenderer.invoke('choose-personal-folders'),
  chooseArchivesAndExtract: () => ipcRenderer.invoke('choose-archives-extract'),
  chooseReferenceFile: () => ipcRenderer.invoke('choose-reference-file'),
  chooseVideoFile: () => ipcRenderer.invoke('choose-video-file'),
  saveWavFile: (defaultName: string, bytes: Uint8Array) => ipcRenderer.invoke('save-wav-file', defaultName, bytes),
  saveFcpxmlFile: (defaultName: string, xmlContent: string) =>
    ipcRenderer.invoke('save-fcpxml-file', defaultName, xmlContent),
  exportVideoWithSFX: (opts: {
    videoPath: string;
    defaultName: string;
    wavBytes: Uint8Array | null;
    videoVolume: number;
    videoMuted: boolean;
  }) => ipcRenderer.invoke('export-video-with-sfx', opts),
  exportSingleSound: (srcPath: string) => ipcRenderer.invoke('export-single-sound', srcPath),
  exportAllKeys: (name: string, paths: string[]) => ipcRenderer.invoke('export-all-keys', name, paths),
  revealInExplorer: (filePath: string) => ipcRenderer.invoke('reveal-in-explorer', filePath),
  openExternal: (url: string) => ipcRenderer.invoke('open-external', url),
  startNativeDrag: (filePath: string) => ipcRenderer.send('start-native-drag', filePath),
  syncRemoteConfig: () => ipcRenderer.invoke('sync-remote-config'),
  checkForUpdates: () => ipcRenderer.invoke('check-for-updates'),
  installUpdate: (downloadUrl: string, assetName: string, sha256?: string) =>
    ipcRenderer.invoke('install-update', downloadUrl, assetName, sha256),
  onUpdateProgress: (cb: (prog: { stage: string; percent: number }) => void) => {
    const handler = (_e: unknown, data: { stage: string; percent: number }) => cb(data);
    ipcRenderer.on('update-progress', handler);
    return () => ipcRenderer.removeListener('update-progress', handler);
  },
  windowControl: (action: 'minimize' | 'maximize' | 'close') => ipcRenderer.send('window-control', action),
};

contextBridge.exposeInMainWorld('appAPI', api);
