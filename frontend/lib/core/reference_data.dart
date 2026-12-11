import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/auth_controller.dart';

class RefItem {
  const RefItem(this.id, this.name, {this.group});
  final int id;
  final String name;

  /// Optional grouping, e.g. the category of a skill.
  final String? group;
}

List<RefItem> _items(dynamic body, {String? groupKey}) => ((body as Map<String, dynamic>)['data'] as List)
    .map((e) => RefItem((e as Map)['id'] as int, e['name'] as String, group: groupKey == null ? null : e[groupKey] as String?))
    .toList();

Future<List<RefItem>> _load(Ref ref, String path, {String? groupKey}) async =>
    _items(await ref.read(apiClientProvider).get(path), groupKey: groupKey);

final barangaysProvider = FutureProvider<List<RefItem>>((ref) => _load(ref, '/reference/barangays'));
final educationLevelsProvider = FutureProvider<List<RefItem>>((ref) => _load(ref, '/reference/education-levels'));
final jobCategoriesProvider = FutureProvider<List<RefItem>>((ref) => _load(ref, '/reference/job-categories'));
final trainingCategoriesProvider = FutureProvider<List<RefItem>>(
    (ref) async => _items(await ref.read(apiClientProvider).get('/reference/program-categories', query: {'domain': 'training'})));
final skillsProvider = FutureProvider<List<RefItem>>((ref) => _load(ref, '/reference/skills', groupKey: 'category'));

final privacyNoticeVersionProvider = FutureProvider<String>((ref) async {
  final body = await ref.read(apiClientProvider).get('/reference/privacy-notice') as Map<String, dynamic>;
  return body['version'].toString();
});

/// Live API + database status, used by the footer status indicator.
final systemHealthProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  return await ref.read(apiClientProvider).get('/health') as Map<String, dynamic>;
});
