import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../models/payment_model.dart';
import '../../core/portal_header.dart';

class VerifyPaymentScreen extends StatelessWidget {
  const VerifyPaymentScreen({super.key});

  Future<void> _confirmAndSettle(
    BuildContext context,
    List<PaymentModel> targets,
    String title,
    String subtitle,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(subtitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CafeColors.paid),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Paid'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _settlePayments(context, targets);
  }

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
      final batch = db.batch();
      for (final p in targets) {
        batch.update(db.collection('payments').doc(p.id), {
          'status': 'paid',
          'verifiedByUid': staffUid,
          'paidAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();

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
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: CafeColors.paid.withAlpha(24),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check_circle_outline_rounded,
                      size: 46,
                      color: CafeColors.paid,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'All caught up!',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: CafeColors.espresso,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'No pending checkout bills at the counter.',
                    style: TextStyle(color: CafeColors.textMuted),
                  ),
                ],
              ),
            ),
          );
        }

        final Map grouped = {};
        double totalAllPending = 0;
        for (final p in pending) {
          totalAllPending += p.amount;
          final List list = grouped.putIfAbsent(p.sessionId, () => []);
          list.add(p);
        }

        final sessionEntries = grouped.entries.toList();

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // --- Counter KPI Strip ---
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _KpiTile(
                      label: 'Active Tables',
                      value: '${sessionEntries.length}',
                      icon: Icons.table_restaurant_rounded,
                      accent: CafeColors.roast,
                    ),
                    _KpiTile(
                      label: 'Unpaid Diners',
                      value: '${pending.length}',
                      icon: Icons.people_alt_rounded,
                      accent: CafeColors.pending,
                    ),
                    _KpiTile(
                      label: 'Total Pending',
                      value: formatRM(totalAllPending),
                      icon: Icons.payments_rounded,
                      accent: CafeColors.matcha,
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // --- Grouped Table Cards ---
                ...sessionEntries.map((entry) {
                  final group = List<PaymentModel>.from(entry.value as List);
                  final tableId = group.first.tableId;
                  final tablePendingTotal =
                      group.fold<double>(0, (sum, p) => sum + p.amount);

                  return Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          color: CafeColors.espresso,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: CafeColors.caramel,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  tableId,
                                  style: const TextStyle(
                                    color: CafeColors.espresso,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${group.length} unpaid bill${group.length == 1 ? '' : 's'}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                formatRM(tablePendingTotal),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            children: [
                              ...group.map((p) {
                                final avatarColor = dinerAvatarColor(
                                  p.dinerUid ?? p.dinerNickname,
                                );
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  decoration: BoxDecoration(
                                    color: CafeColors.cream,
                                    borderRadius: BorderRadius.circular(14),
                                    border:
                                        Border.all(color: CafeColors.border),
                                  ),
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 18,
                                            backgroundColor: avatarColor,
                                            child: Text(
                                              dinerInitials(p.dinerNickname),
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  p.dinerNickname,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 15,
                                                    color: CafeColors.espresso,
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: () {
                                                    Clipboard.setData(
                                                      ClipboardData(
                                                        text: p.referenceCode,
                                                      ),
                                                    );
                                                    ScaffoldMessenger.of(
                                                      context,
                                                    ).showSnackBar(
                                                      SnackBar(
                                                        content: Text(
                                                          'Copied ${p.referenceCode}',
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                  child: Text(
                                                    'Ref: ${p.referenceCode} (tap to copy)',
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      color:
                                                          CafeColors.textMuted,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Text(
                                            formatRM(p.amount),
                                            style: const TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w900,
                                              color: CafeColors.roast,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Divider(height: 18),
                                      if (p.items.isEmpty)
                                        const Text(
                                          'No item details attached (legacy bill).',
                                          style: TextStyle(
                                            color: CafeColors.textMuted,
                                            fontSize: 12.5,
                                          ),
                                        )
                                      else
                                        ...p.items.map((item) {
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 6,
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 1.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: CafeColors.latte,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      6,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '${item.quantity}×',
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color:
                                                          CafeColors.espresso,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        item.menuItemName,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          fontSize: 13.5,
                                                        ),
                                                      ),
                                                      if (item.isShared)
                                                        Text(
                                                          'Shared w/ ${item.sharedWithNames.join(', ')} (full: ${formatRM(item.lineTotal)})',
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 11.5,
                                                            color: CafeColors
                                                                .matcha,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                      if (item.notes.isNotEmpty)
                                                        Text(
                                                          'Note: ${item.notes}',
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 11.5,
                                                            color: CafeColors
                                                                .textMuted,
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                                Text(
                                                  formatRM(item.shareAmount),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        }),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: FilledButton.icon(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: CafeColors.paid,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 9,
                                            ),
                                          ),
                                          onPressed: () => _settlePayments(
                                            context,
                                            [p],
                                          ),
                                          icon: const Icon(
                                            Icons.check_rounded,
                                            size: 18,
                                          ),
                                          label: const Text('Mark Paid'),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              if (group.length > 1) ...[
                                const SizedBox(height: 4),
                                SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    onPressed: () => _confirmAndSettle(
                                      context,
                                      group,
                                      'Settle Full Table $tableId?',
                                      'Mark all ${group.length} unpaid bills totaling ${formatRM(tablePendingTotal)} as Paid and close the table session if balanced?',
                                    ),
                                    icon: const Icon(Icons.done_all_rounded),
                                    label: Text(
                                      'Mark Full Table Paid (${formatRM(tablePendingTotal)})',
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color accent;

  const _KpiTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 165),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CafeColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: accent.withAlpha(28),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: accent, size: 20),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: CafeColors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: CafeColors.espresso,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}