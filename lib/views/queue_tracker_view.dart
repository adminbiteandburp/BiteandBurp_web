import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

class QueueTrackerView extends StatelessWidget {
  final String hotelId;
  final String queueId;

  const QueueTrackerView({
    super.key,
    required this.hotelId,
    required this.queueId,
  });

  @override
  Widget build(BuildContext context) {
    final restRef = FirebaseFirestore.instance
        .collection('restaurants')
        .doc(hotelId);

    return Scaffold(
      body: StreamBuilder(
        stream: restRef.snapshots(),
        builder: (context, restSnap) {
          final restData = restSnap.data?.data() ?? {};
          final String restName =
              (restData['website_display_name']?.toString().trim().isNotEmpty ??
                  false)
              ? restData['website_display_name'].toString().trim()
              : (restData['name']?.toString().trim() ?? 'Restaurant');

          return StreamBuilder(
            stream: restRef.collection('queue').doc(queueId).snapshots(),
            builder: (context, mySnap) {
              if (mySnap.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final myData = mySnap.data?.data();
              if (myData == null) {
                return Center(
                  child: Text(
                    "Queue ticket not found or expired.",
                    style: GoogleFonts.poppins(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }

              final String dayKey = (myData['dayKey'] ?? '').toString();
              final int myToken = (myData['tokenNumber'] as num?)?.toInt() ?? 0;
              final String tokenLabel = (myData['tokenLabel'] ?? 'Q-01')
                  .toString();
              final String name = (myData['name'] ?? 'Guest').toString();
              final int guests = (myData['guestCount'] as num?)?.toInt() ?? 2;
              final String status = (myData['status'] ?? 'waiting').toString();

              return StreamBuilder(
                stream: restRef
                    .collection('queue')
                    .where('dayKey', isEqualTo: dayKey)
                    .snapshots(),
                builder: (context, allSnap) {
                  final allDocs = allSnap.data?.docs ?? [];
                  int aheadCount = 0;
                  String currentlySeating = '-';
                  int highestSeatingToken = 0;

                  for (final d in allDocs) {
                    final dt = d.data();
                    final st = (dt['status'] ?? 'waiting').toString();
                    final tn = (dt['tokenNumber'] as num?)?.toInt() ?? 0;
                    if ((st == 'waiting' || st == 'called') && tn < myToken) {
                      aheadCount++;
                    }
                    if ((st == 'called' || st == 'seated') &&
                        tn > highestSeatingToken) {
                      highestSeatingToken = tn;
                      currentlySeating = (dt['tokenLabel'] ?? 'Q-$tn')
                          .toString();
                    }
                  }

                  final int position = aheadCount + 1;
                  final int estMins = position * 5;

                  Color badgeColor = Colors.deepPurple;
                  String statusHeadline = "You are #$position in line";
                  String statusSub = "Estimated wait: ~$estMins mins";

                  if (status == 'called') {
                    badgeColor = Colors.orange.shade800;
                    statusHeadline = "Your Table is Ready!";
                    statusSub = "Please come to the host desk within 5 mins";
                  } else if (status == 'seated') {
                    badgeColor = Colors.green.shade700;
                    statusHeadline = "You're Seated!";
                    statusSub =
                        "Assigned Table: ${myData['assignedTableName'] ?? 'Ready'}";
                  } else if (status == 'skipped') {
                    badgeColor = Colors.red.shade700;
                    statusHeadline = "Turn Skipped";
                    statusSub = "Please check with the host desk to re-join.";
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
                              color: Colors.deepPurple.withOpacity(0.12),
                              blurRadius: 24,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              restName.toUpperCase(),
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
                                color: badgeColor.withOpacity(0.12),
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
                                fontSize: 14,
                                color: Colors.black54,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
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
                                  const Divider(height: 18),
                                  _infoRow(
                                    "Currently Seating",
                                    currentlySeating,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),
                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: ElevatedButton.icon(
                                onPressed: () =>
                                    context.push('/browse-menu/$hotelId'),
                                icon: const Icon(Icons.restaurant_menu_rounded),
                                label: Text(
                                  "Browse Menu while you wait",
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
              );
            },
          );
        },
      ),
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
