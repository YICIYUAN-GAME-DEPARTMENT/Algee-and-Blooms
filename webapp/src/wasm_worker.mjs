import { dotnet } from '../_framework/dotnet.js';

let entryPromise = null;

async function ensureEntry() {
  if (!entryPromise) {
    entryPromise = (async () => {
      const { getAssemblyExports, getConfig } = await dotnet
        .withDiagnosticTracing(false)
        .create();
      const config = getConfig();
      const exports = await getAssemblyExports(config.mainAssemblyName);
      return exports.Growth.Wasm.WasmEntry;
    })();
  }
  return entryPromise;
}

self.onmessage = async (event) => {
  const { id, type, payload } = event.data;
  try {
    const api = await ensureEntry();
    if (type === 'init') {
      self.postMessage({
        id,
        ok: true,
        result: { version: api.GetGeneratorVersion() },
      });
      return;
    }
    if (type === 'generate') {
      const json = api.Generate(
        Number(payload?.seed ?? 1001),
        String(payload?.tier ?? 'normal'),
        String(payload?.model ?? 'evolution'),
        String(payload?.budgetTier ?? 'loading'),
      );
      self.postMessage({ id, ok: true, result: JSON.parse(json) });
      return;
    }
    if (type === 'score') {
      const json = api.Score(
        String(payload?.specJson ?? ''),
        String(payload?.route ?? ''),
      );
      self.postMessage({ id, ok: true, result: JSON.parse(json) });
      return;
    }
    if (type === 'solve') {
      const json = api.Solve(
        String(payload?.specJson ?? ''),
        Number(payload?.budget ?? 2000000),
      );
      self.postMessage({ id, ok: true, result: JSON.parse(json) });
      return;
    }
    throw new Error(`未知 Worker 消息类型: ${type}`);
  } catch (error) {
    self.postMessage({
      id,
      ok: false,
      error: error instanceof Error ? error.message : String(error),
    });
  }
};
