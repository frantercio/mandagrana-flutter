import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_models.dart';

class NotificationService {
  static const String _settingsKey = 'mandagrana.v1.notificationSettings';
  static const String _historyKey = 'mandagrana.v1.notifications';
  static const String _channelId = 'mandagrana_money';
  static const String _channelName = 'Pagamentos e Avisos';

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static int _seq = DateTime.now().millisecondsSinceEpoch % 1000000;

  static Future<void> init() async {
    if (_initialized) return;
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidInit);
    await _plugin.initialize(settings: settings);

    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: 'Avisos automáticos quando cair dinheiro, depósito ou recado',
        importance: Importance.high,
      ),
    );
    _initialized = true;
  }

  static Future<bool> requestPermission() async {
    await init();
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) return false;
    final granted = await androidPlugin.requestNotificationsPermission();
    return granted == true;
  }

  static Future<bool> isPermissionGranted() async {
    await init();
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) return false;
    final enabled = await androidPlugin.areNotificationsEnabled();
    return enabled == true;
  }

  static Future<NotificationSettings> getSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_settingsKey);
    if (raw == null) return const NotificationSettings();
    try {
      return NotificationSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const NotificationSettings();
    }
  }

  static Future<void> saveSettings(NotificationSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  static Future<List<AppNotificationItem>> getHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_historyKey);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => AppNotificationItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _saveHistory(List<AppNotificationItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = items.take(60).map((e) => e.toJson()).toList();
    await prefs.setString(_historyKey, jsonEncode(trimmed));
  }

  static Future<List<AppNotificationItem>> markAllRead() async {
    final next = (await getHistory()).map((e) => e.copyWith(read: true)).toList();
    await _saveHistory(next);
    return next;
  }

  static Future<List<AppNotificationItem>> clearHistory() async {
    await _saveHistory(const []);
    return const [];
  }

  static Future<List<AppNotificationItem>> dispatchAutoNotification({
    String? id,
    required String kind,
    required String title,
    required String body,
    String? privateBody,
  }) async {
    await init();
    final settings = await getSettings();
    final item = AppNotificationItem(
      id: id ?? 'notif-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}',
      kind: kind,
      title: title,
      body: body,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      read: false,
    );

    final prev = await getHistory();
    final next = prev.any((x) => x.id == item.id)
        ? prev
        : [item, ...prev].take(60).toList();
    await _saveHistory(next);

    if (!settings.enabled) return next;
    if ((kind == 'money' || kind == 'deposit') && !settings.notifyMoney) return next;
    if (kind == 'chat' && !settings.notifyChat) return next;

    final osBody =
        (!settings.showAmountInAlert && privateBody != null) ? privateBody : body;

    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {
      // ignore haptic failure
    }

    try {
      _seq = (_seq + 1) % 2000000000;
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription:
              'Avisos automáticos quando cair dinheiro, depósito ou recado',
          importance: Importance.high,
          priority: Priority.high,
        ),
      );
      await _plugin.show(
        id: _seq,
        title: title,
        body: osBody,
        notificationDetails: details,
      );
    } catch (_) {
      // ignore notification plugin errors when permission denied
    }

    return next;
  }
}
