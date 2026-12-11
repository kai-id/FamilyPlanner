import 'package:flutter/material.dart';
import 'package:device_calendar/device_calendar.dart';

void main() {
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
      home: const MainNavigation(),
    );
  }
}

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _selectedIndex = 0;

  final List<Widget> _screens = [
    const KalenderScreen(),
    const EinkaufScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(child: _screens[_selectedIndex]),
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

// ==================== KALENDER SCREEN MIT HANDY-SYNC ====================
class KalenderScreen extends StatefulWidget {
  const KalenderScreen({super.key});

  @override
  State<KalenderScreen> createState() => _KalenderScreenState();
}

class _KalenderScreenState extends State<KalenderScreen> {
  final DeviceCalendarPlugin _calendarPlugin = DeviceCalendarPlugin();
  DateTime _selectedDate = DateTime.now();
  String _viewMode = 'Monat';
  bool _isLoading = true;
  String _statusInfo = '';

  List<Map<String, dynamic>> _termine = [];

  @override
  void initState() {
    super.initState();
    _loadPhoneCalendars();
  }

  Future<void> _loadPhoneCalendars() async {
    setState(() => _isLoading = true);
    try {
      var permissionsGranted = await _calendarPlugin.hasPermissions();
      if (permissionsGranted.isSuccess && !(permissionsGranted.data ?? false)) {
        permissionsGranted = await _calendarPlugin.requestPermissions();
      }

      if (!(permissionsGranted.data ?? false)) {
        setState(() {
          _statusInfo = 'Kalender-Berechtigung nicht erteilt.';
          _isLoading = false;
        });
        return;
      }

      final calendarsResult = await _calendarPlugin.retrieveCalendars();
      final calendars = calendarsResult.data ?? [];

      final startOfDay = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day, 0, 0);
      final endOfDay = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day, 23, 59);

      List<Map<String, dynamic>> geladeneTermine = [];

      for (var cal in calendars) {
        if (cal.id == null) continue;
        final eventsResult = await _calendarPlugin.retrieveEvents(
          cal.id!,
          RetrieveEventsParams(startDate: startOfDay, endDate: endOfDay),
        );

        for (var event in (eventsResult.data ?? [])) {
          final start = event.start;
          final zeitText = start != null
              ? '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} • ${cal.name ?? "Kalender"}'
              : 'Ganztägig • ${cal.name ?? "Kalender"}';

          geladeneTermine.add({
            'titel': event.title ?? 'Ohne Titel',
            'zeit': zeitText,
            'farbe': const Color(0xFFD9EDE4),
            'punkt': const Color(0xFF2E8B57),
          });
        }
      }

      setState(() {
        _termine = geladeneTermine;
        _statusInfo = geladeneTermine.isEmpty ? 'Keine Termine für diesen Tag.' : '';
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _statusInfo = 'Fehler beim Laden: $e';
        _isLoading = false;
      });
    }
  }

  void _addTerminDialog() {
    final controller = TextEditingController();
    final zeitController = TextEditingController(text: '17:00 • Familie');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFF6F4EE),
        title: const Text('Neuer Termin'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: controller, decoration: const InputDecoration(hintText: 'Titel (z. B. Kinderarzt)')),
            TextField(controller: zeitController, decoration: const InputDecoration(hintText: 'Uhrzeit & Info')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF3D078)),
            onPressed: () {
              if (controller.text.isNotEmpty) {
                setState(() {
                  _termine.add({
                    'titel': controller.text,
                    'zeit': zeitController.text,
                    'farbe': const Color(0xFFFAEDD0),
                    'punkt': const Color(0xFFE5A93C),
                  });
                  _statusInfo = '';
                });
                Navigator.pop(ctx);
              }
            },
            child: const Text('Speichern', style: TextStyle(color: Colors.black87)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateUtils.getDaysInMonth(_selectedDate.year, _selectedDate.month);
    const monate = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];

    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Kalender.', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B))),
              const SizedBox(height: 14),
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
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('${monate[_selectedDate.month - 1]} ${_selectedDate.year}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  GestureDetector(
                    onTap: () {
                      setState(() => _selectedDate = DateTime.now());
                      _loadPhoneCalendars();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(14)),
                      child: const Text('Heute', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 1.15),
                itemCount: daysInMonth,
                itemBuilder: (context, index) {
                  final day = index + 1;
                  final isSelected = day == _selectedDate.day;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _selectedDate = DateTime(_selectedDate.year, _selectedDate.month, day));
                      _loadPhoneCalendars();
                    },
                    child: Container(
                      margin: const EdgeInsets.all(3),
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
              const SizedBox(height: 12),
              Text(
                'TERMINE AM ${_selectedDate.day}.${_selectedDate.month}.${_selectedDate.year}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black54),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE56B55)))
                    : _termine.isEmpty
                        ? Center(child: Text(_statusInfo, style: const TextStyle(color: Colors.black45)))
                        : ListView.builder(
                            itemCount: _termine.length,
                            itemBuilder: (context, idx) {
                              final item = _termine[idx];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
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

// ==================== EINKAUF SCREEN ====================
class EinkaufScreen extends StatefulWidget {
  const EinkaufScreen({super.key});

  @override
  State<EinkaufScreen> createState() => _EinkaufScreenState();
}

class _EinkaufScreenState extends State<EinkaufScreen> {
  final TextEditingController _itemController = TextEditingController();
  String _selectedKategorie = 'Alle';

  final List<Map<String, dynamic>> _items = [
    {'name': 'Milch (2x, Bio)', 'info': 'hinzugefügt von Mama', 'kat': 'Supermarkt', 'done': false},
    {'name': 'Brot (Vollkorn)', 'info': 'hinzugefügt von Papa', 'kat': 'Bäcker', 'done': false},
    {'name': 'Äpfel', 'info': '1 kg, Gala', 'kat': 'Supermarkt', 'done': false},
    {'name': 'Zahnpasta', 'info': 'für die Kinder', 'kat': 'Drogerie', 'done': false},
    {'name': 'Kaffee', 'info': 'Bohnen', 'kat': 'Supermarkt', 'done': true},
  ];

  void _addItem() {
    if (_itemController.text.trim().isEmpty) return;
    setState(() {
      _items.insert(0, {
        'name': _itemController.text.trim(),
        'info': 'gerade hinzugefügt',
        'kat': _selectedKategorie == 'Alle' ? 'Supermarkt' : _selectedKategorie,
        'done': false,
      });
      _itemController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _selectedKategorie == 'Alle'
        ? _items
        : _items.where((i) => i['kat'] == _selectedKategorie).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Einkauf.', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF1E222B))),
          Text('${_items.where((i) => !i['done']).length} Artikel • Gemeinsame Liste', style: const TextStyle(color: Colors.black54, fontSize: 13)),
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
            child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final item = filtered[index];
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => setState(() => item['done'] = !item['done']),
                        child: Icon(
                          item['done'] ? Icons.check_circle : Icons.radio_button_unchecked,
                          color: item['done'] ? Colors.brown.shade300 : Colors.black45,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item['name'],
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                decoration: item['done'] ? TextDecoration.lineThrough : null,
                                color: item['done'] ? Colors.black38 : Colors.black87,
                              ),
                            ),
                            if (item['info'] != '')
                              Text(item['info'], style: const TextStyle(fontSize: 11, color: Colors.black45)),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20, color: Colors.black38),
                        onPressed: () => setState(() => _items.remove(item)),
                      ),
                    ],
                  ),
                );
              },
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
                    child: const Icon(Icons.add, size: 20, color: Colors.black87),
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
