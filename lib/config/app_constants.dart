class AppConstants {
  const AppConstants._();

  // OpenStreetMap Standard Tile Server (free, no API key required)
  static const String osmTileUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String osmCopyrightUrl =
      'https://www.openstreetmap.org/copyright';
  static const String osmUserAgentPackageName = 'com.kenea.customers';
  static const String httpUserAgent =
      'KeneaCustomerFinder/1.0 (com.kenea.customers)';

  // OSRM Road Routing endpoints (free, no API key required)
  static const String osrmPrimaryDrivingBaseUrl =
      'https://router.project-osrm.org';
  static const String osrmFallbackDrivingBaseUrl =
      'https://routing.openstreetmap.de/routed-car';

  // Non-one-way OSM road profiles for detour recovery
  static const String osrmDetourRecoveryBikeBaseUrl =
      'https://routing.openstreetmap.de/routed-bike';
  static const String osrmDetourRecoveryFootBaseUrl =
      'https://routing.openstreetmap.de/routed-foot';

  // Optional OpenRouteService fallback (inactive while placeholder key is set)
  static const String openRouteServiceBaseUrl =
      'https://api.openrouteservice.org';
  static const String openRouteServiceApiKeyPlaceholder =
      'YOUR_ORS_API_KEY_HERE';
  static const String openRouteServiceApiKey = openRouteServiceApiKeyPlaceholder;

  static bool isOpenRouteServiceConfigured([String? apiKey]) {
    final effectiveKey = (apiKey ?? openRouteServiceApiKey).trim();
    return effectiveKey.isNotEmpty &&
        effectiveKey != openRouteServiceApiKeyPlaceholder;
  }

  /// Plain external Google Maps link — no Google Maps API key required.
  static Uri externalGoogleMapsSearchUri({
    required double latitude,
    required double longitude,
  }) {
    return Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude',
    );
  }
}

