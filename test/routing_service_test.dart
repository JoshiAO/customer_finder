import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenea_customers/config/app_constants.dart';
import 'package:kenea_customers/services/routing_service.dart';
import 'package:latlong2/latlong.dart';

String _osrmOkResponse({
  required double distanceMeters,
  required double durationSeconds,
  String streetName = 'Maharlika Hwy',
}) {
  return json.encode({
    'code': 'Ok',
    'routes': [
      {
        'distance': distanceMeters,
        'duration': durationSeconds,
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            [120.9678, 15.4865],
            [120.9725, 15.4890],
          ],
        },
        'legs': [
          {
            'steps': [
              {'name': streetName},
            ],
          },
        ],
      },
    ],
  });
}

String _orsOkResponse({
  required double distanceMeters,
  required double durationSeconds,
}) {
  return json.encode({
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            [120.9678, 15.4865],
            [120.9725, 15.4890],
          ],
        },
        'properties': {
          'summary': {
            'distance': distanceMeters,
            'duration': durationSeconds,
          },
          'segments': [
            {
              'steps': [
                {'name': 'Burgos Ave'},
              ],
            },
          ],
        },
      },
    ],
  });
}

void main() {
  // ~575 meters apart
  const origin = LatLng(15.4865, 120.9678);
  const destination = LatLng(15.4890, 120.9725);

  group('AppConstants', () {
    test('builds external Google Maps search URL without API key', () {
      final uri = AppConstants.externalGoogleMapsSearchUri(
        latitude: 15.4865,
        longitude: 120.9678,
      );

      expect(
        uri.toString(),
        'https://www.google.com/maps/search/?api=1&query=15.4865,120.9678',
      );
    });

    test('treats placeholder ORS API key as inactive', () {
      expect(AppConstants.isOpenRouteServiceConfigured(), isFalse);
      expect(AppConstants.isOpenRouteServiceConfigured(''), isFalse);
      expect(
        AppConstants.isOpenRouteServiceConfigured('YOUR_ORS_API_KEY_HERE'),
        isFalse,
      );
      expect(
        AppConstants.isOpenRouteServiceConfigured('live-ors-key-123'),
        isTrue,
      );
    });
  });

  group('RoutingService', () {
    test('uses primary OSRM driving provider and sends User-Agent header', () async {
      final requestedUrls = <String>[];
      String? receivedUserAgent;

      final client = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        receivedUserAgent = request.headers['User-Agent'];
        return http.Response(
          _osrmOkResponse(distanceMeters: 700, durationSeconds: 95),
          200,
        );
      });

      final service = RoutingService(client: client);
      final result = await service.getDrivingRoute(
        origin: origin,
        destination: destination,
      );

      expect(result.provider, AppConstants.osrmPrimaryDrivingBaseUrl);
      expect(result.profile, 'driving');
      expect(result.usedDetourRecovery, isFalse);
      expect(result.displaySource, 'OSRM Driving');
      expect(result.distanceMeters, 700);
      expect(result.suggestions, ['Take Maharlika Hwy']);
      expect(requestedUrls.length, 1);
      expect(receivedUserAgent, AppConstants.httpUserAgent);
    });

    test('falls back to OSM DE Car when primary OSRM fails', () async {
      final requestedUrls = <String>[];

      final client = MockClient((request) async {
        final url = request.url.toString();
        requestedUrls.add(url);
        if (url.startsWith(AppConstants.osrmPrimaryDrivingBaseUrl)) {
          return http.Response('Service Unavailable', 503);
        }
        if (url.startsWith(AppConstants.osrmFallbackDrivingBaseUrl)) {
          return http.Response(
            _osrmOkResponse(distanceMeters: 740, durationSeconds: 100),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final service = RoutingService(client: client);
      final result = await service.getDrivingRoute(
        origin: origin,
        destination: destination,
      );

      expect(result.provider, AppConstants.osrmFallbackDrivingBaseUrl);
      expect(result.displaySource, 'OSM DE Car');
      expect(result.usedDetourRecovery, isFalse);
      expect(requestedUrls.length, 2);
    });

    test('recovers via shortest non-one-way profile when driving detour is excessive', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.startsWith(AppConstants.osrmPrimaryDrivingBaseUrl)) {
          // 2500m vs ~575m straight line (> 4x ratio and > 400m excess)
          return http.Response(
            _osrmOkResponse(distanceMeters: 2500, durationSeconds: 360),
            200,
          );
        }
        if (url.startsWith(AppConstants.osrmDetourRecoveryBikeBaseUrl)) {
          return http.Response(
            _osrmOkResponse(
              distanceMeters: 680,
              durationSeconds: 140,
              streetName: 'Rizal St',
            ),
            200,
          );
        }
        if (url.startsWith(AppConstants.osrmDetourRecoveryFootBaseUrl)) {
          return http.Response(
            _osrmOkResponse(
              distanceMeters: 620,
              durationSeconds: 450,
              streetName: 'Alley 3',
            ),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final service = RoutingService(client: client);
      final result = await service.getDrivingRoute(
        origin: origin,
        destination: destination,
      );

      expect(result.provider, AppConstants.osrmDetourRecoveryFootBaseUrl);
      expect(result.profile, 'foot');
      expect(result.usedDetourRecovery, isTrue);
      expect(result.displaySource, 'OSM DE Foot (detour recovery)');
      expect(result.distanceMeters, 620);
    });

    test('recovers via bike/foot when all driving providers fail', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.startsWith(AppConstants.osrmPrimaryDrivingBaseUrl) ||
            url.startsWith(AppConstants.osrmFallbackDrivingBaseUrl)) {
          return http.Response('{"code":"NoRoute"}', 200);
        }
        if (url.startsWith(AppConstants.osrmDetourRecoveryBikeBaseUrl)) {
          return http.Response(
            _osrmOkResponse(distanceMeters: 690, durationSeconds: 150),
            200,
          );
        }
        return http.Response('Unavailable', 503);
      });

      final service = RoutingService(client: client);
      final result = await service.getDrivingRoute(
        origin: origin,
        destination: destination,
      );

      expect(result.provider, AppConstants.osrmDetourRecoveryBikeBaseUrl);
      expect(result.profile, 'bike');
      expect(result.usedDetourRecovery, isTrue);
      expect(result.displaySource, 'OSM DE Bike (detour recovery)');
    });

    test('skips OpenRouteService when placeholder key is set', () async {
      final requestedUrls = <String>[];

      final client = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        return http.Response('Service Unavailable', 503);
      });

      final service = RoutingService(client: client);

      await expectLater(
        service.getDrivingRoute(origin: origin, destination: destination),
        throwsException,
      );

      expect(
        requestedUrls.any(
          (url) => url.startsWith(AppConstants.openRouteServiceBaseUrl),
        ),
        isFalse,
      );
    });

    test('uses OpenRouteService fallback when configured and all OSRM providers fail', () async {
      String? authHeader;

      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.startsWith(AppConstants.openRouteServiceBaseUrl)) {
          authHeader = request.headers['Authorization'];
          return http.Response(
            _orsOkResponse(distanceMeters: 710, durationSeconds: 98),
            200,
          );
        }
        return http.Response('Service Unavailable', 503);
      });

      final service = RoutingService(
        client: client,
        openRouteServiceApiKey: 'test-ors-api-key',
      );
      final result = await service.getDrivingRoute(
        origin: origin,
        destination: destination,
      );

      expect(result.provider, AppConstants.openRouteServiceBaseUrl);
      expect(result.displaySource, 'OpenRouteService');
      expect(result.distanceMeters, 710);
      expect(result.suggestions, ['Take Burgos Ave']);
      expect(authHeader, 'test-ors-api-key');
    });
  });
}

