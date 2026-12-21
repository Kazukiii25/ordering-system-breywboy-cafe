import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatters.dart';
import '../../core/providers.dart';
import '../../models/payment_model.dart';

class SplitBillScreen extends ConsumerWidget {
  final String tableId;
  final String sessionId;
  final String participantId;

  const SplitBillScreen({
    super.key,
    required this.tableId,
    required this.sessionId,
    this.participantId = '',
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(sessionOrdersProvider(sessionId));
    final payments =
        ref.watch(sessionPaymentsProvider(sessionId)).asData?.value ?? [];

    return Scaffold(
      appBar: AppBar(
        title: Text('Table Bill — Table $tableId'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            final suffix =
                participantId.isNotEmpty ? '?p=$participantId' : '';
            context.go('/table/$tableId/session/$sessionId$suffix');
          },
        ),
      ),
      body: ordersAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (orders) {
          if (orders.isEmpty) {
            return const Center(
              child: Text(
                'RM 0.00\nNo submitted orders yet.\nSubmit your shared cart to send your bill to the counter.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16),
              ),
            );
          }

          // Group shares by participant UID across all submitted rounds
          final Map dinerNames = {};
          final Map dinerRows = {};
          final Map dinerCents = {};
          int grandTotalCents = 0;

          for (final order in orders) {
            for (final item in order.items) {
              grandTotalCents += (item.unitPrice * 100).round() * item.quantity;
              final isShared = item.shareBreakdown.length > 1;
              for (final share in item.shareBreakdown) {
                final uid = share.uid.isNotEmpty ? share.uid : share.nickname;
                dinerNames[uid] = share.nickname;
                final shareCents = (share.shareAmount * 100).round();
                dinerCents[uid] = ((dinerCents[uid] as int?) ?? 0) + shareCents;

                final List rows =
                    dinerRows.putIfAbsent(uid, () => []);
                rows.add({
                  'name': item.name,
                  'qty': item.quantity,
                  'notes': item.notes,
                  'shareAmount': share.shareAmount,
                  'fullAmount': item.subtotal,
                  'isShared': isShared,
                  'sharedWith': item.sharedWithNames.join(', '),
                  'splitCount': item.shareBreakdown.length,
                });
              }
            }
          }

          // Map payment status/refs by diner UID (fallback to nickname for legacy bills)
          String statusLabelFor(String uid, String name) {
            final matching = payments.where((PaymentModel p) =>
                (p.dinerUid != null && p.dinerUid == uid) ||
                (p.dinerUid == null && p.dinerNickname == name));
            if (matching.isEmpty) return 'SENT';
            final hasPending = matching.any((p) => p.status == 'pending');
            final hasPaid = matching.any((p) => p.status == 'paid');
            if (!hasPending && hasPaid) return 'PAID';
            if (hasPending && hasPaid) return 'PARTIAL';
            return 'PENDING';
          }

          String refsFor(String uid, String name) {
            return payments
                .where((PaymentModel p) =>
                    p.status == 'pending' &&
                    ((p.dinerUid != null && p.dinerUid == uid) ||
                        (p.dinerUid == null && p.dinerNickname == name)))
                .map((p) => p.referenceCode)
                .join(', ');
          }

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: const Color(0xFFF3ECE7),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.storefront,
                        color: Color(0xFF6F4E37),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Your order total is sent directly to the counter checkout. State your table number and name when paying.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...dinerNames.entries.map((entry) {
                final uid = entry.key.toString();
                final name = entry.value.toString();
                final rows = dinerRows[uid] as List;
                final totalCents = dinerCents[uid] as int;
                final status = statusLabelFor(uid, name);
                final refs = refsFor(uid, name);
                final badgeColor = status == 'PAID'
                    ? Colors.green
                    : (status == 'PARTIAL' ? Colors.blue : Colors.orange);

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ExpansionTile(
                    initiallyExpanded: true,
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$name — ${formatRM(totalCents / 100.0)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Chip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: badgeColor.withOpacity(0.15),
                          side: BorderSide(color: badgeColor),
                          label: Text(
                            status,
                            style: TextStyle(
                              fontSize: 11,
                              color: badgeColor,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: refs.isNotEmpty ? Text('Counter Ref: $refs') : null,
                    children: rows.map((r) {
                      final m = r as Map;
                      final isShared = m['isShared'] as bool;
                      final notes = m['notes'].toString();
                      final details = [
                        if (isShared)
                          'Shared w/ ${m['sharedWith']} (1/${m['splitCount']} of ${formatRM(m['fullAmount'] as double)})',
                        if (notes.isNotEmpty) 'Note: $notes',
                      ].join(' • ');

                      return ListTile(
                        dense: true,
                        title: Text('${m['qty']}× ${m['name']}'),
                        subtitle: details.isNotEmpty ? Text(details) : null,
                        trailing: Text(
                          formatRM(m['shareAmount'] as double),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      );
                    }).toList(),
                  ),
                );
              }),
              const Divider(height: 28),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Full Table Grand Total',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    formatRM(grandTotalCents / 100.0),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF6F4E37),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () {
                  final suffix =
                      participantId.isNotEmpty ? '?p=$participantId' : '';
                  context.go('/table/$tableId/session/$sessionId$suffix');
                },
                icon: const Icon(Icons.restaurant_menu),
                label: const Text('Order More Items'),
              ),
            ],
          );
        },
      ),
    );
  }
}