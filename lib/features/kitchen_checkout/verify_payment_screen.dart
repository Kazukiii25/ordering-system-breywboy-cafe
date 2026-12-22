import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../models/payment_model.dart';

typedef _JsonMap = Map<String, dynamic>;

bool _isPlaceholderName(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty || trimmed.toLowerCase() == 'guest';
}

Map<String, String> _readParticipantsMap(_JsonMap? sessionData) {
  final Map<String, String> result = {};
  if (sessionData == null) return result;

  final raw = sessionData['participants'];
  if (raw is Map) {
    raw.forEach((k, v) {
      final uid = k.toString().trim();
      final name = v?.toString().trim() ?? '';
      if (uid.isNotEmpty && name.isNotEmpty) {
        result[uid] = name;
      }
    });
  }

  // Fallback for legacy flat keys "participants.<uid>"
  sessionData.forEach((k, v) {
    if (k.startsWith('participants.')) {
      final uid = k.substring('participants.'.length).trim();
      final name = v?.toString().trim() ?? '';
      if (uid.isNotEmpty && name.isNotEmpty) {
        final existing = result[uid] ?? '';
        if (existing.isEmpty ||
            (_isPlaceholderName(existing) && !_isPlaceholderName(name))) {
          result[uid] = name;
        }
      }
    }
  });

  return result;
}

String _resolveDinerName(
  Map<String, String> participants,
  String uid,
  String fallback,
) {
  final live = participants[uid]?.trim() ?? '';
  if (!_isPlaceholderName(live)) return live;
  final fb = fallback.trim();
  if (!_isPlaceholderName(fb)) return fb;
  if (live.isNotEmpty) return live;
  if (fb.isNotEmpty) return fb;
  return 'Guest';
}

List<String> _resolveSharedNames({
  required List<String> rawNames,
  required Map<String, String> participants,
  required String ownerDisplayName,
}) {
  final resolved = rawNames.map((n) => n.trim()).toList();
  if (!resolved.any(_isPlaceholderName)) return resolved;

  final remainingPool = participants.values
      .map((v) => v.trim())
      .where((v) => !_isPlaceholderName(v))
      .toList();

  for (final name in resolved) {
    if (!_isPlaceholderName(name)) {
      final matchIdx = remainingPool.indexWhere(
        (p) => p.toLowerCase() == name.toLowerCase(),
      );
      if (matchIdx != -1) remainingPool.removeAt(matchIdx);
    }
  }

  // The bill's resolved owner is guaranteed to be included in items on their bill.
  if (!_isPlaceholderName(ownerDisplayName)) {
    final ownerAlreadyListed = resolved.any(
      (n) => n.toLowerCase() == ownerDisplayName.toLowerCase(),
    );
    if (!ownerAlreadyListed) {
      final firstGuestIdx = resolved.indexWhere(_isPlaceholderName);
      if (firstGuestIdx != -1) {
        resolved[firstGuestIdx] = ownerDisplayName;
        final poolIdx = remainingPool.indexWhere(
          (p) => p.toLowerCase() == ownerDisplayName.toLowerCase(),
        );
        if (poolIdx != -1) remainingPool.removeAt(poolIdx);
      }
    }
  }

  // Fill remaining 'Guest' slots only when there is an exact 1-to-1 match.
  final guestIndices = <int>[];
  for (int i = 0; i < resolved.length; i++) {
    if (_isPlaceholderName(resolved[i])) guestIndices.add(i);
  }
  if (guestIndices.isNotEmpty && guestIndices.length == remainingPool.length) {
    for (int i = 0; i < guestIndices.length; i++) {
      resolved[guestIndices[i]] = remainingPool[i];
    }
  }

  return resolved;
}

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
    List<PaymentModel> targets, {
    String? displayName,
  }) async {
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
          ? '${displayName ?? targets.first.dinerNickname} (${targets.first.referenceCode}) marked Paid.'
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

        final Map<String, List<PaymentModel>> grouped = {};
        double totalAllPending = 0;
        for (final p in pending) {
          totalAllPending += p.amount;
          grouped.putIfAbsent(p.sessionId, () => []).add(p);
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
                  return _TableSessionCheckoutCard(
                    key: ValueKey(entry.key),
                    sessionId: entry.key,
                    group: entry.value,
                    onSettleSingle: (p, displayName) => _settlePayments(
                      context,
                      [p],
                      displayName: displayName,
                    ),
                    onConfirmTable: (group, title, subtitle) =>
                        _confirmAndSettle(context, group, title, subtitle),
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

class _TableSessionCheckoutCard extends StatefulWidget {
  final String sessionId;
  final List<PaymentModel> group;
  final void Function(PaymentModel payment, String displayName) onSettleSingle;
  final void Function(
    List<PaymentModel> group,
    String title,
    String subtitle,
  ) onConfirmTable;

  const _TableSessionCheckoutCard({
    super.key,
    required this.sessionId,
    required this.group,
    required this.onSettleSingle,
    required this.onConfirmTable,
  });

  @override
  State<_TableSessionCheckoutCard> createState() =>
      _TableSessionCheckoutCardState();
}

class _TableSessionCheckoutCardState extends State<_TableSessionCheckoutCard> {
  Stream<DocumentSnapshot<_JsonMap>>? _sessionStream;

  @override
  void initState() {
    super.initState();
    _bindStream();
  }

  @override
  void didUpdateWidget(covariant _TableSessionCheckoutCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _bindStream();
    }
  }

  void _bindStream() {
    _sessionStream = widget.sessionId.isEmpty
        ? null
        : FirebaseFirestore.instance
            .collection('tableSessions')
            .doc(widget.sessionId)
            .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final tableId = group.first.tableId;
    final tablePendingTotal =
        group.fold<double>(0, (sum, p) => sum + p.amount);

    return StreamBuilder<DocumentSnapshot<_JsonMap>>(
      stream: _sessionStream,
      builder: (context, sessionSnap) {
        final participants = _readParticipantsMap(sessionSnap.data?.data());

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
                      final displayName = _resolveDinerName(
                        participants,
                        p.dinerUid ?? '',
                        p.dinerNickname,
                      );
                      final avatarColor = dinerAvatarColor(
                        p.dinerUid ?? displayName,
                      );
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: CafeColors.cream,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: CafeColors.border),
                        ),
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: avatarColor,
                                  child: Text(
                                    dinerInitials(displayName),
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
                                        displayName,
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
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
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
                                            color: CafeColors.textMuted,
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
                                final sharedLabels = _resolveSharedNames(
                                  rawNames: item.sharedWithNames
                                      .map((e) => e.toString())
                                      .toList(),
                                  participants: participants,
                                  ownerDisplayName: displayName,
                                );
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: CafeColors.latte,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          '${item.quantity}×',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: CafeColors.espresso,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.menuItemName,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                            if (item.isShared)
                                              Text(
                                                'Shared w/ ${sharedLabels.join(', ')} (full: ${formatRM(item.lineTotal)})',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: CafeColors.matcha,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            if (item.notes.isNotEmpty)
                                              Text(
                                                'Note: ${item.notes}',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: CafeColors.textMuted,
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
                                onPressed: () =>
                                    widget.onSettleSingle(p, displayName),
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
                          onPressed: () => widget.onConfirmTable(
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