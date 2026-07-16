import 'package:shared_preferences/shared_preferences.dart';

class GroupPrefs {
  static const _key = 'group_chat_ids';

  static Future<Set<String>> getGroupIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? []).toSet();
  }

  static Future<void> markAsGroup(String chatId) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = (prefs.getStringList(_key) ?? []).toSet()..add(chatId);
    await prefs.setStringList(_key, ids.toList());
  }
}
