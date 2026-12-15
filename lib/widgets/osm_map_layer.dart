import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_constants.dart';

/// Shared OpenStreetMap styling, tile layer, attribution, and external Maps link helpers.
class OsmMapStyle {
  const OsmMapStyle._();

  /// Dark-inverted cool slate matrix for dark mode and JoshiAO theme.
  /// Preserves water/park hue contrast while rendering crisp light road labels
  /// over a dark slate surface.
  static const ColorFilter darkMapFilter = ColorFilter.matrix(<double>[
    0.2339, -1.0299, -0.1040, 0, 239.5,
    -0.3061, -0.4899, -0.1040, 0, 243.5,
    -0.3061, -1.0299, 0.4360, 0, 249.5,
    0, 0, 0, 1, 0,
  ]);

  /// Subtle desaturated light-mode matrix so routes and pins stand out cleanly.
  static const ColorFilter lightMapFilter = ColorFilter.matrix(<double>[
    0.7244, 0.2503, 0.0253, 0, 0,
    0.0744, 0.9003, 0.0253, 0, 0,
    0.0744, 0.2503, 0.6753, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  static Color mapBackgroundColor(bool useDarkMap) {
    return useDarkMap ? const Color(0xFF141822) : const Color(0xFFEAE6DF);
  }

  /// 1x1 transparent PNG used so offline/failed tiles fall back cleanly to the
  /// map canvas background instead of rendering a broken image error widget.
  static final Uint8List _transparentPngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  static final ImageProvider<Object> offlineFallbackTileImage = MemoryImage(
    _transparentPngBytes,
  );

  static TileLayer buildTileLayer({
    required bool useDarkMap,
    ErrorTileCallBack? onTileError,
  }) {
    final filter = useDarkMap ? darkMapFilter : lightMapFilter;
    return TileLayer(
      urlTemplate: AppConstants.osmTileUrlTemplate,
      userAgentPackageName: AppConstants.osmUserAgentPackageName,
      maxNativeZoom: 19,
      maxZoom: 20,
      errorImage: offlineFallbackTileImage,
      errorTileCallback: onTileError,
      tileBuilder: (context, tileWidget, tile) {
        return ColorFiltered(
          colorFilter: filter,
          child: tileWidget,
        );
      },
    );
  }

  static Future<bool> openExternalGoogleMaps({
    required double latitude,
    required double longitude,
  }) async {
    final uri = AppConstants.externalGoogleMapsSearchUri(
      latitude: latitude,
      longitude: longitude,
    );
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static Future<void> openOsmCopyright() async {
    final uri = Uri.parse(AppConstants.osmCopyrightUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Compact OpenStreetMap attribution pill compliant with OSM tile usage policy.
class OsmAttributionBadge extends StatelessWidget {
  const OsmAttributionBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withAlpha(135),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: OsmMapStyle.openOsmCopyright,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          child: Text(
            '© OpenStreetMap contributors',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

