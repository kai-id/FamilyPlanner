import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const String supabaseUrl = 'https://eaqkxdkssjutwdjijget.supabase.co';
const String supabasePublishableKey = 'sb_publishable_182FlPjBMpBtaQpb5T5rYA_jJKsqZd7';

String? startupError;

// ==================== SECURE STORAGE (ANDROID KEYSTORE) ====================
class SecureVault {
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  static Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('sec_fb_$key');
    }
  }

  static Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('sec_fb_$key', value);
    }
  }

  static Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('sec_fb_$key');
  }
}

// ==================== ZERO-KNOWLEDGE ENDE-ZU-ENDE-VERSCHLÜSSELUNG (AES-256-GCM) ====================
class FamilyCrypto {
  static const String _prefix = 'enc:v1:';
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static SecretKey? _cachedKey;
  static String? _cachedFingerprint;

  static Future<SecretKey> _getKey(String familieCode, String? pin) async {
    final cleanCode = familieCode.trim().toUpperCase();
    final cleanPin = (pin ?? '').trim();
    final fp = '$cleanCode::$cleanPin';
    if (_cachedKey != null && _cachedFingerprint == fp) {
      return _cachedKey!;
    }
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 60000,
      bits: 256,
    );
    final salt = utf8.encode('family_planner_e2ee_salt_v1_$cleanCode');
    final secret = utf8.encode('$cleanCode:$cleanPin');
    final derived = await pbkdf2.deriveKey(
      secretKey: SecretKey(secret),
      nonce: salt,
    );
    _cachedKey = derived;
    _cachedFingerprint = fp;
    return derived;
  }

  static void clearCache() {
    _cachedKey = null;
    _cachedFingerprint = null;
  }

  static Future<String> encryptText(String plain, String familieCode, String? pin) async {
    if (plain.isEmpty || plain.startsWith(_prefix)) return plain;
    try {
      final key = await _getKey(familieCode, pin);
      final nonce = _aesGcm.newNonce();
      final box = await _aesGcm.encrypt(
        utf8.encode(plain),
        secretKey: key,
        nonce: nonce,
      );
      final combined = Uint8List(nonce.length + box.cipherText.length + box.mac.bytes.length);
      combined.setAll(0, nonce);
      combined.setAll(nonce.length, box.cipherText);
      combined.setAll(nonce.length + box.cipherText.length, box.mac.bytes);
      return '$_prefix${base64Encode(combined)}';
    } catch (_) {
      return plain;
    }
  }

  static Future<String> decryptText(String cipher, String familieCode, String? pin) async {
    if (!cipher.startsWith(_prefix)) return cipher;
    try {
      final raw = base64Decode(cipher.substring(_prefix.length));
      if (raw.length < 28) return cipher;
      final nonce = raw.sublist(0, 12);
      final macBytes = raw.sublist(raw.length - 16);
      final cipherBytes = raw.sublist(12, raw.length - 16);
      final key = await _getKey(familieCode, pin);
      final box = SecretBox(cipherBytes, nonce: nonce, mac: Mac(macBytes));
      final clearBytes = await _aesGcm.decrypt(box, secretKey: key);
      return utf8.decode(clearBytes);
    } catch (_) {
      return '🔒 [Verschlüsselter Eintrag]';
    }
  }
}

// ==================== SUPABASE ANONYMOUS AUTH HELFER ====================
class SupabaseAuthGate {
  static Future<void> ensureSignedIn() async {
    final client = Supabase.instance.client;
    if (client.auth.currentSession == null) {
      await client.auth.signInAnonymously();
    }
  }
}

// ==================== SPRACH-HELFER (DE / EN) ====================
class AppStrings {
  final bool isEn;
  const AppStrings(this.isEn);

  String t(String de, String en) => isEn ? en : de;

  List<String> get monate => isEn
      ? const [
          'January', 'February', 'March', 'April', 'May', 'June',
          'July', 'August', 'September', 'October', 'November', 'December'
        ]
      : const [
          'Januar', 'Februar', 'März', 'April', 'Mai', 'Juni',
          'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'
        ];

  List<String> get wochentageKurz => isEn
      ? const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
      : const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  List<String> get wochentageLang => isEn
      ? const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday']
      : const ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'];

  String formatDayMonthYear(DateTime d) =>
      isEn ? '${d.month}/${d.day}/${d.year}' : '${d.day}.${d.month}.${d.year}';

  String formatDayMonth(DateTime d) =>
      isEn ? '${d.month}/${d.day}' : '${d.day}.${d.month}.';
}

// ==================== FAMILIENMITGLIEDER, CODE & PIN ====================
class FamilyMember {
  final String name;
  final int colorValue;

  const FamilyMember({required this.name, required this.colorValue});

  Color get color => Color(colorValue);

  Map<String, dynamic> toJson() => {'name': name, 'colorValue': colorValue};

  factory FamilyMember.fromJson(Map<String, dynamic> json) => FamilyMember(
        name: (json['name'] ?? '').toString(),
        colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFFE5A93C,
      );
}

const List<int> familyColorPalette = [
  0xFFE56B55,
  0xFF2E8B57,
  0xFF3B82F6,
  0xFFE5A93C,
  0xFF8B5CF6,
  0xFFEC4899,
  0xFF0D9488,
  0xFFEA580C,
];

class FamilySettingsStore {
  static const _membersKey = 'family_members_v1';
  static const _pinKeyPrefix = 'family_pin_v1_';
  static const _langKey = 'app_language_v1';
  static const _syncGoogleCalKey = 'sync_google_calendar_enabled';
  static const _targetCalendarIdKey = 'target_google_calendar_id';
  static const _targetCalendarNameKey = 'target_google_calendar_name';

  static String generateSecureFamilyCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    String part(int len) => List.generate(len, (_) => chars[rnd.nextInt(chars.length)]).join();
    return 'FAM-${part(4)}-${part(4)}';
  }

  static Future<String> loadLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_langKey) ?? 'de';
  }

  static Future<void> saveLanguage(String lang) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_langKey, lang);
  }

  static Future<({bool exists, bool requiresPin, String? error})> inspectFamilyCode(String rawCode) async {
    final code = rawCode.trim().toUpperCase();
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final res = await Supabase.instance.client.rpc(
        'check_family_status',
        params: {'p_code': code},
      );
      if (res is Map) {
        return (
          exists: res['exists'] == true,
          requiresPin: res['requires_pin'] == true,
          error: null,
        );
      }
    } catch (e) {
      return (exists: false, requiresPin: false, error: e.toString());
    }
    return (exists: false, requiresPin: false, error: null);
  }

  static Future<({bool ok, String? error})> authorizeFamilySession({
    required String familieCode,
    String? pin,
    bool isCreate = false,
  }) async {
    final code = familieCode.trim().toUpperCase();
    final cleanPin = (pin ?? '').trim();
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final res = await Supabase.instance.client.rpc(
        'join_or_create_family',
        params: {
          'p_code': code,
          'p_pin': cleanPin.isEmpty ? null : cleanPin,
          'p_is_create': isCreate,
        },
      );
      if (res is Map) {
        if (res['ok'] == true) {
          return (ok: true, error: null);
        }
        return (ok: false, error: (res['error'] ?? 'unknown_error').toString());
      }
      return (ok: false, error: 'unexpected_response');
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }

  static Future<String?> loadFamilyPin(String familieCode) async {
    final code = familieCode.trim().toUpperCase();
    final securePin = await SecureVault.read('$_pinKeyPrefix$code');
    if (securePin != null && securePin.trim().isNotEmpty) {
      return securePin.trim();
    }
    final prefs = await SharedPreferences.getInstance();
    final legacyPin = prefs.getString('$_pinKeyPrefix$code');
    if (legacyPin != null && legacyPin.trim().isNotEmpty) {
      await SecureVault.write('$_pinKeyPrefix$code', legacyPin.trim());
      await prefs.remove('$_pinKeyPrefix$code');
      return legacyPin.trim();
    }
    return null;
  }

  static Future<void> saveLocalFamilyPin(String familieCode, String? pin) async {
    final code = familieCode.trim().toUpperCase();
    final clean = (pin ?? '').trim();
    FamilyCrypto.clearCache();
    if (clean.isEmpty) {
      await SecureVault.delete('$_pinKeyPrefix$code');
    } else {
      await SecureVault.write('$_pinKeyPrefix$code', clean);
    }
  }

  static Future<List<FamilyMember>> loadMembers({
    required String familieCode,
    required String fallbackCreator,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = '${_membersKey}_$familieCode';
    final pin = await loadFamilyPin(familieCode);

    try {
      await SupabaseAuthGate.ensureSignedIn();
      final row = await Supabase.instance.client
          .from('familien_einstellungen')
          .select('members')
          .eq('familie_code', familieCode)
          .maybeSingle();

      if (row != null && row['members'] is List) {
        final rawList = row['members'] as List<dynamic>;
        final List<FamilyMember> cloudMembers = [];
        for (final e in rawList) {
          final m = FamilyMember.fromJson(Map<String, dynamic>.from(e as Map));
          final decName = await FamilyCrypto.decryptText(m.name, familieCode, pin);
          if (decName.trim().isNotEmpty) {
            cloudMembers.add(FamilyMember(name: decName, colorValue: m.colorValue));
          }
        }
        if (cloudMembers.isNotEmpty) {
          await prefs.setString(cacheKey, jsonEncode(cloudMembers.map((m) => m.toJson()).toList()));
          return cloudMembers;
        }
      }
    } catch (_) {}

    final raw = prefs.getString(cacheKey) ?? prefs.getString(_membersKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final list = decoded
            .map((e) => FamilyMember.fromJson(Map<String, dynamic>.from(e as Map)))
            .where((m) => m.name.trim().isNotEmpty)
            .toList();
        if (list.isNotEmpty) return list;
      } catch (_) {}
    }

    return [
      FamilyMember(name: fallbackCreator, colorValue: familyColorPalette[0]),
    ];
  }

  static Future<String?> saveMembersAndPin({
    required String familieCode,
    required List<FamilyMember> members,
    String? pinCode,
    bool updatePinOnServer = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(members.map((m) => m.toJson()).toList());
    await prefs.setString('${_membersKey}_$familieCode', encoded);
    await prefs.setString(_membersKey, encoded);

    final cleanPin = (pinCode ?? '').trim();
    if (updatePinOnServer) {
      await saveLocalFamilyPin(familieCode, cleanPin);
    }
    final activePin = await loadFamilyPin(familieCode);

    try {
      await SupabaseAuthGate.ensureSignedIn();
      if (updatePinOnServer) {
        await Supabase.instance.client.rpc(
          'update_family_pin',
          params: {
            'p_code': familieCode,
            'p_new_pin': cleanPin.isEmpty ? null : cleanPin,
          },
        );
      }

      final List<Map<String, dynamic>> encryptedMembers = [];
      for (final m in members) {
        final encName = await FamilyCrypto.encryptText(m.name, familieCode, activePin);
        encryptedMembers.add({'name': encName, 'colorValue': m.colorValue});
      }

      await Supabase.instance.client.from('familien_einstellungen').upsert({
        'familie_code': familieCode,
        'members': encryptedMembers,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> deleteAllFamilyCloudData(String familieCode) async {
    final code = familieCode.trim().toUpperCase();
    try {
      await SupabaseAuthGate.ensureSignedIn();
      await Supabase.instance.client.from('familien_termine').delete().eq('familie_code', code);
      await Supabase.instance.client.from('einkaufsliste').delete().eq('familie_code', code);
      await Supabase.instance.client.from('familien_notizen').delete().eq('familie_code', code);
      await Supabase.instance.client.from('familien_putzplan').delete().eq('familie_code', code);
      await Supabase.instance.client.from('familien_einstellungen').delete().eq('familie_code', code);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<bool> loadGoogleCalSync() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_syncGoogleCalKey) ?? false;
  }

  static Future<void> saveGoogleCalSync(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_syncGoogleCalKey, enabled);
  }

  static Future<int?> loadTargetCalendarId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_targetCalendarIdKey);
  }

  static Future<String?> loadTargetCalendarName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_targetCalendarNameKey);
  }

  static Future<void> saveTargetCalendar(int? id, String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(_targetCalendarIdKey);
      await prefs.remove(_targetCalendarNameKey);
    } else {
      await prefs.setInt(_targetCalendarIdKey, id);
      if (name != null) await prefs.setString(_targetCalendarNameKey, name);
    }
  }
}

// ==================== AUFGABEN & ERINNERUNGEN SPEICHER (E2EE + CLOUD + LOKAL) ====================
class FamilyTasksStore {
  static const String taskPrefix = '[TASK] ';
  static String _cacheKey(String familieCode) => 'family_tasks_cache_v2_$familieCode';
  static String _doneKey(String familieCode) => 'family_tasks_done_v2_$familieCode';

  static String buildFallbackKey(Map<String, dynamic> item) {
    final rawId = item['id'];
    if (rawId != null && rawId.toString().isNotEmpty && rawId.toString() != 'null') {
      return rawId.toString();
    }
    return 'fb_${item['datum']}_${item['uhrzeit']}_${item['titel']}';
  }

  static Future<Set<String>> _loadLocalDoneIds(String familieCode) async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_doneKey(familieCode)) ?? []).toSet();
  }

  static Future<void> _setLocalDone(String familieCode, String idKey, bool done) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_doneKey(familieCode)) ?? []).toSet();
    if (done) {
      set.add(idKey);
    } else {
      set.remove(idKey);
    }
    await prefs.setStringList(_doneKey(familieCode), set.toList());
  }

  static Future<List<Map<String, dynamic>>> loadTasks({
    required String familieCode,
    required String startIso,
    required String endIso,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final doneIds = await _loadLocalDoneIds(familieCode);
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    List<Map<String, dynamic>> combined = [];

    try {
      await SupabaseAuthGate.ensureSignedIn();
      final response = await Supabase.instance.client
          .from('familien_termine')
          .select()
          .eq('familie_code', familieCode)
          .gte('datum', startIso)
          .lte('datum', endIso);

      for (final rawRow in (response as List)) {
        final row = Map<String, dynamic>.from(rawRow as Map);
        final decTitel = await FamilyCrypto.decryptText((row['titel'] ?? '').toString(), familieCode, pin);
        if (decTitel.startsWith(taskPrefix)) {
          final decPerson = await FamilyCrypto.decryptText((row['person'] ?? '').toString(), familieCode, pin);
          row['titel'] = decTitel.substring(taskPrefix.length);
          row['person'] = decPerson;
          combined.add(row);
        }
      }
      await prefs.setString(_cacheKey(familieCode), jsonEncode(combined));
    } catch (_) {
      final raw = prefs.getString(_cacheKey(familieCode));
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw) as List<dynamic>;
          combined = decoded
              .map((e) => Map<String, dynamic>.from(e as Map))
              .where((t) {
                final d = (t['datum'] ?? '').toString();
                return d.compareTo(startIso) >= 0 && d.compareTo(endIso) <= 0;
              })
              .toList();
        } catch (_) {}
      }
    }

    for (final item in combined) {
      final key = buildFallbackKey(item);
      if (item['id'] == null || item['id'].toString() == 'null') {
        item['id'] = key;
      }
      if (doneIds.contains(key)) {
        item['erledigt'] = true;
      } else {
        item['erledigt'] = item['erledigt'] == true;
      }
    }
    return combined;
  }

  static Future<dynamic> addTask({
    required String familieCode,
    required String titel,
    required String datumIso,
    required String uhrzeit,
    required String person,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    final encTitel = await FamilyCrypto.encryptText('$taskPrefix$titel', familieCode, pin);
    final encPerson = await FamilyCrypto.encryptText(person, familieCode, pin);

    final cloudPayload = <String, dynamic>{
      'familie_code': familieCode,
      'titel': encTitel,
      'datum': datumIso,
      'uhrzeit': uhrzeit,
      'person': encPerson,
    };

    try {
      await SupabaseAuthGate.ensureSignedIn();
      final inserted = await Supabase.instance.client
          .from('familien_termine')
          .insert(cloudPayload)
          .select()
          .maybeSingle();
      return inserted?['id'] ?? buildFallbackKey(cloudPayload);
    } catch (_) {
      final raw = prefs.getString(_cacheKey(familieCode));
      List<Map<String, dynamic>> list = [];
      if (raw != null && raw.isNotEmpty) {
        try {
          list = (jsonDecode(raw) as List<dynamic>)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        } catch (_) {}
      }
      final localId = 'task_${DateTime.now().millisecondsSinceEpoch}';
      list.add({
        'id': localId,
        'familie_code': familieCode,
        'titel': titel,
        'datum': datumIso,
        'uhrzeit': uhrzeit,
        'person': person,
        'erledigt': false,
      });
      await prefs.setString(_cacheKey(familieCode), jsonEncode(list));
      return localId;
    }
  }

  static Future<void> toggleTask({
    required String familieCode,
    required dynamic id,
    required bool erledigt,
  }) async {
    final idStr = '$id';
    await _setLocalDone(familieCode, idStr, erledigt);
    final prefs = await SharedPreferences.getInstance();

    final raw = prefs.getString(_cacheKey(familieCode));
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = (jsonDecode(raw) as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        for (final item in list) {
          if (buildFallbackKey(item) == idStr || '${item['id']}' == idStr) {
            item['erledigt'] = erledigt;
          }
        }
        await prefs.setString(_cacheKey(familieCode), jsonEncode(list));
      } catch (_) {}
    }
  }

  static Future<void> updateTask({
    required String familieCode,
    required dynamic id,
    required String titel,
    required String datumIso,
    required String uhrzeit,
    required String person,
  }) async {
    final idStr = '$id';
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);

    if (!idStr.startsWith('task_') && !idStr.startsWith('fb_') && id != null) {
      try {
        await SupabaseAuthGate.ensureSignedIn();
        final encTitel = await FamilyCrypto.encryptText('$taskPrefix$titel', familieCode, pin);
        final encPerson = await FamilyCrypto.encryptText(person, familieCode, pin);
        await Supabase.instance.client.from('familien_termine').update({
          'titel': encTitel,
          'datum': datumIso,
          'uhrzeit': uhrzeit,
          'person': encPerson,
        }).eq('id', id);
      } catch (_) {}
    }

    final raw = prefs.getString(_cacheKey(familieCode));
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = (jsonDecode(raw) as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        for (final item in list) {
          if (buildFallbackKey(item) == idStr || '${item['id']}' == idStr) {
            item['titel'] = titel;
            item['datum'] = datumIso;
            item['uhrzeit'] = uhrzeit;
            item['person'] = person;
          }
        }
        await prefs.setString(_cacheKey(familieCode), jsonEncode(list));
      } catch (_) {}
    }
  }

  static Future<void> deleteTask({
    required String familieCode,
    required dynamic id,
  }) async {
    final idStr = '$id';
    final prefs = await SharedPreferences.getInstance();
    await _setLocalDone(familieCode, idStr, false);
    if (!idStr.startsWith('task_') && !idStr.startsWith('fb_') && id != null) {
      try {
        await SupabaseAuthGate.ensureSignedIn();
        await Supabase.instance.client.from('familien_termine').delete().eq('id', id);
      } catch (_) {}
    }
    final raw = prefs.getString(_cacheKey(familieCode));
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = (jsonDecode(raw) as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        list.removeWhere((item) => buildFallbackKey(item) == idStr || '${item['id']}' == idStr);
        await prefs.setString(_cacheKey(familieCode), jsonEncode(list));
      } catch (_) {}
    }
  }
}

// ==================== SYSTEM-KALENDER HELFER ====================
class WritableCalendarInfo {
  final int id;
  final String name;
  final String accountName;
  final String accountType;
  final bool isPrimary;

  const WritableCalendarInfo({
    required this.id,
    required this.name,
    required this.accountName,
    required this.accountType,
    required this.isPrimary,
  });

  String get displayLabel {
    final acc = accountName.isNotEmpty ? ' ($accountName)' : '';
    return '$name$acc';
  }
}

class SystemCalendarHelper {
  static const _channel = MethodChannel('family_planner/native_calendar');
  static const _exportedIdsPref = 'exported_google_event_ids_v1';
  static const _syncTag = '[Familienplaner]';

  static Future<({List<WritableCalendarInfo> calendars, String? error})> fetchWritableCalendars({bool isEn = false}) async {
    try {
      final rawRes = await _channel.invokeMethod('getCalendars', {'lang': isEn ? 'en' : 'de'});
      if (rawRes is Map) {
        if (rawRes['error'] != null) {
          return (calendars: <WritableCalendarInfo>[], error: rawRes['error'].toString());
        }
        final rawList = (rawRes['calendars'] as List<dynamic>?) ?? [];
        final list = rawList.map((e) {
          final m = Map<String, dynamic>.from(e as Map);
          return WritableCalendarInfo(
            id: (m['id'] as num?)?.toInt() ?? -1,
            name: (m['name'] ?? (isEn ? 'Calendar' : 'Kalender')).toString(),
            accountName: (m['accountName'] ?? '').toString(),
            accountType: (m['accountType'] ?? '').toString(),
            isPrimary: m['isPrimary'] == true,
          );
        }).where((c) => c.id > 0).toList();
        return (calendars: list, error: null);
      }
      return (calendars: <WritableCalendarInfo>[], error: isEn ? 'No response from Android calendar' : 'Keine Antwort vom Android-Kalender');
    } catch (e) {
      return (calendars: <WritableCalendarInfo>[], error: e.toString());
    }
  }

  static Future<Set<int>> loadExportedSystemIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_exportedIdsPref) ?? [];
    return list.map((e) => int.tryParse(e)).whereType<int>().toSet();
  }

  static Future<void> _rememberExportedId(int eventId) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_exportedIdsPref) ?? [];
    if (!list.contains('$eventId')) {
      list.add('$eventId');
      await prefs.setStringList(_exportedIdsPref, list);
    }
  }

  static Future<void> _forgetExportedId(int eventId) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_exportedIdsPref) ?? [];
    list.remove('$eventId');
    await prefs.setStringList(_exportedIdsPref, list);
  }

  static Future<String?> exportTerminToGoogleCalendar({
    required dynamic cloudId,
    required String titel,
    required String datumIso,
    required String uhrzeit,
    required String person,
    int? targetCalendarId,
    bool isEn = false,
    bool isTask = false,
  }) async {
    try {
      final parts = datumIso.split('-');
      if (parts.length != 3) return isEn ? 'Invalid date' : 'Ungültiges Datum';
      final y = int.parse(parts[0]);
      final m = int.parse(parts[1]);
      final d = int.parse(parts[2]);

      final lowerTime = uhrzeit.toLowerCase();
      final bool isAllDay = lowerTime.contains('ganztägig') || lowerTime.contains('all day') || !uhrzeit.contains(':');
      int beginMillis;
      int endMillis;

      if (isAllDay) {
        final utcStart = DateTime.utc(y, m, d, 0, 0);
        beginMillis = utcStart.millisecondsSinceEpoch;
        endMillis = utcStart.add(const Duration(days: 1)).millisecondsSinceEpoch;
      } else {
        final tParts = uhrzeit.split(':');
        final hh = int.tryParse(tParts[0]) ?? 12;
        final mm = int.tryParse(tParts[1]) ?? 0;
        final localStart = DateTime(y, m, d, hh, mm);
        beginMillis = localStart.millisecondsSinceEpoch;
        endMillis = localStart.add(Duration(minutes: isTask ? 30 : 60)).millisecondsSinceEpoch;
      }

      final prefix = isTask ? (isEn ? 'Reminder: ' : 'Erinnerung: ') : '';
      final Map<String, dynamic> args = {
        'title': '$prefix$titel ($person)',
        'description': isEn
            ? '$_syncTag Shared family ${isTask ? 'reminder' : 'event'} for $person'
            : '$_syncTag Geteilte Familien-${isTask ? 'Erinnerung' : 'Termin'} für $person',
        'beginMillis': beginMillis,
        'endMillis': endMillis,
        'allDay': isAllDay,
        'lang': isEn ? 'en' : 'de',
      };
      if (targetCalendarId != null && targetCalendarId > 0) {
        args['calendarId'] = targetCalendarId;
      }

      final rawRes = await _channel.invokeMethod('insertEvent', args);

      if (rawRes is Map) {
        if (rawRes['error'] != null) {
          return rawRes['error'].toString();
        }
        final eventId = (rawRes['eventId'] as num?)?.toInt();
        if (eventId != null && eventId > 0) {
          await _rememberExportedId(eventId);
          if (cloudId != null) {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt('cloud_to_gcal_$cloudId', eventId);
          }
          return null;
        }
      }
      return isEn
          ? 'Could not save event in Android calendar.'
          : 'Termin konnte nicht im Android-Kalender angelegt werden.';
    } catch (e) {
      return e.toString();
    }
  }

  static Future<void> deleteExportedTermin(dynamic cloudId) async {
    if (cloudId == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final eventId = prefs.getInt('cloud_to_gcal_$cloudId');
      if (eventId != null && eventId > 0) {
        await _channel.invokeMethod('deleteEvent', {'eventId': eventId});
        await _forgetExportedId(eventId);
        await prefs.remove('cloud_to_gcal_$cloudId');
      }
    } catch (_) {}
  }
}

// ==================== LOKALE PUSH-BENACHRICHTIGUNGEN & SYSTEM-WECKER ====================
class ReminderNotificationHelper {
  static const _channel = MethodChannel('family_planner/native_reminders');

  static DateTime? _parseTriggerTime(String datumIso, String uhrzeit, {int offsetMinutes = 0}) {
    final parts = datumIso.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;

    int hh = 8;
    int mm = 0;
    if (uhrzeit.contains(':')) {
      final tParts = uhrzeit.split(':');
      hh = int.tryParse(tParts[0].trim()) ?? 8;
      mm = int.tryParse(tParts[1].trim()) ?? 0;
    }
    return DateTime(y, m, d, hh, mm).subtract(Duration(minutes: offsetMinutes));
  }

  static Future<String?> scheduleReminderNotification({
    required dynamic taskId,
    required String titel,
    required String datumIso,
    required String uhrzeit,
    required String person,
    int offsetMinutes = 0,
    bool isEn = false,
  }) async {
    final triggerTime = _parseTriggerTime(datumIso, uhrzeit, offsetMinutes: offsetMinutes);
    if (triggerTime == null) return isEn ? 'Invalid date/time' : 'Ungültiges Datum/Uhrzeit';
    if (triggerTime.isBefore(DateTime.now())) {
      return null;
    }

    final int notifId = taskId.hashCode.abs() % 2147483000;
    try {
      final res = await _channel.invokeMethod('scheduleNotification', {
        'id': notifId,
        'title': isEn ? 'Reminder ($person)' : 'Erinnerung ($person)',
        'body': '$titel • $uhrzeit',
        'triggerMillis': triggerTime.millisecondsSinceEpoch,
        'lang': isEn ? 'en' : 'de',
      });
      if (res is Map && res['error'] != null) {
        return res['error'].toString();
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<void> cancelReminderNotification(dynamic taskId) async {
    if (taskId == null) return;
    final int notifId = taskId.hashCode.abs() % 2147483000;
    try {
      await _channel.invokeMethod('cancelNotification', {'id': notifId});
    } catch (_) {}
  }

  static Future<String?> setSystemAlarm({
    required String titel,
    required String datumIso,
    required String uhrzeit,
    required String person,
    bool isEn = false,
  }) async {
    int hh = 8;
    int mm = 0;
    if (uhrzeit.contains(':')) {
      final tParts = uhrzeit.split(':');
      hh = int.tryParse(tParts[0].trim()) ?? 8;
      mm = int.tryParse(tParts[1].trim()) ?? 0;
    }

    int? weekday;
    final parts = datumIso.split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) {
        final targetDate = DateTime(y, m, d);
        final today = DateTime.now();
        final todayOnly = DateTime(today.year, today.month, today.day);
        if (targetDate.isAfter(todayOnly)) {
          weekday = targetDate.weekday;
        }
      }
    }

    try {
      final res = await _channel.invokeMethod('setSystemAlarm', {
        'hour': hh,
        'minute': mm,
        'message': '$titel ($person)',
        'weekday': weekday,
        'lang': isEn ? 'en' : 'de',
      });
      if (res is Map && res['error'] != null) {
        return res['error'].toString();
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(
      url: supabaseUrl.trim(),
      anonKey: supabasePublishableKey.trim(),
    );
    await SupabaseAuthGate.ensureSignedIn();
  } catch (e) {
    startupError = e.toString();
  }
  runApp(const FamilienApp());
}

class FamilienApp extends StatelessWidget {
  const FamilienApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Family Planner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF6F4EE),
        fontFamily: 'sans-serif',
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFF3D078),
          surface: const Color(0xFFF6F4EE),
        ),
        useMaterial3: true,
      ),
      home: startupError != null
          ? Scaffold(
              body: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Text(
                      'Supabase startup error:\n\n$startupError',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFFE56B55), fontSize: 15),
                    ),
                  ),
                ),
              ),
            )
          : const AppStartGate(),
    );
  }
}

class AppStartGate extends StatefulWidget {
  const AppStartGate({super.key});

  @override
  State<AppStartGate> createState() => _AppStartGateState();
}

class _AppStartGateState extends State<AppStartGate> {
  String? _familieCode;
  String? _meinName;
  String _lang = 'de';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = await FamilySettingsStore.loadLanguage();
    final savedCode = prefs.getString('familie_code');
    final savedName = prefs.getString('mein_name');

    if (savedCode != null && savedCode.isNotEmpty && savedName != null && savedName.isNotEmpty) {
      final savedPin = await FamilySettingsStore.loadFamilyPin(savedCode);
      final authRes = await FamilySettingsStore.authorizeFamilySession(
        familieCode: savedCode,
        pin: savedPin,
        isCreate: false,
      );
      if (!authRes.ok && authRes.error == 'invalid_pin') {
        await prefs.remove('familie_code');
        await prefs.remove('mein_name');
        if (mounted) {
          setState(() {
            _familieCode = null;
            _meinName = null;
            _lang = savedLang;
            _loading = false;
          });
        }
        return;
      }
    }

    if (mounted) {
      setState(() {
        _familieCode = savedCode;
        _meinName = savedName;
        _lang = savedLang;
        _loading = false;
      });
    }
  }

  Future<void> _changeLang(String newLang) async {
    await FamilySettingsStore.saveLanguage(newLang);
    if (mounted) {
      setState(() => _lang = newLang);
    }
  }

  Future<void> _savePrefs(String code, String name, {String? newPin}) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanCode = code.trim().toUpperCase();
    final cleanName = name.trim();
    final cleanPin = (newPin ?? '').trim();

    if (cleanPin.isNotEmpty) {
      await FamilySettingsStore.saveLocalFamilyPin(cleanCode, cleanPin);
    }

    await prefs.setString('familie_code', cleanCode);
    await prefs.setString('mein_name', cleanName);

    final existingMembers = await FamilySettingsStore.loadMembers(
      familieCode: cleanCode,
      fallbackCreator: cleanName,
    );

    if (!existingMembers.any((m) => m.name.toLowerCase() == cleanName.toLowerCase())) {
      final colorIdx = existingMembers.length % familyColorPalette.length;
      existingMembers.add(FamilyMember(name: cleanName, colorValue: familyColorPalette[colorIdx]));
    }
    await FamilySettingsStore.saveMembersAndPin(
      familieCode: cleanCode,
      members: existingMembers,
      updatePinOnServer: false,
    );

    setState(() {
      _familieCode = cleanCode;
      _meinName = cleanName;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: Color(0xFFE56B55))));
    }
    if (_familieCode == null || _familieCode!.isEmpty || _meinName == null || _meinName!.isEmpty) {
      return SetupScreen(
        lang: _lang,
        onLanguageChanged: _changeLang,
        onComplete: _savePrefs,
      );
    }
    return MainNavigation(
      familieCode: _familieCode!,
      meinName: _meinName!,
      lang: _lang,
      onLanguageChanged: _changeLang,
      onReset: () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('familie_code');
        await prefs.remove('mein_name');
        FamilyCrypto.clearCache();
        setState(() {
          _familieCode = null;
          _meinName = null;
        });
      },
    );
  }
}

// ==================== SETUP SCREEN MIT SERVERSEITIGEM PIN-SCHUTZ & SPRACHWAHL ====================
class SetupScreen extends StatefulWidget {
  final String lang;
  final ValueChanged<String> onLanguageChanged;
  final Future<void> Function(String code, String name, {String? newPin}) onComplete;

  const SetupScreen({
    super.key,
    required this.lang,
    required this.onLanguageChanged,
    required this.onComplete,
  });

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _codeController = TextEditingController();
  final _nameController = TextEditingController();
  final _pinController = TextEditingController();
  bool _isCreateNewMode = false;
  bool _isChecking = false;

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  void _switchMode(bool createNew) {
    setState(() {
      _isCreateNewMode = createNew;
      _pinController.clear();
      if (createNew) {
        _codeController.text = FamilySettingsStore.generateSecureFamilyCode();
      } else {
        _codeController.clear();
      }
    });
  }

  Future<void> _submit() async {
    final s = AppStrings(widget.lang == 'en');
    final name = _nameController.text.trim();
    final code = _codeController.text.trim().toUpperCase();
    String pin = _pinController.text.trim();

    if (name.isEmpty || code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFE56B55),
          content: Text(s.t('Bitte gib deinen Namen und einen Familien-Code ein.', 'Please enter your name and a family code.')),
        ),
      );
      return;
    }

    setState(() => _isChecking = true);
    final info = await FamilySettingsStore.inspectFamilyCode(code);
    if (!mounted) return;

    if (info.error != null) {
      setState(() => _isChecking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFE56B55),
          content: Text('${s.t('Verbindungsfehler', 'Connection error')}: ${info.error}'),
        ),
      );
      return;
    }

    if (_isCreateNewMode) {
      if (info.exists) {
        setState(() => _isChecking = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFE56B55),
            content: Text(s.t(
              'Dieser Code ist bereits vergeben. Es wurde ein neuer Code erzeugt.',
              'This code is already in use. A new code has been generated.',
            )),
          ),
        );
        setState(() => _codeController.text = FamilySettingsStore.generateSecureFamilyCode());
        return;
      }

      final createRes = await FamilySettingsStore.authorizeFamilySession(
        familieCode: code,
        pin: pin.isEmpty ? null : pin,
        isCreate: true,
      );
      setState(() => _isChecking = false);
      if (!mounted) return;

      if (!createRes.ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFE56B55),
            content: Text('${s.t('Fehler beim Erstellen', 'Error creating family')}: ${createRes.error}'),
          ),
        );
        return;
      }
      await widget.onComplete(code, name, newPin: pin.isEmpty ? null : pin);
      return;
    }

    if (!info.exists) {
      setState(() => _isChecking = false);
      final confirmCreate = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFFF6F4EE),
          title: Text(s.t('Code noch nicht vorhanden', 'Code not found yet')),
          content: Text(s.t(
            'Der Code „$code“ existiert noch nicht. Möchtest du damit eine neue Familie starten?',
            'The code "$code" does not exist yet. Do you want to create a new family with it?',
          )),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('Abbrechen', 'Cancel')),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('Neu erstellen', 'Create new'), style: const TextStyle(color: Colors.black87)),
            ),
          ],
        ),
      );
      if (confirmCreate == true) {
        setState(() => _isChecking = true);
        final createRes = await FamilySettingsStore.authorizeFamilySession(
          familieCode: code,
          pin: pin.isEmpty ? null : pin,
          isCreate: true,
        );
        setState(() => _isChecking = false);
        if (createRes.ok) {
          await widget.onComplete(code, name, newPin: pin.isEmpty ? null : pin);
        }
      }
      return;
    }

    if (info.requiresPin && pin.isEmpty) {
      setState(() => _isChecking = false);
      final enteredPin = await _askForPinDialog(s, code);
      if (enteredPin == null || enteredPin.isEmpty) return;
      pin = enteredPin;
      setState(() => _isChecking = true);
    }

    final joinRes = await FamilySettingsStore.authorizeFamilySession(
      familieCode: code,
      pin: pin.isEmpty ? null : pin,
      isCreate: false,
    );
    setState(() => _isChecking = false);
    if (!mounted) return;

    if (!joinRes.ok) {
      final isWrongPin = joinRes.error == 'invalid_pin';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFE56B55),
          content: Text(
            isWrongPin
                ? s.t('Falsche Familien-PIN. Beitritt abgelehnt.', 'Wrong family PIN. Access denied.')
                : '${s.t('Beitritt fehlgeschlagen', 'Join failed')}: ${joinRes.error}',
          ),
        ),
      );
      return;
    }

    await widget.onComplete(code, name, newPin: pin.isEmpty ? null : pin);
  }

  Future<String?> _askForPinDialog(AppStrings s, String code) async {
    final dialogPinCtrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF6F4EE),
        title: Text(s.t('Familien-PIN erforderlich', 'Family PIN required')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.t(
              'Die Familie „$code“ ist mit einer PIN geschützt:',
              'The family "$code" is protected by a PIN:',
            )),
            const SizedBox(height: 12),
            TextField(
              controller: dialogPinCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              obscureText: true,
              decoration: InputDecoration(
                labelText: s.t('PIN eingeben', 'Enter PIN'),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.t('Abbrechen', 'Cancel'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
            onPressed: () => Navigator.pop(ctx, dialogPinCtrl.text.trim()),
            child: Text(s.t('Bestätigen', 'Confirm'), style: const TextStyle(color: Colors.black87)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEn = widget.lang == 'en';
    final s = AppStrings(isEn);

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEBE8DF),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _langChip('DE', !isEn, () => widget.onLanguageChanged('de')),
                        _langChip('EN', isEn, () => widget.onLanguageChanged('en')),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                s.t('Willkommen.', 'Welcome.'),
                style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Color(0xFF1E222B)),
              ),
              const SizedBox(height: 8),
              Text(
                s.t(
                  'Verbinde dich mit einem bestehenden Familien-Code oder erstelle eine neue, Ende-zu-Ende-verschlüsselte Familie.',
                  'Join an existing family code or create a new end-to-end encrypted family.',
                ),
                style: const TextStyle(color: Colors.black54, fontSize: 14),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(16)),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _switchMode(false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: !_isCreateNewMode ? const Color(0xFFF3D078) : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            s.t('Code eingeben', 'Join with code'),
                            style: TextStyle(fontWeight: !_isCreateNewMode ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _switchMode(true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: _isCreateNewMode ? const Color(0xFFF3D078) : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            s.t('Neue Familie', 'New family'),
                            style: TextStyle(fontWeight: _isCreateNewMode ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: s.t('Dein Name (z. B. Kai oder Mama)', 'Your name (e.g. Alex or Mom)'),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _codeController,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: s.t('Familien-Code (z. B. FAM-8K4P-92TX)', 'Family code (e.g. FAM-8K4P-92TX)'),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  suffixIcon: _isCreateNewMode
                      ? IconButton(
                          tooltip: s.t('Code kopieren', 'Copy code'),
                          icon: const Icon(Icons.copy_rounded, size: 20),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: _codeController.text.trim()));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: const Color(0xFF1E222B),
                                content: Text(s.t('Familien-Code kopiert!', 'Family code copied!')),
                              ),
                            );
                          },
                        )
                      : null,
                ),
              ),
              if (_isCreateNewMode) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      backgroundColor: const Color(0xFFEBE8DF),
                      foregroundColor: const Color(0xFF1E222B),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.casino_outlined, size: 18, color: Color(0xFFE56B55)),
                    label: Text(
                      s.t('Neuen Code generieren', 'Generate new code'),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _codeController.text = FamilySettingsStore.generateSecureFamilyCode();
                      });
                    },
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _pinController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                obscureText: true,
                decoration: InputDecoration(
                  counterText: '',
                  labelText: _isCreateNewMode
                      ? s.t('Empfohlen: 4-stellige Beitritts- & E2EE-PIN', 'Recommended: 4-digit join & E2EE PIN')
                      : s.t('Familien-PIN (falls geschützt)', 'Family PIN (if protected)'),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF3D078),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _isChecking ? null : _submit,
                  child: _isChecking
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.black87))
                      : Text(
                          _isCreateNewMode
                              ? s.t('Neue Familie starten', 'Create & Start')
                              : s.t('Starten & Verbinden', 'Connect & Start'),
                          style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _langChip(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFF3D078) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.bold : FontWeight.w500)),
      ),
    );
  }
}

// ==================== KI- & OFFLINE-PARSER FÜR SPRACHEINGABE (DE + EN) ====================
class VoiceCommandParser {
  static String ensureWordSpacing(String input) {
    var text = input.trim();
    if (text.isEmpty) return text;

    text = text.replaceAllMapped(
      RegExp(r'([a-zäöüß])([A-ZÄÖÜ])'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );

    text = text.replaceAllMapped(
      RegExp(r'([a-zäöüß]{3,})(bei|mit|zum|zur|ins|ans|im|am|vom|für|und|oder)(?=[A-ZÄÖÜ\s]|$)'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );

    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String normalizeFamilyNamesInText(String input, List<FamilyMember> members) {
    if (members.isEmpty) return input;
    final words = input.split(RegExp(r'(\s+|(?=[,.!?])|(?<=[,.!?]))'));
    final buffer = StringBuffer();

    for (final token in words) {
      final clean = token.replaceAll(RegExp(r'[^a-zA-ZäöüÄÖÜß]'), '');
      if (clean.length < 3) {
        buffer.write(token);
        continue;
      }

      String? bestName;
      int bestDist = 99;
      final cleanLower = clean.toLowerCase();

      for (final m in members) {
        final target = m.name.trim();
        if (target.isEmpty) continue;
        final targetLower = target.toLowerCase();

        if (cleanLower == targetLower) {
          bestName = target;
          bestDist = 0;
          break;
        }

        if (cleanLower[0] == targetLower[0] && (cleanLower.length - targetLower.length).abs() <= 2) {
          final dist = _levenshtein(cleanLower, targetLower);
          final maxAllowed = targetLower.length <= 5 ? 2 : 3;
          if (dist <= maxAllowed && dist < bestDist) {
            bestDist = dist;
            bestName = target;
          }
        }
      }

      if (bestName != null && bestDist > 0) {
        buffer.write(token.replaceFirst(clean, bestName));
      } else {
        buffer.write(token);
      }
    }
    return buffer.toString();
  }

  static int _levenshtein(String a, String b) {
    final dp = List.generate(a.length + 1, (_) => List<int>.filled(b.length + 1, 0));
    for (int i = 0; i <= a.length; i++) dp[i][0] = i;
    for (int j = 0; j <= b.length; j++) dp[0][j] = j;
    for (int i = 1; i <= a.length; i++) {
      for (int j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        dp[i][j] = min(min(dp[i - 1][j] + 1, dp[i][j - 1] + 1), dp[i - 1][j - 1] + cost);
      }
    }
    return dp[a.length][b.length];
  }

  static String detectPersonFromText(String text, List<FamilyMember> members, String defaultPerson) {
    final lower = text.toLowerCase();
    for (final m in members) {
      if (RegExp('\\b${RegExp.escape(m.name.toLowerCase())}\\b').hasMatch(lower)) {
        return m.name;
      }
    }
    return defaultPerson;
  }

  static Future<Map<String, dynamic>?> parseWithGemini({
    required String rawText,
    required String apiKey,
    required int activeTabIndex,
    required List<FamilyMember> familyMembers,
    required String defaultPerson,
    required List<Map<String, dynamic>> existingNotes,
    required List<Map<String, dynamic>> existingEvents,
    required bool isEn,
  }) async {
    final now = DateTime.now();
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final todayStr =
        '${weekdays[now.weekday - 1]}, ${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final tabHint = activeTabIndex == 0 ? 'Calendar' : (activeTabIndex == 1 ? 'Shopping' : 'Notes');
    final memberNames = familyMembers.map((m) => m.name).join(', ');
    final allDayStr = isEn ? 'All day' : 'Ganztägig';

    final existingNotesSummary = existingNotes.isEmpty
        ? '[]'
        : jsonEncode(existingNotes.map((n) {
            final rawInhalt = (n['inhalt'] ?? '').toString();
            final isList = rawInhalt.startsWith('[LIST]');
            final preview = isList
                ? rawInhalt.replaceFirst('[LIST]', '').split('\n').take(4).join(', ')
                : rawInhalt.split('\n').take(2).join(' ');
            return {
              'id': '${n['id']}',
              'titel': (n['titel'] ?? '').toString(),
              'typ': isList ? 'liste' : 'freitext',
              'vorschau': preview.length > 90 ? '${preview.substring(0, 90)}...' : preview,
            };
          }).toList());

    final existingEventsSummary = existingEvents.isEmpty
        ? '[]'
        : jsonEncode(existingEvents.map((e) => {
              'id': '${e['id']}',
              'titel': (e['titel'] ?? '').toString(),
              'datum': (e['datum'] ?? '').toString(),
              'uhrzeit': (e['uhrzeit'] ?? '').toString(),
              'person': (e['person'] ?? '').toString(),
            }).toList());

    final prompt = '''
You are a smart, careful family assistant. Think step-by-step before producing the structured JSON so dates, times, names, shopping quantities, and existing notes are matched accurately.

Context:
- Today: $todayStr
- Active Tab: $tabHint
- Speaker: $defaultPerson
- App Language: ${isEn ? 'English' : 'German'}
- Family members: [$memberNames]
- Existing family events: $existingEventsSummary
- Existing family notes: $existingNotesSummary

Speech transcript: "$rawText"

RULES & REASONING STEPS:
1. **Family Name Correction**: Speech-to-text often misspells family names. Always map similar-sounding names to [$memberNames] (fallback: "$defaultPerson").
2. **Calendar Events ("termine") - CRITICAL: Check Existing Events for Updates/Rescheduling First!**:
   - Look at `Existing family events` above ($existingEventsSummary).
   - If the user wants to **change, move, reschedule, or adjust** an existing event:
     - `"action": "update"`
     - `"target_event_id"`: the exact `"id"` from `Existing family events`
     - `"titel"`: keep the existing event's title (with proper spaces) unless renamed
     - `"datum"`: updated YYYY-MM-DD
     - `"uhrzeit"`: updated 24h HH:MM
     - `"person"`: updated family member
   - If the user explicitly asks to **delete or cancel** an existing event:
     - `"action": "delete"`
     - `"target_event_id"`: the exact `"id"` from `Existing family events`
     - `"titel"`, `"datum"`, `"uhrzeit"`, `"person"`: copy from the matched existing event
   - If the user wants to **create a brand-new** appointment:
     - `"action": "create"`
     - `"target_event_id"`: ""
     - Resolve relative dates accurately relative to Today ($todayStr) as YYYY-MM-DD.
     - "uhrzeit": 24h HH:MM or "$allDayStr" if no time is mentioned.
     - "titel": Natural spelling with proper spaces between every word.
3. **Calendar Tasks / Reminders ("aufgaben")**:
   - Personal or family reminders / to-dos tied to a day/time.
4. **Shopping List ("einkauefe")**:
   - Split distinct products into separate array entries!
   - "kategorie": "Supermarkt", "Drogerie", or "Bäcker".
5. **Notes ("notizen")**:
   - If adding to an existing note -> `"action": "append"`, `"target_note_id"`: exact `"id"`.
   - If new note -> `"action": "create"`, `"target_note_id"`: "".
''';

    final endpoints = [
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent',
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-lite-latest:generateContent',
    ];

    final responseSchema = {
      'type': 'OBJECT',
      'properties': {
        'termine': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'action': {
                'type': 'STRING',
                'enum': ['create', 'update', 'delete'],
              },
              'target_event_id': {'type': 'STRING'},
              'titel': {'type': 'STRING'},
              'datum': {'type': 'STRING'},
              'uhrzeit': {'type': 'STRING'},
              'person': {'type': 'STRING'},
            },
            'required': ['action', 'target_event_id', 'titel', 'datum', 'uhrzeit', 'person'],
          },
        },
        'aufgaben': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'titel': {'type': 'STRING'},
              'datum': {'type': 'STRING'},
              'uhrzeit': {'type': 'STRING'},
              'person': {'type': 'STRING'},
            },
            'required': ['titel', 'datum', 'uhrzeit', 'person'],
          },
        },
        'einkauefe': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'name': {'type': 'STRING'},
              'kategorie': {
                'type': 'STRING',
                'enum': ['Supermarkt', 'Drogerie', 'Bäcker'],
              },
            },
            'required': ['name', 'kategorie'],
          },
        },
        'notizen': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'action': {
                'type': 'STRING',
                'enum': ['create', 'append'],
              },
              'target_note_id': {'type': 'STRING'},
              'titel': {'type': 'STRING'},
              'inhalt': {'type': 'STRING'},
              'is_list': {'type': 'BOOLEAN'},
            },
            'required': ['action', 'target_note_id', 'titel', 'inhalt', 'is_list'],
          },
        },
      },
      'required': ['termine', 'aufgaben', 'einkauefe', 'notizen'],
    };

    String lastError = 'Unknown error';
    final cleanKey = apiKey.trim();

    for (final baseUrl in endpoints) {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 8);
      try {
        final uri = Uri.parse('$baseUrl?key=${Uri.encodeComponent(cleanKey)}');
        final req = await client.postUrl(uri);
        req.headers.contentType = ContentType.json;

        final Map<String, dynamic> genConfig = {
          'temperature': 0.1,
          'maxOutputTokens': 1024,
          'responseMimeType': 'application/json',
          'responseSchema': responseSchema,
        };
        if (baseUrl.contains('2.5')) {
          genConfig['thinkingConfig'] = {'thinkingBudget': 1024};
        }

        req.write(jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': genConfig,
        }));

        final res = await req.close().timeout(const Duration(seconds: 15));
        final body = await res.transform(utf8.decoder).join();

        if (res.statusCode == 404) {
          lastError = 'HTTP 404 (Model not found)';
          continue;
        }

        if (res.statusCode != 200) {
          String apiMsg = 'HTTP ${res.statusCode}';
          try {
            final errJson = jsonDecode(body);
            final msg = errJson['error']?['message']?.toString();
            if (msg != null && msg.isNotEmpty) {
              apiMsg = 'HTTP ${res.statusCode}: $msg';
            }
          } catch (_) {}
          return {'error': apiMsg};
        }

        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final candidates = decoded['candidates'] as List<dynamic>?;
        if (candidates == null || candidates.isEmpty) {
          return {'error': 'Empty response from Gemini'};
        }

        final content = candidates[0]['content'] as Map<String, dynamic>?;
        final parts = content?['parts'] as List<dynamic>?;
        if (parts == null || parts.isEmpty) {
          return {'error': 'Empty parts from Gemini'};
        }

        String jsonText = '';
        for (final p in parts) {
          final pMap = p as Map<String, dynamic>;
          if (pMap['thought'] == true) continue;
          final t = (pMap['text'] ?? '').toString();
          if (t.trim().isNotEmpty) {
            jsonText = t.trim();
            break;
          }
        }
        if (jsonText.isEmpty) {
          jsonText = (parts.last['text'] ?? '').toString().trim();
        }

        jsonText = jsonText.replaceAll(RegExp(r'^```json\s*|\s*```$'), '').trim();
        final firstBrace = jsonText.indexOf('{');
        final lastBrace = jsonText.lastIndexOf('}');
        if (firstBrace != -1 && lastBrace != -1 && lastBrace > firstBrace) {
          jsonText = jsonText.substring(firstBrace, lastBrace + 1);
        }

        final parsed = jsonDecode(jsonText) as Map<String, dynamic>;
        return parsed;
      } catch (e) {
        lastError = e.toString();
      } finally {
        client.close();
      }
    }

    return {'error': lastError};
  }

  static String detectIntentType(String raw, int activeTabIndex) {
    final lower = raw.toLowerCase();
    if (lower.startsWith('erinnere') ||
        lower.contains('erinnerung') ||
        lower.startsWith('aufgabe') ||
        lower.startsWith('todo') ||
        lower.startsWith('to-do') ||
        lower.startsWith('remind') ||
        lower.contains('reminder') ||
        lower.startsWith('task')) {
      return 'aufgabe';
    }
    if (lower.startsWith('notiz') ||
        lower.contains('notizen') ||
        lower.startsWith('note') ||
        lower.contains('filmidee') ||
        lower.contains('familienfilm') ||
        lower.contains('urlaubsidee') ||
        lower.contains('bastelidee') ||
        lower.startsWith('merk dir') ||
        lower.startsWith('schreib auf')) {
      return 'notiz';
    }
    if (lower.startsWith('termin') ||
        lower.contains('kalender') ||
        lower.startsWith('event') ||
        lower.contains('calendar') ||
        lower.startsWith('appointment')) {
      return 'termin';
    }
    if (lower.startsWith('einkauf') ||
        lower.contains('einkaufsliste') ||
        lower.startsWith('kaufe ') ||
        lower.startsWith('buy ') ||
        lower.contains('shopping')) {
      return 'einkauf';
    }
    final hasTime = RegExp(r'\b\d{1,2}(:\d{2}|\s*(uhr|am|pm))\b').hasMatch(lower);
    final hasDayWord = RegExp(
            r'\b(heute|morgen|übermorgen|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|today|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b')
        .hasMatch(lower);
    if (hasTime || hasDayWord) return 'termin';
    if (activeTabIndex == 2) return 'notiz';
    if (activeTabIndex == 1) return 'einkauf';
    return 'termin';
  }

  static Map<String, String> parseNotiz(String raw, {bool isEn = false}) {
    String cleaned = raw.trim();
    cleaned = cleaned.replaceFirst(
      RegExp(
          r'^(bitte\s+|please\s+)?(neue\s+notiz|notiz|note|merk\s+dir|schreib\s+auf|unter)\s*:?\s*',
          caseSensitive: false),
      '',
    );
    cleaned = cleaned.trim();
    if (cleaned.isEmpty) {
      cleaned = isEn ? 'New note' : 'Neue Notiz';
    }
    final lower = cleaned.toLowerCase();
    String defaultTitle = isEn ? 'Quick Note' : 'Schnellnotiz';
    if (lower.contains('film') || lower.contains('kino') || lower.contains('movie')) {
      defaultTitle = isEn ? 'Family Movies' : 'Familienfilme';
    } else if (lower.contains('urlaub') || lower.contains('reise') || lower.contains('vacation') || lower.contains('trip')) {
      defaultTitle = isEn ? 'Vacation Ideas' : 'Urlaubsideen';
    } else if (lower.contains('bastel') || lower.contains('diy') || lower.contains('craft')) {
      defaultTitle = isEn ? 'Craft Ideas' : 'Bastelideen';
    }
    final cap = cleaned[0].toUpperCase() + cleaned.substring(1);
    return {
      'titel': defaultTitle,
      'inhalt': cap,
    };
  }

  static List<String> parseEinkaufItems(String raw) {
    String cleaned = raw.trim();
    cleaned = cleaned.replaceFirst(
      RegExp(
          r'^(bitte\s+|please\s+)?(wir\s+brauchen\s+(noch|bitte)|ich\s+brauche\s+(noch)?|we\s+need|i\s+need|add|put|schreib|setz|füge|pack|tu)?\s*(auf\s+die\s+einkaufsliste|to\s+(the\s+)?shopping\s+list|einkaufsliste|einkauf|kaufe|buy)?\s*:?\s*',
          caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceAll(
      RegExp(r'\b(vielleicht\s+auch(\s+noch)?|und\s+noch|außerdem(\s+noch)?|bitte|please|also|and\s+also)\b', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceFirst(
        RegExp(r'\s+(auf\s+die\s+einkaufsliste|to\s+(the\s+)?shopping\s+list|hinzufügen|bitte|please)$', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'[.!?]+'), ',');

    final rawParts = cleaned.split(RegExp(r'\s*,\s*|\s+(?:und|sowie|and)\s+', caseSensitive: false));
    final qtyRegex = RegExp(
      r'^(\d+([.,]\d+)?|ein|eine|einen|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|a|an|one|two|three|four|five|six|liter|liters|l|kg|gramm|g|ml|packung|packungen|pack|packs|becher|flasche|flaschen|bottle|bottles|dose|dosen|can|cans|stück|bund|netz|tafel|tafeln|glas|gläser|jar|tüte|tüten|bag|bags)$',
      caseSensitive: false,
    );
    final startsUpperRegex = RegExp(r'^[A-ZÄÖÜ]');

    final List<String> result = [];
    for (final part in rawParts) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;

      if (!trimmed.contains(' ')) {
        result.add(trimmed);
        continue;
      }

      final tokens = trimmed.split(RegExp(r'\s+'));
      final List<String> subItems = [];
      String current = '';

      for (int i = 0; i < tokens.length; i++) {
        final tok = tokens[i];
        if (current.isEmpty) {
          current = tok;
          continue;
        }

        final lastWord = current.split(' ').last;
        final prevWasQty = qtyRegex.hasMatch(lastWord);
        final prevWasAdjective = !startsUpperRegex.hasMatch(lastWord) && !prevWasQty;
        final currIsQty = qtyRegex.hasMatch(tok);

        if ((prevWasQty && !currIsQty) || (prevWasAdjective && !currIsQty)) {
          current = '$current $tok';
        } else {
          subItems.add(current);
          current = tok;
        }
      }
      if (current.isNotEmpty) subItems.add(current);
      result.addAll(subItems);
    }

    return result
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .map((p) => p[0].toUpperCase() + p.substring(1))
        .toList();
  }

  static Map<String, dynamic> parseTermin(
    String raw,
    List<FamilyMember> members,
    String defaultPerson, {
    bool isEn = false,
    bool isTask = false,
  }) {
    String text = normalizeFamilyNamesInText(raw.trim(), members);
    final person = detectPersonFromText(text, members, defaultPerson);
    final now = DateTime.now();
    DateTime targetDate = DateTime(now.year, now.month, now.day);
    String uhrzeit = isEn ? 'All day' : 'Ganztägig';

    text = text.replaceFirst(
      RegExp(
        r'^(bitte\s+|please\s+)?(erinnere\s+mich|erinnerung|neue\s+aufgabe|aufgabe|todo|to-do|remind\s+me|reminder|task)\s*:?\s*',
        caseSensitive: false,
      ),
      '',
    );

    final lower = text.toLowerCase();
    final bool isMorning = RegExp(r'\b(früh|morgens|in\s+the\s+morning)\b', caseSensitive: false).hasMatch(lower);
    final bool isEvening = RegExp(r'\b(abends|in\s+the\s+evening)\b', caseSensitive: false).hasMatch(lower);

    if (lower.contains('übermorgen') || lower.contains('day after tomorrow')) {
      targetDate = targetDate.add(const Duration(days: 2));
      text = text.replaceAll(RegExp(r'\b(übermorgen|the\s+day\s+after\s+tomorrow|day\s+after\s+tomorrow)\b', caseSensitive: false), '');
    } else if (lower.contains('morgen') || lower.contains('tomorrow')) {
      targetDate = targetDate.add(const Duration(days: 1));
      text = text.replaceAll(RegExp(r'\b(morgen|tomorrow)\b', caseSensitive: false), '');
    } else if (lower.contains('heute') || lower.contains('today')) {
      text = text.replaceAll(RegExp(r'\b(heute|today)\b', caseSensitive: false), '');
    } else {
      const weekdays = {
        'montag': 1, 'monday': 1,
        'dienstag': 2, 'tuesday': 2,
        'mittwoch': 3, 'wednesday': 3,
        'donnerstag': 4, 'thursday': 4,
        'freitag': 5, 'friday': 5,
        'samstag': 6, 'saturday': 6,
        'sonntag': 7, 'sunday': 7,
      };
      for (final entry in weekdays.entries) {
        if (RegExp('\\b${entry.key}\\b', caseSensitive: false).hasMatch(text)) {
          int diff = entry.value - targetDate.weekday;
          if (diff <= 0) diff += 7;
          targetDate = targetDate.add(Duration(days: diff));
          text = text.replaceAll(RegExp('\\b(am\\s+|on\\s+)?${entry.key}\\b', caseSensitive: false), '');
          break;
        }
      }
    }

    text = text.replaceAll(RegExp(r'\b(früh|morgens|abends|in\s+the\s+morning|in\s+the\s+evening)\b', caseSensitive: false), '');

    final amPmMatch = RegExp(r'(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b', caseSensitive: false).firstMatch(text);
    final deTimeMatch = RegExp(
      r'(?:um\s+|at\s+)?(\d{1,2})(?::(\d{2}))?\s*uhr\b|\b(\d{1,2}):(\d{2})\b|\b(?:um|at)\s+(\d{1,2})\b',
      caseSensitive: false,
    ).firstMatch(text);

    if (amPmMatch != null) {
      int h = int.tryParse(amPmMatch.group(1) ?? '12') ?? 12;
      final m = int.tryParse(amPmMatch.group(2) ?? '00') ?? 0;
      final meridiem = (amPmMatch.group(3) ?? '').toLowerCase();
      if (meridiem == 'pm' && h < 12) h += 12;
      if (meridiem == 'am' && h == 12) h = 0;
      uhrzeit = '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
      text = text.replaceFirst(amPmMatch.group(0)!, '');
    } else if (deTimeMatch != null) {
      final hStr = deTimeMatch.group(1) ?? deTimeMatch.group(3) ?? deTimeMatch.group(5) ?? '12';
      final mStr = deTimeMatch.group(2) ?? deTimeMatch.group(4) ?? '00';
      int h = int.tryParse(hStr) ?? 12;
      final m = int.tryParse(mStr) ?? 0;
      if (isEvening && h < 12) h += 12;
      if (isMorning && h == 12) h = 8;
      uhrzeit = '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
      text = text.replaceFirst(deTimeMatch.group(0)!, '');
    } else if (isMorning) {
      uhrzeit = '08:00';
    } else if (isEvening) {
      uhrzeit = '18:00';
    }

    text = text.replaceFirst(
        RegExp(r'^(neuer\s+|new\s+)?(familien|family\s+)?(termin|event|appointment)\s*:?\s*', caseSensitive: false), '');
    text = text.replaceAll(RegExp(r'\b(daran|to)\b', caseSensitive: false), ' ');
    text = text.replaceAll(RegExp(r'^[,.\s]+|[,.\s]+$'), '');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();

    if (text.isEmpty) {
      text = isTask
          ? (isEn ? 'Reminder' : 'Erinnerung')
          : (isEn ? 'Family Event' : 'Familientermin');
    }
    text = text[0].toUpperCase() + text.substring(1);

    final datumIso = '${targetDate.year}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}';
    return {
      'titel': text,
      'datum': datumIso,
      'uhrzeit': uhrzeit,
      'person': person,
    };
  }
}

// ==================== HAUPTNAVIGATION MIT PUSH-TO-TALK & EINSTELLUNGEN ====================
class MainNavigation extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final String lang;
  final ValueChanged<String> onLanguageChanged;
  final VoidCallback onReset;

  const MainNavigation({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.lang,
    required this.onLanguageChanged,
    required this.onReset,
  });

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  static const _speechChannel = MethodChannel('family_planner/native_speech');
  final _supabase = Supabase.instance.client;
  final GlobalKey<KalenderScreenState> _kalenderKey = GlobalKey<KalenderScreenState>();
  final GlobalKey<EinkaufScreenState> _einkaufKey = GlobalKey<EinkaufScreenState>();
  final GlobalKey<NotizenScreenState> _notizenKey = GlobalKey<NotizenScreenState>();
  final GlobalKey<PutzplanScreenState> _putzplanKey = GlobalKey<PutzplanScreenState>();

  int _selectedIndex = 0;
  int _refreshTick = 0;

  bool _isListening = false;
  bool _isHoldingMic = false;
  bool _isAiProcessing = false;
  bool _showVoiceOverlay = false;

  final List<String> _accumulatedSegments = [];
  String _currentPartial = '';
  String _voiceHint = '';

  bool _aiEnabled = false;
  String _geminiApiKey = '';
  bool _syncGoogleCalendar = false;
  int? _targetCalendarId;
  String? _targetCalendarName;
  String? _familyPin;
  List<FamilyMember> _familyMembers = [];

  bool get _isEn => widget.lang == 'en';
  AppStrings get _s => AppStrings(_isEn);
  bool get _isAiModeActive => _aiEnabled && _geminiApiKey.trim().isNotEmpty;

  void _onLeftPlusTap() {
    HapticFeedback.selectionClick();
    if (_selectedIndex == 0) {
      _kalenderKey.currentState?.openNewTerminDialog();
    } else if (_selectedIndex == 1) {
      _einkaufKey.currentState?.triggerQuickAdd();
    } else if (_selectedIndex == 2) {
      _notizenKey.currentState?.openNewNoteEditor();
    } else if (_selectedIndex == 3) {
      _putzplanKey.currentState?.openNewChoreEditor();
    }
  }

  String get _combinedTranscript {
    final parts = [..._accumulatedSegments];
    if (_currentPartial.trim().isNotEmpty) {
      parts.add(_currentPartial.trim());
    }
    return parts.join(' ').trim();
  }

  @override
  void initState() {
    super.initState();
    _loadAllSettings();
    _speechChannel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onSpeechStatus':
          final status = call.arguments?.toString() ?? '';
          setState(() {
            _showVoiceOverlay = true;
            _isListening = status == 'listening' || status == 'processing';
            if (status == 'listening') {
              _voiceHint = _isHoldingMic
                  ? _s.t('Gedrückt halten & sprechen... (Loslassen zum Absenden)', 'Hold & speak... (Release to send)')
                  : _s.t('Ich höre zu...', 'Listening...');
            } else if (status == 'processing') {
              _voiceHint = _s.t('Verarbeite Sprache...', 'Processing speech...');
            }
          });
          break;
        case 'onSpeechPartial':
          setState(() {
            _showVoiceOverlay = true;
            _currentPartial = call.arguments?.toString() ?? '';
          });
          break;
        case 'onSpeechResult':
          final segment = (call.arguments?.toString() ?? '').trim();
          if (segment.isNotEmpty) {
            _accumulatedSegments.add(segment);
          }
          _currentPartial = '';

          if (_isHoldingMic) {
            setState(() {
              _isListening = true;
              _showVoiceOverlay = true;
            });
            Future.delayed(const Duration(milliseconds: 120), () {
              if (_isHoldingMic && mounted) {
                _speechChannel.invokeMethod('startListening', {'locale': _isEn ? 'en-US' : 'de-DE'});
              }
            });
          } else {
            final fullText = _combinedTranscript;
            _accumulatedSegments.clear();
            setState(() {
              _isListening = false;
              _showVoiceOverlay = false;
            });
            if (fullText.isNotEmpty) {
              await _handleVoiceText(fullText);
            }
          }
          break;
        case 'onSpeechError':
          final err = call.arguments?.toString() ?? _s.t('Unbekannter Fehler', 'Unknown error');
          if (_isHoldingMic) {
            Future.delayed(const Duration(milliseconds: 150), () {
              if (_isHoldingMic && mounted) {
                _speechChannel.invokeMethod('startListening', {'locale': _isEn ? 'en-US' : 'de-DE'});
              }
            });
          } else {
            final fullText = _combinedTranscript;
            _accumulatedSegments.clear();
            _currentPartial = '';
            if (fullText.isNotEmpty) {
              setState(() {
                _isListening = false;
                _showVoiceOverlay = false;
              });
              await _handleVoiceText(fullText);
            } else {
              setState(() {
                _isListening = false;
                _showVoiceOverlay = true;
                _voiceHint = err;
              });
            }
          }
          break;
      }
    });
  }

  Future<void> _loadAllSettings() async {
    final prefs = await SharedPreferences.getInstance();
    String secureApiKey = await SecureVault.read('gemini_api_key') ?? '';
    if (secureApiKey.isEmpty) {
      final legacyKey = prefs.getString('gemini_api_key') ?? '';
      if (legacyKey.isNotEmpty) {
        await SecureVault.write('gemini_api_key', legacyKey);
        await prefs.remove('gemini_api_key');
        secureApiKey = legacyKey;
      }
    }

    final members = await FamilySettingsStore.loadMembers(
      familieCode: widget.familieCode,
      fallbackCreator: widget.meinName,
    );
    final pin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);
    final syncGCal = await FamilySettingsStore.loadGoogleCalSync();
    final targetCalId = await FamilySettingsStore.loadTargetCalendarId();
    final targetCalName = await FamilySettingsStore.loadTargetCalendarName();
    if (!mounted) return;
    setState(() {
      _aiEnabled = prefs.getBool('gemini_ai_enabled') ?? false;
      _geminiApiKey = secureApiKey;
      _familyMembers = members;
      _familyPin = pin;
      _syncGoogleCalendar = syncGCal;
      _targetCalendarId = targetCalId;
      _targetCalendarName = targetCalName;
      _refreshTick++;
    });
  }

  Future<void> _openSettingsDialog() async {
    final latestMembers = await FamilySettingsStore.loadMembers(
      familieCode: widget.familieCode,
      fallbackCreator: widget.meinName,
    );
    final latestPin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);
    if (mounted) {
      setState(() {
        _familyMembers = latestMembers;
        _familyPin = latestPin;
      });
    }

    final calResult = await SystemCalendarHelper.fetchWritableCalendars(isEn: _isEn);
    List<WritableCalendarInfo> availableCalendars = calResult.calendars;
    String? calendarLoadError = calResult.error;

    if (!mounted) return;

    final keyController = TextEditingController(text: _geminiApiKey);
    final pinController = TextEditingController(text: _familyPin ?? '');
    final newMemberController = TextEditingController();
    int selectedNewColor = familyColorPalette[_familyMembers.length % familyColorPalette.length];

    String tempLang = widget.lang;
    bool tempAiEnabled = _aiEnabled;
    bool tempSyncGCal = _syncGoogleCalendar;
    int? tempTargetCalId = _targetCalendarId;
    if (tempTargetCalId == null && availableCalendars.isNotEmpty) {
      final preferred = availableCalendars.firstWhere(
        (c) => c.isPrimary && c.accountType == 'com.google',
        orElse: () => availableCalendars.firstWhere(
          (c) => c.accountType == 'com.google',
          orElse: () => availableCalendars.first,
        ),
      );
      tempTargetCalId = preferred.id;
    }

    bool obscureKey = true;
    final List<FamilyMember> tempMembers = List<FamilyMember>.from(_familyMembers);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final ds = AppStrings(tempLang == 'en');
          return AlertDialog(
            backgroundColor: const Color(0xFFF6F4EE),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: Row(
              children: [
                const Icon(Icons.settings_rounded, color: Color(0xFFE56B55)),
                const SizedBox(width: 8),
                Text(ds.t('Einstellungen', 'Settings'), style: const TextStyle(fontWeight: FontWeight.w800)),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E8B57).withOpacity(0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF2E8B57).withOpacity(0.35)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.verified_user_rounded, size: 18, color: Color(0xFF2E8B57)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ds.t(
                                'Ende-zu-Ende-verschlüsselt (AES-256) & RLS-geschützt aktiv.',
                                'End-to-end encrypted (AES-256) & RLS-protected.',
                              ),
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1E222B)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      ds.t('SPRACHE / LANGUAGE', 'LANGUAGE / SPRACHE'),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(14)),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setDialogState(() => tempLang = 'de'),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: tempLang == 'de' ? const Color(0xFFF3D078) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'Deutsch',
                                  style: TextStyle(fontWeight: tempLang == 'de' ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setDialogState(() => tempLang = 'en'),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: tempLang == 'en' ? const Color(0xFFF3D078) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'English',
                                  style: TextStyle(fontWeight: tempLang == 'en' ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 24),
                    Text(
                      ds.t('FAMILIENMITGLIEDER & FARBEN (GETEILT)', 'FAMILY MEMBERS & COLORS (SHARED)'),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      ds.t(
                        'Wird verschlüsselt über euren Familien-Code synchronisiert.',
                        'Synced encrypted via your family code.',
                      ),
                      style: const TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                    const SizedBox(height: 10),
                    ...tempMembers.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final member = entry.value;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            GestureDetector(
                              onTap: () {
                                final nextIdx = (familyColorPalette.indexOf(member.colorValue) + 1) % familyColorPalette.length;
                                setDialogState(() {
                                  tempMembers[idx] = FamilyMember(
                                    name: member.name,
                                    colorValue: familyColorPalette[nextIdx],
                                  );
                                });
                              },
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: member.color,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.black12, width: 1.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                member.name,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                              ),
                            ),
                            Text(ds.t('Tippen = Farbe', 'Tap = color'), style: const TextStyle(fontSize: 10, color: Colors.black38)),
                            if (tempMembers.length > 1)
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                icon: const Icon(Icons.close, size: 18, color: Colors.black45),
                                onPressed: () {
                                  setDialogState(() => tempMembers.removeAt(idx));
                                },
                              ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: newMemberController,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              hintText: ds.t('Name (z. B. Hanno)', 'Name (e.g. Sam)'),
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () {
                            final nextIdx = (familyColorPalette.indexOf(selectedNewColor) + 1) % familyColorPalette.length;
                            setDialogState(() => selectedNewColor = familyColorPalette[nextIdx]);
                          },
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: Color(selectedNewColor),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.black26),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          style: IconButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
                          icon: const Icon(Icons.add, color: Colors.black87, size: 20),
                          onPressed: () {
                            final newName = newMemberController.text.trim();
                            if (newName.isNotEmpty) {
                              setDialogState(() {
                                tempMembers.add(FamilyMember(name: newName, colorValue: selectedNewColor));
                                newMemberController.clear();
                                selectedNewColor = familyColorPalette[tempMembers.length % familyColorPalette.length];
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Text(
                      ds.t('BEITRITTS- & VERSCHLÜSSELUNGS-PIN', 'JOIN & ENCRYPTION PIN'),
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: pinController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: InputDecoration(
                        counterText: '',
                        labelText: ds.t('PIN für Code ${widget.familieCode}', 'PIN for code ${widget.familieCode}'),
                        hintText: ds.t('Leer lassen = ohne PIN', 'Leave empty = no PIN'),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                      ),
                    ),
                    const Divider(height: 24),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: const Color(0xFFE56B55),
                      title: Text(
                        ds.t('In Google Kalender eintragen', 'Sync to Google Calendar'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      subtitle: Text(
                        ds.t(
                          'Überträgt neu erstellte Familientermine & Erinnerungen in den gewählten Unterkalender.',
                          'Adds newly created family events & reminders to the selected calendar.',
                        ),
                        style: const TextStyle(fontSize: 12),
                      ),
                      value: tempSyncGCal,
                      onChanged: (val) async {
                        setDialogState(() => tempSyncGCal = val);
                        if (val && availableCalendars.isEmpty) {
                          final res = await SystemCalendarHelper.fetchWritableCalendars(isEn: tempLang == 'en');
                          setDialogState(() {
                            availableCalendars = res.calendars;
                            calendarLoadError = res.error;
                            if (availableCalendars.isNotEmpty && tempTargetCalId == null) {
                              tempTargetCalId = availableCalendars.first.id;
                            }
                          });
                        }
                      },
                    ),
                    if (tempSyncGCal) ...[
                      const SizedBox(height: 6),
                      if (availableCalendars.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<int>(
                              isExpanded: true,
                              value: availableCalendars.any((c) => c.id == tempTargetCalId)
                                  ? tempTargetCalId
                                  : availableCalendars.first.id,
                              hint: Text(ds.t('Unterkalender wählen', 'Select calendar')),
                              items: availableCalendars.map((cal) {
                                return DropdownMenuItem<int>(
                                  value: cal.id,
                                  child: Text(
                                    cal.displayLabel,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setDialogState(() => tempTargetCalId = val);
                              },
                            ),
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                calendarLoadError ?? ds.t('Keine schreibbaren Kalender gefunden.', 'No writable calendars found.'),
                                style: const TextStyle(fontSize: 11, color: Color(0xFFE56B55)),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                final res = await SystemCalendarHelper.fetchWritableCalendars(isEn: tempLang == 'en');
                                setDialogState(() {
                                  availableCalendars = res.calendars;
                                  calendarLoadError = res.error;
                                  if (availableCalendars.isNotEmpty && tempTargetCalId == null) {
                                    tempTargetCalId = availableCalendars.first.id;
                                  }
                                });
                              },
                              child: Text(ds.t('Neu laden', 'Reload'), style: const TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                    ],
                    const Divider(height: 20),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeColor: const Color(0xFFE56B55),
                      title: Text(
                        ds.t('KI-Spracherkennung (Gemini)', 'AI Voice Parsing (Gemini)'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      subtitle: Text(
                        ds.t(
                          'Sendet Sprach-Transkripte bei Nutzung zur Auswertung an Google Gemini.',
                          'Sends voice transcripts to Google Gemini when used.',
                        ),
                        style: const TextStyle(fontSize: 12),
                      ),
                      value: tempAiEnabled,
                      onChanged: (val) => setDialogState(() => tempAiEnabled = val),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: keyController,
                      obscureText: obscureKey,
                      decoration: InputDecoration(
                        labelText: 'Google AI Studio API-Key',
                        hintText: 'AIzaSy...',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                        suffixIcon: IconButton(
                          icon: Icon(obscureKey ? Icons.visibility_off : Icons.visibility, size: 20),
                          onPressed: () => setDialogState(() => obscureKey = !obscureKey),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3D078).withOpacity(0.28),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFF3D078)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFF1E222B)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ds.t(
                                    'Einen kostenlosen API-Key kannst du dir im Google AI Studio erstellen:',
                                    'You can generate a free API key in Google AI Studio:',
                                  ),
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF1E222B), height: 1.3),
                                ),
                                const SizedBox(height: 4),
                                GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(
                                      const ClipboardData(text: 'https://aistudio.google.com/apikey'),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        backgroundColor: const Color(0xFF1E222B),
                                        content: Text(
                                          ds.t(
                                            'Link kopiert: aistudio.google.com/apikey',
                                            'Link copied: aistudio.google.com/apikey',
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                  child: Row(
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          'aistudio.google.com/apikey',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFFE56B55),
                                            decoration: TextDecoration.underline,
                                          ),
                                        ),
                                      ),
                                      const Icon(Icons.copy_rounded, size: 14, color: Color(0xFFE56B55)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.logout_rounded, size: 18, color: Color(0xFF1E222B)),
                        label: Text(
                          ds.t('Familien-Code / Name wechseln', 'Switch Family Code / Name'),
                          style: const TextStyle(color: Color(0xFF1E222B)),
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          widget.onReset();
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFFE56B55)),
                        ),
                        icon: const Icon(Icons.delete_forever_rounded, size: 18, color: Color(0xFFE56B55)),
                        label: Text(
                          ds.t('Alle Familiendaten aus der Cloud löschen', 'Delete all family cloud data'),
                          style: const TextStyle(color: Color(0xFFE56B55), fontWeight: FontWeight.w700),
                        ),
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: ctx,
                            builder: (cCtx) => AlertDialog(
                              backgroundColor: const Color(0xFFF6F4EE),
                              title: Text(ds.t('Cloud-Daten endgültig löschen?', 'Permanently delete cloud data?')),
                              content: Text(ds.t(
                                'Alle Termine, Einkaufslisten, Notizen und Einstellungen der Familie „${widget.familieCode}“ werden unwiderruflich vom Server gelöscht.',
                                'All events, shopping lists, notes, and settings for family "${widget.familieCode}" will be permanently deleted from the server.',
                              )),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(cCtx, false),
                                  child: Text(ds.t('Abbrechen', 'Cancel')),
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE56B55)),
                                  onPressed: () => Navigator.pop(cCtx, true),
                                  child: Text(ds.t('Endgültig löschen', 'Delete permanently'), style: const TextStyle(color: Colors.white)),
                                ),
                              ],
                            ),
                          );
                          if (confirm == true) {
                            final err = await FamilySettingsStore.deleteAllFamilyCloudData(widget.familieCode);
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (err == null) {
                              widget.onReset();
                            } else if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(backgroundColor: const Color(0xFFE56B55), content: Text(err)),
                              );
                            }
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ds.t('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.black54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF3D078),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  final cleanKey = keyController.text.trim();
                  final finalAiEnabled = tempAiEnabled && cleanKey.isNotEmpty;
                  final prefs = await SharedPreferences.getInstance();
                  if (cleanKey.isEmpty) {
                    await SecureVault.delete('gemini_api_key');
                  } else {
                    await SecureVault.write('gemini_api_key', cleanKey);
                  }
                  await prefs.setBool('gemini_ai_enabled', finalAiEnabled);

                  widget.onLanguageChanged(tempLang);

                  final newPin = pinController.text.trim();
                  final pinChanged = newPin != (_familyPin ?? '');
                  final syncErr = await FamilySettingsStore.saveMembersAndPin(
                    familieCode: widget.familieCode,
                    members: tempMembers,
                    pinCode: newPin.isEmpty ? null : newPin,
                    updatePinOnServer: pinChanged,
                  );
                  await FamilySettingsStore.saveGoogleCalSync(tempSyncGCal);

                  String? chosenCalName;
                  if (tempTargetCalId != null) {
                    for (final c in availableCalendars) {
                      if (c.id == tempTargetCalId) {
                        chosenCalName = c.name;
                        break;
                      }
                    }
                  }
                  await FamilySettingsStore.saveTargetCalendar(tempTargetCalId, chosenCalName);

                  if (mounted) {
                    setState(() {
                      _geminiApiKey = cleanKey;
                      _aiEnabled = finalAiEnabled;
                      _familyMembers = tempMembers;
                      _familyPin = newPin.isEmpty ? null : newPin;
                      _syncGoogleCalendar = tempSyncGCal;
                      _targetCalendarId = tempTargetCalId;
                      _targetCalendarName = chosenCalName;
                      _refreshTick++;
                    });
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    final savedStrings = AppStrings(tempLang == 'en');
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF1E222B),
                        content: Text(
                          syncErr == null
                              ? savedStrings.t('Einstellungen gespeichert & verschlüsselt!', 'Settings saved & encrypted!')
                              : savedStrings.t('Lokal gespeichert ($syncErr)', 'Saved locally ($syncErr)'),
                        ),
                      ),
                    );
                  }
                },
                child: Text(ds.t('Speichern', 'Save'), style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _onMicHoldStart() async {
    if (!_isAiModeActive) return;
    HapticFeedback.mediumImpact();
    _accumulatedSegments.clear();
    _currentPartial = '';
    setState(() {
      _isHoldingMic = true;
      _isListening = true;
      _showVoiceOverlay = true;
      _voiceHint = _s.t('Gedrückt halten & sprechen... (Loslassen zum Absenden)', 'Hold & speak... (Release to send)');
    });

    try {
      final rawRes = await _speechChannel.invokeMethod('startListening', {'locale': _isEn ? 'en-US' : 'de-DE'});
      if (rawRes is Map && rawRes['status'] == 'permission_requested') {
        setState(() {
          _isHoldingMic = false;
          _voiceHint = _s.t(
            'Bitte erlaube den Mikrofon-Zugriff im Android-Fenster...',
            'Please allow microphone access in the Android prompt...',
          );
        });
      }
    } catch (e) {
      setState(() {
        _isHoldingMic = false;
        _isListening = false;
        _voiceHint = '${_s.t('Fehler beim Starten', 'Start error')}: $e';
      });
    }
  }

  Future<void> _onMicHoldEnd() async {
    if (!_isHoldingMic) return;
    HapticFeedback.lightImpact();
    setState(() {
      _isHoldingMic = false;
      _voiceHint = _s.t('Werte Aufnahme aus...', 'Processing recording...');
    });

    try {
      await _speechChannel.invokeMethod('stopListening');
    } catch (_) {}

    Future.delayed(const Duration(milliseconds: 250), () async {
      if (!mounted || _isHoldingMic) return;
      final pendingText = _combinedTranscript;
      if (pendingText.isNotEmpty) {
        _accumulatedSegments.clear();
        _currentPartial = '';
        setState(() {
          _isListening = false;
          _showVoiceOverlay = false;
        });
        await _handleVoiceText(pendingText);
      } else if (_isListening) {
        setState(() {
          _isListening = false;
          _showVoiceOverlay = false;
        });
      }
    });
  }

  Future<void> _toggleMicrophoneTap() async {
    if (!_isAiModeActive) return;
    if (_isListening) {
      _isHoldingMic = false;
      await _speechChannel.invokeMethod('stopListening');
      final pendingText = _combinedTranscript;
      _accumulatedSegments.clear();
      _currentPartial = '';
      setState(() {
        _isListening = false;
        _showVoiceOverlay = false;
      });
      if (pendingText.isNotEmpty) {
        await _handleVoiceText(pendingText);
      }
      return;
    }

    _accumulatedSegments.clear();
    _currentPartial = '';
    setState(() {
      _isHoldingMic = false;
      _showVoiceOverlay = true;
      _voiceHint = _s.t('Ich höre zu... (Oder gedrückt halten zum Sprechen)', 'Listening... (Or hold button to speak)');
    });

    try {
      final rawRes = await _speechChannel.invokeMethod('startListening', {'locale': _isEn ? 'en-US' : 'de-DE'});
      if (rawRes is Map && rawRes['status'] == 'permission_requested') {
        setState(() {
          _voiceHint = _s.t(
            'Bitte erlaube den Mikrofon-Zugriff im Android-Fenster...',
            'Please allow microphone access in the Android prompt...',
          );
        });
      }
    } catch (e) {
      setState(() {
        _isListening = false;
        _voiceHint = '${_s.t('Fehler beim Starten', 'Start error')}: $e';
      });
    }
  }

  Future<void> _handleVoiceText(String spokenText) async {
    final spacedText = VoiceCommandParser.ensureWordSpacing(spokenText);
    final correctedText = VoiceCommandParser.normalizeFamilyNamesInText(spacedText, _familyMembers);
    final activePin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);

    if (_aiEnabled && _geminiApiKey.trim().isNotEmpty) {
      setState(() {
        _isAiProcessing = true;
        _showVoiceOverlay = true;
        _voiceHint = _s.t('KI wertet „$correctedText“ aus...', 'AI analyzing "$correctedText"...');
      });

      final existingNotes = await FamilyNotesStore.loadNotes(widget.familieCode);
      List<Map<String, dynamic>> existingEvents = [];
      try {
        await SupabaseAuthGate.ensureSignedIn();
        final now = DateTime.now();
        final startIso = '${now.subtract(const Duration(days: 7)).year}-${now.subtract(const Duration(days: 7)).month.toString().padLeft(2, '0')}-${now.subtract(const Duration(days: 7)).day.toString().padLeft(2, '0')}';
        final endDate = now.add(const Duration(days: 90));
        final endIso = '${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';
        final evRows = await _supabase
            .from('familien_termine')
            .select()
            .eq('familie_code', widget.familieCode)
            .gte('datum', startIso)
            .lte('datum', endIso);
        for (final rawRow in (evRows as List)) {
          final row = Map<String, dynamic>.from(rawRow as Map);
          final decTitel = await FamilyCrypto.decryptText((row['titel'] ?? '').toString(), widget.familieCode, activePin);
          if (!decTitel.startsWith(FamilyTasksStore.taskPrefix)) {
            row['titel'] = decTitel;
            row['person'] = await FamilyCrypto.decryptText((row['person'] ?? '').toString(), widget.familieCode, activePin);
            existingEvents.add(row);
          }
        }
      } catch (_) {}

      final aiResult = await VoiceCommandParser.parseWithGemini(
        rawText: spacedText,
        apiKey: _geminiApiKey,
        activeTabIndex: _selectedIndex,
        familyMembers: _familyMembers,
        defaultPerson: widget.meinName,
        existingNotes: existingNotes,
        existingEvents: existingEvents,
        isEn: _isEn,
      );

      setState(() {
        _isAiProcessing = false;
        _showVoiceOverlay = false;
      });

      if (aiResult != null && !aiResult.containsKey('error')) {
        final termine = (aiResult['termine'] as List<dynamic>?) ?? [];
        final aufgaben = (aiResult['aufgaben'] as List<dynamic>?) ?? [];
        final einkauefe = (aiResult['einkauefe'] as List<dynamic>?) ?? [];
        final notizen = (aiResult['notizen'] as List<dynamic>?) ?? [];

        if (termine.isNotEmpty || aufgaben.isNotEmpty || einkauefe.isNotEmpty || notizen.isNotEmpty) {
          try {
            await SupabaseAuthGate.ensureSignedIn();
            final List<String> summaryParts = [];
            String? gcalWarning;

            for (final t in termine) {
              final map = Map<String, dynamic>.from(t as Map);
              final action = (map['action'] ?? 'create').toString().trim();
              final targetEventId = (map['target_event_id'] ?? '').toString().trim();
              final titel = VoiceCommandParser.ensureWordSpacing(
                VoiceCommandParser.normalizeFamilyNamesInText(
                  (map['titel'] ?? _s.t('Familientermin', 'Family Event')).toString(),
                  _familyMembers,
                ),
              );
              final datum = (map['datum'] ?? '').toString().trim();
              final uhrzeit = (map['uhrzeit'] ?? _s.t('Ganztägig', 'All day')).toString().trim();
              final person = (map['person'] ?? widget.meinName).toString().trim().isEmpty
                  ? widget.meinName
                  : map['person'].toString().trim();

              Map<String, dynamic>? matchedEvent;
              if ((action == 'update' || action == 'delete') && existingEvents.isNotEmpty) {
                if (targetEventId.isNotEmpty) {
                  for (final ex in existingEvents) {
                    if ('${ex['id']}' == targetEventId) {
                      matchedEvent = ex;
                      break;
                    }
                  }
                }
                if (matchedEvent == null && titel.isNotEmpty) {
                  final lowerTitle = titel.toLowerCase();
                  for (final ex in existingEvents) {
                    final exTitle = (ex['titel'] ?? '').toString().trim().toLowerCase();
                    if (exTitle == lowerTitle ||
                        exTitle.contains(lowerTitle) ||
                        lowerTitle.contains(exTitle)) {
                      matchedEvent = ex;
                      break;
                    }
                  }
                }
              }

              if (action == 'delete' && matchedEvent != null) {
                final evId = matchedEvent['id'];
                await _supabase.from('familien_termine').delete().eq('id', evId);
                if (_syncGoogleCalendar) {
                  await SystemCalendarHelper.deleteExportedTermin(evId);
                }
                final delTitle = (matchedEvent['titel'] ?? titel).toString();
                summaryParts.add('${_s.t('Termin gelöscht', 'Event deleted')}: $delTitle');
              } else if (action == 'update' && matchedEvent != null) {
                final evId = matchedEvent['id'];
                final updatedTitel = titel.isNotEmpty ? titel : (matchedEvent['titel'] ?? '').toString();
                final updatedDatum = datum.isNotEmpty ? datum : (matchedEvent['datum'] ?? '').toString();
                final updatedUhrzeit = uhrzeit.isNotEmpty ? uhrzeit : (matchedEvent['uhrzeit'] ?? '').toString();
                final updatedPerson = person.isNotEmpty ? person : (matchedEvent['person'] ?? widget.meinName).toString();

                final encTitel = await FamilyCrypto.encryptText(updatedTitel, widget.familieCode, activePin);
                final encPerson = await FamilyCrypto.encryptText(updatedPerson, widget.familieCode, activePin);

                await _supabase.from('familien_termine').update({
                  'titel': encTitel,
                  'datum': updatedDatum,
                  'uhrzeit': updatedUhrzeit,
                  'person': encPerson,
                }).eq('id', evId);

                if (_syncGoogleCalendar) {
                  await SystemCalendarHelper.deleteExportedTermin(evId);
                  gcalWarning = await SystemCalendarHelper.exportTerminToGoogleCalendar(
                    cloudId: evId,
                    titel: updatedTitel,
                    datumIso: updatedDatum,
                    uhrzeit: updatedUhrzeit,
                    person: updatedPerson,
                    targetCalendarId: _targetCalendarId,
                    isEn: _isEn,
                  );
                }

                summaryParts.add('${_s.t('Termin angepasst', 'Event updated')}: $updatedTitel ($updatedPerson, $updatedUhrzeit)');
              } else if (datum.isNotEmpty) {
                final encTitel = await FamilyCrypto.encryptText(titel, widget.familieCode, activePin);
                final encPerson = await FamilyCrypto.encryptText(person, widget.familieCode, activePin);

                final inserted = await _supabase
                    .from('familien_termine')
                    .insert({
                      'familie_code': widget.familieCode,
                      'titel': encTitel,
                      'datum': datum,
                      'uhrzeit': uhrzeit,
                      'person': encPerson,
                    })
                    .select()
                    .maybeSingle();

                if (_syncGoogleCalendar) {
                  gcalWarning = await SystemCalendarHelper.exportTerminToGoogleCalendar(
                    cloudId: inserted?['id'],
                    titel: titel,
                    datumIso: datum,
                    uhrzeit: uhrzeit,
                    person: person,
                    targetCalendarId: _targetCalendarId,
                    isEn: _isEn,
                  );
                }

                summaryParts.add('${_s.t('Termin', 'Event')}: $titel ($person, $uhrzeit)');
              }
            }

            for (final a in aufgaben) {
              final map = Map<String, dynamic>.from(a as Map);
              final titel = VoiceCommandParser.ensureWordSpacing(
                VoiceCommandParser.normalizeFamilyNamesInText(
                  (map['titel'] ?? _s.t('Erinnerung', 'Reminder')).toString(),
                  _familyMembers,
                ),
              );
              final datum = (map['datum'] ?? '').toString();
              final uhrzeit = (map['uhrzeit'] ?? _s.t('Ganztägig', 'All day')).toString();
              final person = (map['person'] ?? widget.meinName).toString().trim().isEmpty
                  ? widget.meinName
                  : map['person'].toString().trim();

              if (datum.isNotEmpty) {
                final taskId = await FamilyTasksStore.addTask(
                  familieCode: widget.familieCode,
                  titel: titel,
                  datumIso: datum,
                  uhrzeit: uhrzeit,
                  person: person,
                );

                await ReminderNotificationHelper.scheduleReminderNotification(
                  taskId: taskId,
                  titel: titel,
                  datumIso: datum,
                  uhrzeit: uhrzeit,
                  person: person,
                  isEn: _isEn,
                );

                if (_syncGoogleCalendar) {
                  gcalWarning = await SystemCalendarHelper.exportTerminToGoogleCalendar(
                    cloudId: taskId,
                    titel: titel,
                    datumIso: datum,
                    uhrzeit: uhrzeit,
                    person: person,
                    targetCalendarId: _targetCalendarId,
                    isEn: _isEn,
                    isTask: true,
                  );
                }

                summaryParts.add('${_s.t('Aufgabe', 'Task')}: $titel ($person, $uhrzeit)');
              }
            }

            const validKats = {'Supermarkt', 'Drogerie', 'Bäcker'};
            final List<String> itemNames = [];
            for (final e in einkauefe) {
              final map = Map<String, dynamic>.from(e as Map);
              final name = (map['name'] ?? '').toString().trim();
              final rawKat = (map['kategorie'] ?? 'Supermarkt').toString();
              final kat = validKats.contains(rawKat) ? rawKat : 'Supermarkt';
              if (name.isNotEmpty) {
                final encName = await FamilyCrypto.encryptText(name, widget.familieCode, activePin);
                final encInfo = await FamilyCrypto.encryptText('AI • ${widget.meinName}', widget.familieCode, activePin);
                await _supabase.from('einkaufsliste').insert({
                  'familie_code': widget.familieCode,
                  'name': encName,
                  'info': encInfo,
                  'kategorie': kat,
                  'erledigt': false,
                });
                itemNames.add(name);
              }
            }
            if (itemNames.isNotEmpty) {
              summaryParts.add('${_s.t('Einkauf', 'Shopping')}: ${itemNames.join(', ')}');
            }

            final List<String> noteTitles = [];
            String? noteCloudError;
            for (final n in notizen) {
              final map = Map<String, dynamic>.from(n as Map);
              final action = (map['action'] ?? 'create').toString().trim();
              final targetId = (map['target_note_id'] ?? '').toString().trim();
              final titel = (map['titel'] ?? _s.t('Notiz', 'Note')).toString().trim();
              final inhalt = (map['inhalt'] ?? '').toString().trim();
              final bool isList = map['is_list'] == true;

              if (titel.isEmpty && inhalt.isEmpty) continue;

              Map<String, dynamic>? matchedNote;
              if (action == 'append' && existingNotes.isNotEmpty) {
                if (targetId.isNotEmpty) {
                  for (final ex in existingNotes) {
                    if ('${ex['id']}' == targetId) {
                      matchedNote = ex;
                      break;
                    }
                  }
                }
                if (matchedNote == null && titel.isNotEmpty) {
                  final lowerTitle = titel.toLowerCase();
                  for (final ex in existingNotes) {
                    final exTitle = (ex['titel'] ?? '').toString().trim().toLowerCase();
                    if (exTitle == lowerTitle ||
                        exTitle.contains(lowerTitle) ||
                        lowerTitle.contains(exTitle)) {
                      matchedNote = ex;
                      break;
                    }
                  }
                }
              }

              if (matchedNote != null) {
                final err = await FamilyNotesStore.appendToNote(
                  familieCode: widget.familieCode,
                  note: matchedNote,
                  addition: inhalt.isNotEmpty ? inhalt : titel,
                  forceList: isList,
                );
                if (err != null) noteCloudError = err;
                final matchedTitle = (matchedNote['titel'] ?? titel).toString();
                noteTitles.add('${_s.t('Ergänzt', 'Updated')}: $matchedTitle');
              } else {
                final formattedBody = FamilyNotesStore.encodeContent(
                  rawText: inhalt,
                  isList: isList,
                );
                final err = await FamilyNotesStore.addNote(
                  familieCode: widget.familieCode,
                  titel: titel.isEmpty ? _s.t('Notiz', 'Note') : titel,
                  inhalt: formattedBody,
                  autor: widget.meinName,
                );
                if (err != null) noteCloudError = err;
                noteTitles.add(titel.isEmpty ? inhalt : titel);
              }
            }
            if (noteTitles.isNotEmpty) {
              final errSuffix = noteCloudError != null ? ' [Cloud-Fehler: $noteCloudError]' : '';
              summaryParts.add('${_s.t('Notiz', 'Note')}: ${noteTitles.join(', ')}$errSuffix');
            }

            setState(() {
              if ((termine.isNotEmpty || aufgaben.isNotEmpty) && einkauefe.isEmpty && notizen.isEmpty) {
                _selectedIndex = 0;
              } else if (einkauefe.isNotEmpty && termine.isEmpty && aufgaben.isEmpty && notizen.isEmpty) {
                _selectedIndex = 1;
              } else if (notizen.isNotEmpty && termine.isEmpty && aufgaben.isEmpty && einkauefe.isEmpty) {
                _selectedIndex = 2;
              }
              _refreshTick++;
            });

            if (mounted && summaryParts.isNotEmpty) {
              final calLabel = _targetCalendarName ?? 'Google Calendar';
              final suffix = (_syncGoogleCalendar && gcalWarning == null && (termine.isNotEmpty || aufgaben.isNotEmpty))
                  ? ' (+ $calLabel)'
                  : (gcalWarning != null ? ' [Calendar error: $gcalWarning]' : '');
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: const Color(0xFF1E222B),
                  content: Text('${_s.t('KI gespeichert', 'AI saved')}: ${summaryParts.join(' | ')}$suffix'),
                ),
              );
            }
            return;
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(backgroundColor: const Color(0xFFE56B55), content: Text('${_s.t('Speicherfehler', 'Save error')}: $e')),
              );
            }
            return;
          }
        }
      } else if (aiResult != null && aiResult.containsKey('error') && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            backgroundColor: const Color(0xFF1E222B),
            content: Text(_s.t(
              'KI-Fehler (${aiResult['error']}) – nutze Offline-Erkennung.',
              'AI error (${aiResult['error']}) – using offline parser.',
            )),
          ),
        );
      }
    }

    final intentType = VoiceCommandParser.detectIntentType(correctedText, _selectedIndex);

    try {
      await SupabaseAuthGate.ensureSignedIn();
      if (intentType == 'aufgabe') {
        final parsed = VoiceCommandParser.parseTermin(
          correctedText,
          _familyMembers,
          widget.meinName,
          isEn: _isEn,
          isTask: true,
        );
        final taskId = await FamilyTasksStore.addTask(
          familieCode: widget.familieCode,
          titel: parsed['titel'],
          datumIso: parsed['datum'],
          uhrzeit: parsed['uhrzeit'],
          person: parsed['person'],
        );

        await ReminderNotificationHelper.scheduleReminderNotification(
          taskId: taskId,
          titel: parsed['titel'],
          datumIso: parsed['datum'],
          uhrzeit: parsed['uhrzeit'],
          person: parsed['person'],
          isEn: _isEn,
        );

        String? gcalWarning;
        if (_syncGoogleCalendar) {
          gcalWarning = await SystemCalendarHelper.exportTerminToGoogleCalendar(
            cloudId: taskId,
            titel: parsed['titel'],
            datumIso: parsed['datum'],
            uhrzeit: parsed['uhrzeit'],
            person: parsed['person'],
            targetCalendarId: _targetCalendarId,
            isEn: _isEn,
            isTask: true,
          );
        }

        setState(() {
          _selectedIndex = 0;
          _refreshTick++;
        });
        if (mounted) {
          final calLabel = _targetCalendarName ?? 'Google Calendar';
          final suffix = (_syncGoogleCalendar && gcalWarning == null)
              ? ' (+ $calLabel)'
              : (gcalWarning != null ? ' [Calendar error: $gcalWarning]' : '');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF1E222B),
              content: Text(_s.t(
                'Aufgabe gespeichert: ${parsed['titel']} (${parsed['person']}, ${parsed['uhrzeit']})$suffix',
                'Task saved: ${parsed['titel']} (${parsed['person']}, ${parsed['uhrzeit']})$suffix',
              )),
            ),
          );
        }
      } else if (intentType == 'termin') {
        final parsed = VoiceCommandParser.parseTermin(correctedText, _familyMembers, widget.meinName, isEn: _isEn);
        final encTitel = await FamilyCrypto.encryptText(parsed['titel'], widget.familieCode, activePin);
        final encPerson = await FamilyCrypto.encryptText(parsed['person'], widget.familieCode, activePin);

        final inserted = await _supabase
            .from('familien_termine')
            .insert({
              'familie_code': widget.familieCode,
              'titel': encTitel,
              'datum': parsed['datum'],
              'uhrzeit': parsed['uhrzeit'],
              'person': encPerson,
            })
            .select()
            .maybeSingle();

        String? gcalWarning;
        if (_syncGoogleCalendar) {
          gcalWarning = await SystemCalendarHelper.exportTerminToGoogleCalendar(
            cloudId: inserted?['id'],
            titel: parsed['titel'],
            datumIso: parsed['datum'],
            uhrzeit: parsed['uhrzeit'],
            person: parsed['person'],
            targetCalendarId: _targetCalendarId,
            isEn: _isEn,
          );
        }

        setState(() {
          _selectedIndex = 0;
          _refreshTick++;
        });
        if (mounted) {
          final calLabel = _targetCalendarName ?? 'Google Calendar';
          final suffix = (_syncGoogleCalendar && gcalWarning == null)
              ? ' (+ $calLabel)'
              : (gcalWarning != null ? ' [Calendar error: $gcalWarning]' : '');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF1E222B),
              content: Text(_s.t(
                'Termin gespeichert: ${parsed['titel']} (${parsed['person']}, ${parsed['uhrzeit']})$suffix',
                'Event saved: ${parsed['titel']} (${parsed['person']}, ${parsed['uhrzeit']})$suffix',
              )),
            ),
          );
        }
      } else if (intentType == 'notiz') {
        final parsedNote = VoiceCommandParser.parseNotiz(correctedText, isEn: _isEn);
        final noteErr = await FamilyNotesStore.addNote(
          familieCode: widget.familieCode,
          titel: parsedNote['titel']!,
          inhalt: parsedNote['inhalt']!,
          autor: widget.meinName,
        );
        setState(() {
          _selectedIndex = 2;
          _refreshTick++;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: noteErr == null ? const Color(0xFF1E222B) : const Color(0xFFE56B55),
              content: Text(
                noteErr == null
                    ? _s.t('Notiz gespeichert: ${parsedNote['titel']}', 'Note saved: ${parsedNote['titel']}')
                    : _s.t('Lokal gespeichert (Cloud-Fehler: $noteErr)', 'Saved locally (Cloud error: $noteErr)'),
              ),
            ),
          );
        }
      } else {
        final items = VoiceCommandParser.parseEinkaufItems(correctedText);
        for (final item in items) {
          final encName = await FamilyCrypto.encryptText(item, widget.familieCode, activePin);
          final encInfo = await FamilyCrypto.encryptText(
            _s.t('per Sprache (${widget.meinName})', 'by voice (${widget.meinName})'),
            widget.familieCode,
            activePin,
          );
          await _supabase.from('einkaufsliste').insert({
            'familie_code': widget.familieCode,
            'name': encName,
            'info': encInfo,
            'kategorie': 'Supermarkt',
            'erledigt': false,
          });
        }
        setState(() {
          _selectedIndex = 1;
          _refreshTick++;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF1E222B),
              content: Text(_s.t(
                'Auf Einkaufsliste gesetzt: ${items.join(', ')}',
                'Added to shopping list: ${items.join(', ')}',
              )),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFFE56B55), content: Text('${_s.t('Fehler beim Speichern', 'Save error')}: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool aiActive = _isAiModeActive;
    final List<Widget> screens = [
      KeyedSubtree(
        key: ValueKey('kal_${_refreshTick}_${widget.lang}_$aiActive'),
        child: KalenderScreen(
          key: _kalenderKey,
          familieCode: widget.familieCode,
          meinName: widget.meinName,
          lang: widget.lang,
          aiActive: aiActive,
          syncGoogleCalendar: _syncGoogleCalendar,
          targetCalendarId: _targetCalendarId,
          targetCalendarName: _targetCalendarName,
          familyMembers: _familyMembers,
          onMembersSynced: (updated) {
            if (mounted) setState(() => _familyMembers = updated);
          },
          onOpenSettings: _openSettingsDialog,
        ),
      ),
      KeyedSubtree(
        key: ValueKey('ein_${_refreshTick}_${widget.lang}_$aiActive'),
        child: EinkaufScreen(
          key: _einkaufKey,
          familieCode: widget.familieCode,
          meinName: widget.meinName,
          lang: widget.lang,
          aiActive: aiActive,
          onOpenSettings: _openSettingsDialog,
        ),
      ),
      KeyedSubtree(
        key: ValueKey('not_${_refreshTick}_${widget.lang}_$aiActive'),
        child: NotizenScreen(
          key: _notizenKey,
          familieCode: widget.familieCode,
          meinName: widget.meinName,
          lang: widget.lang,
          aiActive: aiActive,
          familyMembers: _familyMembers,
          onOpenSettings: _openSettingsDialog,
        ),
      ),
      KeyedSubtree(
        key: ValueKey('putz_${_refreshTick}_${widget.lang}_$aiActive'),
        child: PutzplanScreen(
          key: _putzplanKey,
          familieCode: widget.familieCode,
          meinName: widget.meinName,
          lang: widget.lang,
          aiActive: aiActive,
          familyMembers: _familyMembers,
          onOpenSettings: _openSettingsDialog,
        ),
      ),
    ];

    final displayTranscript = _combinedTranscript;

    return Scaffold(
      extendBody: true,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 112),
              child: screens[_selectedIndex],
            ),
            if (_showVoiceOverlay)
              Positioned(
                left: 16,
                right: 16,
                bottom: 112,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E222B),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 16, offset: Offset(0, 6))],
                  ),
                  child: Row(
                    children: [
                      if (_isAiProcessing)
                        const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFFF3D078)),
                        )
                      else
                        Icon(
                          _isListening ? Icons.graphic_eq_rounded : Icons.mic_off_rounded,
                          color: _isHoldingMic ? const Color(0xFFF3D078) : const Color(0xFFE56B55),
                          size: 24,
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          displayTranscript.isNotEmpty && !_isAiProcessing ? displayTranscript : _voiceHint,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                        onPressed: () {
                          _isHoldingMic = false;
                          _accumulatedSegments.clear();
                          _currentPartial = '';
                          if (_isListening) {
                            _speechChannel.invokeMethod('stopListening');
                          }
                          setState(() {
                            _isListening = false;
                            _isAiProcessing = false;
                            _showVoiceOverlay = false;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
          child: Row(
            children: [
              if (aiActive)
                GestureDetector(
                  onTap: _toggleMicrophoneTap,
                  onLongPressStart: (_) => _onMicHoldStart(),
                  onLongPressEnd: (_) => _onMicHoldEnd(),
                  onLongPressCancel: () => _onMicHoldEnd(),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: _isListening ? const Color(0xFFF3D078) : const Color(0xFFE56B55),
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x261E222B),
                          blurRadius: 12,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Icon(
                      _isHoldingMic
                          ? Icons.mic_rounded
                          : (_isListening ? Icons.stop_rounded : Icons.mic_none_rounded),
                      color: _isListening ? Colors.black87 : Colors.white,
                      size: _isHoldingMic ? 28 : 25,
                    ),
                  ),
                )
              else
                GestureDetector(
                  onTap: _onLeftPlusTap,
                  child: Container(
                    width: 58,
                    height: 58,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF3D078),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x261E222B),
                          blurRadius: 12,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      color: Colors.black87,
                      size: 28,
                    ),
                  ),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Container(
                  height: 62,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E222B),
                    borderRadius: BorderRadius.circular(31),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x261E222B),
                        blurRadius: 14,
                        offset: Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildNavItem(Icons.calendar_today_rounded, _s.t('Kalender', 'Calendar'), 0),
                      _buildNavItem(Icons.shopping_bag_outlined, _s.t('Einkauf', 'Shopping'), 1),
                      _buildNavItem(Icons.sticky_note_2_outlined, _s.t('Notizen', 'Notes'), 2),
                      _buildNavItem(Icons.cleaning_services_outlined, _s.t('Putzplan', 'Chores'), 3),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String label, int index) {
    final isSelected = _selectedIndex == index;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selectedIndex = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white.withOpacity(0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: isSelected ? const Color(0xFFF3D078) : Colors.white60,
                size: 20,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected ? Colors.white : Colors.white60,
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== KALENDER SCREEN (TERMINE + AUFGABEN/ERINNERUNGEN, DE/EN) ====================
class KalenderScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final String lang;
  final bool aiActive;
  final bool syncGoogleCalendar;
  final int? targetCalendarId;
  final String? targetCalendarName;
  final List<FamilyMember> familyMembers;
  final ValueChanged<List<FamilyMember>> onMembersSynced;
  final VoidCallback onOpenSettings;

  const KalenderScreen({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.lang,
    required this.aiActive,
    required this.syncGoogleCalendar,
    required this.targetCalendarId,
    required this.targetCalendarName,
    required this.familyMembers,
    required this.onMembersSynced,
    required this.onOpenSettings,
  });

  @override
  State<KalenderScreen> createState() => KalenderScreenState();
}

class KalenderScreenState extends State<KalenderScreen> {
  void openNewTerminDialog() => _openTerminDialog();
  static const _nativeChannel = MethodChannel('family_planner/native_calendar');
  final _supabase = Supabase.instance.client;
  DateTime _selectedDate = DateTime.now();
  int _viewIndex = 0;
  bool _isMonthExpanded = false;
  bool _isWeekExpanded = false;
  bool _isLoading = true;
  String _debugText = '';

  List<Map<String, dynamic>> _rawPhoneEvents = [];
  List<Map<String, dynamic>> _rawCloudRows = [];
  List<Map<String, dynamic>> _rawTaskRows = [];
  List<ChoreItem> _rawChores = [];
  Set<int> _exportedSystemIds = {};
  late List<FamilyMember> _members;

  bool get _isEn => widget.lang == 'en';
  AppStrings get _s => AppStrings(_isEn);

  @override
  void initState() {
    super.initState();
    _members = widget.familyMembers;
    _debugText = _s.t('Lade...', 'Loading...');
    _refreshAll();
  }

  Future<void> _refreshAll() async {
    _exportedSystemIds = await SystemCalendarHelper.loadExportedSystemIds();
    await Future.wait([
      _syncFamilyMembersFromCloud(),
      _loadPhoneCalendars(),
      _loadCloudTermine(),
      _loadCloudTasks(),
      _loadCloudChores(),
    ]);
  }

  Future<void> _syncFamilyMembersFromCloud() async {
    final synced = await FamilySettingsStore.loadMembers(
      familieCode: widget.familieCode,
      fallbackCreator: widget.meinName,
    );
    if (mounted) {
      setState(() => _members = synced);
      widget.onMembersSynced(synced);
    }
  }

  Color _colorForPerson(String personName) {
    final lower = personName.trim().toLowerCase();
    for (final m in _members) {
      if (m.name.trim().toLowerCase() == lower) {
        return m.color;
      }
    }
    return const Color(0xFFE5A93C);
  }

  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _formatDateIso(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  DateTime _startOfWeek(DateTime d) {
    final clean = _dateOnly(d);
    return clean.subtract(Duration(days: clean.weekday - 1));
  }

  Future<void> _loadCloudTermine() async {
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final pin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);
      final rangeStart = _dateOnly(_selectedDate).subtract(const Duration(days: 35));
      final rangeEnd = _dateOnly(_selectedDate).add(const Duration(days: 65));

      final data = await _supabase
          .from('familien_termine')
          .select()
          .eq('familie_code', widget.familieCode)
          .gte('datum', _formatDateIso(rangeStart))
          .lte('datum', _formatDateIso(rangeEnd));

      final List<Map<String, dynamic>> decrypted = [];
      for (final rawRow in (data as List)) {
        final row = Map<String, dynamic>.from(rawRow as Map);
        final decTitel = await FamilyCrypto.decryptText((row['titel'] ?? '').toString(), widget.familieCode, pin);
        if (!decTitel.startsWith(FamilyTasksStore.taskPrefix)) {
          row['titel'] = decTitel;
          row['person'] = await FamilyCrypto.decryptText((row['person'] ?? '').toString(), widget.familieCode, pin);
          decrypted.add(row);
        }
      }

      if (mounted) {
        setState(() {
          _rawCloudRows = decrypted;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadCloudChores() async {
    try {
      final chores = await FamilyChoresStore.loadChores(widget.familieCode);
      if (mounted) {
        setState(() {
          _rawChores = chores;
        });
      }
    } catch (_) {}
  }

  Future<void> _completeChoreFromCalendar(ChoreItem chore) async {
    HapticFeedback.selectionClick();
    final updated = chore.markCompleted();
    await FamilyChoresStore.saveChore(
      familieCode: widget.familieCode,
      chore: updated,
      isNew: false,
    );
    await _loadCloudChores();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF1E222B),
          content: Text(_s.t(
            'Erledigt! Nächster Termin: ${updated.nextDueAt} (${updated.person})',
            'Done! Next due: ${updated.nextDueAt} (${updated.person})',
          )),
          action: SnackBarAction(
            label: _s.t('Rückgängig', 'Undo'),
            textColor: const Color(0xFFF3D078),
            onPressed: () async {
              await FamilyChoresStore.saveChore(
                familieCode: widget.familieCode,
                chore: chore,
                isNew: false,
              );
              await _loadCloudChores();
            },
          ),
        ),
      );
    }
  }

  Future<void> _loadCloudTasks() async {
    try {
      final rangeStart = _dateOnly(_selectedDate).subtract(const Duration(days: 35));
      final rangeEnd = _dateOnly(_selectedDate).add(const Duration(days: 65));

      final tasks = await FamilyTasksStore.loadTasks(
        familieCode: widget.familieCode,
        startIso: _formatDateIso(rangeStart),
        endIso: _formatDateIso(rangeEnd),
      );

      if (mounted) {
        setState(() {
          _rawTaskRows = tasks;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPhoneCalendars() async {
    setState(() {
      _isLoading = true;
      _debugText = _s.t('Lese Systemkalender...', 'Reading device calendars...');
    });

    try {
      final startRange = _dateOnly(_selectedDate).subtract(const Duration(days: 35));
      final endRange = _dateOnly(_selectedDate).add(const Duration(days: 65));

      final rawResult = await _nativeChannel.invokeMethod('getEvents', {
        'startMillis': startRange.millisecondsSinceEpoch,
        'endMillis': endRange.millisecondsSinceEpoch,
        'lang': _isEn ? 'en' : 'de',
      });

      final result = Map<String, dynamic>.from(rawResult as Map);
      if (result.containsKey('error')) {
        setState(() {
          _debugText = '${_s.t('Hinweis', 'Note')}: ${result['error']}';
          _isLoading = false;
        });
        return;
      }

      final int calCount = result['calendarsCount'] ?? 0;
      final List<dynamic> rawEvents = result['events'] ?? [];

      setState(() {
        _rawPhoneEvents = rawEvents.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _debugText = _s.t('$calCount Kal. • ${rawEvents.length} Termine', '$calCount cal. • ${rawEvents.length} events');
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _debugText = '${_s.t('Systemfehler', 'System error')}: $e';
        _isLoading = false;
      });
    }
  }

  List<Map<String, dynamic>> _eventsForDay(DateTime day) {
    final target = _dateOnly(day);
    final targetIso = _formatDateIso(target);
    final dayStart = DateTime(target.year, target.month, target.day, 0, 0);
    final dayEnd = DateTime(target.year, target.month, target.day, 23, 59, 59);

    List<Map<String, dynamic>> result = [];

    for (final row in _rawCloudRows) {
      if ((row['datum'] ?? '').toString() == targetIso) {
        final person = (row['person'] ?? _s.t('Familie', 'Family')).toString();
        final baseColor = _colorForPerson(person);
        final rawTime = (row['uhrzeit'] ?? '').toString();
        final displayTime = (rawTime.toLowerCase() == 'ganztägig' && _isEn)
            ? 'All day'
            : (rawTime.toLowerCase() == 'all day' && !_isEn ? 'Ganztägig' : rawTime);
        result.add({
          'id': row['id'],
          'titel': row['titel'] ?? '',
          'datum': targetIso,
          'rawTime': rawTime,
          'person': person,
          'zeit': '$displayTime • $person (${_s.t('Geteilt', 'Shared')})',
          'sortKey': rawTime,
          'farbe': baseColor.withOpacity(0.18),
          'punkt': baseColor,
          'isCloud': true,
          'isTask': false,
          'erledigt': false,
        });
      }
    }

    for (final row in _rawTaskRows) {
      if ((row['datum'] ?? '').toString() == targetIso) {
        final person = (row['person'] ?? _s.t('Familie', 'Family')).toString();
        final baseColor = _colorForPerson(person);
        final rawTime = (row['uhrzeit'] ?? '').toString();
        final displayTime = (rawTime.toLowerCase() == 'ganztägig' && _isEn)
            ? 'All day'
            : (rawTime.toLowerCase() == 'all day' && !_isEn ? 'Ganztägig' : rawTime);
        final isDone = row['erledigt'] == true;
        result.add({
          'id': row['id'],
          'titel': row['titel'] ?? '',
          'datum': targetIso,
          'rawTime': rawTime,
          'person': person,
          'zeit': '$displayTime • $person • ${_s.t('Erinnerung', 'Reminder')}',
          'sortKey': rawTime,
          'farbe': Colors.white,
          'punkt': baseColor,
          'isCloud': true,
          'isTask': true,
          'erledigt': isDone,
        });
      }
    }

    for (final ev in _rawPhoneEvents) {
      final int? evId = (ev['eventId'] as num?)?.toInt() ?? (ev['id'] as num?)?.toInt();
      final String desc = (ev['description'] ?? '').toString();
      if ((evId != null && _exportedSystemIds.contains(evId)) || desc.contains('[Familienplaner]')) {
        continue;
      }

      final int beginMs = ev['begin'] ?? 0;
      final int endMs = ev['end'] ?? beginMs;
      final bool isAllDay = ev['allDay'] == true;
      final String title = ev['title'] ?? _s.t('Ohne Titel', 'Untitled');
      final String calName = ev['calendarName'] ?? _s.t('Kalender', 'Calendar');

      bool matchesDay;
      String zeitText;
      String sortKey;

      if (isAllDay) {
        final utcStart = DateTime.fromMillisecondsSinceEpoch(beginMs, isUtc: true);
        final utcEnd = DateTime.fromMillisecondsSinceEpoch(endMs, isUtc: true);
        final evStartDate = DateTime(utcStart.year, utcStart.month, utcStart.day);
        final evEndDate = DateTime(utcEnd.year, utcEnd.month, utcEnd.day);
        matchesDay = _isSameDay(evStartDate, target) ||
            (!dayStart.isBefore(evStartDate) && dayStart.isBefore(evEndDate));
        zeitText = '${_s.t('Ganztägig', 'All day')} • $calName';
        sortKey = '00:00';
      } else {
        final localStart = DateTime.fromMillisecondsSinceEpoch(beginMs).toLocal();
        final localEnd = DateTime.fromMillisecondsSinceEpoch(endMs).toLocal();
        matchesDay = _isSameDay(localStart, target) ||
            (localStart.isBefore(dayEnd) && localEnd.isAfter(dayStart));
        final hh = localStart.hour.toString().padLeft(2, '0');
        final mm = localStart.minute.toString().padLeft(2, '0');
        zeitText = '$hh:$mm • $calName';
        sortKey = '$hh:$mm';
      }

      if (!matchesDay) continue;

      result.add({
        'id': null,
        'titel': title,
        'person': calName,
        'zeit': zeitText,
        'sortKey': sortKey,
        'farbe': const Color(0xFFD9EDE4),
        'punkt': const Color(0xFF2E8B57),
        'isCloud': false,
        'isTask': false,
        'erledigt': false,
      });
    }

    final todayIso = _formatDateIso(DateTime.now());
    for (final chore in _rawChores) {
      final bool isDueThisDay = chore.nextDueAt == targetIso;
      final bool isOverdueToday = targetIso == todayIso && chore.nextDueAt.compareTo(todayIso) < 0;
      if (isDueThisDay || isOverdueToday) {
        final baseColor = _colorForPerson(chore.person);
        final statusText = isOverdueToday
            ? _s.t('Überfällig', 'Overdue')
            : _s.t('Putzplan', 'Cleaning');
        final roomPart = chore.raum.trim().isNotEmpty ? ' • ${chore.raum}' : '';
        result.add({
          'id': chore.id,
          'titel': '🧹 ${chore.titel}',
          'datum': chore.nextDueAt,
          'rawTime': statusText,
          'person': chore.person,
          'zeit': '$statusText • ${chore.person}$roomPart',
          'sortKey': '23:59',
          'farbe': isOverdueToday ? const Color(0xFFFFECE9) : Colors.white,
          'punkt': isOverdueToday ? const Color(0xFFE56B55) : baseColor,
          'isCloud': true,
          'isTask': true,
          'isChore': true,
          'choreItem': chore,
          'erledigt': false,
        });
      }
    }

    result.sort((a, b) => (a['sortKey'] as String).compareTo(b['sortKey'] as String));
    return result;
  }

  void _openTerminDialog({Map<String, dynamic>? existing}) {
    final bool isEdit = existing != null;
    final titelController = TextEditingController(text: isEdit ? (existing['titel'] ?? '').toString() : '');
    final zeitController = TextEditingController(
      text: isEdit ? (existing['rawTime'] ?? '17:00').toString() : '17:00',
    );

    DateTime dialogDate = _selectedDate;
    if (isEdit && existing['datum'] != null) {
      final parsed = DateTime.tryParse(existing['datum'].toString());
      if (parsed != null) dialogDate = parsed;
    }

    bool isTaskMode = isEdit ? (existing['isTask'] == true) : false;
    bool enablePushNotification = true;
    bool enableSystemAlarm = false;
    String selectedPerson = isEdit
        ? (existing['person'] ?? widget.meinName).toString()
        : widget.meinName;
    if (!_members.any((m) => m.name == selectedPerson) && _members.isNotEmpty) {
      selectedPerson = _members.first.name;
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFFF6F4EE),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text(
            isEdit
                ? (isTaskMode
                    ? _s.t('Aufgabe bearbeiten', 'Edit Task')
                    : _s.t('Termin bearbeiten', 'Edit Event'))
                : (isTaskMode
                    ? _s.t('Aufgabe am ${_s.formatDayMonth(dialogDate)}', 'Task on ${_s.formatDayMonth(dialogDate)}')
                    : _s.t('Termin am ${_s.formatDayMonth(dialogDate)}', 'Event on ${_s.formatDayMonth(dialogDate)}')),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isEdit) ...[
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(14)),
                    child: Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              setDialogState(() {
                                isTaskMode = false;
                                if (zeitController.text == '08:00') zeitController.text = '17:00';
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: !isTaskMode ? const Color(0xFFF3D078) : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                _s.t('Termin', 'Event'),
                                style: TextStyle(fontWeight: !isTaskMode ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              setDialogState(() {
                                isTaskMode = true;
                                if (zeitController.text == '17:00') zeitController.text = '08:00';
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: isTaskMode ? const Color(0xFFF3D078) : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                _s.t('Aufgabe / Erinnerung', 'Task / Reminder'),
                                style: TextStyle(fontWeight: isTaskMode ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: titelController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: isTaskMode
                        ? _s.t('z. B. Werkstatt anrufen', 'e.g. Call repair shop')
                        : _s.t('Titel (z. B. Kinderarzt)', 'Title (e.g. Pediatrician)'),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: dialogDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035),
                    );
                    if (picked != null) {
                      setDialogState(() => dialogDate = picked);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _s.formatDayMonthYear(dialogDate),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                        const Icon(Icons.calendar_today_rounded, size: 18, color: Colors.black54),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: zeitController,
                  decoration: InputDecoration(
                    hintText: _s.t('Uhrzeit (z. B. 08:00)', 'Time (e.g. 08:00)'),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                if (isTaskMode) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: const Color(0xFFE56B55),
                          secondary: const Icon(Icons.notifications_active_outlined, size: 20, color: Color(0xFFE56B55)),
                          title: Text(
                            _s.t('Push-Benachrichtigung', 'Push notification'),
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            _s.t('Erinnert dich pünktlich zur Uhrzeit', 'Notifies you on time'),
                            style: const TextStyle(fontSize: 11),
                          ),
                          value: enablePushNotification,
                          onChanged: (v) => setDialogState(() => enablePushNotification = v),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: const Color(0xFFE56B55),
                          secondary: const Icon(Icons.alarm_rounded, size: 20, color: Color(0xFF1E222B)),
                          title: Text(
                            _s.t('System-Wecker aktivieren', 'Set system alarm'),
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            _s.t('Stellt zusätzlich einen Wecker in der Uhr-App', 'Also sets an alarm in the Clock app'),
                            style: const TextStyle(fontSize: 11),
                          ),
                          value: enableSystemAlarm,
                          onChanged: (v) => setDialogState(() => enableSystemAlarm = v),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_members.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    _s.t('Für wen?', 'For whom?'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _members.map((m) {
                      final active = selectedPerson == m.name;
                      return ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: m.color, radius: 6),
                        label: Text(m.name),
                        selected: active,
                        selectedColor: m.color.withOpacity(0.25),
                        onSelected: (_) => setDialogState(() => selectedPerson = m.name),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(_s.t('Abbrechen', 'Cancel'))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
              onPressed: () async {
                if (titelController.text.trim().isEmpty) return;
                Navigator.pop(ctx);

                final titel = titelController.text.trim();
                final datumIso = _formatDateIso(dialogDate);
                final uhrzeit = zeitController.text.trim().isEmpty
                    ? _s.t('Ganztägig', 'All day')
                    : zeitController.text.trim();
                final activePin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);

                dynamic itemId = isEdit ? existing['id'] : null;
                String? notifErr;
                String? alarmErr;

                await SupabaseAuthGate.ensureSignedIn();

                if (isEdit) {
                  if (isTaskMode) {
                    await FamilyTasksStore.updateTask(
                      familieCode: widget.familieCode,
                      id: itemId,
                      titel: titel,
                      datumIso: datumIso,
                      uhrzeit: uhrzeit,
                      person: selectedPerson,
                    );
                    await ReminderNotificationHelper.cancelReminderNotification(itemId);
                    if (enablePushNotification && existing['erledigt'] != true) {
                      notifErr = await ReminderNotificationHelper.scheduleReminderNotification(
                        taskId: itemId,
                        titel: titel,
                        datumIso: datumIso,
                        uhrzeit: uhrzeit,
                        person: selectedPerson,
                        isEn: _isEn,
                      );
                    }
                  } else {
                    final encTitel = await FamilyCrypto.encryptText(titel, widget.familieCode, activePin);
                    final encPerson = await FamilyCrypto.encryptText(selectedPerson, widget.familieCode, activePin);
                    await _supabase.from('familien_termine').update({
                      'titel': encTitel,
                      'datum': datumIso,
                      'uhrzeit': uhrzeit,
                      'person': encPerson,
                    }).eq('id', itemId);
                  }
                } else {
                  if (isTaskMode) {
                    itemId = await FamilyTasksStore.addTask(
                      familieCode: widget.familieCode,
                      titel: titel,
                      datumIso: datumIso,
                      uhrzeit: uhrzeit,
                      person: selectedPerson,
                    );
                    if (enablePushNotification) {
                      notifErr = await ReminderNotificationHelper.scheduleReminderNotification(
                        taskId: itemId,
                        titel: titel,
                        datumIso: datumIso,
                        uhrzeit: uhrzeit,
                        person: selectedPerson,
                        isEn: _isEn,
                      );
                    }
                  } else {
                    final encTitel = await FamilyCrypto.encryptText(titel, widget.familieCode, activePin);
                    final encPerson = await FamilyCrypto.encryptText(selectedPerson, widget.familieCode, activePin);
                    final inserted = await _supabase
                        .from('familien_termine')
                        .insert({
                          'familie_code': widget.familieCode,
                          'titel': encTitel,
                          'datum': datumIso,
                          'uhrzeit': uhrzeit,
                          'person': encPerson,
                        })
                        .select()
                        .maybeSingle();
                    itemId = inserted?['id'];
                  }
                }

                if (isTaskMode && enableSystemAlarm) {
                  alarmErr = await ReminderNotificationHelper.setSystemAlarm(
                    titel: titel,
                    datumIso: datumIso,
                    uhrzeit: uhrzeit,
                    person: selectedPerson,
                    isEn: _isEn,
                  );
                }

                String? gcalErr;
                if (widget.syncGoogleCalendar && itemId != null) {
                  if (isEdit) {
                    await SystemCalendarHelper.deleteExportedTermin(itemId);
                  }
                  gcalErr = await SystemCalendarHelper.exportTerminToGoogleCalendar(
                    cloudId: itemId,
                    titel: titel,
                    datumIso: datumIso,
                    uhrzeit: uhrzeit,
                    person: selectedPerson,
                    targetCalendarId: widget.targetCalendarId,
                    isEn: _isEn,
                    isTask: isTaskMode,
                  );
                }

                await _refreshAll();
                if (mounted) {
                  final firstErr = notifErr ?? alarmErr ?? gcalErr;
                  if (firstErr != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFFE56B55),
                        content: Text('${_s.t('Hinweis', 'Note')}: $firstErr'),
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF1E222B),
                        content: Text(
                          isEdit
                              ? _s.t('Änderungen gespeichert', 'Changes saved')
                              : _s.t('Gespeichert', 'Saved'),
                        ),
                      ),
                    );
                  }
                }
              },
              child: Text(_s.t('Speichern', 'Save'), style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleTaskItem(Map<String, dynamic> item) async {
    HapticFeedback.selectionClick();
    final bool nextDone = !(item['erledigt'] == true);
    final dynamic taskId = item['id'];

    setState(() {
      item['erledigt'] = nextDone;
      for (final row in _rawTaskRows) {
        if ('${row['id']}' == '$taskId' || FamilyTasksStore.buildFallbackKey(row) == '$taskId') {
          row['erledigt'] = nextDone;
        }
      }
    });

    await FamilyTasksStore.toggleTask(
      familieCode: widget.familieCode,
      id: taskId,
      erledigt: nextDone,
    );

    if (nextDone) {
      await ReminderNotificationHelper.cancelReminderNotification(taskId);
    }
  }

  Widget _buildEventCard(Map<String, dynamic> item) {
    final bool isTask = item['isTask'] == true;
    final bool isDone = item['erledigt'] == true;
    final Color accentColor = item['punkt'] as Color;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: item['farbe'],
        borderRadius: BorderRadius.circular(16),
        border: isTask ? Border(left: BorderSide(color: accentColor, width: 4)) : null,
      ),
      child: Row(
        children: [
          if (isTask)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (item['isChore'] == true && item['choreItem'] is ChoreItem) {
                  _completeChoreFromCalendar(item['choreItem'] as ChoreItem);
                } else {
                  _toggleTaskItem(item);
                }
              },
              child: Padding(
                padding: const EdgeInsets.only(right: 10, top: 4, bottom: 4),
                child: Icon(
                  isDone ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 24,
                  color: isDone ? Colors.black38 : accentColor,
                ),
              ),
            )
          else ...[
            Container(width: 9, height: 9, decoration: BoxDecoration(color: accentColor, shape: BoxShape.circle)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: (item['isCloud'] == true && item['isChore'] != true) ? () => _openTerminDialog(existing: item) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item['titel'],
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      decoration: isDone ? TextDecoration.lineThrough : null,
                      color: isDone ? Colors.black38 : Colors.black87,
                    ),
                  ),
                  Text(item['zeit'], style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
            ),
          ),
          if (item['isCloud'] == true && item['isChore'] != true) ...[
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.black45),
              onPressed: () => _openTerminDialog(existing: item),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 19, color: Colors.black45),
              onPressed: () async {
                final id = item['id'];
                if (isTask) {
                  await FamilyTasksStore.deleteTask(familieCode: widget.familieCode, id: id);
                  await ReminderNotificationHelper.cancelReminderNotification(id);
                } else {
                  await SupabaseAuthGate.ensureSignedIn();
                  await _supabase.from('familien_termine').delete().eq('id', id);
                }
                await SystemCalendarHelper.deleteExportedTermin(id);
                await _refreshAll();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMonatView() {
    final daysInMonth = DateUtils.getDaysInMonth(_selectedDate.year, _selectedDate.month);
    final firstWeekdayOffset = DateTime(_selectedDate.year, _selectedDate.month, 1).weekday - 1;
    final totalCells = firstWeekdayOffset + daysInMonth;
    final rowCount = (totalCells / 7).ceil();
    final paddedCells = rowCount * 7;
    final tagesTermine = _eventsForDay(_selectedDate);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v > 180 && !_isMonthExpanded) {
          HapticFeedback.selectionClick();
          setState(() => _isMonthExpanded = true);
        } else if (v < -180 && _isMonthExpanded) {
          HapticFeedback.selectionClick();
          setState(() => _isMonthExpanded = false);
        }
      },
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -250) {
          setState(() => _selectedDate = DateTime(_selectedDate.year, _selectedDate.month + 1, 1));
          _refreshAll();
        } else if (v > 250) {
          setState(() => _selectedDate = DateTime(_selectedDate.year, _selectedDate.month - 1, 1));
          _refreshAll();
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.chevron_left_rounded, size: 24),
                    onPressed: () {
                      setState(() => _selectedDate = DateTime(_selectedDate.year, _selectedDate.month - 1, 1));
                      _refreshAll();
                    },
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${_s.monate[_selectedDate.month - 1]} ${_selectedDate.year}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.chevron_right_rounded, size: 24),
                    onPressed: () {
                      setState(() => _selectedDate = DateTime(_selectedDate.year, _selectedDate.month + 1, 1));
                      _refreshAll();
                    },
                  ),
                ],
              ),
              Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _isMonthExpanded = !_isMonthExpanded);
                    },
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _isMonthExpanded ? const Color(0xFFF3D078) : const Color(0xFFEBE8DF),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isMonthExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                            size: 14,
                            color: Colors.black87,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            _isMonthExpanded ? _s.t('Liste', 'List') : _s.t('Vollbild', 'Expand'),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      setState(() => _selectedDate = DateTime.now());
                      _refreshAll();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(14)),
                      child: Text(_s.t('Heute', 'Today'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: _s.wochentageKurz
                .map((wt) => Expanded(
                      child: Center(
                        child: Text(wt, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black45)),
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 4),
          if (_isMonthExpanded)
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final cellWidth = constraints.maxWidth / 7;
                  final cellHeight = (constraints.maxHeight - 24) / rowCount;
                  final aspect = (cellWidth / cellHeight).clamp(0.45, 2.0);
                  final maxBadges = cellHeight > 95 ? 4 : (cellHeight > 72 ? 3 : 2);

                  return Column(
                    children: [
                      Expanded(
                        child: GridView.builder(
                          padding: EdgeInsets.zero,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 7,
                            childAspectRatio: aspect,
                          ),
                          itemCount: paddedCells,
                          itemBuilder: (context, index) {
                            if (index < firstWeekdayOffset || index >= totalCells) {
                              return Container(
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.black.withOpacity(0.05), width: 0.5),
                                ),
                              );
                            }
                            final day = index - firstWeekdayOffset + 1;
                            final cellDate = DateTime(_selectedDate.year, _selectedDate.month, day);
                            final isSelected = day == _selectedDate.day;
                            final isToday = _isSameDay(cellDate, DateTime.now());
                            final dayEvents = _eventsForDay(cellDate);

                            return GestureDetector(
                              onTap: () {
                                setState(() {
                                  _selectedDate = cellDate;
                                  _isMonthExpanded = false;
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(2, 3, 2, 2),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? const Color(0xFFF3D078).withOpacity(0.28)
                                      : Colors.white.withOpacity(0.65),
                                  border: Border.all(
                                    color: isSelected
                                        ? const Color(0xFFE56B55)
                                        : Colors.black.withOpacity(0.07),
                                    width: isSelected ? 1.2 : 0.5,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Center(
                                      child: Container(
                                        width: 20,
                                        height: 20,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: isToday ? const Color(0xFFE56B55) : Colors.transparent,
                                          shape: BoxShape.circle,
                                        ),
                                        child: Text(
                                          '$day',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: (isToday || isSelected) ? FontWeight.w800 : FontWeight.w600,
                                            color: isToday ? Colors.white : Colors.black87,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    ...dayEvents.take(maxBadges).map((ev) {
                                      final Color dotColor = ev['punkt'] as Color;
                                      final String rawTitle = (ev['titel'] ?? '').toString();
                                      return Container(
                                        margin: const EdgeInsets.only(bottom: 2),
                                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: dotColor.withOpacity(0.22),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border(
                                            left: BorderSide(color: dotColor, width: 2.5),
                                          ),
                                        ),
                                        child: Text(
                                          rawTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 9.5,
                                            height: 1.15,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF1E222B),
                                          ),
                                        ),
                                      );
                                    }),
                                    if (dayEvents.length > maxBadges)
                                      Text(
                                        '+${dayEvents.length - maxBadges} ${_s.t('mehr', 'more')}',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 8.5,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.black54,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 32,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.black26,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _s.t('Nach oben wischen oder Tag tippen für Liste', 'Swipe up or tap a day for list view'),
                              style: const TextStyle(fontSize: 10.5, color: Colors.black45, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            )
          else ...[
            GridView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                childAspectRatio: 1.28,
              ),
              itemCount: totalCells,
              itemBuilder: (context, index) {
                if (index < firstWeekdayOffset) return const SizedBox.shrink();
                final day = index - firstWeekdayOffset + 1;
                final cellDate = DateTime(_selectedDate.year, _selectedDate.month, day);
                final isSelected = day == _selectedDate.day;
                final isToday = _isSameDay(cellDate, DateTime.now());
                final dayEvents = _eventsForDay(cellDate);

                return GestureDetector(
                  onTap: () => setState(() => _selectedDate = cellDate),
                  child: Container(
                    margin: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFFE56B55)
                          : (isToday ? const Color(0xFFEBE8DF) : Colors.transparent),
                      shape: BoxShape.circle,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 13,
                            color: isSelected ? Colors.white : Colors.black87,
                            fontWeight: (isSelected || isToday) ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                        if (dayEvents.isNotEmpty)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: dayEvents
                                .take(3)
                                .map((ev) => Container(
                                      margin: const EdgeInsets.only(top: 2, left: 1, right: 1),
                                      width: 4,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: isSelected ? Colors.white : (ev['punkt'] as Color),
                                        shape: BoxShape.circle,
                                      ),
                                    ))
                                .toList(),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                decoration: BoxDecoration(
                  color: const Color(0xFFFCFBF8),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 12,
                      offset: const Offset(0, -3),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _isMonthExpanded = true);
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 8),
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.black26,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _s.t(
                            'EINTRÄGE AM ${_s.formatDayMonthYear(_selectedDate)}',
                            'ENTRIES ON ${_s.formatDayMonthYear(_selectedDate)}',
                          ),
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black54),
                        ),
                        Flexible(
                          child: Text(
                            _debugText,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, color: Colors.black45),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: _isLoading && tagesTermine.isEmpty
                          ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                          : tagesTermine.isEmpty
                              ? Center(
                                  child: Text(
                                    _s.t('Keine Termine oder Aufgaben an diesem Tag.', 'No events or tasks on this day.'),
                                    style: const TextStyle(color: Colors.black45, fontSize: 13),
                                  ),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.only(bottom: 72),
                                  itemCount: tagesTermine.length,
                                  itemBuilder: (context, idx) => _buildEventCard(tagesTermine[idx]),
                                ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  int? _parseMinutesFromSortKey(String sortKey) {
    if (!sortKey.contains(':') || sortKey == '00:00') return null;
    final parts = sortKey.split(':');
    final h = int.tryParse(parts[0].trim());
    final m = int.tryParse(parts[1].trim());
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  Widget _buildWocheView() {
    final weekStart = _startOfWeek(_selectedDate);
    final weekEnd = weekStart.add(const Duration(days: 6));
    final weekDays = List.generate(7, (i) => weekStart.add(Duration(days: i)));
    final daysWithEvents = weekDays.where((d) => _eventsForDay(d).isNotEmpty).toList();

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v > 180 && !_isWeekExpanded) {
          HapticFeedback.selectionClick();
          setState(() => _isWeekExpanded = true);
        } else if (v < -180 && _isWeekExpanded) {
          HapticFeedback.selectionClick();
          setState(() => _isWeekExpanded = false);
        }
      },
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -250) {
          setState(() => _selectedDate = _selectedDate.add(const Duration(days: 7)));
          _refreshAll();
        } else if (v > 250) {
          setState(() => _selectedDate = _selectedDate.subtract(const Duration(days: 7)));
          _refreshAll();
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.chevron_left_rounded, size: 24),
                    onPressed: () {
                      setState(() => _selectedDate = _selectedDate.subtract(const Duration(days: 7)));
                      _refreshAll();
                    },
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${_s.formatDayMonth(weekStart)} – ${_s.formatDayMonthYear(weekEnd)}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.chevron_right_rounded, size: 24),
                    onPressed: () {
                      setState(() => _selectedDate = _selectedDate.add(const Duration(days: 7)));
                      _refreshAll();
                    },
                  ),
                ],
              ),
              Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _isWeekExpanded = !_isWeekExpanded);
                    },
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _isWeekExpanded ? const Color(0xFFF3D078) : const Color(0xFFEBE8DF),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isWeekExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                            size: 14,
                            color: Colors.black87,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            _isWeekExpanded ? _s.t('Liste', 'List') : _s.t('Vollbild', 'Expand'),
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      setState(() => _selectedDate = DateTime.now());
                      _refreshAll();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(14)),
                      child: Text(_s.t('Heute', 'Today'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_isWeekExpanded)
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const double timeAxisWidth = 34.0;
                  const int startHour = 7;
                  const int endHour = 22;
                  const int totalHours = endHour - startHour;

                  final allDayByDay = weekDays.map((d) {
                    return _eventsForDay(d)
                        .where((ev) => _parseMinutesFromSortKey((ev['sortKey'] ?? '').toString()) == null)
                        .toList();
                  }).toList();

                  final timedByDay = weekDays.map((d) {
                    return _eventsForDay(d)
                        .where((ev) => _parseMinutesFromSortKey((ev['sortKey'] ?? '').toString()) != null)
                        .toList();
                  }).toList();

                  final int maxAllDayCount = allDayByDay.fold<int>(0, (prev, list) => max(prev, list.length));
                  final double allDayRowHeight = maxAllDayCount > 0 ? min(54.0, maxAllDayCount * 22.0 + 6.0) : 0.0;

                  return Column(
                    children: [
                      Row(
                        children: [
                          const SizedBox(width: timeAxisWidth),
                          ...weekDays.map((day) {
                            final isSelected = _isSameDay(day, _selectedDate);
                            final isToday = _isSameDay(day, DateTime.now());
                            return Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selectedDate = day;
                                    _isWeekExpanded = false;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? const Color(0xFFE56B55).withOpacity(0.10)
                                        : Colors.transparent,
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                                  ),
                                  child: Column(
                                    children: [
                                      Text(
                                        _s.wochentageKurz[day.weekday - 1],
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold,
                                          color: (isSelected || isToday) ? const Color(0xFFE56B55) : Colors.black45,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Container(
                                        width: 24,
                                        height: 24,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? const Color(0xFFE56B55)
                                              : (isToday ? const Color(0xFFF3D078) : Colors.transparent),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Text(
                                          '${day.day}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: isSelected ? Colors.white : Colors.black87,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                      if (allDayRowHeight > 0)
                        Container(
                          height: allDayRowHeight,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.55),
                            border: Border(
                              top: BorderSide(color: Colors.black.withOpacity(0.06)),
                              bottom: BorderSide(color: Colors.black.withOpacity(0.08)),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: timeAxisWidth,
                                child: Center(
                                  child: Text(
                                    _s.t('Tag', 'All'),
                                    style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Colors.black38),
                                  ),
                                ),
                              ),
                              ...List.generate(7, (i) {
                                final isSelected = _isSameDay(weekDays[i], _selectedDate);
                                final items = allDayByDay[i];
                                return Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: isSelected ? const Color(0xFFE56B55).withOpacity(0.08) : null,
                                      border: Border(
                                        left: BorderSide(color: Colors.black.withOpacity(0.05), width: 0.5),
                                      ),
                                    ),
                                    child: SingleChildScrollView(
                                      physics: const NeverScrollableScrollPhysics(),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: items.map((ev) {
                                          final Color dotColor = ev['punkt'] as Color;
                                          return Container(
                                            margin: const EdgeInsets.only(bottom: 2),
                                            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: dotColor.withOpacity(0.22),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              (ev['titel'] ?? '').toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF1E222B),
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, gridConstraints) {
                            final double gridHeight = gridConstraints.maxHeight;
                            final double hourHeight = gridHeight / totalHours;

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: timeAxisWidth,
                                  child: Stack(
                                    children: [8, 12, 16, 20].map((h) {
                                      final topY = (h - startHour) * hourHeight - 6;
                                      return Positioned(
                                        top: topY.clamp(0.0, gridHeight - 14),
                                        left: 0,
                                        right: 4,
                                        child: Text(
                                          '${h.toString().padLeft(2, '0')}:00',
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.black45,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                                Expanded(
                                  child: Stack(
                                    children: [
                                      ...List.generate(totalHours, (idx) {
                                        final hour = startHour + idx;
                                        final isMajor = hour % 4 == 0;
                                        return Positioned(
                                          top: idx * hourHeight,
                                          left: 0,
                                          right: 0,
                                          child: Container(
                                            height: 0.7,
                                            color: Colors.black.withOpacity(isMajor ? 0.09 : 0.04),
                                          ),
                                        );
                                      }),
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: List.generate(7, (dayIdx) {
                                          final day = weekDays[dayIdx];
                                          final isSelected = _isSameDay(day, _selectedDate);
                                          final events = timedByDay[dayIdx];

                                          double lastBottom = -10.0;
                                          const double cardHeight = 46.0;

                                          return Expanded(
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () {
                                                setState(() {
                                                  _selectedDate = day;
                                                  _isWeekExpanded = false;
                                                });
                                              },
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  color: isSelected
                                                      ? const Color(0xFFE56B55).withOpacity(0.08)
                                                      : Colors.white.withOpacity(0.45),
                                                  border: Border(
                                                    left: BorderSide(
                                                      color: Colors.black.withOpacity(0.05),
                                                      width: 0.5,
                                                    ),
                                                  ),
                                                ),
                                                child: Stack(
                                                  clipBehavior: Clip.none,
                                                  children: events.map((ev) {
                                                    final Color dotColor = ev['punkt'] as Color;
                                                    final String sortKey = (ev['sortKey'] ?? '').toString();
                                                    final String rawTitle = (ev['titel'] ?? '').toString();
                                                    final int mins = _parseMinutesFromSortKey(sortKey) ?? (startHour * 60);
                                                    final double clampedHours =
                                                        ((mins / 60.0) - startHour).clamp(0.0, totalHours - 1.2);

                                                    double topPos = clampedHours * hourHeight;
                                                    if (topPos < lastBottom + 2) {
                                                      topPos = lastBottom + 2;
                                                    }
                                                    topPos = topPos.clamp(0.0, max(0.0, gridHeight - cardHeight));
                                                    lastBottom = topPos + cardHeight;

                                                    return Positioned(
                                                      top: topPos,
                                                      left: 2,
                                                      right: 2,
                                                      height: cardHeight,
                                                      child: Container(
                                                        padding: const EdgeInsets.all(3),
                                                        decoration: BoxDecoration(
                                                          color: dotColor.withOpacity(0.20),
                                                          borderRadius: BorderRadius.circular(7),
                                                          border: Border.all(
                                                            color: dotColor.withOpacity(0.35),
                                                            width: 0.6,
                                                          ),
                                                        ),
                                                        child: Column(
                                                          crossAxisAlignment: CrossAxisAlignment.start,
                                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                          children: [
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                                                              decoration: BoxDecoration(
                                                                color: dotColor,
                                                                borderRadius: BorderRadius.circular(4),
                                                              ),
                                                              child: Text(
                                                                sortKey,
                                                                style: const TextStyle(
                                                                  fontSize: 8,
                                                                  fontWeight: FontWeight.w800,
                                                                  color: Colors.white,
                                                                  height: 1.0,
                                                                ),
                                                              ),
                                                            ),
                                                            Text(
                                                              rawTitle,
                                                              maxLines: 2,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: const TextStyle(
                                                                fontSize: 9,
                                                                height: 1.08,
                                                                fontWeight: FontWeight.w700,
                                                                color: Color(0xFF1E222B),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    );
                                                  }).toList(),
                                                ),
                                              ),
                                            ),
                                          );
                                        }),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 32,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.black26,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _s.t('Woche im Detail • Tag tippen für Liste', 'Week in detail • Tap day for list'),
                              style: const TextStyle(fontSize: 10.5, color: Colors.black45, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            )
          else ...[
            Row(
              children: weekDays.map((day) {
                final isSelected = _isSameDay(day, _selectedDate);
                final isToday = _isSameDay(day, DateTime.now());
                final count = _eventsForDay(day).length;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedDate = day),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0xFFE56B55)
                            : (isToday ? const Color(0xFFF3D078).withOpacity(0.45) : Colors.white),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          Text(
                            _s.wochentageKurz[day.weekday - 1],
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isSelected ? Colors.white70 : Colors.black45,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${day.day}',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: isSelected ? Colors.white : Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: count > 0 ? (isSelected ? Colors.white : const Color(0xFFE56B55)) : Colors.transparent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _isWeekExpanded = true);
              },
              child: Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.black26,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
            Text(
              _s.t('ALLE EINTRÄGE DIESER WOCHE', 'ALL ENTRIES THIS WEEK'),
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: daysWithEvents.isEmpty
                  ? Center(
                      child: Text(
                        _s.t('Keine Termine oder Aufgaben in dieser Woche.', 'No events or tasks this week.'),
                        style: const TextStyle(color: Colors.black45, fontSize: 13),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 64),
                      itemCount: daysWithEvents.length,
                      itemBuilder: (context, idx) {
                        final day = daysWithEvents[idx];
                        final evs = _eventsForDay(day);
                        final isToday = _isSameDay(day, DateTime.now());
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 6),
                              child: Text(
                                '${_s.wochentageLang[day.weekday - 1]}, ${_s.formatDayMonth(day)}${isToday ? _s.t(' (Heute)', ' (Today)') : ''}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: isToday ? const Color(0xFFE56B55) : const Color(0xFF1E222B),
                                ),
                              ),
                            ),
                            ...evs.map(_buildEventCard),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAgendaView() {
    final startDay = _dateOnly(_selectedDate);
    final upcomingDays = List.generate(30, (i) => startDay.add(Duration(days: i)))
        .where((d) => _eventsForDay(d).isNotEmpty)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _s.t('Nächste 30 Tage ab ${_s.formatDayMonth(startDay)}', 'Next 30 days from ${_s.formatDayMonth(startDay)}'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            GestureDetector(
              onTap: () {
                setState(() => _selectedDate = DateTime.now());
                _refreshAll();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(14)),
                child: Text(_s.t('Ab Heute', 'From today'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: upcomingDays.isEmpty
              ? Center(
                  child: Text(
                    _s.t(
                      'Keine anstehenden Einträge in den nächsten 30 Tagen.',
                      'No upcoming entries in the next 30 days.',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.black45, fontSize: 13),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 64),
                  itemCount: upcomingDays.length,
                  itemBuilder: (context, idx) {
                    final day = upcomingDays[idx];
                    final evs = _eventsForDay(day);
                    final isToday = _isSameDay(day, DateTime.now());
                    final isTomorrow = _isSameDay(day, DateTime.now().add(const Duration(days: 1)));

                    String label = '${_s.wochentageLang[day.weekday - 1]}, ${day.day}. ${_s.monate[day.month - 1]}';
                    if (isToday) label = '${_s.t('Heute', 'Today')} • $label';
                    if (isTomorrow) label = '${_s.t('Morgen', 'Tomorrow')} • $label';

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: isToday ? const Color(0xFFE56B55) : const Color(0xFFEBE8DF),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: isToday ? Colors.white : const Color(0xFF1E222B),
                              ),
                            ),
                          ),
                        ),
                        ...evs.map(_buildEventCard),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewLabels = [_s.t('Monat', 'Month'), _s.t('Woche', 'Week'), 'Agenda'];

    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text.rich(
                    TextSpan(
                      text: _s.t('Kalender', 'Calendar'),
                      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B)),
                      children: const [
                        TextSpan(text: '.', style: TextStyle(color: Color(0xFFE56B55))),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      if (widget.aiActive)
                        Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0xFFF3D078), borderRadius: BorderRadius.circular(12)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_awesome, size: 12, color: Colors.black87),
                              const SizedBox(width: 3),
                              Text(_s.t('KI', 'AI'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(12)),
                        child: Text(widget.familieCode, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 22),
                        onPressed: _refreshAll,
                      ),
                      IconButton(
                        icon: const Icon(Icons.settings_outlined, size: 22),
                        onPressed: widget.onOpenSettings,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(25)),
                child: Row(
                  children: List.generate(3, (idx) {
                    final active = _viewIndex == idx;
                    return Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _viewIndex = idx),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: active ? const Color(0xFFF3D078) : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          alignment: Alignment.center,
                          child: Text(viewLabels[idx], style: TextStyle(fontWeight: active ? FontWeight.bold : FontWeight.w500)),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: _viewIndex == 0
                    ? _buildMonatView()
                    : _viewIndex == 1
                        ? _buildWocheView()
                        : _buildAgendaView(),
              ),
            ],
          ),
        ),
        if (widget.aiActive)
          Positioned(
            right: 20,
            bottom: 20,
            child: GestureDetector(
              onTap: () => _openTerminDialog(),
              child: Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: Color(0xFFF3D078),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x221E222B),
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.add, size: 22, color: Colors.black87),
              ),
            ),
          ),
      ],
    );
  }
}

// ==================== EINKAUF SCREEN (E2EE + DE/EN) ====================
class EinkaufScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final String lang;
  final bool aiActive;
  final VoidCallback onOpenSettings;

  const EinkaufScreen({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.lang,
    required this.aiActive,
    required this.onOpenSettings,
  });

  @override
  State<EinkaufScreen> createState() => EinkaufScreenState();
}

class EinkaufScreenState extends State<EinkaufScreen> {
  final TextEditingController _itemController = TextEditingController();
  final FocusNode _itemFocusNode = FocusNode();

  void triggerQuickAdd() {
    if (_itemController.text.trim().isNotEmpty) {
      _addItem();
    } else {
      _itemFocusNode.requestFocus();
    }
  }

  final _supabase = Supabase.instance.client;
  String _selectedKategorieDb = 'Alle';
  List<Map<String, dynamic>> _items = [];
  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorText;

  bool get _isEn => widget.lang == 'en';
  AppStrings get _s => AppStrings(_isEn);

  @override
  void dispose() {
    _itemController.dispose();
    _itemFocusNode.dispose();
    super.dispose();
  }

  String _katDisplay(String dbKey) {
    switch (dbKey) {
      case 'Alle':
        return _s.t('Alle', 'All');
      case 'Supermarkt':
        return _s.t('Supermarkt', 'Supermarket');
      case 'Drogerie':
        return _s.t('Drogerie', 'Drugstore');
      case 'Bäcker':
        return _s.t('Bäcker', 'Bakery');
      default:
        return dbKey;
    }
  }

  @override
  void initState() {
    super.initState();
    _fetchItems();
  }

  Future<void> _fetchItems() async {
    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final pin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);
      final response = await _supabase
          .from('einkaufsliste')
          .select()
          .eq('familie_code', widget.familieCode)
          .order('erstellt_am', ascending: false);

      final List<Map<String, dynamic>> decrypted = [];
      for (final rawRow in (response as List)) {
        final row = Map<String, dynamic>.from(rawRow as Map);
        row['name'] = await FamilyCrypto.decryptText((row['name'] ?? '').toString(), widget.familieCode, pin);
        row['info'] = await FamilyCrypto.decryptText((row['info'] ?? '').toString(), widget.familieCode, pin);
        decrypted.add(row);
      }

      if (mounted) {
        setState(() {
          _items = decrypted;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = '${_s.t('Verbindungsfehler', 'Connection error')}: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _addItem() async {
    final text = _itemController.text.trim();
    if (text.isEmpty || _isSaving) return;
    _itemController.clear();
    setState(() => _isSaving = true);

    try {
      await SupabaseAuthGate.ensureSignedIn();
      final pin = await FamilySettingsStore.loadFamilyPin(widget.familieCode);
      final encName = await FamilyCrypto.encryptText(text, widget.familieCode, pin);
      final encInfo = await FamilyCrypto.encryptText(
        _s.t('von ${widget.meinName}', 'by ${widget.meinName}'),
        widget.familieCode,
        pin,
      );

      await _supabase.from('einkaufsliste').insert({
        'familie_code': widget.familieCode,
        'name': encName,
        'info': encInfo,
        'kategorie': _selectedKategorieDb == 'Alle' ? 'Supermarkt' : _selectedKategorieDb,
        'erledigt': false,
      });
      await _fetchItems();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${_s.t('Fehler beim Speichern', 'Save error')}: $e'), backgroundColor: const Color(0xFFE56B55)),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _toggleItem(Map<String, dynamic> item) async {
    final bool newState = !(item['erledigt'] == true);
    setState(() {
      item['erledigt'] = newState;
    });
    try {
      await SupabaseAuthGate.ensureSignedIn();
      await _supabase.from('einkaufsliste').update({'erledigt': newState}).eq('id', item['id']);
    } catch (_) {
      await _fetchItems();
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    setState(() {
      _items.removeWhere((i) => i['id'] == item['id']);
    });
    try {
      await SupabaseAuthGate.ensureSignedIn();
      await _supabase.from('einkaufsliste').delete().eq('id', item['id']);
    } catch (_) {
      await _fetchItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _selectedKategorieDb == 'Alle'
        ? _items
        : _items.where((i) => i['kategorie'] == _selectedKategorieDb).toList();
    final openCount = _items.where((i) => i['erledigt'] == false).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text.rich(
                TextSpan(
                  text: _s.t('Einkauf', 'Shopping'),
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B)),
                  children: const [
                    TextSpan(text: '.', style: TextStyle(color: Color(0xFF2E8B57))),
                  ],
                ),
              ),
              Row(
                children: [
                  if (widget.aiActive)
                    Container(
                      margin: const EdgeInsets.only(right: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: const Color(0xFFF3D078), borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.auto_awesome, size: 12, color: Colors.black87),
                          const SizedBox(width: 3),
                          Text(_s.t('KI', 'AI'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 22),
                    onPressed: _fetchItems,
                  ),
                  IconButton(
                    icon: const Icon(Icons.settings_outlined, size: 22),
                    onPressed: widget.onOpenSettings,
                  ),
                ],
              ),
            ],
          ),
          Text(
            _s.t('$openCount Artikel offen • Code: ${widget.familieCode}', '$openCount items open • Code: ${widget.familieCode}'),
            style: const TextStyle(color: Colors.black54, fontSize: 13),
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['Alle', 'Supermarkt', 'Drogerie', 'Bäcker'].map((katDb) {
                final active = _selectedKategorieDb == katDb;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(_katDisplay(katDb)),
                    selected: active,
                    selectedColor: const Color(0xFFE5DFD3),
                    backgroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    onSelected: (_) => setState(() => _selectedKategorieDb = katDb),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                : _errorText != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_errorText!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFE56B55))),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: _fetchItems, child: Text(_s.t('Erneut versuchen', 'Try again'))),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _fetchItems,
                        child: filtered.isEmpty
                            ? ListView(
                                children: [
                                  const SizedBox(height: 120),
                                  Center(
                                    child: Text(
                                      _s.t(
                                        'Noch keine Artikel auf der Liste.\nFüge unten den ersten Artikel hinzu!',
                                        'No items on the list yet.\nAdd your first item below!',
                                      ),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.black45),
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                itemCount: filtered.length,
                                itemBuilder: (context, index) {
                                  final item = filtered[index];
                                  final isDone = item['erledigt'] == true;
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                                    child: Row(
                                      children: [
                                        GestureDetector(
                                          onTap: () => _toggleItem(item),
                                          child: Icon(
                                            isDone ? Icons.check_circle : Icons.radio_button_unchecked,
                                            color: isDone ? Colors.brown.shade300 : Colors.black45,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item['name'] ?? '',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  decoration: isDone ? TextDecoration.lineThrough : null,
                                                  color: isDone ? Colors.black38 : Colors.black87,
                                                ),
                                              ),
                                              if ((item['info'] ?? '').toString().isNotEmpty)
                                                Text(item['info'], style: const TextStyle(fontSize: 11, color: Colors.black45)),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.delete_outline, size: 20, color: Colors.black38),
                                          onPressed: () => _deleteItem(item),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _itemController,
                    focusNode: _itemFocusNode,
                    onSubmitted: (_) => _addItem(),
                    decoration: InputDecoration(
                      hintText: _s.t('Etwas hinzufügen...', 'Add an item...'),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: _addItem,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: const BoxDecoration(color: Color(0xFFF3D078), shape: BoxShape.circle),
                    child: _isSaving
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black87))
                        : const Icon(Icons.add, size: 20, color: Colors.black87),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== FAMILIEN-NOTIZEN SPEICHER (E2EE + CLOUD + LOKALER FALLBACK) ====================
class FamilyNotesStore {
  static const String listPrefix = '[LIST]';
  static String _cacheKey(String familieCode) => 'family_notes_cache_v1_$familieCode';

  static bool isListContent(String rawInhalt) => rawInhalt.startsWith(listPrefix);

  static List<String> parseListItems(String rawInhalt) {
    final body = isListContent(rawInhalt) ? rawInhalt.substring(listPrefix.length) : rawInhalt;
    return body
        .split('\n')
        .map((line) => line.replaceFirst(RegExp(r'^\s*[-•*]\s*'), '').trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  static String encodeContent({required String rawText, required bool isList}) {
    final trimmed = rawText.trim();
    if (!isList) {
      return isListContent(trimmed) ? trimmed.substring(listPrefix.length).trim() : trimmed;
    }
    final items = parseListItems(trimmed);
    return '$listPrefix${items.join('\n')}';
  }

  static Future<List<Map<String, dynamic>>> loadNotes(String familieCode) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final response = await Supabase.instance.client
          .from('familien_notizen')
          .select()
          .eq('familie_code', familieCode)
          .order('erstellt_am', ascending: false);

      final List<Map<String, dynamic>> decrypted = [];
      for (final rawRow in (response as List)) {
        final row = Map<String, dynamic>.from(rawRow as Map);
        row['titel'] = await FamilyCrypto.decryptText((row['titel'] ?? '').toString(), familieCode, pin);
        row['inhalt'] = await FamilyCrypto.decryptText((row['inhalt'] ?? '').toString(), familieCode, pin);
        row['autor'] = await FamilyCrypto.decryptText((row['autor'] ?? '').toString(), familieCode, pin);
        decrypted.add(row);
      }

      await prefs.setString(_cacheKey(familieCode), jsonEncode(decrypted));
      return decrypted;
    } catch (_) {
      final raw = prefs.getString(_cacheKey(familieCode));
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw) as List<dynamic>;
          return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        } catch (_) {}
      }
      return [];
    }
  }

  static Future<String?> addNote({
    required String familieCode,
    required String titel,
    required String inhalt,
    required String autor,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    final nowIso = DateTime.now().toUtc().toIso8601String();

    try {
      await SupabaseAuthGate.ensureSignedIn();
      final encTitel = await FamilyCrypto.encryptText(titel, familieCode, pin);
      final encInhalt = await FamilyCrypto.encryptText(inhalt, familieCode, pin);
      final encAutor = await FamilyCrypto.encryptText(autor, familieCode, pin);

      await Supabase.instance.client.from('familien_notizen').insert({
        'familie_code': familieCode,
        'titel': encTitel,
        'inhalt': encInhalt,
        'autor': encAutor,
        'erstellt_am': nowIso,
      });
      return null;
    } catch (e) {
      final current = await loadNotes(familieCode);
      current.insert(0, {
        'id': 'local_${DateTime.now().millisecondsSinceEpoch}',
        'familie_code': familieCode,
        'titel': titel,
        'inhalt': inhalt,
        'autor': autor,
        'erstellt_am': nowIso,
      });
      await prefs.setString(_cacheKey(familieCode), jsonEncode(current));
      return e.toString();
    }
  }

  static Future<String?> updateNote({
    required String familieCode,
    required dynamic id,
    required String titel,
    required String inhalt,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    final idStr = '$id';
    String? cloudError;
    if (!idStr.startsWith('local_') && id != null) {
      try {
        await SupabaseAuthGate.ensureSignedIn();
        final encTitel = await FamilyCrypto.encryptText(titel, familieCode, pin);
        final encInhalt = await FamilyCrypto.encryptText(inhalt, familieCode, pin);
        await Supabase.instance.client.from('familien_notizen').update({
          'titel': encTitel,
          'inhalt': encInhalt,
        }).eq('id', id);
      } catch (e) {
        cloudError = e.toString();
      }
    } else {
      cloudError = 'Nur lokal gespeichert (keine Cloud-ID)';
    }

    final current = await loadNotes(familieCode);
    for (final n in current) {
      if ('${n['id']}' == idStr) {
        n['titel'] = titel;
        n['inhalt'] = inhalt;
      }
    }
    await prefs.setString(_cacheKey(familieCode), jsonEncode(current));
    return cloudError;
  }

  static Future<String?> appendToNote({
    required String familieCode,
    required Map<String, dynamic> note,
    required String addition,
    bool forceList = false,
  }) async {
    final cleanAddition = addition.trim();
    if (cleanAddition.isEmpty) return null;

    final existingRaw = (note['inhalt'] ?? '').toString();
    final existingTitle = (note['titel'] ?? '').toString();
    final bool treatAsList = isListContent(existingRaw) || forceList;

    String updatedInhalt;
    if (treatAsList) {
      final existingItems = parseListItems(existingRaw);
      final newItems = parseListItems(cleanAddition);
      for (final item in newItems) {
        if (!existingItems.any((e) => e.toLowerCase() == item.toLowerCase())) {
          existingItems.add(item);
        }
      }
      updatedInhalt = '$listPrefix${existingItems.join('\n')}';
    } else {
      final cleanExisting = existingRaw.trim();
      updatedInhalt = cleanExisting.isEmpty ? cleanAddition : '$cleanExisting\n$cleanAddition';
    }

    return updateNote(
      familieCode: familieCode,
      id: note['id'],
      titel: existingTitle,
      inhalt: updatedInhalt,
    );
  }

  static Future<String?> deleteNote({
    required String familieCode,
    required dynamic id,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final idStr = '$id';
    String? cloudError;
    if (!idStr.startsWith('local_') && id != null) {
      try {
        await SupabaseAuthGate.ensureSignedIn();
        await Supabase.instance.client.from('familien_notizen').delete().eq('id', id);
      } catch (e) {
        cloudError = e.toString();
      }
    }
    final current = await loadNotes(familieCode);
    current.removeWhere((n) => '${n['id']}' == idStr);
    await prefs.setString(_cacheKey(familieCode), jsonEncode(current));
    return cloudError;
  }
}

// ==================== PUTZPLAN-MODELL & SPEICHER (E2EE + ROTATION + CLOUD) ====================
class ChoreItem {
  final String id;
  final String titel;
  final String raum;
  final String person;
  final List<String> rotation; // Optionale Liste für automatischen Wechsel
  final String cycleType;      // 'daily' | 'weekly' | 'interval_days' | 'monthly'
  final int cycleInterval;
  final int? cycleWeekday;     // 1 = Mo ... 7 = So (nur bei 'weekly')
  final String? lastDoneAt;    // YYYY-MM-DD
  final String nextDueAt;      // YYYY-MM-DD

  const ChoreItem({
    required this.id,
    required this.titel,
    this.raum = '',
    required this.person,
    this.rotation = const [],
    required this.cycleType,
    this.cycleInterval = 1,
    this.cycleWeekday,
    this.lastDoneAt,
    required this.nextDueAt,
  });

  static String formatIso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static DateTime calculateNextDueDate({
    required String cycleType,
    required int interval,
    int? weekday,
    DateTime? fromDate,
  }) {
    final base = fromDate ?? DateTime.now();
    var next = DateTime(base.year, base.month, base.day);
    final safeInterval = interval < 1 ? 1 : interval;

    switch (cycleType) {
      case 'daily':
      case 'interval_days':
        next = next.add(Duration(days: safeInterval));
        break;
      case 'weekly':
        next = next.add(Duration(days: 7 * safeInterval));
        if (weekday != null && weekday >= 1 && weekday <= 7) {
          final diff = (weekday - next.weekday + 7) % 7;
          next = next.add(Duration(days: diff));
        }
        break;
      case 'monthly':
        next = DateTime(next.year, next.month + safeInterval, next.day);
        break;
      default:
        next = next.add(Duration(days: 7 * safeInterval));
    }
    return next;
  }

  static DateTime calculateInitialDueDate({
    required String cycleType,
    required int interval,
    int? weekday,
  }) {
    final now = DateTime.now();
    var d = DateTime(now.year, now.month, now.day);
    if (cycleType == 'weekly' && weekday != null && weekday >= 1 && weekday <= 7) {
      final diff = (weekday - d.weekday + 7) % 7;
      d = d.add(Duration(days: diff));
    }
    return d;
  }

  ChoreItem markCompleted() {
    final today = DateTime.now();
    final todayIso = formatIso(today);

    String nextPerson = person;
    if (rotation.length > 1) {
      final idx = rotation.indexWhere((n) => n.toLowerCase() == person.toLowerCase());
      final nextIdx = idx == -1 ? 0 : (idx + 1) % rotation.length;
      nextPerson = rotation[nextIdx];
    }

    final nextDate = calculateNextDueDate(
      cycleType: cycleType,
      interval: cycleInterval,
      weekday: cycleWeekday,
      fromDate: today,
    );

    return ChoreItem(
      id: id,
      titel: titel,
      raum: raum,
      person: nextPerson,
      rotation: rotation,
      cycleType: cycleType,
      cycleInterval: cycleInterval,
      cycleWeekday: cycleWeekday,
      lastDoneAt: todayIso,
      nextDueAt: formatIso(nextDate),
    );
  }

  String? get nextPersonInRotation {
    if (rotation.length <= 1) return null;
    final idx = rotation.indexWhere((n) => n.toLowerCase() == person.toLowerCase());
    final nextIdx = idx == -1 ? 0 : (idx + 1) % rotation.length;
    return rotation[nextIdx];
  }

  ChoreItem skipCurrentPerson() {
    final nextPerson = nextPersonInRotation ?? person;
    return ChoreItem(
      id: id,
      titel: titel,
      raum: raum,
      person: nextPerson,
      rotation: rotation,
      cycleType: cycleType,
      cycleInterval: cycleInterval,
      cycleWeekday: cycleWeekday,
      lastDoneAt: lastDoneAt,
      nextDueAt: nextDueAt,
    );
  }

  Map<String, dynamic> toLocalJson() => {
        'id': id,
        'titel': titel,
        'raum': raum,
        'person': person,
        'rotation': rotation,
        'cycle_type': cycleType,
        'cycle_interval': cycleInterval,
        'cycle_weekday': cycleWeekday,
        'last_done_at': lastDoneAt,
        'next_due_at': nextDueAt,
      };

  factory ChoreItem.fromLocalJson(Map<String, dynamic> m) => ChoreItem(
        id: (m['id'] ?? '').toString(),
        titel: (m['titel'] ?? '').toString(),
        raum: (m['raum'] ?? '').toString(),
        person: (m['person'] ?? '').toString(),
        rotation: (m['rotation'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        cycleType: (m['cycle_type'] ?? 'weekly').toString(),
        cycleInterval: (m['cycle_interval'] as num?)?.toInt() ?? 1,
        cycleWeekday: (m['cycle_weekday'] as num?)?.toInt(),
        lastDoneAt: m['last_done_at']?.toString(),
        nextDueAt: (m['next_due_at'] ?? ChoreItem.formatIso(DateTime.now())).toString(),
      );
}

class FamilyChoresStore {
  static String _cacheKey(String familieCode) => 'family_chores_cache_v1_$familieCode';

  static Future<List<ChoreItem>> loadChores(String familieCode) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);

    try {
      await SupabaseAuthGate.ensureSignedIn();
      final response = await Supabase.instance.client
          .from('familien_putzplan')
          .select()
          .eq('familie_code', familieCode)
          .order('next_due_at', ascending: true);

      final List<ChoreItem> result = [];
      for (final raw in (response as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final decTitel = await FamilyCrypto.decryptText((row['titel'] ?? '').toString(), familieCode, pin);
        final decRaum = await FamilyCrypto.decryptText((row['raum'] ?? '').toString(), familieCode, pin);
        final decPerson = await FamilyCrypto.decryptText((row['person'] ?? '').toString(), familieCode, pin);

        final List<String> decRotation = [];
        if (row['rotation'] is List) {
          for (final encName in (row['rotation'] as List)) {
            final name = await FamilyCrypto.decryptText(encName.toString(), familieCode, pin);
            if (name.trim().isNotEmpty) decRotation.add(name);
          }
        }

        result.add(ChoreItem(
          id: (row['id'] ?? '').toString(),
          titel: decTitel,
          raum: decRaum,
          person: decPerson,
          rotation: decRotation,
          cycleType: (row['cycle_type'] ?? 'weekly').toString(),
          cycleInterval: (row['cycle_interval'] as num?)?.toInt() ?? 1,
          cycleWeekday: (row['cycle_weekday'] as num?)?.toInt(),
          lastDoneAt: row['last_done_at']?.toString(),
          nextDueAt: (row['next_due_at'] ?? ChoreItem.formatIso(DateTime.now())).toString(),
        ));
      }

      await prefs.setString(_cacheKey(familieCode), jsonEncode(result.map((c) => c.toLocalJson()).toList()));
      return result;
    } catch (_) {
      final raw = prefs.getString(_cacheKey(familieCode));
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw) as List<dynamic>;
          return decoded
              .map((e) => ChoreItem.fromLocalJson(Map<String, dynamic>.from(e as Map)))
              .toList();
        } catch (_) {}
      }
      return [];
    }
  }

  static Future<String?> saveChore({
    required String familieCode,
    required ChoreItem chore,
    bool isNew = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final encTitel = await FamilyCrypto.encryptText(chore.titel, familieCode, pin);
      final encRaum = await FamilyCrypto.encryptText(chore.raum, familieCode, pin);
      final encPerson = await FamilyCrypto.encryptText(chore.person, familieCode, pin);

      final List<String> encRotation = [];
      for (final name in chore.rotation) {
        encRotation.add(await FamilyCrypto.encryptText(name, familieCode, pin));
      }

      final payload = {
        'familie_code': familieCode,
        'titel': encTitel,
        'raum': encRaum,
        'person': encPerson,
        'rotation': encRotation,
        'cycle_type': chore.cycleType,
        'cycle_interval': chore.cycleInterval,
        'cycle_weekday': chore.cycleWeekday,
        'last_done_at': chore.lastDoneAt,
        'next_due_at': chore.nextDueAt,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      String finalId = chore.id;
      if (isNew || chore.id.startsWith('local_')) {
        final inserted = await Supabase.instance.client
            .from('familien_putzplan')
            .insert(payload)
            .select()
            .maybeSingle();
        if (inserted != null && inserted['id'] != null) {
          finalId = inserted['id'].toString();
        }
      } else {
        await Supabase.instance.client.from('familien_putzplan').update(payload).eq('id', chore.id);
      }
      await ReminderNotificationHelper.cancelReminderNotification('chore_$finalId');
      await ReminderNotificationHelper.scheduleReminderNotification(
        taskId: 'chore_$finalId',
        titel: '🧹 ${chore.titel}',
        datumIso: chore.nextDueAt,
        uhrzeit: '08:00',
        person: chore.person,
      );
      return null;
    } catch (e) {
      final list = await _loadLocalCacheOnly(familieCode);
      if (isNew) {
        list.add(ChoreItem(
          id: 'local_${DateTime.now().millisecondsSinceEpoch}',
          titel: chore.titel,
          raum: chore.raum,
          person: chore.person,
          rotation: chore.rotation,
          cycleType: chore.cycleType,
          cycleInterval: chore.cycleInterval,
          cycleWeekday: chore.cycleWeekday,
          lastDoneAt: chore.lastDoneAt,
          nextDueAt: chore.nextDueAt,
        ));
      } else {
        final idx = list.indexWhere((c) => c.id == chore.id);
        if (idx != -1) list[idx] = chore;
      }
      await prefs.setString(_cacheKey(familieCode), jsonEncode(list.map((c) => c.toLocalJson()).toList()));
      return e.toString();
    }
  }

  static Future<String?> deleteChore({
    required String familieCode,
    required String id,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    String? err;
    if (!id.startsWith('local_')) {
      try {
        await SupabaseAuthGate.ensureSignedIn();
        await Supabase.instance.client.from('familien_putzplan').delete().eq('id', id);
      } catch (e) {
        err = e.toString();
      }
    }
    await ReminderNotificationHelper.cancelReminderNotification('chore_$id');
    final list = await _loadLocalCacheOnly(familieCode);
    list.removeWhere((c) => c.id == id);
    await prefs.setString(_cacheKey(familieCode), jsonEncode(list.map((c) => c.toLocalJson()).toList()));
    return err;
  }

  static Future<List<ChoreItem>> _loadLocalCacheOnly(String familieCode) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey(familieCode));
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        return decoded
            .map((e) => ChoreItem.fromLocalJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {}
    }
    return [];
  }
}


// ==================== PUTZPLAN LOG (OPTION B: SUPABASE putzplan_log + LOKAL) ====================
class ChoreLogEntry {
  final String id;
  final String choreId;
  final String titel;
  final String person;
  final String erledigtAm; // YYYY-MM-DD

  const ChoreLogEntry({
    required this.id,
    required this.choreId,
    required this.titel,
    required this.person,
    required this.erledigtAm,
  });

  Map<String, dynamic> toLocalJson() => {
        'id': id,
        'chore_id': choreId,
        'titel': titel,
        'person': person,
        'erledigt_am': erledigtAm,
      };

  factory ChoreLogEntry.fromLocalJson(Map<String, dynamic> m) => ChoreLogEntry(
        id: (m['id'] ?? '').toString(),
        choreId: (m['chore_id'] ?? '').toString(),
        titel: (m['titel'] ?? '').toString(),
        person: (m['person'] ?? '').toString(),
        erledigtAm: (m['erledigt_am'] ?? ChoreItem.formatIso(DateTime.now())).toString(),
      );
}

extension FamilyChoresLogExt on FamilyChoresStore {
  static String _logCacheKey(String familieCode) => 'family_chores_log_v1_$familieCode';

  static Future<List<ChoreLogEntry>> loadLogs(String familieCode) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final response = await Supabase.instance.client
          .from('putzplan_log')
          .select()
          .eq('familie_code', familieCode)
          .order('erledigt_am', ascending: false);

      final List<ChoreLogEntry> result = [];
      for (final raw in (response as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final decTitel = await FamilyCrypto.decryptText((row['titel'] ?? '').toString(), familieCode, pin);
        final decPerson = await FamilyCrypto.decryptText((row['person'] ?? '').toString(), familieCode, pin);
        result.add(ChoreLogEntry(
          id: (row['id'] ?? '').toString(),
          choreId: (row['chore_id'] ?? '').toString(),
          titel: decTitel,
          person: decPerson,
          erledigtAm: (row['erledigt_am'] ?? '').toString(),
        ));
      }
      await prefs.setString(_logCacheKey(familieCode), jsonEncode(result.map((e) => e.toLocalJson()).toList()));
      return result;
    } catch (_) {
      final raw = prefs.getString(_logCacheKey(familieCode));
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw) as List<dynamic>;
          return decoded
              .map((e) => ChoreLogEntry.fromLocalJson(Map<String, dynamic>.from(e as Map)))
              .toList();
        } catch (_) {}
      }
      return [];
    }
  }

  static Future<String?> addLogEntry({
    required String familieCode,
    required String choreId,
    required String titel,
    required String person,
    required String erledigtAm,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final pin = await FamilySettingsStore.loadFamilyPin(familieCode);
    try {
      await SupabaseAuthGate.ensureSignedIn();
      final encTitel = await FamilyCrypto.encryptText(titel, familieCode, pin);
      final encPerson = await FamilyCrypto.encryptText(person, familieCode, pin);
      final inserted = await Supabase.instance.client
          .from('putzplan_log')
          .insert({
            'familie_code': familieCode,
            'chore_id': choreId,
            'titel': encTitel,
            'person': encPerson,
            'erledigt_am': erledigtAm,
          })
          .select()
          .maybeSingle();
      return inserted?['id']?.toString();
    } catch (_) {
      final localId = 'log_${DateTime.now().millisecondsSinceEpoch}';
      final raw = prefs.getString(_logCacheKey(familieCode));
      List<ChoreLogEntry> list = [];
      if (raw != null && raw.isNotEmpty) {
        try {
          list = (jsonDecode(raw) as List<dynamic>)
              .map((e) => ChoreLogEntry.fromLocalJson(Map<String, dynamic>.from(e as Map)))
              .toList();
        } catch (_) {}
      }
      list.insert(0, ChoreLogEntry(
        id: localId,
        choreId: choreId,
        titel: titel,
        person: person,
        erledigtAm: erledigtAm,
      ));
      await prefs.setString(_logCacheKey(familieCode), jsonEncode(list.map((e) => e.toLocalJson()).toList()));
      return localId;
    }
  }

  static Future<void> deleteLogEntry({
    required String familieCode,
    required String logId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (!logId.startsWith('log_')) {
      try {
        await SupabaseAuthGate.ensureSignedIn();
        await Supabase.instance.client.from('putzplan_log').delete().eq('id', logId);
      } catch (_) {}
    }
    final raw = prefs.getString(_logCacheKey(familieCode));
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = (jsonDecode(raw) as List<dynamic>)
            .map((e) => ChoreLogEntry.fromLocalJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        list.removeWhere((e) => e.id == logId);
        await prefs.setString(_logCacheKey(familieCode), jsonEncode(list.map((e) => e.toLocalJson()).toList()));
      } catch (_) {}
    }
  }
}

// ==================== NOTIZEN SCREEN (REIN FÜR NOTIZEN) ====================
class NotizenScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final String lang;
  final bool aiActive;
  final List<FamilyMember> familyMembers;
  final VoidCallback onOpenSettings;

  const NotizenScreen({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.lang,
    required this.aiActive,
    required this.familyMembers,
    required this.onOpenSettings,
  });

  @override
  State<NotizenScreen> createState() => NotizenScreenState();
}

class NotizenScreenState extends State<NotizenScreen> {
  void openNewNoteEditor() => _openNoteEditor();

  List<Map<String, dynamic>> _notes = [];
  bool _isLoading = true;

  bool get _isEn => widget.lang == 'en';
  AppStrings get _s => AppStrings(_isEn);

  @override
  void initState() {
    super.initState();
    _fetchAll();
  }

  Future<void> _fetchAll() async {
    setState(() => _isLoading = true);
    final notes = await FamilyNotesStore.loadNotes(widget.familieCode);
    if (mounted) {
      setState(() {
        _notes = notes;
        _isLoading = false;
      });
    }
  }

  void _openNoteEditor({Map<String, dynamic>? existing}) {
    final isEdit = existing != null;
    final rawInhalt = existing?['inhalt']?.toString() ?? '';
    bool isListMode = isEdit ? FamilyNotesStore.isListContent(rawInhalt) : false;

    final titelCtrl = TextEditingController(text: existing?['titel']?.toString() ?? '');
    final inhaltCtrl = TextEditingController(
      text: isListMode
          ? FamilyNotesStore.parseListItems(rawInhalt).join('\n')
          : rawInhalt,
    );
    final newPointCtrl = TextEditingController();
    final List<String> listItems = isListMode ? FamilyNotesStore.parseListItems(rawInhalt) : [];

    void addBulletPoint(StateSetter setDialogState) {
      final val = newPointCtrl.text.trim();
      if (val.isEmpty) return;
      setDialogState(() {
        listItems.add(val);
        newPointCtrl.clear();
      });
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFFF6F4EE),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text(
            isEdit
                ? _s.t('Notiz bearbeiten', 'Edit Note')
                : _s.t('Neue Familiennotiz', 'New Family Note'),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(14)),
                    child: Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              if (!isListMode) return;
                              setDialogState(() {
                                if (newPointCtrl.text.trim().isNotEmpty) {
                                  listItems.add(newPointCtrl.text.trim());
                                  newPointCtrl.clear();
                                }
                                inhaltCtrl.text = listItems.join('\n');
                                isListMode = false;
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: !isListMode ? const Color(0xFFF3D078) : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.notes_rounded, size: 16, color: Colors.black87),
                                  const SizedBox(width: 5),
                                  Text(
                                    _s.t('Freitext', 'Free text'),
                                    style: TextStyle(fontWeight: !isListMode ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: () {
                              if (isListMode) return;
                              setDialogState(() {
                                listItems
                                  ..clear()
                                  ..addAll(FamilyNotesStore.parseListItems(inhaltCtrl.text));
                                isListMode = true;
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: isListMode ? const Color(0xFFF3D078) : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.format_list_bulleted_rounded, size: 16, color: Colors.black87),
                                  const SizedBox(width: 5),
                                  Text(
                                    _s.t('Listenpunkte', 'Bullet list'),
                                    style: TextStyle(fontWeight: isListMode ? FontWeight.bold : FontWeight.w500, fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titelCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: _s.t('Titel (z. B. Familienfilme)', 'Title (e.g. Family Movies)'),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (!isListMode)
                    TextField(
                      controller: inhaltCtrl,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: _s.t('Notiz / Ideen', 'Note / Ideas'),
                        alignLabelWithHint: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                      ),
                    )
                  else ...[
                    if (listItems.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          _s.t('Noch keine Punkte – füge unten den ersten hinzu:', 'No bullet points yet – add one below:'),
                          style: const TextStyle(fontSize: 12, color: Colors.black45),
                        ),
                      )
                    else
                      ...listItems.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final text = entry.value;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.circle, size: 7, color: Color(0xFFE56B55)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  text,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                                ),
                              ),
                              GestureDetector(
                                onTap: () => setDialogState(() => listItems.removeAt(idx)),
                                child: const Icon(Icons.close, size: 17, color: Colors.black38),
                              ),
                            ],
                          ),
                        );
                      }),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: newPointCtrl,
                            textCapitalization: TextCapitalization.sentences,
                            onSubmitted: (_) => addBulletPoint(setDialogState),
                            decoration: InputDecoration(
                              hintText: _s.t('Neuer Punkt...', 'New item...'),
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          style: IconButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
                          icon: const Icon(Icons.add, size: 20, color: Colors.black87),
                          onPressed: () => addBulletPoint(setDialogState),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_s.t('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.black54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF3D078),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                final t = titelCtrl.text.trim();
                String finalInhalt;
                if (isListMode) {
                  if (newPointCtrl.text.trim().isNotEmpty) {
                    listItems.add(newPointCtrl.text.trim());
                  }
                  if (t.isEmpty && listItems.isEmpty) return;
                  finalInhalt = FamilyNotesStore.encodeContent(
                    rawText: listItems.join('\n'),
                    isList: true,
                  );
                } else {
                  final i = inhaltCtrl.text.trim();
                  if (t.isEmpty && i.isEmpty) return;
                  finalInhalt = FamilyNotesStore.encodeContent(rawText: i, isList: false);
                }

                Navigator.pop(ctx);
                String? err;
                if (isEdit) {
                  err = await FamilyNotesStore.updateNote(
                    familieCode: widget.familieCode,
                    id: existing['id'],
                    titel: t.isEmpty ? _s.t('Notiz', 'Note') : t,
                    inhalt: finalInhalt,
                  );
                } else {
                  err = await FamilyNotesStore.addNote(
                    familieCode: widget.familieCode,
                    titel: t.isEmpty ? _s.t('Notiz', 'Note') : t,
                    inhalt: finalInhalt,
                    autor: widget.meinName,
                  );
                }
                await _fetchAll();
                if (mounted && err != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: const Color(0xFFE56B55),
                      content: Text(_s.t('Lokal gespeichert (Cloud-Fehler: $err)', 'Saved locally (Cloud error: $err)')),
                    ),
                  );
                }
              },
              child: Text(_s.t('Speichern', 'Save'), style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotesList() {
    if (_notes.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 100),
          Center(
            child: Text(
              _s.t(
                'Noch keine Familiennotizen.\nTippe auf + oder nutze das Mikrofon für Ideen!',
                'No family notes yet.\nTap + or use the microphone for ideas!',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black45),
            ),
          ),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 70),
      itemCount: _notes.length,
      itemBuilder: (context, idx) {
        final note = _notes[idx];
        final titel = (note['titel'] ?? '').toString();
        final rawInhalt = (note['inhalt'] ?? '').toString();
        final autor = (note['autor'] ?? '').toString();
        final isList = FamilyNotesStore.isListContent(rawInhalt);
        final bullets = isList ? FamilyNotesStore.parseListItems(rawInhalt) : <String>[];

        return GestureDetector(
          onTap: () => _openNoteEditor(existing: note),
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE5A93C),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        titel,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      icon: const Icon(Icons.delete_outline, size: 19, color: Colors.black38),
                      onPressed: () async {
                        await FamilyNotesStore.deleteNote(
                          familieCode: widget.familieCode,
                          id: note['id'],
                        );
                        await _fetchAll();
                      },
                    ),
                  ],
                ),
                if (isList && bullets.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ...bullets.map((b) => Padding(
                        padding: const EdgeInsets.only(bottom: 4, left: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Icon(Icons.circle, size: 6, color: Color(0xFFE56B55)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                b,
                                style: const TextStyle(fontSize: 14, color: Colors.black87, height: 1.3),
                              ),
                            ),
                          ],
                        ),
                      )),
                ] else if (!isList && rawInhalt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    rawInhalt,
                    style: const TextStyle(fontSize: 14, color: Colors.black87, height: 1.35),
                  ),
                ],
                if (autor.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _s.t('von $autor', 'by $autor'),
                    style: const TextStyle(fontSize: 11, color: Colors.black45),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text.rich(
                    TextSpan(
                      text: _s.t('Notizen', 'Notes'),
                      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B)),
                      children: const [
                        TextSpan(
                          text: '.',
                          style: TextStyle(color: Color(0xFFE5A93C)),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      if (widget.aiActive)
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0xFFF3D078), borderRadius: BorderRadius.circular(12)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_awesome, size: 12, color: Colors.black87),
                              const SizedBox(width: 3),
                              Text(_s.t('KI', 'AI'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 22),
                        onPressed: _fetchAll,
                      ),
                      IconButton(
                        icon: const Icon(Icons.settings_outlined, size: 22),
                        onPressed: widget.onOpenSettings,
                      ),
                    ],
                  ),
                ],
              ),
              Text(
                _s.t(
                  '${_notes.length} Notizen • Code: ${widget.familieCode}',
                  '${_notes.length} notes • Code: ${widget.familieCode}',
                ),
                style: const TextStyle(color: Colors.black54, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                    : RefreshIndicator(
                        onRefresh: _fetchAll,
                        child: _buildNotesList(),
                      ),
              ),
            ],
          ),
        ),
        if (widget.aiActive)
          Positioned(
            right: 20,
            bottom: 20,
            child: GestureDetector(
              onTap: openNewNoteEditor,
              child: Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: Color(0xFFF3D078),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x221E222B),
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.add, size: 22, color: Colors.black87),
              ),
            ),
          ),
      ],
    );
  }
}

// ==================== EIGENER PUTZPLAN SCREEN (AUFGABEN + STATISTIK) ====================
class PutzplanScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final String lang;
  final bool aiActive;
  final List<FamilyMember> familyMembers;
  final VoidCallback onOpenSettings;

  const PutzplanScreen({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.lang,
    required this.aiActive,
    required this.familyMembers,
    required this.onOpenSettings,
  });

  @override
  State<PutzplanScreen> createState() => PutzplanScreenState();
}

class PutzplanScreenState extends State<PutzplanScreen> {
  void openNewChoreEditor() => _openChoreEditor();

  int _subTabIndex = 0; // 0 = Aufgaben, 1 = Statistik
  List<ChoreItem> _chores = [];
  List<ChoreLogEntry> _logs = [];
  String _choreFilter = 'Alle';
  bool _isLoading = true;

  bool get _isEn => widget.lang == 'en';
  AppStrings get _s => AppStrings(_isEn);

  @override
  void initState() {
    super.initState();
    _fetchAll();
  }

  Future<void> _fetchAll() async {
    setState(() => _isLoading = true);
    final results = await Future.wait([
      FamilyChoresStore.loadChores(widget.familieCode),
      FamilyChoresLogExt.loadLogs(widget.familieCode),
    ]);
    if (mounted) {
      setState(() {
        _chores = results[0] as List<ChoreItem>;
        _logs = results[1] as List<ChoreLogEntry>;
        _isLoading = false;
      });
    }
  }

  Color _colorForPerson(String name) {
    final lower = name.trim().toLowerCase();
    for (final m in widget.familyMembers) {
      if (m.name.trim().toLowerCase() == lower) return m.color;
    }
    return const Color(0xFFE5A93C);
  }

  String _cycleLabel(ChoreItem c) {
    switch (c.cycleType) {
      case 'daily':
        return _s.t('Täglich', 'Daily');
      case 'interval_days':
        return _s.t('Alle ${c.cycleInterval} Tage', 'Every ${c.cycleInterval} days');
      case 'monthly':
        return c.cycleInterval == 1
            ? _s.t('Monatlich', 'Monthly')
            : _s.t('Alle ${c.cycleInterval} Monate', 'Every ${c.cycleInterval} months');
      case 'weekly':
      default:
        final wdIdx = ((c.cycleWeekday ?? 7) - 1).clamp(0, 6);
        final wdName = _s.wochentageLang[wdIdx];
        return c.cycleInterval == 1
            ? _s.t('Jeden $wdName', 'Every $wdName')
            : _s.t('Alle ${c.cycleInterval} Wo. ($wdName)', 'Every ${c.cycleInterval} wks ($wdName)');
    }
  }

  Future<void> _completeChore(ChoreItem chore) async {
    HapticFeedback.selectionClick();
    final updated = chore.markCompleted();
    final todayIso = ChoreItem.formatIso(DateTime.now());
    final err = await FamilyChoresStore.saveChore(
      familieCode: widget.familieCode,
      chore: updated,
      isNew: false,
    );
    final createdLogId = await FamilyChoresLogExt.addLogEntry(
      familieCode: widget.familieCode,
      choreId: chore.id,
      titel: chore.titel,
      person: chore.person,
      erledigtAm: todayIso,
    );
    await _fetchAll();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: err == null ? const Color(0xFF1E222B) : const Color(0xFFE56B55),
          content: Text(
            err == null
                ? _s.t(
                    'Erledigt! Nächster Termin: ${updated.nextDueAt} (${updated.person})',
                    'Done! Next due: ${updated.nextDueAt} (${updated.person})',
                  )
                : _s.t('Lokal gespeichert ($err)', 'Saved locally ($err)'),
          ),
          action: SnackBarAction(
            label: _s.t('Rückgängig', 'Undo'),
            textColor: const Color(0xFFF3D078),
            onPressed: () async {
              await FamilyChoresStore.saveChore(
                familieCode: widget.familieCode,
                chore: chore,
                isNew: false,
              );
              if (createdLogId != null && createdLogId.isNotEmpty) {
                await FamilyChoresLogExt.deleteLogEntry(
                  familieCode: widget.familieCode,
                  logId: createdLogId,
                );
              }
              await _fetchAll();
            },
          ),
        ),
      );
    }
  }

  Future<void> _skipChorePerson(ChoreItem chore) async {
    HapticFeedback.selectionClick();
    final updated = chore.skipCurrentPerson();
    await FamilyChoresStore.saveChore(
      familieCode: widget.familieCode,
      chore: updated,
      isNew: false,
    );
    await _fetchAll();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF1E222B),
          content: Text(_s.t(
            'Übersprungen! Jetzt dran: ${updated.person}',
            'Skipped! Now assigned to: ${updated.person}',
          )),
        ),
      );
    }
  }

  void _openChoreEditor({ChoreItem? existing}) {
    final isEdit = existing != null;
    final titelCtrl = TextEditingController(text: existing?.titel ?? '');
    final raumCtrl = TextEditingController(text: existing?.raum ?? '');
    final intervalCtrl = TextEditingController(text: '${existing?.cycleInterval ?? 1}');

    String cycleType = existing?.cycleType ?? 'weekly';
    int selectedWeekday = existing?.cycleWeekday ?? DateTime.sunday;
    DateTime startDate = existing != null
        ? (DateTime.tryParse(existing.nextDueAt) ?? DateTime.now())
        : DateTime.now();
    String selectedPerson = existing?.person ??
        (widget.familyMembers.isNotEmpty ? widget.familyMembers.first.name : widget.meinName);
    final Set<String> rotationSet = existing != null && existing.rotation.isNotEmpty
        ? existing.rotation.toSet()
        : {};
    bool useRotation = rotationSet.length > 1;

    final memberNames = widget.familyMembers.isNotEmpty
        ? widget.familyMembers.map((m) => m.name).toList()
        : [widget.meinName];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFFF6F4EE),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text(
            isEdit
                ? _s.t('Aufgabe bearbeiten', 'Edit Chore')
                : _s.t('Neue Putzaufgabe', 'New Chore'),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: titelCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: _s.t('Aufgabe (z. B. Bad putzen)', 'Task (e.g. Clean bathroom)'),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: raumCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: _s.t('Raum (optional, z. B. Bad)', 'Room (optional, e.g. Bathroom)'),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _s.t('ZYKLUS', 'CYCLE'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ('daily', _s.t('Täglich', 'Daily')),
                      ('weekly', _s.t('Wöchentlich', 'Weekly')),
                      ('interval_days', _s.t('Alle X Tage', 'Every X days')),
                      ('monthly', _s.t('Monatlich', 'Monthly')),
                    ].map((entry) {
                      final active = cycleType == entry.$1;
                      return ChoiceChip(
                        label: Text(entry.$2),
                        selected: active,
                        selectedColor: const Color(0xFFF3D078),
                        backgroundColor: Colors.white,
                        onSelected: (_) => setDialogState(() => cycleType = entry.$1),
                      );
                    }).toList(),
                  ),
                  if (cycleType == 'interval_days' || cycleType == 'weekly' || cycleType == 'monthly') ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          cycleType == 'interval_days'
                              ? _s.t('Alle', 'Every')
                              : _s.t('Intervall', 'Interval'),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 64,
                          child: TextField(
                            controller: intervalCtrl,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          cycleType == 'interval_days'
                              ? _s.t('Tage', 'days')
                              : (cycleType == 'weekly' ? _s.t('Woche(n)', 'week(s)') : _s.t('Monat(e)', 'month(s)')),
                          style: const TextStyle(fontSize: 13, color: Colors.black54),
                        ),
                      ],
                    ),
                  ],
                  if (cycleType == 'weekly') ...[
                    const SizedBox(height: 10),
                    Text(
                      _s.t('Wochentag', 'Weekday'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black54),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: List.generate(7, (idx) {
                        final wd = idx + 1;
                        final active = selectedWeekday == wd;
                        return ChoiceChip(
                          label: Text(_s.wochentageKurz[idx], style: const TextStyle(fontSize: 12)),
                          selected: active,
                          selectedColor: const Color(0xFFE56B55).withOpacity(0.25),
                          backgroundColor: Colors.white,
                          onSelected: (_) => setDialogState(() => selectedWeekday = wd),
                        );
                      }),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    isEdit
                        ? _s.t('NÄCHSTER FÄLLIGKEITSTAG', 'NEXT DUE DATE')
                        : _s.t('START-TAG', 'START DATE'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  GestureDetector(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: startDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) {
                        setDialogState(() => startDate = picked);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _s.formatDayMonthYear(startDate),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                          const Icon(Icons.calendar_today_rounded, size: 18, color: Color(0xFFE56B55)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _s.t('ZUSTÄNDIGE PERSON', 'ASSIGNED PERSON'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: memberNames.map((name) {
                      final active = selectedPerson == name;
                      final col = _colorForPerson(name);
                      return ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: col, radius: 6),
                        label: Text(name),
                        selected: active,
                        selectedColor: col.withOpacity(0.25),
                        backgroundColor: Colors.white,
                        onSelected: (_) => setDialogState(() => selectedPerson = name),
                      );
                    }).toList(),
                  ),
                  if (memberNames.length > 1) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      activeColor: const Color(0xFFE56B55),
                      title: Text(
                        _s.t('Reihum rotieren', 'Rotate automatically'),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        _s.t(
                          'Wechselt nach jedem Abhaken automatisch zur nächsten Person',
                          'Automatically assigns the next person after completion',
                        ),
                        style: const TextStyle(fontSize: 11),
                      ),
                      value: useRotation,
                      onChanged: (v) {
                        setDialogState(() {
                          useRotation = v;
                          if (v && rotationSet.isEmpty) {
                            rotationSet.addAll(memberNames);
                          }
                        });
                      },
                    ),
                    if (useRotation)
                      Wrap(
                        spacing: 6,
                        children: memberNames.map((name) {
                          final active = rotationSet.contains(name);
                          return FilterChip(
                            label: Text(name, style: const TextStyle(fontSize: 12)),
                            selected: active,
                            selectedColor: const Color(0xFFF3D078).withOpacity(0.6),
                            backgroundColor: Colors.white,
                            onSelected: (val) {
                              setDialogState(() {
                                if (val) {
                                  rotationSet.add(name);
                                } else {
                                  rotationSet.remove(name);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_s.t('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.black54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF3D078),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                final title = titelCtrl.text.trim();
                if (title.isEmpty) return;
                final interval = int.tryParse(intervalCtrl.text.trim()) ?? 1;
                final safeInterval = interval < 1 ? 1 : interval;
                final nextDue = ChoreItem.formatIso(
                  DateTime(startDate.year, startDate.month, startDate.day),
                );

                final item = ChoreItem(
                  id: existing?.id ?? 'local_new',
                  titel: title,
                  raum: raumCtrl.text.trim(),
                  person: selectedPerson,
                  rotation: useRotation && rotationSet.length > 1 ? rotationSet.toList() : const [],
                  cycleType: cycleType,
                  cycleInterval: safeInterval,
                  cycleWeekday: cycleType == 'weekly' ? selectedWeekday : null,
                  lastDoneAt: existing?.lastDoneAt,
                  nextDueAt: nextDue,
                );

                Navigator.pop(ctx);
                final err = await FamilyChoresStore.saveChore(
                  familieCode: widget.familieCode,
                  chore: item,
                  isNew: !isEdit,
                );
                await _fetchAll();
                if (mounted && err != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: const Color(0xFFE56B55),
                      content: Text(_s.t('Lokal gespeichert (Cloud-Fehler: $err)', 'Saved locally (Cloud error: $err)')),
                    ),
                  );
                }
              },
              child: Text(_s.t('Speichern', 'Save'), style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChoresView() {
    final todayIso = ChoreItem.formatIso(DateTime.now());
    final filterOptions = <String>[
      'Alle',
      'Überfällig',
      'Heute',
      ...widget.familyMembers.map((m) => m.name),
    ];

    final filtered = _chores.where((c) {
      if (_choreFilter == 'Alle') return true;
      if (_choreFilter == 'Überfällig') return c.nextDueAt.compareTo(todayIso) < 0;
      if (_choreFilter == 'Heute') return c.nextDueAt == todayIso;
      return c.person.toLowerCase() == _choreFilter.toLowerCase();
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: filterOptions.map((opt) {
              final active = _choreFilter == opt;
              String label = opt;
              if (opt == 'Alle') label = _s.t('Alle', 'All');
              if (opt == 'Überfällig') label = _s.t('Überfällig', 'Overdue');
              if (opt == 'Heute') label = _s.t('Heute', 'Today');

              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  selected: active,
                  selectedColor: const Color(0xFFE5DFD3),
                  backgroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  onSelected: (_) => setState(() => _choreFilter = opt),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: filtered.isEmpty
              ? ListView(
                  children: [
                    const SizedBox(height: 80),
                    Center(
                      child: Text(
                        _s.t(
                          'Noch keine Putzaufgaben in dieser Ansicht.\nTippe auf +, um die erste Aufgabe anzulegen!',
                          'No chores in this view yet.\nTap + to create your first task!',
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.black45),
                      ),
                    ),
                  ],
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 70),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final chore = filtered[idx];
                    final isOverdue = chore.nextDueAt.compareTo(todayIso) < 0;
                    final isToday = chore.nextDueAt == todayIso;
                    final Color statusColor = isOverdue
                        ? const Color(0xFFE56B55)
                        : (isToday ? const Color(0xFFE5A93C) : const Color(0xFF2E8B57));
                    final String statusBadge = isOverdue
                        ? _s.t('Überfällig (${chore.nextDueAt})', 'Overdue (${chore.nextDueAt})')
                        : (isToday
                            ? _s.t('Heute fällig', 'Due today')
                            : _s.t('Fällig: ${chore.nextDueAt}', 'Due: ${chore.nextDueAt}'));
                    final personColor = _colorForPerson(chore.person);

                    return GestureDetector(
                      onTap: () => _openChoreEditor(existing: chore),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border(left: BorderSide(color: statusColor, width: 4)),
                        ),
                        child: Row(
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _completeChore(chore),
                              child: Padding(
                                padding: const EdgeInsets.only(right: 12, top: 4, bottom: 4),
                                child: Icon(
                                  Icons.radio_button_unchecked_rounded,
                                  size: 26,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    chore.titel,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(color: personColor, shape: BoxShape.circle),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        chore.nextPersonInRotation != null
                                            ? '${chore.person} (↻ ${chore.nextPersonInRotation})'
                                            : chore.person,
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black87),
                                      ),
                                      if (chore.raum.trim().isNotEmpty) ...[
                                        const Text(' • ', style: TextStyle(fontSize: 12, color: Colors.black38)),
                                        Text(chore.raum, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${_cycleLabel(chore)} • $statusBadge',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: isOverdue || isToday ? FontWeight.w700 : FontWeight.w500,
                                      color: isOverdue ? const Color(0xFFE56B55) : Colors.black54,
                                    ),
                                  ),
                                  if (chore.lastDoneAt != null && chore.lastDoneAt!.isNotEmpty)
                                    Text(
                                      _s.t('Zuletzt: ${chore.lastDoneAt}', 'Last done: ${chore.lastDoneAt}'),
                                      style: const TextStyle(fontSize: 10.5, color: Colors.black38),
                                    ),
                                ],
                              ),
                            ),
                            if (chore.rotation.length > 1)
                              IconButton(
                                tooltip: _s.t('Person überspringen', 'Skip person'),
                                padding: const EdgeInsets.only(right: 6),
                                constraints: const BoxConstraints(),
                                icon: const Icon(Icons.skip_next_rounded, size: 20, color: Colors.black45),
                                onPressed: () => _skipChorePerson(chore),
                              ),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(Icons.delete_outline, size: 19, color: Colors.black38),
                              onPressed: () async {
                                await FamilyChoresStore.deleteChore(
                                  familieCode: widget.familieCode,
                                  id: chore.id,
                                );
                                await _fetchAll();
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildStatsView() {
    final now = DateTime.now();
    final monthPrefix = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final monthLogs = _logs.where((l) => l.erledigtAm.startsWith(monthPrefix)).toList();

    final Map<String, int> counts = {};
    for (final m in widget.familyMembers) {
      counts[m.name] = 0;
    }
    for (final l in monthLogs) {
      final p = l.person.trim().isEmpty ? widget.meinName : l.person.trim();
      counts[p] = (counts[p] ?? 0) + 1;
    }
    final sortedRanking = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final maxCount = sortedRanking.isNotEmpty && sortedRanking.first.value > 0
        ? sortedRanking.first.value
        : 1;

    return ListView(
      padding: const EdgeInsets.only(bottom: 70),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _s.t('DIESER MONAT', 'THIS MONTH'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                  ),
                  Text(
                    _s.t('${monthLogs.length} erledigt', '${monthLogs.length} done'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2E8B57)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ...sortedRanking.map((entry) {
                final personColor = _colorForPerson(entry.key);
                final ratio = entry.value / maxCount;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(color: personColor, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 7),
                              Text(entry.key, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                            ],
                          ),
                          Text(
                            '${entry.value}',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: entry.value == 0 ? 0.0 : ratio.clamp(0.06, 1.0),
                          minHeight: 8,
                          backgroundColor: const Color(0xFFEBE8DF),
                          valueColor: AlwaysStoppedAnimation<Color>(personColor),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          _s.t('LETZTE AKTIVITÄTEN', 'RECENT ACTIVITY'),
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
        ),
        const SizedBox(height: 8),
        if (_logs.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Center(
              child: Text(
                _s.t(
                  'Noch keine erledigten Aufgaben protokolliert.\nHake eine Aufgabe ab, um die Statistik zu starten!',
                  'No completed chores logged yet.\nCheck off a chore to start tracking!',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black45, fontSize: 13),
              ),
            ),
          )
        else
          ..._logs.take(30).map((log) {
            final personColor = _colorForPerson(log.person);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, size: 20, color: Color(0xFF2E8B57)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          log.titel,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(color: personColor, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '${log.person} • ${log.erledigtAm}',
                              style: const TextStyle(fontSize: 11.5, color: Colors.black54),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isStats = _subTabIndex == 1;
    final subtitleText = isStats
        ? _s.t('${_logs.length} Einträge im Verlauf', '${_logs.length} logged completions')
        : _s.t(
            '${_chores.length} Aufgaben • Code: ${widget.familieCode}',
            '${_chores.length} chores • Code: ${widget.familieCode}',
          );

    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text.rich(
                    TextSpan(
                      text: _s.t('Putzplan', 'Chores'),
                      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B)),
                      children: const [
                        TextSpan(
                          text: '.',
                          style: TextStyle(color: Color(0xFF2E8B57)),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      if (widget.aiActive)
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0xFFF3D078), borderRadius: BorderRadius.circular(12)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_awesome, size: 12, color: Colors.black87),
                              const SizedBox(width: 3),
                              Text(_s.t('KI', 'AI'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 22),
                        onPressed: _fetchAll,
                      ),
                      IconButton(
                        icon: const Icon(Icons.settings_outlined, size: 22),
                        onPressed: widget.onOpenSettings,
                      ),
                    ],
                  ),
                ],
              ),
              Text(
                subtitleText,
                style: const TextStyle(color: Colors.black54, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(25)),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _subTabIndex = 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: _subTabIndex == 0 ? const Color(0xFFF3D078) : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            _s.t('Aufgaben', 'Tasks'),
                            style: TextStyle(fontWeight: _subTabIndex == 0 ? FontWeight.bold : FontWeight.w500),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _subTabIndex = 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: _subTabIndex == 1 ? const Color(0xFFF3D078) : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            _s.t('Statistik', 'Stats'),
                            style: TextStyle(fontWeight: _subTabIndex == 1 ? FontWeight.bold : FontWeight.w500),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                    : RefreshIndicator(
                        onRefresh: _fetchAll,
                        child: isStats ? _buildStatsView() : _buildChoresView(),
                      ),
              ),
            ],
          ),
        ),
        if (widget.aiActive)
          Positioned(
            right: 20,
            bottom: 20,
            child: GestureDetector(
              onTap: openNewChoreEditor,
              child: Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: Color(0xFFF3D078),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x221E222B),
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.add, size: 22, color: Colors.black87),
              ),
            ),
          ),
      ],
    );
  }
}
