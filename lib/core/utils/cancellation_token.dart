/// Lightweight cooperative cancellation token (similar to JS AbortController)
/// used across background PDF parsing, Ollama AI summarization, voice model
/// downloads, and TTS synthesis queues.
class CancellationToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final copy = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final fn in copy) {
      try {
        fn();
      } catch (_) {}
    }
  }

  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void throwIfCancelled() {
    if (_isCancelled) {
      throw const CancelledException();
    }
  }
}

class CancelledException implements Exception {
  const CancelledException([this.message = 'Operation cancelled']);

  final String message;

  @override
  String toString() => message;
}
