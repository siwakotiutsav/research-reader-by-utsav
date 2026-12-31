import test from 'node:test';
import assert from 'node:assert/strict';
import { encodeSpeech, legacySpeech, validatedEngine } from '../src/pcm.js';
import { durationMs, readyMs, watermarks } from '../src/reserve.js';
import { parseWavBuffer } from '../src/wav-export.js';

const sample = () => ({
  sampling_rate: 24000,
  audio: Float32Array.from(
    { length: 24000 },
    (_, i) => 0.2 * Math.sin(i * 0.12),
  ),
});
test('Kokoro Float32 becomes signed little-endian mono PCM16 with the correct clock', () => {
  const voice = sample();
  voice.audio[42] = -1.02;
  voice.audio[68] = 1.01;
  const wav = encodeSpeech(voice);
  const { sampleRate, channels, bitsPerSample, pcm } = parseWavBuffer(wav);
  assert.deepEqual(
    [sampleRate, channels, bitsPerSample, pcm.byteLength, durationMs(wav)],
    [24000, 1, 16, 48000, 1000],
  );
  const data = new DataView(wav, 44);
  for (let i = 0; i < 24000; i++) {
    assert.ok(
      Math.abs(
        data.getInt16(i * 2, true) / 32768 -
          Math.min(1, Math.max(-1, voice.audio[i])),
      ) <=
        1 / 32768,
    );
  }
});
test('reject corrupt, silent, clipped, non-finite and wrong-rate inference', () => {
  for (const invalid of [NaN, -Infinity, Infinity, 2]) {
    const voice = sample();
    voice.audio[123] = invalid;
    assert.throws(() => encodeSpeech(voice));
  }
  for (const n of [0, 0.2, 1]) {
    const voice = sample();
    voice.audio.fill(n);
    assert.throws(() => encodeSpeech(voice));
  }
  const noise = sample();
  let n = 3;
  for (let i = 0; i < noise.audio.length; i++) {
    n = (n * 16807) % 2147483647;
    noise.audio[i] = (n / 2147483647 - 0.5) * 0.3;
  }
  assert.throws(() => encodeSpeech(noise));
  assert.throws(() => encodeSpeech({ ...sample(), sampling_rate: 16000 }));
});
test('validate 4.2.0 float audio before reusing an offline paper', () => {
  const audio = sample();
  const wav = new ArrayBuffer(44 + audio.audio.byteLength),
    v = new DataView(wav);
  new Uint8Array(wav).set(new Uint8Array(encodeSpeech(audio), 0, 44));
  v.setUint16(20, 3, true);
  v.setUint16(34, 32, true);
  v.setUint16(32, 4, true);
  v.setUint32(28, 96000, true);
  v.setUint32(4, wav.byteLength - 8, true);
  v.setUint32(40, wav.byteLength - 44, true);
  new Float32Array(wav, 44).set(audio.audio);
  assert.deepEqual(legacySpeech(wav), encodeSpeech(audio));
  v.setFloat32(64, NaN, true);
  assert.equal(legacySpeech(wav), null);
});
const candidates = () => [
  { device: 'webgpu', dtype: 'q8' },
  { device: 'webgpu', dtype: 'fp16' },
  { device: 'wasm', dtype: 'q8' },
];
test('GPU runtime corruption after warmup retries the identical request on CPU once and stays there', async () => {
  const calls = [],
    ready = [];
  const generate = await validatedEngine(
    candidates(),
    async ({ device }) => ({
      async generate(text, options) {
        calls.push([device, text, options.voice]);
        const voice = sample();
        if (device === 'webgpu' && text !== 'Ready.') voice.audio[2] = NaN;
        return voice;
      },
    }),
    (c) => ready.push(c.device),
  );
  const options = { voice: 'af_heart', speed: 1 };
  assert.equal(durationMs(await generate('Clinical findings.', options)), 1000);
  await generate('Next.', options);
  assert.deepEqual(ready, ['webgpu', 'wasm']);
  assert.deepEqual(
    calls.filter(([, text]) => text !== 'Ready.'),
    [
      ['webgpu', 'Clinical findings.', 'af_heart'],
      ['wasm', 'Clinical findings.', 'af_heart'],
      ['wasm', 'Next.', 'af_heart'],
    ],
  );
});
test('shader failure and bad warmup cannot mark a backend ready', async () => {
  const ready = [];
  await validatedEngine(
    candidates(),
    async ({ device, dtype }) => {
      if (device === 'webgpu' && dtype === 'q8') throw Error('shader failed');
      return {
        generate: async () =>
          device === 'wasm'
            ? sample()
            : { ...sample(), audio: new Float32Array(24000) },
      };
    },
    (c) => ready.push(c.device),
  );
  assert.deepEqual(ready, ['wasm']);
  await assert.rejects(
    validatedEngine(
      [{ device: 'wasm' }],
      async () => ({ generate: async () => null }),
      () => assert.fail(),
    ),
  );
});
test('short clips can fill a 90 second wall-clock reserve at 1.5x without counting holes', () => {
  const wav = encodeSpeech(sample());
  const queue = new Map(Array.from({ length: 135 }, (_, i) => [i, wav]));
  const { high, low, critical } = watermarks(90, 0.5, false, 8);
  assert.deepEqual([high, low, critical], [90000, 60000, 15000]);
  assert.equal(readyMs(queue, 0) / 1.5, high);
  queue.delete(90);
  assert.equal(readyMs(queue, 0) / 1.5, low);
  assert.ok(watermarks(90, 1.1, false, 8).low > low);
  assert.equal(watermarks(90, 0.5, false, 2).high, 60000);
  assert.equal(watermarks(90, 0.5, true, 8).high, 6000);
});

import { isWav } from '../src/pcm.js';
import { PriorityQueue } from '../src/session.js';
test('reject damaged persistent WAV data before crediting any seconds', () => {
  const wav = encodeSpeech(sample());
  assert.ok(isWav(wav));
  for (const offset of [0, 4, 8, 16, 20, 22, 24, 28, 32, 34, 36, 40]) {
    const broken = wav.slice(0);
    new DataView(broken).setUint16(offset, 0, true);
    assert.equal(isWav(broken), false);
  }
  const silent = wav.slice(0);
  new Uint8Array(silent, 44).fill(0);
  assert.equal(isWav(silent), false);
  assert.equal(isWav(wav.slice(0, -2)), false);
});
test('a seek retires pending lookahead and preserves shared running work', async () => {
  const q = new PriorityQueue(),
    calls = [];
  let release;
  const running = q.run('first', 1, () => new Promise((r) => (release = r)));
  const stale = q.run('stale', 2, () => calls.push('stale'));
  const offline = q.run('offline', 3, () => calls.push('offline'));
  q.dropPending();
  assert.equal(await stale, null);
  assert.equal(
    q.run('first', 0, () => calls.push('duplicate')),
    running,
  );
  const jump = q.run('jump', 0, () => calls.push('jump'));
  release(true);
  await Promise.all([running, jump, offline]);
  assert.deepEqual(calls, ['jump', 'offline']);
});
