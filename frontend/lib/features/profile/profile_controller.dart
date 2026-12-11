import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../auth/auth_controller.dart';

typedef Json = Map<String, dynamic>;

/// Read-only view over the /residents/me/profile (or staff /residents/:id) response.
class ResidentProfile {
  ResidentProfile(this.raw);
  final Json raw;

  Json get profile => raw['profile'] as Json;
  List<Json> _list(String k) => ((raw[k] as List?) ?? const []).cast<Json>();
  List<Json> get skills => _list('skills');
  List<Json> get education => _list('education');
  List<Json> get experience => _list('experience');
  List<Json> get certifications => _list('certifications');
  List<Json> get preferredCategories => _list('preferredCategories');
  int get completenessPercent => (raw['completeness'] as Json)['percent'] as int;
  List<String> get missingHints =>
      ((raw['completeness'] as Json)['missing'] as List).map((m) => (m as Json)['hint'] as String).toList();
  int get experienceMonthsTotal => (raw['experienceMonthsTotal'] as num?)?.toInt() ?? 0;
  String get fullName => [
    profile['first_name'],
    profile['middle_name'],
    profile['last_name'],
    profile['suffix'],
  ].where((s) => s != null && s.toString().isNotEmpty).join(' ');
}

/// Profile editor for the signed-in resident (`null`) or, for staff, a staff-managed resident (by id).
/// Staff-managed profiles belong to residents registered by barangay/PESO staff who have no online account yet.
final profileEditorProvider = AsyncNotifierProvider.family<ResidentProfileController, ResidentProfile, String?>(
  ResidentProfileController.new,
);

/// The signed-in resident's own profile.
final residentProfileProvider = profileEditorProvider(null);

/// Each mutation returns the full updated profile from the server.
class ResidentProfileController extends AsyncNotifier<ResidentProfile> {
  ResidentProfileController(this.residentId);

  /// null: the signed-in resident's own profile.
  final String? residentId;

  ApiClient get _api => ref.read(apiClientProvider);
  String get _base => residentId == null ? '/residents/me/profile' : '/residents/$residentId/profile';

  @override
  Future<ResidentProfile> build() async {
    // Reload when a different user signs in.
    ref.watch(authControllerProvider.select((s) => s.user?.id));
    // Staff read a managed resident through the normal (audit-logged) staff view; the shape is the same.
    return ResidentProfile(await _api.get(residentId == null ? _base : '/residents/$residentId') as Json);
  }

  Future<void> _apply(Future<dynamic> call) async {
    state = AsyncData(ResidentProfile(await call as Json));
  }

  Future<void> updateBasics(Json body) => _apply(_api.put(_base, body));

  Future<void> setSkills(List<Json> skills) => _apply(_api.put('$_base/skills', {'skills': skills}));

  Future<void> setPreferredCategories(List<int> ids) =>
      _apply(_api.put('$_base/preferred-categories', {'categoryIds': ids}));

  /// kind: 'education' | 'experience' | 'certifications'
  Future<void> saveEntry(String kind, String? id, Json body) =>
      _apply(id == null ? _api.post('$_base/$kind', body) : _api.put('$_base/$kind/$id', body));

  Future<void> deleteEntry(String kind, String id) => _apply(_api.delete('$_base/$kind/$id'));

  /// Attach or replace the scanned copy of a certificate (PDF, JPG or PNG).
  Future<void> attachCertificateFile(String certId, List<int> bytes, String filename) =>
      _apply(_api.upload('$_base/certifications/$certId/file', bytes: bytes, filename: filename));

  Future<void> removeCertificateFile(String certId) => _apply(_api.delete('$_base/certifications/$certId/file'));
}
