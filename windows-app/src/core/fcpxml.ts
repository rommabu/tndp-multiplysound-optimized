function localPathToFileUri(fp: string): string {
  const norm = fp.replace(/\\/g, '/');
  const withLead = norm.startsWith('/') ? norm : `/${norm}`;
  const encoded = withLead
    .split('/')
    .map((seg, idx) => (idx === 1 && /^[A-Za-z]:$/.test(seg) ? seg : encodeURIComponent(seg)))
    .join('/');
  return `file://${encoded}`;
}

function baseNameOf(fp: string): string {
  const clean = fp.replace(/\\/g, '/');
  return clean.split('/').pop() || clean;
}

function stemOf(fp: string): string {
  const b = baseNameOf(fp);
  const dot = b.lastIndexOf('.');
  return dot > 0 ? b.slice(0, dot) : b;
}

export interface FCPXMLClip {
  filePath: string;
  name: string;
  offset: number;
  length: number;
  fileDuration: number;
  volume: number;
  fadeIn: number;
  fadeOut: number;
}

export interface FCPXMLVideoSpine {
  filePath: string;
  duration: number;
  width: number;
  height: number;
  fps: number;
  hasAudio: boolean;
  volume: number;
}

const TIMEBASE = 48000;

function fmtTime(sec: number): string {
  return `${Math.round(Math.max(0, sec) * TIMEBASE)}/${TIMEBASE}s`;
}

function esc(s: string): string {
  return s
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

export function buildFCPXML(
  projectName: string,
  clips: FCPXMLClip[],
  bpm: number,
  video?: FCPXMLVideoSpine
): string {
  const clipsEnd = clips.reduce((m, c) => Math.max(m, c.offset + c.length), 1);
  const total = Math.max(1, clipsEnd, video?.duration ?? 0);

  const assetIDs = new Map<string, string>();
  let assetXML = '';
  let videoAssetID: string | null = null;

  if (video) {
    videoAssetID = 'v1';
    const srcUrl = localPathToFileUri(video.filePath);
    const stem = stemOf(video.filePath);
    assetXML += `    <asset id="v1" name="${esc(stem)}" start="0s" duration="${fmtTime(video.duration)}" hasVideo="1" hasAudio="${video.hasAudio ? '1' : '0'}" format="r1" src="${esc(srcUrl)}"/>\n`;
  }

  for (const c of clips) {
    if (!assetIDs.has(c.filePath)) {
      const id = `a${assetIDs.size + 1}`;
      assetIDs.set(c.filePath, id);
      const srcUrl = localPathToFileUri(c.filePath);
      const stem = stemOf(c.filePath);
      assetXML += `    <asset id="${id}" name="${esc(stem)}" start="0s" duration="${fmtTime(c.fileDuration)}" hasAudio="1" audioSources="1" audioChannels="2" audioRate="48000" src="${esc(srcUrl)}"/>\n`;
    }
  }

  let clipXML = '';
  clips.forEach((c, i) => {
    const db = c.volume <= 0.0001 ? -96.0 : Math.max(-96.0, 20 * Math.log10(c.volume));
    clipXML += `          <asset-clip ref="${assetIDs.get(c.filePath) ?? 'a1'}" lane="${i + 1}" offset="${fmtTime(c.offset)}" name="${esc(c.name)}" start="0s" duration="${fmtTime(c.length)}" tcFormat="NDF">\n`;
    clipXML += `            <adjust-volume amount="${db.toFixed(2)}dB">\n`;
    if (c.fadeIn > 0.01 || c.fadeOut > 0.01) {
      clipXML += `              <param name="amount">\n`;
      if (c.fadeIn > 0.01) {
        clipXML += `                <fadeIn type="easeIn" duration="${fmtTime(Math.min(c.fadeIn, c.length))}"/>\n`;
      }
      if (c.fadeOut > 0.01) {
        clipXML += `                <fadeOut type="easeOut" duration="${fmtTime(Math.min(c.fadeOut, c.length))}"/>\n`;
      }
      clipXML += `              </param>\n`;
    }
    clipXML += `            </adjust-volume>\n`;
    clipXML += `          </asset-clip>\n`;
  });

  const w = video?.width ?? 1920;
  const h = video?.height ?? 1080;
  const fpsInt = Math.max(1, Math.round(video?.fps ?? 25));

  let spineInner: string;
  if (video && videoAssetID) {
    const vdb = video.volume <= 0.0001 ? -96.0 : Math.max(-96.0, 20 * Math.log10(video.volume));
    spineInner = `            <asset-clip ref="${videoAssetID}" offset="0s" name="${esc(baseNameOf(video.filePath))}" start="0s" duration="${fmtTime(total)}" tcFormat="NDF">
              <adjust-volume amount="${vdb.toFixed(2)}dB"/>
${clipXML}            </asset-clip>`;
  } else {
    spineInner = `            <gap name="ToneCut · ${bpm} BPM" offset="0s" start="0s" duration="${fmtTime(total)}">
${clipXML}            </gap>`;
  }

  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE fcpxml>
<fcpxml version="1.9">
  <resources>
    <format id="r1" name="FFVideoFormat${h}p${fpsInt}" frameDuration="1/${fpsInt}s" width="${w}" height="${h}" colorSpace="1-1-1 (Rec. 709)"/>
${assetXML}  </resources>
  <library>
    <event name="ToneCut">
      <project name="${esc(projectName)}">
        <sequence format="r1" duration="${fmtTime(total)}" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
          <spine>
${spineInner}
          </spine>
        </sequence>
      </project>
    </event>
  </library>
</fcpxml>
`;
}
