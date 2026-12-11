import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme.dart';

/// Whether to load map tiles. Overridden to false in widget tests (no network).
final mapTilesEnabledProvider = Provider<bool>((_) => true);

/// Initial viewport only (approximate city centre), not a data point: nothing is placed here.
const cabadbaranViewCenter = LatLng(9.1236, 125.5347);

/// OpenStreetMap base map with the required attribution.
/// Note: the public OSM tile servers are for light use; a production deployment with heavy traffic should use its own
/// tile server or a provider that permits it (see docs/architecture).
class BaseMap extends ConsumerWidget {
  const BaseMap({super.key, this.children = const [], this.center = cabadbaranViewCenter, this.zoom = 13, this.onTap, this.controller, this.fit, this.interactive = true});
  final List<Widget> children;
  final LatLng center;
  final double zoom;
  final void Function(LatLng point)? onTap;
  final MapController? controller;
  final CameraFit? fit;
  final bool interactive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = ref.watch(mapTilesEnabledProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppSpacing.radius),
      child: FlutterMap(
        mapController: controller,
        options: MapOptions(
          initialCenter: center,
          initialZoom: zoom,
          initialCameraFit: fit,
          minZoom: 5,
          maxZoom: 18,
          interactionOptions: InteractionOptions(flags: interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none),
          onTap: onTap == null ? null : (_, p) => onTap!(p),
        ),
        children: [
          if (tiles)
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'trabaho_ug_asenso')
          else
            const ColoredBox(color: Color(0xFFE8EEF2)),
          ...children,
          SimpleAttributionLayer.singleLink(text: '© OpenStreetMap contributors'),
        ],
      ),
    );
  }
}

Widget pinMarkerIcon(Color color, {IconData icon = Icons.location_on, double size = 36}) =>
    Icon(icon, color: color, size: size, shadows: const [Shadow(blurRadius: 3, color: Colors.black38)]);

/// Opens a map; tapping places the pin. Returns the chosen point, or null if cancelled.
Future<LatLng?> showPinPicker(BuildContext context, {LatLng? initial}) => showDialog<LatLng>(
      context: context,
      builder: (c) => _PinPickerDialog(initial: initial),
    );

class _PinPickerDialog extends StatefulWidget {
  const _PinPickerDialog({this.initial});
  final LatLng? initial;
  @override
  State<_PinPickerDialog> createState() => _PinPickerDialogState();
}

class _PinPickerDialogState extends State<_PinPickerDialog> {
  late LatLng? _point = widget.initial;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: const Text('Pick the location'),
      content: SizedBox(
        width: size.width < 700 ? size.width * 0.9 : 640,
        height: size.height < 700 ? size.height * 0.55 : 440,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Tap the map where the entrance is. Zoom in for accuracy. PESO verifies pins before they appear on public maps.',
              style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: BaseMap(
              center: widget.initial ?? cabadbaranViewCenter,
              zoom: widget.initial == null ? 13 : 17,
              onTap: (p) => setState(() => _point = p),
              children: [
                if (_point != null)
                  MarkerLayer(markers: [
                    Marker(point: _point!, width: 40, height: 40, alignment: Alignment.topCenter, child: pinMarkerIcon(AppColors.danger, size: 40)),
                  ]),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(_point == null ? 'No point selected' : 'Selected: ${_point!.latitude.toStringAsFixed(6)}, ${_point!.longitude.toStringAsFixed(6)}'),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _point == null ? null : () => Navigator.pop(context, _point), child: const Text('Use this location')),
      ],
    );
  }
}

/// Button for forms with latitude/longitude fields: fills them from the map picker.
class PinPickerButton extends StatelessWidget {
  const PinPickerButton({super.key, required this.lat, required this.lng, this.onChanged});
  final TextEditingController lat, lng;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.map_outlined),
          label: const Text('Pick on map'),
          onPressed: () async {
            final a = double.tryParse(lat.text.trim()), b = double.tryParse(lng.text.trim());
            final p = await showPinPicker(context, initial: a != null && b != null ? LatLng(a, b) : null);
            if (p == null) return;
            lat.text = p.latitude.toStringAsFixed(6);
            lng.text = p.longitude.toStringAsFixed(6);
            onChanged?.call();
          },
        ),
        if (lat.text.trim().isNotEmpty)
          TextButton(
            onPressed: () {
              lat.clear();
              lng.clear();
              onChanged?.call();
            },
            child: const Text('Remove pin'),
          ),
      ]);
}
