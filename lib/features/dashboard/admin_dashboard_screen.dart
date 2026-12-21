import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/formatters.dart';
import '../../core/providers.dart';
import '../inventory/manage_inventory_screen.dart';
import '../kitchen_checkout/order_queue_screen.dart';
import '../kitchen_checkout/verify_payment_screen.dart';
import '../menu_admin/manage_menu_screen.dart';
import 'qr_generator_screen.dart';

class AdminHomeScreen extends StatelessWidget {
  const AdminHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Breywboy Admin Portal'),
          actions: [
            IconButton(
              icon: const Icon(Icons.logout),
              onPressed: () async {
                await FirebaseAuth.instance.signOut();
                if (context.mounted) context.go('/login');
              },
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(icon: Icon(Icons.dashboard), text: 'Dashboard'),
              Tab(icon: Icon(Icons.qr_code), text: 'Table QRs'),
              Tab(icon: Icon(Icons.kitchen), text: 'Orders'),
              Tab(icon: Icon(Icons.point_of_sale), text: 'Checkouts'),
              Tab(icon: Icon(Icons.restaurant_menu), text: 'Menu'),
              Tab(icon: Icon(Icons.inventory), text: 'Inventory'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            AdminDashboardTab(),
            QrGeneratorScreen(),
            OrderQueueScreen(),
            VerifyPaymentScreen(),
            ManageMenuScreen(),
            ManageInventoryScreen(),
          ],
        ),
      ),
    );
  }
}

class AdminDashboardTab extends ConsumerStatefulWidget {
  const AdminDashboardTab({super.key});

  @override
  ConsumerState<AdminDashboardTab> createState() => _AdminDashboardTabState();
}

class _AdminDashboardTabState extends ConsumerState<AdminDashboardTab> {
  String _range = 'daily'; // daily, weekly, custom
  late DateTime _start;
  late DateTime _end;

  @override
  void initState() {
    super.initState();
    _applyRange('daily');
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
      _start = picked.start;
      _end = picked.end.add(const Duration(days: 1));
    });
  }

  @override
  Widget build(BuildContext context) {
    final lowStockCount = ref
            .watch(rawMaterialsProvider)
            .asData
            ?.value
            .where((m) => m.isLowStock)
            .length ??
        0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('Daily'),
              selected: _range == 'daily',
              onSelected: (_) => _applyRange('daily'),
            ),
            ChoiceChip(
              label: const Text('Weekly'),
              selected: _range == 'weekly',
              onSelected: (_) => _applyRange('weekly'),
            ),
            ChoiceChip(
              label: const Text('Custom Date Range'),
              selected: _range == 'custom',
              onSelected: (_) => _pickCustomRange(),
            ),
            Text(
              '${DateFormat('dd MMM').format(_start)} – ${DateFormat('dd MMM').format(_end.subtract(const Duration(seconds: 1)))}',
              style: const TextStyle(color: Colors.grey),
            ),
          ],
        ),
        const SizedBox(height: 16),
        StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('tables')
              .where('status', isEqualTo: 'occupied')
              .snapshots(),
          builder: (_, tableSnap) {
            final activeTables = tableSnap.data?.docs.length ?? 0;
            return StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('payments')
                  .where('status', isEqualTo: 'paid')
                  .snapshots(),
              builder: (_, paySnap) {
                final paidDocs = (paySnap.data?.docs ?? []).where((d) {
                  final ts = (d.data() as Map)['paidAt'] as Timestamp?;
                  if (ts == null) return false;
                  final dt = ts.toDate();
                  return !dt.isBefore(_start) && dt.isBefore(_end);
                }).toList();

                final totalRevenue = paidDocs.fold<double>(
                  0,
                  (s, d) =>
                      s + (((d.data() as Map)['amount'] as num? ?? 0).toDouble()),
                );

                // Aggregate revenue by day for bar chart
                final dailyTotals = <String, double>{};
                for (final d in paidDocs) {
                  final data = d.data() as Map;
                  final day = DateFormat('dd/MM')
                      .format((data['paidAt'] as Timestamp).toDate());
                  dailyTotals[day] = (dailyTotals[day] ?? 0) +
                      ((data['amount'] as num? ?? 0).toDouble());
                }
                final chartDays = dailyTotals.keys.toList();

                return StreamBuilder<QuerySnapshot>(
                  stream: FirebaseFirestore.instance
                      .collection('orders')
                      .snapshots(),
                  builder: (_, orderSnap) {
                    final rangeOrders = (orderSnap.data?.docs ?? []).where((d) {
                      final ts =
                          (d.data() as Map)['submittedAt'] as Timestamp?;
                      if (ts == null) return false;
                      final dt = ts.toDate();
                      return !dt.isBefore(_start) && dt.isBefore(_end);
                    }).toList();

                    final itemCounts = <String, int>{};
                    for (final o in rangeOrders) {
                      final items =
                          ((o.data() as Map)['items'] as List<dynamic>? ?? []);
                      for (final it in items) {
                        final name = it['name'] as String;
                        final qty = (it['quantity'] as num).toInt();
                        itemCounts[name] = (itemCounts[name] ?? 0) + qty;
                      }
                    }
                    final ranked = itemCounts.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value));

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            _KpiCard('Total Sales', formatRM(totalRevenue)),
                            _KpiCard('Orders', '${rangeOrders.length}'),
                            _KpiCard('Active Tables', '$activeTables'),
                            _KpiCard('Low Stock Alerts', '$lowStockCount',
                                alert: lowStockCount > 0),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const Text('Sales Report',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        if (paidDocs.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                  'RM 0.00 — No sales data available for this date range.'),
                            ),
                          )
                        else
                          SizedBox(
                            height: 240,
                            child: BarChart(
                              BarChartData(
                                titlesData: FlTitlesData(
                                  topTitles: const AxisTitles(
                                      sideTitles: SideTitles(showTitles: false)),
                                  rightTitles: const AxisTitles(
                                      sideTitles: SideTitles(showTitles: false)),
                                  bottomTitles: AxisTitles(
                                    sideTitles: SideTitles(
                                      showTitles: true,
                                      getTitlesWidget: (v, meta) {
                                        final idx = v.toInt();
                                        if (idx < 0 || idx >= chartDays.length) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(top: 6),
                                          child: Text(chartDays[idx],
                                              style: const TextStyle(
                                                  fontSize: 11)),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                                barGroups: List.generate(
                                  chartDays.length,
                                  (i) => BarChartGroupData(
                                    x: i,
                                    barRods: [
                                      BarChartRodData(
                                        toY: dailyTotals[chartDays[i]]!,
                                        width: 24,
                                        color: const Color(0xFF6F4E37),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 24),
                        const Text('Popular Food & Drink Recommendations',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        if (rangeOrders.length < 5)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                  'More sales data is needed to rank popular items (minimum 5 orders).'),
                            ),
                          )
                        else
                          ...ranked.take(5).map((e) => ListTile(
                                leading: const Icon(Icons.local_cafe),
                                title: Text(e.key),
                                trailing: Text('${e.value} sold'),
                              )),
                      ],
                    );
                  },
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final bool alert;
  const _KpiCard(this.label, this.value, {this.alert = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 170,
      child: Card(
        color: alert ? Colors.red.shade50 : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: alert ? Colors.red : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}