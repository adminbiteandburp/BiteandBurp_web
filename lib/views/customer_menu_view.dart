import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:convert';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import 'dart:async';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CustomerMenuView extends StatefulWidget {
  final String hotelId;
  final String tableId;
  final String? urlKey;
  final bool browseOnly;

  const CustomerMenuView({
    super.key,
    required this.hotelId,
    required this.tableId,
    this.urlKey,
    this.browseOnly = false,
  });

  @override
  State<CustomerMenuView> createState() => _CustomerMenuViewState();
}

bool isPlacingOrderLock =
    false; // Add this variable inside _CustomerMenuViewState

class _CustomerMenuViewState extends State<CustomerMenuView> {
  // 🌟 APP NAVIGATION STATE
  bool isWelcomeScreen = true;
  DateTime? _lastWaiterCallAt;
  int _currentIndex = 1; // 0=Home, 1=Menu, 2=Orders, 3=PayBill
  int currentStep = 0; // 0=Home, 4=ReviewPage, 1,2,3 for tabs
  String selectedCategory = "All";
  String searchQuery = "";
  String? selectedVariant;
  List<String> selectedAddOns = [];
  Map<String, String> categoryNameMap = {};

  // 🌟 CUSTOMER SESSION VARIABLES
  String customerName = "";
  String customerPhone = "";
  String realFirebaseTableId =
      ""; // 🌟 FIX: Asli ID (t16...) save karne ke liye

  // 🌟 SECURITY VARIABLES
  bool isTableOccupiedByOthers = false;
  bool isValidatingKey = true;
  bool isKeyValid = false;
  String? initialUrlKey;
  StreamSubscription<DocumentSnapshot>? _tableStatusSubscription;

  @override
  void dispose() {
    _tableStatusSubscription?.cancel();
    super.dispose();
  }

  // 🌟 FIX: This runs when user manually changes URL parameters without refreshing!
  @override
  void didUpdateWidget(CustomerMenuView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tableId != oldWidget.tableId ||
        widget.urlKey != oldWidget.urlKey) {
      _tableStatusSubscription?.cancel();
      _clearSessionData();
      setState(() {
        isValidatingKey = true;
        isKeyValid = false;
      });
      _validateTableKey();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.browseOnly) {
      currentStep = 1;
      _currentIndex = 1;
    }
    _validateTableKey(); // 🌟 SECURITY: Check URL tampering
    if (!widget.browseOnly) {
      _loadSessionData(); // 💾 Restore session on startup
    }
    _fetchLiveMenu(); // 🌟 Bridge Connect: Live data fetch start
  }

  // 🌟 SECURITY: Anti-Tamper Key Verification
  Future<void> _validateTableKey() async {
    if (widget.browseOnly) {
      if (mounted) {
        setState(() {
          isKeyValid = true;
          isValidatingKey = false;
        });
      }
      return;
    }
    try {
      // 🌟 FIX: Directly use strictly passed key from GoRouter
      String? urlKey = widget.urlKey;
      initialUrlKey = urlKey; // 🌟 Store for real-time monitoring

      if (urlKey == null || urlKey.isEmpty) {
        if (mounted)
          setState(() {
            isKeyValid = false;
            isValidatingKey = false;
          });
        return;
      }

      // 🌟 FIX 2: Find table by 'name' instead of 'document ID'
      String expectedTableName =
          widget.tableId; // 🌟 FIX: Use tableId instead of tableNumber
      if (!expectedTableName.toLowerCase().contains('table')) {
        expectedTableName =
            'Table ${widget.tableId}'; // fallback if only '5' comes
      }

      var querySnapshot = await FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .collection('tables')
          .where('name', isEqualTo: expectedTableName)
          .limit(1)
          .get();

      if (querySnapshot.docs.isNotEmpty &&
          querySnapshot.docs.first.data()['key'] == urlKey) {
        realFirebaseTableId =
            querySnapshot.docs.first.id; // 🌟 FIX: Asli ID save kar li

        final tableData = querySnapshot.docs.first.data();
        final bool docOccupied =
            tableData['isOccupied'] == true ||
            (tableData['kots'] != null &&
                (tableData['kots'] as List).isNotEmpty);

        final prefs = await SharedPreferences.getInstance();
        await _getOrCreateDeviceSessionId();
        final String savedPhone =
            prefs.getString('custPhone_${widget.tableId}') ?? '';
        final String savedOrdersRaw =
            prefs.getString('placedOrders_${widget.tableId}') ?? '';
        final bool hasSavedOrders =
            savedOrdersRaw.trim().length > 2 && savedOrdersRaw.trim() != '[]';
        final bool ownedByMe = _isTableOwnedByMe(
          tableData,
          fallbackPhone: savedPhone,
          hasSavedOrders: hasSavedOrders,
        );

        if (mounted)
          setState(() {
            isKeyValid = true;
            isValidatingKey = false;
            // 🌟 NAYA: Check if table is occupied AND does NOT belong to this device/customer
            isTableOccupiedByOthers = docOccupied && !ownedByMe;
          });
        _listenToTableStatus(); // 🌟 FIX: Start listening NOW when ID is known
      } else {
        if (mounted)
          setState(() {
            isKeyValid = false;
          });
      }
    } catch (e) {
      if (mounted)
        setState(() {
          isKeyValid = false;
          isValidatingKey = false;
        });
    }
  }

  // 🌟 FETCH LIVE MENU FROM FIRESTORE (SAFE PARSING)
  void _fetchLiveMenu() {
    // 🌟 Listen to Categories collection to map Category IDs to human-readable names
    FirebaseFirestore.instance
        .collection('restaurants')
        .doc(widget.hotelId)
        .collection('categories')
        .snapshots()
        .listen((catSnapshot) {
          Map<String, String> newCategoryMap = {};
          for (var doc in catSnapshot.docs) {
            var cData = doc.data();
            String name =
                cData['name'] ??
                cData['categoryName'] ??
                cData['title'] ??
                doc.id;
            newCategoryMap[doc.id] = name;
          }
          if (mounted) {
            setState(() {
              categoryNameMap = newCategoryMap;
            });
          }
        });

    FirebaseFirestore.instance
        .collection('restaurants')
        .doc(widget.hotelId)
        .collection('products')
        .snapshots()
        .listen((snapshot) {
          if (!mounted) return;

          List<MenuItem> fetchedItems = [];

          for (var doc in snapshot.docs) {
            var data = doc.data();
            if (data['isAvailable'] == false) continue;

            Map<String, double> parsedVariants = {};
            if (data['variants'] != null) {
              try {
                if (data['variants'] is Map) {
                  (data['variants'] as Map).forEach(
                    (k, v) => parsedVariants[k.toString()] =
                        double.tryParse(v.toString()) ?? 0.0,
                  );
                } else if (data['variants'] is List) {
                  for (var v in data['variants']) {
                    if (v is Map && v['name'] != null && v['price'] != null) {
                      parsedVariants[v['name'].toString()] =
                          double.tryParse(v['price'].toString()) ?? 0.0;
                    }
                  }
                }
              } catch (e) {
                debugPrint('Variant parse error: $e');
              }
            }

            Map<String, double> parsedAddons = {};
            final addonData = data['addons'] ?? data['addOns'];
            if (addonData != null) {
              try {
                if (addonData is Map) {
                  (addonData as Map).forEach(
                    (k, v) => parsedAddons[k.toString()] =
                        double.tryParse(v.toString()) ?? 0.0,
                  );
                } else if (addonData is List) {
                  for (var a in addonData) {
                    if (a is Map && a['name'] != null && a['price'] != null) {
                      parsedAddons[a['name'].toString()] =
                          double.tryParse(a['price'].toString()) ?? 0.0;
                    }
                  }
                }
              } catch (e) {
                debugPrint('Addon parse error: $e');
              }
            }

            // Safe Price parsing
            double safePrice = 0.0;
            if (data['price'] != null) {
              safePrice = double.tryParse(data['price'].toString()) ?? 0.0;
            }

            // Safe Veg parsing
            bool safeVeg = true;
            if (data['isVeg'] != null) {
              safeVeg = data['isVeg'].toString().toLowerCase() == 'true';
            } else if (data['dietaryPref'] != null) {
              safeVeg =
                  data['dietaryPref'].toString().toLowerCase() != 'non-veg';
            } else if (data['foodType'] != null) {
              // 🌟 NAYA: Add foodType check just in case legacy items use it
              safeVeg = data['foodType'].toString().toLowerCase() != 'non-veg';
            }

            // 🌟 Category Name Resolution: Checks explicit name -> mapped name -> fallback

            // 🌟 Category Name Resolution: Checks explicit name -> mapped name -> fallback
            String rawId = (data['categoryId'] ?? '').toString();
            String rawCat = (data['category'] ?? '').toString();
            String resolvedCategory =
                data['categoryName'] ??
                categoryNameMap[rawId] ??
                categoryNameMap[rawCat] ??
                (rawCat.isNotEmpty && rawCat != rawId ? rawCat : null) ??
                (categoryNameMap.containsKey(rawId)
                    ? categoryNameMap[rawId]
                    : null) ??
                'Others';

            fetchedItems.add(
              MenuItem(
                id: doc.id,
                name: data['name'] ?? 'Unknown Item',
                price: safePrice,
                description: data['description'] ?? '',
                calories: data['calories']?.toString() ?? '',
                weight: data['weight']?.toString() ?? '',
                isVeg: safeVeg,
                category: resolvedCategory,
                variants: parsedVariants,
                addOns: parsedAddons,
              ),
            );
          }

          // 🌟 FIX: Injecting Mock Items ONLY for Localhost / Debug Mode
          if (kDebugMode) {
            final List<Map<String, dynamic>> mockItems = [
              {
                "id": "mock_1",
                "name": "Mock Test Burger",
                "price": 30.0,
                "category": "Testing",
                "isVeg": true,
                "variants": [
                  {
                    "name": "Small",
                    "price": 30.0,
                  }, // 🌟 FIX: Made absolute price
                  {
                    "name": "Medium",
                    "price": 45.0,
                  }, // 🌟 FIX: Made absolute price
                ],
                "addOns": [
                  {"name": "Extra Cheese", "price": 10.0},
                ],
              },
              {
                "id": "mock_2",
                "name": "Mock Test Pizza",
                "price": 30.0,
                "category": "Testing",
                "isVeg": true,
                "variants": [
                  {
                    "name": "Regular",
                    "price": 30.0,
                  }, // 🌟 FIX: Made absolute price
                  {
                    "name": "Cheese Burst",
                    "price": 150.0,
                  }, // 🌟 FIX: Made absolute price
                ],
                "addOns": [
                  {"name": "Olives", "price": 15.0},
                ],
              },
              {
                "id": "mock_3",
                "name": "Mock Test Pasta",
                "price": 30.0,
                "category": "Testing",
                "isVeg": true,
                "variants": [
                  {"name": "Half", "price": 0.0},
                  {"name": "Full", "price": 40.0},
                ],
                "addOns": [
                  {"name": "Garlic Bread", "price": 25.0},
                ],
              },
              {
                "id": "mock_4",
                "name": "Mock Test Coffee",
                "price": 30.0,
                "category": "Testing",
                "isVeg": true,
                "variants": [
                  {"name": "Hot", "price": 0.0},
                  {"name": "Frappe", "price": 30.0},
                ],
                "addOns": [
                  {"name": "Extra Shot", "price": 20.0},
                ],
              },
              {
                "id": "mock_5",
                "name": "Mock Test Shake",
                "price": 30.0,
                "category": "Testing",
                "isVeg": true,
                "variants": [
                  {"name": "Classic", "price": 0.0},
                  {"name": "Freakshake", "price": 100.0},
                ],
                "addOns": [
                  {"name": "Ice Cream Scoop", "price": 20.0},
                ],
              },
            ];
            // 🌟 FIX: Used a traditional for-loop with strict type-casting to solve the closure type error
            for (var item in mockItems) {
              Map<String, double> vMap = {};
              if (item['variants'] != null) {
                // <-- Yahan opening bracket '{' add kiya gaya hai
                for (var v in (item['variants'] as List)) {
                  vMap[v['name'].toString()] = (v['price'] as num).toDouble();
                }
              }

              Map<String, double> aMap = {};
              if (item['addOns'] != null) {
                for (var a in (item['addOns'] as List)) {
                  aMap[a['name'].toString()] = (a['price'] as num).toDouble();
                }
              }

              fetchedItems.add(
                MenuItem(
                  id: item['id'].toString(),
                  name: item['name'].toString(),
                  price: (item['price'] as num).toDouble(),
                  isVeg: item['isVeg'] == true,
                  category: item['category'].toString(),
                  variants: vMap,
                  addOns: aMap,
                ),
              );
            }
          }

          setState(() {
            dummyItems = fetchedItems;
          });
        });
  }

  String _deviceSessionId = '';

  Future<String> _getOrCreateDeviceSessionId() async {
    if (_deviceSessionId.isNotEmpty) return _deviceSessionId;
    final prefs = await SharedPreferences.getInstance();
    String? existing = prefs.getString('bnb_device_session_id');
    if (existing == null || existing.isEmpty) {
      existing = 'WEB_${DateTime.now().microsecondsSinceEpoch}';
      await prefs.setString('bnb_device_session_id', existing);
    }
    _deviceSessionId = existing;
    return existing;
  }

  bool _isTableOwnedByMe(
    Map<String, dynamic> data, {
    String? fallbackPhone,
    bool hasSavedOrders = false,
  }) {
    if (isPlacingOrderLock) return true;

    final String tableSessionId = (data['occupiedSessionId'] ?? '')
        .toString()
        .trim();
    if (tableSessionId.isNotEmpty && _deviceSessionId.isNotEmpty) {
      if (tableSessionId == _deviceSessionId) return true;
    }

    final String tablePhone = (data['customerPhone'] ?? '').toString().trim();
    final String myPhone = customerPhone.trim().isNotEmpty
        ? customerPhone.trim()
        : (fallbackPhone ?? '').trim();
    if (tablePhone.isNotEmpty && myPhone.isNotEmpty) {
      if (tablePhone == myPhone) return true;
    }

    if (tableSessionId.isEmpty && (placedOrders.isNotEmpty || hasSavedOrders)) {
      return true;
    }

    return false;
  }

  // 💾 SAVING LOGIC: Call this inside every setState that changes cart/orders
  Future<void> _saveSessionData() async {
    final prefs = await SharedPreferences.getInstance();
    await _getOrCreateDeviceSessionId();
    await prefs.setString('cart_${widget.tableId}', jsonEncode(cart));
    await prefs.setString(
      'itemPrices_${widget.tableId}',
      jsonEncode(itemPrices),
    );
    await prefs.setString(
      'placedOrders_${widget.tableId}',
      jsonEncode(placedOrders),
    );

    // Save session credentials
    await prefs.setString('custName_${widget.tableId}', customerName);
    await prefs.setString('custPhone_${widget.tableId}', customerPhone);
  }

  // 💾 LOADING LOGIC: Restores data if browser refreshes
  Future<void> _loadSessionData() async {
    final prefs = await SharedPreferences.getInstance();
    await _getOrCreateDeviceSessionId();
    final savedCart = prefs.getString('cart_${widget.tableId}');
    final savedPrices = prefs.getString('itemPrices_${widget.tableId}');
    final savedOrders = prefs.getString('placedOrders_${widget.tableId}');

    final savedName = prefs.getString('custName_${widget.tableId}');
    final savedPhone = prefs.getString('custPhone_${widget.tableId}');

    setState(() {
      if (savedName != null) customerName = savedName;
      if (savedPhone != null) customerPhone = savedPhone;

      if (savedCart != null) {
        final decodedMap = jsonDecode(savedCart) as Map<String, dynamic>;
        cart = decodedMap.map((key, value) => MapEntry(key, value as int));
      }
      if (savedPrices != null) {
        final decodedPrices = jsonDecode(savedPrices) as Map<String, dynamic>;
        itemPrices = decodedPrices.map(
          (key, value) => MapEntry(key, (value as num).toDouble()),
        );
      }
      if (savedOrders != null) {
        final decodedOrders = jsonDecode(savedOrders) as List<dynamic>;
        placedOrders = decodedOrders
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      }
      if (placedOrders.isNotEmpty) {
        isTableOccupiedByOthers = false;
      }
    });
  }

  // 🧹 AUTO-CLEANUP: Jab admin table khali kare toh web app apne aap saaf ho jaye
  Future<void> _clearSessionData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('cart_${widget.tableId}');
    await prefs.remove('itemPrices_${widget.tableId}');
    await prefs.remove('placedOrders_${widget.tableId}');

    // Clear session credentials remotely
    await prefs.remove('custName_${widget.tableId}');
    await prefs.remove('custPhone_${widget.tableId}');

    if (mounted) {
      setState(() {
        cart.clear();
        itemPrices.clear();
        itemNotes.clear();
        showNoteField.clear();
        placedOrders.clear();
        billRequested = false;
        overallNote = "";
        customerName = "";
        customerPhone = "";

        // Welcome screen par push kardo!
        currentStep = 0;
        _currentIndex = 0;
        isWelcomeScreen = true;
      });
    }
  }

  // 🌟 REAL-TIME TABLE STATUS LISTENER
  void _listenToTableStatus() {
    if (realFirebaseTableId.isEmpty) return;

    _tableStatusSubscription = FirebaseFirestore.instance
        .collection('restaurants')
        .doc(widget.hotelId)
        .collection('tables')
        .doc(realFirebaseTableId) // 🌟 FIX: Use Exact DB Document ID
        .snapshots()
        .listen((snapshot) {
          if (!mounted) return;

          final data = snapshot.data() as Map<String, dynamic>?;
          if (data == null) return;

          // 🌟 NAYA: Real-time Occupied Check (never lock the customer who placed the order)
          final bool docOccupied =
              data['isOccupied'] == true ||
              (data['kots'] != null && (data['kots'] as List).isNotEmpty);
          final bool ownedByMe = _isTableOwnedByMe(data);

          if (docOccupied && !ownedByMe) {
            setState(() => isTableOccupiedByOthers = true);
          } else if (isTableOccupiedByOthers) {
            setState(() => isTableOccupiedByOthers = false);
          }

          // Dono fields check karo: POS app wala 'isOccupied' bhi aur string 'status' bhi
          // FIX: Cooldown/Lock Logic for new customers
          final isTableFree =
              !isPlacingOrderLock && // Skip wiping if we are actively placing an order
              (data['isOccupied'] == false || data['status'] == 'Available');

          // 🌟 FIX: Sirf unlogo ko nikalo jinhone actual order (placedOrders) kiya ho aur table free ho gayi ho
          if (isTableFree && placedOrders.isNotEmpty) {
            _clearSessionData();
            setState(() {
              isKeyValid =
                  false; // Sends user to "Access Denied / Session Ended" screen
            });

            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text("Session ended. Thank you for dining!"),
                backgroundColor: Colors.blueAccent,
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        });
  }

  // 🌟 LIVE MENU DATA LIST
  List<MenuItem> dummyItems =
      []; // Ab yeh khali rahega aur Firestore se dynamically bharega

  List<String> get dynamicCategories {
    final Set<String> cats = {"All"};
    for (var item in dummyItems) {
      cats.add(item.category);
    }
    return cats.toList();
  }

  // 🌟 CART & SESSION STATE
  Map<String, int> cart = {};
  Map<String, double> itemPrices = {};
  Map<String, String> itemNotes = {};
  Map<String, bool> showNoteField = {};
  String overallNote = "";
  bool showOverallNote = false; // Added for slim UI

  // 🌟 ACTIVE ORDERS
  List<Map<String, dynamic>> placedOrders = [];
  bool billRequested = false;
  bool isPlacingOrder = false;

  // (Background animation variables removed to prevent unused_field warnings)

  // 🌟 AI REVIEW SYSTEM
  int selectedStars = 0;
  TextEditingController reviewController = TextEditingController();
  final Random _random = Random();

  double get cartTotal {
    double total = 0;
    cart.forEach((name, qty) => total += (itemPrices[name] ?? 0) * qty);
    return total;
  }

  double get grandTotal {
    double total = 0;
    for (var order in placedOrders) {
      total += ((order['subtotal'] ?? 0.0) as num).toDouble();
    }
    return total;
  }

  // 🌟 NAYA FUNCTION: Premium Item Card Builder (Saffron Bistro Style)
  Widget _buildPremiumItemCard(dynamic item, int qty) {
    bool isExpanded = false; // 🌟 FIX: Local state variable for Read More

    return StatefulBuilder(
      builder: (context, setCardState) {
        return Container(
          margin: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 10,
          ), // 🌟 FIX: Tighter outer margin
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.deepPurple.withOpacity(0.25),
              width: 1.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. LARGE FULL-WIDTH IMAGE
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      height: 125,
                      child: getSmartIcon(item.name),
                    ),
                  ),
                  // Veg/Non-Veg Tag on Image
                  Positioned(
                    top: 15,
                    left: 15,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: const [
                          BoxShadow(color: Colors.black12, blurRadius: 4),
                        ],
                      ),
                      child: Icon(
                        Icons.circle,
                        size: 14,
                        color: item.isVeg ? Colors.green : Colors.red,
                      ),
                    ),
                  ),
                ],
              ),

              // 2. ITEM DETAILS & ACTIONS
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  14,
                ), // 🌟 FIX: Tighter inner padding
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: GoogleFonts.cormorantGaramond(
                        // 🌟 FIX: Premium Heading Font
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1A1B2F),
                        height: 1.1,
                      ),
                    ),
                    if (item.description != null &&
                        item.description!.isNotEmpty) ...[
                      const SizedBox(height: 4), // 🌟 FIX: Reduced gap
                      Text(
                        item.description!,
                        maxLines: isExpanded
                            ? null
                            : 2, // 🌟 FIX: Dynamic max lines
                        overflow: isExpanded
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(
                          // 🌟 FIX: Premium Body Font
                          fontSize: 12,
                          color: Colors.grey.shade600,
                          height: 1.35,
                        ),
                      ),
                      if (item.description!.length > 50) ...[
                        const SizedBox(height: 2),
                        GestureDetector(
                          onTap: () {
                            setCardState(() {
                              isExpanded = !isExpanded; // 🌟 FIX: Toggle logic
                            });
                          },
                          child: Text(
                            isExpanded ? "Read less" : "Read more...",
                            style: GoogleFonts.poppins(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.deepPurple,
                            ),
                          ),
                        ),
                      ],
                      // 🌟 COMPACT CALORIES & WEIGHT UI (Displays when expanded)
                      if (isExpanded &&
                          (item.calories.isNotEmpty ||
                              item.weight.isNotEmpty)) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (item.calories.isNotEmpty) ...[
                              Icon(
                                Icons.local_fire_department,
                                size: 14,
                                color: Colors.orange.shade700,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                item.calories.contains('kcal')
                                    ? item.calories
                                    : "${item.calories} kcal",
                                style: GoogleFonts.poppins(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ],
                            if (item.calories.isNotEmpty &&
                                item.weight.isNotEmpty)
                              const SizedBox(width: 12),
                            if (item.weight.isNotEmpty) ...[
                              Icon(
                                Icons.scale,
                                size: 14,
                                color: Colors.blue.shade600,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                item.weight,
                                style: GoogleFonts.poppins(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                    const SizedBox(
                      height: 8,
                    ), // 🌟 FIX: Tighter gap above price
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "₹${item.price.toStringAsFixed(0)}",
                          style: GoogleFonts.poppins(
                            // 🌟 FIX: Premium Price/Rupee Font
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1A1B2F),
                          ),
                        ),

                        // 3. SMART INLINE ADD / QTY BUTTON (Hidden in View-Only Browse Mode)
                        if (!widget.browseOnly)
                          qty == 0
                              ? InkWell(
                                  onTap: () {
                                    if (item.variants.isNotEmpty ||
                                        item.addOns.isNotEmpty) {
                                      showVariantsPopup(item);
                                    } else {
                                      _updateCart(item.name, item.price, 1);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(30),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 26,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.deepPurple,
                                      borderRadius: BorderRadius.circular(30),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.deepPurple.withOpacity(
                                            0.3,
                                          ),
                                          blurRadius: 8,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: const Text(
                                      "ADD",
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    border: Border.all(
                                      color: Colors.deepPurple,
                                      width: 1.5,
                                    ),
                                    borderRadius: BorderRadius.circular(30),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(
                                          Icons.remove,
                                          color: Colors.deepPurple,
                                          size: 20,
                                        ),
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 36,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () => _updateCart(
                                          item.name,
                                          item.price,
                                          -1,
                                        ),
                                      ),
                                      Text(
                                        "$qty",
                                        style: GoogleFonts.poppins(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.deepPurple,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.add,
                                          color: Colors.deepPurple,
                                          size: 20,
                                        ),
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 36,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () => _updateCart(
                                          item.name,
                                          item.price,
                                          1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _updateCart(String itemName, double price, int change) {
    // Removed billRequested check here so user can order again even if bill is generated
    setState(() {
      int currentQty = cart[itemName] ?? 0;
      int newQty = currentQty + change;
      if (newQty <= 0) {
        cart.remove(itemName);
        itemNotes.remove(itemName);
        showNoteField.remove(itemName);
      } else {
        cart[itemName] = newQty;
        itemPrices[itemName] = price;
        itemNotes.putIfAbsent(itemName, () => "");
        showNoteField.putIfAbsent(itemName, () => false);
      }
    });
    _saveSessionData(); // 🔥 Instantly saves to local storage
  }

  // 🌟 AUTHENTIC RESTAURANT DINING REVIEW GENERATOR (55+ Templates)
  void _generateAIReview() {
    if (selectedStars == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please select a star rating first!")),
      );
      return;
    }

    final List<String> reviews5 = [
      "Absolutely delicious food! Every dish was freshly prepared, full of flavor, and served piping hot. The staff was super warm and attentive. Definitely coming back with family!",
      "One of the best dining experiences I've had recently. Great taste, generous portions, clean seating, and quick table service. Highly recommended!",
      "Loved every single bite! The spices were perfectly balanced, ingredients tasted super fresh, and the hospitality made us feel right at home.",
      "Amazing food quality and cozy ambience. Everything arrived on time and tasted authentic. Easily our new favorite spot for dinner!",
      "Fantastic flavors, spotless hygiene, and very polite staff. Great value for money and a wonderful place to hang out with friends or family.",
      "Exceeded all expectations! The starters and main course were both mouth-watering, and the presentation was top-notch. 5 stars well deserved!",
      "Truly a hidden gem! Freshly cooked dishes, rich taste, and super friendly service. You can tell they really care about quality.",
      "Had a wonderful meal here today. Warm ambience, quick service, and consistently tasty food. Will definitely recommend this place to everyone!",
      "Every dish we ordered was a hit! Authentic taste, great portion sizes, and very courteous staff. Looking forward to our next visit.",
      "Superb food and a very welcoming vibe. Clean, comfortable, and served hot and fresh. Best place in town for a satisfying meal!",
      "Mouth-watering taste from start to finish! The aroma, seasoning, and freshness of the food were simply outstanding.",
      "Came here for a family dinner and everyone loved it. Great seating comfort, hygienic kitchen standards, and super courteous staff.",
      "Hands down one of the tastiest meals I've had this year. Everything was cooked to perfection and served with a smile.",
      "Great ambience, spotless tables, and lip-smacking dishes. Reasonable pricing for the quality and quantity they serve!",
      "The food here never disappoints! Consistently rich flavors, quick service even on busy evenings, and very welcoming hospitality.",
      "Perfect spot for weekend outings with friends. Delicious starters, flavorful mains, and a really pleasant dining atmosphere.",
      "Fresh, hot, and bursting with authentic taste! You can genuinely feel the care put into every plate.",
      "Impressive service and unforgettable food. The staff made sure we were comfortable throughout our meal. 10/10 experience!",
      "Such a lovely dining place! Clean, peaceful ambience and genuinely delicious food that keeps you coming back.",
      "From the first bite to the last, everything was phenomenal. Generous servings and super friendly staff!",
      "Top-notch taste and hygiene! Every item on our table was fresh, well-spiced, and served right on time.",
      "A must-visit restaurant for food lovers. Incredible flavors, cozy seating, and value for every rupee spent.",
      "Warm hospitality paired with truly delicious food. My whole family enjoyed every dish we ordered!",
      "Brilliant taste and super clean environment. The staff was polite, quick, and very helpful with dish recommendations.",
      "Loved the authentic flavors and generous portions. Easily one of the cleanest and best restaurants around.",
      "Everything we tried was freshly made and super tasty. Great vibe, prompt service, and zero complaints!",
      "An absolute treat for the taste buds! Wonderful ambience, neat presentation, and very attentive service.",
      "Five stars all the way! Delicious food, hygienic surroundings, and a genuinely pleasant dining experience.",
    ];

    final List<String> reviews4 = [
      "Really tasty food and pleasant ambience. Service was prompt and the staff was polite. Will definitely visit again!",
      "Had a great meal with family. Fresh ingredients, good portion sizes, and reasonable prices. A solid choice for dining out.",
      "Enjoyed the food a lot! Flavors were on point and the place was neat and hygienic. Just a tiny wait during peak hours, otherwise great.",
      "Good food, nice atmosphere, and friendly staff. Everything we tried was well-cooked and flavorful. Worth visiting!",
      "Very satisfying meal overall. Tasty dishes, clean tables, and attentive service. Would happily come back to try more items.",
      "Nice place for a relaxed dinner. The starters were especially delicious and the staff was very courteous.",
      "Good taste and decent portion sizes for the price. Clean dining area and a comfortable vibe for families.",
      "Really liked the flavors and freshness of the food. Service was friendly and smooth throughout our visit.",
      "A dependable spot for good food. Everything came out hot and tasty, and the hospitality was warm.",
      "Pleasant ambience and flavorful dishes. Slightly crowded on the weekend, but the food quality made it worth the visit.",
      "Tasty meal and neat presentation. Staff was polite and responsive. Looking forward to trying more dishes next time.",
      "Great value for money with fresh, well-seasoned food. Clean seating and a welcoming atmosphere.",
      "Had a lovely lunch here. Good variety on the menu, nice taste, and polite table service.",
    ];

    final List<String> reviews3 = [
      "Decent place with okay food. Some dishes were nice, though the flavors could be a bit more consistent. Service was polite.",
      "An average dining experience. Hygiene and seating were good, and the food was acceptable, but there is room for improvement in taste.",
      "Okay visit overall. Portions were fair and staff was helpful, though the waiting time and seasoning could be slightly better.",
      "Food was decent and the ambience was clean, nothing extraordinary but fine for a casual meal.",
      "Some items tasted good while a couple felt a bit bland. Polite staff and clean seating, just needs more consistency in the kitchen.",
      "Fair pricing and neat surroundings, though the food took a little longer than expected to arrive.",
      "Average taste overall. Good hygiene and courteous staff, but the main course could use a bit more flavor.",
      "Not bad for a quick meal. Seating was comfortable, though a few dishes could be served hotter.",
    ];

    final List<String> reviewsLow = [
      "Disappointed with the food quality today. The taste was not up to the mark and service took longer than expected.",
      "Not a great experience this time. Both food flavor and table service need noticeable improvement.",
      "Expected much better based on the menu. The dishes lacked freshness and the overall service needs attention.",
      "Food arrived lukewarm and the seasoning felt off. Hope the kitchen quality improves soon.",
      "Service was quite slow and the taste didn't match the price. Needs better attention to food quality.",
      "Had a below-average meal today. Portions felt small and the flavors were underwhelming.",
    ];

    String generated = "";
    final List<String> pool = selectedStars == 5
        ? reviews5
        : selectedStars == 4
        ? reviews4
        : selectedStars == 3
        ? reviews3
        : reviewsLow;

    generated = pool[_random.nextInt(pool.length)];
    if (pool.length > 1 && generated == reviewController.text) {
      generated = pool[(pool.indexOf(generated) + 1) % pool.length];
    }

    setState(() {
      reviewController.text = generated;
    });
  }

  Future<void> _showWaiterCallSheet() async {
    if (widget.browseOnly) return;

    if (_lastWaiterCallAt != null) {
      final elapsed = DateTime.now().difference(_lastWaiterCallAt!).inSeconds;
      if (elapsed < 60) {
        final remaining = 60 - elapsed;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Waiter already notified! You can ring again in ${remaining}s.",
            ),
            backgroundColor: Colors.deepPurple,
          ),
        );
        return;
      }
    }

    String selectedReason = 'Call Waiter';
    bool isSending = false;
    final reasons = [
      'Call Waiter',
      'Water / Tissues',
      'Clear Table',
      'Extra Cutlery',
    ];

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Icon(
                        Icons.notifications_active_rounded,
                        color: Colors.amber.shade800,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        "Need Assistance?",
                        style: GoogleFonts.poppins(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF1A1B2F),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    "Select what you need and our waiter will be right at your table.",
                    style: GoogleFonts.poppins(
                      fontSize: 12.5,
                      color: Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: reasons.map((r) {
                      final isSel = selectedReason == r;
                      return ChoiceChip(
                        label: Text(r),
                        selected: isSel,
                        selectedColor: Colors.deepPurple,
                        labelStyle: GoogleFonts.poppins(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: isSel ? Colors.white : Colors.black87,
                        ),
                        onSelected: (_) =>
                            setSheetState(() => selectedReason = r),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: isSending
                          ? null
                          : () async {
                              setSheetState(() => isSending = true);
                              try {
                                final cleanTable = widget.tableId
                                    .replaceAll('table_', '')
                                    .replaceAll('Table ', '')
                                    .trim();
                                await FirebaseFirestore.instance
                                    .collection('restaurants')
                                    .doc(widget.hotelId)
                                    .collection('waiter_calls')
                                    .add({
                                      'tableId': realFirebaseTableId.isNotEmpty
                                          ? realFirebaseTableId
                                          : widget.tableId,
                                      'tableName': 'Table $cleanTable',
                                      'reason': selectedReason,
                                      'createdAt': FieldValue.serverTimestamp(),
                                    });
                                _lastWaiterCallAt = DateTime.now();
                                if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        "Waiter notified ($selectedReason)!",
                                      ),
                                      backgroundColor: Colors.green,
                                    ),
                                  );
                                }
                              } catch (e) {
                                setSheetState(() => isSending = false);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text("Could not notify: $e"),
                                      backgroundColor: Colors.redAccent,
                                    ),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.notifications_active_rounded),
                      label: Text(
                        isSending ? "Notifying..." : "Ring Waiter Now",
                        style: GoogleFonts.poppins(fontWeight: FontWeight.w700),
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
            );
          },
        );
      },
    );
  }

  Future<void> _placeOrderFinal() async {
    Navigator.pop(context); // Pehle cart band karo

    // 🌟 THE SESSION INTERCEPTOR 🌟
    // Agar Naam ya Number missing hai, toh pehle popup dikhao
    if (customerName.isEmpty || customerPhone.isEmpty) {
      _showCustomerDetailsPopup();
      return;
    }

    // Agar session set hai, toh order aage badhao
    _processOrderToFirestore();
  }

  // 🌟 NAYA FUNCTION: Bottom Sheet for Name & Number
  void _showCustomerDetailsPopup() {
    TextEditingController nameController = TextEditingController();
    TextEditingController phoneController = TextEditingController();
    bool isLoading = false;
    String errorMsg = "";

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
                left: 25,
                right: 25,
                top: 30,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Almost there! 🍽️",
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "Please enter your details to place this order.",
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade500,
                    ),
                  ),
                  const SizedBox(height: 25),

                  // Name Field
                  TextField(
                    controller: nameController,
                    decoration: InputDecoration(
                      hintText: "Enter your name",
                      prefixIcon: const Icon(
                        Icons.person_rounded,
                        color: Colors.deepPurple,
                      ),
                      filled: true,
                      fillColor: Colors.black.withAlpha(10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),

                  // Phone Field
                  TextField(
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                    maxLength: 10,
                    decoration: InputDecoration(
                      hintText: "10-digit mobile number",
                      counterText: "",
                      prefixIcon: const Icon(
                        Icons.phone_iphone_rounded,
                        color: Colors.deepPurple,
                      ),
                      filled: true,
                      fillColor: Colors.black.withAlpha(10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),

                  if (errorMsg.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMsg,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],

                  const SizedBox(height: 30),

                  // Submit Button
                  SizedBox(
                    width: double.infinity,
                    height: 55,
                    child: ElevatedButton(
                      onPressed: isLoading
                          ? null
                          : () async {
                              String n = nameController.text.trim();
                              String p = phoneController.text.trim();

                              if (n.isEmpty) {
                                setModalState(
                                  () => errorMsg = "Name cannot be empty.",
                                );
                                return;
                              }
                              if (p.length != 10 ||
                                  !RegExp(r'^[6-9]\d{9}$').hasMatch(p)) {
                                setModalState(
                                  () => errorMsg =
                                      "Enter a valid 10-digit Indian number.",
                                );
                                return;
                              }

                              setModalState(() => isLoading = true);

                              // Session Save Karo
                              setState(() {
                                customerName = n;
                                customerPhone = p;
                              });
                              await _saveSessionData();

                              Navigator.pop(ctx); // Close Modal
                              _processOrderToFirestore(); // Proceed to Order
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.deepPurple,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      child: isLoading
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Text(
                              "Confirm & Place Order",
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 16,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 25),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _processOrderToFirestore() async {
    setState(() => isPlacingOrder = true);

    // 📡 DINE-IN RADAR: Free Browser Geolocation + Haversine Verification
    double? verifiedCustomerLat;
    double? verifiedCustomerLng;
    int? verifiedDistanceMeters;

    try {
      final restDoc = await FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .get();
      final restData = restDoc.data();
      final bool radarEnabled = restData?['dineInRadarEnabled'] == true;

      if (radarEnabled) {
        final double? restLat = (restData?['restaurantLat'] as num?)
            ?.toDouble();
        final double? restLng = (restData?['restaurantLng'] as num?)
            ?.toDouble();
        final double maxRadius =
            (restData?['dineInRadarRadiusMeters'] as num?)?.toDouble() ?? 500.0;

        if (restLat == null || restLng == null) {
          if (mounted) {
            setState(() => isPlacingOrder = false);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  "Restaurant location is not configured yet. Please contact staff.",
                ),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }

        LocationPermission permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          if (mounted) {
            setState(() => isPlacingOrder = false);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  "Location access is required to verify you are at the restaurant.",
                ),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }

        final Position pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        );

        // Haversine formula distance in meters (built into Geolocator, zero API cost)
        final double distance = Geolocator.distanceBetween(
          restLat,
          restLng,
          pos.latitude,
          pos.longitude,
        );

        if (distance > maxRadius) {
          if (mounted) {
            setState(() => isPlacingOrder = false);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  "You must be near the restaurant to place an order.",
                ),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }

        verifiedCustomerLat = pos.latitude;
        verifiedCustomerLng = pos.longitude;
        verifiedDistanceMeters = distance.round();
      }
    } catch (e) {
      if (mounted) {
        setState(() => isPlacingOrder = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Location access is required to verify you are at the restaurant.",
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return;
    }

    Map<String, dynamic> detailedItems = {};
    cart.forEach((itemName, qty) {
      detailedItems[itemName] = {
        'quantity': qty,
        'price': itemPrices[itemName],
        'note': itemNotes[itemName] ?? "",
      };
    });

    isPlacingOrderLock = true;
    String createdOrderId = '';

    try {
      final String activeSessionId = await _getOrCreateDeviceSessionId();
      WriteBatch batch = FirebaseFirestore.instance.batch();

      DocumentReference orderRef = FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .collection('live_orders')
          .doc();
      createdOrderId = orderRef.id;

      // 🌟 FIX: Asli ID 't16...' ka use karke table update karega
      DocumentReference tableRef = FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .collection('tables')
          .doc(realFirebaseTableId);

      final Map<String, dynamic> orderPayload = {
        'tableId': realFirebaseTableId, // 🌟 FIX: KOT mein asli ID jayegi
        'tableName':
            'Table ${widget.tableId.toString().replaceAll('Table ', '').trim()}',
        'customerName': customerName, // Session data pass
        'customerPhone': customerPhone, // Session data pass
        'occupiedSessionId': activeSessionId,
        'totalAmount': cartTotal,
        'items': detailedItems,
        'overallNote': overallNote,
        'status': 'Sent to Kitchen',
        'kitchenStatus': 'received',
        'time': FieldValue.serverTimestamp(),
      };

      if (verifiedCustomerLat != null &&
          verifiedCustomerLng != null &&
          verifiedDistanceMeters != null) {
        orderPayload['customerLat'] = verifiedCustomerLat;
        orderPayload['customerLng'] = verifiedCustomerLng;
        orderPayload['distanceMeters'] = verifiedDistanceMeters;
      }

      batch.set(orderRef, orderPayload);

      batch.update(tableRef, {'isOccupied': true, 'status': 'Occupied'});

      // Await commit so Firestore Security Rule rejections are caught cleanly
      await batch.commit();
    } catch (e) {
      debugPrint("Sync error: $e");
      isPlacingOrderLock = false;
      if (mounted) {
        setState(() => isPlacingOrder = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error: $e"),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return; // 🌟 FAIL-SAFE: Yahan se aage ka execution (cart clear, success sound) rok do
    }

    setState(() {
      placedOrders.add({
        'orderId': '#${placedOrders.length + 1}',
        'firestoreOrderId': createdOrderId,
        'items': Map<String, int>.from(
          cart,
        ), // 🌟 FIX: Shallow copy create ki taaki original clear hone pe order khali na ho
        'status': 'Sent to Kitchen',
        'subtotal': cartTotal,
      });
      isTableOccupiedByOthers = false;
      cart.clear();
      itemNotes.clear();
      showNoteField.clear();
      overallNote = "";
      showOverallNote = false;
      isPlacingOrder = false;
      billRequested = false; // Reset bill status for new order
      currentStep = 2; // Move to Orders
      _currentIndex = 2;
    });

    await _saveSessionData(); // 🔥 Instantly saves after placing order
    isPlacingOrderLock = false; // Release lock only after placedOrders is saved

    if (!mounted) return;

    // Tumhara wahi purana same-to-same Popup Animation
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        contentPadding: const EdgeInsets.all(30),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.check_circle,
              color: Colors.green,
              size: 70,
            ).animate().scale(duration: 400.ms, curve: Curves.easeOutBack),
            const SizedBox(height: 20),
            const Text(
              "Order Confirmed!",
              textAlign: TextAlign.center, // 🌟 FIX: Center alignment added
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            const Text(
              "Sent to the kitchen. Track in the Orders tab.",
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, fontSize: 15),
            ),
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepPurple,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  "Continue",
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _requestBill() async {
    setState(() => billRequested = true);

    try {
      // Create a specific trigger in live_orders for the POS app to notice
      await FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .collection('live_orders')
          .add({
            'tableId': widget.tableId,
            'tableName': 'Table ${widget.tableId}',
            'type': 'bill_request',
            'status': 'Bill Requested', // Triggers App popup
            'totalAmount': grandTotal,
            'time': FieldValue.serverTimestamp(),
          });
    } catch (e) {
      debugPrint("Bill request error: $e");
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          "Bill Requested! Please proceed to the counter to pay your bill.",
        ), // 🌟 FIX: Updated text
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ==========================================
  // 🌟 SLEEK CART DRAWER
  // ==========================================
  void _openCartDrawer() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16, // 🌟 FIX: Sleek layout for mobile
                  vertical: 12,
                ),
                height: MediaQuery.of(context).size.height * 0.75,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "Your Order",
                          style: GoogleFonts.cormorantGaramond(
                            // 🌟 FIX: Premium styling
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: const Color(0xFF1A1B2F),
                          ),
                        ),
                        // 🌟 FIX: Restored Clear Cart Button
                        TextButton.icon(
                          onPressed: () {
                            setModalState(() {
                              cart.clear();
                              itemPrices.clear();
                              itemNotes.clear();
                              showNoteField.clear();
                            });
                            setState(
                              () {},
                            ); // Yahan parent UI ko force rebuild kar rahe hain
                            _saveSessionData();
                            Navigator.pop(context);
                          },
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: Colors.redAccent,
                            size: 18,
                          ),
                          label: const Text(
                            "Clear",
                            style: TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(
                      color: Colors.black12,
                      height: 12,
                    ), // 🌟 FIX: Compact height
                    Expanded(
                      child: ListView(
                        physics: const BouncingScrollPhysics(),
                        children: cart.keys.map((itemName) {
                          int qty = cart[itemName] ?? 1;

                          // 🌟 FIX: Safe price lookup to prevent crash on mock localhost variants
                          final String baseName = itemName
                              .split(" - ")
                              .first
                              .split(" + ")
                              .first;
                          final MenuItem originalItem = dummyItems.firstWhere(
                            (item) => item.name == baseName,
                            orElse: () => MenuItem(
                              id: '',
                              name: baseName,
                              price: 0.0,
                              isVeg: true,
                              category: '',
                            ),
                          );
                          double price =
                              itemPrices[itemName] ?? originalItem.price;

                          bool isNoteOpen = showNoteField[itemName] ?? false;

                          return Container(
                            margin: const EdgeInsets.only(
                              bottom: 12, // 🌟 FIX: Compact bottom margin
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  itemName,
                                  style: GoogleFonts.poppins(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 15,
                                    color: Colors.black87,
                                    height: 1.3,
                                  ),
                                ),
                                const SizedBox(
                                  height: 6,
                                ), // 🌟 FIX: Compact title gap
                                // 🌟 NAYA LAYOUT LINE 2: ACTION ROW (Note + Qty + Price)
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    // Left Side: "Add note" Button
                                    (!isNoteOpen &&
                                            (itemNotes[itemName] ?? "").isEmpty)
                                        ? InkWell(
                                            onTap: () => setModalState(
                                              () => showNoteField[itemName] =
                                                  true,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 4,
                                                    horizontal: 2,
                                                  ),
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    Icons.edit_note,
                                                    size: 16,
                                                    color: Colors.grey.shade600,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    "Add note",
                                                    style: GoogleFonts.poppins(
                                                      color:
                                                          Colors.grey.shade600,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          )
                                        : const SizedBox.shrink(),

                                    // Right Side: Quantity Toggle + Price
                                    Row(
                                      children: [
                                        // Quantity Toggle [ - 1 + ]
                                        Container(
                                          height: 32,
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            border: Border.all(
                                              color: Colors.deepPurple
                                                  .withOpacity(0.3),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.remove,
                                                  size: 16,
                                                  color: Colors.deepPurple,
                                                ),
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                      minWidth: 32,
                                                    ),
                                                onPressed: () {
                                                  _updateCart(
                                                    itemName,
                                                    price,
                                                    -1,
                                                  );
                                                  setModalState(() {});
                                                  if (cart.isEmpty)
                                                    Navigator.pop(context);
                                                },
                                              ),
                                              Text(
                                                "$qty",
                                                style: GoogleFonts.poppins(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 14,
                                                  color: Colors.deepPurple,
                                                ),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.add,
                                                  size: 16,
                                                  color: Colors.deepPurple,
                                                ),
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                      minWidth: 32,
                                                    ),
                                                onPressed: () {
                                                  _updateCart(
                                                    itemName,
                                                    price,
                                                    1,
                                                  );
                                                  setModalState(() {});
                                                },
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        // Price
                                        SizedBox(
                                          width: 60,
                                          child: Text(
                                            "₹${(price * qty).toStringAsFixed(0)}",
                                            textAlign: TextAlign.right,
                                            style: GoogleFonts.poppins(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 16,
                                              color: const Color(0xFF1A1B2F),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),

                                // 🌟 FIX: Item Note - Dynamic TextField to Saved Label Switch (No '+' icon)
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 250),
                                  curve: Curves.easeOutCubic,
                                  child:
                                      (isNoteOpen ||
                                          (itemNotes[itemName] ?? "")
                                              .isNotEmpty)
                                      ? (showNoteField[itemName] ?? false)
                                            ? Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 10,
                                                ),
                                                child: SizedBox(
                                                  height: 40,
                                                  child: TextField(
                                                    autofocus:
                                                        (itemNotes[itemName] ??
                                                                "")
                                                            .isEmpty,
                                                    onChanged: (val) =>
                                                        setModalState(
                                                          () =>
                                                              itemNotes[itemName] =
                                                                  val,
                                                        ),
                                                    onSubmitted: (val) {
                                                      if (val.trim().isNotEmpty)
                                                        setModalState(
                                                          () =>
                                                              showNoteField[itemName] =
                                                                  false,
                                                        );
                                                    },
                                                    controller:
                                                        TextEditingController(
                                                            text:
                                                                itemNotes[itemName],
                                                          )
                                                          ..selection =
                                                              TextSelection.fromPosition(
                                                                TextPosition(
                                                                  offset:
                                                                      (itemNotes[itemName] ??
                                                                              "")
                                                                          .length,
                                                                ),
                                                              ),
                                                    style: GoogleFonts.poppins(
                                                      fontSize: 13,
                                                    ),
                                                    decoration: InputDecoration(
                                                      hintText:
                                                          "E.g. Less spicy...",
                                                      hintStyle:
                                                          GoogleFonts.poppins(
                                                            fontSize: 13,
                                                            color:
                                                                Colors.black38,
                                                          ),
                                                      contentPadding:
                                                          const EdgeInsets.only(
                                                            left: 15,
                                                            right: 5,
                                                          ),
                                                      filled: true,
                                                      fillColor: Colors.black
                                                          .withOpacity(0.05),
                                                      border: OutlineInputBorder(
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              10,
                                                            ),
                                                        borderSide:
                                                            BorderSide.none,
                                                      ),
                                                      suffixIcon:
                                                          (itemNotes[itemName] ??
                                                                  "")
                                                              .trim()
                                                              .isEmpty
                                                          ? IconButton(
                                                              icon: const Icon(
                                                                Icons.close,
                                                                size: 18,
                                                                color: Colors
                                                                    .black45,
                                                              ),
                                                              onPressed: () {
                                                                FocusManager
                                                                    .instance
                                                                    .primaryFocus
                                                                    ?.unfocus();
                                                                setModalState(() {
                                                                  itemNotes[itemName] =
                                                                      "";
                                                                  showNoteField[itemName] =
                                                                      false;
                                                                });
                                                              },
                                                            )
                                                          : IconButton(
                                                              icon: const Icon(
                                                                Icons
                                                                    .check_circle,
                                                                size: 22,
                                                                color: Colors
                                                                    .green,
                                                              ),
                                                              onPressed: () {
                                                                FocusManager
                                                                    .instance
                                                                    .primaryFocus
                                                                    ?.unfocus();
                                                                setModalState(
                                                                  () =>
                                                                      showNoteField[itemName] =
                                                                          false,
                                                                ); // Hide TextField, Show Label
                                                              },
                                                            ),
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : Container(
                                                margin: const EdgeInsets.only(
                                                  top: 10,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 8,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Colors.green
                                                      .withOpacity(0.1),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  border: Border.all(
                                                    color: Colors.green
                                                        .withOpacity(0.3),
                                                  ),
                                                ),
                                                child: Row(
                                                  children: [
                                                    const Icon(
                                                      Icons.check_circle,
                                                      color: Colors.green,
                                                      size: 16,
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Expanded(
                                                      child: Text(
                                                        "${itemNotes[itemName]}",
                                                        style:
                                                            GoogleFonts.poppins(
                                                              fontSize: 12,
                                                              color: Colors
                                                                  .green
                                                                  .shade800,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                            ),
                                                      ),
                                                    ),
                                                    InkWell(
                                                      onTap: () => setModalState(
                                                        () =>
                                                            showNoteField[itemName] =
                                                                true,
                                                      ),
                                                      child: const Icon(
                                                        Icons.edit,
                                                        size: 16,
                                                        color:
                                                            Colors.deepPurple,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 12),
                                                    InkWell(
                                                      onTap: () => setModalState(
                                                        () {
                                                          itemNotes[itemName] =
                                                              "";
                                                          showNoteField[itemName] =
                                                              false;
                                                        },
                                                      ),
                                                      child: const Icon(
                                                        Icons.delete,
                                                        size: 16,
                                                        color: Colors.red,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              )
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const Divider(color: Colors.black12, height: 8),

                    // 🌟 NAYA FEATURE: Smart Cross-Sell Belt & Compact Note Button
                    StreamBuilder<DocumentSnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('restaurants')
                          .doc(widget.hotelId)
                          .snapshots(),
                      builder: (ctx, snapshot) {
                        final restaurantData =
                            snapshot.data?.data() as Map<String, dynamic>?;
                        final List<dynamic>? suggestedIds =
                            restaurantData?['suggestedItemIds'];

                        final crossSellItems = dummyItems.where((item) {
                          if (suggestedIds != null && suggestedIds.isNotEmpty) {
                            return suggestedIds.contains(item.id);
                          }
                          return item.price >= 10 && item.price <= 50;
                        }).toList();

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 🌟 NAYA FIX: Straight Forward Conditional UI Builder
                            AnimatedSize(
                              duration: const Duration(milliseconds: 300),
                              child: showOverallNote
                                  ? SizedBox(
                                      height: 40,
                                      child: TextField(
                                        autofocus: overallNote.isEmpty,
                                        onChanged: (val) => setModalState(
                                          () => overallNote = val,
                                        ),
                                        onSubmitted: (val) {
                                          if (val.trim().isNotEmpty) {
                                            setModalState(
                                              () => showOverallNote = false,
                                            );
                                          }
                                        },
                                        controller:
                                            TextEditingController(
                                                text: overallNote,
                                              )
                                              ..selection =
                                                  TextSelection.fromPosition(
                                                    TextPosition(
                                                      offset:
                                                          overallNote.length,
                                                    ),
                                                  ),
                                        style: GoogleFonts.poppins(
                                          fontSize: 13,
                                        ),
                                        decoration: InputDecoration(
                                          hintText: "Overall instructions...",
                                          prefixIcon: const Icon(
                                            Icons.comment_outlined,
                                            size: 18,
                                            color: Colors.black54,
                                          ),
                                          filled: true,
                                          fillColor: Colors.black.withOpacity(
                                            0.05,
                                          ),
                                          contentPadding: const EdgeInsets.only(
                                            left: 15,
                                            right: 5,
                                          ),
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            borderSide: BorderSide.none,
                                          ),
                                          suffixIcon: overallNote.trim().isEmpty
                                              ? IconButton(
                                                  icon: const Icon(
                                                    Icons.close,
                                                    size: 18,
                                                    color: Colors.black45,
                                                  ),
                                                  padding: EdgeInsets.zero,
                                                  onPressed: () {
                                                    FocusManager
                                                        .instance
                                                        .primaryFocus
                                                        ?.unfocus();
                                                    setModalState(() {
                                                      overallNote = "";
                                                      showOverallNote = false;
                                                    });
                                                  },
                                                )
                                              : IconButton(
                                                  icon: const Icon(
                                                    Icons.check_circle,
                                                    size: 22,
                                                    color: Colors.green,
                                                  ),
                                                  padding: EdgeInsets.zero,
                                                  onPressed: () {
                                                    FocusManager
                                                        .instance
                                                        .primaryFocus
                                                        ?.unfocus();
                                                    setModalState(
                                                      () => showOverallNote =
                                                          false,
                                                    );
                                                  },
                                                ),
                                        ),
                                      ),
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (overallNote.isNotEmpty)
                                          Container(
                                            margin: const EdgeInsets.only(
                                              bottom: 12,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.green.withOpacity(
                                                0.1,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                color: Colors.green.withOpacity(
                                                  0.3,
                                                ),
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                const Icon(
                                                  Icons.check_circle,
                                                  color: Colors.green,
                                                  size: 18,
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    "Instructions: $overallNote",
                                                    style: GoogleFonts.poppins(
                                                      fontSize: 13,
                                                      color:
                                                          Colors.green.shade800,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: () => setModalState(
                                                    () =>
                                                        showOverallNote = true,
                                                  ),
                                                  child: const Icon(
                                                    Icons.edit,
                                                    size: 18,
                                                    color: Colors.deepPurple,
                                                  ),
                                                ),
                                                const SizedBox(width: 15),
                                                InkWell(
                                                  onTap: () =>
                                                      setModalState(() {
                                                        overallNote = "";
                                                        showOverallNote = false;
                                                      }),
                                                  child: const Icon(
                                                    Icons.delete,
                                                    size: 18,
                                                    color: Colors.red,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        SizedBox(
                                          height: 55,
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              if (overallNote.isEmpty)
                                                InkWell(
                                                  onTap: () {
                                                    setModalState(() {
                                                      showOverallNote = true;
                                                    });
                                                  },
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  child: Container(
                                                    width: 40,
                                                    height: 40,
                                                    decoration: BoxDecoration(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            12,
                                                          ),
                                                      border: Border.all(
                                                        color: Colors.deepPurple
                                                            .withOpacity(0.2),
                                                      ),
                                                      color: Colors.transparent,
                                                    ),
                                                    child: Center(
                                                      child: Icon(
                                                        Icons.edit_note,
                                                        size: 20,
                                                        color: Colors
                                                            .deepPurple
                                                            .shade700,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              if (overallNote.isEmpty &&
                                                  crossSellItems.isNotEmpty)
                                                const SizedBox(width: 12),
                                              if (crossSellItems.isNotEmpty)
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    children: [
                                                      Text(
                                                        "Add some add-ons:",
                                                        style:
                                                            GoogleFonts.poppins(
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              color: Colors
                                                                  .grey
                                                                  .shade700,
                                                            ),
                                                      ),
                                                      const SizedBox(height: 4),
                                                      Expanded(
                                                        child: ListView.builder(
                                                          scrollDirection:
                                                              Axis.horizontal,
                                                          physics:
                                                              const BouncingScrollPhysics(),
                                                          itemCount:
                                                              crossSellItems
                                                                  .length,
                                                          itemBuilder: (context, index) {
                                                            final crossItem =
                                                                crossSellItems[index];
                                                            return Padding(
                                                              padding:
                                                                  const EdgeInsets.only(
                                                                    right: 8,
                                                                  ),
                                                              child: InkWell(
                                                                onTap: () {
                                                                  if (crossItem
                                                                      .variants
                                                                      .isNotEmpty) {
                                                                    Navigator.pop(
                                                                      context,
                                                                    );
                                                                    showVariantsPopup(
                                                                      crossItem,
                                                                    );
                                                                  } else {
                                                                    _updateCart(
                                                                      crossItem
                                                                          .name,
                                                                      crossItem
                                                                          .price,
                                                                      1,
                                                                    );
                                                                    setModalState(
                                                                      () {},
                                                                    );
                                                                  }
                                                                },
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      20,
                                                                    ),
                                                                child: Container(
                                                                  padding:
                                                                      const EdgeInsets.symmetric(
                                                                        horizontal:
                                                                            14,
                                                                      ),
                                                                  alignment:
                                                                      Alignment
                                                                          .center,
                                                                  decoration: BoxDecoration(
                                                                    color: Colors
                                                                        .white,
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                          20,
                                                                        ),
                                                                    border: Border.all(
                                                                      color: Colors
                                                                          .grey
                                                                          .shade300,
                                                                    ),
                                                                  ),
                                                                  child: Row(
                                                                    mainAxisSize:
                                                                        MainAxisSize
                                                                            .min,
                                                                    children: [
                                                                      Text(
                                                                        "${crossItem.name} • ₹${crossItem.price.toStringAsFixed(0)}",
                                                                        style: GoogleFonts.poppins(
                                                                          fontSize:
                                                                              12,
                                                                          fontWeight:
                                                                              FontWeight.w600,
                                                                          color:
                                                                              Colors.black87,
                                                                        ),
                                                                      ),
                                                                      const SizedBox(
                                                                        width:
                                                                            6,
                                                                      ),
                                                                      const Icon(
                                                                        Icons
                                                                            .add_circle,
                                                                        size:
                                                                            14,
                                                                        color: Colors
                                                                            .deepPurple,
                                                                      ),
                                                                    ],
                                                                  ),
                                                                ),
                                                              ),
                                                            );
                                                          },
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(
                      height: 8,
                    ), // 🌟 FIX: Slimmer Place order gap
                    // Slim Place Order Premium Area
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.deepPurple.withAlpha(80),
                            blurRadius: 15,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: ElevatedButton(
                        onPressed: _placeOrderFinal,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurple,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 25,
                            vertical: 15,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          elevation: 0,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  "Total",
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white70,
                                  ),
                                ),
                                Text(
                                  "₹$cartTotal",
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                            const Row(
                              children: [
                                Text(
                                  "Place Order",
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                  ),
                                ),
                                SizedBox(width: 8),
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ==========================================
  // 1. RESPONSIVE HOME SCREEN (FLOATING ICONS RESTORED & NO SCROLL)
  Widget _buildHomeScreen() {
    final Size size = MediaQuery.of(context).size;
    // Chote phones (height < 700) par gaps aur sizes thode kam ho jayenge taaki scroll na karna pade
    final bool isSmallScreen = size.height < 700;

    return Container(
      width: double.infinity,
      height: size.height, // Fixed height, no scrolling
      color: const Color(0xFFF8F9FE),
      child: Column(
        children: [
          // 1. TOP HEADER SECTION (Gradient, Rings, Floating Icons, Name)
          Expanded(
            flex:
                13, // 🌟 FIX: Flex 11 se 13 kiya taaki purple background aur neeche tak aaye
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: -10,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ClipPath(
                    clipper: TopHeaderClipper(),
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Color(0xFF8C62FF),
                            Color(0xFFB39DDB),
                            Color(0xFFE8E0FF),
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                      // 🌟 NAYA FIX: Image ki jagah pure Flutter code se scattered Doodles!
                      child: Stack(
                        children: [
                          Positioned(
                            top: 40,
                            left: 30,
                            child: Icon(
                              Icons.fastfood_rounded,
                              size: 50,
                              color: Colors.white.withOpacity(
                                0.15,
                              ), // 🌟 FIX: Opacity increased for visibility
                            ),
                          ),
                          Positioned(
                            top: 90,
                            right: 40,
                            child: Icon(
                              Icons.local_pizza_rounded,
                              size: 60,
                              color: Colors.white.withOpacity(
                                0.12,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                          Positioned(
                            top: 180,
                            left: 60,
                            child: Icon(
                              Icons.local_cafe_rounded,
                              size: 45,
                              color: Colors.white.withOpacity(
                                0.14,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                          Positioned(
                            bottom: 100,
                            right: 60,
                            child: Icon(
                              Icons.icecream_rounded,
                              size: 55,
                              color: Colors.white.withOpacity(
                                0.16,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                          Positioned(
                            bottom: 50,
                            left: 40,
                            child: Icon(
                              Icons.ramen_dining_rounded,
                              size: 65,
                              color: Colors.white.withOpacity(
                                0.12,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                          Positioned(
                            top: 30,
                            right: 140,
                            child: Icon(
                              Icons.local_drink_rounded,
                              size: 40,
                              color: Colors.white.withOpacity(
                                0.15,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                          Positioned(
                            bottom: 30,
                            right: 140,
                            child: Icon(
                              Icons.lunch_dining_rounded,
                              size: 45,
                              color: Colors.white.withOpacity(
                                0.13,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                          Positioned(
                            bottom: 150,
                            left: -10,
                            child: Icon(
                              Icons.cake_rounded,
                              size: 50,
                              color: Colors.white.withOpacity(
                                0.14,
                              ), // 🌟 FIX: Opacity increased
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  bottom: false,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(height: isSmallScreen ? 0 : 10),
                      // Concentric rings & Floating Icons
                      Center(
                        child: SizedBox(
                          width:
                              240, // 🌟 FIX: Outer rings ko space dene ke liye 240 kiya
                          height: 240, // 🌟 FIX: Height bhi 240 kar di
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              // 🌟 NAYA FIX: 4th Outer Ring (Deepest Ripple)
                              Center(
                                child: Container(
                                  width: 240,
                                  height: 240,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withAlpha(
                                        15,
                                      ), // Ekdum light outer ring
                                      width: 1.0,
                                    ),
                                  ),
                                ),
                              ),
                              // 🌟 NAYA FIX: 3rd Outer Ring
                              Center(
                                child: Container(
                                  width: 200,
                                  height: 200,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withAlpha(25),
                                      width: 1.2,
                                    ),
                                  ),
                                ),
                              ),
                              // 2nd Ring
                              Center(
                                child: Container(
                                  width: 160,
                                  height: 160,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withAlpha(40),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                              // 1st Ring (Logo border)
                              Center(
                                child: Container(
                                  width: 120,
                                  height: 120,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withAlpha(60),
                                      width: 2.0,
                                    ),
                                  ),
                                ),
                              ),
                              // 🌟 DYNAMIC LOGO IN CENTER RING 🌟
                              Center(
                                child: Container(
                                  width:
                                      120, // 🌟 FIX: 80 se 120 kiya to match 1st outer ring exactly
                                  height:
                                      120, // 🌟 FIX: 80 se 120 kiya to match 1st outer ring exactly
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.white,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withAlpha(25),
                                        blurRadius: 15,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: StreamBuilder<DocumentSnapshot>(
                                    stream: FirebaseFirestore.instance
                                        .collection('restaurants')
                                        .doc(widget.hotelId)
                                        .snapshots(),
                                    builder: (context, snapshot) {
                                      String logoUrl = "";
                                      if (snapshot.hasData &&
                                          snapshot.data!.exists) {
                                        final data =
                                            snapshot.data!.data()
                                                as Map<String, dynamic>?;
                                        if (data != null) {
                                          logoUrl =
                                              data['website_logo_url'] ??
                                              data['logo'] ??
                                              "";
                                        }
                                      }
                                      return logoUrl.isNotEmpty
                                          ? ClipOval(
                                              child:
                                                  logoUrl.startsWith(
                                                    'data:image',
                                                  )
                                                  ? Image.memory(
                                                      base64Decode(
                                                        logoUrl.split(',').last,
                                                      ),
                                                      fit: BoxFit.cover,
                                                      errorBuilder: (c, e, s) =>
                                                          const Center(
                                                            child: Icon(
                                                              Icons
                                                                  .restaurant_rounded,
                                                              color: Color(
                                                                0xFF673AB7,
                                                              ),
                                                              size: 38,
                                                            ),
                                                          ),
                                                    )
                                                  : Image.network(
                                                      logoUrl,
                                                      fit: BoxFit.cover,
                                                      errorBuilder: (c, e, s) =>
                                                          const Center(
                                                            child: Icon(
                                                              Icons
                                                                  .restaurant_rounded,
                                                              color: Color(
                                                                0xFF673AB7,
                                                              ),
                                                              size: 38,
                                                            ),
                                                          ),
                                                    ),
                                            )
                                          : const Center(
                                              child: Icon(
                                                Icons.restaurant_rounded,
                                                color: Color(0xFF673AB7),
                                                size: 38,
                                              ),
                                            );
                                    },
                                  ),
                                ),
                              ),
                              // 🌟 FLOATING ICONS RESTORED WITH ANIMATIONS 🌟
                              Positioned(
                                left: 0,
                                top: 0,
                                child:
                                    _buildFloatingIcon(
                                          icon: Icons.lunch_dining_rounded,
                                          size: 36,
                                        )
                                        .animate(
                                          onPlay: (c) =>
                                              c.repeat(reverse: true),
                                        )
                                        .moveY(
                                          begin: -4,
                                          end: 4,
                                          duration: 2200.ms,
                                          curve: Curves.easeInOut,
                                        ),
                              ),
                              Positioned(
                                right: 0,
                                top: 10,
                                child:
                                    _buildFloatingIcon(
                                          icon: Icons.local_cafe_rounded,
                                          size: 36,
                                        )
                                        .animate(
                                          onPlay: (c) =>
                                              c.repeat(reverse: true),
                                        )
                                        .moveY(
                                          begin: -3,
                                          end: 3,
                                          duration: 2600.ms,
                                          curve: Curves.easeInOut,
                                        ),
                              ),
                              Positioned(
                                left: 10,
                                bottom: 5,
                                child:
                                    _buildFloatingIcon(
                                          icon: Icons.local_pizza_rounded,
                                          size: 36,
                                        )
                                        .animate(
                                          onPlay: (c) =>
                                              c.repeat(reverse: true),
                                        )
                                        .moveY(
                                          begin: -5,
                                          end: 5,
                                          duration: 2400.ms,
                                          curve: Curves.easeInOut,
                                        ),
                              ),
                              Positioned(
                                right: 5,
                                bottom: 10,
                                child:
                                    _buildFloatingIcon(
                                          icon: Icons.room_service_rounded,
                                          size: 36,
                                        )
                                        .animate(
                                          onPlay: (c) =>
                                              c.repeat(reverse: true),
                                        )
                                        .moveY(
                                          begin: -2,
                                          end: 2,
                                          duration: 2800.ms,
                                          curve: Curves.easeInOut,
                                        ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(height: isSmallScreen ? 10 : 15),
                      Text(
                        "— WELCOME TO —",
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF673AB7).withAlpha(200),
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(height: 5),

                      // 🌟 DYNAMIC HOTEL NAME FETCHING 🌟
                      StreamBuilder<DocumentSnapshot>(
                        stream: FirebaseFirestore.instance
                            .collection('restaurants')
                            .doc(widget.hotelId)
                            .snapshots(),
                        builder: (context, snapshot) {
                          String displayName = widget.hotelId.isEmpty
                              ? "Bite & Burp"
                              : widget.hotelId;
                          if (snapshot.hasData && snapshot.data!.exists) {
                            final data =
                                snapshot.data!.data() as Map<String, dynamic>?;
                            if (data != null) {
                              displayName =
                                  data['restaurant_name'] ??
                                  data['website_display_name'] ??
                                  displayName;
                            }
                          }
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              displayName,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF1A1B2F),
                                letterSpacing: -0.5,
                              ),
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 4),
                      Text(
                        "Delicious moments, made for you!",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      SizedBox(height: isSmallScreen ? 5 : 10),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 2. BOTTOM DETAILS CARD SECTION
          Expanded(
            flex: 10,
            child: SafeArea(
              top: false,
              bottom: true,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  isSmallScreen ? 5 : 10,
                  20,
                  isSmallScreen ? 5 : 12,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: isSmallScreen ? 12 : 16,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(10),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Container(
                                  height: 1,
                                  color: Colors.grey.shade200,
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Text(
                                  "YOUR TABLE DETAILS",
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.grey.shade500,
                                    letterSpacing: 1,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Container(
                                  height: 1,
                                  color: Colors.grey.shade200,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: isSmallScreen ? 10 : 15),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF673AB7).withAlpha(15),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.table_restaurant_rounded,
                                  color: Color(0xFF673AB7),
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  widget.tableId.length > 5
                                      ? "Table Validated"
                                      : "Table ${widget.tableId.replaceAll('table_', '').replaceAll('t', '')}",
                                  style: const TextStyle(
                                    color: Color(0xFF673AB7),
                                    fontWeight: FontWeight.w900,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: isSmallScreen ? 10 : 15),
                          CustomPaint(
                            size: const Size(double.infinity, 1),
                            painter: DashedLinePainter(
                              color: Colors.grey.shade300,
                            ),
                          ),
                          SizedBox(height: isSmallScreen ? 10 : 15),
                          SizedBox(
                            width: double.infinity,
                            height: isSmallScreen ? 45 : 50,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF673AB7),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                elevation: 5,
                              ),
                              onPressed: () => setState(() {
                                currentStep = 1;
                                _currentIndex = 1;
                              }),
                              child: const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Icon(
                                    Icons.restaurant_menu_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  Text(
                                    "Explore Menu",
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(height: isSmallScreen ? 8 : 12),
                          SizedBox(
                            width: double.infinity,
                            height: isSmallScreen ? 45 : 50,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                  color: Color(0xFF673AB7),
                                  width: 1.5,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: () => setState(() => currentStep = 4),
                              child: const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Icon(
                                    Icons.star_rounded,
                                    color: Color(0xFF673AB7),
                                    size: 20,
                                  ),
                                  Text(
                                    "Rate Experience",
                                    style: TextStyle(
                                      color: Color(0xFF673AB7),
                                      fontWeight: FontWeight.w900,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: Color(0xFF673AB7),
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(height: isSmallScreen ? 10 : 15),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.verified_user_rounded,
                                  color: Color(0xFF673AB7),
                                  size: 14,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  "Secure • Fast • Contactless",
                                  style: TextStyle(
                                    color: Colors.grey.shade600,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // 1A. REVIEW SCREEN
  // ==========================================
  Widget _buildReviewPage() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(25),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 40),
          IconButton(
            onPressed: () => setState(() => currentStep = 0),
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
          ),
          const SizedBox(height: 20),
          const Text(
            "How was your\nmeal today?",
            style: TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w900,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 40),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(5, (index) {
              return GestureDetector(
                onTap: () => setState(() => selectedStars = index + 1),
                child: Icon(
                  index < selectedStars
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  size: 55,
                  color: index < selectedStars ? Colors.amber : Colors.black12,
                ),
              );
            }),
          ),
          const SizedBox(height: 40),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                "Your Review",
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
              ),
              TextButton.icon(
                onPressed: _generateAIReview,
                icon: const Icon(Icons.auto_awesome, size: 16),
                label: const Text(
                  "AI Write",
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                style: TextButton.styleFrom(foregroundColor: Colors.deepPurple),
              ),
            ],
          ),
          const SizedBox(height: 15),
          TextField(
            controller: reviewController,
            maxLines: 5,
            decoration: InputDecoration(
              hintText: "Tell us what you liked...",
              filled: true,
              fillColor: Colors.black.withAlpha(5),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 30),
          SizedBox(
            width: double.infinity,
            height: 60,
            child: ElevatedButton(
              onPressed: () async {
                if (reviewController.text.trim().isNotEmpty) {
                  await Clipboard.setData(
                    ClipboardData(text: reviewController.text.trim()),
                  );
                }
                String reviewUrl = '';
                try {
                  final doc = await FirebaseFirestore.instance
                      .collection('restaurants')
                      .doc(widget.hotelId)
                      .get();
                  reviewUrl =
                      doc.data()?['google_review_url']?.toString().trim() ?? '';
                } catch (_) {}

                if (reviewUrl.isNotEmpty) {
                  final normalizedUrl = reviewUrl.startsWith('http')
                      ? reviewUrl
                      : 'https://$reviewUrl';
                  final uri = Uri.tryParse(normalizedUrl);
                  if (uri != null) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          "Review copied! Opening Google Profile...",
                        ),
                      ),
                    );
                  }
                } else if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        "Review copied! Google Profile link not configured yet.",
                      ),
                    ),
                  );
                }
                if (mounted) setState(() => currentStep = 0);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.deepPurple,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
              child: const Text(
                "Submit to Google",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 18,
                ),
              ),
            ),
          ),
        ],
      ),
    ).animate().slideX(begin: 0.1);
  }

  // ==========================================
  // 2. COMPACT PREMIUM MENU
  // ==========================================
  Widget _buildMenuTab() {
    // 🌟 1. GET DYNAMIC CATEGORIES FROM LIVE FIRESTORE ITEMS
    final List<String> categories = dynamicCategories;

    // 🌟 2. FILTER LIVE FIRESTORE ITEMS BY SEARCH
    List<MenuItem> filteredItems = dummyItems.where((item) {
      bool matchesSearch =
          searchQuery.isEmpty ||
          item.name.toLowerCase().contains(searchQuery.toLowerCase()) ||
          (item.description != null &&
              item.description!.toLowerCase().contains(
                searchQuery.toLowerCase(),
              ));
      return matchesSearch;
    }).toList();

    // 🌟 3. POPULATE ITEM PRICES MAP FOR CART FUNCTIONALITY
    for (var item in dummyItems) {
      itemPrices[item.name] = item.price;
    }

    return Column(
      children: [
        if (widget.browseOnly)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(15, 10, 15, 2),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.deepPurple.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.deepPurple.shade100),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.visibility_rounded,
                  size: 18,
                  color: Colors.deepPurple,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "View-Only Menu • You can place your order once seated",
                    style: GoogleFonts.poppins(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.deepPurple.shade800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        // 1. Search Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(15, 10, 15, 10),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 15,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: TextField(
              onChanged: (val) => setState(() => searchQuery = val),
              decoration: InputDecoration(
                hintText: "Search for food, drinks...",
                prefixIcon: const Icon(Icons.search, color: Colors.deepPurple),
                filled: true,
                fillColor: Colors.transparent,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 15,
                  horizontal: 20,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),

        // 2. Category Selector
        SizedBox(
          height: 50,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            itemCount: categories.length,
            itemBuilder: (ctx, i) {
              bool isSelected = selectedCategory == categories[i];
              String catName = categories[i];

              return GestureDetector(
                onTap: () => setState(() => selectedCategory = catName),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 10,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: isSelected ? Colors.deepPurple : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isSelected ? Colors.deepPurple : Colors.black12,
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: Colors.deepPurple.withValues(alpha: 0.25),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    catName,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: isSelected ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        // 3. Grouped Items List (Live Firestore Data)
        Expanded(
          child: filteredItems.isEmpty
              ? const Center(
                  child: Text(
                    "No items found",
                    style: TextStyle(color: Colors.black45),
                  ),
                )
              : ListView.builder(
                  cacheExtent:
                      3000, // 🌟 NAYA: Pre-render off-screen items to fix white screen
                  padding: EdgeInsets.only(bottom: cartTotal > 0 ? 100 : 20),
                  physics: const BouncingScrollPhysics(),
                  addAutomaticKeepAlives: true,
                  itemCount: categories.length,
                  itemBuilder: (ctx, catIndex) {
                    String catName = categories[catIndex];

                    // Render "All" logic
                    if (catName == 'All') {
                      if (selectedCategory != 'All')
                        return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: filteredItems.map((item) {
                          final int qty = cart[item.name] ?? 0;
                          return _buildPremiumItemCard(item, qty);
                        }).toList(),
                      );
                    }

                    // Strict Category Select logic
                    if (selectedCategory != 'All' &&
                        selectedCategory != catName) {
                      return const SizedBox.shrink();
                    }

                    // Extract items for this specific category
                    List<MenuItem> catItems = filteredItems
                        .where((item) => item.category == catName)
                        .toList();

                    if (catItems.isEmpty) return const SizedBox.shrink();

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Category Header
                        Padding(
                          padding: const EdgeInsets.fromLTRB(25, 25, 20, 5),
                          child: Text(
                            catName,
                            style: GoogleFonts.cormorantGaramond(
                              fontSize: 28,
                              fontWeight: FontWeight.w900,
                              color: const Color(0xFF1A1B2F),
                            ),
                          ),
                        ),
                        // Category Items
                        ...catItems.map((item) {
                          final int qty = cart[item.name] ?? 0;
                          return _buildPremiumItemCard(item, qty);
                        }).toList(),
                      ],
                    );
                  },
                ),
        ),
      ],
    ).animate().fadeIn();
  }

  // ==========================================
  // 3. ORDERS TAB
  // ==========================================
  Widget _buildOrdersTab() {
    if (placedOrders.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.room_service_rounded,
              size: 80,
              color: Colors.deepPurple.withAlpha(50),
            ).animate().scale(duration: 500.ms),
            const SizedBox(height: 20),
            const Text(
              "No Orders Yet",
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              "You haven't placed any orders yet.",
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, fontSize: 15),
            ),
            const SizedBox(height: 30),
            ElevatedButton(
              onPressed: () => setState(() {
                currentStep = 1;
                _currentIndex = 1;
              }),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.deepPurple,
                padding: const EdgeInsets.symmetric(
                  horizontal: 30,
                  vertical: 15,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                "View Menu",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
      ).animate().fadeIn();
    }

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('restaurants')
          .doc(widget.hotelId)
          .collection('live_orders')
          .where('tableId', isEqualTo: realFirebaseTableId)
          .snapshots(),
      builder: (context, liveSnap) {
        final Map<String, String> liveKitchenStatusMap = {};
        if (liveSnap.hasData) {
          for (final doc in liveSnap.data!.docs) {
            final d = doc.data() as Map<String, dynamic>? ?? {};
            liveKitchenStatusMap[doc.id] = (d['kitchenStatus'] ?? 'received')
                .toString();
          }
        }

        return ListView.builder(
          padding: const EdgeInsets.all(20),
          itemCount: placedOrders.length,
          itemBuilder: (ctx, i) {
            var order = placedOrders[i];
            final String fsId = (order['firestoreOrderId'] ?? '').toString();
            final String kitchenStatus =
                liveKitchenStatusMap[fsId] ?? 'received';
            Map<String, int> items = Map<String, int>.from(
              order['items'] ?? {},
            );

            return Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.black.withAlpha(15)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(10),
                    blurRadius: 20,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StreamBuilder<DocumentSnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('restaurants')
                        .doc(widget.hotelId)
                        .snapshots(),
                    builder: (context, restSnap) {
                      final restData =
                          restSnap.data?.data() as Map<String, dynamic>?;
                      final bool isKdsEnabled =
                          restData?['isKdsEnabled'] == true;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                "Order ${order['orderId']}",
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 18,
                                  color: Colors.black87,
                                ),
                              ),
                              if (isKdsEnabled)
                                _buildKitchenStatusPill(kitchenStatus),
                            ],
                          ),
                          if (isKdsEnabled) ...[
                            const SizedBox(height: 12),
                            _buildKitchenProgressBar(kitchenStatus),
                          ],
                        ],
                      );
                    },
                  ),
                  const Divider(height: 30, color: Colors.black12),
                  ...items.entries.map((e) {
                    dynamic val = e.value;
                    final qty = (val is Map) ? (val['quantity'] ?? 1) : val;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.deepPurple.withAlpha(20),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              "${qty}x",
                              style: TextStyle(
                                color: Colors.orangeAccent.shade700,
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              e.key,
                              style: const TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const Divider(height: 30, color: Colors.black12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        "Subtotal",
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                          color: Colors.black54,
                        ),
                      ),
                      Text(
                        "₹${order['subtotal']}",
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 18,
                          color: Colors.deepPurple,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildKitchenStatusPill(String status) {
    Color bg = Colors.deepPurple.shade50;
    Color fg = Colors.deepPurple;
    String label = "Received";

    if (status == 'preparing') {
      bg = Colors.orange.shade50;
      fg = Colors.orange.shade800;
      label = "Preparing";
    } else if (status == 'ready') {
      bg = Colors.green.shade50;
      fg = Colors.green.shade700;
      label = "Ready to Serve";
    } else if (status == 'served') {
      bg = Colors.teal.shade50;
      fg = Colors.teal.shade700;
      label = "Served";
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontSize: 12),
      ),
    );
  }

  Widget _buildKitchenProgressBar(String status) {
    const steps = ['received', 'preparing', 'ready', 'served'];
    const labels = ['Received', 'Preparing', 'Ready', 'Served'];
    final currentIdx = steps.indexOf(status).clamp(0, 3);

    return Row(
      children: List.generate(4, (idx) {
        final active = idx <= currentIdx;
        return Expanded(
          child: Column(
            children: [
              Container(
                height: 5,
                margin: EdgeInsets.only(right: idx < 3 ? 4 : 0),
                decoration: BoxDecoration(
                  color: active ? Colors.deepPurple : Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                labels[idx],
                style: GoogleFonts.poppins(
                  fontSize: 10,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? Colors.deepPurple : Colors.grey,
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  // ==========================================
  // 4. PAY BILL TAB
  // ==========================================
  Widget _buildPayBillTab() {
    if (placedOrders.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.receipt_long_rounded,
              size: 80,
              color: Colors.deepPurple.withAlpha(50),
            ).animate().scale(duration: 500.ms),
            const SizedBox(height: 20),
            const Text(
              "No Bill Generated",
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              "Order food to see your bill here.",
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, fontSize: 15),
            ),
          ],
        ),
      ).animate().fadeIn();
    }

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ), // 🌟 FIX: Horizontal padding kam ki taaki text ko saans aaye
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: Colors.black.withAlpha(15)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(10),
                      blurRadius: 30,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Builder(
                  builder: (context) {
                    // --- 1. Dynamic Calculations ---
                    double subtotal = placedOrders.fold<double>(
                      0.0,
                      (totalVal, order) =>
                          totalVal +
                          ((order['subtotal'] ?? 0.0) as num).toDouble(),
                    );

                    // 🌟 NAYA: DYNAMIC GST STREAM WRAPPER ADDED
                    return StreamBuilder<DocumentSnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('restaurants')
                          .doc(widget.hotelId)
                          .collection('settings')
                          .doc('printing')
                          .snapshots(),
                      builder: (context, settingsSnap) {
                        bool isGstEnabled = false;
                        double gstPercentage = 0.0;

                        if (settingsSnap.hasData && settingsSnap.data!.exists) {
                          var printData =
                              settingsSnap.data!.data()
                                  as Map<String, dynamic>? ??
                              {};
                          isGstEnabled = printData['billGSTEnabled'] ?? false;
                          gstPercentage =
                              double.tryParse(
                                printData['billTaxRate']?.toString() ?? '0',
                              ) ??
                              0.0;
                        }

                        double gstAmount = isGstEnabled
                            ? (subtotal * (gstPercentage / 100))
                            : 0.0;
                        double grandTotal = subtotal + gstAmount;

                        // --- 2. Extract All Ordered Items for Itemized Bill ---
                        Map<String, int> consolidatedItems = {};
                        for (var order in placedOrders) {
                          if (order['items'] != null) {
                            try {
                              final dynamicItems = order['items'] as Map;
                              dynamicItems.forEach((key, value) {
                                // 🌟 NAYA: Ensure format correctly adds to the total bill counts
                                int parsedQty = (value is Map)
                                    ? (value['quantity'] ?? 1)
                                    : int.parse(value.toString());
                                consolidatedItems[key.toString()] =
                                    (consolidatedItems[key.toString()] ?? 0) +
                                    parsedQty;
                              });
                            } catch (e) {
                              debugPrint('Bill items parsing issue: $e');
                            }
                          }
                        }

                        return Column(
                          children: [
                            const Icon(
                              Icons.receipt_long_rounded,
                              color: Colors.deepPurple,
                              size: 40,
                            ),
                            const SizedBox(height: 15),
                            const Text(
                              "Bill Summary",
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                                color: Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 25),

                            // --- 3. Itemized Ordered List UI ---
                            if (consolidatedItems.isNotEmpty) ...[
                              const Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  "Items Ordered",
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black45,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              ...consolidatedItems.entries.map((entry) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8.0),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        "${entry.value} x ", // Quantity
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          color: Colors.deepPurple,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          entry.key, // Item Name
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: Colors.black87,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                              const Divider(height: 25, color: Colors.black12),
                            ],

                            // --- 4. Subtotal & Dynamic GST Totals ---
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  "Total Orders Placed",
                                  style: TextStyle(
                                    color: Colors.black54,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  "${placedOrders.length}",
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  "Subtotal",
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: Colors.black87,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  "₹${subtotal.toStringAsFixed(2)}",
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),

                            if (isGstEnabled && gstPercentage > 0) ...[
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    "GST (${gstPercentage.toStringAsFixed(0)}%)",
                                    style: const TextStyle(
                                      fontSize: 15,
                                      color: Colors.black87,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    "₹${gstAmount.toStringAsFixed(2)}",
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ],

                            const Divider(
                              height: 20,
                              color: Colors.black12,
                            ), // 🌟 FIX: Tighter height
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  // 🌟 FIX: Label ko extra space lene diya
                                  child: Text(
                                    "Grand Total",
                                    style: GoogleFonts.poppins(
                                      fontSize:
                                          18, // 🌟 FIX: Slightly scaled down
                                      fontWeight: FontWeight.w800,
                                      color: Colors.black87,
                                    ),
                                  ),
                                ),
                                Flexible(
                                  // 🌟 FIX: Price ke liye flexible boundary
                                  child: FittedBox(
                                    // 🌟 FIX: Agar amount bada hoga (10,000+), toh automatically chota ho jayega bina over flow kiye
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      "₹${grandTotal.toStringAsFixed(2)}",
                                      style: GoogleFonts.poppins(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.deepPurple,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ), // Row (Grand Total)
                          ],
                        ); // Column (Inner Bill Summary)
                      }, // StreamBuilder Builder close
                    ); // StreamBuilder close
                  }, // Builder close
                ), // Builder widget close
              ), // Container close
            ), // SingleChildScrollView close
          ), // Expanded close

          const SizedBox(height: 15), // Spacer ki jagah fixed safe gap
          SizedBox(
            width: double.infinity,
            height: 65,
            child: ElevatedButton(
              onPressed: billRequested ? null : _requestBill,
              style: ElevatedButton.styleFrom(
                backgroundColor: billRequested
                    ? Colors.green
                    : Colors.deepPurple,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                elevation: 10,
              ),
              child: Text(
                billRequested ? "Bill Requested ✅" : "Request Bill",
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ],
      ), // Column close
    ); // Padding close
  }

  @override
  Widget build(BuildContext context) {
    // 🌟 SECURITY CHECK: Block rendering if key is missing or tampered
    if (isValidatingKey) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!isKeyValid) {
      return Scaffold(
        backgroundColor: const Color(0xFFF8F9FE),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.gpp_bad_rounded,
                color: Colors.redAccent,
                size: 80,
              ),
              const SizedBox(height: 20),
              Text(
                "Access Denied",
                style: GoogleFonts.poppins(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                "Invalid or expired QR link.",
                style: GoogleFonts.poppins(fontSize: 16, color: Colors.black54),
              ),
            ],
          ),
        ),
      );
    }

    // 🌟 NAYA: Occupied Table Screen
    if (isTableOccupiedByOthers) {
      return Scaffold(
        backgroundColor: const Color(0xFFF8F9FE),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.event_seat_rounded,
                    color: Colors.orange.shade800,
                    size: 70,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  "Table is Currently Occupied",
                  style: GoogleFonts.poppins(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  "This table currently has active orders in progress.\nPlease ask your server for assistance or wait until the table is cleared.",
                  textAlign: TextAlign.center,
                  style: GoogleFonts.poppins(
                    fontSize: 14,
                    color: Colors.black54,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FE),

      // 🌟 PREMIUM APP BAR (Hidden on Home/Review)
      appBar: (currentStep == 0 || currentStep == 4)
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(
                60,
              ), // 🌟 FIX: Height reduced
              child: StreamBuilder<DocumentSnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('restaurants')
                    .doc(widget.hotelId)
                    .snapshots(),
                builder: (context, snapshot) {
                  String logoUrl = "";
                  String displayName = widget.hotelId.isEmpty
                      ? "Bite & Burp"
                      : widget.hotelId;

                  if (snapshot.hasData && snapshot.data!.exists) {
                    final data = snapshot.data!.data() as Map<String, dynamic>?;
                    if (data != null) {
                      logoUrl = data['website_logo_url'] ?? "";
                      displayName =
                          data['restaurant_name'] ??
                          data['website_display_name'] ??
                          displayName;
                    }
                  }

                  return AppBar(
                    toolbarHeight: 60, // 🌟 FIX: Toolbar height matched
                    backgroundColor: Colors.white,
                    elevation: 0,
                    surfaceTintColor: Colors.white,
                    title: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: logoUrl.isNotEmpty
                              ? (logoUrl.startsWith('data:image')
                                    ? Image.memory(
                                        base64Decode(logoUrl.split(',').last),
                                        width: 45,
                                        height: 45,
                                        fit: BoxFit.cover,
                                        errorBuilder: (c, e, s) => Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: Colors.deepPurple,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.restaurant_rounded,
                                            color: Colors.white,
                                            size: 24,
                                          ),
                                        ),
                                      )
                                    : Image.network(
                                        logoUrl,
                                        width: 45,
                                        height: 45,
                                        fit: BoxFit.cover,
                                        errorBuilder: (c, e, s) => Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: Colors.deepPurple,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.restaurant_rounded,
                                            color: Colors.white,
                                            size: 24,
                                          ),
                                        ),
                                      ))
                              : Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.deepPurple,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.restaurant_rounded,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 15),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.cormorantGaramond(
                                  // 🌟 FIX: Hotel Name premium serif ho gaya
                                  color: const Color(0xFF1A1B2F),
                                  fontWeight: FontWeight.w900,
                                  fontSize:
                                      24, // Size thoda increase kiya luxury feel ke liye
                                ),
                              ),
                              Text(
                                "Dine. Enjoy. Repeat.",
                                style: TextStyle(
                                  // 🌟 NOTE: Yeh global Poppins automatically uthayega
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.grey.shade500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!widget.browseOnly)
                          InkWell(
                            onTap: _showWaiterCallSheet,
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade50,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.amber.shade300,
                                  width: 1,
                                ),
                              ),
                              child: Icon(
                                Icons.notifications_active_rounded,
                                color: Colors.amber.shade800,
                                size: 20,
                              ),
                            ),
                          ),
                        const SizedBox(width: 8),
                        Center(
                          // 🌟 FIX: Wrapped in Center to align badge perfectly in AppBar
                          child: Container(
                            margin: const EdgeInsets.only(
                              right: 15,
                            ), // Safe right spacing
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: Colors.grey.shade200,
                                width: 1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.03),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  widget.browseOnly
                                      ? Icons.visibility_rounded
                                      : Icons.table_restaurant_rounded,
                                  color: Colors.deepPurple,
                                  size: 18,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  widget.browseOnly
                                      ? "View-Only"
                                      : "Table : ${widget.tableId.replaceAll('table_', '').replaceAll('t', '')}",
                                  style: GoogleFonts.poppins(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: const Color(0xFF1A1B2F),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

      body: Stack(
        children: [
          Positioned.fill(
            child: currentStep == 0
                ? _buildHomeScreen()
                : currentStep == 4
                ? _buildReviewPage()
                : currentStep == 1
                ? _buildMenuTab()
                : currentStep == 2
                ? _buildOrdersTab()
                : _buildPayBillTab(),
          ),

          // 🌟 NON-SPINNING SLEEK CART BOTTOM BAR
          if (!widget.browseOnly && currentStep == 1 && cartTotal > 0)
            Positioned(
              bottom: 20,
              left: 20,
              right: 20,
              child:
                  Container(
                    height: 65,
                    decoration: BoxDecoration(
                      color: Colors.deepPurple,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.deepPurple.withAlpha(100),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: _openCartDrawer,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "${cart.values.fold<int>(0, (acc, qty) => acc + qty)} ITEMS",
                                    style: TextStyle(
                                      color: Colors.white.withAlpha(200),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1,
                                    ),
                                  ),
                                  Text(
                                    "₹$cartTotal",
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 18,
                                    ),
                                  ),
                                ],
                              ),
                              const Row(
                                children: [
                                  Text(
                                    "View Cart",
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 16,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Icon(
                                    Icons.shopping_bag_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ).animate().slideY(
                    begin: 1,
                    end: 0,
                    duration: 400.ms,
                    curve: Curves.easeOutCubic,
                  ),
            ),
        ],
      ),

      // 🌟 BOTTOM NAVIGATION BAR (Hidden on Home/Review & View-Only Mode)
      bottomNavigationBar:
          (widget.browseOnly || currentStep == 0 || currentStep == 4)
          ? null
          : Container(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(10),
                    blurRadius: 30,
                    offset: const Offset(0, -10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(30),
                ),
                child: BottomNavigationBar(
                  currentIndex: _currentIndex,
                  onTap: (index) {
                    if (index == 0) {
                      setState(() {
                        currentStep = 0;
                      });
                    } else {
                      setState(() {
                        _currentIndex = index;
                        currentStep = index;
                      });
                    }
                  },
                  type: BottomNavigationBarType.fixed,
                  backgroundColor: Colors.white,
                  selectedItemColor: Colors.deepPurple,
                  unselectedItemColor: Colors.black45,
                  selectedLabelStyle: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                  items: const [
                    BottomNavigationBarItem(
                      icon: Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Icon(Icons.home_rounded),
                      ),
                      label: "Home",
                    ),
                    BottomNavigationBarItem(
                      icon: Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Icon(Icons.restaurant_menu_rounded),
                      ),
                      label: "Menu",
                    ),
                    BottomNavigationBarItem(
                      icon: Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Icon(Icons.receipt_long_rounded),
                      ),
                      label: "Orders",
                    ),
                    BottomNavigationBarItem(
                      icon: Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Icon(Icons.account_balance_wallet_rounded),
                      ),
                      label: "Pay Bill",
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  // 🌟 SMART IMAGE FALLBACK LOGIC
  Widget getSmartIcon(String itemName, {double size = 85}) {
    final name = itemName.toLowerCase();
    IconData iconData = Icons.fastfood_rounded;
    Color iconColor = Colors.deepPurple;
    Color bgColor = Colors.deepPurple.withValues(alpha: 0.08);

    if (name.contains("pizza")) {
      iconData = Icons.local_pizza_rounded;
      iconColor = Colors.orange.shade700;
      bgColor = Colors.orange.withValues(alpha: 0.08);
    } else if (name.contains("burger")) {
      iconData = Icons.lunch_dining_rounded;
      iconColor = Colors.amber.shade800;
      bgColor = Colors.amber.withValues(alpha: 0.08);
    } else if (name.contains("pasta") ||
        name.contains("noodles") ||
        name.contains("ramen")) {
      iconData = Icons.ramen_dining_rounded;
      iconColor = Colors.red.shade700;
      bgColor = Colors.red.withValues(alpha: 0.08);
    } else if (name.contains("drink") ||
        name.contains("cola") ||
        name.contains("coffee") ||
        name.contains("cafe")) {
      iconData = Icons.local_drink_rounded;
      iconColor = Colors.blue.shade700;
      bgColor = Colors.blue.withValues(alpha: 0.08);
    } else if (name.contains("paneer") ||
        name.contains("dal") ||
        name.contains("roti") ||
        name.contains("curry") ||
        name.contains("tikka")) {
      iconData = Icons.restaurant_rounded;
      iconColor = Colors.teal.shade700;
      bgColor = Colors.teal.withValues(alpha: 0.08);
    }

    return Container(
      width: size,
      height: size,
      color: bgColor,
      child: Center(
        child: Icon(iconData, color: iconColor, size: size * 0.45),
      ),
    );
  }

  // 🌟 PREMIUM VARIANTS & ADD-ONS POPUP
  void showVariantsPopup(MenuItem item) {
    // 🌟 BUG 1 FIX: Har baar naya item kholne par purane addons/variants clear kar do
    selectedVariant = null;
    bool showVariantError = false; // 🌟 YEH LINE ADD KARNI HAI
    selectedAddOns = [];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            return Container(
              padding: const EdgeInsets.all(24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          item.name,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF1A1B2F),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "Customize your order",
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.grey.shade500,
                      ),
                    ),
                    const SizedBox(height: 20),

                    // 1. Variants List
                    if (item.variants.isNotEmpty) ...[
                      // FIX: Added inline mandatory text in red
                      Text.rich(
                        TextSpan(
                          text: "Select Variant ",
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1A1B2F),
                          ),
                          children: [
                            if (showVariantError)
                              const TextSpan(
                                text: " (Select 1 option)",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.redAccent,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        // 🌟 FIX: Removed outer BoxDecoration to eliminate the double-border clutter
                        child: Column(
                          // 🌟 FIX: Cleaned up the 'child' typo
                          children: item.variants.entries.map((entry) {
                            bool isSelected = selectedVariant == entry.key;
                            return GestureDetector(
                              onTap: () {
                                setModalState(() {
                                  selectedVariant = entry.key;
                                  showVariantError = false;
                                });
                                setState(() {});
                              },
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 14,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Colors.deepPurple.withAlpha(15)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isSelected
                                        ? Colors.deepPurple
                                        : Colors.grey.shade300,
                                    width: isSelected ? 1.5 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      height: 24,
                                      width: 24,
                                      child: Radio<String>(
                                        value: entry.key,
                                        groupValue: selectedVariant,
                                        activeColor: Colors.deepPurple,
                                        onChanged: (val) {
                                          setModalState(() {
                                            selectedVariant = val;
                                            showVariantError = false;
                                          });
                                          setState(() {});
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        entry.key,
                                        style: TextStyle(
                                          fontWeight: isSelected
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          fontSize: 14,
                                          color: isSelected
                                              ? Colors.deepPurple.shade900
                                              : Colors.black87,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      "₹${entry.value}",
                                      style: const TextStyle(
                                        color: Colors.deepPurple,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Add-ons List
                    if (item.addOns.isNotEmpty) ...[
                      const Text(
                        "Add-ons",
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A1B2F),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        // 🌟 FIX: Removed outer BoxDecoration here as well
                        child: Column(
                          children: item.addOns.entries.map((entry) {
                            bool isSelected = selectedAddOns.contains(
                              entry.key,
                            );
                            return GestureDetector(
                              onTap: () {
                                setModalState(() {
                                  if (isSelected) {
                                    selectedAddOns.remove(entry.key);
                                  } else {
                                    selectedAddOns.add(entry.key);
                                  }
                                });
                                setState(() {});
                              },
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 14,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Colors.deepPurple.withAlpha(10)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isSelected
                                        ? Colors.deepPurple.withAlpha(150)
                                        : Colors.grey.shade300,
                                    width: isSelected ? 1.5 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      height: 24,
                                      width: 24,
                                      child: Checkbox(
                                        value: isSelected,
                                        activeColor: Colors.deepPurple,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        onChanged: (val) {
                                          setModalState(() {
                                            if (val == true) {
                                              selectedAddOns.add(entry.key);
                                            } else {
                                              selectedAddOns.remove(entry.key);
                                            }
                                          });
                                          setState(() {});
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        entry.key,
                                        style: TextStyle(
                                          fontWeight: isSelected
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          fontSize: 14,
                                          color: Colors.black87,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      "+ ₹${entry.value}",
                                      style: const TextStyle(
                                        color: Colors.deepPurple,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Add to Cart Action
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurple,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: () {
                          // 🌟 BUG 2 FIX: Mandatory Variant Validation check
                          if (item.variants.isNotEmpty &&
                              selectedVariant == null) {
                            // FIX: Background snackbar removed, triggering inline error
                            setModalState(() {
                              showVariantError = true;
                            });
                            return; // Yahan se execution rok do
                          }

                          double finalPrice = item.price;
                          String uniqueCartKey = item.name;

                          if (selectedVariant != null) {
                            // 🌟 BUG 3 FIX: "+=" ko hatakar "=" kar diya (No Double Price Counting)
                            finalPrice =
                                item.variants[selectedVariant] ?? item.price;
                            uniqueCartKey += " - $selectedVariant";
                          }
                          if (selectedAddOns.isNotEmpty) {
                            finalPrice += selectedAddOns
                                .map((a) => item.addOns[a] ?? 0.0)
                                .fold<double>(
                                  0.0,
                                  (accTotal, p) => accTotal + p,
                                );
                            uniqueCartKey += " + ${selectedAddOns.join(", ")}";
                          }

                          _updateCart(uniqueCartKey, finalPrice, 1);
                          Navigator.pop(context);
                        },
                        child: const Text(
                          "Apply & Add to Cart",
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ), // <-- Close SingleChildScrollView
            );
          },
        ); // <-- Close StatefulBuilder
      },
    );
  }

  // 🌟 WELCOME SCREEN FLOATING ICON HELPER
  Widget _buildFloatingIcon({required IconData icon, required double size}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Center(
        child: Icon(icon, color: const Color(0xFF8C62FF), size: size * 0.5),
      ),
    );
  }
}

// 🌟 TOP HEADER WAVE CLIPPER
class TopHeaderClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    Path path = Path();
    path.lineTo(0, size.height * 0.75);

    // Wave bezier curve
    var firstControlPoint = Offset(size.width * 0.25, size.height * 0.65);
    var firstEndPoint = Offset(size.width * 0.5, size.height * 0.78);
    path.quadraticBezierTo(
      firstControlPoint.dx,
      firstControlPoint.dy,
      firstEndPoint.dx,
      firstEndPoint.dy,
    );

    var secondControlPoint = Offset(size.width * 0.75, size.height * 0.90);
    var secondEndPoint = Offset(size.width, size.height * 0.80);
    path.quadraticBezierTo(
      secondControlPoint.dx,
      secondControlPoint.dy,
      secondEndPoint.dx,
      secondEndPoint.dy,
    );

    path.lineTo(size.width, 0);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

// 🌟 DASHED LINE PAINTER
class DashedLinePainter extends CustomPainter {
  final Color color;
  DashedLinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    double dashWidth = 5, dashSpace = 4, startX = 0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    while (startX < size.width) {
      canvas.drawLine(Offset(startX, 0), Offset(startX + dashWidth, 0), paint);
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

// 🌟 MENU ITEM MODEL CLASS
class MenuItem {
  final String id;
  final String name;
  final double price;
  final String? description;
  final String? calories;
  final String? weight;
  final bool isVeg;
  final String category;
  final Map<String, double> variants;
  final Map<String, double> addOns;

  MenuItem({
    required this.id,
    required this.name,
    required this.price,
    this.description,
    this.calories,
    this.weight,
    required this.isVeg,
    required this.category,
    this.variants = const {},
    this.addOns = const {},
  });
}

// 🌟 PREMIUM LOADING SCREEN FOR CHECKOUT
Widget _buildPremiumLoadingOverlay() {
  return Positioned.fill(
    child: TweenAnimationBuilder(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 300),
      builder: (context, val, child) {
        return Opacity(
          opacity: val,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
            child: Container(
              color: Colors.black.withOpacity(0.6),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Food Cart Animation (Using standard CircularProgress for safety, wrapped beautifully)
                    Container(
                      padding: const EdgeInsets.all(25),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.deepPurple.withOpacity(0.4),
                            blurRadius: 20,
                            spreadRadius: 5,
                          ),
                        ],
                      ),
                      child: const CircularProgressIndicator(
                        color: Colors.deepPurple,
                        strokeWidth: 4,
                      ),
                    ),
                    const SizedBox(height: 25),
                    Text(
                      "Packing your order...",
                      style: GoogleFonts.cormorantGaramond(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      "Sending to kitchen seamlessly",
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.white70,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
