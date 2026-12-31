# Local speech engines in 4.2

## Native

The [catalog](../lib/speech_engine/voice_catalog.dart) includes the shared Sherpa-ONNX Kokoro v1.0 INT8 pack (Heart, Bella, Michael, Emma and George), Piper VITS voices and system speech. Download neural voices while online from the [Sherpa model releases](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models). For system speech install and select an offline voice in OS settings. Availability and behavior depend on the device.

The worker requests XNNPACK on Android or experimental NNAPI if enabled, DirectML on Windows and CPU on Linux and macOS. The direct Sherpa path uses CPU. XNNPACK runs on CPU. Provider requests and badges alone do not prove hardware acceleration. Libraries, driver support and fallback determine which operations run on a GPU. No native accelerator was benchmarked for this release.

## Web

Kokoro runs in a worker. The browser can attempt WebGPU with FP16 or quantized weights and fall back to WASM. First use needs a network connection for model and voice assets. Allow warm-up before judging performance. Production Pages does not provide cross-origin isolation in the tested configuration, so do not assume multithreaded WASM. The [benchmark](4.2-performance.md) used single-threaded WASM.

For travel, disable clear-on-close, select **Download full audio offline**, wait for completion, then test reopening the same PDF offline in the same profile. Changing pronunciation or voice may require new audio. Clearing browser data removes cached resources.
