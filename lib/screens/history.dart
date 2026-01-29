// lib/screens/combined_history.dart
import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:intl/intl.dart';

/// Combined History Screen (Events + Telemetry)
/// - Events tab reads `/history` (audit: sanitize, relays, 5-min status, etc.)
/// - Telemetry tab reads `/water-quality-history` and computes SAFE/WATCH/UNSAFE
/// Design: gradient app bar, pill filters, modern cards, humanized day headers.
/// Filters are part of the scrollable list to avoid overflow on small screens.

class CombinedHistoryScreen extends StatefulWidget {
  final DatabaseReference root;
  final String rootPath; // optional namespace under root
  const CombinedHistoryScreen({
    super.key,
    required this.root,
    this.rootPath = '',
  });

  @override
  State<CombinedHistoryScreen> createState() => _CombinedHistoryScreenState();
}

class _CombinedHistoryScreenState extends State<CombinedHistoryScreen>
    with TickerProviderStateMixin {
  late final TabController _tabCtl;
  DatabaseReference get _ns =>
      widget.rootPath.isEmpty ? widget.root : widget.root.child(widget.rootPath);

  @override
  void initState() {
    super.initState();
    _tabCtl = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.blue,
        titleSpacing: 8,
        title: const Text(
          'History',
          style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: .2),
        ),
        bottom: TabBar(
          controller: _tabCtl,
          labelStyle: const TextStyle(fontWeight: FontWeight.w700),
          indicator: const UnderlineTabIndicator(
            borderSide: BorderSide(width: 3, color: Colors.white),
            insets: EdgeInsets.symmetric(horizontal: 24),
          ),
          tabs: const [
            Tab(icon: Icon(Icons.notifications_active_outlined, color: Colors.white,), child: Text("Events", style: TextStyle(color: Colors.white),),),
            Tab(icon: Icon(Icons.water_drop_outlined, color: Colors.white,), child: Text("Sensor Data", style: TextStyle(color: Colors.white),),),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _ns.child('history').get();
              _ns.child('water-quality-history').get();
            },
          ),
        ],
      ),
      body: TabBarView(
        controller: _tabCtl,
        children: [
          _EventsTab(ns: _ns),
          _TelemetryTab(ns: _ns),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// EVENTS TAB  (/history)

class _EventsTab extends StatefulWidget {
  final DatabaseReference ns;
  const _EventsTab({required this.ns});

  @override
  State<_EventsTab> createState() => _EventsTabState();
}

class _EventsTabState extends State<_EventsTab> {
  final TextEditingController _searchCtl = TextEditingController();
  String? _type; // QUALITY|SYSTEM|MAINTENANCE|SECURITY|USER
  String? _severity; // info|warn|error|success
  DateTimeRange? _range;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 1),
      initialDateRange:
      _range ?? DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
    );
    if (picked != null) setState(() => _range = picked);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async => widget.ns.child('history').get(),
      child: StreamBuilder<DatabaseEvent>(
        stream: widget.ns.child('history').onValue,
        builder: (context, snap) {
          final children = <Widget>[
            _CHSearchFilters(
              searchCtl: _searchCtl,
              type: _type,
              severity: _severity,
              range: _range,
              onChanged: (_) => setState(() {}),
              onTypeChanged: (v) =>
                  setState(() => _type = (v?.isEmpty ?? true) ? null : v),
              onSeverityChanged: (v) =>
                  setState(() => _severity = (v?.isEmpty ?? true) ? null : v),
              onPickRange: _pickDateRange,
              telemetryMode: false,
            ),
            const SizedBox(height: 8),
          ];

          if (snap.connectionState == ConnectionState.waiting) {
            children.add(const _CHSkeleton());
            return _list(children);
          }
          if (snap.hasError) {
            children.add(const _CHErr(text: 'Failed to load events'));
            return _list(children);
          }

          final s = snap.data?.snapshot;
          if (s == null || !s.exists) {
            children.add(const _CHEmpty(text: 'No events yet'));
            return _list(children);
          }

          final raw = s.value;
          final items = <CHEvent>[];
          if (raw is Map) {
            raw.cast<dynamic, dynamic>().forEach((id, v) {
              if (v is Map) items.add(CHEvent.fromMap('$id', v.cast<String, dynamic>()));
            });
          } else if (raw is List) {
            for (int i = 0; i < raw.length; i++) {
              final v = raw[i];
              if (v is Map) items.add(CHEvent.fromMap('$i', v.cast<String, dynamic>()));
            }
          }

          items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
          final filtered = items.where((e) => _matches(e)).toList();

          if (filtered.isEmpty) {
            children.add(const _CHEmpty(text: 'No matches'));
          } else {
            final groups = _chGroupByDate(
              filtered.map((e) => _CHDateable(e.timestamp, e)).toList(),
            );
            for (final g in groups) {
              children.add(_CHSection(
                label: g.label,
                children: g.items
                    .map((d) => _CHEventTile(item: d.payload as CHEvent))
                    .toList(),
              ));
            }
          }

          return _list(children);
        },
      ),
    );
  }

  ListView _list(List<Widget> children) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
    children: children,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
  );

  bool _matches(CHEvent it) {
    final q = _searchCtl.text.trim().toLowerCase();
    final searchOk = q.isEmpty ||
        it.title.toLowerCase().contains(q) ||
        (it.message?.toLowerCase().contains(q) ?? false) ||
        (it.type?.toLowerCase().contains(q) ?? false) ||
        (it.severity?.toLowerCase().contains(q) ?? false);

    final typeOk = _type == null || _type == it.type;
    final sevOk = _severity == null || _severity == it.severity;

    bool rangeOk = true;
    if (_range != null) {
      final start = DateTime(_range!.start.year, _range!.start.month, _range!.start.day);
      final end =
      DateTime(_range!.end.year, _range!.end.month, _range!.end.day, 23, 59, 59, 999);
      rangeOk = !it.timestamp.isBefore(start) && !it.timestamp.isAfter(end);
    }

    return searchOk && typeOk && sevOk && rangeOk;
  }
}

class CHEvent {
  final String id;
  final DateTime timestamp;
  final String title;
  final String? message;
  final String? type; // QUALITY|SYSTEM|MAINTENANCE|SECURITY|USER
  final String? severity; // info|warn|error|success
  final num? value;
  final String? unit;
  final Map<String, dynamic>? meta;

  CHEvent({
    required this.id,
    required this.timestamp,
    required this.title,
    this.message,
    this.type,
    this.severity,
    this.value,
    this.unit,
    this.meta,
  });

  factory CHEvent.fromMap(String id, Map<String, dynamic> data) {
    final ts = _chToDate(data['timestamp']);
    return CHEvent(
      id: id,
      timestamp: ts,
      title: (data['title'] as String?) ?? 'Untitled',
      message: data['message'] as String?,
      type: data['type'] as String?,
      severity: data['severity'] as String?,
      value: data['value'] is num ? data['value'] as num : num.tryParse('${data['value']}'),
      unit: data['unit'] as String?,
      meta: (data['meta'] is Map)
          ? (data['meta'] as Map).cast<String, dynamic>()
          : null,
    );
  }
}

class _CHEventList extends StatelessWidget {
  final List<CHEvent> items;
  const _CHEventList({required this.items});
  @override
  Widget build(BuildContext context) {
    final groups = _chGroupByDate(items.map((e) => _CHDateable(e.timestamp, e)).toList());
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final g = groups[i];
        return _CHSection(
          label: g.label,
          children: g.items.map((d) => _CHEventTile(item: d.payload as CHEvent)).toList(),
        );
      },
    );
  }
}

class _CHEventTile extends StatelessWidget {
  final CHEvent item;
  const _CHEventTile({required this.item});

  Color get _accent {
    switch (item.severity) {
      case 'success':
        return const Color(0xFF16A34A);
      case 'warn':
        return const Color(0xFFF59E0B);
      case 'error':
        return const Color(0xFFDC2626);
      default:
        return const Color(0xFF0D1D50);
    }
  }

  IconData get _icon {
    switch (item.type) {
      case 'QUALITY':
        return Icons.water_drop_outlined;
      case 'MAINTENANCE':
        return Icons.build_circle_outlined;
      case 'SYSTEM':
        return Icons.memory_outlined;
      case 'SECURITY':
        return Icons.shield_outlined;
      case 'USER':
        return Icons.person_outline;
      default:
        return Icons.event_note_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('hh:mm a');
    final subtitle = [
      if ((item.message ?? '').isNotEmpty) item.message,
      if (item.value != null)
        '${item.value}${item.unit != null ? ' ${item.unit}' : ''}',
    ].whereType<String>().join(' • ');

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withOpacity(.94),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(.05),
            blurRadius: 12,
            offset: const Offset(0, 6),
          )
        ],
        border: Border.all(color: _accent.withOpacity(.12)),
      ),
      child: ListTile(
        leading: CircleAvatar(
          radius: 22,
          backgroundColor: _accent.withOpacity(.12),
          child: Icon(_icon, color: _accent),
        ),
        title: Text(
          item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subtitle.isNotEmpty)
              Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.schedule, size: 14, color: Colors.black45),
                const SizedBox(width: 4),
                Text(df.format(item.timestamp),
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                const Spacer(),
                if ((item.type ?? '').isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(.04),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(item.type!,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(width: 8),
                Chip(
                  label: Text((item.severity ?? 'info').toUpperCase()),
                  backgroundColor: _accent.withOpacity(.12),
                  labelStyle: TextStyle(
                      color: _accent, fontWeight: FontWeight.w800, letterSpacing: .4),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ],
        ),
        onTap: () => _showDetail(context),
      ),
    );
  }

  void _showDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) {
        final df = DateFormat('MMM d, yyyy • hh:mm:ss a');
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: _accent.withOpacity(.12),
                  child: Icon(_icon, color: _accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(item.title,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ]),
              const SizedBox(height: 8),
              Text(df.format(item.timestamp), style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 12),
              if ((item.message ?? '').isNotEmpty)
                Text(item.message!, style: const TextStyle(fontSize: 15)),
              if (item.meta != null && item.meta!.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Metadata', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                ...item.meta!.entries.map(
                      (e) => Row(children: [
                    Expanded(
                        child:
                        Text('${e.key}:', style: const TextStyle(color: Colors.black54))),
                    Expanded(child: Text('${e.value}', textAlign: TextAlign.right)),
                  ]),
                ),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  label: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// TELEMETRY TAB  (/water-quality-history)

class _TelemetryTab extends StatefulWidget {
  final DatabaseReference ns;
  const _TelemetryTab({required this.ns});

  @override
  State<_TelemetryTab> createState() => _TelemetryTabState();
}

class _TelemetryTabState extends State<_TelemetryTab> {
  final TextEditingController _searchCtl = TextEditingController();
  String? _severity; // success|warn|error
  DateTimeRange? _range;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 1),
      initialDateRange:
      _range ?? DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
    );
    if (picked != null) setState(() => _range = picked);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async => widget.ns.child('water-quality-history').get(),
      child: StreamBuilder<DatabaseEvent>(
        stream: widget.ns.child('water-quality-history').onValue,
        builder: (context, snap) {
          final children = <Widget>[
            _CHSearchFilters(
              searchCtl: _searchCtl,
              type: null,
              severity: _severity,
              range: _range,
              onChanged: (_) => setState(() {}),
              onTypeChanged: null,
              onSeverityChanged: (v) =>
                  setState(() => _severity = (v?.isEmpty ?? true) ? null : v),
              onPickRange: _pickDateRange,
              telemetryMode: true,
            ),
            const SizedBox(height: 8),
          ];

          if (snap.connectionState == ConnectionState.waiting) {
            children.add(const _CHSkeleton());
            return _list(children);
          }
          if (snap.hasError) {
            children.add(const _CHErr(text: 'Failed to load telemetry'));
            return _list(children);
          }

          final s = snap.data?.snapshot;
          if (s == null || !s.exists) {
            children.add(const _CHEmpty(text: 'No telemetry yet'));
            return _list(children);
          }

          final raw = s.value;
          final items = <CHTelemetry>[];
          if (raw is Map) {
            raw.cast<dynamic, dynamic>().forEach((id, v) {
              if (v is Map) items.add(_telemetryFrom('$id', v.cast<String, dynamic>()));
            });
          } else if (raw is List) {
            for (int i = 0; i < raw.length; i++) {
              final v = raw[i];
              if (v is Map) items.add(_telemetryFrom('$i', v.cast<String, dynamic>()));
            }
          }

          items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
          final filtered = items.where((e) => _matches(e)).toList();

          if (filtered.isEmpty) {
            children.add(const _CHEmpty(text: 'No matches'));
          } else {
            final groups =
            _chGroupByDate(filtered.map((e) => _CHDateable(e.timestamp, e)).toList());
            for (final g in groups) {
              children.add(_CHSection(
                label: g.label,
                children: g.items
                    .map((d) => _CHTelemetryTile(item: d.payload as CHTelemetry))
                    .toList(),
              ));
            }
          }

          return _list(children);
        },
      ),
    );
  }

  ListView _list(List<Widget> children) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
    children: children,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
  );

  bool _matches(CHTelemetry it) {
    final q = _searchCtl.text.trim().toLowerCase();
    final searchOk = q.isEmpty ||
        it.title.toLowerCase().contains(q) ||
        (it.message?.toLowerCase().contains(q) ?? false) ||
        it.severity.toLowerCase().contains(q);

    final sevOk = _severity == null || _severity == it.severity;

    bool rangeOk = true;
    if (_range != null) {
      final start = DateTime(_range!.start.year, _range!.start.month, _range!.start.day);
      final end =
      DateTime(_range!.end.year, _range!.end.month, _range!.end.day, 23, 59, 59, 999);
      rangeOk = !it.timestamp.isBefore(start) && !it.timestamp.isAfter(end);
    }

    return searchOk && sevOk && rangeOk;
  }

  CHTelemetry _telemetryFrom(String id, Map<String, dynamic> m) {
    final tds = _chToNum(m['TDS']);
    final ph = _chToNum(m['pH']).toDouble();
    final ntu = _chToNum(m['NTU']);
    final temp = _chToNum(m['Water_Temperature']);
    final ts = _chToDate(m['timestamp']);

    final (state, cause) = _classify(tds, ph, ntu, temp);
    final severity =
    switch (state) { _CHState.safe => 'success', _CHState.watch => 'warn', _CHState.unsafe => 'error' };

    return CHTelemetry(
      id: id,
      timestamp: ts,
      title: 'Water status: ${state.name.toUpperCase()}',
      message: 'Cause: $cause',
      severity: severity,
      ntu: ntu,
      tds: tds,
      ph: ph,
      tempC: temp,
      raw: m,
    );
  }
}

class _CHTelemetryTile extends StatelessWidget {
  final CHTelemetry item;
  const _CHTelemetryTile({required this.item});

  Color get _accent => switch (item.severity) {
    'success' => const Color(0xFF16A34A),
    'warn'    => const Color(0xFFF59E0B),
    'error'   => const Color(0xFFDC2626),
    _         => const Color(0xFF0D1D50),
  };

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('hh:mm a');

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withOpacity(.94),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(.05),
            blurRadius: 12,
            offset: const Offset(0, 6),
          )
        ],
        border: Border.all(color: _accent.withOpacity(.12)),
      ),
      child: ListTile(
        leading: CircleAvatar(
          radius: 22,
          backgroundColor: _accent.withOpacity(.12),
          child: const Icon(Icons.water_drop_outlined),
        ),
        title: Text(
          item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if ((item.message ?? '').isNotEmpty)
              Text(item.message!, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.schedule, size: 14, color: Colors.black45),
                const SizedBox(width: 4),
                Text(df.format(item.timestamp),
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
                const Spacer(),
                Chip(
                  label: Text(item.severity.toUpperCase()),
                  backgroundColor: _accent.withOpacity(.12),
                  labelStyle: TextStyle(
                    color: _accent,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .4,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _chBadge('TDS', '${item.tds} mg/L'),
                _chBadge('pH', item.ph.toStringAsFixed(2)),
                _chBadge('NTU', '${item.ntu}'),
                _chBadge('Temp', '${item.tempC} °C'),
              ],
            ),
          ],
        ),
        onTap: () => _detail(context),
      ),
    );
  }

  void _detail(BuildContext context) {
    final df = DateFormat('MMM d, yyyy • hh:mm:ss a');
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: _accent.withOpacity(.12),
                child: const Icon(Icons.water_drop_outlined),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Text(df.format(item.timestamp),
                style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 12),
            if ((item.message ?? '').isNotEmpty)
              Text(item.message!, style: const TextStyle(fontSize: 15)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chBadge('TDS', '${item.tds} mg/L'),
                _chBadge('pH', item.ph.toStringAsFixed(2)),
                _chBadge('NTU', '${item.ntu}'),
                _chBadge('Temp', '${item.tempC} °C'),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
                label: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CHTelemetry {
  final String id;
  final DateTime timestamp;
  final String title;
  final String? message;
  final String severity; // success|warn|error
  final num ntu;
  final num tds;
  final double ph;
  final num tempC;
  final Map<String, dynamic> raw;

  CHTelemetry({
    required this.id,
    required this.timestamp,
    required this.title,
    required this.message,
    required this.severity,
    required this.ntu,
    required this.tds,
    required this.ph,
    required this.tempC,
    required this.raw,
  });
}

// -----------------------------------------------------------------------------
// SHARED WIDGETS / UTILS

class _CHSearchFilters extends StatelessWidget {
  final TextEditingController searchCtl;
  final String? type; // hide when telemetryMode=true
  final String? severity;
  final DateTimeRange? range;
  final ValueChanged<String> onChanged;
  final ValueChanged<String?>? onTypeChanged;
  final ValueChanged<String?> onSeverityChanged;
  final VoidCallback onPickRange;
  final bool telemetryMode;

  const _CHSearchFilters({
    required this.searchCtl,
    required this.type,
    required this.severity,
    required this.range,
    required this.onChanged,
    required this.onTypeChanged,
    required this.onSeverityChanged,
    required this.onPickRange,
    this.telemetryMode = false,
  });

  @override
  Widget build(BuildContext context) {
    final dateLabel = range == null
        ? 'All dates'
        : '${DateFormat('MMM d').format(range!.start)} – ${DateFormat('MMM d').format(range!.end)}';

    return Material(
      elevation: 0,
      color: Theme.of(context).cardColor,
      borderRadius: const BorderRadius.only(
        bottomLeft: Radius.circular(16),
        bottomRight: Radius.circular(16),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          children: [
            // Search pill
            TextField(
              controller: searchCtl,
              onChanged: onChanged,
              decoration: InputDecoration(
                hintText: telemetryMode
                    ? 'Search severity/message…'
                    : 'Search title/message/type…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searchCtl.text.isEmpty
                    ? null
                    : IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    searchCtl.clear();
                    onChanged('');
                  },
                ),
                filled: true,
                fillColor:
                Theme.of(context).colorScheme.surfaceVariant.withOpacity(.6),
                contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (!telemetryMode)
                  Expanded(
                    child: _pillDrop(
                      'Type',
                      value: type,
                      items: const [
                        '',
                        'QUALITY',
                        'SYSTEM',
                        'MAINTENANCE',
                        'SECURITY',
                        'USER'
                      ],
                      onChanged: onTypeChanged!,
                    ),
                  ),
                if (!telemetryMode) const SizedBox(width: 8),
                Expanded(
                  child: _pillDrop(
                    'Severity',
                    value: severity,
                    items: const ['', 'success', 'warn', 'error', 'info'],
                    onChanged: onSeverityChanged,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _pillButton(
                    icon: Icons.event_outlined,
                    label: dateLabel,
                    onTap: onPickRange,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _pillButton({
  required IconData icon,
  required String label,
  required VoidCallback onTap,
}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F4F7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Colors.black54),
          const SizedBox(width: 8),
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          const Icon(Icons.expand_more, color: Colors.black45),
        ],
      ),
    ),
  );
}

Widget _pillDrop(
    String label, {
      required String? value,
      required List<String> items,
      required ValueChanged<String?> onChanged,
    }) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      color: const Color(0xFFF2F4F7),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE5E7EB)),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value ?? '',
        isExpanded: true,
        icon: const Icon(Icons.expand_more),
        items: items
            .map((e) => DropdownMenuItem(
          value: e,
          child: Text(e.isEmpty ? 'All' : e),
        ))
            .toList(),
        onChanged: onChanged,
      ),
    ),
  );
}

// Centered states
class _CHEmpty extends StatelessWidget {
  final String text;
  const _CHEmpty({required this.text});
  @override
  Widget build(BuildContext c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.inbox_outlined, size: 64, color: Colors.black26),
            SizedBox(height: 12),
            Text('Nothing here yet',
                style: TextStyle(fontWeight: FontWeight.w800)),
            SizedBox(height: 6),
            Text('Pull down to refresh or change filters.',
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _CHErr extends StatelessWidget {
  final String text;
  const _CHErr({required this.text});
  @override
  Widget build(BuildContext c) =>
      Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(text)));
}

class _CHSkeleton extends StatelessWidget {
  const _CHSkeleton();
  @override
  Widget build(BuildContext c) => Column(
    children: List.generate(
      6,
          (_) => Container(
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        height: 68,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    ),
  );
}

// Grouping helpers
class _CHDateable {
  final DateTime ts;
  final Object payload;
  _CHDateable(this.ts, this.payload);
}

class _CHGroup {
  final String label;
  final List<_CHDateable> items;
  _CHGroup(this.label, this.items);
}

String _humanDate(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final date = DateTime(d.year, d.month, d.day);
  if (date == today) return 'Today';
  if (date == today.subtract(const Duration(days: 1))) return 'Yesterday';
  return DateFormat('EEE, MMM d, yyyy').format(d);
}

List<_CHGroup> _chGroupByDate(List<_CHDateable> items) {
  final Map<String, List<_CHDateable>> map = {};
  for (final it in items) {
    final key = _humanDate(it.ts);
    map.putIfAbsent(key, () => []).add(it);
  }
  final res = map.entries.map((e) => _CHGroup(e.key, e.value)).toList()
    ..sort((a, b) {
      DateTime toDate(String s) {
        if (s == 'Today') return DateTime.now();
        if (s == 'Yesterday') {
          return DateTime.now().subtract(const Duration(days: 1));
        }
        return DateFormat('EEE, MMM d, yyyy').parse(s);
      }

      return toDate(b.label).compareTo(toDate(a.label));
    });
  return res;
}

// Section header wrapper
class _CHSection extends StatelessWidget {
  final String label;
  final List<Widget> children;
  const _CHSection({required this.label, required this.children});
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(
            label,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        ...children,
      ],
    );
  }
}

// Badges
Widget _chBadge(String k, String v) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  decoration: BoxDecoration(
    color: Colors.black.withOpacity(.04),
    borderRadius: BorderRadius.circular(999),
  ),
  child: Text('$k: $v',
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
);

// Parsing utils
DateTime _chToDate(Object? v) {
  if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
  if (v is String) {
    final iso = DateTime.tryParse(v) ?? DateTime.tryParse(v.replaceFirst(' ', 'T'));
    if (iso != null) return iso;
  }
  return DateTime.now();
}

num _chToNum(Object? v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v) ?? 0;
  return 0;
}

// Telemetry classification (mirrors your dashboard defaults)
enum _CHState { safe, watch, unsafe }

(_CHState, String) _classify(num tds, double ph, num ntu, num temp) {
  if (tds > 600) return (_CHState.unsafe, 'TDS high');
  if (ph < 6.0 || ph > 9.0) return (_CHState.unsafe, 'pH out of range');
  if (ntu > 10) return (_CHState.unsafe, 'Turbidity very high');
  if (ntu > 5) return (_CHState.unsafe, 'Turbidity high');

  if (tds > 300) return (_CHState.watch, 'TDS elevated');
  if (ph < 6.5 || ph > 8.5) return (_CHState.watch, 'pH borderline');
  if (ntu > 1) return (_CHState.watch, 'Turbidity elevated');
  if (temp > 35) return (_CHState.watch, 'Temp high');

  return (_CHState.safe, 'All metrics within range');
}
