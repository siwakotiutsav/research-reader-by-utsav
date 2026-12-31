/**
 * Full-Paper Persistent Browser Cache Controller for `/web` Companion:
 * - Stores BOTH per-chunk synthesized WAV blobs (`chunks` store) AND full-paper
 *   manifests (`manifests` store: `{ pdf_sha256, voice_id, speed, total_chunks,
 *   completed_chunks, chunks: [...] }`) strictly inside the user's browser
 *   IndexedDB (NEVER uploaded to GitHub or any server).
 * - Reopening a previously baked PDF restores all cached chunks immediately
 *   with zero re-synthesis.
 * - Supports "Clear PDF & audio when tab closes" (Ephemeral Mode) plus manual
 *   "Clear Local Cache" (wipes PDFs, audio manifests, AND Kokoro model Cache API).
 */

const DB_NAME = 'research-reader-web-audio-v2';
const CHUNK_STORE = 'chunks';
const MANIFEST_STORE = 'manifests';
const EPHEMERAL_KEY = 'rr-ephemeral-mode';

export class WebAudioCache {
  constructor({
    storage = globalThis.localStorage,
    useIndexedDb = typeof indexedDB !== 'undefined',
  } = {}) {
    this.storage = storage;
    this.useIndexedDb = useIndexedDb;
    this.memory = new Map();
    this.manifestsMemory = new Map();
    this._dbPromise = null;
    this.generation = 0;
  }

  get ephemeralMode() {
    if (!this.storage) return true;
    const raw = this.storage.getItem(EPHEMERAL_KEY);
    return raw === null ? true : raw === 'true';
  }

  set ephemeralMode(enabled) {
    if (this.storage) {
      this.storage.setItem(EPHEMERAL_KEY, enabled ? 'true' : 'false');
    }
  }

  makeKey(pdfHash, voiceId, speed, chunkId) {
    return `${pdfHash}:${voiceId}:${Number(speed).toFixed(2)}:${chunkId}`;
  }

  makeManifestKey(pdfHash, voiceId, speed) {
    return `${pdfHash}:${voiceId}:${Number(speed).toFixed(2)}`;
  }

  async _openDb() {
    if (!this.useIndexedDb) return null;
    if (this._dbPromise) return this._dbPromise;
    this._dbPromise = new Promise((resolve) => {
      try {
        const req = indexedDB.open(DB_NAME, 2);
        req.onupgradeneeded = () => {
          const db = req.result;
          if (!db.objectStoreNames.contains(CHUNK_STORE)) {
            db.createObjectStore(CHUNK_STORE);
          }
          if (!db.objectStoreNames.contains(MANIFEST_STORE)) {
            db.createObjectStore(MANIFEST_STORE);
          }
        };
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => resolve(null);
      } catch {
        resolve(null);
      }
    });
    return this._dbPromise;
  }

  remember(key, buffer) {
    this.memory.delete(key);
    this.memory.set(key, buffer);
    // IndexedDB remains the source of truth for persistent sessions.
    while (this.memory.size > 32 || [...this.memory.values()].reduce((n,b)=>n+(b.byteLength||0),0)>32*1024*1024) {
      this.memory.delete(this.memory.keys().next().value);
    }
  }

  async get(key) {
    const generation=this.generation;
    if (this.memory.has(key)) return this.memory.get(key);
    if (this.ephemeralMode) return null;
    const db = await this._openDb();
    if (!db) return null;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(CHUNK_STORE, 'readonly');
        const req = tx.objectStore(CHUNK_STORE).get(key);
        req.onsuccess = () => {
          if(generation!==this.generation)return resolve(null);
          if (req.result instanceof ArrayBuffer) this.remember(key, req.result);
          resolve(req.result || null);
        };
        req.onerror = () => resolve(null);
      } catch {
        resolve(null);
      }
    });
  }

  async put(key, arrayBuffer) {
    this.remember(key, arrayBuffer);
    if (this.ephemeralMode) return;
    const db = await this._openDb();
    if (!db) return;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(CHUNK_STORE, 'readwrite');
        tx.objectStore(CHUNK_STORE).put(arrayBuffer, key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => resolve();
      } catch {
        resolve();
      }
    });
  }

  async getManifest(pdfHash, voiceId, speed) {
    const mKey = this.makeManifestKey(pdfHash, voiceId, speed);
    if (this.manifestsMemory.has(mKey)) return this.manifestsMemory.get(mKey);
    if (this.ephemeralMode) return null;
    const db = await this._openDb();
    if (!db) return null;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(MANIFEST_STORE, 'readonly');
        const req = tx.objectStore(MANIFEST_STORE).get(mKey);
        req.onsuccess = () => {
          if (req.result) this.manifestsMemory.set(mKey, req.result);
          resolve(req.result || null);
        };
        req.onerror = () => resolve(null);
      } catch {
        resolve(null);
      }
    });
  }

  async putManifest(manifest) {
    const mKey = this.makeManifestKey(
      manifest.pdf_sha256,
      manifest.voice_id,
      manifest.speed,
    );
    this.manifestsMemory.set(mKey, manifest);
    if (this.ephemeralMode) return;
    const db = await this._openDb();
    if (!db) return;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(MANIFEST_STORE, 'readwrite');
        tx.objectStore(MANIFEST_STORE).put(manifest, mKey);
        tx.oncomplete = () => resolve();
        tx.onerror = () => resolve();
      } catch {
        resolve();
      }
    });
  }

  /**
   * Saves one baked chunk's audio WAV + updates the paper manifest entry
   * (`chunk_id`, `phrased_text`, `page_index`, `bboxes`, `audio_key`).
   */
  async saveBakedChunk({
    pdfSha256,
    voiceId,
    speed,
    totalChunks,
    chunkId,
    chunk,
    wavBuffer,
  }) {
    const audioKey = this.makeKey(pdfSha256, voiceId, speed, chunkId);
    await this.put(audioKey, wavBuffer);

    const existing = (await this.getManifest(pdfSha256, voiceId, speed)) || {
      pdf_sha256: pdfSha256,
      voice_id: voiceId,
      speed: Number(Number(speed).toFixed(2)),
      total_chunks: totalChunks,
      completed_chunks: 0,
      chunks: {},
    };
    const nextChunks = {
      ...(existing.chunks || {}),
      [chunkId]: {
        chunk_id: chunkId,
        phrased_text: chunk.spokenText,
        display_text: chunk.displayText,
        page_index: chunk.rects?.[0]?.pageNumber ?? 1,
        bboxes: (chunk.rects || []).map((r) => ({
          page_index: r.pageNumber,
          x0: r.left,
          y0: r.top,
          x1: r.right,
          y1: r.bottom,
        })),
        audio_key: audioKey,
        is_figure_or_table: Boolean(chunk.isFigureOrTable),
      },
    };
    const updated = {
      pdf_sha256: pdfSha256,
      voice_id: voiceId,
      speed: Number(Number(speed).toFixed(2)),
      total_chunks: totalChunks,
      completed_chunks: Object.keys(nextChunks).length,
      updated_at: new Date().toISOString(),
      chunks: nextChunks,
    };
    await this.putManifest(updated);
    return updated;
  }

  // v3 records are keyed separately from legacy per-paper manifests. Each
  // mapping and its content are committed in one transaction, across tabs.
  async commit(key, wav, source, generation=this.generation) {
    if(this.ephemeralMode || generation!==this.generation)return false;
    const db=await this._openDb();
    if(!db || this.ephemeralMode || generation!==this.generation)return false;
    return new Promise(resolve=>{
      try{
        const tx=db.transaction([CHUNK_STORE,MANIFEST_STORE],'readwrite');
        tx.oncomplete=()=>resolve(true);
        tx.onabort=tx.onerror=()=>resolve(false);
        tx.objectStore(CHUNK_STORE).put(wav,key);
        tx.objectStore(MANIFEST_STORE).put(key,source);
      }catch{resolve(false);}
    });
  }

  async clearPdfAndAudioOnly() {
    this.generation++;
    this.memory.clear();
    this.manifestsMemory.clear();
    const db = await this._openDb();
    if (!db) return;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction([CHUNK_STORE, MANIFEST_STORE], 'readwrite');
        tx.objectStore(CHUNK_STORE).clear();
        tx.objectStore(MANIFEST_STORE).clear();
        tx.oncomplete = () => resolve();
        tx.onerror = () => resolve();
      } catch {
        resolve();
      }
    });
  }

  async clearAllLocalCaches() {
    await this.clearPdfAndAudioOnly();
    if (typeof caches !== 'undefined') {
      const keys = await caches.keys();
      await Promise.all(keys.filter(k=>/kokoro|transformers/i.test(k)).map((k) => caches.delete(k)));
    }
  }
}
