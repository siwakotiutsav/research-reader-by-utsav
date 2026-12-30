/**
 * Browser Local AI Adapter shared by `/web` and `/extension`:
 * 1. Auto-detects Chrome Built-in AI (`LanguageModel` / Gemini Nano) first
 * 2. Optional user-enabled localhost Ollama bridge (`http://localhost:11434`)
 * 3. Optional cached Qwen2.5 via Transformers.js (dynamic import on opt-in)
 * 4. Always falls back cleanly to deterministic academic sanitizer / extractive Q&A
 */

export async function detectBrowserLocalAi({ ollamaUrl = '', enableOllama = false } = {}) {
  // 1. Chrome Built-in AI (Gemini Nano / Prompt API)
  try {
    if (typeof globalThis.LanguageModel !== 'undefined' && globalThis.LanguageModel.availability) {
      const avail = await globalThis.LanguageModel.availability();
      if (avail === 'available' || avail === 'readily') {
        return { kind: 'chrome-nano', label: 'Chrome Built-in AI (Gemini Nano)', available: true };
      }
    }
  } catch {
    // ignore
  }

  // 2. Optional localhost Ollama bridge
  if (enableOllama && ollamaUrl) {
    try {
      const base = ollamaUrl.replace(/\/+$/, '');
      const resp = await fetch(`${base}/api/tags`);
      if (resp.ok) {
        const data = await resp.json();
        const models = (data.models || []).map((m) => m.name).filter(Boolean);
        if (models.length > 0) {
          const best =
            models.find((m) => /^qwen3:(4b|8b)/.test(m)) ||
            models.find((m) => /phi4-mini|qwen2\.5/i.test(m)) ||
            models[0];
          return {
            kind: 'ollama',
            label: `Ollama (${best})`,
            model: best,
            baseUrl: base,
            available: true,
          };
        }
      }
    } catch {
      // Ollama not running locally
    }
  }

  return {
    kind: 'deterministic',
    label: 'Deterministic Sanitizer',
    available: false,
  };
}

export async function runBrowserLocalAiPrompt({
  provider,
  prompt,
  temperature = 0.0,
}) {
  if (!provider || !provider.available) return null;

  if (provider.kind === 'chrome-nano' && typeof globalThis.LanguageModel !== 'undefined') {
    const session = await globalThis.LanguageModel.create({
      temperature,
      topK: 1,
    });
    try {
      const text = await session.prompt(prompt);
      return String(text || '').trim() || null;
    } finally {
      session.destroy?.();
    }
  }

  if (provider.kind === 'ollama') {
    const resp = await fetch(`${provider.baseUrl}/api/generate`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: provider.model,
        prompt,
        stream: false,
        think: false,
        options: { temperature, num_predict: 240 },
      }),
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    const cleaned = String(data.response || '')
      .replace(/<think>[\s\S]*?<\/think>/g, '')
      .trim();
    return cleaned || null;
  }

  return null;
}
