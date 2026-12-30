import 'package:justus/all_imports.dart';

/// Marks a pending locale refresh when the app language changes, without
/// issuing any network call. [GameState] consumes the flag on the next init.
class GameLocaleRefresh {
  GameLocaleRefresh(this._languageProvider)
      : _handledLanguageCode = _languageProvider?.locale.languageCode {
    _languageProvider?.addListener(_onLanguageChanged);
  }

  final LanguageProvider? _languageProvider;
  String? _handledLanguageCode;
  bool _pending = false;

  bool consumePending() {
    final pending = _pending;
    _pending = false;
    return pending;
  }

  void resetPending() => _pending = false;

  void _onLanguageChanged() {
    final code = _languageProvider?.locale.languageCode;
    if (code == null || code == _handledLanguageCode) return;
    _handledLanguageCode = code;
    _pending = true;
  }

  void dispose() {
    _languageProvider?.removeListener(_onLanguageChanged);
  }
}
