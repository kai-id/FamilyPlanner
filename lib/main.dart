import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String supabaseUrl = 'https://eaqkxdkssjutwdjijget.supabase.co';
const String supabasePublishableKey = 'sb_publishable_182FlPjBMpBtaQpb5T5rYA_jJKsqZd7';

String? startupError;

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
        await prefs.clear();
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
                'Gib euren gemeinsamen Familien-Code ein. Alle Geräte mit demselben Code synchronisieren Einkäufe und Termine live.',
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

// ==================== SPRACH-PARSER FÜR EINKAUF & TERMINE ====================
class VoiceCommandParser {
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
      RegExp(r'^(bitte\s+)?(schreib|setz|füge|pack|tu)?\s*(auf\s+die\s+einkaufsliste|einkaufsliste|einkauf|kaufe)\s*:?\s*', caseSensitive: false),
      '',
    );
    cleaned = cleaned.replaceFirst(RegExp(r'\s+(auf\s+die\s+einkaufsliste|hinzufügen|bitte)$', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'[.!?]+'), ',');

    final rawParts = cleaned.split(RegExp(r'\s*,\s*|\s+(?:und|sowie)\s+', caseSensitive: false));
    final bool isEnumeration = rawParts.where((p) => p.trim().isNotEmpty).length >= 2;

    final List<String> result = [];
    for (final part in rawParts) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;

      if (isEnumeration && !trimmed.contains(' ')) {
        result.add(trimmed);
      } else if (isEnumeration) {
        final tokens = trimmed.split(RegExp(r'\s+'));
        final List<String> subItems = [];
        String current = '';

        for (int i = 0; i < tokens.length; i++) {
          final tok = tokens[i];
          final isNumberOrUnit = RegExp(
            r'^(\d+([.,]\d+)?|ein|eine|einen|zwei|drei|vier|fünf|sechs|liter|kg|gramm|g|packung|packungen|becher|flasche|flaschen|dose|dosen|stück|bund|netz|tafel|tafeln|glas|gläser)$',
            caseSensitive: false,
          ).hasMatch(tok);

          if (current.isEmpty) {
            current = tok;
          } else {
            final lastWord = current.split(' ').last;
            final prevWasQty = RegExp(
              r'^(\d+([.,]\d+)?|ein|eine|einen|zwei|drei|vier|fünf|sechs|liter|kg|gramm|g|packung|packungen|becher|flasche|flaschen|dose|dosen|stück|bund|netz|tafel|tafeln|glas|gläser)$',
              caseSensitive: false,
            ).hasMatch(lastWord);

            if (prevWasQty && !isNumberOrUnit) {
              current = '$current $tok';
            } else {
              subItems.add(current);
              current = tok;
            }
          }
        }
        if (current.isNotEmpty) subItems.add(current);
        result.addAll(subItems);
      } else {
        result.add(trimmed);
      }
    }

    return result
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .map((p) => p[0].toUpperCase() + p.substring(1))
        .toList();
  }

  static Map<String, dynamic> parseTermin(String raw) {
    String text = raw.trim();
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
    };
  }
}

// ==================== HAUPTNAVIGATION MIT MIKROFON-OVERLAY ====================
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
  bool _showVoiceOverlay = false;
  String _liveTranscript = '';
  String _voiceHint = 'Tippe auf das Mikrofon und sprich...';

  @override
  void initState() {
    super.initState();
    _speechChannel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onSpeechStatus':
          final status = call.arguments?.toString() ?? '';
          setState(() {
            _showVoiceOverlay = true;
            _isListening = status == 'listening' || status == 'processing';
            if (status == 'listening') {
              _voiceHint = 'Ich höre zu... (z. B. „Milch und Brot“ oder „Termin morgen 17 Uhr Arzt“)';
            } else if (status == 'processing') {
              _voiceHint = 'Verarbeite Sprache...';
            }
          });
          break;
        case 'onSpeechPartial':
          setState(() {
            _showVoiceOverlay = true;
            _liveTranscript = call.arguments?.toString() ?? '';
          });
          break;
        case 'onSpeechResult':
          final finalText = (call.arguments?.toString() ?? '').trim();
          setState(() {
            _isListening = false;
            _showVoiceOverlay = false;
            _liveTranscript = finalText;
          });
          if (finalText.isNotEmpty) {
            await _handleVoiceText(finalText);
          }
          break;
        case 'onSpeechError':
          final err = call.arguments?.toString() ?? 'Unbekannter Fehler';
          setState(() {
            _isListening = false;
            _showVoiceOverlay = true;
            _voiceHint = err;
          });
          break;
      }
    });
  }

  Future<void> _toggleMicrophone() async {
    if (_isListening) {
      await _speechChannel.invokeMethod('stopListening');
      setState(() {
        _isListening = false;
        _showVoiceOverlay = false;
      });
      return;
    }

    setState(() {
      _showVoiceOverlay = true;
      _liveTranscript = '';
      _voiceHint = 'Starte Mikrofon...';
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
    final isTermin = VoiceCommandParser.isTerminCommand(spokenText, _selectedIndex);

    try {
      if (isTermin) {
        final parsed = VoiceCommandParser.parseTermin(spokenText);
        await _supabase.from('familien_termine').insert({
          'familie_code': widget.familieCode,
          'titel': parsed['titel'],
          'datum': parsed['datum'],
          'uhrzeit': parsed['uhrzeit'],
          'person': widget.meinName,
        });
        setState(() {
          _selectedIndex = 0;
          _refreshTick++;
          _liveTranscript = '';
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF1E222B),
              content: Text('Termin gespeichert: ${parsed['titel']} (${parsed['datumDisplay']}, ${parsed['uhrzeit']})'),
            ),
          );
        }
      } else {
        final items = VoiceCommandParser.parseEinkaufItems(spokenText);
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
          _liveTranscript = '';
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
        onReset: widget.onReset,
      ),
      EinkaufScreen(
        key: ValueKey('ein_$_refreshTick'),
        familieCode: widget.familieCode,
        meinName: widget.meinName,
      ),
    ];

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
                      Icon(
                        _isListening ? Icons.graphic_eq_rounded : Icons.mic_off_rounded,
                        color: const Color(0xFFE56B55),
                        size: 24,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _liveTranscript.isNotEmpty ? _liveTranscript : _voiceHint,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                        onPressed: () {
                          if (_isListening) {
                            _speechChannel.invokeMethod('stopListening');
                          }
                          setState(() {
                            _isListening = false;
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
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(40),
                    onTap: _toggleMicrophone,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: EdgeInsets.all(_isListening ? 18 : 15),
                      decoration: BoxDecoration(
                        color: _isListening ? const Color(0xFFF3D078) : const Color(0xFFE56B55),
                        shape: BoxShape.circle,
                        boxShadow: _isListening
                            ? [BoxShadow(color: const Color(0xFFF3D078).withOpacity(0.5), blurRadius: 14, spreadRadius: 3)]
                            : [],
                      ),
                      child: Icon(
                        _isListening ? Icons.stop_rounded : Icons.mic_none_rounded,
                        color: _isListening ? Colors.black87 : Colors.white,
                        size: 26,
                      ),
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

// ==================== KALENDER SCREEN (MONAT, WOCHE & AGENDA) ====================
class KalenderScreen extends StatefulWidget {
  final String familieCode;
  final String meinName;
  final VoidCallback onReset;

  const KalenderScreen({super.key, required this.familieCode, required this.meinName, required this.onReset});

  @override
  State<KalenderScreen> createState() => _KalenderScreenState();
}

class _KalenderScreenState extends State<KalenderScreen> {
  static const _nativeChannel = MethodChannel('family_planner/native_calendar');
  final _supabase = Supabase.instance.client;
  DateTime _selectedDate = DateTime.now();
  String _viewMode = 'Monat';
  bool _isLoading = true;
  String _debugText = 'Lade...';

  List<Map<String, dynamic>> _rawPhoneEvents = [];
  List<Map<String, dynamic>> _rawCloudRows = [];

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
    _refreshAll();
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _loadPhoneCalendars(),
      _loadCloudTermine(),
    ]);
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
        result.add({
          'id': row['id'],
          'titel': row['titel'] ?? '',
          'zeit': '${row['uhrzeit'] ?? ''} • ${row['person'] ?? 'Familie'} (Geteilt)',
          'sortKey': row['uhrzeit'] ?? '00:00',
          'farbe': const Color(0xFFFAEDD0),
          'punkt': const Color(0xFFE5A93C),
          'isCloud': true,
        });
      }
    }

    for (final ev in _rawPhoneEvents) {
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
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF6F4EE),
        title: Text('Termin am ${_selectedDate.day}.${_selectedDate.month}.'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titelController, decoration: const InputDecoration(hintText: 'Titel (z. B. Kinderarzt)')),
            TextField(controller: zeitController, decoration: const InputDecoration(hintText: 'Uhrzeit (z. B. 17:00)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
            onPressed: () async {
              if (titelController.text.trim().isNotEmpty) {
                Navigator.pop(ctx);
                await _supabase.from('familien_termine').insert({
                  'familie_code': widget.familieCode,
                  'titel': titelController.text.trim(),
                  'datum': _formatDateIso(_selectedDate),
                  'uhrzeit': zeitController.text.trim().isEmpty ? 'Ganztägig' : zeitController.text.trim(),
                  'person': widget.meinName,
                });
                await _loadCloudTermine();
              }
            },
            child: const Text('Für alle speichern', style: TextStyle(color: Colors.black87)),
          ),
        ],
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
          Container(width: 8, height: 8, decoration: BoxDecoration(color: item['punkt'], shape: BoxShape.circle)),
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
                await _supabase.from('familien_termine').delete().eq('id', item['id']);
                await _loadCloudTermine();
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
    final tagesTermine = _eventsForDay(_selectedDate);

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
        const SizedBox(height: 8),
        Row(
          children: _wochentageKurz.map((wt) => Expanded(
            child: Center(
              child: Text(wt, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black45)),
            ),
          )).toList(),
        ),
        const SizedBox(height: 4),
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
            final hasEvents = _eventsForDay(cellDate).isNotEmpty;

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
                    if (hasEvents)
                      Container(
                        margin: const EdgeInsets.only(top: 2),
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isSelected ? Colors.white : const Color(0xFFE56B55),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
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
                      GestureDetector(
                        onTap: widget.onReset,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0xFFEBE8DF), borderRadius: BorderRadius.circular(12)),
                          child: Text('Code: ${widget.familieCode}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 22),
                        onPressed: _refreshAll,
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

  const EinkaufScreen({super.key, required this.familieCode, required this.meinName});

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
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 22),
                onPressed: _fetchItems,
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
