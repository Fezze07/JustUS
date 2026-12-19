import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

class FakeUserRepository extends UserRepository {
  ResultWrapper<void> nameResult = const Success<void>(null);
  String? lastName;
  int nameCalls = 0;
  ResultWrapper<void> onboardingResult = const Success<void>(null);
  String? lastOnboardingName;
  int onboardingCalls = 0;
  int profileFetches = 0;
  String uploadedPicUrl = 'profile/1/new-pic.jpg';
  ResultWrapper<String>? uploadResult;
  int uploadCalls = 0;
  String? profilePicUrl;
  DateTime? profileOnboardingCompletedAt;

  @override
  Future<ResultWrapper<void>> updateDisplayName(String displayName) async {
    nameCalls += 1;
    lastName = displayName;

    return nameResult;
  }

  @override
  Future<ResultWrapper<void>> completeProfileOnboarding(
      String displayName) async {
    onboardingCalls += 1;
    lastOnboardingName = displayName;

    return onboardingResult;
  }

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    profileFetches += 1;

    return Success(User(
      id: 1,
      email: 'user@example.com',
      displayName: 'Alex',
      profilePicUrl: profilePicUrl,
      profileOnboardingCompletedAt: profileOnboardingCompletedAt,
    ));
  }

  @override
  Future<ResultWrapper<String>> uploadProfilePicture(File file) async {
    uploadCalls += 1;

    return uploadResult ?? Success(uploadedPicUrl);
  }

  @override
  Future<ResultWrapper<void>> debugWipeData() async {
    return const Success<void>(null);
  }
}

class FakePartnerRepository extends PartnershipRepository {
  ResultWrapper<PartnershipResponse>? partnershipResult;
  ResultWrapper<PartnershipCancellation?> cancellationResult =
      const Success<PartnershipCancellation?>(null);
  ResultWrapper<void> coupleEmojiResult = const Success<void>(null);
  ResultWrapper<void> anniversaryResult = const Success<void>(null);
  final List<String> coupleEmojiUpdates = [];
  final List<DateTime> anniversaryUpdates = [];

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    return partnershipResult ?? Success(PartnershipResponse(success: true));
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    return cancellationResult;
  }

  @override
  Future<ResultWrapper<void>> updateCoupleEmojis(String emojis) async {
    coupleEmojiUpdates.add(emojis);
    return coupleEmojiResult;
  }

  @override
  Future<ResultWrapper<void>> updateAnniversaryDate(DateTime date) async {
    anniversaryUpdates.add(date);
    return anniversaryResult;
  }
}

class GatedUserRepository extends FakeUserRepository {
  final Completer<void> gate = Completer<void>();
  int fetchCalls = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    fetchCalls += 1;
    await gate.future;
    return super.fetchProfile();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    installMockSecureStorage();
  });

  setUp(() async {
    StorageService.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await StorageService.saveUserId(1);
  });

  test('two concurrent loadProfile calls share one load and both end populated',
      () async {
    final repo = GatedUserRepository();
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );

    final first = state.loadProfile();
    final second = state.loadProfile();
    var secondDoneEarly = false;
    unawaited(second.then((_) => secondDoneEarly = true));

    // The second caller must not return against empty state: it stays pending
    // on the same load until the first one finishes.
    await Future<void>.delayed(Duration.zero);
    repo.gate.complete();

    expect(secondDoneEarly, isFalse);

    await first;
    await second;

    expect(repo.fetchCalls, 1);
    expect(state.userProfile?.username, 'Alex');
  });

  test('clear invalidates an in-flight load so it cannot resurrect the profile',
      () async {
    final repo = GatedUserRepository();
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );

    final staleLoad = state.loadProfile();
    while (repo.fetchCalls == 0) {
      await Future<void>.delayed(Duration.zero);
    }

    // Logout/wipe happens while the network fetch is still pending.
    state.clear();
    repo.gate.complete();
    await staleLoad;

    expect(state.userProfile, isNull);
    expect(state.partnerProfile, isNull);
    expect(await StorageService.getUserProfile(), isNull);
    expect(await StorageService.getPartnerProfile(), isNull);

    // The next account still gets a real server load instead of the stale one.
    await state.loadProfile(force: true);

    expect(repo.fetchCalls, 2);
    expect(state.userProfile?.username, 'Alex');
    expect(await StorageService.getUserProfile(), isNotNull);
  });

  test('profile cache omits email and auth_id but keeps the share code',
      () async {
    await StorageService.saveUserProfile(User(
      id: 1,
      email: 'user@example.com',
      authId: 'auth-uuid',
      displayName: 'Alex',
      partnershipCode: 'ABC123',
    ));

    final raw =
        (await SharedPreferences.getInstance()).getString('user_profile');
    final persisted = jsonDecode(raw!) as Map<String, dynamic>;

    expect(persisted.containsKey('email'), isFalse);
    expect(persisted.containsKey('auth_id'), isFalse);
    expect(persisted['partnership_code'], 'ABC123');

    final restored = await StorageService.getUserProfile();
    expect(restored?.displayName, 'Alex');
    expect(restored?.partnershipCode, 'ABC123');
  });

  test('updateDisplayName persists server-side and updates local caches',
      () async {
    final repo = FakeUserRepository();
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);
    expect(state.userProfile?.username, 'Alex');

    final saved = await state.updateDisplayName('Alexis');

    expect(saved, isTrue);
    expect(repo.nameCalls, 1);
    expect(repo.lastName, 'Alexis');
    expect(state.userProfile?.username, 'Alexis');
    expect((await StorageService.getUserProfile())?.displayName, 'Alexis');
    expect(await StorageService.getUsername(), 'Alexis');
  });

  test('updateDisplayName failure returns false and leaves state unchanged',
      () async {
    final repo = FakeUserRepository()
      ..nameResult = const GenericError(
        message: 'DB error',
        code: 500,
      );
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);

    final saved = await state.updateDisplayName('Marco');

    expect(saved, isFalse);
    expect(state.userProfile?.username, 'Alex');
    expect(await StorageService.getUsername(), isNull);
  });

  test('completeProfileOnboarding persists name and timestamp in state and cache',
      () async {
    final repo = FakeUserRepository();
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);
    expect(state.userProfile?.profileOnboardingCompletedAt, isNull);

    final completed = await state.completeProfileOnboarding('Alexis');

    expect(completed, isTrue);
    expect(repo.onboardingCalls, 1);
    expect(repo.lastOnboardingName, 'Alexis');
    expect(state.userProfile?.username, 'Alexis');
    final stamped = state.userProfile?.profileOnboardingCompletedAt;
    expect(stamped, isNotNull);
    final cached = await StorageService.getUserProfile();
    expect(cached?.displayName, 'Alexis');
    expect(cached?.profileOnboardingCompletedAt, stamped);
    expect(await StorageService.getUsername(), 'Alexis');
  });

  test('completeProfileOnboarding preserves an existing timestamp', () async {
    final existing = DateTime.utc(2026, 12, 18, 10);
    final repo = FakeUserRepository()
      ..profileOnboardingCompletedAt = existing;
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);

    final completed = await state.completeProfileOnboarding('Alexis');

    expect(completed, isTrue);
    expect(state.userProfile?.profileOnboardingCompletedAt, existing);
    expect(
      (await StorageService.getUserProfile())?.profileOnboardingCompletedAt,
      existing,
    );
  });

  test('completeProfileOnboarding failure returns false and leaves state unchanged',
      () async {
    final repo = FakeUserRepository()
      ..onboardingResult = const GenericError(
        message: 'DB error',
        code: 500,
      );
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);

    final completed = await state.completeProfileOnboarding('Marco');

    expect(completed, isFalse);
    expect(state.userProfile?.username, 'Alex');
    expect(state.userProfile?.profileOnboardingCompletedAt, isNull);
    final cached = await StorageService.getUserProfile();
    expect(cached?.displayName, 'Alex');
    expect(cached?.profileOnboardingCompletedAt, isNull);
    expect(await StorageService.getUsername(), isNull);
  });

  test('successful edits keep profileOnboardingCompletedAt', () async {
    final existing = DateTime.utc(2026, 12, 18, 10);
    final userRepo = FakeUserRepository()
      ..profileOnboardingCompletedAt = existing;
    final partnershipRepo = FakePartnerRepository();
    final state = ProfileState(
      userRepo: userRepo,
      partnershipRepo: partnershipRepo,
    );
    await state.loadProfile(force: true);

    await state.updateDisplayName('Alexis');
    await state.updateAnniversaryDate(DateTime(2025, 12, 20));
    await state.updateCoupleEmojis('🔥');

    expect(state.userProfile?.profileOnboardingCompletedAt, existing);
    final cached = await StorageService.getUserProfile();
    expect(cached?.profileOnboardingCompletedAt, existing);
    expect(cached?.displayName, 'Alexis');
  });

  test('wipeAppData clears checkpoints and caches, then re-syncs the profile',
      () async {
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({
      'mood_me': 'happy',
      'chk_drive_items': '2026-09-01T00:00:00.000Z',
      'user_profile': '{}',
      'username': 'Alex',
      'partner_display_name': 'Sam',
    });
    StorageService.resetForTest();

    final state = ProfileState(
      userRepo: FakeUserRepository(),
      partnershipRepo: FakePartnerRepository()
        ..partnershipResult = Success(PartnershipResponse(
          success: true,
          partnershipId: 9001,
          status: 'accepted',
          partner: User(id: 7, displayName: 'Sam'),
        )),
    );

    final wiped = await state.wipeAppData();

    expect(wiped, isTrue);
    expect(await CacheService.getCheckpoint(CacheService.kDriveItems), isNull);
    expect(await StorageService.getMood('me'), isNull);
    expect(await StorageService.getUsername(), 'Alex');
    expect(await StorageService.getPartnerDisplayName(), 'Sam');
    // The wipe re-syncs the profile, so the key is repopulated from the server.
    expect(await StorageService.getUserProfile(), isNotNull);
    // The confirmation is set AFTER the reload, whose runSafe resets the
    // message on entry — the ordering is the fix.
    expect(state.message, LanguageHelper.appLoc.profile_dataWiped);
  });

  test('no stored version leaves the avatar URL unversioned', () async {
    final repo = FakeUserRepository()..profilePicUrl = 'profile/1/old-pic.jpg';
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);

    expect(state.profilePicVersion, isNull);
    expect(state.versionedProfilePicUrl, isNot(contains('v=')));
    expect(state.versionedProfilePicUrl,
        contains('filename=profile%2F1%2Fold-pic.jpg'));
  });

  test('uploadProfilePhoto stores a version that busts the avatar cache key',
      () async {
    installMockPathProvider();
    final repo = FakeUserRepository()..profilePicUrl = 'profile/1/old-pic.jpg';
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);

    final uploaded = await state.uploadProfilePhoto('does-not-need-to-exist.jpg');

    expect(uploaded, isTrue);
    expect(repo.uploadCalls, 1);
    expect(state.userProfile?.profilePicUrl, 'profile/1/new-pic.jpg');
    final version = state.profilePicVersion;
    expect(version, isNotNull);
    expect(await StorageService.getProfilePicVersion(), version);
    expect(
      state.versionedProfilePicUrl,
      contains('filename=profile%2F1%2Fnew-pic.jpg&v=$version'),
    );

    final restored = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await restored.loadProfile(force: true);

    expect(restored.profilePicVersion, version);
    expect(restored.versionedProfilePicUrl, contains('v=$version'));
  });

  test('uploadProfilePhoto failure returns false and keeps the old picture',
      () async {
    installMockPathProvider();
    final repo = FakeUserRepository()
      ..profilePicUrl = 'profile/1/old-pic.jpg'
      ..uploadResult = const GenericError<String>(
        code: 500,
        message: 'upload failed',
        details: AppError(
          code: ErrorCodes.apiFail001,
          message: 'upload failed',
        ),
      );
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);

    final uploaded = await state.uploadProfilePhoto('does-not-need-to-exist.jpg');

    expect(uploaded, isFalse);
    expect(repo.uploadCalls, 1);
    expect(state.userProfile?.profilePicUrl, 'profile/1/old-pic.jpg');
    expect(state.profilePicVersion, isNull);
    expect(await StorageService.getProfilePicVersion(), isNull);
  });

  test('clear drops the in-memory profile pic version', () async {
    final repo = FakeUserRepository()..profilePicUrl = 'profile/1/old-pic.jpg';
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );
    await state.loadProfile(force: true);
    await state.uploadProfilePhoto('does-not-need-to-exist.jpg');

    state.clear();

    expect(state.profilePicVersion, isNull);
    expect(state.versionedProfilePicUrl, isNull);
  });

  test('loadProfile sends no request without a session', () async {
    await StorageService.clearAll();
    final repo = FakeUserRepository();
    final state = ProfileState(
      userRepo: repo,
      partnershipRepo: FakePartnerRepository(),
    );

    await state.loadProfile(force: true);

    expect(repo.profileFetches, 0);
    expect(state.userProfile, isNull);
  });

  test('fetchPartnerProfile uses a dedicated code when no partner is linked',
      () async {
    final repo = FakePartnerRepository();

    final result = await repo.fetchPartnerProfile();

    expect(result, isA<GenericError<User>>());
    final error = ErrorHandler.toAppError(result);
    expect(error.code, ErrorCodes.localPartnerNotFound);
    expect(error.userMessage(AppLocalizationsIt()), 'Partner non trovato.');
    expect(error.userMessage(AppLocalizationsEn()), 'Partner not found.');
  });

  test('fetchPartnerProfile preserves a failed partnership lookup', () async {
    final repo = FakePartnerRepository()
      ..partnershipResult = const GenericError<PartnershipResponse>(
        message: 'boom',
        details: AppError(code: ErrorCodes.dbRead001, message: 'boom'),
      );

    final result = await repo.fetchPartnerProfile();

    expect(result, isA<GenericError<User>>());
    expect(ErrorHandler.toAppError(result).code, ErrorCodes.dbRead001);
  });

  test('loadProfile without a linked partner still loads the user profile',
      () async {
    final state = ProfileState(
      userRepo: FakeUserRepository(),
      partnershipRepo: FakePartnerRepository(),
    );

    await state.loadProfile(force: true);

    expect(state.userProfile?.username, 'Alex');
    expect(state.partnerProfile, isNull);
  });

  group('couple emoji', () {
    test('loadProfile restores the cached emoji for the active partnership',
        () async {
      await StorageService.savePartnershipId(5);
      await StorageService.saveCoupleEmojis(5, '💜');
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: FakePartnerRepository(),
      );

      await state.loadProfile(force: true);

      expect(state.coupleEmojis, '💜');
    });

    test('a cached emoji from another partnership is ignored', () async {
      await StorageService.saveCoupleEmojis(5, '💜');
      await StorageService.savePartnershipId(9);
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: FakePartnerRepository(),
      );

      await state.loadProfile(force: true);

      expect(state.coupleEmojis, '❤️');
    });

    test('updateCoupleEmojis saves the value and refreshes the cache',
        () async {
      await StorageService.savePartnershipId(5);
      final repo = FakePartnerRepository();
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: repo,
      );

      await state.updateCoupleEmojis('🔥');

      expect(repo.coupleEmojiUpdates, ['🔥']);
      expect(state.coupleEmojis, '🔥');
      expect(await StorageService.getCoupleEmojis(5), '🔥');
      expect(state.message, LanguageHelper.appLoc.profile_saved);
    });

    test('a failed update keeps the previous emoji', () async {
      await StorageService.savePartnershipId(5);
      final repo = FakePartnerRepository();
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: repo,
      );
      await state.updateCoupleEmojis('🔥');
      repo.coupleEmojiResult =
          const GenericError<void>(message: 'DB error', code: 500);

      await state.updateCoupleEmojis('😂');

      expect(state.coupleEmojis, '🔥');
      expect(await StorageService.getCoupleEmojis(5), '🔥');
    });

    test('refreshFromRealtime applies the server values and cache', () async {
      await StorageService.savePartnershipId(5);
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: FakePartnerRepository()
          ..partnershipResult = Success(PartnershipResponse(
            success: true,
            partnershipId: 5,
            status: 'accepted',
            partner: User(id: 7, displayName: 'Sam'),
            anniversaryDate: DateTime(2024, 2, 14),
            coupleEmojis: '😍',
          )),
      );

      await state.refreshFromRealtime();

      expect(state.anniversaryDate, DateTime(2024, 2, 14));
      expect(state.coupleEmojis, '😍');
      expect(await StorageService.getCoupleEmojis(5), '😍');
    });

    test('refreshFromRealtime keeps the values during a reversible cancellation',
        () async {
      await StorageService.savePartnershipId(5);
      await StorageService.saveCoupleEmojis(5, '💜');
      final repo = FakePartnerRepository()
        ..partnershipResult = Success(PartnershipResponse(
          success: true,
          partnershipId: 5,
          status: 'accepted',
          partner: User(id: 7, displayName: 'Sam'),
          anniversaryDate: DateTime(2024, 2, 14),
        ))
        ..cancellationResult = Success(PartnershipCancellation(
          partnershipId: 5,
          partnerId: 7,
          requestedByMe: true,
        ));
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: repo,
      );
      await state.loadProfile(force: true);
      repo.partnershipResult = Success(PartnershipResponse(success: true));

      await state.refreshFromRealtime();

      expect(state.anniversaryDate, DateTime(2024, 2, 14));
      expect(state.coupleEmojis, '💜');
      expect(await StorageService.getCoupleEmojis(5), '💜');
    });

    test('refreshFromRealtime clears the values once the partnership is gone',
        () async {
      await StorageService.savePartnershipId(5);
      await StorageService.saveCoupleEmojis(5, '💜');
      final repo = FakePartnerRepository()
        ..partnershipResult = Success(PartnershipResponse(
          success: true,
          partnershipId: 5,
          status: 'accepted',
          partner: User(id: 7, displayName: 'Sam'),
          anniversaryDate: DateTime(2024, 2, 14),
        ));
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: repo,
      );
      await state.loadProfile(force: true);
      repo.partnershipResult = Success(PartnershipResponse(success: true));

      await state.refreshFromRealtime();

      expect(state.anniversaryDate, isNull);
      expect(state.coupleEmojis, '❤️');
      expect(await StorageService.getCoupleEmojis(5), isNull);
    });

    test('clear resets the in-memory emoji', () async {
      await StorageService.savePartnershipId(5);
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: FakePartnerRepository(),
      );
      await state.updateCoupleEmojis('🔥');

      state.clear();

      expect(state.coupleEmojis, '❤️');
    });
  });

  group('anniversary date', () {
    test('updateAnniversaryDate updates state after repository success',
        () async {
      final repo = FakePartnerRepository();
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: repo,
      );
      final date = DateTime(2026, 5, 20);

      await state.updateAnniversaryDate(date);

      expect(repo.anniversaryUpdates, [date]);
      expect(state.anniversaryDate, date);
      expect(state.message, LanguageHelper.appLoc.profile_saved);
    });

    test('a failed update keeps the previous date without saved message',
        () async {
      final repo = FakePartnerRepository()
        ..partnershipResult = Success(PartnershipResponse(
          success: true,
          partnershipId: 5,
          status: 'accepted',
          partner: User(id: 7, displayName: 'Sam'),
          anniversaryDate: DateTime(2024, 2, 14),
        ));
      final state = ProfileState(
        userRepo: FakeUserRepository(),
        partnershipRepo: repo,
      );
      await state.loadProfile(force: true);
      repo.anniversaryResult =
          const GenericError<void>(message: 'DB error', code: 500);
      state.clearMessage();

      final attempted = DateTime(2026, 5, 20);
      await state.updateAnniversaryDate(attempted);

      expect(repo.anniversaryUpdates, [attempted]);
      expect(state.anniversaryDate, DateTime(2024, 2, 14));
      expect(state.message, isNot(LanguageHelper.appLoc.profile_saved));
    });
  });
}
