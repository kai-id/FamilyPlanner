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
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final List<Widget> screens = [
      KalenderScreen(familieCode: widget.familieCode, meinName: widget.meinName, onReset: widget.onReset),
      EinkaufScreen(familieCode: widget.familieCode, meinName: widget.meinName),
    ];

    return Scaffold(
      body: SafeArea(child: screens[_selectedIndex]),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
        decoration: const BoxDecoration(
          color: Color(0xFF1E222B),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _buildNavItem(Icons.calendar_today_rounded, 'Kalender', 0),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFE56B55),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.mic_none_rounded, color: Colors.white, size: 26),
            ),
            _buildNavItem(Icons.shopping_bag_outlined, 'Einkauf', 1),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String label, int index) {
    final isSelected = _selectedIndex == index;
    return GestureDetector(
      onTap: () => setState(() => _selectedIndex = index),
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
    );
  }
}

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

  List<Map<String, dynamic>> _phoneTermine = [];
  List<Map<String, dynamic>> _cloudTermine = [];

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

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _formatDateIso(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadCloudTermine() async {
    try {
      final dateIso = _formatDateIso(_selectedDate);
      final data = await _supabase
          .from('familien_termine')
          .select()
          .eq('familie_code', widget.familieCode)
          .eq('datum', dateIso);

      final rows = List<Map<String, dynamic>>.from(data);
      if (mounted) {
        setState(() {
          _cloudTermine = rows.map((row) => {
            'id': row['id'],
            'titel': row['titel'] ?? '',
            'zeit': '${row['uhrzeit'] ?? ''} • ${row['person'] ?? 'Familie'} (Geteilt)',
            'farbe': const Color(0xFFFAEDD0),
            'punkt': const Color(0xFFE5A93C),
            'isCloud': true,
          }).toList();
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
      final startRange = DateTime(_selectedDate.year, _selectedDate.month, 1).subtract(const Duration(days: 7));
      final endRange = DateTime(_selectedDate.year, _selectedDate.month + 1, 1).add(const Duration(days: 7));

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

      List<Map<String, dynamic>> geladeneTermine = [];
      final dayStart = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day, 0, 0);
      final dayEnd = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day, 23, 59, 59);

      for (var item in rawEvents) {
        final ev = Map<String, dynamic>.from(item as Map);
        final int beginMs = ev['begin'] ?? 0;
        final int endMs = ev['end'] ?? beginMs;
        final bool isAllDay = ev['allDay'] == true;
        final String title = ev['title'] ?? 'Ohne Titel';
        final String calName = ev['calendarName'] ?? 'Kalender';

        bool matchesDay;
        String zeitText;

        if (isAllDay) {
          final utcStart = DateTime.fromMillisecondsSinceEpoch(beginMs, isUtc: true);
          final utcEnd = DateTime.fromMillisecondsSinceEpoch(endMs, isUtc: true);
          final evStartDate = DateTime(utcStart.year, utcStart.month, utcStart.day);
          final evEndDate = DateTime(utcEnd.year, utcEnd.month, utcEnd.day);
          matchesDay = _isSameDay(evStartDate, _selectedDate) ||
              (!dayStart.isBefore(evStartDate) && dayStart.isBefore(evEndDate));
          zeitText = 'Ganztägig • $calName';
        } else {
          final localStart = DateTime.fromMillisecondsSinceEpoch(beginMs).toLocal();
          final localEnd = DateTime.fromMillisecondsSinceEpoch(endMs).toLocal();
          matchesDay = _isSameDay(localStart, _selectedDate) ||
              (localStart.isBefore(dayEnd) && localEnd.isAfter(dayStart));
          zeitText = '${localStart.hour.toString().padLeft(2, '0')}:${localStart.minute.toString().padLeft(2, '0')} • $calName';
        }

        if (!matchesDay) continue;

        geladeneTermine.add({
          'id': null,
          'titel': title,
          'zeit': zeitText,
          'farbe': const Color(0xFFD9EDE4),
          'punkt': const Color(0xFF2E8B57),
          'isCloud': false,
        });
      }

      setState(() {
        _phoneTermine = geladeneTermine;
        _debugText = '$calCount Kal. • ${rawEvents.length} Termine im Monat';
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _debugText = 'Systemfehler: $e';
        _isLoading = false;
      });
    }
  }

  void _addTerminDialog() {
    final titelController = TextEditingController();
    final zeitController = TextEditingController(text: '17:00');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF6F4EE),
        title: const Text('Gemeinsamer Familientermin'),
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

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateUtils.getDaysInMonth(_selectedDate.year, _selectedDate.month);
    const monate = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];
    final alleTermine = [..._cloudTermine, ..._phoneTermine];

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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('${monate[_selectedDate.month - 1]} ${_selectedDate.year}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 1.25),
                itemCount: daysInMonth,
                itemBuilder: (context, index) {
                  final day = index + 1;
                  final isSelected = day == _selectedDate.day;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _selectedDate = DateTime(_selectedDate.year, _selectedDate.month, day));
                      _refreshAll();
                    },
                    child: Container(
                      margin: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFFE56B55) : Colors.transparent,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$day',
                        style: TextStyle(
                          color: isSelected ? Colors.white : Colors.black87,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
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
                  const SizedBox(width: 8),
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
                child: _isLoading && alleTermine.isEmpty
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                    : alleTermine.isEmpty
                        ? const Center(
                            child: Text(
                              'Keine Termine an diesem Tag.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.black45, fontSize: 13),
                            ),
                          )
                        : ListView.builder(
                            itemCount: alleTermine.length,
                            itemBuilder: (context, idx) {
                              final item = alleTermine[idx];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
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
                            },
                          ),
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
