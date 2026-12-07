import 'package:shared_preferences/shared_preferences.dart';

/// Small typed wrapper around [SharedPreferences] for user settings.
class UserPreferences {
  UserPreferences(this._prefs);

  final SharedPreferences _prefs;

  static const _favoritesKey = 'favorites';
  static const _lastChannelKey = 'last_channel';
  static const _languageKey = 'language';

  /// Favorite channel ids, in the order they were added.
  List<String> get favorites => _prefs.getStringList(_favoritesKey) ?? const [];
  Future<void> setFavorites(List<String> ids) =>
      _prefs.setStringList(_favoritesKey, ids);

  String? get lastChannelId => _prefs.getString(_lastChannelKey);
  Future<void> setLastChannelId(String id) =>
      _prefs.setString(_lastChannelKey, id);

  /// `he`, `en`, or null (= Hebrew default).
  String? get language => _prefs.getString(_languageKey);
  Future<void> setLanguage(String code) => _prefs.setString(_languageKey, code);
}
