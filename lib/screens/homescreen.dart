// lib/screens/dashboard.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:iot_water_filtration/screens/history.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String ROOT = '';
  DatabaseReference get _root =>
      ROOT.isEmpty ? FirebaseDatabase.instance.ref() : FirebaseDatabase.instance.ref(ROOT);

  // server time offset (ms) so countdown stays correct after restarts
  int _serverOffsetMs = 0;
  StreamSubscription<DatabaseEvent>? _offsetSub;

  // guard so we don't spam RTDB writes on expiry
  bool _stopIssued = false;

  // Brand tokens
  static const kTeal = Color(0xFF2CC2C2);
  static const kInk = Color(0xFF1C2233);
  static const kAmber = Color(0xFFFFB300);
  static const kDanger = Color(0xFFE53935);
  static const kSurface = Color(0xFFF7FAFC);

  // number of sanitization cycles required for clean water
  static const int kTotalCycles = 3;

  // duration of each cycle in minutes
  static const int kCycleDurationMin = 8;

  // currently selected cycle in the UI
  int _selectedCycle = 1;

  @override
  void initState() {
    super.initState();
    _offsetSub = FirebaseDatabase.instance
        .ref(".info/serverTimeOffset")
        .onValue
        .listen((e) {
      final v = e.snapshot.value;
      if (v is num) setState(() => _serverOffsetMs = v.toInt());
    });
  }

  @override
  void dispose() {
    _offsetSub?.cancel();
    super.dispose();
  }

  // ------- Sanitize helpers (multi-cycle) -------

  // UPDATED: allow forcing a specific next cycle + total cycles (for auto-chain)
  Future<void> _startSanitize({int? forceCycle, int? totalCyclesOverride}) async {
    final scSnap = await _root.child('sanitize_cycle').get();
    int currentCycle = 0;
    int totalCycles = totalCyclesOverride ?? kTotalCycles;

    if (scSnap.exists) {
      currentCycle = _num(scSnap.child('current_cycle').value).toInt();
      final t = _num(scSnap.child('total_cycles').value);
      if (t > 0 && totalCyclesOverride == null) {
        totalCycles = t.toInt();
      }
    }

    int nextCycle;
    if (forceCycle != null) {
      nextCycle = forceCycle;
    } else {
      nextCycle = currentCycle + 1;
      if (nextCycle > totalCycles) nextCycle = 1;
    }

    await _root.update({
      'relay/uv-light': true,
      'relay/ozone-generator': true,
      'sanitize_cycle': {
        'active': true,
        'started_at': ServerValue.timestamp,
        'duration_min': kCycleDurationMin,
        'current_cycle': nextCycle,
        'total_cycles': totalCycles,
      },
    });

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Sanitize cycle $nextCycle of $totalCycles started'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _stopSanitize() async {
    await _root.update({
      'relay/uv-light': false,
      'relay/ozone-generator': false,
      'sanitize_cycle/active': false,
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Sanitize cycle stopped'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  // NEW: Handle end of a cycle:
  // 1) Save latest sensor data into cycle_data/cycle_X
  // 2) Auto-start next cycle if not yet at kTotalCycles
  Future<void> _onCycleFinished(int currentCycle, int totalCycles) async {
    try {
      // read latest water quality snapshot
      final lwqSnap = await _root.child('latest_water_quality').get();
      if (lwqSnap.exists && currentCycle > 0) {
        final tds = lwqSnap.child('TDS').value;
        final ph = lwqSnap.child('pH').value;
        final ntu = lwqSnap.child('NTU').value;
        final temp = lwqSnap.child('Temperature').value;

        final ts = lwqSnap.child('timestamp').value ?? ServerValue.timestamp;

        // write into cycle_data/cycle_X
        await _root
            .child('cycle_data')
            .child('cycle_$currentCycle')
            .set({
          'TDS': tds ?? 0,
          'pH': ph ?? 0,
          'NTU': ntu ?? 0,
          'Temperature': temp ?? 0,
          'timestamp': ts,
        });
      }

      // Decide: stop or chain next cycle
      if (currentCycle >= totalCycles || totalCycles <= 0) {
        await _stopSanitize();
      } else {
        // auto-start next cycle
        final next = currentCycle + 1;
        await _startSanitize(
          forceCycle: next,
          totalCyclesOverride: totalCycles,
        );
      }
    } catch (_) {
      // in case of error, make sure we stop devices to be safe
      await _stopSanitize();
    }
  }

  // ---------------------------------------------------------------------------
  // FIX: Aggressive Data Finder
  // This helper searches multiple paths and naming styles to find your data.
  // NOW first checks cycle_data/cycle_X for per-cycle saved results.
  // ---------------------------------------------------------------------------
  DataSnapshot? _findLatestCycleData(DataSnapshot root, int cycleNum) {
    // 1. **NEW PRIMARY SOURCE**: cycle_data/cycle_X
    final cycleDataParent = root.child('cycle_data');
    if (cycleDataParent.exists) {
      final directCycleNode = cycleDataParent.child('cycle_$cycleNum');
      if (directCycleNode.exists) {
        return directCycleNode;
      }
    }

    // 2. Existing fallback logic (unchanged)
    final List<String> parentPaths = ['logs', 'sanitize_cycle/logs', 'history'];

    // List of naming conventions for cycle folders
    final List<String> cycleFolderNames = [
      'cycle_$cycleNum', // Standard: cycle_1
      'cycle$cycleNum',  // Simple: cycle1
      'Cycle$cycleNum',  // Capitalized: Cycle1
      '$cycleNum',       // Minimal: 1
    ];

    for (final parent in parentPaths) {
      // Navigate to parent (e.g. root -> logs)
      final parts = parent.split('/');
      DataSnapshot? current = root;
      for (final part in parts) {
        if (current != null && current.hasChild(part)) {
          current = current.child(part);
        } else {
          current = null;
          break;
        }
      }

      if (current != null && current.exists) {
        // Parent found, now check for cycle folders
        for (final name in cycleFolderNames) {
          if (current.hasChild(name)) {
            final cycleNode = current.child(name);

            // Check if this node has data directly (Flat structure)
            if (cycleNode.hasChild('TDS') || cycleNode.hasChild('pH') || cycleNode.hasChild('NTU')) {
              return cycleNode;
            }

            // Check if it's a list (Push ID structure) -> Return last child
            if (cycleNode.children.isNotEmpty) {
              return cycleNode.children.last;
            }
          }
        }
      }
    }
    return null; // Nothing found
  }

  String _fmt(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kSurface,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.blueAccent,
        title: Text('Aqua-Sense Dashboard'.toUpperCase(),
            style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white, fontSize: 18)),
        actions: [
          IconButton(
            icon: const Icon(Icons.history, color: Colors.white70),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => CombinedHistoryScreen(root: _root)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.white70),
            onPressed: () async => FirebaseAuth.instance.signOut(),
          ),
        ],
      ),
      body: StreamBuilder<DatabaseEvent>(
        stream: _root.onValue,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (!snap.hasData || !snap.data!.snapshot.exists) {
            return _emptyState('No data yet', 'Make sure your device is online.');
          }

          final root = snap.data!.snapshot;

          // Global Latest Data
          final lwq = root.child('latest_water_quality');
          final ntu = _num(lwq.child('NTU').value);
          final tds = _num(lwq.child('TDS').value);
          final temp = _num(lwq.child('Temperature').value);
          final ph = _num(lwq.child('pH').value).toDouble();
          final ts = (lwq.child('timestamp').value ?? '').toString();

          // Relays
          final rel = root.child('relay');
          final ozone = _bool(rel.child('ozone-generator').value);
          final uv = _bool(rel.child('uv-light').value);
          final pump = _bool(rel.child('water-pump').value);

          // Cycle State
          final sc = root.child('sanitize_cycle');
          final scActive = _bool(sc.child('active').value);
          final scStart = _num(sc.child('started_at').value).toInt();
          final scDurMin = _num(sc.child('duration_min').value).toInt();
          int scCycle = _num(sc.child('current_cycle').value).toInt();
          int scTotal = _num(sc.child('total_cycles').value).toInt();
          if (scTotal <= 0) scTotal = kTotalCycles;
          if (scCycle < 0) scCycle = 0;

          // Determine Selected Cycle
          final int effectiveSelectedCycle = (() {
            if (_selectedCycle < 1) return 1;
            if (_selectedCycle > scTotal) return scTotal;
            return _selectedCycle;
          })();

          // ---------------------------------------------------------
          // USE FIX: Fetch Cycle Data using the Aggressive Finder
          // ---------------------------------------------------------
          double? cTds, cPh, cNtu, cTemp;
          String? cTs;

          final DataSnapshot? foundData = _findLatestCycleData(root, effectiveSelectedCycle);

          if (foundData != null) {
            cTds = _num(foundData.child('TDS').value).toDouble();
            cPh = _num(foundData.child('pH').value).toDouble();
            cNtu = _num(foundData.child('NTU').value).toDouble();
            cTemp = _num(foundData.child('Temperature').value).toDouble();

            // Try getting timestamp from any common key
            final rawTs = foundData.child('timestamp').value ??
                foundData.child('ts').value ??
                foundData.child('time').value;
            cTs = rawTs?.toString();
          }

          final status = _classify(tds, ph, ntu, temp);

          return RefreshIndicator(
            onRefresh: () async => _root.get(),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _statusBadge(status, ts),
                  const SizedBox(height: 14),

                  _cycleProgress(
                    currentCycle: scCycle,
                    totalCycles: scTotal,
                    active: scActive,
                    selectedCycle: effectiveSelectedCycle,
                    onCycleTap: (cycle) => setState(() => _selectedCycle = cycle),
                  ),
                  const SizedBox(height: 8),

                  _cycleDetailsCard(
                    cycleNumber: effectiveSelectedCycle,
                    tds: cTds,
                    ph: cPh,
                    ntu: cNtu,
                    temp: cTemp,
                    timestamp: cTs,
                  ),

                  const SizedBox(height: 12),
                  _metricsGrid([
                    _metricCard('TDS', '${tds.toStringAsFixed(0)} mg/L', Icons.opacity),
                    _metricCard('pH', ph.toStringAsFixed(2), Icons.science_outlined),
                    _metricCard('Turbidity', '${ntu.toStringAsFixed(0)} NTU', Icons.water),
                    _metricCard('Temperature', '${temp.toStringAsFixed(1)} °C', Icons.thermostat),
                  ]),

                  const SizedBox(height: 12),
                  const Text('Relays',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kInk)),
                  const SizedBox(height: 8),
                  _relayCard([
                    _relayTile(
                      'Ozone Generator',
                      'Oxidation boost',
                      ozone,
                      Icons.blur_on_outlined,
                          (v) => _root.child('relay/ozone-generator').set(v),
                    ),
                    _relayTile(
                      'UV Light',
                      'Disinfection',
                      uv,
                      Icons.wb_iridescent_outlined,
                          (v) => _root.child('relay/uv-light').set(v),
                    ),
                    _relayTile(
                      'Water Pump',
                      'Circulation',
                      pump,
                      Icons.waves_outlined,
                          (v) => _root.child('relay/water-pump').set(v),
                    ),
                  ]),

                  const SizedBox(height: 8),
                  _sanitizeInline(
                    active: scActive,
                    startMs: scStart,
                    durationMin: scDurMin,
                    currentCycle: scCycle,
                    totalCycles: scTotal,
                  ),
                ],
              ),
            ),
          );
        },
      ),

      bottomNavigationBar: StreamBuilder<DatabaseEvent>(
        stream: _root.child('sanitize_cycle').onValue,
        builder: (context, snap) {
          bool active = false;
          int startMs = 0, durationMin = 0, currentCycle = 0, totalCycles = kTotalCycles;

          if (snap.hasData && snap.data!.snapshot.exists) {
            final sc = snap.data!.snapshot;
            active = _bool(sc.child('active').value);
            startMs = _num(sc.child('started_at').value).toInt();
            durationMin = _num(sc.child('duration_min').value).toInt();
            currentCycle = _num(sc.child('current_cycle').value).toInt();
            totalCycles = _num(sc.child('total_cycles').value).toInt();
          }
          if (totalCycles <= 0) totalCycles = kTotalCycles;
          if (currentCycle < 0) currentCycle = 0;

          return _sanitizeBar(
            active: active,
            startMs: startMs,
            durationMin: durationMin,
            currentCycle: currentCycle,
            totalCycles: totalCycles,
          );
        },
      ),
    );
  }

  // ---------- UI blocks ----------

  Widget _emptyState(String title, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.router_outlined, size: 64, color: Colors.black38),
            const SizedBox(height: 12),
            Text(title,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w800, color: kInk)),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBadge((_State, String) status, String timestamp) {
    final (s, cause) = status;
    final (bg, fg) = switch (s) {
      _State.safe => (Colors.green, Colors.white),
      _State.watch => (kAmber, Colors.white),
      _State.unsafe => (kDanger, Colors.white),
    };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [bg.withOpacity(.95), bg.withOpacity(.85)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: bg.withOpacity(.25),
            blurRadius: 18,
            offset: const Offset(0, 10),
          )
        ],
      ),
      child: Column(
        children: [
          Text(
            s.name.toUpperCase(),
            style: TextStyle(
              color: fg,
              fontSize: 36,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Cause: $cause',
            style: TextStyle(
              color: fg.withOpacity(.9),
              fontSize: 14,
            ),
          ),
          if (timestamp.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Last update: $timestamp',
              style: TextStyle(
                color: fg.withOpacity(.8),
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _cycleProgress({
    required int currentCycle,
    required int totalCycles,
    required bool active,
    required int selectedCycle,
    required ValueChanged<int> onCycleTap,
  }) {
    if (totalCycles <= 0) totalCycles = kTotalCycles;
    int completed =
    (currentCycle <= 0) ? 0 : (active ? currentCycle - 1 : currentCycle);
    if (completed < 0) completed = 0;
    if (completed > totalCycles) completed = totalCycles;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Sanitization Cycles',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Row(
          children: List.generate(totalCycles, (index) {
            final step = index + 1;
            final isDone = completed >= step;
            final isCurrent = !isDone && currentCycle == step && active;
            final isSelected = selectedCycle == step;
            Color fill =
            isDone ? Colors.green : (isCurrent ? Colors.white : Colors.white);
            Color border = isDone
                ? Colors.green
                : (isCurrent || isSelected ? kTeal : Colors.black26);
            Widget inner = isDone
                ? const Icon(Icons.check, size: 16, color: Colors.white)
                : (isCurrent
                ? const Text('•',
                style:
                TextStyle(fontWeight: FontWeight.bold, color: kTeal))
                : Text(
              '$step',
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: isSelected ? kTeal : Colors.black45),
            ));

            return Expanded(
              child: InkWell(
                onTap: () => onCycleTap(step),
                borderRadius: BorderRadius.circular(999),
                child: Column(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: fill,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: border,
                          width: isSelected ? 3 : 2,
                        ),
                      ),
                      child: Center(child: inner),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Cycle',
                      style: TextStyle(fontSize: 0), // keep layout unchanged
                    ),
                    Text(
                      'Cycle $step',
                      style: const TextStyle(fontSize: 11, color: kInk),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 4),
        Text(
          'Required cycles: $totalCycles • Completed: $completed/$totalCycles',
          style: const TextStyle(fontSize: 12, color: Colors.black54),
        ),
      ],
    );
  }

  Widget _cycleDetailsCard({
    required int cycleNumber,
    double? tds,
    double? ph,
    double? ntu,
    double? temp,
    String? timestamp,
  }) {
    final hasData = tds != null || ph != null || ntu != null || temp != null;
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: hasData
            ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cycle $cycleNumber data (latest)',
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: kInk),
            ),
            if (timestamp != null && timestamp.isNotEmpty)
              Text(
                'Captured at: $timestamp',
                style: const TextStyle(
                    fontSize: 11, color: Colors.black54),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                _cycleMetricChip('TDS', '${tds!.toStringAsFixed(0)} ppm'),
                const SizedBox(width: 8),
                _cycleMetricChip('pH', ph!.toStringAsFixed(2)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                _cycleMetricChip(
                    'Turbidity', '${ntu!.toStringAsFixed(0)} NTU'),
                const SizedBox(width: 8),
                _cycleMetricChip(
                    'Temp', '${temp!.toStringAsFixed(1)} °C'),
              ],
            ),
          ],
        )
            : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cycle $cycleNumber data',
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: kInk),
            ),
            const SizedBox(height: 4),
            const Text(
              'No data recorded for this cycle yet.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cycleMetricChip(String label, String value) {
    return Expanded(
      child: Container(
        padding:
        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: kSurface,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style:
              const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: kInk),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricsGrid(List<Widget> children) => GridView.count(
    crossAxisCount: 2,
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
    childAspectRatio: 1.9,
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    children: children,
  );

  Widget _metricCard(String label, String value, IconData icon) {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding:
        const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Colors.blue.withOpacity(0.2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: Colors.blue.shade900),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(label,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, color: kInk)),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: const TextStyle(
                        fontSize: 16, color: Colors.black87),
                  ),
                ],
              ),
            )
          ],
        ),
      ),
    );
  }

  Widget _relayCard(List<Widget> tiles) {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Column(
        children: tiles
            .asMap()
            .entries
            .map(
              (e) => Column(
            children: [
              e.value,
              if (e.key != tiles.length - 1)
                const Divider(height: 0),
            ],
          ),
        )
            .toList(),
      ),
    );
  }

  Widget _relayTile(String title, String subtitle, bool value, IconData icon,
      ValueChanged<bool> onChanged) {
    return ListTile(
      contentPadding:
      const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: Colors.black12.withOpacity(.06),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: Colors.blueGrey),
      ),
      title: Text(
        title,
        style: const TextStyle(
            fontWeight: FontWeight.w700, color: kInk),
      ),
      subtitle: Text(subtitle),
      trailing: Switch(
        value: value,
        activeColor: Colors.white,
        activeTrackColor: kTeal,
        onChanged: onChanged,
      ),
    );
  }

  Widget _sanitizeInline({
    required bool active,
    required int startMs,
    required int durationMin,
    required int currentCycle,
    required int totalCycles,
  }) {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape:
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.blue.withOpacity(.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.shield_moon_outlined,
                  color: Colors.blue),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _sanitizeCountdown(
                active: active,
                startMs: startMs,
                durationMin: durationMin,
                currentCycle: currentCycle,
                totalCycles: totalCycles,
                compact: true,
              ),
            ),
            const SizedBox(width: 8),
            _sanitizeActionButton(
              active: active,
              startMs: startMs,
              durationMin: durationMin,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sanitizeBar({
    required bool active,
    required int startMs,
    required int durationMin,
    required int currentCycle,
    required int totalCycles,
  }) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: SizedBox(
          height: 54,
          child: _sanitizeCountdown(
            active: active,
            startMs: startMs,
            durationMin: durationMin,
            currentCycle: currentCycle,
            totalCycles: totalCycles,
            buttonLike: true,
          ),
        ),
      ),
    );
  }

  Widget _sanitizeCountdown({
    required bool active,
    required int startMs,
    required int durationMin,
    required int currentCycle,
    required int totalCycles,
    bool compact = false,
    bool buttonLike = false,
  }) {
    final endMs = startMs + durationMin * 60 * 1000;
    return StreamBuilder<DateTime>(
      stream: Stream<DateTime>.periodic(
          const Duration(seconds: 1), (_) => DateTime.now()),
      builder: (context, _) {
        final nowServerMs =
            DateTime.now().millisecondsSinceEpoch + _serverOffsetMs;
        int remainingSec = 0;
        final running = active && startMs > 0 && durationMin > 0;
        if (running) {
          remainingSec = ((endMs - nowServerMs) / 1000).ceil();
        }

        // UPDATED: when timer hits 0, save cycle data & auto-chain cycles
        if (running && remainingSec <= 0 && !_stopIssued) {
          _stopIssued = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            await _onCycleFinished(currentCycle, totalCycles);
            if (mounted) _stopIssued = false;
          });
        }

        final stillRunning = running && remainingSec > 0;
        String label;
        if (stillRunning) {
          final cycleLabel = currentCycle > 0 && totalCycles > 0
              ? 'Cycle $currentCycle/$totalCycles'
              : 'Sanitizing';
          label = '$cycleLabel • ${_fmt(remainingSec)}';
        } else {
          final total =
          totalCycles > 0 ? totalCycles : kTotalCycles;
          final cycle = currentCycle;
          final allDone = cycle >= total && total > 0;
          label = allDone
              ? 'All $total cycles completed'
              : 'Start cycle ${(cycle <= 0 ? 1 : (cycle + 1 > total ? total : cycle + 1))} of $total';
        }

        if (buttonLike) {
          return ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor:
              stillRunning ? Colors.red.withOpacity(.15) : Colors.blue.withOpacity(.15),
              foregroundColor:
              stillRunning ? Colors.red : Colors.blue,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: stillRunning ? _stopSanitize : _startSanitize,
            icon: Icon(
                stillRunning
                    ? Icons.stop_circle_outlined
                    : Icons.shield_moon_outlined),
            label: Text(label),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: compact ? 16 : 18,
                fontWeight: FontWeight.w700,
                color: kInk,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sanitizeActionButton({
    required bool active,
    required int startMs,
    required int durationMin,
  }) {
    final endMs = startMs + durationMin * 60 * 1000;
    return StreamBuilder<DateTime>(
      stream: Stream<DateTime>.periodic(
          const Duration(seconds: 1), (_) => DateTime.now()),
      builder: (context, _) {
        final nowServerMs =
            DateTime.now().millisecondsSinceEpoch + _serverOffsetMs;
        int remainingSec = 0;
        if (active && startMs > 0) {
          remainingSec = ((endMs - nowServerMs) / 1000).ceil();
        }
        final stillRunning = active && remainingSec > 0;
        return ElevatedButton(
          onPressed: stillRunning ? _stopSanitize : _startSanitize,
          style: ElevatedButton.styleFrom(
            backgroundColor:
            stillRunning ? Colors.red.withOpacity(.15) : kTeal.withOpacity(.15),
            foregroundColor:
            stillRunning ? Colors.red : kTeal,
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
          ),
          child: Text(stillRunning ? 'Stop' : 'Start'),
        );
      },
    );
  }

  static num _num(Object? v) =>
      (v is num) ? v : (v is String ? num.tryParse(v) ?? 0 : 0);

  static bool _bool(Object? v) => (v is bool)
      ? v
      : (v is num
      ? v != 0
      : (v is String ? v.toLowerCase() == 'true' : false));

  (_State, String) _classify(num tds, double ph, num ntu, num temp) {
    if (tds > 600) return (_State.unsafe, 'TDS high');
    if (ph < 6.0 || ph > 9.0) return (_State.unsafe, 'pH out of range');
    if (ntu > 350) return (_State.unsafe, 'Turbidity very high');
    if (ntu > 150 && ntu < 350) return (_State.watch, 'Turbidity elevated');
    if (tds > 300) return (_State.watch, 'TDS elevated');
    if (ph < 6.5 || ph > 8.5) return (_State.watch, 'pH borderline');
    if (temp > 35) return (_State.watch, 'Temp high');
    return (_State.safe, 'All metrics within range');
  }
}

enum _State { safe, watch, unsafe }
