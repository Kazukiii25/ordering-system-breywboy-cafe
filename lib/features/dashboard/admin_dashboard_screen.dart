import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/formatters.dart';
import '../../core/portal_header.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../inventory/manage_inventory_screen.dart';
import '../kitchen_checkout/order_queue_screen.dart';
import '../kitchen_checkout/verify_payment_screen.dart';
import '../menu_admin/manage_menu_screen.dart';
import 'qr_generator_screen.dart';

const Color _kSoftSurface = Color(0xFFF6EFE7);
const Color _kAlertAccent = Color(0xFFB44C3A);
const Color _kAlertBg = Color(0xFFFDF2EF);

class AdminHomeScreen extends StatelessWidget {
  const AdminHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const PortalShell(
      subtitle: 'Admin Dashboard',
      fallbackRole: 'Admin',
      items: [
        PortalNavItem(
          label: 'Dashboard',
          icon: Icons.grid_view_outlined,
          selectedIcon: Icons.grid_view_rounded,
          screen: AdminDashboardTab(),
        ),
        PortalNavItem(
          label: 'Table QRs',
          icon: Icons.qr_code_2_outlined,
          selectedIcon: Icons.qr_code_2_rounded,
          screen: QrGeneratorScreen(),
        ),
        PortalNavItem(
          label: 'Orders',
          icon: Icons.receipt_long_outlined,
          selectedIcon: Icons.receipt_long_rounded,
          screen: OrderQueueScreen(),
        ),
        PortalNavItem(
          label: 'Checkouts',
          icon: Icons.point_of_sale_outlined,
          selectedIcon: Icons.point_of_sale_rounded,
          screen: VerifyPaymentScreen(),
        ),
        PortalNavItem(
          label: 'Menu',
          icon: Icons.restaurant_menu_outlined,
          selectedIcon: Icons.restaurant_menu_rounded,
          screen: ManageMenuScreen(),
        ),
        PortalNavItem(
          label: 'Inventory',
          icon: Icons.inventory_2_outlined,
          selectedIcon: Icons.inventory_2_rounded,
          screen: ManageInventoryScreen(),
        ),
      ],
    );
  }
}

class _MenuMeta {
  final double price;
  final String imageUrl;

  const _MenuMeta({required this.price, required this.imageUrl});
}

class _ItemStats {
  final String name;
  int qty;
  double revenue;

  _ItemStats({required this.name, this.qty = 0, this.revenue = 0});
}

class _ChartBucket {
  final String label;
  final double value;

  const _ChartBucket(this.label, this.value);
}

class _DeltaInfo {
  final String text;
  final bool positive;
  final bool neutral;

  const _DeltaInfo({
    required this.text,
    this.positive = false,
    this.neutral = false,
  });
}

class AdminDashboardTab extends ConsumerStatefulWidget {
  const AdminDashboardTab({super.key});

  @override
  ConsumerState<AdminDashboardTab> createState() => _AdminDashboardTabState();
}

class _AdminDashboardTabState extends ConsumerState<AdminDashboardTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';
  String _range = 'daily'; // daily, weekly, custom
  String _chartMode = 'revenue'; // revenue, orders
  late DateTime _start;
  late DateTime _end;

  @override
  void initState() {
    super.initState();
    _applyRange('daily');
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _applyRange(String r) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    setState(() {
      _range = r;
      if (r == 'daily') {
        _start = todayStart;
        _end = todayStart.add(const Duration(days: 1));
      } else if (r == 'weekly') {
        _start = todayStart.subtract(const Duration(days: 6));
        _end = todayStart.add(const Duration(days: 1));
      }
    });
  }

  Future<void> _pickCustomRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2025),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked == null) return;
    setState(() {
      _range = 'custom';
      _start = DateTime(picked.start.year, picked.start.month, picked.start.day);
      _end = DateTime(picked.end.year, picked.end.month, picked.end.day)
          .add(const Duration(days: 1));
    });
  }

  void _jumpToTab(int index) {
    PortalShell.jumpTo(context, index);
  }

  Map<String, dynamic> _asMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return const {};
  }

  double _asDouble(Object? raw) {
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw?.toString() ?? '') ?? 0.0;
  }

  DateTime? _asDate(Object? raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  bool _inWindow(DateTime? dt, DateTime start, DateTime end) {
    if (dt == null) return false;
    return !dt.isBefore(start) && dt.isBefore(end);
  }

  String _periodNoun() {
    if (_range == 'daily') return 'vs yesterday';
    if (_range == 'weekly') return 'vs prev 7d';
    return 'vs prev period';
  }

  _DeltaInfo _buildDelta(double current, double previous) {
    if (previous <= 0 && current <= 0) {
      return _DeltaInfo(text: '0% ${_periodNoun()}', neutral: true);
    }
    if (previous <= 0 && current > 0) {
      return _DeltaInfo(text: 'New ${_periodNoun()}', positive: true);
    }
    final pct = ((current - previous) / previous) * 100;
    final sign = pct >= 0 ? '+' : '';
    return _DeltaInfo(
      text: '$sign${pct.toStringAsFixed(1)}% ${_periodNoun()}',
      positive: pct >= 0,
    );
  }

  double _orderTotal(Map<String, dynamic> data, Map<String, _MenuMeta> menu) {
    for (final key in ['total', 'totalAmount', 'amount', 'grandTotal', 'subtotal']) {
      final val = _asDouble(data[key]);
      if (val > 0) return val;
    }
    final items = (data['items'] as List<dynamic>? ?? const []);
    double sum = 0;
    for (final rawItem in items) {
      final it = _asMap(rawItem);
      final name = it['name']?.toString() ?? '';
      final qty = _asDouble(it['quantity']);
      final itemPrice = _asDouble(it['unitPrice'] ?? it['price']);
      final fallback = menu[name.toLowerCase()]?.price ?? 0;
      sum += (itemPrice > 0 ? itemPrice : fallback) * qty;
    }
    return sum;
  }

  String _displayTable(Object? rawTable) {
    final raw = (rawTable?.toString() ?? '').trim();
    if (raw.isEmpty) return '—';
    return raw.replaceFirst(RegExp(r'^[Tt]'), '');
  }

  List<_ChartBucket> _buildBuckets(
    List<QueryDocumentSnapshot> paidDocs,
    List<QueryDocumentSnapshot> orderDocs,
  ) {
    final days = math.max(1, _end.difference(_start).inDays);
    final isRevenue = _chartMode == 'revenue';

    if (days <= 1) {
      const labels = ['12 AM', '3 AM', '6 AM', '9 AM', '12 PM', '3 PM', '6 PM', '9 PM'];
      final values = List<double>.filled(8, 0.0);

      if (isRevenue) {
        for (final doc in paidDocs) {
          final data = _asMap(doc.data());
          final dt = _asDate(data['paidAt']);
          if (dt == null) continue;
          final idx = (dt.hour ~/ 3).clamp(0, 7);
          values[idx] += _asDouble(data['amount']);
        }
      } else {
        for (final doc in orderDocs) {
          final data = _asMap(doc.data());
          final dt = _asDate(data['submittedAt']);
          if (dt == null) continue;
          final idx = (dt.hour ~/ 3).clamp(0, 7);
          values[idx] += 1;
        }
      }

      return List.generate(8, (i) => _ChartBucket(labels[i], values[i]));
    }

    final bucketCount = math.min(days, 10);
    final stepDays = (days / bucketCount).ceil();
    final actualCount = (days / stepDays).ceil();
    final values = List<double>.filled(actualCount, 0.0);
    final labels = List<String>.generate(actualCount, (i) {
      final bucketDate = _start.add(Duration(days: i * stepDays));
      return DateFormat('dd MMM').format(bucketDate);
    });

    if (isRevenue) {
      for (final doc in paidDocs) {
        final data = _asMap(doc.data());
        final dt = _asDate(data['paidAt']);
        if (dt == null) continue;
        final diffDays = dt.difference(_start).inDays;
        final idx = (diffDays ~/ stepDays).clamp(0, actualCount - 1);
        values[idx] += _asDouble(data['amount']);
      }
    } else {
      for (final doc in orderDocs) {
        final data = _asMap(doc.data());
        final dt = _asDate(data['submittedAt']);
        if (dt == null) continue;
        final diffDays = dt.difference(_start).inDays;
        final idx = (diffDays ~/ stepDays).clamp(0, actualCount - 1);
        values[idx] += 1;
      }
    }

    return List.generate(actualCount, (i) => _ChartBucket(labels[i], values[i]));
  }

  String _formatAxisNumber(double v) {
    if (_chartMode == 'orders') return v.round().toString();
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)}k';
    return v.round().toString();
  }

  @override
  Widget build(BuildContext context) {
    final materials = ref.watch(rawMaterialsProvider).asData?.value ?? const [];
    final lowStockCount = materials.where((m) => m.isLowStock).length;
    final totalMaterials = materials.length;

    final periodDuration = _end.difference(_start);
    final prevStart = _start.subtract(periodDuration);
    final prevEnd = _start;

    return Container(
      color: CafeColors.cream,
      child: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('tables').snapshots(),
        builder: (_, tableSnap) {
          final tableDocs = tableSnap.data?.docs ?? const [];
          final totalTables = tableDocs.length;
          final activeTables = tableDocs
              .where((d) => _asMap(d.data())['status'] == 'occupied')
              .length;

          return StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance.collection('menuItems').snapshots(),
            builder: (_, menuSnap) {
              final menuMap = <String, _MenuMeta>{};
              for (final doc in menuSnap.data?.docs ?? const []) {
                final data = _asMap(doc.data());
                final name = (data['name']?.toString() ?? '').trim().toLowerCase();
                if (name.isEmpty) continue;
                final img = (data['imageUrl'] ?? data['imgUrl'] ?? data['photoUrl'] ?? '')
                    .toString()
                    .trim();
                menuMap[name] = _MenuMeta(
                  price: _asDouble(data['price']),
                  imageUrl: img,
                );
              }

              return StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('payments')
                    .where('status', isEqualTo: 'paid')
                    .snapshots(),
                builder: (_, paySnap) {
                  final allPaid = paySnap.data?.docs ?? const [];
                  final paidDocs = <QueryDocumentSnapshot>[];
                  final prevPaidDocs = <QueryDocumentSnapshot>[];
                  final sessionPayment = <String, String>{};

                  for (final d in allPaid) {
                    final data = _asMap(d.data());
                    final sessionId = data['sessionId']?.toString();
                    if (sessionId != null && sessionId.isNotEmpty) {
                      final method =
                          (data['method'] ?? data['paymentMethod'] ?? 'Paid')
                              .toString();
                      sessionPayment[sessionId] = _capitalize(method);
                    }

                    final dt = _asDate(data['paidAt']);
                    if (_inWindow(dt, _start, _end)) {
                      paidDocs.add(d);
                    } else if (_inWindow(dt, prevStart, prevEnd)) {
                      prevPaidDocs.add(d);
                    }
                  }

                  final totalRevenue = paidDocs.fold<double>(
                    0,
                    (s, d) => s + _asDouble(_asMap(d.data())['amount']),
                  );
                  final prevRevenue = prevPaidDocs.fold<double>(
                    0,
                    (s, d) => s + _asDouble(_asMap(d.data())['amount']),
                  );

                  return StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('orders')
                        .snapshots(),
                    builder: (_, orderSnap) {
                      final allOrders = orderSnap.data?.docs ?? const [];
                      final rangeOrders = <QueryDocumentSnapshot>[];
                      final prevOrders = <QueryDocumentSnapshot>[];

                      for (final d in allOrders) {
                        final dt = _asDate(_asMap(d.data())['submittedAt']);
                        if (_inWindow(dt, _start, _end)) {
                          rangeOrders.add(d);
                        } else if (_inWindow(dt, prevStart, prevEnd)) {
                          prevOrders.add(d);
                        }
                      }

                      rangeOrders.sort((a, b) {
                        final aDt = _asDate(_asMap(a.data())['submittedAt']) ??
                            DateTime.fromMillisecondsSinceEpoch(0);
                        final bDt = _asDate(_asMap(b.data())['submittedAt']) ??
                            DateTime.fromMillisecondsSinceEpoch(0);
                        return bDt.compareTo(aDt);
                      });

                      final itemStats = <String, _ItemStats>{};
                      for (final o in rangeOrders) {
                        final items =
                            (_asMap(o.data())['items'] as List<dynamic>? ??
                                const []);
                        for (final rawItem in items) {
                          final it = _asMap(rawItem);
                          final name = it['name']?.toString() ?? 'Item';
                          final qty = _asDouble(it['quantity']).round();
                          final unitPrice = _asDouble(it['unitPrice'] ?? it['price']);
                          final resolvedPrice = unitPrice > 0
                              ? unitPrice
                              : (menuMap[name.toLowerCase()]?.price ?? 0);
                          final stat = itemStats.putIfAbsent(
                            name,
                            () => _ItemStats(name: name),
                          );
                          stat.qty += qty;
                          stat.revenue += resolvedPrice * qty;
                        }
                      }

                      final rankedItems = itemStats.values.toList()
                        ..sort((a, b) => b.qty.compareTo(a.qty));

                      final buckets = _buildBuckets(paidDocs, rangeOrders);

                      final query = _searchQuery.trim().toLowerCase();
                      final filteredOrders = query.isEmpty
                          ? rangeOrders
                          : rangeOrders.where((doc) {
                              final data = _asMap(doc.data());
                              final idMatch = doc.id.toLowerCase().contains(query);
                              final tableMatch =
                                  (data['tableId']?.toString() ?? '')
                                      .toLowerCase()
                                      .contains(query);
                              final statusMatch =
                                  (data['status']?.toString() ?? '')
                                      .toLowerCase()
                                      .contains(query);
                              final sessionId = data['sessionId']?.toString() ?? '';
                              final payMatch = (sessionPayment[sessionId] ??
                                      data['paymentMethod']?.toString() ??
                                      '')
                                  .toLowerCase()
                                  .contains(query);
                              final items =
                                  (data['items'] as List<dynamic>? ?? const []);
                              final itemMatch = items.any((it) =>
                                  (_asMap(it)['name']?.toString() ?? '')
                                      .toLowerCase()
                                      .contains(query));
                              return idMatch ||
                                  tableMatch ||
                                  statusMatch ||
                                  payMatch ||
                                  itemMatch;
                            }).toList();

                      final ordersProgress = prevOrders.isNotEmpty
                          ? (rangeOrders.length / (prevOrders.length * 1.25))
                          : (rangeOrders.isNotEmpty ? 0.65 : 0.0);
                      final salesProgress = prevRevenue > 0
                          ? (totalRevenue / (prevRevenue * 1.25))
                          : (totalRevenue > 0 ? 0.72 : 0.0);
                      final tableProgress =
                          totalTables > 0 ? (activeTables / totalTables) : 0.0;
                      final stockProgress = totalMaterials > 0
                          ? (lowStockCount / totalMaterials)
                          : 0.0;

                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1280),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildHeader(),
                                const SizedBox(height: 20),
                                _buildKpiGrid(
                                  ordersCount: rangeOrders.length,
                                  ordersDelta: _buildDelta(
                                    rangeOrders.length.toDouble(),
                                    prevOrders.length.toDouble(),
                                  ),
                                  ordersProgress: ordersProgress,
                                  activeTables: activeTables,
                                  totalTables: totalTables,
                                  tableProgress: tableProgress,
                                  totalRevenue: totalRevenue,
                                  salesDelta: _buildDelta(totalRevenue, prevRevenue),
                                  salesProgress: salesProgress,
                                  lowStockCount: lowStockCount,
                                  stockProgress: stockProgress,
                                ),
                                const SizedBox(height: 20),
                                LayoutBuilder(
                                  builder: (_, constraints) {
                                    final salesCard = _buildSalesChartCard(buckets);
                                    final trendingCard = _buildTrendingCard(
                                      rankedItems: rankedItems,
                                      menuMap: menuMap,
                                      orderCount: rangeOrders.length,
                                    );

                                    if (constraints.maxWidth >= 900) {
                                      return Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(flex: 7, child: salesCard),
                                          const SizedBox(width: 20),
                                          Expanded(flex: 4, child: trendingCard),
                                        ],
                                      );
                                    }
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        salesCard,
                                        const SizedBox(height: 20),
                                        trendingCard,
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 20),
                                _buildRecentOrdersCard(
                                  orders: filteredOrders,
                                  totalInRange: rangeOrders.length,
                                  menuMap: menuMap,
                                  sessionPayment: sessionPayment,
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
          );
        },
      ),
    );
  }

  Widget _buildHeader() {
    return Wrap(
      spacing: 16,
      runSpacing: 14,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const _DashboardGreeting(),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              width: 240,
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: CafeColors.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: CafeColors.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      style: const TextStyle(
                        fontSize: 13,
                        color: CafeColors.espresso,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Search orders or tables...',
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: CafeColors.textMuted,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (_searchQuery.isNotEmpty)
                    InkWell(
                      onTap: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                      child: const Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: CafeColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: CafeColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RangePill(
                    label: 'Daily',
                    selected: _range == 'daily',
                    onTap: () => _applyRange('daily'),
                  ),
                  _RangePill(
                    label: 'Weekly',
                    selected: _range == 'weekly',
                    onTap: () => _applyRange('weekly'),
                  ),
                  _RangePill(
                    label: 'Custom',
                    selected: _range == 'custom',
                    onTap: _pickCustomRange,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKpiGrid({
    required int ordersCount,
    required _DeltaInfo ordersDelta,
    required double ordersProgress,
    required int activeTables,
    required int totalTables,
    required double tableProgress,
    required double totalRevenue,
    required _DeltaInfo salesDelta,
    required double salesProgress,
    required int lowStockCount,
    required double stockProgress,
  }) {
    final cards = <Widget>[
      _DashboardKpiCard(
        icon: Icons.shopping_bag_outlined,
        label: 'Total Orders',
        subLabel: ordersDelta.text,
        subColor: ordersDelta.neutral
            ? CafeColors.textMuted
            : (ordersDelta.positive ? CafeColors.matcha : _kAlertAccent),
        value: '$ordersCount',
        progress: ordersProgress,
        barColor: CafeColors.roast,
      ),
      _DashboardKpiCard(
        icon: Icons.table_restaurant_outlined,
        label: 'Active Tables',
        subLabel: totalTables > 0
            ? '$activeTables of $totalTables occupied'
            : 'No tables configured',
        subColor: activeTables > 0 ? CafeColors.matcha : CafeColors.textMuted,
        value: totalTables > 0 ? '$activeTables / $totalTables' : '$activeTables',
        progress: tableProgress,
        barColor: CafeColors.caramel,
        onTap: () => _jumpToTab(1),
      ),
      _DashboardKpiCard(
        icon: Icons.payments_outlined,
        label: 'Total Sales',
        subLabel: salesDelta.text,
        subColor: salesDelta.neutral
            ? CafeColors.textMuted
            : (salesDelta.positive ? CafeColors.matcha : _kAlertAccent),
        value: formatRM(totalRevenue),
        progress: salesProgress,
        barColor: CafeColors.espresso,
      ),
      _DashboardKpiCard(
        icon: Icons.inventory_2_outlined,
        label: 'Low Stock Alerts',
        subLabel: lowStockCount > 0 ? 'Tap to restock' : 'All stock healthy',
        subColor: lowStockCount > 0 ? _kAlertAccent : CafeColors.matcha,
        value: '$lowStockCount',
        progress: stockProgress,
        barColor: lowStockCount > 0 ? _kAlertAccent : CafeColors.matcha,
        alert: lowStockCount > 0,
        onTap: () => _jumpToTab(5),
      ),
    ];

    return LayoutBuilder(
      builder: (_, constraints) {
        const gap = 16.0;
        if (constraints.maxWidth >= 980) {
          return Row(
            children: [
              for (int i = 0; i < cards.length; i++) ...[
                Expanded(child: cards[i]),
                if (i != cards.length - 1) const SizedBox(width: gap),
              ],
            ],
          );
        }
        if (constraints.maxWidth >= 560) {
          final halfWidth = (constraints.maxWidth - gap) / 2;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: cards
                .map((c) => SizedBox(width: halfWidth, child: c))
                .toList(),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < cards.length; i++) ...[
              cards[i],
              if (i != cards.length - 1) const SizedBox(height: 12),
            ],
          ],
        );
      },
    );
  }

  Widget _buildSalesChartCard(List<_ChartBucket> buckets) {
    final isRevenue = _chartMode == 'revenue';
    double peakValue = 0;
    int peakIndex = -1;
    for (int i = 0; i < buckets.length; i++) {
      if (buckets[i].value > peakValue) {
        peakValue = buckets[i].value;
        peakIndex = i;
      }
    }

    final maxY = peakValue <= 0 ? (isRevenue ? 100.0 : 8.0) : peakValue * 1.28;
    final yInterval = maxY / 4;
    final spots = List.generate(
      buckets.length,
      (i) => FlSpot(i.toDouble(), buckets[i].value),
    );
    final labelStep = buckets.length > 7 ? 2 : 1;

    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Sales Analytics',
                    style: TextStyle(
                      color: CafeColors.espresso,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isRevenue ? 'Paid revenue trend (RM)' : 'Order volume trend',
                    style: const TextStyle(
                      color: CafeColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (peakIndex >= 0 && peakValue > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: CafeColors.caramel.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        isRevenue
                            ? 'Peak: ${formatRM(peakValue)} · ${buckets[peakIndex].label}'
                            : 'Peak: ${peakValue.round()} · ${buckets[peakIndex].label}',
                        style: const TextStyle(
                          color: CafeColors.espresso,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: CafeColors.cream,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: CafeColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _RangePill(
                          label: 'RM',
                          selected: isRevenue,
                          compact: true,
                          onTap: () => setState(() => _chartMode = 'revenue'),
                        ),
                        _RangePill(
                          label: 'Orders',
                          selected: !isRevenue,
                          compact: true,
                          onTap: () => setState(() => _chartMode = 'orders'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 250,
            child: peakValue <= 0
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: const BoxDecoration(
                            color: _kSoftSurface,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.show_chart_rounded,
                            color: CafeColors.roast,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          isRevenue
                              ? 'RM 0.00 — No paid sales recorded for this range.'
                              : 'No orders recorded for this range yet.',
                          style: const TextStyle(
                            color: CafeColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  )
                : LineChart(
                    LineChartData(
                      minX: 0,
                      maxX: math.max(1, buckets.length - 1).toDouble(),
                      minY: 0,
                      maxY: maxY,
                      gridData: FlGridData(
                        show: true,
                        drawVerticalLine: false,
                        horizontalInterval: yInterval,
                        getDrawingHorizontalLine: (_) => FlLine(
                          color: CafeColors.border,
                          strokeWidth: 1,
                          dashArray: [5, 5],
                        ),
                      ),
                      borderData: FlBorderData(show: false),
                      lineTouchData: LineTouchData(
                        enabled: true,
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipItems: (touchedSpots) {
                            return touchedSpots.map((spot) {
                              final idx =
                                  spot.x.round().clamp(0, buckets.length - 1);
                              final lbl = buckets[idx].label;
                              final valText = isRevenue
                                  ? formatRM(spot.y)
                                  : '${spot.y.round()} orders';
                              return LineTooltipItem(
                                '$lbl\n$valText',
                                const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              );
                            }).toList();
                          },
                        ),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: isRevenue ? 46 : 32,
                            interval: yInterval,
                            getTitlesWidget: (value, meta) {
                              if (value > maxY * 0.99) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text(
                                  _formatAxisNumber(value),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    color: CafeColors.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 30,
                            interval: 1,
                            getTitlesWidget: (value, meta) {
                              if (value != value.roundToDouble()) {
                                return const SizedBox.shrink();
                              }
                              final idx = value.toInt();
                              if (idx < 0 || idx >= buckets.length) {
                                return const SizedBox.shrink();
                              }
                              if (idx % labelStep != 0 &&
                                  idx != buckets.length - 1) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text(
                                  buckets[idx].label,
                                  style: const TextStyle(
                                    color: CafeColors.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      lineBarsData: [
                        LineChartBarData(
                          spots: spots,
                          isCurved: true,
                          curveSmoothness: 0.36,
                          color: CafeColors.roast,
                          barWidth: 3,
                          isStrokeCapRound: true,
                          dotData: FlDotData(
                            show: true,
                            getDotPainter: (spot, percent, barData, index) {
                              final isPeak = index == peakIndex;
                              return FlDotCirclePainter(
                                radius: isPeak ? 6 : 2.5,
                                color: isPeak
                                    ? CafeColors.caramel
                                    : Colors.transparent,
                                strokeWidth: isPeak ? 2.5 : 0,
                                strokeColor: Colors.white,
                              );
                            },
                          ),
                          belowBarData: BarAreaData(
                            show: true,
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                CafeColors.caramel.withOpacity(0.32),
                                CafeColors.caramel.withOpacity(0.02),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrendingCard({
    required List<_ItemStats> rankedItems,
    required Map<String, _MenuMeta> menuMap,
    required int orderCount,
  }) {
    final top = rankedItems.take(5).toList();
    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Trending Menu',
                  style: TextStyle(
                    color: CafeColors.espresso,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _jumpToTab(4),
                style: TextButton.styleFrom(
                  foregroundColor: CafeColors.roast,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                ),
                child: const Text(
                  'See all',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (orderCount < 5)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _kSoftSurface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.local_cafe_rounded,
                        size: 18,
                        color: CafeColors.roast,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Gathering order data',
                          style: TextStyle(
                            color: CafeColors.espresso,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'More sales data is needed to rank popular items (minimum 5 orders).',
                    style: TextStyle(
                      color: CafeColors.textMuted,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: (orderCount / 5).clamp(0.0, 1.0),
                      minHeight: 7,
                      backgroundColor: Colors.white,
                      valueColor:
                          const AlwaysStoppedAnimation<Color>(CafeColors.caramel),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$orderCount / 5 orders in selected range',
                    style: const TextStyle(
                      color: CafeColors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < top.length; i++) ...[
                  _TrendingItemRow(
                    rank: i + 1,
                    item: top[i],
                    meta: menuMap[top[i].name.toLowerCase()],
                  ),
                  if (i != top.length - 1)
                    Divider(
                      height: 18,
                      color: CafeColors.border.withOpacity(0.65),
                    ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildRecentOrdersCard({
    required List<QueryDocumentSnapshot> orders,
    required int totalInRange,
    required Map<String, _MenuMeta> menuMap,
    required Map<String, String> sessionPayment,
  }) {
    final visible = orders.take(10).toList();

    return _SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Recent Orders',
                style: TextStyle(
                  color: CafeColors.espresso,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: _kSoftSurface,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _searchQuery.trim().isEmpty
                      ? '$totalInRange total'
                      : '${orders.length} of $totalInRange',
                  style: const TextStyle(
                    color: CafeColors.roast,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => _jumpToTab(2),
                style: TextButton.styleFrom(
                  foregroundColor: CafeColors.roast,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                ),
                child: const Text(
                  'See all',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  _searchQuery.trim().isEmpty
                      ? 'No orders placed in this date range yet.'
                      : 'No orders match "$_searchQuery".',
                  style: const TextStyle(
                    color: CafeColors.textMuted,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (_, constraints) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: math.max(constraints.maxWidth, 720),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: _kSoftSurface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            children: [
                              SizedBox(width: 36, child: _HeaderCell('#')),
                              Expanded(flex: 3, child: _HeaderCell('Items')),
                              Expanded(
                                flex: 2,
                                child: _HeaderCell('Date & Time'),
                              ),
                              SizedBox(width: 84, child: _HeaderCell('Table')),
                              SizedBox(width: 104, child: _HeaderCell('Total')),
                              SizedBox(
                                width: 96,
                                child: _HeaderCell('Payment'),
                              ),
                              SizedBox(width: 108, child: _HeaderCell('Status')),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (int i = 0; i < visible.length; i++) ...[
                          _buildOrderRow(
                            index: i + 1,
                            doc: visible[i],
                            menuMap: menuMap,
                            sessionPayment: sessionPayment,
                          ),
                          if (i != visible.length - 1)
                            Divider(
                              height: 1,
                              color: CafeColors.border.withOpacity(0.55),
                            ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildOrderRow({
    required int index,
    required QueryDocumentSnapshot doc,
    required Map<String, _MenuMeta> menuMap,
    required Map<String, String> sessionPayment,
  }) {
    final data = _asMap(doc.data());
    final items = (data['items'] as List<dynamic>? ?? const []);
    final firstItem =
        items.isNotEmpty ? _asMap(items.first) : const <String, dynamic>{};
    final firstName = firstItem['name']?.toString() ?? 'Order';
    final extraCount = math.max(0, items.length - 1);
    final itemLabel = extraCount > 0 ? '$firstName +$extraCount more' : firstName;
    final shortId =
        doc.id.length > 6 ? doc.id.substring(0, 6).toUpperCase() : doc.id.toUpperCase();
    final dt = _asDate(data['submittedAt']);
    final dtText = dt != null ? DateFormat('dd MMM yyyy, hh:mm a').format(dt) : '—';
    final tableText = _displayTable(data['tableId'] ?? data['tableNumber']);
    final total = _orderTotal(data, menuMap);
    final sessionId = data['sessionId']?.toString() ?? '';
    final paymentText = sessionPayment[sessionId] ??
        _capitalize((data['paymentMethod'] ?? 'Pending').toString());
    final statusRaw =
        (data['status']?.toString() ?? 'pending').trim().toLowerCase();
    final imgUrl = menuMap[firstName.toLowerCase()]?.imageUrl ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Text(
              index.toString().padLeft(2, '0'),
              style: const TextStyle(
                color: CafeColors.textMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Row(
              children: [
                _ItemAvatar(imageUrl: imgUrl, size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        itemLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CafeColors.espresso,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '#$shortId',
                        style: const TextStyle(
                          color: CafeColors.textMuted,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              dtText,
              style: const TextStyle(
                color: CafeColors.textMuted,
                fontSize: 12.5,
              ),
            ),
          ),
          SizedBox(
            width: 84,
            child: Text(
              tableText,
              style: const TextStyle(
                color: CafeColors.espresso,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          SizedBox(
            width: 104,
            child: Text(
              total > 0 ? formatRM(total) : '—',
              style: const TextStyle(
                color: CafeColors.espresso,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(
            width: 96,
            child: Text(
              paymentText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: CafeColors.textMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          SizedBox(
            width: 108,
            child: Align(
              alignment: Alignment.centerLeft,
              child: _StatusPill(status: statusRaw),
            ),
          ),
        ],
      ),
    );
  }

  String _capitalize(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return '—';
    return cleaned[0].toUpperCase() + cleaned.substring(1).toLowerCase();
  }
}

class _SectionCard extends StatelessWidget {
  final Widget child;

  const _SectionCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: CafeColors.border.withOpacity(0.8)),
        boxShadow: [
          BoxShadow(
            color: CafeColors.espresso.withOpacity(0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _RangePill extends StatelessWidget {
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  const _RangePill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 14,
          vertical: compact ? 5 : 7,
        ),
        decoration: BoxDecoration(
          color: selected ? CafeColors.roast : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : CafeColors.textMuted,
            fontSize: compact ? 11.5 : 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _DashboardKpiCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subLabel;
  final Color subColor;
  final String value;
  final double progress;
  final Color barColor;
  final bool alert;
  final VoidCallback? onTap;

  const _DashboardKpiCard({
    required this.icon,
    required this.label,
    required this.subLabel,
    required this.subColor,
    required this.value,
    required this.progress,
    required this.barColor,
    this.alert = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = alert ? _kAlertBg : Colors.white;
    final iconBg = alert ? _kAlertAccent.withOpacity(0.12) : _kSoftSurface;
    final iconColor = alert ? _kAlertAccent : CafeColors.roast;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: alert
                  ? _kAlertAccent.withOpacity(0.35)
                  : CafeColors.border.withOpacity(0.8),
            ),
            boxShadow: [
              BoxShadow(
                color: CafeColors.espresso.withOpacity(0.035),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(icon, size: 20, color: iconColor),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CafeColors.espresso,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: subColor,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      color: alert ? _kAlertAccent : CafeColors.espresso,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0),
                        minHeight: 7,
                        backgroundColor: alert
                            ? _kAlertAccent.withOpacity(0.14)
                            : CafeColors.cream,
                        valueColor: AlwaysStoppedAnimation<Color>(barColor),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrendingItemRow extends StatelessWidget {
  final int rank;
  final _ItemStats item;
  final _MenuMeta? meta;

  const _TrendingItemRow({
    required this.rank,
    required this.item,
    required this.meta,
  });

  @override
  Widget build(BuildContext context) {
    final unitOrRevenue = (meta?.price ?? 0) > 0
        ? formatRM(meta!.price)
        : (item.revenue > 0 ? formatRM(item.revenue) : '—');

    return Row(
      children: [
        _ItemAvatar(imageUrl: meta?.imageUrl ?? '', size: 42),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: CafeColors.espresso,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '#$rank · $unitOrRevenue',
                style: const TextStyle(
                  color: CafeColors.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: _kSoftSurface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            '${item.qty}',
            style: const TextStyle(
              color: CafeColors.espresso,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}

class _ItemAvatar extends StatelessWidget {
  final String imageUrl;
  final double size;

  const _ItemAvatar({required this.imageUrl, required this.size});

  @override
  Widget build(BuildContext context) {
    final hasUrl = imageUrl.startsWith('http');
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: size,
        height: size,
        color: _kSoftSurface,
        child: hasUrl
            ? Image.network(
                imageUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Icon(
                  Icons.local_cafe_rounded,
                  size: size * 0.48,
                  color: CafeColors.roast,
                ),
              )
            : Icon(
                Icons.local_cafe_rounded,
                size: size * 0.48,
                color: CafeColors.roast,
              ),
      ),
    );
  }
}

class _HeaderCell extends StatelessWidget {
  final String text;

  const _HeaderCell(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: CafeColors.textMuted,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String status;

  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;

    switch (status) {
      case 'served':
      case 'completed':
      case 'paid':
      case 'ready':
        bg = CafeColors.matcha.withOpacity(0.14);
        fg = CafeColors.matcha;
        break;
      case 'preparing':
      case 'in_progress':
        bg = CafeColors.caramel.withOpacity(0.2);
        fg = CafeColors.espresso;
        break;
      case 'cancelled':
      case 'rejected':
        bg = _kAlertBg;
        fg = _kAlertAccent;
        break;
      default:
        bg = _kSoftSurface;
        fg = CafeColors.roast;
    }

    final display = status.isEmpty
        ? 'Pending'
        : (status[0].toUpperCase() + status.substring(1).replaceAll('_', ' '));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        display,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: fg,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _DashboardGreeting extends StatefulWidget {
  const _DashboardGreeting();

  @override
  State<_DashboardGreeting> createState() => _DashboardGreetingState();
}

class _DashboardGreetingState extends State<_DashboardGreeting> {
  String _displayName = '';

  @override
  void initState() {
    super.initState();
    _loadName();
  }

  Future<void> _loadName() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final authName = user.displayName?.trim() ?? '';
    final emailName = _nameFromEmail(user.email);
    final fallback = authName.isNotEmpty ? authName : emailName;

    if (mounted && fallback.isNotEmpty) {
      setState(() => _displayName = _firstName(fallback));
    }

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final data = doc.data();
      final rawName = (data?['name'] ??
              data?['fullName'] ??
              data?['displayName'] ??
              data?['username'])
          ?.toString()
          .trim();
      if (mounted && rawName != null && rawName.isNotEmpty) {
        setState(() => _displayName = _firstName(rawName));
      }
    } catch (_) {
      // Keeps FirebaseAuth / email fallback name if Firestore read fails
    }
  }

  String _nameFromEmail(String? email) {
    if (email == null || email.trim().isEmpty) return '';
    final local = email.split('@').first.trim();
    return local
        .split(RegExp(r'[._-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }

  String _firstName(String raw) {
    final parts = raw
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    return parts.isEmpty ? '' : parts.first;
  }

  String _greetingPeriod() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final greeting = _displayName.isNotEmpty
        ? '${_greetingPeriod()}, $_displayName!'
        : '${_greetingPeriod()}!';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                greeting,
                style: const TextStyle(
                  color: CafeColors.espresso,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.wb_sunny_rounded,
              size: 23,
              color: Color(0xFFF59E0B),
            ),
          ],
        ),
        const SizedBox(height: 3),
        const Text(
          "Here's what's happening at your coffee shop today.",
          style: TextStyle(
            color: CafeColors.textMuted,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}