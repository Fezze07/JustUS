import 'dart:io' as dart_io;

import 'package:justus/all_imports.dart';

class UserRepository extends BaseRepository {
  final MediaService _mediaService;

  UserRepository({super.sbClient, MediaService? mediaService}) 
    : _mediaService = mediaService ?? MediaService();

  Future<ResultWrapper<User>> fetchProfileByAuthId(String authId) async {
    return tryCall(() async {
      final profile = await sbClient
          .from('users')
          .select(
            'id, email, auth_id, created_at, user_profiles(display_name, profile_pic_url, partnership_code, profile_onboarding_completed_at)',
          )
          .eq('auth_id', authId)
          .maybeSingle();

      if (profile == null) {
        throw const AppError(
          code: ErrorCodes.dbNotFound001,
          message: 'User profile not found',
        );
      }

      return User.fromJson(profile);
    });
  }

  Future<ResultWrapper<User>> fetchProfile() async {
    return withUser((uid) async {
      final data = await sbClient
          .from('users')
          .select(
            'id, email, auth_id, created_at, user_profiles(display_name, profile_pic_url, partnership_code, profile_onboarding_completed_at)',
          )
          .eq('id', uid)
          .maybeSingle();
      if (data == null) {
        throw const AppError(
          code: ErrorCodes.dbNotFound001,
          message: 'Profile not found',
        );
      }

      return User.fromJson(data);
    });
  }

  Future<ResultWrapper<void>> updateDisplayName(String displayName) async {
    return withUser((_) async {
      await sbClient.rpc(
        'profile_update_display_name',
        params: {'p_display_name': displayName},
      );
    });
  }

  Future<ResultWrapper<void>> completeProfileOnboarding(
      String displayName) async {
    return withUser((_) async {
      await sbClient.rpc(
        'profile_complete_onboarding',
        params: {'p_display_name': displayName},
      );
    });
  }

  Future<ResultWrapper<String>> uploadProfilePicture(dart_io.File file) async {
    return withUser((uid) async {
      final r2Path = await _mediaService.uploadProfilePicture(file, uid);
      if (r2Path == null) {
        throw const AppError(
          code: ErrorCodes.apiFail001,
          message: 'Upload to R2 failed',
        );
      }

      return r2Path;
    });
  }

  Future<ResultWrapper<void>> debugWipeData() async {
    final api = ApiService();
    final result = await api.wipeUserData();
    
    return switch (result) {
      Success() => const Success(null),
      GenericError(:final message, :final code, :final details) => 
        GenericError(message: message, code: code, details: details),
      NetworkError(:final message) => 
        NetworkError(message: message),
    };
  }
}
