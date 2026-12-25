class AppConfig {
  AppConfig._();

  /// Root for panel API and subscription traffic, without a trailing slash.
  static const String apiBase = 'https://983api.lxiaohei.online';

  static String get apiV1Base => '$apiBase/api/v1/';

  static String turnstileUrl(String siteKey) =>
      '$apiBase/turnstile.html?sitekey=${Uri.encodeQueryComponent(siteKey)}';
}
