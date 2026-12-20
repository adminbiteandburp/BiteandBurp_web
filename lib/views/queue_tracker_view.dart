import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

class QueueTrackerView extends StatefulWidget {
  final String hotelId;
  final String queueId;

  const QueueTrackerView({
    super.key,
    required this.hotelId,
    required this.queueId,
  });

  @override
  State<QueueTrackerView> createState() => _QueueTrackerViewState();
}

class _QueueTrackerViewState extends State<QueueTrackerView> {
  String _restName = 'Restaurant';
  late final Stream<QuerySnapshot> _queueStream;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final todayDayKey =
        "${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";

    final restRef = FirebaseFirestore.instance
        .collection('restaurants')
        .doc(widget.hotelId);

    // 1 one-time read for restaurant name (no real-time listener needed)
    restRef.get().then((doc) {
      final data = doc.data();
      if (data == null || !mounted) return;
      final name =
          (data['website_display_name']?.toString().trim().isNotEmpty ?? false)
          ? data['website_display_name'].toString().trim()
          : (data['name']?.toString().trim() ?? 'Restaurant');
      setState(() => _restName = name);
    });

    // 1 single real-time stream for today's active queue
    _queueStream = restRef
        .collection('queue')
        .where('dayKey', isEqualTo: todayDayKey)
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F3FF),
      body: StreamBuilder<QuerySnapshot>(
        stream: _queueStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final allDocs = snapshot.data?.docs ?? [];
          QueryDocumentSnapshot? myDoc;
          for (final d in allDocs) {
            if (d.id == widget.queueId) {
              myDoc = d;
              break;
            }
          }

          // Doc deleted after Seat In (or expired) -> friendly completion state
          if (myDoc == null) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 440),
                  padding: const EdgeInsets.all(26),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.deepPurple.withValues(alpha: 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _restName.toUpperCase(),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                          color: Colors.deepPurple,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.link_off_rounded,
                          size: 48,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        "Queue Link Expired",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF1E1E2D),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        "This waitlist link is no longer active or has expired.",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 14,
                          color: Colors.black54,
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: () =>
                              context.push('/browse-menu/${widget.hotelId}'),
                          icon: const Icon(Icons.restaurant_menu_rounded),
                          label: Text(
                            "View Menu",
                            style: GoogleFonts.poppins(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.deepPurple,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          final myData = myDoc.data() as Map<String, dynamic>? ?? {};
          final int myToken = (myData['tokenNumber'] as num?)?.toInt() ?? 0;
          final String tokenLabel = (myData['tokenLabel'] ?? 'Q-01').toString();
          final String name = (myData['name'] ?? 'Guest').toString();
          final int guests = (myData['guestCount'] as num?)?.toInt() ?? 2;
          final String status = (myData['status'] ?? 'waiting').toString();

          if (status == 'seated' || status == 'left') {
            final bool isSeated = status == 'seated';
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 440),
                  padding: const EdgeInsets.all(26),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.deepPurple.withValues(alpha: 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _restName.toUpperCase(),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                          color: Colors.deepPurple,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isSeated
                              ? Colors.green.shade50
                              : Colors.red.shade50,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          isSeated
                              ? Icons.check_circle_rounded
                              : Icons.exit_to_app_rounded,
                          size: 48,
                          color: isSeated
                              ? Colors.green.shade700
                              : Colors.red.shade600,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        isSeated ? "You're Seated! 🍽️" : "You Left the Queue",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF1E1E2D),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isSeated
                            ? "Your queue turn is complete. Enjoy your meal!"
                            : "You have left the waitlist and this link has expired. Feel free to rejoin anytime.",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          fontSize: 14,
                          color: Colors.black54,
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: () =>
                              context.push('/browse-menu/${widget.hotelId}'),
                          icon: const Icon(Icons.restaurant_menu_rounded),
                          label: Text(
                            "View Menu",
                            style: GoogleFonts.poppins(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.deepPurple,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          int aheadCount = 0;
          int guestsAhead = 0;
          String currentlyCalling = '-';
          int highestCalledToken = 0;

          for (final d in allDocs) {
            final dt = d.data() as Map<String, dynamic>? ?? {};
            final st = (dt['status'] ?? 'waiting').toString();
            final tn = (dt['tokenNumber'] as num?)?.toInt() ?? 0;
            final gc = (dt['guestCount'] as num?)?.toInt() ?? 2;

            if ((st == 'waiting' || st == 'called') && tn < myToken) {
              aheadCount++;
              guestsAhead += gc;
            }
            if (st == 'called' && tn > highestCalledToken) {
              highestCalledToken = tn;
              currentlyCalling = (dt['tokenLabel'] ?? 'Q-$tn').toString();
            }
          }

          final int position = aheadCount + 1;
          final int estMins = aheadCount == 0 ? 5 : (aheadCount + 1) * 5;

          Color badgeColor = Colors.deepPurple;
          String statusHeadline = aheadCount == 0
              ? "You're Next!"
              : "$aheadCount ${aheadCount == 1 ? 'Party' : 'Parties'} Ahead of You";
          String statusSub = aheadCount == 0
              ? "0 parties ahead • Please stay near the desk (~5 mins)"
              : "Position #$position ($guestsAhead guests ahead) • Est. ~$estMins mins";

          if (status == 'called') {
            badgeColor = Colors.orange.shade800;
            statusHeadline = "Your Table is Ready!";
            statusSub = "Please come to the host desk within 5 mins";
          } else if (status == 'skipped') {
            badgeColor = Colors.red.shade700;
            statusHeadline = "Turn Skipped";
            statusSub =
                "Your turn was skipped. Please contact the restaurant desk/staff to be re-added.";
          }

          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 440),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.deepPurple.withValues(alpha: 0.12),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _restName.toUpperCase(),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        color: Colors.deepPurple,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        tokenLabel,
                        style: GoogleFonts.poppins(
                          fontSize: 34,
                          fontWeight: FontWeight.w900,
                          color: badgeColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      statusHeadline,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF1E1E2D),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      statusSub,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        fontSize: 13.5,
                        color: Colors.black54,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (status == 'waiting') ...[
                      const SizedBox(height: 14),
                      _buildQueueVisualDots(aheadCount),
                    ],
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8F9FE),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.grey.shade200),
                      ),
                      child: Column(
                        children: [
                          _infoRow("Guest", "$name ($guests Guests)"),
                          if (status == 'waiting' || status == 'called') ...[
                            const Divider(height: 18),
                            _infoRow(
                              "Ahead of You",
                              aheadCount == 0
                                  ? "None (You're Next!)"
                                  : "$aheadCount ${aheadCount == 1 ? 'party' : 'parties'} ($guestsAhead guests)",
                            ),
                            if (currentlyCalling != '-') ...[
                              const Divider(height: 18),
                              _infoRow("Currently Calling", currentlyCalling),
                            ],
                          ] else if (status == 'skipped') ...[
                            const Divider(height: 18),
                            _infoRow("Status", "Skipped — Contact Staff"),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: () =>
                            context.push('/browse-menu/${widget.hotelId}'),
                        icon: const Icon(Icons.restaurant_menu_rounded),
                        label: Text(
                          status == 'skipped'
                              ? "Browse Menu"
                              : "Browse Menu while you wait",
                          style: GoogleFonts.poppins(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurple,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildQueueVisualDots(int aheadCount) {
    final int visibleAhead = aheadCount.clamp(0, 6);
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        ...List.generate(visibleAhead, (_) {
          return Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.person_rounded,
              size: 16,
              color: Colors.grey.shade600,
            ),
          );
        }),
        if (aheadCount > 6)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              "+${aheadCount - 6}",
              style: GoogleFonts.poppins(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Colors.grey.shade700,
              ),
            ),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.deepPurple,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            "YOU",
            style: GoogleFonts.poppins(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.poppins(
            fontSize: 13,
            color: Colors.black54,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.poppins(
            fontSize: 13.5,
            color: Colors.black87,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}
