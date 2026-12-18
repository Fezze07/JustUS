// =============================================================================
// JustUS App - Auth Models
// =============================================================================

class User {
  final int id;
  final String? email;
  final String? authId;
  final String? createdAt;
  // Joined from user_profiles (via v_active_partnership or explicit join)
  final String? displayName;
  final String? profilePicUrl;
  final String? partnershipCode;
  final DateTime? profileOnboardingCompletedAt;

  User({
    required this.id,
    this.email,
    this.authId,
    this.createdAt,
    this.displayName,
    this.profilePicUrl,
    this.partnershipCode,
    this.profileOnboardingCompletedAt,
  });

  /// Convenience getter: display name falls back to email prefix
  String get username => displayName ?? email?.split('@').first ?? 'User';

  factory User.fromJson(Map<String, dynamic> json) {
    // Support both flat (joined) and nested (profile sub-object) formats
    final profile = json['user_profiles'] as Map<String, dynamic>?;

    return User(
      id: (json['id'] as num?)?.toInt() ?? 0,
      email: json['email'] as String?,
      authId: json['auth_id'] as String?,
      createdAt: json['created_at'] as String?,
      displayName: (profile?['display_name'] ??
          json['display_name'] ??
          json['username']) as String?,
      profilePicUrl:
          (profile?['profile_pic_url'] ?? json['profile_pic_url']) as String?,
      partnershipCode:
          (profile?['partnership_code'] ?? json['partnership_code']) as String?,
      profileOnboardingCompletedAt: DateTime.tryParse(
        (profile?['profile_onboarding_completed_at'] ??
                    json['profile_onboarding_completed_at'])
                ?.toString() ??
            '',
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'auth_id': authId,
      'created_at': createdAt,
      'display_name': displayName,
      'profile_pic_url': profilePicUrl,
      'partnership_code': partnershipCode,
      'profile_onboarding_completed_at': profileOnboardingCompletedAt
          ?.toIso8601String(),
    };
  }

  Map<String, dynamic> toCacheJson() {
    return {
      'id': id,
      'created_at': createdAt,
      'display_name': displayName,
      'profile_pic_url': profilePicUrl,
      'partnership_code': partnershipCode,
      'profile_onboarding_completed_at': profileOnboardingCompletedAt
          ?.toIso8601String(),
    };
  }

  User copyWith({
    int? id,
    String? email,
    String? authId,
    String? createdAt,
    String? displayName,
    String? profilePicUrl,
    String? partnershipCode,
    DateTime? profileOnboardingCompletedAt,
  }) {
    return User(
      id: id ?? this.id,
      email: email ?? this.email,
      authId: authId ?? this.authId,
      createdAt: createdAt ?? this.createdAt,
      displayName: displayName ?? this.displayName,
      profilePicUrl: profilePicUrl ?? this.profilePicUrl,
      partnershipCode: partnershipCode ?? this.partnershipCode,
      profileOnboardingCompletedAt:
          profileOnboardingCompletedAt ?? this.profileOnboardingCompletedAt,
    );
  }
}

class UpdateInstallationRequest {
  final String installationId;
  final String? deviceType;
  final String? locale;
  final bool? notificationsEnabled;

  UpdateInstallationRequest(
      {required this.installationId,
      this.deviceType,
      this.locale,
      this.notificationsEnabled});

  Map<String, dynamic> toJson() => {
        'installationId': installationId,
        if (deviceType != null) 'deviceType': deviceType,
        if (locale != null) 'locale': locale,
        if (notificationsEnabled != null)
          'notificationsEnabled': notificationsEnabled,
      };
}

class UpdateInstallationResponse {
  final bool success;
  final String? error;

  UpdateInstallationResponse({required this.success, this.error});

  factory UpdateInstallationResponse.fromJson(Map<String, dynamic> json) {
    return UpdateInstallationResponse(
      success: (json['success'] as bool?) ?? false,
      error: json['error'] as String?,
    );
  }
}
