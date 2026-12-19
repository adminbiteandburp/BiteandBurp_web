import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

class WaitlistCheckInView extends StatefulWidget {
  final String hotelId;
  const WaitlistCheckInView({super.key, required this.hotelId});

  @override
  State<WaitlistCheckInView> createState() => _WaitlistCheckInViewState();
}

class _WaitlistCheckInViewState extends State<WaitlistCheckInView> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  int _guests = 2;
  String _pref = 'Any';
  bool _submitting = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _joinQueue() async {
    final name = _nameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    if (name.isEmpty || phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please enter your name and phone.")),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final now = DateTime.now();
      final dayKey =
          "${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
      final col = FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .collection('queue');

      final snap = await col.where('dayKey', isEqualTo: dayKey).get();
      int maxToken = 0;
      for (final d in snap.docs) {
        final t = (d.data()['tokenNumber'] as num?)?.toInt() ?? 0;
        if (t > maxToken) maxToken = t;
      }

      final nextToken = maxToken + 1;
      final tokenLabel = 'Q-${nextToken.toString().padLeft(2, '0')}';

      final docRef = await col.add({
        'tokenNumber': nextToken,
        'tokenLabel': tokenLabel,
        'dayKey': dayKey,
        'name': name,
        'phone': phone,
        'guestCount': _guests,
        'seatingPref': _pref,
        'status': 'waiting',
        'createdAt': FieldValue.serverTimestamp(),
        'calledAt': null,
        'seatedAt': null,
        'skippedAt': null,
        'assignedTableId': null,
        'assignedTableName': null,
        'source': 'qr_self',
      });

      if (mounted) {
        context.go('/queue/${widget.hotelId}/${docRef.id}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Could not join waitlist: $e")));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F3FF),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Join Live Waitlist",
                  style: GoogleFonts.poppins(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: Colors.deepPurple,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    labelText: "Your Name",
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: "WhatsApp Number",
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "Guests",
                      style: GoogleFonts.poppins(fontWeight: FontWeight.w700),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _guests > 1
                              ? () => setState(() => _guests--)
                              : null,
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Text(
                          "$_guests",
                          style: GoogleFonts.poppins(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        IconButton(
                          onPressed: () => setState(() => _guests++),
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: ['Any', 'Indoor', 'AC', 'Outdoor'].map((p) {
                    final sel = _pref == p;
                    return ChoiceChip(
                      label: Text(p),
                      selected: sel,
                      selectedColor: Colors.deepPurple,
                      labelStyle: TextStyle(
                        color: sel ? Colors.white : Colors.black87,
                      ),
                      onSelected: (_) => setState(() => _pref = p),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _submitting ? null : _joinQueue,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.deepPurple,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      _submitting ? "Joining..." : "Get My Queue Token",
                      style: GoogleFonts.poppins(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
