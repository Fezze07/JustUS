// =============================================================================
// JustUS App - Version Control Models
// =============================================================================

class AppVersionResponse {
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  final String version;
  final int build;
  final int minBuild;
  final bool forceUpdate;
  final String apkUrl;
  final String changelog;
  final String sha256;

  AppVersionResponse({
    required this.version,
    required this.build,
    required this.minBuild,
    required this.forceUpdate,
    required this.apkUrl,
    required this.changelog,
    required this.sha256,
  });

  bool get hasValidSha256 => _sha256Pattern.hasMatch(sha256);

  factory AppVersionResponse.fromJson(Map<String, dynamic> json) {
    return AppVersionResponse(
      version: (json['version'] as String?) ?? '',
      build: (json['build'] as num?)?.toInt() ?? 0,
      minBuild: (json['min_build'] as num?)?.toInt() ?? 0,
      forceUpdate: json['force_update'] == true,
      apkUrl: (json['apk_url'] as String?) ?? '',
      changelog: (json['changelog'] as String?) ?? '',
      sha256: (json['sha256'] as String?) ?? '',
    );
  }
}
