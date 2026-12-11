/// Build-time configuration. Override with:
///   flutter run -d chrome --dart-define=API_BASE_URL=https://api.example.org
class AppConfig {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:4000',
  );

  static const appName = 'Trabaho ug Asenso';
  static const tagline = 'Community employment, skills and livelihood opportunities for Cabadbaran City';
}
