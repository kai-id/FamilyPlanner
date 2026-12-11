import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String supabaseUrl = 'https://eaqkxdkssjutwdjijget.supabase.co';
const String supabasePublishableKey = 'sb_publishable_182FlPjBMpBtaQpb5T5rYA_jJKsqZd7';

String? startupError;

// ==================== FAMILIENMITGLIEDER & FARBEN ====================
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
  0xFFE56B55, // Koralle
  0xFF2E8B57, // Waldgrün
  0xFF3B82F6, // Blau
  0xFFE5A93C, // Senfgelb
  0xFF8B5CF6, // Violett
  0xFFEC4899, // Pink
  0xFF0D9488, // Türkis
  0xFFEA580C, // Orange
];

class FamilySettingsStore {
  static const _membersKey = 'family_members_v1';
  static const _syncGoogleCalKey = 'sync_google_calendar_enabled';
  static const _targetCalendarIdKey = 'target_google_calendar_id';
  static const _targetCalendarNameKey = 'target_google_calendar_name';

  static Future<List<FamilyMember>> loadMembers({
    required String familieCode,
    required String fallbackCreator,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = '${_membersKey}_$familieCode';

    try {
      final row = await Supabase.instance.client
          .from('familien_einstellungen')
          .select('members')
          .eq('familie_code', familieCode)
          .maybeSingle();

      if (row != null && row['members'] is List) {
        final rawList = row['members'] as List<dynamic>;
        final cloudMembers = rawList
            .map((e) => FamilyMember.fromJson(Map<String, dynamic>.from(e as Map)))
            .where((m) => m.name.trim().isNotEmpty)
            .toList();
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

  static Future<String?> saveMembers({
    required String familieCode,
    required List<FamilyMember> members,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(members.map((m) => m.toJson()).toList());
    await prefs.setString('${_membersKey}_$familieCode', encoded);
    await prefs.setString(_membersKey, encoded);

    try {
      await Supabase.instance.client.from('familien_einstellungen').upsert({
        'familie_code': familieCode,
        'members': members.map((m) => m.toJson()).toList(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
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

  static Future<({List<WritableCalendarInfo> calendars, String? error})> fetchWritableCalendars() async {
    try {
      final rawRes = await _channel.invokeMethod('getCalendars');
      if (rawRes is Map) {
        if (rawRes['error'] != null) {
          return (calendars: <WritableCalendarInfo>[], error: rawRes['error'].toString());
        }
        final rawList = (rawRes['calendars'] as List<dynamic>?) ?? [];
        final list = rawList.map((e) {
          final m = Map<String, dynamic>.from(e as Map);
          return WritableCalendarInfo(
            id: (m['id'] as num?)?.toInt() ?? -1,
            name: (m['name'] ?? 'Kalender').toString(),
            accountName: (m['accountName'] ?? '').toString(),
            accountType: (m['accountType'] ?? '').toString(),
            isPrimary: m['isPrimary'] == true,
          );
        }).where((c) => c.id > 0).toList();
        return (calendars: list, error: null);
      }
      return (calendars: <WritableCalendarInfo>[], error: 'Keine Antwort vom Android-Kalender');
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
  }) async {
    try {
      final parts = datumIso.split('-');
      if (parts.length != 3) return 'Ungültiges Datum';
      final y = int.parse(parts[0]);
      final m = int.parse(parts[1]);
      final d = int.parse(parts[2]);

      final bool isAllDay = uhrzeit.toLowerCase().contains('ganztägig') || !uhrzeit.contains(':');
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
        endMillis = localStart.add(const Duration(hours: 1)).millisecondsSinceEpoch;
      }

      final Map<String, dynamic> args = {
        'title': '$titel ($person)',
        'description': '$_syncTag Geteilter Familientermin für $person',
        'beginMillis': beginMillis,
        'endMillis': endMillis,
        'allDay': isAllDay,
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
      return 'Termin konnte nicht im Android-Kalender angelegt werden.';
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

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Supabase.initialize(
      url: supabaseUrl.trim(),
      anonKey: supabasePublishableKey.trim(),
    );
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
      title: 'Familienplaner',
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
                      'Startfehler bei Supabase:\n\n$startupError',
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
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _familieCode = prefs.getString('familie_code');
      _meinName = prefs.getString('mein_name');
      _loading = false;
    });
  }

  Future<void> _savePrefs(String code, String name) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanCode = code.trim().toUpperCase();
    final cleanName = name.trim();
    await prefs.setString('familie_code', cleanCode);
    await prefs.setString('mein_name', cleanName);

    final existingMembers = await FamilySettingsStore.loadMembers(
      familieCode: cleanCode,
      fallbackCreator: cleanName,
    );
    if (!existingMembers.any((m) => m.name.toLowerCase() == cleanName.toLowerCase())) {
      final colorIdx = existingMembers.length % familyColorPalette.length;
      existingMembers.add(FamilyMember(name: cleanName, colorValue: familyColorPalette[colorIdx]));
      await FamilySettingsStore.saveMembers(familieCode: cleanCode, members: existingMembers);
    }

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
      return SetupScreen(onComplete: _savePrefs);
    }
    return MainNavigation(
      familieCode: _familieCode!,
      meinName: _meinName!,
      onReset: () async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('familie_code');
        await prefs.remove('mein_name');
        setState(() {
          _familieCode = null;
          _meinName = null;
        });
      },
    );
  }
}

class SetupScreen extends StatefulWidget {
  final Future<void> Function(String code, String name) onComplete;
  const SetupScreen({super.key, required this.onComplete});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _codeController = TextEditingController();
  final _nameController = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Willkommen.', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Color(0xFF1E222B))),
              const SizedBox(height: 8),
              const Text(
                'Gib euren gemeinsamen Familien-Code ein. Alle Geräte mit demselben Code synchronisieren Einkäufe, Termine und Familienmitglieder live.',
                style: TextStyle(color: Colors.black54, fontSize: 14),
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: 'Dein Name (z. B. Kai oder Mama)',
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
                  labelText: 'Familien-Code (z. B. EISI_10)',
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
                  onPressed: () {
                    if (_codeController.text.trim().isNotEmpty && _nameController.text.trim().isNotEmpty) {
                      widget.onComplete(_codeController.text, _nameController.text);
                    }
                  },
                  child: const Text('Starten & Verbinden', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold, fontSize: 16)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== KI- & OFFLINE-PARSER FÜR SPRACHEINGABE ====================
class VoiceCommandParser {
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
  }) async {
    final now = DateTime.now();
    const weekdays = ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'];
    final todayStr = '${weekdays[now.weekday - 1]}, ${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final tabHint = activeTabIndex == 0 ? 'Kalender' : 'Einkauf';
    final memberNames = familyMembers.map((m) => m.name).join(', ');

    final prompt = '''
Heute: $todayStr | Tab: $tabHint | Sprecher: $defaultPerson
Familienmitglieder: [$memberNames]
Rohtext aus Spracherkennung: "$rawText"

WICHTIG zur Namenskorrektur:
Die Spracherkennung verhört sich oft bei den Familiennamen (z. B. "Hallo" statt "Hanno", "Elend" oder "Ellen" statt "Eleen").
Korrigiere ähnlich klingende Wörter im Kontext von Terminen/Aufgaben immer auf den passenden Namen aus [$memberNames]!
Ordne bei Terminen außerdem das Feld "person" dem betroffenen Familienmitglied zu (wenn niemand genannt wird, nutze "$defaultPerson").

Extrahiere Termine und Einkäufe (ohne Füllwörter wie "wir brauchen noch", "vielleicht auch").
Termine: datum als YYYY-MM-DD, uhrzeit als HH:MM oder "Ganztägig", person aus [$memberNames].
Einkäufe: Produkte einzeln trennen, Mengen/Sorten behalten (z.B. "2 Liter Milch", "Saure Sahne").
''';

    final endpoints = [
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent',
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
      },
      'required': ['termine', 'einkauefe'],
    };

    String lastError = 'Unbekannter Fehler';
    final cleanKey = apiKey.trim();

    for (final baseUrl in endpoints) {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 6);
      try {
        final uri = Uri.parse('$baseUrl?key=${Uri.encodeComponent(cleanKey)}');
        final req = await client.postUrl(uri);
        req.headers.contentType = ContentType.json;

        final Map<String, dynamic> genConfig = {
          'temperature': 0.0,
          'maxOutputTokens': 512,
          'responseMimeType': 'application/json',
          'responseSchema': responseSchema,
        };
        if (baseUrl.contains('2.5')) {
          genConfig['thinkingConfig'] = {'thinkingBudget': 0};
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

        final res = await req.close().timeout(const Duration(seconds: 10));
        final body = await res.transform(utf8.decoder).join();

        if (res.statusCode == 404) {
          lastError = 'HTTP 404 (Modell nicht gefunden)';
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
          return {'error': 'Keine Antwort von Gemini'};
        }

        final content = candidates[0]['content'] as Map<String, dynamic>?;
        final parts = content?['parts'] as List<dynamic>?;
        if (parts == null || parts.isEmpty) {
          return {'error': 'Leere Antwort von Gemini'};
        }

        String jsonText = (parts[0]['text'] ?? '').toString().trim();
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

  static bool isTerminCommand(String raw, int activeTabIndex) {
    final lower = raw.toLowerCase();
    if (lower.startsWith('termin') || lower.contains('kalender')) return true;
    if (lower.startsWith('einkauf') || lower.contains('einkaufsliste') || lower.startsWith('kaufe ')) return false;
    final hasTime = RegExp(r'\b\d{1,2}(:\d{2}|\s*uhr)\b').hasMatch(lower);
    final hasDayWord = RegExp(r'\b(heute|morgen|übermorgen|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)\b').hasMatch(lower);
    if (hasTime || hasDayWord) return true;
    return activeTabIndex == 0;
  }

  static List<String> parseEinkaufItems(String raw) {
    String cleaned = raw.trim();
    cleaned = cleaned.replaceFirst(
      RegExp(r'^(bitte\s+)?(wir\s+brauchen\s+(noch|bitte)|ich\s+brauche\s+(noch)?|schreib|setz|füge|pack|tu)?\s*(auf\s+die\s+einkaufsliste|einkaufsliste|einkauf|kaufe)?\s*:?\s*', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceAll(
      RegExp(r'\b(vielleicht\s+auch(\s+noch)?|und\s+noch|außerdem(\s+noch)?|bitte)\b', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceFirst(RegExp(r'\s+(auf\s+die\s+einkaufsliste|hinzufügen|bitte)$', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'[.!?]+'), ',');

    final rawParts = cleaned.split(RegExp(r'\s*,\s*|\s+(?:und|sowie)\s+', caseSensitive: false));
    final qtyRegex = RegExp(
      r'^(\d+([.,]\d+)?|ein|eine|einen|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|liter|l|kg|gramm|g|ml|packung|packungen|becher|flasche|flaschen|dose|dosen|stück|bund|netz|tafel|tafeln|glas|gläser|tüte|tüten)$',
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

  static Map<String, dynamic> parseTermin(String raw, List<FamilyMember> members, String defaultPerson) {
    String text = normalizeFamilyNamesInText(raw.trim(), members);
    final person = detectPersonFromText(text, members, defaultPerson);
    final now = DateTime.now();
    DateTime targetDate = DateTime(now.year, now.month, now.day);
    String uhrzeit = 'Ganztägig';

    final lower = text.toLowerCase();
    if (lower.contains('übermorgen')) {
      targetDate = targetDate.add(const Duration(days: 2));
      text = text.replaceAll(RegExp(r'\bübermorgen\b', caseSensitive: false), '');
    } else if (lower.contains('morgen')) {
      targetDate = targetDate.add(const Duration(days: 1));
      text = text.replaceAll(RegExp(r'\bmorgen\b', caseSensitive: false), '');
    } else if (lower.contains('heute')) {
      text = text.replaceAll(RegExp(r'\bheute\b', caseSensitive: false), '');
    } else {
      const weekdays = {
        'montag': 1, 'dienstag': 2, 'mittwoch': 3, 'donnerstag': 4,
        'freitag': 5, 'samstag': 6, 'sonntag': 7,
      };
      for (final entry in weekdays.entries) {
        if (RegExp('\\b${entry.key}\\b', caseSensitive: false).hasMatch(text)) {
          int diff = entry.value - targetDate.weekday;
          if (diff <= 0) diff += 7;
          targetDate = targetDate.add(Duration(days: diff));
          text = text.replaceAll(RegExp('\\b(am\\s+)?${entry.key}\\b', caseSensitive: false), '');
          break;
        }
      }
    }

    final timeMatch = RegExp(r'(?:um\s+)?(\d{1,2})(?::(\d{2}))?\s*uhr\b|\b(\d{1,2}):(\d{2})\b', caseSensitive: false).firstMatch(text);
    if (timeMatch != null) {
      final hStr = timeMatch.group(1) ?? timeMatch.group(3) ?? '12';
      final mStr = timeMatch.group(2) ?? timeMatch.group(4) ?? '00';
      final h = int.tryParse(hStr) ?? 12;
      final m = int.tryParse(mStr) ?? 0;
      uhrzeit = '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
      text = text.replaceFirst(timeMatch.group(0)!, '');
    }

    text = text.replaceFirst(RegExp(r'^(neuer\s+)?(familien)?termin\s*:?\s*', caseSensitive: false), '');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) text = 'Familientermin';
    text = text[0].toUpperCase() + text.substring(1);

    final datumIso = '${targetDate.year}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}';
    return {
      'titel': text,
      'datum': datumIso,
      'datumDisplay': '${targetDate.day}.${targetDate.month}.${targetDate.year}',
      'uhrzeit': uhrzeit,
      'person': person,
    };
  }
}

// ==================== HAUPTNAVIGATION MIT PUSH-TO-TALK & EINSTELLUNGEN ====================
class MainNavigation extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final VoidCallback onReset;

  const MainNavigation({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.onReset,
  });

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  static const _speechChannel = MethodChannel('family_planner/native_speech');
  final _supabase = Supabase.instance.client;

  int _selectedIndex = 0;
  int _refreshTick = 0;

  bool _isListening = false;
  bool _isHoldingMic = false;
  bool _isAiProcessing = false;
  bool _showVoiceOverlay = false;

  final List<String> _accumulatedSegments = [];
  String _currentPartial = '';
  String _voiceHint = 'Gedrückt halten zum Sprechen...';

  bool _aiEnabled = false;
  String _geminiApiKey = '';
  bool _syncGoogleCalendar = false;
  int? _targetCalendarId;
  String? _targetCalendarName;
  List<FamilyMember> _familyMembers = [];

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
                  ? 'Gedrückt halten & sprechen... (Loslassen zum Absenden)'
                  : 'Ich höre zu...';
            } else if (status == 'processing') {
              _voiceHint = 'Verarbeite Sprache...';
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
                _speechChannel.invokeMethod('startListening');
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
          final err = call.arguments?.toString() ?? 'Unbekannter Fehler';
          if (_isHoldingMic) {
            Future.delayed(const Duration(milliseconds: 150), () {
              if (_isHoldingMic && mounted) {
                _speechChannel.invokeMethod('startListening');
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
    final members = await FamilySettingsStore.loadMembers(
      familieCode: widget.familieCode,
      fallbackCreator: widget.meinName,
    );
    final syncGCal = await FamilySettingsStore.loadGoogleCalSync();
    final targetCalId = await FamilySettingsStore.loadTargetCalendarId();
    final targetCalName = await FamilySettingsStore.loadTargetCalendarName();
    if (!mounted) return;
    setState(() {
      _aiEnabled = prefs.getBool('gemini_ai_enabled') ?? false;
      _geminiApiKey = prefs.getString('gemini_api_key') ?? '';
      _familyMembers = members;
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
    if (mounted) {
      setState(() => _familyMembers = latestMembers);
    }

    final calResult = await SystemCalendarHelper.fetchWritableCalendars();
    List<WritableCalendarInfo> availableCalendars = calResult.calendars;
    String? calendarLoadError = calResult.error;

    if (!mounted) return;

    final keyController = TextEditingController(text: _geminiApiKey);
    final newMemberController = TextEditingController();
    int selectedNewColor = familyColorPalette[_familyMembers.length % familyColorPalette.length];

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
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFFF6F4EE),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Row(
            children: [
              Icon(Icons.settings_rounded, color: Color(0xFFE56B55)),
              SizedBox(width: 8),
              Text('Einstellungen', style: TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'FAMILIENMITGLIEDER & FARBEN (GETEILT)',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Wird automatisch über euren Familien-Code synchronisiert und verbessert die Spracherkennung (z. B. Hanno, Eleen).',
                    style: TextStyle(fontSize: 11, color: Colors.black54),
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
                          const Text('Tippen = Farbe', style: TextStyle(fontSize: 10, color: Colors.black38)),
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
                            hintText: 'Name (z. B. Hanno)',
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

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: const Color(0xFFE56B55),
                    title: const Text('In Google Kalender eintragen', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: const Text(
                      'Überträgt neu erstellte Familientermine in den gewählten Unterkalender.',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: tempSyncGCal,
                    onChanged: (val) async {
                      setDialogState(() => tempSyncGCal = val);
                      if (val && availableCalendars.isEmpty) {
                        final res = await SystemCalendarHelper.fetchWritableCalendars();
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
                            hint: const Text('Unterkalender wählen'),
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
                              calendarLoadError ?? 'Keine schreibbaren Kalender gefunden.',
                              style: const TextStyle(fontSize: 11, color: Color(0xFFE56B55)),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final res = await SystemCalendarHelper.fetchWritableCalendars();
                              setDialogState(() {
                                availableCalendars = res.calendars;
                                calendarLoadError = res.error;
                                if (availableCalendars.isNotEmpty && tempTargetCalId == null) {
                                  tempTargetCalId = availableCalendars.first.id;
                                }
                              });
                            },
                            child: const Text('Neu laden', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                  ],
                  const Divider(height: 20),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: const Color(0xFFE56B55),
                    title: const Text('KI-Spracherkennung (Gemini 3.5 Lite)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: const Text(
                      'Erkennt komplexe Sätze, Familiennamen, Mengen und Kategorien.',
                      style: TextStyle(fontSize: 12),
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
                  const Divider(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.logout_rounded, size: 18, color: Color(0xFFE56B55)),
                      label: const Text('Familien-Code / Name wechseln', style: TextStyle(color: Color(0xFFE56B55))),
                      onPressed: () {
                        Navigator.pop(ctx);
                        widget.onReset();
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
              child: const Text('Abbrechen', style: TextStyle(color: Colors.black54)),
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
                await prefs.setString('gemini_api_key', cleanKey);
                await prefs.setBool('gemini_ai_enabled', finalAiEnabled);

                final syncErr = await FamilySettingsStore.saveMembers(
                  familieCode: widget.familieCode,
                  members: tempMembers,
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
                    _syncGoogleCalendar = tempSyncGCal;
                    _targetCalendarId = tempTargetCalId;
                    _targetCalendarName = chosenCalName;
                    _refreshTick++;
                  });
                }
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: const Color(0xFF1E222B),
                      content: Text(
                        syncErr == null
                            ? 'Einstellungen gespeichert & mit Familie synchronisiert!'
                            : 'Lokal gespeichert (Cloud-Hinweis: $syncErr)',
                      ),
                    ),
                  );
                }
              },
              child: const Text('Speichern', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onMicHoldStart() async {
    HapticFeedback.mediumImpact();
    _accumulatedSegments.clear();
    _currentPartial = '';
    setState(() {
      _isHoldingMic = true;
      _isListening = true;
      _showVoiceOverlay = true;
      _voiceHint = 'Gedrückt halten & sprechen... (Loslassen zum Absenden)';
    });

    try {
      final rawRes = await _speechChannel.invokeMethod('startListening');
      if (rawRes is Map && rawRes['status'] == 'permission_requested') {
        setState(() {
          _isHoldingMic = false;
          _voiceHint = 'Bitte erlaube den Mikrofon-Zugriff im Android-Fenster...';
        });
      }
    } catch (e) {
      setState(() {
        _isHoldingMic = false;
        _isListening = false;
        _voiceHint = 'Fehler beim Starten: $e';
      });
    }
  }

  Future<void> _onMicHoldEnd() async {
    if (!_isHoldingMic) return;
    HapticFeedback.lightImpact();
    setState(() {
      _isHoldingMic = false;
      _voiceHint = 'Werte Aufnahme aus...';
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
      _voiceHint = 'Ich höre zu... (Oder gedrückt halten zum Sprechen)';
    });

    try {
      final rawRes = await _speechChannel.invokeMethod('startListening');
      if (rawRes is Map && rawRes['status'] == 'permission_requested') {
        setState(() {
          _voiceHint = 'Bitte erlaube den Mikrofon-Zugriff im Android-Fenster...';
        });
      }
    } catch (e) {
      setState(() {
        _isListening = false;
        _voiceHint = 'Fehler beim Starten: $e';
      });
    }
  }

  Future<void> _handleVoiceText(String spokenText) async {
    final correctedText = VoiceCommandParser.normalizeFamilyNamesInText(spokenText, _familyMembers);

    if (_aiEnabled && _geminiApiKey.trim().isNotEmpty) {
      setState(() {
        _isAiProcessing = true;
        _showVoiceOverlay = true;
        _voiceHint = 'KI wertet „$correctedText“ aus...';
      });

      final aiResult = await VoiceCommandParser.parseWithGemini(
        rawText: spokenText,
        apiKey: _geminiApiKey,
        activeTabIndex: _selectedIndex,
        familyMembers: _familyMembers,
        defaultPerson: widget.meinName,
      );

      setState(() {
        _isAiProcessing = false;
        _showVoiceOverlay = false;
      });

      if (aiResult != null && !aiResult.containsKey('error')) {
        final termine = (aiResult['termine'] as List<dynamic>?) ?? [];
        final einkauefe = (aiResult['einkauefe'] as List<dynamic>?) ?? [];

        if (termine.isNotEmpty || einkauefe.isNotEmpty) {
          try {
            final List<String> summaryParts = [];
            String? gcalWarning;

            for (final t in termine) {
              final map = Map<String, dynamic>.from(t as Map);
              final titel = VoiceCommandParser.normalizeFamilyNamesInText(
                (map['titel'] ?? 'Familientermin').toString(),
                _familyMembers,
              );
              final datum = (map['datum'] ?? '').toString();
              final uhrzeit = (map['uhrzeit'] ?? 'Ganztägig').toString();
              final person = (map['person'] ?? widget.meinName).toString().trim().isEmpty
                  ? widget.meinName
                  : map['person'].toString().trim();

              if (datum.isNotEmpty) {
                final inserted = await _supabase
                    .from('familien_termine')
                    .insert({
                      'familie_code': widget.familieCode,
                      'titel': titel,
                      'datum': datum,
                      'uhrzeit': uhrzeit,
                      'person': person,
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
                  );
                }

                summaryParts.add('Termin: $titel ($person, $uhrzeit)');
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
                await _supabase.from('einkaufsliste').insert({
                  'familie_code': widget.familieCode,
                  'name': name,
                  'info': 'KI • ${widget.meinName}',
                  'kategorie': kat,
                  'erledigt': false,
                });
                itemNames.add(name);
              }
            }
            if (itemNames.isNotEmpty) {
              summaryParts.add('Einkauf: ${itemNames.join(', ')}');
            }

            setState(() {
              if (termine.isNotEmpty && einkauefe.isEmpty) {
                _selectedIndex = 0;
              } else if (einkauefe.isNotEmpty && termine.isEmpty) {
                _selectedIndex = 1;
              }
              _refreshTick++;
            });

            if (mounted && summaryParts.isNotEmpty) {
              final calLabel = _targetCalendarName ?? 'Google Kalender';
              final suffix = (_syncGoogleCalendar && gcalWarning == null && termine.isNotEmpty)
                  ? ' (+ $calLabel)'
                  : (gcalWarning != null ? ' [Kalender-Fehler: $gcalWarning]' : '');
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: const Color(0xFF1E222B),
                  content: Text('KI gespeichert: ${summaryParts.join(' | ')}$suffix'),
                ),
              );
            }
            return;
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(backgroundColor: const Color(0xFFE56B55), content: Text('Speicherfehler: $e')),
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
            content: Text('KI-Fehler (${aiResult['error']}) – nutze Offline-Erkennung.'),
          ),
        );
      }
    }

    final isTermin = VoiceCommandParser.isTerminCommand(correctedText, _selectedIndex);

    try {
      if (isTermin) {
        final parsed = VoiceCommandParser.parseTermin(correctedText, _familyMembers, widget.meinName);
        final inserted = await _supabase
            .from('familien_termine')
            .insert({
              'familie_code': widget.familieCode,
              'titel': parsed['titel'],
              'datum': parsed['datum'],
              'uhrzeit': parsed['uhrzeit'],
              'person': parsed['person'],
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
          );
        }

        setState(() {
          _selectedIndex = 0;
          _refreshTick++;
        });
        if (mounted) {
          final calLabel = _targetCalendarName ?? 'Google Kalender';
          final suffix = (_syncGoogleCalendar && gcalWarning == null)
              ? ' (+ $calLabel)'
              : (gcalWarning != null ? ' [Kalender-Fehler: $gcalWarning]' : '');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF1E222B),
              content: Text('Termin gespeichert: ${parsed['titel']} (${parsed['person']}, ${parsed['uhrzeit']})$suffix'),
            ),
          );
        }
      } else {
        final items = VoiceCommandParser.parseEinkaufItems(correctedText);
        for (final item in items) {
          await _supabase.from('einkaufsliste').insert({
            'familie_code': widget.familieCode,
            'name': item,
            'info': 'per Sprache (${widget.meinName})',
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
              content: Text('Auf Einkaufsliste gesetzt: ${items.join(', ')}'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFFE56B55), content: Text('Fehler beim Speichern: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> screens = [
      KalenderScreen(
        key: ValueKey('kal_$_refreshTick'),
        familieCode: widget.familieCode,
        meinName: widget.meinName,
        aiActive: _aiEnabled && _geminiApiKey.isNotEmpty,
        syncGoogleCalendar: _syncGoogleCalendar,
        targetCalendarId: _targetCalendarId,
        targetCalendarName: _targetCalendarName,
        familyMembers: _familyMembers,
        onMembersSynced: (updated) {
          if (mounted) setState(() => _familyMembers = updated);
        },
        onOpenSettings: _openSettingsDialog,
      ),
      EinkaufScreen(
        key: ValueKey('ein_$_refreshTick'),
        familieCode: widget.familieCode,
        meinName: widget.meinName,
        aiActive: _aiEnabled && _geminiApiKey.isNotEmpty,
        onOpenSettings: _openSettingsDialog,
      ),
    ];

    final displayTranscript = _combinedTranscript;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            screens[_selectedIndex],
            if (_showVoiceOverlay)
              Positioned(
                left: 20,
                right: 20,
                bottom: 16,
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
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1E222B),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildNavItem(Icons.calendar_today_rounded, 'Kalender', 0),
                GestureDetector(
                  onTap: _toggleMicrophoneTap,
                  onLongPressStart: (_) => _onMicHoldStart(),
                  onLongPressEnd: (_) => _onMicHoldEnd(),
                  onLongPressCancel: () => _onMicHoldEnd(),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: EdgeInsets.all(_isListening ? 20 : 15),
                    decoration: BoxDecoration(
                      color: _isListening ? const Color(0xFFF3D078) : const Color(0xFFE56B55),
                      shape: BoxShape.circle,
                      boxShadow: _isListening
                          ? [BoxShadow(color: const Color(0xFFF3D078).withOpacity(0.55), blurRadius: 16, spreadRadius: 4)]
                          : [],
                    ),
                    child: Icon(
                      _isHoldingMic
                          ? Icons.mic_rounded
                          : (_isListening ? Icons.stop_rounded : Icons.mic_none_rounded),
                      color: _isListening ? Colors.black87 : Colors.white,
                      size: _isHoldingMic ? 30 : 26,
                    ),
                  ),
                ),
                _buildNavItem(Icons.shopping_bag_outlined, 'Einkauf', 1),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String label, int index) {
    final isSelected = _selectedIndex == index;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _selectedIndex = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: isSelected ? Colors.white : Colors.white54, size: 24),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.white54,
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================== KALENDER SCREEN (MONAT AUSZIEHBAR, WOCHE & AGENDA) ====================
class KalenderScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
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
    required this.aiActive,
    required this.syncGoogleCalendar,
    required this.targetCalendarId,
    required this.targetCalendarName,
    required this.familyMembers,
    required this.onMembersSynced,
    required this.onOpenSettings,
  });

  @override
  State<KalenderScreen> createState() => _KalenderScreenState();
}

class _KalenderScreenState extends State<KalenderScreen> {
  static const _nativeChannel = MethodChannel('family_planner/native_calendar');
  final _supabase = Supabase.instance.client;
  DateTime _selectedDate = DateTime.now();
  String _viewMode = 'Monat';
  bool _isMonthExpanded = false; // Nach unten wischen -> Termine direkt im Raster
  bool _isLoading = true;
  String _debugText = 'Lade...';

  List<Map<String, dynamic>> _rawPhoneEvents = [];
  List<Map<String, dynamic>> _rawCloudRows = [];
  Set<int> _exportedSystemIds = {};
  late List<FamilyMember> _members;

  static const List<String> _monate = [
    'Januar', 'Februar', 'März', 'April', 'Mai', 'Juni',
    'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'
  ];
  static const List<String> _wochentageKurz = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
  static const List<String> _wochentageLang = [
    'Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'
  ];

  @override
  void initState() {
    super.initState();
    _members = widget.familyMembers;
    _refreshAll();
  }

  Future<void> _refreshAll() async {
    _exportedSystemIds = await SystemCalendarHelper.loadExportedSystemIds();
    await Future.wait([
      _syncFamilyMembersFromCloud(),
      _loadPhoneCalendars(),
      _loadCloudTermine(),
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
      final rangeStart = _dateOnly(_selectedDate).subtract(const Duration(days: 35));
      final rangeEnd = _dateOnly(_selectedDate).add(const Duration(days: 65));

      final data = await _supabase
          .from('familien_termine')
          .select()
          .eq('familie_code', widget.familieCode)
          .gte('datum', _formatDateIso(rangeStart))
          .lte('datum', _formatDateIso(rangeEnd));

      if (mounted) {
        setState(() {
          _rawCloudRows = List<Map<String, dynamic>>.from(data);
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPhoneCalendars() async {
    setState(() {
      _isLoading = true;
      _debugText = 'Lese Systemkalender...';
    });

    try {
      final startRange = _dateOnly(_selectedDate).subtract(const Duration(days: 35));
      final endRange = _dateOnly(_selectedDate).add(const Duration(days: 65));

      final rawResult = await _nativeChannel.invokeMethod('getEvents', {
        'startMillis': startRange.millisecondsSinceEpoch,
        'endMillis': endRange.millisecondsSinceEpoch,
      });

      final result = Map<String, dynamic>.from(rawResult as Map);
      if (result.containsKey('error')) {
        setState(() {
          _debugText = 'Hinweis: ${result['error']}';
          _isLoading = false;
        });
        return;
      }

      final int calCount = result['calendarsCount'] ?? 0;
      final List<dynamic> rawEvents = result['events'] ?? [];

      setState(() {
        _rawPhoneEvents = rawEvents.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _debugText = '$calCount Kal. • ${rawEvents.length} Termine';
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _debugText = 'Systemfehler: $e';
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
        final person = (row['person'] ?? 'Familie').toString();
        final baseColor = _colorForPerson(person);
        result.add({
          'id': row['id'],
          'titel': row['titel'] ?? '',
          'person': person,
          'zeit': '${row['uhrzeit'] ?? ''} • $person (Geteilt)',
          'sortKey': row['uhrzeit'] ?? '00:00',
          'farbe': baseColor.withOpacity(0.18),
          'punkt': baseColor,
          'isCloud': true,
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
      final String title = ev['title'] ?? 'Ohne Titel';
      final String calName = ev['calendarName'] ?? 'Kalender';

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
        zeitText = 'Ganztägig • $calName';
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
      });
    }

    result.sort((a, b) => (a['sortKey'] as String).compareTo(b['sortKey'] as String));
    return result;
  }

  void _addTerminDialog() {
    final titelController = TextEditingController();
    final zeitController = TextEditingController(text: '17:00');
    String selectedPerson = widget.meinName;
    if (!_members.any((m) => m.name == selectedPerson) && _members.isNotEmpty) {
      selectedPerson = _members.first.name;
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFFF6F4EE),
          title: Text('Termin am ${_selectedDate.day}.${_selectedDate.month}.'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(controller: titelController, decoration: const InputDecoration(hintText: 'Titel (z. B. Kinderarzt)')),
              TextField(controller: zeitController, decoration: const InputDecoration(hintText: 'Uhrzeit (z. B. 17:00)')),
              if (_members.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Für wen?', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black54)),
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
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
              onPressed: () async {
                if (titelController.text.trim().isNotEmpty) {
                  Navigator.pop(ctx);
                  final titel = titelController.text.trim();
                  final datumIso = _formatDateIso(_selectedDate);
                  final uhrzeit = zeitController.text.trim().isEmpty ? 'Ganztägig' : zeitController.text.trim();

                  final inserted = await _supabase
                      .from('familien_termine')
                      .insert({
                        'familie_code': widget.familieCode,
                        'titel': titel,
                        'datum': datumIso,
                        'uhrzeit': uhrzeit,
                        'person': selectedPerson,
                      })
                      .select()
                      .maybeSingle();

                  String? gcalErr;
                  if (widget.syncGoogleCalendar) {
                    gcalErr = await SystemCalendarHelper.exportTerminToGoogleCalendar(
                      cloudId: inserted?['id'],
                      titel: titel,
                      datumIso: datumIso,
                      uhrzeit: uhrzeit,
                      person: selectedPerson,
                      targetCalendarId: widget.targetCalendarId,
                    );
                  }
                  await _refreshAll();
                  if (mounted && widget.syncGoogleCalendar) {
                    final calLabel = widget.targetCalendarName ?? 'Google Kalender';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: gcalErr == null ? const Color(0xFF1E222B) : const Color(0xFFE56B55),
                        content: Text(
                          gcalErr == null
                              ? 'Termin gespeichert & in „$calLabel“ eingetragen!'
                              : 'Kalender-Export fehlgeschlagen: $gcalErr',
                        ),
                      ),
                    );
                  }
                }
              },
              child: const Text('Für alle speichern', style: TextStyle(color: Colors.black87)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEventCard(Map<String, dynamic> item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: item['farbe'], borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          Container(width: 9, height: 9, decoration: BoxDecoration(color: item['punkt'], shape: BoxShape.circle)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item['titel'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                Text(item['zeit'], style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ],
            ),
          ),
          if (item['isCloud'] == true)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 19, color: Colors.black45),
              onPressed: () async {
                final id = item['id'];
                await _supabase.from('familien_termine').delete().eq('id', id);
                await SystemCalendarHelper.deleteExportedTermin(id);
                await _refreshAll();
              },
            ),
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
          // Nach unten gewischt -> Kalender groß aufziehen & Termine direkt im Raster zeigen
          HapticFeedback.selectionClick();
          setState(() => _isMonthExpanded = true);
        } else if (v < -180 && _isMonthExpanded) {
          // Nach oben gewischt -> Kalender wieder kompakt mit Tagesliste darunter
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
                    '${_monate[_selectedDate.month - 1]} ${_selectedDate.year}',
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
                            _isMonthExpanded ? 'Liste' : 'Vollbild',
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
                      child: const Text('Heute', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: _wochentageKurz.map((wt) => Expanded(
              child: Center(
                child: Text(wt, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black45)),
              ),
            )).toList(),
          ),
          const SizedBox(height: 4),

          // KALENDER-RASTER (Kompakt mit Punkten ODER Vollbild mit Termin-Namen direkt in den Feldern)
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
                                  _isMonthExpanded = false; // Tippen öffnet Detail-Liste des Tages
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
                                          color: isToday
                                              ? const Color(0xFFE56B55)
                                              : Colors.transparent,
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
                                      final String person = (ev['person'] ?? '').toString();
                                      final label = ev['isCloud'] == true && person.isNotEmpty
                                          ? '$rawTitle'
                                          : rawTitle;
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
                                          label,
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
                                        '+${dayEvents.length - maxBadges} mehr',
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
                            const Text(
                              'Nach oben wischen oder Tag tippen für Liste',
                              style: TextStyle(fontSize: 10.5, color: Colors.black45, fontWeight: FontWeight.w600),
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
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 1.2),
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
                            children: dayEvents.take(3).map((ev) => Container(
                              margin: const EdgeInsets.only(top: 2, left: 1, right: 1),
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                color: isSelected ? Colors.white : (ev['punkt'] as Color),
                                shape: BoxShape.circle,
                              ),
                            )).toList(),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            // Dezenter Wisch-Griff zum Aufziehen
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _isMonthExpanded = true);
              },
              child: Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 6),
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
                  'TERMINE AM ${_selectedDate.day}.${_selectedDate.month}.${_selectedDate.year}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black54),
                ),
                Flexible(
                  child: Text(_debugText, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Colors.black45)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _isLoading && tagesTermine.isEmpty
                  ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                  : tagesTermine.isEmpty
                      ? const Center(
                          child: Text('Keine Termine an diesem Tag.', style: TextStyle(color: Colors.black45, fontSize: 13)),
                        )
                      : ListView.builder(
                          itemCount: tagesTermine.length,
                          itemBuilder: (context, idx) => _buildEventCard(tagesTermine[idx]),
                        ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWocheView() {
    final weekStart = _startOfWeek(_selectedDate);
    final weekEnd = weekStart.add(const Duration(days: 6));
    final weekDays = List.generate(7, (i) => weekStart.add(Duration(days: i)));
    final daysWithEvents = weekDays.where((d) => _eventsForDay(d).isNotEmpty).toList();

    return Column(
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
                  '${weekStart.day}.${weekStart.month}. – ${weekEnd.day}.${weekEnd.month}.${weekEnd.year}',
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
            GestureDetector(
              onTap: () {
                setState(() => _selectedDate = DateTime.now());
                _refreshAll();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(14)),
                child: const Text('Diese Woche', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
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
                        _wochentageKurz[day.weekday - 1],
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
                          color: count > 0
                              ? (isSelected ? Colors.white : const Color(0xFFE56B55))
                              : Colors.transparent,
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
        const SizedBox(height: 12),
        const Text(
          'ALLE TERMINE DIESER WOCHE',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black54),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: daysWithEvents.isEmpty
              ? const Center(
                  child: Text('Keine Termine in dieser Woche.', style: TextStyle(color: Colors.black45, fontSize: 13)),
                )
              : ListView.builder(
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
                            '${_wochentageLang[day.weekday - 1]}, ${day.day}.${day.month}.${isToday ? ' (Heute)' : ''}',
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
              'Nächste 30 Tage ab ${startDay.day}.${startDay.month}.',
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
                child: const Text('Ab Heute', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: upcomingDays.isEmpty
              ? const Center(
                  child: Text(
                    'Keine anstehenden Termine in den nächsten 30 Tagen.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.black45, fontSize: 13),
                  ),
                )
              : ListView.builder(
                  itemCount: upcomingDays.length,
                  itemBuilder: (context, idx) {
                    final day = upcomingDays[idx];
                    final evs = _eventsForDay(day);
                    final isToday = _isSameDay(day, DateTime.now());
                    final isTomorrow = _isSameDay(day, DateTime.now().add(const Duration(days: 1)));

                    String label = '${_wochentageLang[day.weekday - 1]}, ${day.day}. ${_monate[day.month - 1]}';
                    if (isToday) label = 'Heute • $label';
                    if (isTomorrow) label = 'Morgen • $label';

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
                  const Text('Kalender.', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B))),
                  Row(
                    children: [
                      if (widget.aiActive)
                        Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0xFFF3D078), borderRadius: BorderRadius.circular(12)),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.auto_awesome, size: 12, color: Colors.black87),
                              SizedBox(width: 3),
                              Text('KI', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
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
                  children: ['Monat', 'Woche', 'Agenda'].map((mode) {
                    final active = _viewMode == mode;
                    return Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _viewMode = mode),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: active ? const Color(0xFFF3D078) : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          alignment: Alignment.center,
                          child: Text(mode, style: TextStyle(fontWeight: active ? FontWeight.bold : FontWeight.w500)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: _viewMode == 'Monat'
                    ? _buildMonatView()
                    : _viewMode == 'Woche'
                        ? _buildWocheView()
                        : _buildAgendaView(),
              ),
            ],
          ),
        ),
        Positioned(
          right: 20,
          bottom: 16,
          child: FloatingActionButton(
            backgroundColor: const Color(0xFFF3D078),
            shape: const CircleBorder(),
            onPressed: _addTerminDialog,
            child: const Icon(Icons.add, color: Colors.black87),
          ),
        ),
      ],
    );
  }
}

// ==================== EINKAUF SCREEN ====================
class EinkaufScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final bool aiActive;
  final VoidCallback onOpenSettings;

  const EinkaufScreen({
    super.key,
    required this.familieCode,
    required this.meinName,
    required this.aiActive,
    required this.onOpenSettings,
  });

  @override
  State<EinkaufScreen> createState() => _EinkaufScreenState();
}

class _EinkaufScreenState extends State<EinkaufScreen> {
  final TextEditingController _itemController = TextEditingController();
  final _supabase = Supabase.instance.client;
  String _selectedKategorie = 'Alle';
  List<Map<String, dynamic>> _items = [];
  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorText;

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
      final response = await _supabase
          .from('einkaufsliste')
          .select()
          .eq('familie_code', widget.familieCode)
          .order('erstellt_am', ascending: false);

      if (mounted) {
        setState(() {
          _items = List<Map<String, dynamic>>.from(response);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = 'Verbindungsfehler: $e';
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
      await _supabase.from('einkaufsliste').insert({
        'familie_code': widget.familieCode,
        'name': text,
        'info': 'von ${widget.meinName}',
        'kategorie': _selectedKategorie == 'Alle' ? 'Supermarkt' : _selectedKategorie,
        'erledigt': false,
      });
      await _fetchItems();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler beim Speichern: $e'), backgroundColor: const Color(0xFFE56B55)),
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
      await _supabase
          .from('einkaufsliste')
          .update({'erledigt': newState})
          .eq('id', item['id']);
    } catch (_) {
      await _fetchItems();
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    setState(() {
      _items.removeWhere((i) => i['id'] == item['id']);
    });
    try {
      await _supabase
          .from('einkaufsliste')
          .delete()
          .eq('id', item['id']);
    } catch (_) {
      await _fetchItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _selectedKategorie == 'Alle'
        ? _items
        : _items.where((i) => i['kategorie'] == _selectedKategorie).toList();
    final openCount = _items.where((i) => i['erledigt'] == false).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Einkauf.', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B))),
              Row(
                children: [
                  if (widget.aiActive)
                    Container(
                      margin: const EdgeInsets.only(right: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: const Color(0xFFF3D078), borderRadius: BorderRadius.circular(12)),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_awesome, size: 12, color: Colors.black87),
                          SizedBox(width: 3),
                          Text('KI', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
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
          Text('$openCount Artikel offen • Code: ${widget.familieCode}', style: const TextStyle(color: Colors.black54, fontSize: 13)),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['Alle', 'Supermarkt', 'Drogerie', 'Bäcker'].map((kat) {
                final active = _selectedKategorie == kat;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(kat),
                    selected: active,
                    selectedColor: const Color(0xFFE5DFD3),
                    backgroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    onSelected: (_) => setState(() => _selectedKategorie = kat),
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
                            ElevatedButton(onPressed: _fetchItems, child: const Text('Erneut versuchen')),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _fetchItems,
                        child: filtered.isEmpty
                            ? ListView(
                                children: const [
                                  SizedBox(height: 120),
                                  Center(
                                    child: Text(
                                      'Noch keine Artikel auf der Liste.\nFüge unten den ersten Artikel hinzu!',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.black45),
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
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _itemController,
                    onSubmitted: (_) => _addItem(),
                    decoration: const InputDecoration(hintText: 'Etwas hinzufügen...', border: InputBorder.none),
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
