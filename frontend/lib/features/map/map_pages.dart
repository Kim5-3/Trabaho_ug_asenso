import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../core/api/api_client.dart';
import '../../core/reference_data.dart';
import '../../core/theme.dart';
import '../../shared/form_helpers.dart';
import '../../shared/labels.dart';
import '../../shared/widgets.dart';
import '../auth/auth_controller.dart';
import '../dashboard/app_shell.dart';
import '../jobs/job_widgets.dart' show PublicScaffold;
import '../profile/profile_controller.dart' show Json;
import 'map_widgets.dart';

const layerLabels = {'jobs': 'Open jobs', 'training': 'Training venues', 'livelihood': 'Livelihood offices', 'services': 'Service points'};
const layerColors = {'jobs': AppColors.blue, 'training': AppColors.green, 'livelihood': AppColors.amber, 'services': AppColors.navy};
const layerIcons = {
  'jobs': Icons.work,
  'training': Icons.school,
  'livelihood': Icons.volunteer_activism,
  'services': Icons.account_balance,
};
const locationTypeLabels = {
  'peso_office': 'PESO office',
  'barangay_hall': 'Barangay hall',
  'livelihood_office': 'Livelihood office',
  'training_center': 'Training centre',
  'government_office': 'Government office',
  'other': 'Other',
};

final mapFeaturesProvider = FutureProvider.autoDispose.family<Json, String>((ref, layers) async {
  return await ref.read(apiClientProvider).get('/map/features', query: {'layers': layers}) as Json;
});

LatLng _pointOf(Json f) {
  final c = (f['geometry']['coordinates'] as List).cast<num>();
  return LatLng(c[1].toDouble(), c[0].toDouble());
}

/// Public map: open jobs, training venues, livelihood offices and service points with verified pins.
class PublicMapPage extends ConsumerStatefulWidget {
  const PublicMapPage({super.key});
  @override
  ConsumerState<PublicMapPage> createState() => _PublicMapPageState();
}

class _PublicMapPageState extends ConsumerState<PublicMapPage> {
  final _layers = <String>{...layerLabels.keys};

  void _showItems(Json f) {
    final layer = f['properties']['layer'] as String;
    final items = (f['properties']['items'] as List).cast<Json>();
    final count = f['properties']['count'] as int;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: AppSpacing.md), children: [
          ListTile(
            leading: Icon(layerIcons[layer], color: layerColors[layer]),
            title: Text(layerLabels[layer]!, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('$count at this location'),
          ),
          for (final i in items)
            ListTile(
              title: Text(i['title'] ?? ''),
              subtitle: Text([
                if (i['locationType'] != null) labelOf(locationTypeLabels, i['locationType']),
                if ((i['subtitle'] ?? '').toString().isNotEmpty) i['subtitle'],
              ].join(' · ')),
              trailing: i['link'] == null ? null : const Icon(Icons.chevron_right),
              onTap: i['link'] == null
                  ? null
                  : () {
                      Navigator.pop(c);
                      context.go(i['link']);
                    },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = (layerLabels.keys.where(_layers.contains)).join(',');
    final async = _layers.isEmpty ? null : ref.watch(mapFeaturesProvider(key));
    final height = (MediaQuery.sizeOf(context).height * 0.62).clamp(320.0, 720.0);
    return PublicScaffold(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Opportunity map', subtitle: 'Only locations checked by PESO are shown. Residents are never placed on the map.'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in layerLabels.entries)
            FilterChip(
              avatar: Icon(layerIcons[e.key], size: 18, color: layerColors[e.key]),
              label: Text(e.value),
              selected: _layers.contains(e.key),
              onSelected: (v) => setState(() => v ? _layers.add(e.key) : _layers.remove(e.key)),
            ),
        ]),
        const SizedBox(height: AppSpacing.md),
        if (async == null)
          const MessageBanner.info('Choose at least one layer.')
        else
          async.when(
            loading: () => SizedBox(height: height, child: const Center(child: CircularProgressIndicator())),
            error: (e, _) => MessageBanner.error('Could not load the map: $e'),
            data: (body) {
              final features = (body['features'] as List).cast<Json>();
              final unmapped = (body['unmapped'] as Map).cast<String, dynamic>();
              final points = features.map(_pointOf).toList();
              final notes = [
                for (final e in unmapped.entries)
                  if ((e.value as int) > 0) '${e.value} ${layerLabels[e.key]!.toLowerCase()} without a verified location',
              ];
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(
                  height: height,
                  child: BaseMap(
                    key: ValueKey(key),
                    fit: points.length > 1
                        ? CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(48), maxZoom: 16)
                        : null,
                    center: points.length == 1 ? points.first : cabadbaranViewCenter,
                    zoom: points.length == 1 ? 15 : 13,
                    children: [
                      MarkerLayer(markers: [
                        for (final f in features)
                          Marker(
                            point: _pointOf(f),
                            width: 44,
                            height: 44,
                            alignment: Alignment.topCenter,
                            child: Semantics(
                              button: true,
                              label: '${layerLabels[f['properties']['layer']]}: ${f['properties']['count']}',
                              child: GestureDetector(
                                onTap: () => _showItems(f),
                                child: Stack(alignment: Alignment.topRight, children: [
                                  pinMarkerIcon(layerColors[f['properties']['layer']]!, size: 40),
                                  if ((f['properties']['count'] as int) > 1)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10),
                                          border: Border.all(color: layerColors[f['properties']['layer']]!)),
                                      child: Text('${f['properties']['count']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                    ),
                                ]),
                              ),
                            ),
                          ),
                      ]),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(features.isEmpty ? 'No verified locations to show for these layers yet.' : 'Tap a pin to see what is there.',
                    style: const TextStyle(color: AppColors.textMuted)),
                if (notes.isNotEmpty)
                  Text('Not on the map: ${notes.join('; ')}. They are still listed on the search pages.',
                      style: const TextStyle(color: AppColors.textMuted)),
              ]);
            },
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- PESO: pins and service locations

final _pendingProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/map/pins/pending', query: {'pageSize': 100}) as Json,
);
final _servicesProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final body = await ref.read(apiClientProvider).get('/map/service-locations') as Json;
  return (body['data'] as List).cast<Json>();
});

const _entityLabels = {
  'business': 'Business',
  'training_provider': 'Training provider',
  'livelihood_provider': 'Livelihood provider',
  'vacancy': 'Job vacancy',
  'training_program': 'Training programme',
  'service_location': 'Service location',
};

class MapAdminPage extends ConsumerStatefulWidget {
  const MapAdminPage({super.key, this.tab = 'pins'});
  final String tab;
  @override
  ConsumerState<MapAdminPage> createState() => _MapAdminPageState();
}

class _MapAdminPageState extends ConsumerState<MapAdminPage> {
  late String _tab = widget.tab;
  Json? _selected;
  final _controller = MapController();

  Future<void> _decide(Json p, String decision) async {
    try {
      await ref.read(apiClientProvider).post('/map/pins/decision', {'entityType': p['entity_type'], 'id': p['id'], 'decision': decision});
      ref.invalidate(_pendingProvider);
      ref.invalidate(_servicesProvider);
      setState(() => _selected = null);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(decision == 'verify' ? 'Pin verified' : 'Pin removed')));
      }
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _editService([Json? existing]) async {
    final barangays = await ref.read(barangaysProvider.future);
    if (!mounted) return;
    final s = existing ?? const <String, dynamic>{};
    TextEditingController t(String k) => TextEditingController(text: s[k]?.toString() ?? '');
    final name = t('name'), address = t('address'), contact = t('contact_info'), hours = t('office_hours');
    final lat = t('latitude'), lng = t('longitude');
    String type = s['location_type'] ?? 'peso_office';
    int? barangayId = s['barangay_id'];
    bool active = s['is_active'] ?? true;
    final api = ref.read(apiClientProvider);
    final ok = await FormDialog.show(
      context,
      title: existing == null ? 'Add a service location' : 'Edit service location',
      onSubmit: () async {
        final body = {
          'name': name.text.trim(),
          'locationType': type,
          'address': address.text.trim().isEmpty ? null : address.text.trim(),
          'barangayId': barangayId,
          'contactInfo': contact.text.trim().isEmpty ? null : contact.text.trim(),
          'officeHours': hours.text.trim().isEmpty ? null : hours.text.trim(),
          'isActive': active,
          'latitude': double.tryParse(lat.text.trim()),
          'longitude': double.tryParse(lng.text.trim()),
        };
        existing == null ? await api.post('/map/service-locations', body) : await api.put('/map/service-locations/${existing['id']}', body);
      },
      builder: (context, setState) => [
        TextFormField(controller: name, decoration: const InputDecoration(labelText: 'Name'), validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
        formGap,
        FieldPair(
          SelectField<String>(label: 'Type', value: type, required: true, options: locationTypeLabels, onChanged: (v) => setState(() => type = v ?? type)),
          SelectField<int>(label: 'Barangay (optional)', value: barangayId, options: {for (final b in barangays) b.id: b.name},
              onChanged: (v) => setState(() => barangayId = v)),
        ),
        formGap,
        TextFormField(controller: address, decoration: const InputDecoration(labelText: 'Address (optional)')),
        formGap,
        FieldPair(
          TextFormField(controller: hours, decoration: const InputDecoration(labelText: 'Office hours (optional)')),
          TextFormField(controller: contact, decoration: const InputDecoration(labelText: 'Contact (optional)')),
        ),
        formGap,
        FieldPair(
          TextFormField(controller: lat, decoration: const InputDecoration(labelText: 'Latitude')),
          TextFormField(controller: lng, decoration: const InputDecoration(labelText: 'Longitude')),
        ),
        const SizedBox(height: AppSpacing.sm),
        PinPickerButton(lat: lat, lng: lng, onChanged: () => setState(() {})),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), value: active, onChanged: (v) => setState(() => active = v)),
      ],
    );
    if (ok == true) ref.invalidate(_servicesProvider);
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      title: 'Maps & locations',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Maps & locations', style: Theme.of(context).textTheme.headlineSmall)),
          if (_tab == 'locations')
            FilledButton.icon(onPressed: () => _editService(), icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Add location')),
          OutlinedButton.icon(onPressed: () => context.go('/map'), icon: const Icon(Icons.public), label: const Text('Public map')),
        ]),
        const SizedBox(height: AppSpacing.md),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'pins', icon: Icon(Icons.wrong_location_outlined), label: Text('Pins to check')),
            ButtonSegment(value: 'locations', icon: Icon(Icons.account_balance_outlined), label: Text('Service locations')),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => setState(() {
            _tab = s.first;
            _selected = null;
          }),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_tab == 'pins') _pins() else _services(),
      ]),
    );
  }

  Widget _selectedMap() {
    final p = _selected;
    final point = p == null ? null : LatLng((p['latitude'] as num).toDouble(), (p['longitude'] as num).toDouble());
    return SizedBox(
      height: 320,
      child: BaseMap(
        key: ValueKey(p?['id']),
        controller: _controller,
        center: point ?? cabadbaranViewCenter,
        zoom: point == null ? 12 : 17,
        children: [
          if (point != null)
            MarkerLayer(markers: [Marker(point: point, width: 40, height: 40, alignment: Alignment.topCenter, child: pinMarkerIcon(AppColors.danger, size: 40))]),
        ],
      ),
    );
  }

  Widget _pins() => ref.watch(_pendingProvider).when(
        loading: () => const SkeletonList(),
        error: (e, _) => MessageBanner.error(e.toString()),
        data: (body) {
          final rows = (body['data'] as List).cast<Json>();
          if (rows.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No pins waiting to be checked.')));
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Check each pin against the address (zoom in). Verify it if it is right, or remove it if it is wrong — '
                'the owner can then set it again. Verifying a business or provider pin also verifies listings that use the same pin.',
                style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: AppSpacing.sm),
            _selectedMap(),
            const SizedBox(height: AppSpacing.sm),
            Card(
              child: Column(children: [
                for (final p in rows) ...[
                  ListTile(
                    selected: _selected?['id'] == p['id'],
                    leading: const Icon(Icons.location_on_outlined),
                    title: Text(p['label'] ?? '—'),
                    subtitle: Text([
                      labelOf(_entityLabels, p['entity_type']),
                      if (p['address'] != null) p['address'],
                      '${(p['latitude'] as num).toStringAsFixed(5)}, ${(p['longitude'] as num).toStringAsFixed(5)}',
                    ].join(' · ')),
                    onTap: () => setState(() => _selected = p),
                    trailing: Wrap(spacing: 4, children: [
                      TextButton(onPressed: () => _decide(p, 'clear'), child: const Text('Remove')),
                      FilledButton.tonal(onPressed: () => _decide(p, 'verify'), child: const Text('Verify')),
                    ]),
                  ),
                  if (p != rows.last) const Divider(height: 1),
                ],
              ]),
            ),
          ]);
        },
      );

  Widget _services() => ref.watch(_servicesProvider).when(
        loading: () => const SkeletonList(),
        error: (e, _) => MessageBanner.error(e.toString()),
        data: (rows) {
          if (rows.isEmpty) {
            return const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No service locations yet. Add the PESO office, barangay halls and other help points.')));
          }
          return Card(
            child: Column(children: [
              for (final s in rows) ...[
                ListTile(
                  leading: Icon(Icons.account_balance_outlined, color: s['is_active'] == true ? AppColors.navy : AppColors.textMuted),
                  title: Text(s['name']),
                  subtitle: Text([
                    labelOf(locationTypeLabels, s['location_type']),
                    if (s['barangay_name'] != null) s['barangay_name'],
                    s['latitude'] == null ? 'no pin' : (s['location_verified'] == true ? 'pin verified' : 'pin not yet verified'),
                    if (s['is_active'] != true) 'inactive',
                  ].join(' · ')),
                  trailing: IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => _editService(s)),
                ),
                if (s != rows.last) const Divider(height: 1),
              ],
            ]),
          );
        },
      );
}

// ---------------------------------------------------------------- barangay overview

final _barangayStatsProvider = FutureProvider.autoDispose<Json>(
  (ref) async => await ref.read(apiClientProvider).get('/map/barangays') as Json,
);

class BarangayOverviewPage extends ConsumerWidget {
  const BarangayOverviewPage({super.key});

  Future<void> _setCentroid(BuildContext context, WidgetRef ref, Json b) async {
    final lat = TextEditingController(text: b['latitude']?.toString() ?? '');
    final lng = TextEditingController(text: b['longitude']?.toString() ?? '');
    final source = TextEditingController();
    final ok = await FormDialog.show(
      context,
      title: 'Centre point of ${b['name']}',
      onSubmit: () => ref.read(apiClientProvider).put('/map/barangays/${b['id']}/centroid', {
        'latitude': double.tryParse(lat.text.trim()),
        'longitude': double.tryParse(lng.text.trim()),
        'source': source.text.trim(),
      }),
      builder: (context, setState) => [
        const Text('Use an official source (e.g. PSA/NAMRIA boundary data or the City Planning Office). Leave both blank to clear.',
            style: TextStyle(color: AppColors.textMuted)),
        formGap,
        FieldPair(
          TextFormField(controller: lat, decoration: const InputDecoration(labelText: 'Latitude')),
          TextFormField(controller: lng, decoration: const InputDecoration(labelText: 'Longitude')),
        ),
        const SizedBox(height: AppSpacing.sm),
        PinPickerButton(lat: lat, lng: lng, onChanged: () => setState(() {})),
        formGap,
        TextFormField(controller: source, decoration: const InputDecoration(labelText: 'Source of the coordinates'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Required — recorded in the audit log' : null),
      ],
    );
    if (ok == true) ref.invalidate(_barangayStatsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    final async = ref.watch(_barangayStatsProvider);
    return AppShell(
      title: 'Barangay overview',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Barangay overview', subtitle: 'Counts only — no individual is shown. Jobs and training are counted where they are located.'),
        async.when(
          loading: () => const SkeletonList(),
          error: (e, _) => MessageBanner.error(e.toString()),
          data: (body) {
            final rows = (body['rows'] as List).cast<Json>();
            final threshold = body['threshold'];
            if (rows.isEmpty) return MessageBanner.info(body['note'] ?? 'No barangays to show.');
            final placed = rows.where((r) => r['latitude'] != null).toList();
            String count(Json r, String k) => r[k] == null ? '<$threshold' : '${r[k]}';
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (placed.isNotEmpty) ...[
                SizedBox(
                  height: 300,
                  child: BaseMap(
                    fit: placed.length > 1
                        ? CameraFit.coordinates(
                            coordinates: [for (final r in placed) LatLng((r['latitude'] as num).toDouble(), (r['longitude'] as num).toDouble())],
                            padding: const EdgeInsets.all(40))
                        : null,
                    center: placed.length == 1
                        ? LatLng((placed.first['latitude'] as num).toDouble(), (placed.first['longitude'] as num).toDouble())
                        : cabadbaranViewCenter,
                    children: [
                      MarkerLayer(markers: [
                        for (final r in placed)
                          Marker(
                            point: LatLng((r['latitude'] as num).toDouble(), (r['longitude'] as num).toDouble()),
                            width: 120,
                            height: 40,
                            child: Tooltip(
                              message: '${r['name']}: ${r['open_vacancies']} open vacancies, ${count(r, 'jobseekers')} jobseekers',
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppColors.navy)),
                                child: Text('${r['name']}\n${r['open_vacancies']} jobs', textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 11, height: 1.1)),
                              ),
                            ),
                          ),
                      ]),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ] else
                const Padding(
                  padding: EdgeInsets.only(bottom: AppSpacing.sm),
                  child: MessageBanner.info('Barangay centre points have not been entered from an official source yet, so the overview is shown as a table.'),
                ),
              Card(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(columns: [
                    const DataColumn(label: Text('Barangay')),
                    const DataColumn(label: Text('Registered\nresidents'), numeric: true),
                    const DataColumn(label: Text('Open to\nwork'), numeric: true),
                    const DataColumn(label: Text('Open\nvacancies'), numeric: true),
                    const DataColumn(label: Text('Openings'), numeric: true),
                    const DataColumn(label: Text('Open\ntraining'), numeric: true),
                    const DataColumn(label: Text('Service\npoints'), numeric: true),
                    if (user?.can('reference.manage') ?? false) const DataColumn(label: Text('Centre point')),
                  ], rows: [
                    for (final r in rows)
                      DataRow(cells: [
                        DataCell(Text(r['name'])),
                        DataCell(Text(count(r, 'residents'))),
                        DataCell(Text(count(r, 'jobseekers'))),
                        DataCell(Text('${r['open_vacancies']}')),
                        DataCell(Text('${r['openings']}')),
                        DataCell(Text('${r['open_training']}')),
                        DataCell(Text('${r['service_points']}')),
                        if (user?.can('reference.manage') ?? false)
                          DataCell(TextButton(
                            onPressed: () => _setCentroid(context, ref, r),
                            child: Text(r['latitude'] == null ? 'Set' : 'Edit'),
                          )),
                      ]),
                  ]),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text('Resident counts from 1 to ${threshold - 1} are shown as "<$threshold" to protect privacy.',
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
            ]);
          },
        ),
      ]),
    );
  }
}
