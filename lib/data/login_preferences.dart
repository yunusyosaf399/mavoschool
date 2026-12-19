import 'package:shared_preferences/shared_preferences.dart';

/// Store the user's persistence choice and optional email, never passwords
/// or authentication tokens. Firebase remains responsible for its own session.
class LoginPreferences {
  LoginPreferences(this._prefs);
  final SharedPreferences _prefs;
  static const _rememberKey='school.login.remember';
  static const _emailKey='school.login.email';
  static Future<LoginPreferences> load()async=>LoginPreferences(await SharedPreferences.getInstance());
  // Preserve the established Firebase behavior for existing installations.
  bool get remember=>_prefs.getBool(_rememberKey)??true;
  String get email=>remember?(_prefs.getString(_emailKey)??''):'';
  Future<void> setChoice(bool remember)async{
    if(!await _prefs.setBool(_rememberKey,remember))throw StateError('Unable to save login preference.');
    if(!remember)await _prefs.remove(_emailKey);
  }
  Future<void> saveEmail(String email)async{
    if(remember)await _prefs.setString(_emailKey,email.trim());
  }
}
