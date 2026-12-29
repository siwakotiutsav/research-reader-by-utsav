/**
 * Smart Browser Cache Controller for `/web` Companion:
 * - Caches pre-baked chunk audio WAV blobs locally in memory + IndexedDB
 *   (keyed by `pdfHash:voiceId:chunkId`).
 * - Supports Ephemeral Mode ("Clear PDF & audio when tab closes", default ON).
 * - Manual "Clear Local Cache" wipes both PDF/audio storage AND downloaded
 *   Kokoro model Cache API entries.
 */

const DB_NAME = 'research-reader-web-audio-v1';
const STORE_NAME = 'chunks';
const EPHEMERAL_KEY = 'rr-ephemeral-mode';

export class WebAudioCache {
  constructor({ storage = globalThis.localStorage, useIndexedDb = typeof indexedDB !== 'undefined' } = {}) {
    this.storage = storage;
    this.useIndexedDb = useIndexedDb;
    this.memory = new Map();
    this._dbPromise = null;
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

  async _openDb() {
    if (!this.useIndexedDb) return null;
    if (this._dbPromise) return this._dbPromise;
    this._dbPromise = new Promise((resolve) => {
      try {
        const req = indexedDB.open(DB_NAME, 1);
        req.onupgradeneeded = () => {
          const db = req.result;
          if (!db.objectStoreNames.contains(STORE_NAME)) {
            db.createObjectStore(STORE_NAME);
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

  async get(key) {
    if (this.memory.has(key)) return this.memory.get(key);
    if (this.ephemeralMode) return null;
    const db = await this._openDb();
    if (!db) return null;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(STORE_NAME, 'readonly');
        const req = tx.objectStore(STORE_NAME).get(key);
        req.onsuccess = () => {
          if (req.result) this.memory.set(key, req.result);
          resolve(req.result || null);
        };
        req.onerror = () => resolve(null);
      } catch {
        resolve(null);
      }
    });
  }

  async put(key, arrayBuffer) {
    this.memory.set(key, arrayBuffer);
    if (this.ephemeralMode) return;
    const db = await this._openDb();
    if (!db) return;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(STORE_NAME, 'readwrite');
        tx.objectStore(STORE_NAME).put(arrayBuffer, key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => resolve();
      } catch {
        resolve();
      }
    });
  }

  async clearPdfAndAudioOnly() {
    this.memory.clear();
    const db = await this._openDb();
    if (!db) return;
    return new Promise((resolve) => {
      try {
        const tx = db.transaction(STORE_NAME, 'readwrite');
        tx.objectStore(STORE_NAME).clear();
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
      await Promise.all(keys.map((k) => caches.delete(k)));
    }
  }
}
