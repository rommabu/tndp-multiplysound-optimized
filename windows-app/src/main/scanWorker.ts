import * as fs from 'fs';
import { parentPort, workerData } from 'worker_threads';
import { scanLibrary, scanPersonalFolder } from '../core/scanner';
import { RemoteSFXRule } from '../core/models';

// Runs the library scan off the main process so the window stays responsive.
const { rootPath, personalRoots, rules } = workerData as {
  rootPath: string;
  personalRoots: string[];
  rules?: RemoteSFXRule[];
};

try {
  const mainOk = !!rootPath && fs.existsSync(rootPath);
  const items = mainOk ? scanLibrary(rootPath) : [];
  for (const p of personalRoots) {
    if (p && fs.existsSync(p)) items.push(...scanPersonalFolder(p, rules));
  }
  parentPort?.postMessage({ ok: true, result: { mainExists: mainOk, items } });
} catch (err) {
  parentPort?.postMessage({ ok: false, error: (err as Error).message });
}
