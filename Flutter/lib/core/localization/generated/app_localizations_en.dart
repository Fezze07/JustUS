// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'JustUS';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSubtitle => 'App preferences and language';

  @override
  String get languageSectionTitle => 'LANGUAGE';

  @override
  String get languageSettingTitle => 'Language';

  @override
  String get languageSettingSubtitle => 'Change language in real time';

  @override
  String get currentLanguageLabel => 'Current language';

  @override
  String get languageSavedMessage => 'Language updated';

  @override
  String get profileSettingsTitle => 'Profile & Settings';

  @override
  String get systemOverrideSectionTitle => 'SYSTEM';

  @override
  String get appTagline => 'A private space for couples';

  @override
  String get common_you => 'YOU';

  @override
  String get common_youTitle => 'You';

  @override
  String get common_partner => 'Partner';

  @override
  String get common_partnerUpper => 'PARTNER';

  @override
  String get common_cancel => 'Cancel';

  @override
  String get common_save => 'Save';

  @override
  String get common_close => 'Close';

  @override
  String get common_retry => 'Retry';

  @override
  String get common_delete => 'Delete';

  @override
  String get common_file => 'File';

  @override
  String get common_audio => 'Audio';

  @override
  String get common_back => 'Back';

  @override
  String get common_showPassword => 'Show password';

  @override
  String get common_hidePassword => 'Hide password';

  @override
  String get nav_home => 'Home';

  @override
  String get nav_games => 'Games';

  @override
  String get nav_mood => 'Mood';

  @override
  String get nav_list => 'List';

  @override
  String get nav_drive => 'Our memories';

  @override
  String get nav_favorites => 'Favorites';

  @override
  String get nav_profile => 'Profile';

  @override
  String get auth_loginTitle => 'Welcome Back';

  @override
  String get auth_loginSubtitle => 'Login to reconnect with your partner';

  @override
  String get auth_loginNoAccount => 'Don\'t have an account?';

  @override
  String get auth_signUp => 'Sign Up';

  @override
  String get auth_emailLabel => 'EMAIL';

  @override
  String get auth_emailTitle => 'Email';

  @override
  String get auth_emailHint => 'your@email.com';

  @override
  String get auth_registerEmailHint => 'john@example.com';

  @override
  String get auth_registerConfirmPasswordHint => 'Re-enter your password';

  @override
  String get auth_passwordLabel => 'PASSWORD';

  @override
  String get auth_passwordTitle => 'Password';

  @override
  String get auth_forgotPassword => 'Forgot Password?';

  @override
  String get auth_loginButton => 'Login';

  @override
  String get auth_registerTitle => 'Join JustUS';

  @override
  String get auth_registerSubtitle =>
      'Create an account to connect with your partner.';

  @override
  String get auth_alreadyAccount => 'Already have an account?';

  @override
  String get auth_logIn => 'Log in';

  @override
  String get auth_nameLabel => 'YOUR NAME';

  @override
  String get auth_nameHint => 'John Doe';

  @override
  String get auth_createAccount => 'Create Account';

  @override
  String get auth_nameFieldName => 'Name';

  @override
  String get auth_confirmEmailTitle => 'Check your email';

  @override
  String get auth_emailConfirmed => 'Email confirmed! You can now sign in.';

  @override
  String get auth_goToLogin => 'Go to login';

  @override
  String get auth_changePasswordTitle => 'Change Password';

  @override
  String get auth_changePasswordSubtitle =>
      'Create a new password that is unique and secure.';

  @override
  String get auth_currentPasswordLabel => 'Current Password';

  @override
  String get auth_currentPasswordHint => 'Enter current password';

  @override
  String get auth_newPasswordLabel => 'New Password';

  @override
  String get auth_newPasswordHint => 'Enter new password';

  @override
  String get auth_confirmPasswordLabel => 'Confirm Password';

  @override
  String get auth_confirmPasswordHint => 'Re-enter new password';

  @override
  String get auth_updatePassword => 'Update Password';

  @override
  String get auth_passwordUpdated => 'Password updated successfully!';

  @override
  String get auth_passwordResetSent =>
      'Password reset email sent! Check your inbox.';

  @override
  String get auth_resetPasswordTitle => 'Reset Password';

  @override
  String get auth_resetPasswordSubtitle =>
      'Enter a new password for your account.';

  @override
  String get auth_captchaTitle => 'Security check';

  @override
  String get auth_captchaMessage => 'JustUS is verifying that you are human...';

  @override
  String get auth_captchaMissingConfig =>
      'Missing security configuration (Site Key).';

  @override
  String get auth_validationEmailRequired => 'Email is required';

  @override
  String get auth_validationEmailInvalid => 'Enter a valid email';

  @override
  String get auth_validationPasswordRequired => 'Password is required';

  @override
  String get auth_validationPasswordMinLength =>
      'Password must be at least 8 characters';

  @override
  String get auth_validationPasswordLowercase =>
      'Must contain at least one lowercase letter';

  @override
  String get auth_validationPasswordUppercase =>
      'Must contain at least one uppercase letter';

  @override
  String get auth_validationPasswordNumber =>
      'Must contain at least one number';

  @override
  String get auth_validationPasswordSymbol =>
      'Must contain at least one symbol';

  @override
  String get auth_validationPasswordMismatch => 'Passwords do not match';

  @override
  String get auth_currentPasswordIncorrect =>
      'The current password is incorrect';

  @override
  String get auth_partnerSyncFailed =>
      'Couldn\'t refresh your partner status. Please try again.';

  @override
  String get home_daysTogether => 'DAYS TOGETHER';

  @override
  String get home_currentMoodTitle => 'OUR CURRENT MOOD';

  @override
  String get home_updateStatus => 'Update Status';

  @override
  String get home_bucketListTitle => 'Our Bucket List';

  @override
  String home_bucketListSubtitleDynamic(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count goals pending',
      one: '1 goal pending',
    );
    return '$_temp0';
  }

  @override
  String get home_nudgeTitle => 'Miss you...';

  @override
  String get home_missYouSent => 'Miss you sent!';

  @override
  String get home_missYouTooFast => 'Wait a moment before sending again';

  @override
  String get settings_notificationsTitle => 'Notifications';

  @override
  String get settings_notificationsSubtitle => 'Activity and reminders';

  @override
  String get settings_notificationsEnabled => 'Notifications enabled';

  @override
  String get settings_notificationsDisabled => 'Notifications disabled';

  @override
  String get settings_themeTitle => 'Theme';

  @override
  String get settings_themeSubtitle => 'Light or dark, saved automatically';

  @override
  String get profile_coreConnectionSection => 'CONNECTION';

  @override
  String get profile_debugUtilitiesSection => 'DEBUG UTILITIES';

  @override
  String get profile_yourPartnerCodeTitle => 'Your Partner Code';

  @override
  String get profile_changePasswordSubtitle => 'Change your account password';

  @override
  String get profile_anniversaryTitle => 'Anniversary';

  @override
  String get profile_anniversaryEmpty => 'Set your anniversary date';

  @override
  String get profile_coupleEmojiTitle => 'Couple emoji';

  @override
  String get profile_coupleEmojiSubtitle => 'Emoji shared with your partner';

  @override
  String get profile_wipeDataTitle => 'Wipe App Data';

  @override
  String get profile_wipeDataSubtitle =>
      'Reset all app data except your account';

  @override
  String get profile_wipeConfirmTitle => 'WIPE ALL DATA?';

  @override
  String get profile_wipeConfirmContent =>
      'This will permanently delete all memories, bucket list items, games, and moods.\n\nLogin and connection will be preserved.';

  @override
  String get profile_wipeCancel => 'CANCEL';

  @override
  String get profile_wipeConfirm => 'WIPE EVERYTHING';

  @override
  String get profile_dataWiped => 'Data wiped. Re-syncing...';

  @override
  String get profile_disconnectSession => 'DISCONNECT SESSION';

  @override
  String get profile_cancelRequest => 'REQUEST PARTNERSHIP CANCELLATION';

  @override
  String get profile_cancelRequestTitle => 'Request partnership cancellation';

  @override
  String get profile_cancelRequestContent =>
      'Your partner must approve. The app will pause until then.';

  @override
  String get profile_cancelRequestConfirm => 'Request cancellation';

  @override
  String get profile_cancelRequestSent => 'Cancellation requested';

  @override
  String get profile_identitySection => 'IDENTITY';

  @override
  String get profile_displayNameTitle => 'Display name';

  @override
  String get profile_displayNameEmpty => 'Name can\'t be empty';

  @override
  String get profile_photoTitle => 'Profile photo';

  @override
  String get profile_photoSubtitle => 'Update your profile photo';

  @override
  String get profile_saved => 'Saved!';

  @override
  String get profile_photoUploading => 'Uploading profile photo...';

  @override
  String get profile_photoCropTitle => 'Adjust photo';

  @override
  String get profile_photoCropHint =>
      'Pinch to zoom, drag to reposition. The circle is what your partner will see.';

  @override
  String get profile_photoCropConfirm => 'Use photo';

  @override
  String get profile_photoCropFailed => 'Could not prepare the photo';

  @override
  String get onboarding_personalWelcomeTitle => 'Welcome to JustUS';

  @override
  String get onboarding_personalWelcomeSubtitle =>
      'Set up your profile to start the journey with your partner.';

  @override
  String get onboarding_personalPhotoCta => 'Add a photo (optional)';

  @override
  String get onboarding_personalNameHint => 'What should we call you?';

  @override
  String get onboarding_personalPreferencesSection => 'PREFERENCES';

  @override
  String get onboarding_themeLight => 'Light';

  @override
  String get onboarding_themeDark => 'Dark';

  @override
  String get onboarding_continue => 'Continue';

  @override
  String get onboarding_coupleTitle => 'Your couple details';

  @override
  String get onboarding_coupleSubtitle =>
      'Confirm your shared emoji and anniversary.';

  @override
  String get onboarding_coupleSharedSection => 'SHARED DETAILS';

  @override
  String onboarding_couplePartnerCompleted(String partnerName) {
    return '$partnerName has already entered these values. Continue if they are correct.';
  }

  @override
  String get onboarding_coupleAnniversaryRequired =>
      'Select your anniversary date';

  @override
  String get onboarding_coupleConfirm => 'Confirm';

  @override
  String get onboarding_completeTitle => 'JustUS is ready for you';

  @override
  String get onboarding_completeSubtitle =>
      'You have prepared your space. Now your story begins together.';

  @override
  String get onboarding_completeAddPhoto => 'Add photos now';

  @override
  String get onboarding_completeAddPhotoDescription =>
      'Upload your first photos to the Drive.';

  @override
  String get onboarding_completeChangeMood => 'Change your mood';

  @override
  String get onboarding_completeChangeMoodDescription =>
      'Share how you feel today.';

  @override
  String get onboarding_completeHome => 'Home';

  @override
  String get onboarding_completeHomeDescription => 'Go back to home.';

  @override
  String get drive_photoCropHint =>
      'Pinch to zoom, drag to reposition. The whole rectangle will be uploaded.';

  @override
  String get partner_title => 'Connect with your partner';

  @override
  String get partner_connected => 'CONNECTED';

  @override
  String get partner_newConnection => 'Connect a partner';

  @override
  String get partner_addPartner => 'Add a partner';

  @override
  String get partner_receivedRequests => 'RECEIVED REQUESTS';

  @override
  String get partner_sentRequests => 'SENT REQUESTS';

  @override
  String get partner_noPendingInvites => 'No pending invites';

  @override
  String get partner_logout => 'Logout';

  @override
  String get partner_personalCodeTitle => 'YOUR PERSONAL CODE';

  @override
  String get partner_codeCopied => 'Code copied to clipboard!';

  @override
  String get partner_personalCodeSubtitle =>
      'Send this code to your partner to connect on JustUS!';

  @override
  String get partner_inviteTitle => 'Invite Partner';

  @override
  String get partner_inviteDescription =>
      'Enter your partner\'s email and code to send a request.';

  @override
  String get partner_emailLabel => 'PARTNER EMAIL';

  @override
  String get partner_emailHint => 'partner@example.com';

  @override
  String get partner_codeLabel => 'PARTNER CODE';

  @override
  String get partner_codeHint => 'ABC123';

  @override
  String get partner_send => 'Send';

  @override
  String get partner_fillAllFields => 'Fill in all fields';

  @override
  String get partner_inviteSuccess => 'Invitation sent successfully!';

  @override
  String get partner_inviteEmailPrompt =>
      'Your partner doesn\'t have JustUS yet? Send an invitation.';

  @override
  String get partner_inviteEmailTitle => 'Invite your partner';

  @override
  String get partner_inviteEmailDescription =>
      'Enter your partner\'s email: they\'ll get an invite to download JustUS and sign up.';

  @override
  String get partner_inviteEmailSuccess => 'Invitation sent!';

  @override
  String get partner_requestAccepted => 'Request accepted!';

  @override
  String get partner_requestRejected => 'Request declined!';

  @override
  String get partner_wantsToConnect => 'Wants to connect';

  @override
  String get partner_waitingResponse => 'Waiting for response';

  @override
  String get partner_acceptTooltip => 'Accept';

  @override
  String get partner_declineTooltip => 'Decline';

  @override
  String get partner_cancelRequestTooltip => 'Cancel Request';

  @override
  String partner_cancellationWaiting(String partner) {
    return 'Cancellation requested. Waiting for $partner to approve before continuing.';
  }

  @override
  String get partner_restorePartnership => 'Restore partnership';

  @override
  String partner_cancellationRequested(String partner) {
    return '$partner asked to end the partnership';
  }

  @override
  String get partner_cancellationSubtitle => 'Partnership cancellation';

  @override
  String get partner_cancellationEndTitle => 'End partnership';

  @override
  String get partner_cancellationEndContent =>
      'This will delete all shared data. This action is final.';

  @override
  String get partner_cancellationEnded =>
      'Partnership ended. All shared data was deleted.';

  @override
  String get drive_title => 'Our Memories';

  @override
  String get drive_filterAll => 'All';

  @override
  String get drive_filterPhotos => 'Photos';

  @override
  String get drive_filterVideos => 'Videos';

  @override
  String get drive_filterAudio => 'Audio';

  @override
  String get drive_filterPdf => 'PDF';

  @override
  String get drive_filterLikes => 'Likes';

  @override
  String get drive_timelineMonths => 'Months';

  @override
  String get drive_timelineDays => 'Days';

  @override
  String get drive_timelinePhotos => 'Photos';

  @override
  String get drive_timelineZoomOut => 'Zoom out';

  @override
  String get drive_timelineZoomIn => 'Zoom in';

  @override
  String get drive_emptyTitle => 'No memories yet';

  @override
  String get drive_noFilteredResults => 'No items match this filter';

  @override
  String get drive_uploading => 'Uploading...';

  @override
  String get drive_deleteTitle => 'Delete';

  @override
  String get drive_deleteConfirm => 'Do you want to delete this item?';

  @override
  String get drive_videoError => 'Video error';

  @override
  String get drive_audioError => 'Audio error';

  @override
  String get drive_pdfError => 'PDF error';

  @override
  String get drive_pdfInvalid => 'This PDF cannot be opened';

  @override
  String get drive_favoritesTitle => 'Favorites';

  @override
  String get drive_noFavorites => 'No favorites';

  @override
  String get drive_noFavoritesSubtitle =>
      'Mark items in your memories as favorites.';

  @override
  String get drive_takePhoto => 'Take Photo';

  @override
  String get drive_fromGallery => 'From Gallery';

  @override
  String get drive_fromVideo => 'Video';

  @override
  String get drive_fromAudio => 'Audio';

  @override
  String get drive_fromDocuments => 'Document (PDF)';

  @override
  String get drive_unsupportedFile => 'Unsupported file type.';

  @override
  String get drive_uploadComplete => 'Upload complete.';

  @override
  String get drive_deleted => 'Deleted!';

  @override
  String get drive_uploadInProgress => 'Upload in progress…';

  @override
  String get drive_reactionAdded => 'Reaction added!';

  @override
  String get drive_favoriteAdded => 'Added to favorites!';

  @override
  String get drive_favoriteRemoved => 'Removed from favorites!';

  @override
  String get drive_addFavoriteTooltip => 'Add to favorites';

  @override
  String get drive_removeFavoriteTooltip => 'Remove from favorites';

  @override
  String get drive_reactTooltip => 'Add reaction';

  @override
  String get drive_playTooltip => 'Play';

  @override
  String get drive_pauseTooltip => 'Pause';

  @override
  String get drive_openTooltip => 'Open';

  @override
  String get drive_exportTooltip => 'Save to device';

  @override
  String get drive_exportComplete => 'Saved to device.';

  @override
  String get drive_exportFailed => 'Could not save the file.';

  @override
  String get bucket_categoryAll => 'All';

  @override
  String get bucket_categoryTravel => 'Travel';

  @override
  String get bucket_categoryDates => 'Dates';

  @override
  String get bucket_categoryGoals => 'Goals';

  @override
  String get bucket_categoryAdventure => 'Adventure';

  @override
  String get bucket_categoryRomantic => 'Romantic';

  @override
  String get bucket_categoryHomemade => 'Homemade';

  @override
  String get bucket_addGoalTitle => 'Add goal';

  @override
  String get bucket_goalHint => 'What do you want to do together?';

  @override
  String get bucket_categoryLabel => 'Category:';

  @override
  String get bucket_add => 'Add';

  @override
  String get bucket_title => 'Our Bucket List';

  @override
  String get bucket_emptyCategory => 'No goals in this category.';

  @override
  String get bucket_enterText => 'Enter some text';

  @override
  String get bucket_added => 'Goal added!';

  @override
  String get bucket_markedDone => 'Marked as completed.';

  @override
  String get bucket_markedUndone => 'Marked as pending.';

  @override
  String get bucket_deleted => 'Goal deleted!';

  @override
  String get mood_recents => 'RECENT MOODS';

  @override
  String get mood_howFeeling => 'How are you feeling?';

  @override
  String get mood_timeline => 'Timeline';

  @override
  String get mood_today => 'Today';

  @override
  String get mood_sheetTitle => 'Choose your Mood';

  @override
  String get mood_enterEmoji => 'Enter an emoji';

  @override
  String get mood_enterSingleEmoji => 'Enter a single emoji';

  @override
  String get mood_updated => 'Mood updated!';

  @override
  String get mood_noneSet => 'No mood recorded';

  @override
  String get mood_showMore => 'Show more';

  @override
  String get game_historyTitle => 'HISTORY';

  @override
  String get game_noMatches => 'No games yet. Answer the daily question.';

  @override
  String get game_statusBothAgreed => 'You both agreed!';

  @override
  String get game_statusDisagreed => 'Different answers';

  @override
  String get game_statusWaiting => 'Waiting for partner';

  @override
  String get game_statusWaitingForYou => 'Waiting for your answer';

  @override
  String get game_generatingQuestion => 'Fetching the question…';

  @override
  String get game_optionA => 'Option A';

  @override
  String get game_optionB => 'Option B';

  @override
  String get game_allCaughtUp => 'Ready for a new question?';

  @override
  String get game_tryFetchingAgain => 'New question';

  @override
  String get game_invalidOption => 'Error: invalid option';

  @override
  String get game_answerSent => 'Answer sent!';

  @override
  String get game_remindPartner => 'Send a reminder';

  @override
  String get game_reminderSent => 'Reminder sent!';

  @override
  String game_reminderAvailableIn(String time) {
    return 'Available again in $time';
  }

  @override
  String get game_noQuestionAvailable => 'No question available';

  @override
  String get game_allQuestionsCompleted =>
      'You\'ve completed all the questions, wait for new updates.';

  @override
  String get update_availableTitle => 'Update available!';

  @override
  String get update_newVersion => 'A new version of JustUS is available.';

  @override
  String get update_changelogTitle => 'What’s new:';

  @override
  String get update_later => 'Later';

  @override
  String get update_now => 'Update now';

  @override
  String get update_downloading => 'Downloading update…';

  @override
  String update_downloadProgress(
    String percent,
    String received,
    String total,
  ) {
    return '$percent% · $received / $total bytes';
  }

  @override
  String update_downloadProgressUnknown(String received) {
    return '$received bytes downloaded';
  }

  @override
  String get update_downloadComplete => 'Update downloaded';

  @override
  String get update_installing => 'Installing update…';

  @override
  String get update_permissionNeeded =>
      'JustUS needs permission to install unknown apps. Enable it in settings, then return to the app.';

  @override
  String get update_permissionRequired =>
      'Install permission is required to update JustUS. Tap Retry to open settings.';

  @override
  String get update_installFailed =>
      'The update could not be installed. Please try again.';

  @override
  String get update_downloadFailed =>
      'Download failed. Check your connection and try again.';

  @override
  String get update_verificationFailed =>
      'Download verification failed. Please try again.';

  @override
  String get update_retry => 'Retry';

  @override
  String get update_checkTitle => 'Check for updates';

  @override
  String get update_checkSubtitle => 'Check if a newer version is available';

  @override
  String get update_upToDate => 'App is up to date!';

  @override
  String get logout_title => 'Disconnect Session';

  @override
  String get logout_message => 'End your current session?';

  @override
  String get logout_cancel => 'Cancel';

  @override
  String get logout_confirm => 'Disconnect';

  @override
  String get error_dialogTitle => 'Error';

  @override
  String get error_codePrefix => 'Code:';

  @override
  String get feedback_title => 'Report a problem';

  @override
  String get feedback_intro =>
      'You can help us understand what happened. Briefly describe the problem you ran into.';

  @override
  String get feedback_label => 'Your report';

  @override
  String get feedback_hint =>
      'Describe what you were doing when the error occurred...';

  @override
  String get feedback_send => 'Send report';

  @override
  String get feedback_linkedNote =>
      'Your report will be linked to the technical error automatically.';

  @override
  String get feedback_unlinkedNote =>
      'Your report can\'t be linked to the technical error.';

  @override
  String get feedback_sent => 'Report sent. Thank you!';

  @override
  String get feedback_sentUnlinked =>
      'Report sent, but it couldn\'t be linked to the technical error.';

  @override
  String get feedback_empty => 'Write a short description of the problem.';

  @override
  String get feedback_failed => 'Sending failed. Please try again.';

  @override
  String get error_reauthTitle => 'Session expired';

  @override
  String get error_reauthAction => 'Login again';

  @override
  String get error_authFail001 => 'Session expired. Please login again.';

  @override
  String get error_authFail002 => 'Invalid session. Please login.';

  @override
  String get error_authFail004 => 'Access not allowed.';

  @override
  String get error_authFail005 => 'User profile not found.';

  @override
  String get error_authFail006 => 'Unrecognized device. Please login again.';

  @override
  String get error_authFailCred => 'Incorrect email or password.';

  @override
  String get error_authEmailExists =>
      'This email is already registered. Log in or use \"Forgot Password?\" on the login screen.';

  @override
  String get error_authEmailNotConfirmed =>
      'Your email is not confirmed yet. Check your inbox and click the confirmation link, then log in again.';

  @override
  String get error_authPermission001 =>
      'You do not have permission for this action.';

  @override
  String get error_dbRead001 => 'Error loading data.';

  @override
  String get error_dbWrite001 => 'Error while saving.';

  @override
  String get error_dbNotFound001 => 'Resource not found.';

  @override
  String get error_apiValidation001 => 'The entered data is invalid.';

  @override
  String get error_apiValidation002 =>
      'This email already has a JustUS account. Ask your partner for their 6-character code.';

  @override
  String get error_apiValidation003 => 'User not authenticated or invalid ID.';

  @override
  String get error_apiValidation004 =>
      'A partnership or request already exists.';

  @override
  String get error_apiValidation005 => 'Invalid partner email or code.';

  @override
  String get error_apiValidation006 => 'You cannot invite yourself.';

  @override
  String get error_apiValidation007 => 'No active partnership found.';

  @override
  String get error_apiValidation010 =>
      'You can\'t request cancellation for this partnership.';

  @override
  String get error_apiValidation011 =>
      'There is no cancellation request to revert.';

  @override
  String get error_apiValidation012 =>
      'You can\'t perform this cancellation action.';

  @override
  String get error_apiValidation013 =>
      'You can\'t request cancellation again yet. Try later.';

  @override
  String get error_apiValidation014 => 'This cancellation request has expired.';

  @override
  String get error_apiValidation016 => 'The request is too large.';

  @override
  String get error_apiNotFound001 => 'Service unavailable.';

  @override
  String get error_apiTimeout001 => 'The request took too long. Try again.';

  @override
  String get error_apiFail001 => 'Something went wrong. Try again.';

  @override
  String get error_secBlock001 =>
      'Too many requests. Wait before trying again.';

  @override
  String get error_secBlock002 => 'Access temporarily blocked.';

  @override
  String get error_secAuth001 => 'Security authorization failed.';

  @override
  String get error_secAuth002 => 'Invalid session. Please login again.';

  @override
  String get error_sysFail001 => 'Internal server error.';

  @override
  String get error_sysTimeout001 => 'The server took too long. Try again.';

  @override
  String get error_localNetworkError => 'No internet connection.';

  @override
  String get error_localTimeout001 => 'The connection is too slow. Try again.';

  @override
  String get error_localParseError => 'Invalid server response.';

  @override
  String get error_localStorageError => 'Error saving local data.';

  @override
  String get error_localConfigError => 'App configuration error.';

  @override
  String get error_localBindingSecretMissing =>
      'Secure setup failed. Check your connection and try again.';

  @override
  String get error_localMoodDuplicate =>
      'You already set this emoji as your current mood.';

  @override
  String get error_localPartnerNotFound => 'Partner not found.';

  @override
  String get error_unknown => 'An unexpected error occurred.';

  @override
  String auth_confirmEmailMessage(String email) {
    return 'We sent a confirmation link to $email.\n\nClick the link to activate your account, then come back here to sign in.';
  }

  @override
  String auth_validationRequired(String fieldName) {
    return '$fieldName is required';
  }

  @override
  String profile_shareToConnect(String code) {
    return 'Share to connect: $code';
  }

  @override
  String profile_copiedCode(String code) {
    return 'Copied: $code';
  }

  @override
  String profile_appVersion(String version) {
    return 'JustUS Version $version';
  }

  @override
  String bucket_createdOn(String date) {
    return 'Created on: $date';
  }

  @override
  String get notif_requestAccepted_title => 'Request Accepted';

  @override
  String notif_requestAccepted_body(String partnerName) {
    return '$partnerName accepted your request';
  }

  @override
  String get notif_missyou_title => 'Miss You';

  @override
  String notif_missyou_body(String partnerName) {
    return '$partnerName misses you';
  }

  @override
  String get notif_moodUpdated_title => 'New Mood';

  @override
  String notif_moodUpdated_body(String partnerName) {
    return '$partnerName updated their mood';
  }

  @override
  String get notif_answerSubmitted_title => 'New Answer';

  @override
  String notif_answerSubmitted_body(String partnerName) {
    return '$partnerName answered the question';
  }

  @override
  String get notif_answerReminder_title => 'Answer Reminder';

  @override
  String notif_answerReminder_body(String partnerName) {
    return '$partnerName is waiting for your answer';
  }

  @override
  String get notif_newQuestion_title => 'New Couple Question';

  @override
  String get notif_newQuestion_body => 'A new question is available.';

  @override
  String get notif_driveItemAdded_title => 'New Memory Added';

  @override
  String notif_driveItemAdded_body(String partnerName) {
    return '$partnerName added a memory';
  }

  @override
  String get notif_reactionAdded_title => 'New Reaction to a Memory';

  @override
  String notif_reactionAdded_body(String partnerName, String emojiChar) {
    return '$partnerName reacted with $emojiChar';
  }

  @override
  String get notif_bucketItemAdded_title => 'New Goal in the Bucket List';

  @override
  String notif_bucketItemAdded_body(String partnerName) {
    return '$partnerName added a goal';
  }

  @override
  String get notif_cancellationRequested_title => 'Cancellation Request';

  @override
  String notif_cancellationRequested_body(String partnerName) {
    return '$partnerName asked to end the partnership';
  }

  @override
  String get notif_cancellationDeclined_title => 'Cancellation Declined';

  @override
  String notif_cancellationDeclined_body(String partnerName) {
    return '$partnerName declined the cancellation request';
  }

  @override
  String get notif_cancellationAccepted_title => 'Partnership Ended';

  @override
  String notif_cancellationAccepted_body(String partnerName) {
    return '$partnerName accepted the cancellation request';
  }
}
