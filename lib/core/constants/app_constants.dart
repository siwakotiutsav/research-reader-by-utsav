class AppConstants {
  AppConstants._();

  static const String appName = 'Research Reader by Utsav';
  static const String shortAppName = 'Research Reader';
  static const String publisher = 'Utsav';
  static const String tagline = 'Read research. Naturally.';
  static const String version = '0.1.0-beta.1';
  static const String buildNumber = '1';
  static const String repoUrl =
      'https://github.com/siwakotiutsav/research-reader-by-utsav';
  static const String databaseName = 'research_reader_utsav.db';
  static const int databaseVersion = 2;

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
