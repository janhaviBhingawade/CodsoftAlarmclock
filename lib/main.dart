// lib/main.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audioplayers/audioplayers.dart';

void main() {
  runApp(const AlarmClockApp());
}

class AlarmClockApp extends StatelessWidget {
  const AlarmClockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Multi Alarm Clock',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const AlarmScreen(),
    );
  }
}

class AlarmItem {
  String id;
  int hour;
  int minute;
  bool enabled;
  String toneFileName; // e.g. "alarm-327234.mp3"
  int? snoozeUntilEpochMs; // if snoozed, timestamp to trigger
  String? lastTriggeredDate; // yyyy-MM-dd to avoid re-trigger in same day/minute

  AlarmItem({
    required this.id,
    required this.hour,
    required this.minute,
    required this.enabled,
    required this.toneFileName,
    this.snoozeUntilEpochMs,
    this.lastTriggeredDate,
  });

  factory AlarmItem.fromJson(Map<String, dynamic> j) => AlarmItem(
    id: j['id'] as String,
    hour: j['hour'] as int,
    minute: j['minute'] as int,
    enabled: j['enabled'] as bool,
    toneFileName: j['toneFileName'] as String,
    snoozeUntilEpochMs:
    j['snoozeUntilEpochMs'] == null ? null : j['snoozeUntilEpochMs'] as int,
    lastTriggeredDate: j['lastTriggeredDate'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'hour': hour,
    'minute': minute,
    'enabled': enabled,
    'toneFileName': toneFileName,
    'snoozeUntilEpochMs': snoozeUntilEpochMs,
    'lastTriggeredDate': lastTriggeredDate,
  };

  String formattedTime(BuildContext context) {
    final tod = TimeOfDay(hour: hour, minute: minute);
    return tod.format(context);
  }
}

class AlarmScreen extends StatefulWidget {
  const AlarmScreen({super.key});

  @override
  State<AlarmScreen> createState() => _AlarmScreenState();
}

class _AlarmScreenState extends State<AlarmScreen> {
  final List<AlarmItem> _alarms = [];
  late Timer _timer;
  final AudioPlayer _audioPlayer = AudioPlayer();
  final List<String> _availableTones = [
    'alarm-327234.mp3',
    'all-alarms-at-once-in-one-melody.mp3',
    'basic-alarm-ringtone.mp3',
  ];

  AlarmItem? _currentlyRingingAlarm;

  @override
  void initState() {
    super.initState();
    _loadAlarms();
    // check every second for alarms
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _checkAlarms());
    // loop audio until dismissed
    _audioPlayer.setReleaseMode(ReleaseMode.loop);
  }

  @override
  void dispose() {
    _timer.cancel();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _loadAlarms() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('alarms_json');
    if (raw != null) {
      try {
        final List decoded = jsonDecode(raw) as List;
        _alarms.clear();
        for (final item in decoded) {
          _alarms.add(AlarmItem.fromJson(item as Map<String, dynamic>));
        }
        setState(() {});
      } catch (e) {
        // ignore parse errors
      }
    }
  }

  Future<void> _saveAlarms() async {
    final prefs = await SharedPreferences.getInstance();
    final enc = jsonEncode(_alarms.map((a) => a.toJson()).toList());
    await prefs.setString('alarms_json', enc);
  }

  void _checkAlarms() {
    final now = DateTime.now();

    for (final alarm in _alarms) {
      if (!alarm.enabled) continue;

      // If snoozed and snoozeUntil is set, trigger when now >= snoozeUntil
      if (alarm.snoozeUntilEpochMs != null) {
        final snoozeUntil = DateTime.fromMillisecondsSinceEpoch(alarm.snoozeUntilEpochMs!);
        if (now.isAfter(snoozeUntil) || now.isAtSameMomentAs(snoozeUntil)) {
          // ensure it hasn't already been triggered for this snooze moment
          final snoozeDateKey = _dateTimeToKey(snoozeUntil);
          if (alarm.lastTriggeredDate != snoozeDateKey) {
            _triggerAlarm(alarm);
          }
        }
        continue;
      }

      // Otherwise match hour/minute
      if (alarm.hour == now.hour && alarm.minute == now.minute) {
        final todayKey = _dateTimeToKey(now);
        // avoid multiple triggers in the same minute/day
        if (alarm.lastTriggeredDate != todayKey) {
          _triggerAlarm(alarm);
        }
      }
    }
  }

  String _dateTimeToKey(DateTime dt) {
    // key contains date+minute to avoid retriggering in same minute for snooze/normal triggers
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Future<void> _triggerAlarm(AlarmItem alarm) async {
    // Make sure only one alarm rings UI-wise at a time
    if (_currentlyRingingAlarm != null) return;

    setState(() {
      _currentlyRingingAlarm = alarm;
      // note lastTriggeredDate so we don't trigger again this same minute
      alarm.lastTriggeredDate = _dateTimeToKey(DateTime.now());
      // clear snooze so it doesn't immediately re-snooze
      alarm.snoozeUntilEpochMs = null;
    });
    await _saveAlarms();

    try {
      // audioplayers 6.x expects filename only (assets declaration done in pubspec)
      await _audioPlayer.play(
        AssetSource(alarm.toneFileName),
      );
    } catch (e) {
      // ignore play failures
    }

    // show ringing UI modal
    if (!mounted) return;
    _showRingingDialog(alarm);
  }

  Future<void> _showRingingDialog(AlarmItem alarm) async {
    if (!mounted) return;

    // showDialog is awaited so it blocks other UI actions until dismissed/snoozed
    await showDialog(
      context: context,
      barrierDismissible: false, // force user to choose Snooze/Dismiss
      builder: (ctx) {
        return AlertDialog(
          title: Text('Alarm — ${alarm.formattedTime(context)}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Tone: ${alarm.toneFileName}'),
              const SizedBox(height: 12),
              const Text('What would you like to do?'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _handleSnooze(alarm, minutes: 5);
              },
              child: const Text('Snooze 5m'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _handleSnooze(alarm, minutes: 10);
              },
              child: const Text('Snooze 10m'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _handleDismiss(alarm);
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('Dismiss'),
            ),
          ],
        );
      },
    );

    // when dialog closed, stop audio if still playing (if not snoozed)
    // If snoozed we already set snoozeUntil; audio was stopped there too.
    // But stop audio anyway to be safe.
    await _audioPlayer.stop();

    setState(() {
      _currentlyRingingAlarm = null;
    });
  }

  Future<void> _handleSnooze(AlarmItem alarm, {int minutes = 5}) async {
    // stop sound and set snooze until now + minutes
    await _audioPlayer.stop();
    final snoozeUntil = DateTime.now().add(Duration(minutes: minutes));
    alarm.snoozeUntilEpochMs = snoozeUntil.millisecondsSinceEpoch;
    // store lastTriggeredDate so we won't retrigger same minute
    alarm.lastTriggeredDate = _dateTimeToKey(snoozeUntil);
    await _saveAlarms();
    setState(() {});
  }

  Future<void> _handleDismiss(AlarmItem alarm) async {
    await _audioPlayer.stop();
    // mark triggered date so it won't re-trigger this minute
    alarm.lastTriggeredDate = _dateTimeToKey(DateTime.now());
    // do not disable alarm automatically (user can toggle)
    alarm.snoozeUntilEpochMs = null;
    await _saveAlarms();
    setState(() {});
  }

  Future<void> _addAlarm() async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );

    if (picked == null) return;

    // Let user choose tone for this alarm
    final chosenTone = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _availableTones.map((tone) {
              return ListTile(
                title: Text(tone),
                onTap: () => Navigator.pop(ctx, tone),
              );
            }).toList(),
          ),
        );
      },
    );

    final tone = chosenTone ?? _availableTones.first;

    final newAlarm = AlarmItem(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      hour: picked.hour,
      minute: picked.minute,
      enabled: true,
      toneFileName: tone,
    );

    setState(() => _alarms.add(newAlarm));
    await _saveAlarms();
  }

  Future<void> _editAlarm(AlarmItem alarm) async {
    final TimeOfDay initial = TimeOfDay(hour: alarm.hour, minute: alarm.minute);
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );

    if (picked == null) return;

    final chosenTone = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _availableTones.map((tone) {
              return ListTile(
                title: Text(tone),
                onTap: () => Navigator.pop(ctx, tone),
              );
            }).toList(),
          ),
        );
      },
    );

    final tone = chosenTone ?? alarm.toneFileName;

    alarm.hour = picked.hour;
    alarm.minute = picked.minute;
    alarm.toneFileName = tone;
    // reset snooze/lastTriggered so new time can trigger normally
    alarm.snoozeUntilEpochMs = null;
    alarm.lastTriggeredDate = null;

    await _saveAlarms();
    setState(() {});
  }

  Future<void> _removeAlarm(AlarmItem alarm) async {
    setState(() => _alarms.removeWhere((a) => a.id == alarm.id));
    await _saveAlarms();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Multi Alarm Clock'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            // Current time
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: StreamBuilder<DateTime>(
                stream: Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now()),
                builder: (context, snap) {
                  final now = snap.data ?? DateTime.now();
                  final formatted = '${now.hour % 12 == 0 ? 12 : now.hour % 12}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')} ${now.hour >= 12 ? 'PM' : 'AM'}';
                  return Text(formatted, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w500));
                },
              ),
            ),

            const SizedBox(height: 8),

            // Alarms list
            Expanded(
              child: _alarms.isEmpty
                  ? const Center(child: Text('No alarms yet. Tap + to add one.'))
                  : ListView.builder(
                itemCount: _alarms.length,
                itemBuilder: (ctx, idx) {
                  final alarm = _alarms[idx];
                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: ListTile(
                      leading: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.alarm, color: alarm.enabled ? Colors.blue : Colors.grey),
                        ],
                      ),
                      title: Text(alarm.formattedTime(context), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                      subtitle: Text('Tone: ${alarm.toneFileName}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: alarm.enabled,
                            onChanged: (val) async {
                              setState(() {
                                alarm.enabled = val;
                                // clear any snooze when disabling
                                if (!val) {
                                  alarm.snoozeUntilEpochMs = null;
                                }
                              });
                              await _saveAlarms();
                            },
                          ),
                          PopupMenuButton<String>(
                            onSelected: (choice) async {
                              if (choice == 'edit') {
                                await _editAlarm(alarm);
                              } else if (choice == 'delete') {
                                await _removeAlarm(alarm);
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(value: 'edit', child: Text('Edit')),
                              const PopupMenuItem(value: 'delete', child: Text('Delete')),
                            ],
                          )
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addAlarm,
        child: const Icon(Icons.add),
      ),
    );
  }
}
