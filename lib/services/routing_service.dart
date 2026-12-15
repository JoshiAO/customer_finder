import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/app_constants.dart';

class RouteResult {
  final List<LatLng> points;
  final double? distanceMeters;
  final double? durationSeconds;
  final String provider;
  final String providerLabel;
  final String profile;
  final bool usedDetourRecovery;
  final List<String> suggestions;

  const RouteResult({
    required this.points,
    required this.provider,
    this.providerLabel = '',
    this.profile = 'driving',
    this.usedDetourRecovery = false,
    this.distanceMeters,
    this.durationSeconds,
    this.suggestions = const [],
  });

  String get displaySource {
    final base = providerLabel.isNotEmpty ? providerLabel : provider;
    if (usedDetourRecovery) {
      return '$base (detour recovery)';
    }
    return base;
  }
}

class _OsrmEndpoint {
  const _OsrmEndpoint({
    required this.baseUrl,
    required this.profile,
    required this.label,
  });

  final String baseUrl;
  final String profile;
  final String label;
}

class RoutingService {
  static const List<_OsrmEndpoint> _drivingEndpoints = [
    _OsrmEndpoint(
      baseUrl: AppConstants.osrmPrimaryDrivingBaseUrl,
      profile: 'driving',
      label: 'OSRM Driving',
    ),
    _OsrmEndpoint(
      baseUrl: AppConstants.osrmFallbackDrivingBaseUrl,
      profile: 'driving',
      label: 'OSM DE Car',
    ),
  ];

  static const List<_OsrmEndpoint> _detourRecoveryEndpoints = [
    _OsrmEndpoint(
      baseUrl: AppConstants.osrmDetourRecoveryBikeBaseUrl,
      profile: 'bike',
      label: 'OSM DE Bike',
    ),
    _OsrmEndpoint(
      baseUrl: AppConstants.osrmDetourRecoveryFootBaseUrl,
      profile: 'foot',
      label: 'OSM DE Foot',
    ),
  ];

  /// Trigger detour recovery if a driving route is more than 2.2x straight-line
  /// distance and adds at least 400 meters of detour.
  static const double defaultDetourRatioThreshold = 2.2;
  static const double defaultMinExcessDetourMeters = 400.0;

  /// Only replace a valid driving route with a bike/foot recovery route when
  /// the recovery route is meaningfully shorter (at least 20% shorter).
  static const double _detourImprovementFactor = 0.80;

  final http.Client? _client;
  final String _openRouteServiceApiKey;
  final double detourRatioThreshold;
  final double minExcessDetourMeters;

  const RoutingService({
    http.Client? client,
    String openRouteServiceApiKey = AppConstants.openRouteServiceApiKey,
    this.detourRatioThreshold = defaultDetourRatioThreshold,
    this.minExcessDetourMeters = defaultMinExcessDetourMeters,
  })  : _client = client,
        _openRouteServiceApiKey = openRouteServiceApiKey;

  Map<String, String> get _defaultHeaders => const {
        'User-Agent': AppConstants.httpUserAgent,
        'Accept': 'application/json',
      };

  static double straightLineDistanceMeters(LatLng a, LatLng b) {
    const earthRadiusMeters = 6371000.0;
    final dLat = _toRadians(b.latitude - a.latitude);
    final dLon = _toRadians(b.longitude - a.longitude);
    final lat1 = _toRadians(a.latitude);
    final lat2 = _toRadians(b.latitude);

    final sinHalfLat = math.sin(dLat / 2);
    final sinHalfLon = math.sin(dLon / 2);
    final h = sinHalfLat * sinHalfLat +
        math.cos(lat1) * math.cos(lat2) * sinHalfLon * sinHalfLon;
    final c = 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
    return earthRadiusMeters * c;
  }

  static double _toRadians(double degrees) => degrees * math.pi / 180.0;

  bool _isExcessiveDetour({
    required double? routeDistanceMeters,
    required double straightLineMeters,
  }) {
    if (routeDistanceMeters == null || straightLineMeters <= 0) return false;
    final excessMeters = routeDistanceMeters - straightLineMeters;
    return excessMeters >= minExcessDetourMeters &&
        routeDistanceMeters >= straightLineMeters * detourRatioThreshold;
  }

  Future<RouteResult> getDrivingRoute({
    required LatLng origin,
    required LatLng destination,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final ownClient = _client == null;
    final client = _client ?? http.Client();

    try {
      final straightLineMeters = straightLineDistanceMeters(origin, destination);
      Object? lastError;
      RouteResult? drivingRoute;

      for (final endpoint in _drivingEndpoints) {
        try {
          drivingRoute = await _fetchOsrmRoute(
            client: client,
            endpoint: endpoint,
            origin: origin,
            destination: destination,
            timeout: timeout,
            usedDetourRecovery: false,
          );
          break;
        } catch (e) {
          lastError = e;
        }
      }

      final shouldAttemptDetourRecovery = drivingRoute == null ||
          _isExcessiveDetour(
            routeDistanceMeters: drivingRoute.distanceMeters,
            straightLineMeters: straightLineMeters,
          );

      if (shouldAttemptDetourRecovery) {
        final recoveryCandidates = await Future.wait<RouteResult?>(
          _detourRecoveryEndpoints.map((endpoint) async {
            try {
              return await _fetchOsrmRoute(
                client: client,
                endpoint: endpoint,
                origin: origin,
                destination: destination,
                timeout: timeout,
                usedDetourRecovery: true,
              );
            } catch (e) {
              lastError = e;
              return null;
            }
          }),
        );

        final bestRecovery = _pickShortestRoute(
          recoveryCandidates.whereType<RouteResult>().toList(),
        );

        if (bestRecovery != null) {
          if (drivingRoute == null) {
            return bestRecovery;
          }

          final drivingDistance = drivingRoute.distanceMeters;
          final recoveryDistance = bestRecovery.distanceMeters;
          if (drivingDistance != null &&
              recoveryDistance != null &&
              recoveryDistance <= drivingDistance * _detourImprovementFactor) {
            return bestRecovery;
          }
        }
      }

      if (drivingRoute != null) {
        return drivingRoute;
      }

      if (AppConstants.isOpenRouteServiceConfigured(_openRouteServiceApiKey)) {
        try {
          return await _fetchOpenRouteServiceRoute(
            client: client,
            origin: origin,
            destination: destination,
            timeout: timeout,
          );
        } catch (e) {
          lastError = e;
        }
      }

      throw Exception('All routing providers failed: $lastError');
    } finally {
      if (ownClient) {
        client.close();
      }
    }
  }

  RouteResult? _pickShortestRoute(List<RouteResult> candidates) {
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final distA = a.distanceMeters ?? double.infinity;
      final distB = b.distanceMeters ?? double.infinity;
      return distA.compareTo(distB);
    });
    return candidates.first;
  }

  Future<RouteResult> _fetchOsrmRoute({
    required http.Client client,
    required _OsrmEndpoint endpoint,
    required LatLng origin,
    required LatLng destination,
    required Duration timeout,
    required bool usedDetourRecovery,
  }) async {
    final uri = Uri.parse(
      '${endpoint.baseUrl}/route/v1/${endpoint.profile}/'
      '${origin.longitude},${origin.latitude};'
      '${destination.longitude},${destination.latitude}'
      '?overview=full&geometries=geojson&steps=true&alternatives=false',
    );

    final response = await client
        .get(uri, headers: _defaultHeaders)
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }

    final payload = json.decode(response.body) as Map<String, dynamic>;
    if (payload['code'] != 'Ok') {
      throw Exception('Routing response code: ${payload['code']}');
    }

    final routes = (payload['routes'] as List<dynamic>? ?? const []);
    if (routes.isEmpty) {
      throw Exception('No routes returned');
    }

    final route = routes.first as Map<String, dynamic>;
    final geometry = route['geometry'] as Map<String, dynamic>?;
    final coordinates =
        (geometry?['coordinates'] as List<dynamic>? ?? const []);

    final points = _parseGeoJsonCoordinates(coordinates);
    if (points.length < 2) {
      throw Exception('Route geometry is empty');
    }

    final suggestions = <String>[];
    final seen = <String>{};
    final legs = (route['legs'] as List<dynamic>? ?? const []);
    for (final leg in legs) {
      if (leg is! Map<String, dynamic>) continue;
      final steps = (leg['steps'] as List<dynamic>? ?? const []);
      for (final step in steps) {
        if (step is! Map<String, dynamic>) continue;
        final name = (step['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        if (seen.add(name)) {
          suggestions.add('Take $name');
        }
        if (suggestions.length >= 3) break;
      }
      if (suggestions.length >= 3) break;
    }

    return RouteResult(
      points: points,
      distanceMeters: (route['distance'] as num?)?.toDouble(),
      durationSeconds: (route['duration'] as num?)?.toDouble(),
      provider: endpoint.baseUrl,
      providerLabel: endpoint.label,
      profile: endpoint.profile,
      usedDetourRecovery: usedDetourRecovery,
      suggestions: suggestions,
    );
  }

  Future<RouteResult> _fetchOpenRouteServiceRoute({
    required http.Client client,
    required LatLng origin,
    required LatLng destination,
    required Duration timeout,
  }) async {
    final uri = Uri.parse(
      '${AppConstants.openRouteServiceBaseUrl}/v2/directions/driving-car/geojson',
    );

    final response = await client
        .post(
          uri,
          headers: {
            ..._defaultHeaders,
            'Authorization': _openRouteServiceApiKey.trim(),
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: json.encode({
            'coordinates': [
              [origin.longitude, origin.latitude],
              [destination.longitude, destination.latitude],
            ],
          }),
        )
        .timeout(timeout);

    if (response.statusCode != 200) {
      throw Exception('ORS HTTP ${response.statusCode}');
    }

    final payload = json.decode(response.body) as Map<String, dynamic>;
    final features = (payload['features'] as List<dynamic>? ?? const []);
    if (features.isEmpty) {
      throw Exception('ORS returned no routes');
    }

    final feature = features.first as Map<String, dynamic>;
    final geometry = feature['geometry'] as Map<String, dynamic>?;
    final coordinates =
        (geometry?['coordinates'] as List<dynamic>? ?? const []);
    final points = _parseGeoJsonCoordinates(coordinates);
    if (points.length < 2) {
      throw Exception('ORS route geometry is empty');
    }

    final properties = feature['properties'] as Map<String, dynamic>?;
    final summary = properties?['summary'] as Map<String, dynamic>?;

    final suggestions = <String>[];
    final seen = <String>{};
    final segments = (properties?['segments'] as List<dynamic>? ?? const []);
    for (final segment in segments) {
      if (segment is! Map<String, dynamic>) continue;
      final steps = (segment['steps'] as List<dynamic>? ?? const []);
      for (final step in steps) {
        if (step is! Map<String, dynamic>) continue;
        final name = (step['name'] as String? ?? '').trim();
        if (name.isEmpty || name == '-') continue;
        if (seen.add(name)) {
          suggestions.add('Take $name');
        }
        if (suggestions.length >= 3) break;
      }
      if (suggestions.length >= 3) break;
    }

    return RouteResult(
      points: points,
      distanceMeters: (summary?['distance'] as num?)?.toDouble(),
      durationSeconds: (summary?['duration'] as num?)?.toDouble(),
      provider: AppConstants.openRouteServiceBaseUrl,
      providerLabel: 'OpenRouteService',
      profile: 'driving',
      usedDetourRecovery: false,
      suggestions: suggestions,
    );
  }

  List<LatLng> _parseGeoJsonCoordinates(List<dynamic> coordinates) {
    final points = <LatLng>[];
    for (final pair in coordinates) {
      if (pair is! List || pair.length < 2) continue;
      final lng = (pair[0] as num?)?.toDouble();
      final lat = (pair[1] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      points.add(LatLng(lat, lng));
    }
    return points;
  }
}
