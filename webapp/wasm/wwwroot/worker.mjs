import { dotnet } from './_framework/dotnet.js';

let entry = null;

async function ensureLoaded() {
  if (entry) return entry;
  const { getAssemblyExports, getConfig } = await dotnet
    .withDiagnosticTracing(false)
    .create();
  const config = getConfig();
  const exports = await getAssemblyExports(config.mainAssemblyName);
  entry = exports.Growth.Wasm.WasmEntry;
  return entry;
}

self.onmessage = async (event) => {
  const { id, type, payload } = event.data;
  try {
    const api = await ensureLoaded();
    if (type === 'init') {
      self.postMessage({ id, ok: true, result: { version: api.GetGeneratorVersion() } });
      return;
    }
    if (type === 'generate') {
      const json = api.Generate(
        Number(payload.seed ?? 1),
        String(payload.tier ?? 'normal'),
        String(payload.model ?? 'evolution'),
        String(payload.budgetTier ?? 'loading'),
      );
      self.postMessage({ id, ok: true, result: JSON.parse(json) });
      return;
    }
    if (type === 'score') {
      const json = api.Score(
        String(payload.specJson ?? ''),
        String(payload.route ?? ''),
      );
      self.postMessage({ id, ok: true, result: JSON.parse(json) });
      return;
    }
    throw new Error(`未知消息类型: ${type}`);
  } catch (err) {
    self.postMessage({
      id,
      ok: false,
      error: err instanceof Error ? err.message : String(err),
    });
  }
};
