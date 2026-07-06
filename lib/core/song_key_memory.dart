import 'package:shared_preferences/shared_preferences.dart';

class SongKeyMemory {
  static const String _prefix = 'songTransposeKey.';

  Future<String?> loadKey(String songUid) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('$_prefix$songUid');
  }

  Future<void> saveKey({
    required String songUid,
    required String key,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefix$songUid', key);
  }

  Future<void> clearKey(String songUid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$songUid');
  }
}
