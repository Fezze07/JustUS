// =============================================================================
// ProfileState - Profile screen state management
// =============================================================================

import 'dart:io';

import 'package:justus/all_imports.dart';

class ProfileState extends BaseState {
  final PartnershipRepository _partnershipRepo;
  final UserRepository _userRepo;
  final PartnershipCoordinator? _partnerships;

  ProfileState({
    PartnershipRepository? partnershipRepo,
    UserRepository? userRepo,
    PartnershipCoordinator? coordinator,
  })  : _partnershipRepo = partnershipRepo ?? PartnershipRepository(),
        _userRepo = userRepo ?? UserRepository(),
        _partnerships = coordinator;

  User? _userProfile;
  User? _partnerProfile;
  bool _isUploading = false;
  DateTime? _lastFetch;
  DateTime? _anniversaryDate;
  String _coupleEmojis = '❤️';
  int? _profilePicVersion;

  // Throttling duration to avoid spamming the server
  static const _fetchThrottle = Duration(minutes: 1);

  User? get userProfile => _userProfile;
  User? get partnerProfile => _partnerProfile;
  bool get isUploading => _isUploading;
  DateTime? get anniversaryDate => _anniversaryDate;
  String get coupleEmojis => _coupleEmojis;
  int? get profilePicVersion => _profilePicVersion;

  /// Own profile picture URL carrying the stored `profile_pic_version` as a
  /// `v=` cache-buster, so every render of the current user's avatar is keyed
  /// on the picture that was uploaded last (F-SC2).
  String? get versionedProfilePicUrl => ApiService.versionedMediaUrl(
      _userProfile?.profilePicUrl, _profilePicVersion);

  Future<void>? _inFlightLoad;
  int _generation = 0;

  Future<void> loadProfile({bool force = false}) {
    final inFlight = _inFlightLoad;
    if (inFlight != null) {
      // Concurrent callers share the in-flight load so none is skipped; a
      // forced caller chains a refresh after it, so pull-to-refresh never
      // gets swallowed by a concurrent cold-start load.
      return force ? inFlight.then((_) => loadProfile(force: true)) : inFlight;
    }

    final generation = _generation;
    final future = _loadProfile(force, generation);
    _inFlightLoad = future.whenComplete(() {
      if (_generation == generation) _inFlightLoad = null;
    });
    return _inFlightLoad!;
  }

  Future<void> _loadProfile(bool force, int generation) async {
    if (!await hasActiveSession()) return;

    // Throttling: if not forced and fetched recently, skip server call
    final now = DateTime.now();
    final shouldSkipServer = !force &&
        _lastFetch != null &&
        now.difference(_lastFetch!) < _fetchThrottle;

    await runSafe(() async {
      // Load from cache first
      final cachedUser = await StorageService.getUserProfile();
      final cachedPartner = await StorageService.getPartnerProfile();
      final cachedVersion = await StorageService.getProfilePicVersion();
      final cachedPartnershipId = await StorageService.getPartnershipId();
      final cachedCoupleEmojis = cachedPartnershipId == null
          ? null
          : await StorageService.getCoupleEmojis(cachedPartnershipId);
      if (generation != _generation || !await hasActiveSession()) return;

      _profilePicVersion = cachedVersion;
      if (cachedCoupleEmojis != null) {
        _coupleEmojis = cachedCoupleEmojis;
      }

      if (cachedUser != null) {
        _userProfile = cachedUser;
      }
      if (cachedPartner != null) {
        _partnerProfile = cachedPartner;
      }
      notifyListeners();

      if (!shouldSkipServer) {
        final results = await Future.wait([
          _userRepo.fetchProfile(),
          _partnershipRepo.fetchPartnerProfile(),
          _partnershipRepo.getPartnership(),
        ]);
        if (generation != _generation || !await hasActiveSession()) return;

        final userResult = results[0] as ResultWrapper<User>;
        await handleResult(userResult, onSuccess: (value) async {
          _userProfile = value;
          await StorageService.saveUserProfile(value);
          _lastFetch = DateTime.now();
        });

        final partnershipResult =
            results[2] as ResultWrapper<PartnershipResponse>;
        final partnership = partnershipResult.valueOrNull;
        _anniversaryDate = partnership?.anniversaryDate;

        final partnerResult = results[1] as ResultWrapper<User>;
        if (partnership != null &&
            (partnership.status != 'accepted' ||
                partnership.partnershipId == null ||
                partnership.partner == null)) {
          _partnerProfile = null;
          _anniversaryDate = null;
          final partnerships = _partnerships;
          if (partnerships != null) {
            await partnerships.clearPartnerStorageForProfile();
          } else {
            await PartnershipCoordinator.clearPartnerStorage();
          }
        } else {
          await handleResult(partnerResult, onSuccess: (value) async {
            _partnerProfile = value;
            await StorageService.savePartnerProfile(value);
          });
        }
      }
    });
  }

  Future<ResultWrapper<User>> fetchProfileForRouting() async {
    if (!await hasActiveSession()) {
      return const GenericError<User>(
        details: AppError(
          code: ErrorCodes.authFail002,
          message: 'User not logged in',
        ),
      );
    }
    final generation = _generation;
    final result = await _userRepo.fetchProfile();
    if (generation != _generation || !await hasActiveSession()) {
      return const GenericError<User>(
        details: AppError(
          code: ErrorCodes.authFail002,
          message: 'Session ended during profile lookup',
        ),
      );
    }
    if (result is Success<User>) {
      _userProfile = result.value;
      await StorageService.saveUserProfile(result.value);
      notifyListeners();
    }
    return result;
  }

  Future<bool> updateDisplayName(String displayName) async {
    return runSafe(() async {
      final result = await _userRepo.updateDisplayName(displayName);
      if (result is! Success<void>) throw result;

      if (_userProfile != null) {
        _userProfile = _userProfile!.copyWith(displayName: displayName);
        await StorageService.saveUserProfile(_userProfile!);
      }
      await StorageService.saveUsername(displayName);
      setMessage(LanguageHelper.appLoc.profile_saved);
    });
  }

  Future<bool> completeProfileOnboarding(String displayName) async {
    return runSafe(() async {
      final result = await _userRepo.completeProfileOnboarding(displayName);
      if (result is! Success<void>) throw result;

      if (_userProfile != null) {
        _userProfile = _userProfile!.copyWith(
          displayName: displayName,
          profileOnboardingCompletedAt:
              _userProfile!.profileOnboardingCompletedAt ?? DateTime.now(),
        );
        await StorageService.saveUserProfile(_userProfile!);
      }
      await StorageService.saveUsername(displayName);
    });
  }

  Future<bool> uploadProfilePhoto(String filePath) async {
    _isUploading = true;
    notifyListeners();

    final uploaded = await runSafe(() async {
      setMessage(LanguageHelper.appLoc.profile_photoUploading);
      final result = await _userRepo.uploadProfilePicture(File(filePath));
      if (result is! Success<String>) throw result;
      final value = result.value;

      if (_userProfile != null) {
        final previousPicUrl = _userProfile!.profilePicUrl;
        final previousVersion = _profilePicVersion;
        _userProfile = _userProfile!.copyWith(profilePicUrl: value);
        await StorageService.saveUserProfile(_userProfile!);
        _profilePicVersion = DateTime.now().millisecondsSinceEpoch;
        await StorageService.saveProfilePicVersion(_profilePicVersion!);
        await MediaCacheService()
            .invalidate(previousPicUrl, version: previousVersion);
      }
      setMessage(LanguageHelper.appLoc.profile_saved);
    }, showLoading: false);

    _isUploading = false;
    notifyListeners();
    return uploaded;
  }

  Future<void> updateAnniversaryDate(DateTime date) async {
    await runSafe(() async {
      final result = await _partnershipRepo.updateAnniversaryDate(date);

      await handleResult(result, onSuccess: (_) {
        _anniversaryDate = date;
        setMessage(LanguageHelper.appLoc.profile_saved);
      });
    });
  }

  Future<void> updateCoupleEmojis(String emojis) async {
    await runSafe(() async {
      final result = await _partnershipRepo.updateCoupleEmojis(emojis);

      await handleResult(result, onSuccess: (_) async {
        _coupleEmojis = emojis;
        final partnershipId = await StorageService.getPartnershipId();
        if (partnershipId != null) {
          await StorageService.saveCoupleEmojis(partnershipId, emojis);
        }
        setMessage(LanguageHelper.appLoc.profile_saved);
      });
    });
  }

  /// Applies the partnership-owned values (anniversary and shared emoji) after
  /// a Realtime partnership event or a full refresh, touching no other profile
  /// data. A failed read keeps the current values, and they are cleared only
  /// once the partnership is really gone — a pending cancellation keeps them.
  Future<void> refreshFromRealtime() async {
    if (!await hasActiveSession()) return;
    final generation = _generation;
    await runSafe(() async {
      final partnership = (await _partnershipRepo.getPartnership()).valueOrNull;
      if (generation != _generation || !await hasActiveSession()) return;
      if (partnership == null) return;

      final partnershipId = partnership.partnershipId;
      if (partnershipId != null) {
        _anniversaryDate = partnership.anniversaryDate;
        _coupleEmojis = partnership.coupleEmojis;
        await StorageService.saveCoupleEmojis(
            partnershipId, partnership.coupleEmojis);
        return;
      }

      final cancellation = await _partnershipRepo.getCancellation();
      if (cancellation is! Success<PartnershipCancellation?> ||
          cancellation.value != null) {
        return;
      }
      _anniversaryDate = null;
      _coupleEmojis = '❤️';
      await StorageService.clearCoupleEmojis();
    }, showLoading: false);
  }

  Future<bool> wipeAppData() async {
    return runSafe(() async {
      final result = await _userRepo.debugWipeData();
      if (result.isSuccess) {
        await StorageService.clearAppCache();
        await CacheService.clearAll();
        await MediaCacheService().clear();
        clear();
        await loadProfile(force: true);
        // Set last: `loadProfile`→`runSafe` resets the message on entry, so the
        // wipe confirmation must follow the reload to survive.
        setMessage(LanguageHelper.appLoc.profile_dataWiped);
      } else {
        throw result;
      }
    });
  }

  void clearPartnerProfile() {
    if (_partnerProfile == null && _anniversaryDate == null) return;
    _partnerProfile = null;
    _anniversaryDate = null;
    notifyListeners();
  }

  void clear() {
    _generation++;
    _inFlightLoad = null;
    _userProfile = null;
    _partnerProfile = null;
    _isUploading = false;
    _lastFetch = null;
    _anniversaryDate = null;
    _coupleEmojis = '❤️';
    _profilePicVersion = null;
    notifyListeners();
  }
}
