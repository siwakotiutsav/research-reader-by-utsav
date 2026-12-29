class AppConstants {
  AppConstants._();

  static const String appName = 'Research Reader by Utsav';
  static const String shortAppName = 'Research Reader';
  static const String publisher = 'Utsav';
  static const String tagline = 'Read research. Naturally.';
  static const String version = '0.2.0';
  static const String buildNumber = '2';
  static const String githubOwner = 'siwakotiutsav';
  static const String githubRepo = 'research-reader-by-utsav';
  static const String repoUrl = 'https://github.com/$githubOwner/$githubRepo';
  static const String githubLatestReleaseApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static const String githubReleasesApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases';
  static const String databaseName = 'research_reader_utsav.db';
  static const int databaseVersion = 2;

  static const String defaultOllamaBaseUrl = 'http://127.0.0.1:11434';
  static const List<String> recommendedOllamaModels = [
    'qwen2.5:14b',
    'llama3.1:8b',
    'phi-4',
    'qwen2.5:7b',
    'llama3.2:latest',
  ];

  static const double minPlaybackSpeed = 0.5;
  static const double maxPlaybackSpeed = 2.5;
  static const double defaultPlaybackSpeed = 1.0;

  static const List<double> speedPresets = [
    0.75,
    0.9,
    1.0,
    1.15,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  static const List<int> sleepTimerMinutes = [5, 10, 15, 30, 45, 60];
}
