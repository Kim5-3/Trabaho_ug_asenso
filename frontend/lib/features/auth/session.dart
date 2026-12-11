/// The signed-in user as returned by /api/auth/login, /refresh and /me.
class SessionUser {
  SessionUser({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.permissions,
    required this.emailVerified,
  });

  final String id;
  final String email;
  final String displayName;
  final String role;
  final Set<String> permissions;
  final bool emailVerified;

  factory SessionUser.fromJson(Map<String, dynamic> json) => SessionUser(
        id: json['id'] as String,
        email: json['email'] as String,
        displayName: json['display_name'] as String,
        role: json['role'] as String,
        permissions: ((json['permissions'] as List?) ?? const []).map((e) => e.toString()).toSet(),
        emailVerified: json['email_verified_at'] != null,
      );

  bool can(String permission) => permissions.contains(permission);

  String get roleLabel => roleLabels[role] ?? role;
}

const roleLabels = {
  'resident': 'Resident / Jobseeker',
  'employer': 'Employer',
  'training_provider': 'Training Provider',
  'peso_officer': 'PESO Officer',
  'barangay_staff': 'Barangay Personnel',
  'super_admin': 'Super Administrator',
};

enum AuthStatus { unknown, signedOut, signedIn }

class AuthState {
  const AuthState(this.status, [this.user]);
  final AuthStatus status;
  final SessionUser? user;

  static const unknown = AuthState(AuthStatus.unknown);
  static const signedOut = AuthState(AuthStatus.signedOut);
}
