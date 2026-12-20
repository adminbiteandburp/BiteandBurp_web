import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class KitchenDisplayView extends StatefulWidget {
  final String hotelId;
  const KitchenDisplayView({super.key, required this.hotelId});

  @override
  State<KitchenDisplayView> createState() => _KitchenDisplayViewState();
}

class _KitchenDisplayViewState extends State<KitchenDisplayView> {
  String _restName = 'Kitchen Display';
  String _filter = 'all'; // all | received | preparing | ready
  Stream<QuerySnapshot>? _kdsStream;
  bool _isLoadingKdsStatus = true;
  bool _isKdsEnabled = false;

  @override
  void initState() {
    super.initState();
    final restRef = FirebaseFirestore.instance
        .collection('restaurants')
        .doc(widget.hotelId);

    // 1 one-time read for restaurant name + KDS enabled check
    restRef
        .get()
        .then((doc) {
          if (!mounted) return;
          final data = doc.data();
          if (data == null) {
            setState(() {
              _isLoadingKdsStatus = false;
              _isKdsEnabled = false;
            });
            return;
          }
          final name =
              (data['website_display_name']?.toString().trim().isNotEmpty ??
                  false)
              ? data['website_display_name'].toString().trim()
              : (data['name']?.toString().trim() ?? 'Kitchen Display');
          final bool enabled = data['isKdsEnabled'] == true;
          setState(() {
            _restName = '$name • KDS';
            _isKdsEnabled = enabled;
            _isLoadingKdsStatus = false;
            if (enabled) {
              // Attach live_orders stream ONLY when KDS is enabled
              _kdsStream = restRef
                  .collection('live_orders')
                  .where(
                    'kitchenStatus',
                    whereIn: ['received', 'preparing', 'ready'],
                  )
                  .snapshots();
            }
          });
        })
        .catchError((_) {
          if (!mounted) return;
          setState(() {
            _isLoadingKdsStatus = false;
            _isKdsEnabled = false;
          });
        });
  }

  Future<void> _advanceStatus(DocumentReference ref, String current) async {
    String next = 'preparing';
    if (current == 'preparing') next = 'ready';
    if (current == 'ready') next = 'served';
    await ref.update({'kitchenStatus': next});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF12131A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1B1D27),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Row(
          children: [
            const Icon(Icons.soup_kitchen_rounded, color: Colors.amber),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _restName,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
      ),
      body: _isLoadingKdsStatus
          ? const Center(child: CircularProgressIndicator(color: Colors.amber))
          : (!_isKdsEnabled || _kdsStream == null)
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.soup_kitchen_rounded,
                      size: 56,
                      color: Colors.white38,
                    ),
                    SizedBox(height: 16),
                    Text(
                      "Kitchen Display (KDS) is currently disabled by the restaurant.",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : StreamBuilder<QuerySnapshot>(
              stream: _kdsStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  );
                }

                final docs =
                    List<QueryDocumentSnapshot>.from(snapshot.data?.docs ?? [])
                      ..sort((a, b) {
                        final aMap = a.data() as Map<String, dynamic>? ?? {};
                        final bMap = b.data() as Map<String, dynamic>? ?? {};
                        final aTime =
                            (aMap['time'] as Timestamp?)
                                ?.millisecondsSinceEpoch ??
                            0;
                        final bTime =
                            (bMap['time'] as Timestamp?)
                                ?.millisecondsSinceEpoch ??
                            0;
                        return aTime.compareTo(bTime);
                      });

                final filtered = _filter == 'all'
                    ? docs
                    : docs.where((d) {
                        final map = d.data() as Map<String, dynamic>? ?? {};
                        return (map['kitchenStatus'] ?? 'received') == _filter;
                      }).toList();

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _filterChip('all', 'All Active (${docs.length})'),
                            const SizedBox(width: 8),
                            _filterChip('received', 'New'),
                            const SizedBox(width: 8),
                            _filterChip('preparing', 'Preparing'),
                            const SizedBox(width: 8),
                            _filterChip('ready', 'Ready'),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                "All caught up! No pending kitchen orders.",
                                style: GoogleFonts.poppins(
                                  color: Colors.white54,
                                  fontSize: 15,
                                ),
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                final int cols = constraints.maxWidth > 1000
                                    ? 3
                                    : (constraints.maxWidth > 650 ? 2 : 1);
                                return GridView.builder(
                                  padding: const EdgeInsets.all(16),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: cols,
                                        crossAxisSpacing: 14,
                                        mainAxisSpacing: 14,
                                        mainAxisExtent: 300,
                                      ),
                                  itemCount: filtered.length,
                                  itemBuilder: (context, index) {
                                    final doc = filtered[index];
                                    final data =
                                        doc.data() as Map<String, dynamic>? ??
                                        {};
                                    return _buildOrderCard(doc.reference, data);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
    );
  }

  Widget _filterChip(String key, String label) {
    final selected = _filter == key;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: Colors.amber,
      backgroundColor: const Color(0xFF1F2230),
      labelStyle: GoogleFonts.poppins(
        color: selected ? Colors.black : Colors.white70,
        fontWeight: FontWeight.w700,
        fontSize: 12.5,
      ),
      onSelected: (_) => setState(() => _filter = key),
    );
  }

  Widget _buildOrderCard(DocumentReference ref, Map<String, dynamic> data) {
    final String tableName = (data['tableName'] ?? 'Table').toString();
    final String status = (data['kitchenStatus'] ?? 'received').toString();
    final String overallNote = (data['overallNote'] ?? '').toString().trim();
    final Timestamp? time = data['time'] as Timestamp?;
    final Map<String, dynamic> itemsMap = Map<String, dynamic>.from(
      data['items'] ?? {},
    );

    Color accent = Colors.blueAccent;
    String actionLabel = "Start Preparing";
    if (status == 'preparing') {
      accent = Colors.orange;
      actionLabel = "Mark Ready";
    } else if (status == 'ready') {
      accent = Colors.green;
      actionLabel = "Mark Served";
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1D27),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.6), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                tableName,
                style: GoogleFonts.poppins(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              _OrderElapsedBadge(createdAt: time),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            status.toUpperCase(),
            style: GoogleFonts.poppins(
              color: accent,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
            ),
          ),
          const Divider(color: Colors.white12, height: 18),
          Expanded(
            child: ListView(
              children: [
                ...itemsMap.entries.map((entry) {
                  final val = entry.value;
                  final int qty = (val is Map)
                      ? (int.tryParse(val['quantity']?.toString() ?? '1') ?? 1)
                      : (int.tryParse(val.toString()) ?? 1);
                  final String note = (val is Map)
                      ? (val['note']?.toString().trim() ?? '')
                      : '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "${qty}x  ${entry.key}",
                          style: GoogleFonts.poppins(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (note.isNotEmpty)
                          Text(
                            "   Note: $note",
                            style: GoogleFonts.poppins(
                              color: Colors.amberAccent,
                              fontSize: 11.5,
                            ),
                          ),
                      ],
                    ),
                  );
                }),
                if (overallNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      "Kitchen Note: $overallNote",
                      style: GoogleFonts.poppins(
                        color: Colors.orangeAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: ElevatedButton(
              onPressed: () => _advanceStatus(ref, status),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                actionLabel,
                style: GoogleFonts.poppins(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Isolated 1-second timer badge (Green 0-10m, Orange 10-20m, Red 20m+) — zero full-screen flicker
class _OrderElapsedBadge extends StatefulWidget {
  final Timestamp? createdAt;
  const _OrderElapsedBadge({required this.createdAt});

  @override
  State<_OrderElapsedBadge> createState() => _OrderElapsedBadgeState();
}

class _OrderElapsedBadgeState extends State<_OrderElapsedBadge> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mins = widget.createdAt == null
        ? 0
        : DateTime.now().difference(widget.createdAt!.toDate()).inMinutes;
    final Color bg = mins >= 20
        ? Colors.red.shade700
        : (mins >= 10 ? Colors.orange.shade800 : Colors.green.shade700);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        "${mins}m ago",
        style: GoogleFonts.poppins(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
