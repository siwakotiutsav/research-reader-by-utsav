# Local speech engines in 4.5

## Native

The [catalog](../lib/speech_engine/voice_catalog.dart) includes the shared Sherpa-ONNX Kokoro v1.0 INT8 pack (Heart, Bella, Michael, Emma and George), Piper VITS voices and system speech. Download neural voices while online from the [Sherpa model releases](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models). For system speech install and select an offline voice in OS settings. Availability and behavior depend on the device.

The worker requests XNNPACK on Android or experimental NNAPI if enabled, DirectML on Windows and CPU on Linux and macOS. The direct Sherpa path uses CPU. XNNPACK runs on CPU. Provider requests and badges alone do not prove hardware acceleration. Libraries, driver support and fallback determine which operations run on a GPU. No native accelerator was benchmarked for this release.

## Web

Kokoro runs in a worker. Auto requests a high-performance WebGPU adapter and tries q8, then FP16 on compatible adapters. WASM q8 uses multiple threads when isolated and falls back to a single thread. Both startup and generated clips must pass waveform checks. On a failed accelerated generation the worker retries that text on CPU. If an accelerated request hangs, a 90-second watchdog replaces its worker. A CPU request times out after 180 seconds. The app cannot detect every audible artifact or measure driver output. Use CPU/WASM if WebGPU sounds unusual.

The worker checks sample rate, finite values, level, clipping, DC offset and first-difference energy. It writes 24 kHz mono PCM16 and the player checks the WAV header and samples before admitting a clip. These checks reject gross corruption. They do not filter the voice. WebGPU and CPU modes use separate recording keys to prevent suspect output following a switch to CPU. Speed changes reuse recordings. Older float recordings are checked and converted on offline cache misses.

An RTF of 1 means generating one second of audio takes one second. Multiply by playback speed to estimate demand. Above 1, fresh synthesis will eventually exhaust a finite reserve. Prepare the entire paper before listening for the most reliable playback on a slower CPU.

First use needs a network connection for model and voice assets. Allow warm-up before judging performance. The first visit to GitHub Pages can use single-threaded WASM. Once the service worker controls navigation, reloading enables cross-origin isolation in supported browsers. The [benchmark](4.2-performance.md) used single-threaded WASM.

For travel, disable clear-on-close, select **Download full audio offline**, wait for completion, then test reopening the same PDF offline in the same profile. Changing pronunciation or voice may require new audio. Clearing browser data removes cached resources.
