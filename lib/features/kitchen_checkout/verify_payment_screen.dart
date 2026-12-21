import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../../core/formatters.dart';
import '../../models/payment_model.dart';

class VerifyPaymentScreen extends StatelessWidget {
  const VerifyPaymentScreen({super.key});

  Future<void> _settlePayments(
    BuildContext context,
    List<PaymentModel> targets,
  ) async {
    if (targets.isEmpty) return;
    final db = FirebaseFirestore.instance;
    final staffUid = FirebaseAuth.instance.currentUser?.uid;
    final sessionId = targets.first.sessionId;
    final tableId = targets.first.tableId;

    try {
      // 1. Mark target payment(s) as Paid atomically
      final batch = db.batch();
      for (final p in targets) {
        batch.update(db.collection('payments').doc(p.id), {
          'status': 'paid',
          'verifiedByUid': staffUid,
          'paidAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();

      // 2. Check if all orders and pending shares for this table are now settled
      final ordersSnap = await db
          .collection('orders')
          .where('sessionId', isEqualTo: sessionId)
          .get();
      final totalOrdered = ordersSnap.docs.fold<double>(
        0,
        (s, d) => s + ((d.data()['totalAmount'] as num? ?? 0).toDouble()),
      );

      final sessionPaysSnap = await db
          .collection('payments')
          .where('sessionId', isEqualTo: sessionId)
          .get();
      double totalPaid = 0;
      int remainingPending = 0;
      for (final d in sessionPaysSnap.docs) {
        final data = d.data();
        if (data['status'] == 'paid') {
          totalPaid += (data['amount'] as num? ?? 0).toDouble();
        } else if (data['status'] == 'pending') {
          remainingPending++;
        }
      }

      String msg = targets.length == 1
          ? '${targets.first.dinerNickname} (${targets.first.referenceCode}) marked Paid.'
          : 'Full table bill for Table $tableId marked Paid.';

      if (remainingPending == 0 &&
          totalOrdered > 0 &&
          totalPaid + 0.01 >= totalOrdered) {
        final closeBatch = db.batch();
        closeBatch.update(db.collection('tableSessions').doc(sessionId), {
          'status': 'closed',
          'closedAt': FieldValue.serverTimestamp(),
        });
        closeBatch.update(db.collection('tables').doc(tableId), {
          'activeSessionId': null,
          'status': 'available',
        });
        await closeBatch.commit();
        msg += ' Table $tableId session closed!';
      } else {
        final remaining = (totalOrdered - totalPaid).clamp(0.0, double.infinity);
        msg += ' Remaining balance: ${formatRM(remaining)}';
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Update failed (bill stays Unpaid). Retry: $e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('payments')
          .where('status', isEqualTo: 'pending')
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final pending =
            snap.data!.docs.map(PaymentModel.fromFirestore).toList();
        if (pending.isEmpty) {
          return const Center(
            child: Text('No pending checkout bills at the counter.'),
          );
        }

        // Group pending bills by table session
        final Map grouped = {};
        for (final p in pending) {
          final List list = grouped.putIfAbsent(p.sessionId, () => []);
          list.add(p);
        }

        final sessionEntries = grouped.entries.toList();

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: sessionEntries.length,
          itemBuilder: (_, idx) {
            final group = List<PaymentModel>.from(
              sessionEntries[idx].value as List,
            );
            final tableId = group.first.tableId;
            final tablePendingTotal =
                group.fold<double>(0, (sum, p) => sum + p.amount);

            return Card(
              margin: const EdgeInsets.only(bottom: 16),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Table $tableId (${group.length} unpaid)',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          formatRM(tablePendingTotal),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF6F4E37),
                          ),
                        ),
                      ],
                    ),
                    const Divider(),
                    ...group.map((p) {
                      return Card(
                        color: Colors.grey.shade50,
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ExpansionTile(
                          initiallyExpanded: true,
                          title: Text(
                            '${p.dinerNickname} — ${formatRM(p.amount)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text('Ref: ${p.referenceCode}'),
                          trailing: FilledButton(
                            onPressed: () => _settlePayments(context, [p]),
                            child: const Text('Mark Paid'),
                          ),
                          children: [
                            if (p.items.isEmpty)
                              const ListTile(
                                dense: true,
                                title: Text(
                                  'No item details attached (legacy bill).',
                                  style: TextStyle(color: Colors.grey),
                                ),
                              )
                            else
                              ...p.items.map((item) {
                                final subtitleParts = [
                                  if (item.isShared)
                                    'Shared w/ ${item.sharedWithNames.join(', ')} (full item: ${formatRM(item.lineTotal)})',
                                  if (item.notes.isNotEmpty)
                                    'Note: ${item.notes}',
                                ];
                                return ListTile(
                                  dense: true,
                                  leading: const Icon(
                                    Icons.receipt_outlined,
                                    size: 18,
                                  ),
                                  title: Text(
                                    '${item.quantity}× ${item.menuItemName}',
                                  ),
                                  subtitle: subtitleParts.isNotEmpty
                                      ? Text(subtitleParts.join(' • '))
                                      : null,
                                  trailing: Text(
                                    formatRM(item.shareAmount),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                );
                              }),
                          ],
                        ),
                      );
                    }),
                    if (group.length > 1) ...[
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => _settlePayments(context, group),
                          icon: const Icon(Icons.done_all),
                          label: Text(
                            'Mark Full Table Paid (${formatRM(tablePendingTotal)})',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}