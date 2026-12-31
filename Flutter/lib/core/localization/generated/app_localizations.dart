import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_it.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('it'),
    Locale('en'),
  ];

  /// Nome dell'app mostrato dal sistema.
  ///
  /// In it, this message translates to:
  /// **'JustUS'**
  String get appTitle;

  /// Titolo della schermata impostazioni.
  ///
  /// In it, this message translates to:
  /// **'Impostazioni'**
  String get settingsTitle;

  /// Sottotitolo descrittivo della schermata impostazioni.
  ///
  /// In it, this message translates to:
  /// **'Preferenze dell\'app e lingua'**
  String get settingsSubtitle;

  /// Intestazione della sezione lingua.
  ///
  /// In it, this message translates to:
  /// **'LINGUA'**
  String get languageSectionTitle;

  /// Titolo della voce impostazioni per la lingua.
  ///
  /// In it, this message translates to:
  /// **'Lingua'**
  String get languageSettingTitle;

  /// Sottotitolo della voce impostazioni per la lingua.
  ///
  /// In it, this message translates to:
  /// **'Cambia lingua in tempo reale'**
  String get languageSettingSubtitle;

  /// Etichetta della lingua attualmente selezionata.
  ///
  /// In it, this message translates to:
  /// **'Lingua corrente'**
  String get currentLanguageLabel;

  /// Messaggio snackbar dopo il cambio lingua.
  ///
  /// In it, this message translates to:
  /// **'Lingua aggiornata'**
  String get languageSavedMessage;

  /// Titolo header della schermata profilo.
  ///
  /// In it, this message translates to:
  /// **'Profilo e impostazioni'**
  String get profileSettingsTitle;

  /// Titolo della sezione impostazioni di sistema.
  ///
  /// In it, this message translates to:
  /// **'SISTEMA'**
  String get systemOverrideSectionTitle;

  /// No description provided for @appTagline.
  ///
  /// In it, this message translates to:
  /// **'Uno spazio privato per la coppia'**
  String get appTagline;

  /// No description provided for @common_you.
  ///
  /// In it, this message translates to:
  /// **'TU'**
  String get common_you;

  /// No description provided for @common_youTitle.
  ///
  /// In it, this message translates to:
  /// **'Tu'**
  String get common_youTitle;

  /// No description provided for @common_partner.
  ///
  /// In it, this message translates to:
  /// **'Partner'**
  String get common_partner;

  /// No description provided for @common_partnerUpper.
  ///
  /// In it, this message translates to:
  /// **'PARTNER'**
  String get common_partnerUpper;

  /// No description provided for @common_cancel.
  ///
  /// In it, this message translates to:
  /// **'Annulla'**
  String get common_cancel;

  /// No description provided for @common_save.
  ///
  /// In it, this message translates to:
  /// **'Salva'**
  String get common_save;

  /// No description provided for @common_close.
  ///
  /// In it, this message translates to:
  /// **'Chiudi'**
  String get common_close;

  /// No description provided for @common_retry.
  ///
  /// In it, this message translates to:
  /// **'Riprova'**
  String get common_retry;

  /// No description provided for @common_delete.
  ///
  /// In it, this message translates to:
  /// **'Elimina'**
  String get common_delete;

  /// No description provided for @common_file.
  ///
  /// In it, this message translates to:
  /// **'File'**
  String get common_file;

  /// No description provided for @common_audio.
  ///
  /// In it, this message translates to:
  /// **'Audio'**
  String get common_audio;

  /// No description provided for @common_back.
  ///
  /// In it, this message translates to:
  /// **'Indietro'**
  String get common_back;

  /// No description provided for @common_showPassword.
  ///
  /// In it, this message translates to:
  /// **'Mostra password'**
  String get common_showPassword;

  /// No description provided for @common_hidePassword.
  ///
  /// In it, this message translates to:
  /// **'Nascondi password'**
  String get common_hidePassword;

  /// No description provided for @nav_home.
  ///
  /// In it, this message translates to:
  /// **'Home'**
  String get nav_home;

  /// No description provided for @nav_games.
  ///
  /// In it, this message translates to:
  /// **'Giochi'**
  String get nav_games;

  /// No description provided for @nav_mood.
  ///
  /// In it, this message translates to:
  /// **'Mood'**
  String get nav_mood;

  /// No description provided for @nav_list.
  ///
  /// In it, this message translates to:
  /// **'Lista'**
  String get nav_list;

  /// No description provided for @nav_drive.
  ///
  /// In it, this message translates to:
  /// **'I nostri ricordi'**
  String get nav_drive;

  /// No description provided for @nav_favorites.
  ///
  /// In it, this message translates to:
  /// **'Preferiti'**
  String get nav_favorites;

  /// No description provided for @nav_profile.
  ///
  /// In it, this message translates to:
  /// **'Profilo'**
  String get nav_profile;

  /// No description provided for @auth_loginTitle.
  ///
  /// In it, this message translates to:
  /// **'Bentornato'**
  String get auth_loginTitle;

  /// No description provided for @auth_loginSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Accedi per riconnetterti con il tuo partner'**
  String get auth_loginSubtitle;

  /// No description provided for @auth_loginNoAccount.
  ///
  /// In it, this message translates to:
  /// **'Non hai un account?'**
  String get auth_loginNoAccount;

  /// No description provided for @auth_signUp.
  ///
  /// In it, this message translates to:
  /// **'Registrati'**
  String get auth_signUp;

  /// No description provided for @auth_emailLabel.
  ///
  /// In it, this message translates to:
  /// **'EMAIL'**
  String get auth_emailLabel;

  /// No description provided for @auth_emailTitle.
  ///
  /// In it, this message translates to:
  /// **'Email'**
  String get auth_emailTitle;

  /// No description provided for @auth_emailHint.
  ///
  /// In it, this message translates to:
  /// **'tu@email.com'**
  String get auth_emailHint;

  /// No description provided for @auth_registerEmailHint.
  ///
  /// In it, this message translates to:
  /// **'mario@example.com'**
  String get auth_registerEmailHint;

  /// No description provided for @auth_registerConfirmPasswordHint.
  ///
  /// In it, this message translates to:
  /// **'Reinserisci la password'**
  String get auth_registerConfirmPasswordHint;

  /// No description provided for @auth_passwordLabel.
  ///
  /// In it, this message translates to:
  /// **'PASSWORD'**
  String get auth_passwordLabel;

  /// No description provided for @auth_passwordTitle.
  ///
  /// In it, this message translates to:
  /// **'Password'**
  String get auth_passwordTitle;

  /// No description provided for @auth_forgotPassword.
  ///
  /// In it, this message translates to:
  /// **'Password dimenticata?'**
  String get auth_forgotPassword;

  /// No description provided for @auth_loginButton.
  ///
  /// In it, this message translates to:
  /// **'Accedi'**
  String get auth_loginButton;

  /// No description provided for @auth_registerTitle.
  ///
  /// In it, this message translates to:
  /// **'Unisciti a JustUS'**
  String get auth_registerTitle;

  /// No description provided for @auth_registerSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Crea un account per collegarti al tuo partner.'**
  String get auth_registerSubtitle;

  /// No description provided for @auth_alreadyAccount.
  ///
  /// In it, this message translates to:
  /// **'Hai già un account?'**
  String get auth_alreadyAccount;

  /// No description provided for @auth_logIn.
  ///
  /// In it, this message translates to:
  /// **'Accedi'**
  String get auth_logIn;

  /// No description provided for @auth_nameLabel.
  ///
  /// In it, this message translates to:
  /// **'IL TUO NOME'**
  String get auth_nameLabel;

  /// No description provided for @auth_nameHint.
  ///
  /// In it, this message translates to:
  /// **'Mario Rossi'**
  String get auth_nameHint;

  /// No description provided for @auth_createAccount.
  ///
  /// In it, this message translates to:
  /// **'Crea account'**
  String get auth_createAccount;

  /// No description provided for @auth_nameFieldName.
  ///
  /// In it, this message translates to:
  /// **'Nome'**
  String get auth_nameFieldName;

  /// No description provided for @auth_confirmEmailTitle.
  ///
  /// In it, this message translates to:
  /// **'Controlla la tua email'**
  String get auth_confirmEmailTitle;

  /// No description provided for @auth_emailConfirmed.
  ///
  /// In it, this message translates to:
  /// **'Email confermata! Ora puoi accedere.'**
  String get auth_emailConfirmed;

  /// No description provided for @auth_goToLogin.
  ///
  /// In it, this message translates to:
  /// **'Vai al login'**
  String get auth_goToLogin;

  /// No description provided for @auth_changePasswordTitle.
  ///
  /// In it, this message translates to:
  /// **'Cambia password'**
  String get auth_changePasswordTitle;

  /// No description provided for @auth_changePasswordSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Crea una nuova password unica e sicura.'**
  String get auth_changePasswordSubtitle;

  /// No description provided for @auth_currentPasswordLabel.
  ///
  /// In it, this message translates to:
  /// **'Password attuale'**
  String get auth_currentPasswordLabel;

  /// No description provided for @auth_currentPasswordHint.
  ///
  /// In it, this message translates to:
  /// **'Inserisci la password attuale'**
  String get auth_currentPasswordHint;

  /// No description provided for @auth_newPasswordLabel.
  ///
  /// In it, this message translates to:
  /// **'Nuova password'**
  String get auth_newPasswordLabel;

  /// No description provided for @auth_newPasswordHint.
  ///
  /// In it, this message translates to:
  /// **'Inserisci la nuova password'**
  String get auth_newPasswordHint;

  /// No description provided for @auth_confirmPasswordLabel.
  ///
  /// In it, this message translates to:
  /// **'Conferma password'**
  String get auth_confirmPasswordLabel;

  /// No description provided for @auth_confirmPasswordHint.
  ///
  /// In it, this message translates to:
  /// **'Reinserisci la nuova password'**
  String get auth_confirmPasswordHint;

  /// No description provided for @auth_updatePassword.
  ///
  /// In it, this message translates to:
  /// **'Aggiorna password'**
  String get auth_updatePassword;

  /// No description provided for @auth_passwordUpdated.
  ///
  /// In it, this message translates to:
  /// **'Password aggiornata con successo!'**
  String get auth_passwordUpdated;

  /// No description provided for @auth_passwordResetSent.
  ///
  /// In it, this message translates to:
  /// **'Email di ripristino password inviata! Controlla la tua casella.'**
  String get auth_passwordResetSent;

  /// No description provided for @auth_resetPasswordTitle.
  ///
  /// In it, this message translates to:
  /// **'Ripristina password'**
  String get auth_resetPasswordTitle;

  /// No description provided for @auth_resetPasswordSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Inserisci una nuova password per il tuo account.'**
  String get auth_resetPasswordSubtitle;

  /// No description provided for @auth_captchaTitle.
  ///
  /// In it, this message translates to:
  /// **'Verifica di sicurezza'**
  String get auth_captchaTitle;

  /// No description provided for @auth_captchaMessage.
  ///
  /// In it, this message translates to:
  /// **'JustUS sta verificando che tu sia un umano...'**
  String get auth_captchaMessage;

  /// No description provided for @auth_captchaMissingConfig.
  ///
  /// In it, this message translates to:
  /// **'Configurazione di sicurezza mancante (Site Key).'**
  String get auth_captchaMissingConfig;

  /// No description provided for @auth_validationEmailRequired.
  ///
  /// In it, this message translates to:
  /// **'L\'email è obbligatoria'**
  String get auth_validationEmailRequired;

  /// No description provided for @auth_validationEmailInvalid.
  ///
  /// In it, this message translates to:
  /// **'Inserisci un\'email valida'**
  String get auth_validationEmailInvalid;

  /// No description provided for @auth_validationPasswordRequired.
  ///
  /// In it, this message translates to:
  /// **'La password è obbligatoria'**
  String get auth_validationPasswordRequired;

  /// No description provided for @auth_validationPasswordMinLength.
  ///
  /// In it, this message translates to:
  /// **'La password deve avere almeno 8 caratteri'**
  String get auth_validationPasswordMinLength;

  /// No description provided for @auth_validationPasswordLowercase.
  ///
  /// In it, this message translates to:
  /// **'Deve contenere almeno una minuscola'**
  String get auth_validationPasswordLowercase;

  /// No description provided for @auth_validationPasswordUppercase.
  ///
  /// In it, this message translates to:
  /// **'Deve contenere almeno una maiuscola'**
  String get auth_validationPasswordUppercase;

  /// No description provided for @auth_validationPasswordNumber.
  ///
  /// In it, this message translates to:
  /// **'Deve contenere almeno un numero'**
  String get auth_validationPasswordNumber;

  /// No description provided for @auth_validationPasswordSymbol.
  ///
  /// In it, this message translates to:
  /// **'Deve contenere almeno un simbolo'**
  String get auth_validationPasswordSymbol;

  /// No description provided for @auth_validationPasswordMismatch.
  ///
  /// In it, this message translates to:
  /// **'Le password non coincidono'**
  String get auth_validationPasswordMismatch;

  /// No description provided for @auth_currentPasswordIncorrect.
  ///
  /// In it, this message translates to:
  /// **'La password attuale non è corretta'**
  String get auth_currentPasswordIncorrect;

  /// No description provided for @auth_partnerSyncFailed.
  ///
  /// In it, this message translates to:
  /// **'Impossibile aggiornare lo stato del partner. Riprova.'**
  String get auth_partnerSyncFailed;

  /// No description provided for @home_daysTogether.
  ///
  /// In it, this message translates to:
  /// **'GIORNI INSIEME'**
  String get home_daysTogether;

  /// No description provided for @home_currentMoodTitle.
  ///
  /// In it, this message translates to:
  /// **'IL NOSTRO MOOD ATTUALE'**
  String get home_currentMoodTitle;

  /// No description provided for @home_updateStatus.
  ///
  /// In it, this message translates to:
  /// **'Aggiorna stato'**
  String get home_updateStatus;

  /// No description provided for @home_bucketListTitle.
  ///
  /// In it, this message translates to:
  /// **'I nostri sogni'**
  String get home_bucketListTitle;

  /// No description provided for @home_bucketListSubtitleDynamic.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 obiettivo in sospeso} other{{count} obiettivi in sospeso}}'**
  String home_bucketListSubtitleDynamic(int count);

  /// No description provided for @home_nudgeTitle.
  ///
  /// In it, this message translates to:
  /// **'Mi manchi...'**
  String get home_nudgeTitle;

  /// No description provided for @home_missYouSent.
  ///
  /// In it, this message translates to:
  /// **'Mi manchi inviato!'**
  String get home_missYouSent;

  /// No description provided for @home_missYouTooFast.
  ///
  /// In it, this message translates to:
  /// **'Aspetta un attimo prima di inviare di nuovo'**
  String get home_missYouTooFast;

  /// No description provided for @settings_notificationsTitle.
  ///
  /// In it, this message translates to:
  /// **'Notifiche'**
  String get settings_notificationsTitle;

  /// No description provided for @settings_notificationsSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Attività e promemoria'**
  String get settings_notificationsSubtitle;

  /// No description provided for @settings_notificationsEnabled.
  ///
  /// In it, this message translates to:
  /// **'Notifiche attivate'**
  String get settings_notificationsEnabled;

  /// No description provided for @settings_notificationsDisabled.
  ///
  /// In it, this message translates to:
  /// **'Notifiche disattivate'**
  String get settings_notificationsDisabled;

  /// No description provided for @settings_themeTitle.
  ///
  /// In it, this message translates to:
  /// **'Tema'**
  String get settings_themeTitle;

  /// No description provided for @settings_themeSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Chiaro o scuro, salvato automaticamente'**
  String get settings_themeSubtitle;

  /// No description provided for @profile_coreConnectionSection.
  ///
  /// In it, this message translates to:
  /// **'CONNESSIONE'**
  String get profile_coreConnectionSection;

  /// No description provided for @profile_debugUtilitiesSection.
  ///
  /// In it, this message translates to:
  /// **'UTILITY DEBUG'**
  String get profile_debugUtilitiesSection;

  /// No description provided for @profile_yourPartnerCodeTitle.
  ///
  /// In it, this message translates to:
  /// **'Il tuo codice partner'**
  String get profile_yourPartnerCodeTitle;

  /// No description provided for @profile_changePasswordSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Cambia la password del tuo account'**
  String get profile_changePasswordSubtitle;

  /// No description provided for @profile_anniversaryTitle.
  ///
  /// In it, this message translates to:
  /// **'Anniversario'**
  String get profile_anniversaryTitle;

  /// No description provided for @profile_anniversaryEmpty.
  ///
  /// In it, this message translates to:
  /// **'Imposta la data dell\'anniversario'**
  String get profile_anniversaryEmpty;

  /// No description provided for @profile_coupleEmojiTitle.
  ///
  /// In it, this message translates to:
  /// **'Emoji della coppia'**
  String get profile_coupleEmojiTitle;

  /// No description provided for @profile_coupleEmojiSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Emoji condivisa con il partner'**
  String get profile_coupleEmojiSubtitle;

  /// No description provided for @profile_wipeDataTitle.
  ///
  /// In it, this message translates to:
  /// **'Cancella dati app'**
  String get profile_wipeDataTitle;

  /// No description provided for @profile_wipeDataSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Resetta tutti i dati tranne l’account'**
  String get profile_wipeDataSubtitle;

  /// No description provided for @profile_wipeConfirmTitle.
  ///
  /// In it, this message translates to:
  /// **'CANCELLARE TUTTI I DATI?'**
  String get profile_wipeConfirmTitle;

  /// No description provided for @profile_wipeConfirmContent.
  ///
  /// In it, this message translates to:
  /// **'Questa azione eliminerà definitivamente ricordi, obiettivi della lista dei desideri, giochi e mood.\n\nLogin e connessione saranno preservati.'**
  String get profile_wipeConfirmContent;

  /// No description provided for @profile_wipeCancel.
  ///
  /// In it, this message translates to:
  /// **'ANNULLA'**
  String get profile_wipeCancel;

  /// No description provided for @profile_wipeConfirm.
  ///
  /// In it, this message translates to:
  /// **'CANCELLA TUTTO'**
  String get profile_wipeConfirm;

  /// No description provided for @profile_dataWiped.
  ///
  /// In it, this message translates to:
  /// **'Dati cancellati. Sincronizzazione...'**
  String get profile_dataWiped;

  /// No description provided for @profile_disconnectSession.
  ///
  /// In it, this message translates to:
  /// **'DISCONNETTI SESSIONE'**
  String get profile_disconnectSession;

  /// No description provided for @profile_cancelRequest.
  ///
  /// In it, this message translates to:
  /// **'RICHIEDI LA CANCELLAZIONE DELLA PARTNERSHIP'**
  String get profile_cancelRequest;

  /// No description provided for @profile_cancelRequestTitle.
  ///
  /// In it, this message translates to:
  /// **'Richiedi la cancellazione della partnership'**
  String get profile_cancelRequestTitle;

  /// No description provided for @profile_cancelRequestContent.
  ///
  /// In it, this message translates to:
  /// **'Il tuo partner deve approvare. L\'app resterà in pausa fino ad allora.'**
  String get profile_cancelRequestContent;

  /// No description provided for @profile_cancelRequestConfirm.
  ///
  /// In it, this message translates to:
  /// **'Richiedi cancellazione'**
  String get profile_cancelRequestConfirm;

  /// No description provided for @profile_cancelRequestSent.
  ///
  /// In it, this message translates to:
  /// **'Cancellazione richiesta'**
  String get profile_cancelRequestSent;

  /// No description provided for @profile_identitySection.
  ///
  /// In it, this message translates to:
  /// **'IDENTITÀ'**
  String get profile_identitySection;

  /// No description provided for @profile_displayNameTitle.
  ///
  /// In it, this message translates to:
  /// **'Nome visualizzato'**
  String get profile_displayNameTitle;

  /// No description provided for @profile_displayNameEmpty.
  ///
  /// In it, this message translates to:
  /// **'Il nome non può essere vuoto'**
  String get profile_displayNameEmpty;

  /// No description provided for @profile_photoTitle.
  ///
  /// In it, this message translates to:
  /// **'Foto profilo'**
  String get profile_photoTitle;

  /// No description provided for @profile_photoSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiorna la foto del profilo'**
  String get profile_photoSubtitle;

  /// No description provided for @profile_saved.
  ///
  /// In it, this message translates to:
  /// **'Salvato!'**
  String get profile_saved;

  /// No description provided for @profile_photoUploading.
  ///
  /// In it, this message translates to:
  /// **'Caricamento foto profilo...'**
  String get profile_photoUploading;

  /// No description provided for @profile_photoCropTitle.
  ///
  /// In it, this message translates to:
  /// **'Regola la foto'**
  String get profile_photoCropTitle;

  /// No description provided for @profile_photoCropHint.
  ///
  /// In it, this message translates to:
  /// **'Pizzica per ingrandire, trascina per spostare. Il cerchio è ciò che vedrà il tuo partner.'**
  String get profile_photoCropHint;

  /// No description provided for @profile_photoCropConfirm.
  ///
  /// In it, this message translates to:
  /// **'Usa foto'**
  String get profile_photoCropConfirm;

  /// No description provided for @profile_photoCropFailed.
  ///
  /// In it, this message translates to:
  /// **'Impossibile preparare la foto'**
  String get profile_photoCropFailed;

  /// No description provided for @onboarding_personalWelcomeTitle.
  ///
  /// In it, this message translates to:
  /// **'Benvenuto in JustUS'**
  String get onboarding_personalWelcomeTitle;

  /// No description provided for @onboarding_personalWelcomeSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Configura il tuo profilo per iniziare il viaggio con il tuo partner.'**
  String get onboarding_personalWelcomeSubtitle;

  /// No description provided for @onboarding_personalPhotoCta.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi una foto (facoltativa)'**
  String get onboarding_personalPhotoCta;

  /// No description provided for @onboarding_personalNameHint.
  ///
  /// In it, this message translates to:
  /// **'Come vuoi essere chiamato?'**
  String get onboarding_personalNameHint;

  /// No description provided for @onboarding_personalPreferencesSection.
  ///
  /// In it, this message translates to:
  /// **'PREFERENZE'**
  String get onboarding_personalPreferencesSection;

  /// No description provided for @onboarding_themeLight.
  ///
  /// In it, this message translates to:
  /// **'Chiaro'**
  String get onboarding_themeLight;

  /// No description provided for @onboarding_themeDark.
  ///
  /// In it, this message translates to:
  /// **'Scuro'**
  String get onboarding_themeDark;

  /// No description provided for @onboarding_continue.
  ///
  /// In it, this message translates to:
  /// **'Continua'**
  String get onboarding_continue;

  /// No description provided for @onboarding_coupleTitle.
  ///
  /// In it, this message translates to:
  /// **'I vostri dettagli'**
  String get onboarding_coupleTitle;

  /// No description provided for @onboarding_coupleSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Confermate emoji e anniversario condivisi.'**
  String get onboarding_coupleSubtitle;

  /// No description provided for @onboarding_coupleSharedSection.
  ///
  /// In it, this message translates to:
  /// **'DATI CONDIVISI'**
  String get onboarding_coupleSharedSection;

  /// No description provided for @onboarding_couplePartnerCompleted.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha già inserito questi valori. Procedi se sono corretti.'**
  String onboarding_couplePartnerCompleted(String partnerName);

  /// No description provided for @onboarding_coupleAnniversaryRequired.
  ///
  /// In it, this message translates to:
  /// **'Seleziona la data dell\'anniversario'**
  String get onboarding_coupleAnniversaryRequired;

  /// No description provided for @onboarding_coupleConfirm.
  ///
  /// In it, this message translates to:
  /// **'Conferma'**
  String get onboarding_coupleConfirm;

  /// No description provided for @onboarding_completeTitle.
  ///
  /// In it, this message translates to:
  /// **'JustUS è pronto per voi'**
  String get onboarding_completeTitle;

  /// No description provided for @onboarding_completeSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Avete preparato il vostro spazio. Ora inizia la vostra storia insieme.'**
  String get onboarding_completeSubtitle;

  /// No description provided for @onboarding_completeAddPhoto.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi foto ora'**
  String get onboarding_completeAddPhoto;

  /// No description provided for @onboarding_completeAddPhotoDescription.
  ///
  /// In it, this message translates to:
  /// **'Caricate le vostre prime foto nella Drive.'**
  String get onboarding_completeAddPhotoDescription;

  /// No description provided for @onboarding_completeChangeMood.
  ///
  /// In it, this message translates to:
  /// **'Cambia il tuo mood'**
  String get onboarding_completeChangeMood;

  /// No description provided for @onboarding_completeChangeMoodDescription.
  ///
  /// In it, this message translates to:
  /// **'Raccontate come vi sentite oggi.'**
  String get onboarding_completeChangeMoodDescription;

  /// No description provided for @onboarding_completeHome.
  ///
  /// In it, this message translates to:
  /// **'Home'**
  String get onboarding_completeHome;

  /// No description provided for @onboarding_completeHomeDescription.
  ///
  /// In it, this message translates to:
  /// **'Tornate alla home.'**
  String get onboarding_completeHomeDescription;

  /// No description provided for @drive_photoCropHint.
  ///
  /// In it, this message translates to:
  /// **'Pizzica per ingrandire, trascina per spostare. Verrà caricato l\'intero rettangolo.'**
  String get drive_photoCropHint;

  /// No description provided for @partner_title.
  ///
  /// In it, this message translates to:
  /// **'Collegati al tuo partner'**
  String get partner_title;

  /// No description provided for @partner_connected.
  ///
  /// In it, this message translates to:
  /// **'CONNESSI'**
  String get partner_connected;

  /// No description provided for @partner_newConnection.
  ///
  /// In it, this message translates to:
  /// **'Collega un partner'**
  String get partner_newConnection;

  /// No description provided for @partner_addPartner.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi partner'**
  String get partner_addPartner;

  /// No description provided for @partner_receivedRequests.
  ///
  /// In it, this message translates to:
  /// **'RICHIESTE RICEVUTE'**
  String get partner_receivedRequests;

  /// No description provided for @partner_sentRequests.
  ///
  /// In it, this message translates to:
  /// **'RICHIESTE INVIATE'**
  String get partner_sentRequests;

  /// No description provided for @partner_noPendingInvites.
  ///
  /// In it, this message translates to:
  /// **'Nessun invito in sospeso'**
  String get partner_noPendingInvites;

  /// No description provided for @partner_logout.
  ///
  /// In it, this message translates to:
  /// **'Logout'**
  String get partner_logout;

  /// No description provided for @partner_personalCodeTitle.
  ///
  /// In it, this message translates to:
  /// **'IL TUO CODICE PERSONALE'**
  String get partner_personalCodeTitle;

  /// No description provided for @partner_codeCopied.
  ///
  /// In it, this message translates to:
  /// **'Codice copiato negli appunti!'**
  String get partner_codeCopied;

  /// No description provided for @partner_personalCodeSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Invia questo codice al tuo partner per connettervi su JustUS!'**
  String get partner_personalCodeSubtitle;

  /// No description provided for @partner_inviteTitle.
  ///
  /// In it, this message translates to:
  /// **'Invita partner'**
  String get partner_inviteTitle;

  /// No description provided for @partner_inviteDescription.
  ///
  /// In it, this message translates to:
  /// **'Inserisci l\'email e il codice del tuo partner per inviare una richiesta.'**
  String get partner_inviteDescription;

  /// No description provided for @partner_emailLabel.
  ///
  /// In it, this message translates to:
  /// **'EMAIL PARTNER'**
  String get partner_emailLabel;

  /// No description provided for @partner_emailHint.
  ///
  /// In it, this message translates to:
  /// **'partner@example.com'**
  String get partner_emailHint;

  /// No description provided for @partner_codeLabel.
  ///
  /// In it, this message translates to:
  /// **'CODICE PARTNER'**
  String get partner_codeLabel;

  /// No description provided for @partner_codeHint.
  ///
  /// In it, this message translates to:
  /// **'ABC123'**
  String get partner_codeHint;

  /// No description provided for @partner_send.
  ///
  /// In it, this message translates to:
  /// **'Invia'**
  String get partner_send;

  /// No description provided for @partner_fillAllFields.
  ///
  /// In it, this message translates to:
  /// **'Compila tutti i campi'**
  String get partner_fillAllFields;

  /// No description provided for @partner_inviteSuccess.
  ///
  /// In it, this message translates to:
  /// **'Invito inviato con successo!'**
  String get partner_inviteSuccess;

  /// No description provided for @partner_inviteEmailPrompt.
  ///
  /// In it, this message translates to:
  /// **'Il tuo partner non ha ancora JustUS? Invia un invito.'**
  String get partner_inviteEmailPrompt;

  /// No description provided for @partner_inviteEmailTitle.
  ///
  /// In it, this message translates to:
  /// **'Invita il tuo partner'**
  String get partner_inviteEmailTitle;

  /// No description provided for @partner_inviteEmailDescription.
  ///
  /// In it, this message translates to:
  /// **'Inserisci l\'email del tuo partner: riceverà un invito per scaricare JustUS e registrarsi.'**
  String get partner_inviteEmailDescription;

  /// No description provided for @partner_inviteEmailSuccess.
  ///
  /// In it, this message translates to:
  /// **'Invito inviato!'**
  String get partner_inviteEmailSuccess;

  /// No description provided for @partner_requestAccepted.
  ///
  /// In it, this message translates to:
  /// **'Richiesta accettata!'**
  String get partner_requestAccepted;

  /// No description provided for @partner_requestRejected.
  ///
  /// In it, this message translates to:
  /// **'Richiesta rifiutata!'**
  String get partner_requestRejected;

  /// No description provided for @partner_wantsToConnect.
  ///
  /// In it, this message translates to:
  /// **'Vuole connettersi'**
  String get partner_wantsToConnect;

  /// No description provided for @partner_waitingResponse.
  ///
  /// In it, this message translates to:
  /// **'In attesa di risposta'**
  String get partner_waitingResponse;

  /// No description provided for @partner_acceptTooltip.
  ///
  /// In it, this message translates to:
  /// **'Accetta'**
  String get partner_acceptTooltip;

  /// No description provided for @partner_declineTooltip.
  ///
  /// In it, this message translates to:
  /// **'Rifiuta'**
  String get partner_declineTooltip;

  /// No description provided for @partner_cancelRequestTooltip.
  ///
  /// In it, this message translates to:
  /// **'Annulla richiesta'**
  String get partner_cancelRequestTooltip;

  /// No description provided for @partner_cancellationWaiting.
  ///
  /// In it, this message translates to:
  /// **'Cancellazione richiesta. In attesa che {partner} approvi per continuare.'**
  String partner_cancellationWaiting(String partner);

  /// No description provided for @partner_restorePartnership.
  ///
  /// In it, this message translates to:
  /// **'Ripristina partnership'**
  String get partner_restorePartnership;

  /// No description provided for @partner_cancellationRequested.
  ///
  /// In it, this message translates to:
  /// **'{partner} ha chiesto di interrompere la partnership'**
  String partner_cancellationRequested(String partner);

  /// No description provided for @partner_cancellationSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Cancellazione partnership'**
  String get partner_cancellationSubtitle;

  /// No description provided for @partner_cancellationEndTitle.
  ///
  /// In it, this message translates to:
  /// **'Interrompi la partnership'**
  String get partner_cancellationEndTitle;

  /// No description provided for @partner_cancellationEndContent.
  ///
  /// In it, this message translates to:
  /// **'Tutti i dati condivisi verranno eliminati. L\'azione è definitiva.'**
  String get partner_cancellationEndContent;

  /// No description provided for @partner_cancellationEnded.
  ///
  /// In it, this message translates to:
  /// **'Partnership interrotta. Tutti i dati condivisi sono stati eliminati.'**
  String get partner_cancellationEnded;

  /// No description provided for @drive_title.
  ///
  /// In it, this message translates to:
  /// **'I nostri ricordi'**
  String get drive_title;

  /// No description provided for @drive_filterAll.
  ///
  /// In it, this message translates to:
  /// **'Tutti'**
  String get drive_filterAll;

  /// No description provided for @drive_filterPhotos.
  ///
  /// In it, this message translates to:
  /// **'Foto'**
  String get drive_filterPhotos;

  /// No description provided for @drive_filterVideos.
  ///
  /// In it, this message translates to:
  /// **'Video'**
  String get drive_filterVideos;

  /// No description provided for @drive_filterAudio.
  ///
  /// In it, this message translates to:
  /// **'Audio'**
  String get drive_filterAudio;

  /// No description provided for @drive_filterPdf.
  ///
  /// In it, this message translates to:
  /// **'PDF'**
  String get drive_filterPdf;

  /// No description provided for @drive_filterLikes.
  ///
  /// In it, this message translates to:
  /// **'Like'**
  String get drive_filterLikes;

  /// No description provided for @drive_timelineMonths.
  ///
  /// In it, this message translates to:
  /// **'Mesi'**
  String get drive_timelineMonths;

  /// No description provided for @drive_timelineDays.
  ///
  /// In it, this message translates to:
  /// **'Giorni'**
  String get drive_timelineDays;

  /// No description provided for @drive_timelinePhotos.
  ///
  /// In it, this message translates to:
  /// **'Foto'**
  String get drive_timelinePhotos;

  /// No description provided for @drive_timelineZoomOut.
  ///
  /// In it, this message translates to:
  /// **'Riduci'**
  String get drive_timelineZoomOut;

  /// No description provided for @drive_timelineZoomIn.
  ///
  /// In it, this message translates to:
  /// **'Ingrandisci'**
  String get drive_timelineZoomIn;

  /// No description provided for @drive_emptyTitle.
  ///
  /// In it, this message translates to:
  /// **'Ancora nessun ricordo'**
  String get drive_emptyTitle;

  /// No description provided for @drive_noFilteredResults.
  ///
  /// In it, this message translates to:
  /// **'Nessun elemento corrisponde a questo filtro'**
  String get drive_noFilteredResults;

  /// No description provided for @drive_uploading.
  ///
  /// In it, this message translates to:
  /// **'Caricamento...'**
  String get drive_uploading;

  /// No description provided for @drive_deleteTitle.
  ///
  /// In it, this message translates to:
  /// **'Elimina'**
  String get drive_deleteTitle;

  /// No description provided for @drive_deleteConfirm.
  ///
  /// In it, this message translates to:
  /// **'Vuoi eliminare questo elemento?'**
  String get drive_deleteConfirm;

  /// No description provided for @drive_videoError.
  ///
  /// In it, this message translates to:
  /// **'Errore video'**
  String get drive_videoError;

  /// No description provided for @drive_audioError.
  ///
  /// In it, this message translates to:
  /// **'Errore audio'**
  String get drive_audioError;

  /// No description provided for @drive_pdfError.
  ///
  /// In it, this message translates to:
  /// **'Errore PDF'**
  String get drive_pdfError;

  /// No description provided for @drive_pdfInvalid.
  ///
  /// In it, this message translates to:
  /// **'Impossibile aprire questo PDF'**
  String get drive_pdfInvalid;

  /// No description provided for @drive_favoritesTitle.
  ///
  /// In it, this message translates to:
  /// **'Preferiti'**
  String get drive_favoritesTitle;

  /// No description provided for @drive_noFavorites.
  ///
  /// In it, this message translates to:
  /// **'Nessun preferito'**
  String get drive_noFavorites;

  /// No description provided for @drive_noFavoritesSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi ai preferiti gli elementi dei vostri ricordi.'**
  String get drive_noFavoritesSubtitle;

  /// No description provided for @drive_takePhoto.
  ///
  /// In it, this message translates to:
  /// **'Scatta foto'**
  String get drive_takePhoto;

  /// No description provided for @drive_fromGallery.
  ///
  /// In it, this message translates to:
  /// **'Dalla galleria'**
  String get drive_fromGallery;

  /// No description provided for @drive_fromVideo.
  ///
  /// In it, this message translates to:
  /// **'Video'**
  String get drive_fromVideo;

  /// No description provided for @drive_fromAudio.
  ///
  /// In it, this message translates to:
  /// **'Audio'**
  String get drive_fromAudio;

  /// No description provided for @drive_fromDocuments.
  ///
  /// In it, this message translates to:
  /// **'Documento (PDF)'**
  String get drive_fromDocuments;

  /// No description provided for @drive_unsupportedFile.
  ///
  /// In it, this message translates to:
  /// **'Tipo di file non supportato.'**
  String get drive_unsupportedFile;

  /// No description provided for @drive_uploadComplete.
  ///
  /// In it, this message translates to:
  /// **'Caricamento completato.'**
  String get drive_uploadComplete;

  /// No description provided for @drive_deleted.
  ///
  /// In it, this message translates to:
  /// **'Eliminato!'**
  String get drive_deleted;

  /// No description provided for @drive_uploadInProgress.
  ///
  /// In it, this message translates to:
  /// **'Caricamento in corso…'**
  String get drive_uploadInProgress;

  /// No description provided for @drive_reactionAdded.
  ///
  /// In it, this message translates to:
  /// **'Reazione aggiunta!'**
  String get drive_reactionAdded;

  /// No description provided for @drive_favoriteAdded.
  ///
  /// In it, this message translates to:
  /// **'Aggiunto ai preferiti!'**
  String get drive_favoriteAdded;

  /// No description provided for @drive_favoriteRemoved.
  ///
  /// In it, this message translates to:
  /// **'Rimosso dai preferiti!'**
  String get drive_favoriteRemoved;

  /// No description provided for @drive_addFavoriteTooltip.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi ai preferiti'**
  String get drive_addFavoriteTooltip;

  /// No description provided for @drive_removeFavoriteTooltip.
  ///
  /// In it, this message translates to:
  /// **'Rimuovi dai preferiti'**
  String get drive_removeFavoriteTooltip;

  /// No description provided for @drive_reactTooltip.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi reazione'**
  String get drive_reactTooltip;

  /// No description provided for @drive_playTooltip.
  ///
  /// In it, this message translates to:
  /// **'Riproduci'**
  String get drive_playTooltip;

  /// No description provided for @drive_pauseTooltip.
  ///
  /// In it, this message translates to:
  /// **'Pausa'**
  String get drive_pauseTooltip;

  /// No description provided for @drive_openTooltip.
  ///
  /// In it, this message translates to:
  /// **'Apri'**
  String get drive_openTooltip;

  /// No description provided for @drive_exportTooltip.
  ///
  /// In it, this message translates to:
  /// **'Salva sul dispositivo'**
  String get drive_exportTooltip;

  /// No description provided for @drive_exportComplete.
  ///
  /// In it, this message translates to:
  /// **'Salvato sul dispositivo.'**
  String get drive_exportComplete;

  /// No description provided for @drive_exportFailed.
  ///
  /// In it, this message translates to:
  /// **'Impossibile salvare il file.'**
  String get drive_exportFailed;

  /// No description provided for @bucket_categoryAll.
  ///
  /// In it, this message translates to:
  /// **'Tutti'**
  String get bucket_categoryAll;

  /// No description provided for @bucket_categoryTravel.
  ///
  /// In it, this message translates to:
  /// **'Viaggi'**
  String get bucket_categoryTravel;

  /// No description provided for @bucket_categoryDates.
  ///
  /// In it, this message translates to:
  /// **'Appuntamenti'**
  String get bucket_categoryDates;

  /// No description provided for @bucket_categoryGoals.
  ///
  /// In it, this message translates to:
  /// **'Obiettivi'**
  String get bucket_categoryGoals;

  /// No description provided for @bucket_categoryAdventure.
  ///
  /// In it, this message translates to:
  /// **'Avventura'**
  String get bucket_categoryAdventure;

  /// No description provided for @bucket_categoryRomantic.
  ///
  /// In it, this message translates to:
  /// **'Romantico'**
  String get bucket_categoryRomantic;

  /// No description provided for @bucket_categoryHomemade.
  ///
  /// In it, this message translates to:
  /// **'Fatto in casa'**
  String get bucket_categoryHomemade;

  /// No description provided for @bucket_addGoalTitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi obiettivo'**
  String get bucket_addGoalTitle;

  /// No description provided for @bucket_goalHint.
  ///
  /// In it, this message translates to:
  /// **'Cosa vuoi fare insieme?'**
  String get bucket_goalHint;

  /// No description provided for @bucket_categoryLabel.
  ///
  /// In it, this message translates to:
  /// **'Categoria:'**
  String get bucket_categoryLabel;

  /// No description provided for @bucket_add.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi'**
  String get bucket_add;

  /// No description provided for @bucket_title.
  ///
  /// In it, this message translates to:
  /// **'I nostri sogni'**
  String get bucket_title;

  /// No description provided for @bucket_emptyCategory.
  ///
  /// In it, this message translates to:
  /// **'Nessun obiettivo in questa categoria.'**
  String get bucket_emptyCategory;

  /// No description provided for @bucket_enterText.
  ///
  /// In it, this message translates to:
  /// **'Inserisci del testo'**
  String get bucket_enterText;

  /// No description provided for @bucket_added.
  ///
  /// In it, this message translates to:
  /// **'Obiettivo aggiunto!'**
  String get bucket_added;

  /// No description provided for @bucket_markedDone.
  ///
  /// In it, this message translates to:
  /// **'Obiettivo completato.'**
  String get bucket_markedDone;

  /// No description provided for @bucket_markedUndone.
  ///
  /// In it, this message translates to:
  /// **'Obiettivo riaperto.'**
  String get bucket_markedUndone;

  /// No description provided for @bucket_deleted.
  ///
  /// In it, this message translates to:
  /// **'Obiettivo eliminato!'**
  String get bucket_deleted;

  /// No description provided for @mood_recents.
  ///
  /// In it, this message translates to:
  /// **'MOOD RECENTI'**
  String get mood_recents;

  /// No description provided for @mood_howFeeling.
  ///
  /// In it, this message translates to:
  /// **'Come ti senti?'**
  String get mood_howFeeling;

  /// No description provided for @mood_timeline.
  ///
  /// In it, this message translates to:
  /// **'Timeline'**
  String get mood_timeline;

  /// No description provided for @mood_today.
  ///
  /// In it, this message translates to:
  /// **'Oggi'**
  String get mood_today;

  /// No description provided for @mood_sheetTitle.
  ///
  /// In it, this message translates to:
  /// **'Scegli il tuo Mood'**
  String get mood_sheetTitle;

  /// No description provided for @mood_enterEmoji.
  ///
  /// In it, this message translates to:
  /// **'Inserisci un\'emoji'**
  String get mood_enterEmoji;

  /// No description provided for @mood_enterSingleEmoji.
  ///
  /// In it, this message translates to:
  /// **'Inserisci una sola emoji'**
  String get mood_enterSingleEmoji;

  /// No description provided for @mood_updated.
  ///
  /// In it, this message translates to:
  /// **'Mood aggiornato!'**
  String get mood_updated;

  /// No description provided for @mood_noneSet.
  ///
  /// In it, this message translates to:
  /// **'Nessun mood registrato'**
  String get mood_noneSet;

  /// No description provided for @mood_showMore.
  ///
  /// In it, this message translates to:
  /// **'Mostra altri'**
  String get mood_showMore;

  /// No description provided for @game_historyTitle.
  ///
  /// In it, this message translates to:
  /// **'STORICO'**
  String get game_historyTitle;

  /// No description provided for @game_noMatches.
  ///
  /// In it, this message translates to:
  /// **'Nessun gioco ancora. Rispondi alla domanda del giorno.'**
  String get game_noMatches;

  /// No description provided for @game_statusBothAgreed.
  ///
  /// In it, this message translates to:
  /// **'Siete entrambi d’accordo!'**
  String get game_statusBothAgreed;

  /// No description provided for @game_statusDisagreed.
  ///
  /// In it, this message translates to:
  /// **'Risposte diverse'**
  String get game_statusDisagreed;

  /// No description provided for @game_statusWaiting.
  ///
  /// In it, this message translates to:
  /// **'In attesa del partner'**
  String get game_statusWaiting;

  /// No description provided for @game_statusWaitingForYou.
  ///
  /// In it, this message translates to:
  /// **'In attesa della tua risposta'**
  String get game_statusWaitingForYou;

  /// No description provided for @game_generatingQuestion.
  ///
  /// In it, this message translates to:
  /// **'Recupero della domanda…'**
  String get game_generatingQuestion;

  /// No description provided for @game_optionA.
  ///
  /// In it, this message translates to:
  /// **'Opzione A'**
  String get game_optionA;

  /// No description provided for @game_optionB.
  ///
  /// In it, this message translates to:
  /// **'Opzione B'**
  String get game_optionB;

  /// No description provided for @game_allCaughtUp.
  ///
  /// In it, this message translates to:
  /// **'Pronti per una nuova domanda?'**
  String get game_allCaughtUp;

  /// No description provided for @game_tryFetchingAgain.
  ///
  /// In it, this message translates to:
  /// **'Nuova domanda'**
  String get game_tryFetchingAgain;

  /// No description provided for @game_invalidOption.
  ///
  /// In it, this message translates to:
  /// **'Errore: opzione non valida'**
  String get game_invalidOption;

  /// No description provided for @game_answerSent.
  ///
  /// In it, this message translates to:
  /// **'Risposta inviata!'**
  String get game_answerSent;

  /// No description provided for @game_remindPartner.
  ///
  /// In it, this message translates to:
  /// **'Invia un promemoria'**
  String get game_remindPartner;

  /// No description provided for @game_reminderSent.
  ///
  /// In it, this message translates to:
  /// **'Promemoria inviato!'**
  String get game_reminderSent;

  /// No description provided for @game_reminderAvailableIn.
  ///
  /// In it, this message translates to:
  /// **'Disponibile di nuovo tra {time}'**
  String game_reminderAvailableIn(String time);

  /// No description provided for @game_noQuestionAvailable.
  ///
  /// In it, this message translates to:
  /// **'Nessuna domanda disponibile'**
  String get game_noQuestionAvailable;

  /// No description provided for @game_allQuestionsCompleted.
  ///
  /// In it, this message translates to:
  /// **'Avete terminato tutte le domande, attendete nuovi aggiornamenti.'**
  String get game_allQuestionsCompleted;

  /// No description provided for @update_availableTitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiornamento disponibile!'**
  String get update_availableTitle;

  /// No description provided for @update_newVersion.
  ///
  /// In it, this message translates to:
  /// **'È disponibile una nuova versione di JustUS.'**
  String get update_newVersion;

  /// No description provided for @update_changelogTitle.
  ///
  /// In it, this message translates to:
  /// **'Novità:'**
  String get update_changelogTitle;

  /// No description provided for @update_later.
  ///
  /// In it, this message translates to:
  /// **'Più tardi'**
  String get update_later;

  /// No description provided for @update_now.
  ///
  /// In it, this message translates to:
  /// **'Aggiorna ora'**
  String get update_now;

  /// No description provided for @update_downloading.
  ///
  /// In it, this message translates to:
  /// **'Download aggiornamento…'**
  String get update_downloading;

  /// No description provided for @update_downloadProgress.
  ///
  /// In it, this message translates to:
  /// **'{percent}% · {received} / {total} byte'**
  String update_downloadProgress(String percent, String received, String total);

  /// No description provided for @update_downloadProgressUnknown.
  ///
  /// In it, this message translates to:
  /// **'{received} byte scaricati'**
  String update_downloadProgressUnknown(String received);

  /// No description provided for @update_downloadComplete.
  ///
  /// In it, this message translates to:
  /// **'Aggiornamento scaricato'**
  String get update_downloadComplete;

  /// No description provided for @update_installing.
  ///
  /// In it, this message translates to:
  /// **'Installazione aggiornamento…'**
  String get update_installing;

  /// No description provided for @update_permissionNeeded.
  ///
  /// In it, this message translates to:
  /// **'JustUS necessita del permesso di installare app sconosciute. Abilitalo nelle impostazioni e torna nell’app.'**
  String get update_permissionNeeded;

  /// No description provided for @update_permissionRequired.
  ///
  /// In it, this message translates to:
  /// **'Il permesso di installazione è necessario per aggiornare JustUS. Tocca Riprova per aprire le impostazioni.'**
  String get update_permissionRequired;

  /// No description provided for @update_installFailed.
  ///
  /// In it, this message translates to:
  /// **'Impossibile installare l’aggiornamento. Riprova.'**
  String get update_installFailed;

  /// No description provided for @update_downloadFailed.
  ///
  /// In it, this message translates to:
  /// **'Download non riuscito. Controlla la connessione e riprova.'**
  String get update_downloadFailed;

  /// No description provided for @update_verificationFailed.
  ///
  /// In it, this message translates to:
  /// **'Verifica del download non riuscita. Riprova.'**
  String get update_verificationFailed;

  /// No description provided for @update_retry.
  ///
  /// In it, this message translates to:
  /// **'Riprova'**
  String get update_retry;

  /// No description provided for @update_checkTitle.
  ///
  /// In it, this message translates to:
  /// **'Controlla aggiornamenti'**
  String get update_checkTitle;

  /// No description provided for @update_checkSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Verifica se è disponibile una versione più recente'**
  String get update_checkSubtitle;

  /// No description provided for @update_upToDate.
  ///
  /// In it, this message translates to:
  /// **'L\'app è aggiornata!'**
  String get update_upToDate;

  /// No description provided for @logout_title.
  ///
  /// In it, this message translates to:
  /// **'Disconnetti sessione'**
  String get logout_title;

  /// No description provided for @logout_message.
  ///
  /// In it, this message translates to:
  /// **'Terminare la sessione corrente?'**
  String get logout_message;

  /// No description provided for @logout_cancel.
  ///
  /// In it, this message translates to:
  /// **'Annulla'**
  String get logout_cancel;

  /// No description provided for @logout_confirm.
  ///
  /// In it, this message translates to:
  /// **'Disconnetti'**
  String get logout_confirm;

  /// No description provided for @error_dialogTitle.
  ///
  /// In it, this message translates to:
  /// **'Errore'**
  String get error_dialogTitle;

  /// No description provided for @error_codePrefix.
  ///
  /// In it, this message translates to:
  /// **'Codice:'**
  String get error_codePrefix;

  /// No description provided for @feedback_title.
  ///
  /// In it, this message translates to:
  /// **'Segnala un problema'**
  String get feedback_title;

  /// No description provided for @feedback_intro.
  ///
  /// In it, this message translates to:
  /// **'Puoi aiutarci a capire cosa è successo. Descrivi brevemente il problema riscontrato.'**
  String get feedback_intro;

  /// No description provided for @feedback_label.
  ///
  /// In it, this message translates to:
  /// **'La tua segnalazione'**
  String get feedback_label;

  /// No description provided for @feedback_hint.
  ///
  /// In it, this message translates to:
  /// **'Descrivi cosa stavi facendo quando si è verificato l\'errore...'**
  String get feedback_hint;

  /// No description provided for @feedback_send.
  ///
  /// In it, this message translates to:
  /// **'Invia segnalazione'**
  String get feedback_send;

  /// No description provided for @feedback_linkedNote.
  ///
  /// In it, this message translates to:
  /// **'La segnalazione sarà collegata automaticamente all\'errore tecnico.'**
  String get feedback_linkedNote;

  /// No description provided for @feedback_unlinkedNote.
  ///
  /// In it, this message translates to:
  /// **'La segnalazione non potrà essere collegata all\'errore tecnico.'**
  String get feedback_unlinkedNote;

  /// No description provided for @feedback_sent.
  ///
  /// In it, this message translates to:
  /// **'Segnalazione inviata. Grazie!'**
  String get feedback_sent;

  /// No description provided for @feedback_sentUnlinked.
  ///
  /// In it, this message translates to:
  /// **'Segnalazione inviata, ma non è stato possibile collegarla all\'errore tecnico.'**
  String get feedback_sentUnlinked;

  /// No description provided for @feedback_empty.
  ///
  /// In it, this message translates to:
  /// **'Scrivi una breve descrizione del problema.'**
  String get feedback_empty;

  /// No description provided for @feedback_failed.
  ///
  /// In it, this message translates to:
  /// **'Invio non riuscito. Riprova.'**
  String get feedback_failed;

  /// No description provided for @error_reauthTitle.
  ///
  /// In it, this message translates to:
  /// **'Sessione scaduta'**
  String get error_reauthTitle;

  /// No description provided for @error_reauthAction.
  ///
  /// In it, this message translates to:
  /// **'Accedi di nuovo'**
  String get error_reauthAction;

  /// No description provided for @error_authFail001.
  ///
  /// In it, this message translates to:
  /// **'Sessione scaduta. Effettua di nuovo il login.'**
  String get error_authFail001;

  /// No description provided for @error_authFail002.
  ///
  /// In it, this message translates to:
  /// **'Sessione non valida. Effettua il login.'**
  String get error_authFail002;

  /// No description provided for @error_authFail004.
  ///
  /// In it, this message translates to:
  /// **'Accesso non consentito.'**
  String get error_authFail004;

  /// No description provided for @error_authFail005.
  ///
  /// In it, this message translates to:
  /// **'Profilo utente non trovato.'**
  String get error_authFail005;

  /// No description provided for @error_authFail006.
  ///
  /// In it, this message translates to:
  /// **'Dispositivo non riconosciuto. Accedi di nuovo.'**
  String get error_authFail006;

  /// No description provided for @error_authFailCred.
  ///
  /// In it, this message translates to:
  /// **'Email o password non corretti.'**
  String get error_authFailCred;

  /// No description provided for @error_authEmailExists.
  ///
  /// In it, this message translates to:
  /// **'Questa email è già registrata. Accedi oppure usa «Password dimenticata?» nella schermata di login.'**
  String get error_authEmailExists;

  /// No description provided for @error_authEmailNotConfirmed.
  ///
  /// In it, this message translates to:
  /// **'La tua email non è ancora confermata. Controlla la tua casella di posta e clicca il link di conferma, poi accedi di nuovo.'**
  String get error_authEmailNotConfirmed;

  /// No description provided for @error_authPermission001.
  ///
  /// In it, this message translates to:
  /// **'Non hai i permessi per questa operazione.'**
  String get error_authPermission001;

  /// No description provided for @error_dbRead001.
  ///
  /// In it, this message translates to:
  /// **'Errore durante il caricamento dei dati.'**
  String get error_dbRead001;

  /// No description provided for @error_dbWrite001.
  ///
  /// In it, this message translates to:
  /// **'Errore durante il salvataggio.'**
  String get error_dbWrite001;

  /// No description provided for @error_dbNotFound001.
  ///
  /// In it, this message translates to:
  /// **'Risorsa non trovata.'**
  String get error_dbNotFound001;

  /// No description provided for @error_apiValidation001.
  ///
  /// In it, this message translates to:
  /// **'I dati inseriti non sono validi.'**
  String get error_apiValidation001;

  /// No description provided for @error_apiValidation002.
  ///
  /// In it, this message translates to:
  /// **'Questa email ha già un account JustUS. Chiedi al tuo partner il codice di 6 caratteri.'**
  String get error_apiValidation002;

  /// No description provided for @error_apiValidation003.
  ///
  /// In it, this message translates to:
  /// **'Utente non autenticato o ID non valido.'**
  String get error_apiValidation003;

  /// No description provided for @error_apiValidation004.
  ///
  /// In it, this message translates to:
  /// **'Hai già una partnership o una richiesta attiva.'**
  String get error_apiValidation004;

  /// No description provided for @error_apiValidation005.
  ///
  /// In it, this message translates to:
  /// **'Email o codice partner non validi.'**
  String get error_apiValidation005;

  /// No description provided for @error_apiValidation006.
  ///
  /// In it, this message translates to:
  /// **'Non puoi invitare te stesso.'**
  String get error_apiValidation006;

  /// No description provided for @error_apiValidation007.
  ///
  /// In it, this message translates to:
  /// **'Non hai una partnership attiva.'**
  String get error_apiValidation007;

  /// No description provided for @error_apiValidation010.
  ///
  /// In it, this message translates to:
  /// **'Non puoi richiedere la cancellazione di questa partnership.'**
  String get error_apiValidation010;

  /// No description provided for @error_apiValidation011.
  ///
  /// In it, this message translates to:
  /// **'Non c\'è alcuna richiesta di cancellazione da annullare.'**
  String get error_apiValidation011;

  /// No description provided for @error_apiValidation012.
  ///
  /// In it, this message translates to:
  /// **'Non puoi eseguire questa azione di cancellazione.'**
  String get error_apiValidation012;

  /// No description provided for @error_apiValidation013.
  ///
  /// In it, this message translates to:
  /// **'Non puoi richiedere la cancellazione di nuovo. Riprova più tardi.'**
  String get error_apiValidation013;

  /// No description provided for @error_apiValidation014.
  ///
  /// In it, this message translates to:
  /// **'Questa richiesta di cancellazione è scaduta.'**
  String get error_apiValidation014;

  /// No description provided for @error_apiValidation016.
  ///
  /// In it, this message translates to:
  /// **'La richiesta è troppo grande.'**
  String get error_apiValidation016;

  /// No description provided for @error_apiNotFound001.
  ///
  /// In it, this message translates to:
  /// **'Servizio non disponibile.'**
  String get error_apiNotFound001;

  /// No description provided for @error_apiTimeout001.
  ///
  /// In it, this message translates to:
  /// **'La richiesta ha impiegato troppo. Riprova.'**
  String get error_apiTimeout001;

  /// No description provided for @error_apiFail001.
  ///
  /// In it, this message translates to:
  /// **'Si è verificato un errore. Riprova.'**
  String get error_apiFail001;

  /// No description provided for @error_secBlock001.
  ///
  /// In it, this message translates to:
  /// **'Troppe richieste. Attendi prima di riprovare.'**
  String get error_secBlock001;

  /// No description provided for @error_secBlock002.
  ///
  /// In it, this message translates to:
  /// **'Accesso temporaneamente bloccato.'**
  String get error_secBlock002;

  /// No description provided for @error_secAuth001.
  ///
  /// In it, this message translates to:
  /// **'Autorizzazione di sicurezza non riuscita.'**
  String get error_secAuth001;

  /// No description provided for @error_secAuth002.
  ///
  /// In it, this message translates to:
  /// **'Sessione non valida. Effettua di nuovo il login.'**
  String get error_secAuth002;

  /// No description provided for @error_sysFail001.
  ///
  /// In it, this message translates to:
  /// **'Errore interno del server.'**
  String get error_sysFail001;

  /// No description provided for @error_sysTimeout001.
  ///
  /// In it, this message translates to:
  /// **'Il server ha impiegato troppo. Riprova.'**
  String get error_sysTimeout001;

  /// No description provided for @error_localNetworkError.
  ///
  /// In it, this message translates to:
  /// **'Nessuna connessione a Internet.'**
  String get error_localNetworkError;

  /// No description provided for @error_localTimeout001.
  ///
  /// In it, this message translates to:
  /// **'La connessione è troppo lenta. Riprova.'**
  String get error_localTimeout001;

  /// No description provided for @error_localParseError.
  ///
  /// In it, this message translates to:
  /// **'Risposta del server non valida.'**
  String get error_localParseError;

  /// No description provided for @error_localStorageError.
  ///
  /// In it, this message translates to:
  /// **'Errore nel salvataggio dei dati locali.'**
  String get error_localStorageError;

  /// No description provided for @error_localConfigError.
  ///
  /// In it, this message translates to:
  /// **'Errore di configurazione dell\'app.'**
  String get error_localConfigError;

  /// No description provided for @error_localBindingSecretMissing.
  ///
  /// In it, this message translates to:
  /// **'Preparazione sicura non riuscita. Controlla la connessione e riprova.'**
  String get error_localBindingSecretMissing;

  /// No description provided for @error_localMoodDuplicate.
  ///
  /// In it, this message translates to:
  /// **'Hai già impostato questa emoji come mood attuale.'**
  String get error_localMoodDuplicate;

  /// No description provided for @error_localPartnerNotFound.
  ///
  /// In it, this message translates to:
  /// **'Partner non trovato.'**
  String get error_localPartnerNotFound;

  /// No description provided for @error_unknown.
  ///
  /// In it, this message translates to:
  /// **'Si è verificato un errore imprevisto.'**
  String get error_unknown;

  /// No description provided for @auth_confirmEmailMessage.
  ///
  /// In it, this message translates to:
  /// **'Abbiamo inviato un link di conferma a {email}.\n\nClicca sul link per attivare il tuo account, poi torna qui per accedere.'**
  String auth_confirmEmailMessage(String email);

  /// No description provided for @auth_validationRequired.
  ///
  /// In it, this message translates to:
  /// **'Il campo {fieldName} è obbligatorio'**
  String auth_validationRequired(String fieldName);

  /// No description provided for @profile_shareToConnect.
  ///
  /// In it, this message translates to:
  /// **'Condividi per connetterti: {code}'**
  String profile_shareToConnect(String code);

  /// No description provided for @profile_copiedCode.
  ///
  /// In it, this message translates to:
  /// **'Copiato: {code}'**
  String profile_copiedCode(String code);

  /// No description provided for @profile_appVersion.
  ///
  /// In it, this message translates to:
  /// **'Versione JustUS {version}'**
  String profile_appVersion(String version);

  /// No description provided for @bucket_createdOn.
  ///
  /// In it, this message translates to:
  /// **'Creato il: {date}'**
  String bucket_createdOn(String date);

  /// No description provided for @notif_requestAccepted_title.
  ///
  /// In it, this message translates to:
  /// **'Richiesta accettata'**
  String get notif_requestAccepted_title;

  /// No description provided for @notif_requestAccepted_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha accettato la tua richiesta'**
  String notif_requestAccepted_body(String partnerName);

  /// No description provided for @notif_missyou_title.
  ///
  /// In it, this message translates to:
  /// **'Mi manchi'**
  String get notif_missyou_title;

  /// No description provided for @notif_missyou_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} sente la tua mancanza'**
  String notif_missyou_body(String partnerName);

  /// No description provided for @notif_moodUpdated_title.
  ///
  /// In it, this message translates to:
  /// **'Nuovo mood'**
  String get notif_moodUpdated_title;

  /// No description provided for @notif_moodUpdated_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha aggiornato il mood'**
  String notif_moodUpdated_body(String partnerName);

  /// No description provided for @notif_answerSubmitted_title.
  ///
  /// In it, this message translates to:
  /// **'Nuova risposta'**
  String get notif_answerSubmitted_title;

  /// No description provided for @notif_answerSubmitted_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha risposto alla domanda'**
  String notif_answerSubmitted_body(String partnerName);

  /// No description provided for @notif_answerReminder_title.
  ///
  /// In it, this message translates to:
  /// **'Promemoria risposta'**
  String get notif_answerReminder_title;

  /// No description provided for @notif_answerReminder_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} sta aspettando la tua risposta'**
  String notif_answerReminder_body(String partnerName);

  /// No description provided for @notif_newQuestion_title.
  ///
  /// In it, this message translates to:
  /// **'Nuova domanda di coppia'**
  String get notif_newQuestion_title;

  /// No description provided for @notif_newQuestion_body.
  ///
  /// In it, this message translates to:
  /// **'È disponibile una nuova domanda.'**
  String get notif_newQuestion_body;

  /// No description provided for @notif_driveItemAdded_title.
  ///
  /// In it, this message translates to:
  /// **'Nuovo ricordo aggiunto'**
  String get notif_driveItemAdded_title;

  /// No description provided for @notif_driveItemAdded_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha aggiunto un ricordo'**
  String notif_driveItemAdded_body(String partnerName);

  /// No description provided for @notif_reactionAdded_title.
  ///
  /// In it, this message translates to:
  /// **'Nuova reazione a un ricordo'**
  String get notif_reactionAdded_title;

  /// No description provided for @notif_reactionAdded_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha reagito con {emojiChar}'**
  String notif_reactionAdded_body(String partnerName, String emojiChar);

  /// No description provided for @notif_bucketItemAdded_title.
  ///
  /// In it, this message translates to:
  /// **'Nuovo obiettivo nella lista dei desideri'**
  String get notif_bucketItemAdded_title;

  /// No description provided for @notif_bucketItemAdded_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha aggiunto un obiettivo'**
  String notif_bucketItemAdded_body(String partnerName);

  /// No description provided for @notif_cancellationRequested_title.
  ///
  /// In it, this message translates to:
  /// **'Richiesta di interruzione'**
  String get notif_cancellationRequested_title;

  /// No description provided for @notif_cancellationRequested_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha chiesto di interrompere la partnership'**
  String notif_cancellationRequested_body(String partnerName);

  /// No description provided for @notif_cancellationDeclined_title.
  ///
  /// In it, this message translates to:
  /// **'Richiesta di interruzione rifiutata'**
  String get notif_cancellationDeclined_title;

  /// No description provided for @notif_cancellationDeclined_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha rifiutato la richiesta di interruzione'**
  String notif_cancellationDeclined_body(String partnerName);

  /// No description provided for @notif_cancellationAccepted_title.
  ///
  /// In it, this message translates to:
  /// **'Partnership interrotta'**
  String get notif_cancellationAccepted_title;

  /// No description provided for @notif_cancellationAccepted_body.
  ///
  /// In it, this message translates to:
  /// **'{partnerName} ha accettato la richiesta di interruzione'**
  String notif_cancellationAccepted_body(String partnerName);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'it'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'it':
      return AppLocalizationsIt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
