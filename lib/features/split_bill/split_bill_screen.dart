import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatters.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../models/payment_model.dart';

String _formatClock(DateTime dt) {
  final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final m = dt.minute.toString().padLeft(2, '0');
  final period = dt.hour >= 12 ? 'PM' : 'AM';
  return '$h:$m $period';
}

int _orderStepIndex(String status) {
  switch (status.toLowerCase()) {
    case 'ready':
    case 'completed':
    case 'served':
      return 2;
    case 'preparing':
    case 'in_progress':
    case 'cooking':
      return 1;
    default:
      return 0;
  }
}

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

  void _backToMenu(BuildContext context) {
    final suffix = participantId.isNotEmpty ? '?p=$participantId' : '';
    context.go('/table/$tableId/session/$sessionId$suffix');
  }

  void _copyRef(BuildContext context, String refs) {
    Clipboard.setData(ClipboardData(text: refs));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied reference code: $refs')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(sessionOrdersProvider(sessionId));
    final payments =
        ref.watch(sessionPaymentsProvider(sessionId)).asData?.value ?? [];
    final participants =
        ref.watch(sessionParticipantsProvider(sessionId)).asData?.value ?? {};

    return Scaffold(
      appBar: AppBar(
        title: Text('Table $tableId Bill'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => _backToMenu(context),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ordersAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (orders) {
              if (orders.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(22),
                        decoration: const BoxDecoration(
                          color: CafeColors.latte,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.receipt_long_rounded,
                          size: 44,
                          color: CafeColors.roast,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'RM 0.00',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          color: CafeColors.espresso,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'No submitted orders yet.\nSubmit your shared cart to send your bill straight to the counter.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: CafeColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: () => _backToMenu(context),
                        icon: const Icon(Icons.restaurant_menu_rounded),
                        label: const Text('Browse Menu'),
                      ),
                    ],
                  ),
                );
              }

              String resolveDinerName(String uid, String fallback) {
                final live = participants[uid]?.trim() ?? '';
                if (live.isNotEmpty && live.toLowerCase() != 'guest') {
                  return live;
                }
                final fb = fallback.trim();
                if (fb.isNotEmpty && fb.toLowerCase() != 'guest') {
                  return fb;
                }
                return live.isNotEmpty ? live : (fb.isNotEmpty ? fb : 'Guest');
              }

              final sortedOrders = [...orders]
                ..sort((a, b) => a.submittedAt.compareTo(b.submittedAt));

              final Map dinerNames = {};
              final Map dinerRows = {};
              final Map dinerCents = {};
              int grandTotalCents = 0;

              for (final order in sortedOrders) {
                for (final item in order.items) {
                  grandTotalCents +=
                      (item.unitPrice * 100).round() * item.quantity;
                  final isShared = item.shareBreakdown.length > 1;
                  final resolvedSharedNames = item.shareBreakdown
                      .map(
                        (s) => resolveDinerName(
                          s.uid.isNotEmpty ? s.uid : s.nickname,
                          s.nickname,
                        ),
                      )
                      .join(', ');
                  for (final share in item.shareBreakdown) {
                    final uid =
                        share.uid.isNotEmpty ? share.uid : share.nickname;
                    final candidateName = resolveDinerName(uid, share.nickname);
                    final existingName = dinerNames[uid]?.toString() ?? '';
                    if (existingName.isEmpty ||
                        (existingName.toLowerCase() == 'guest' &&
                            candidateName.toLowerCase() != 'guest')) {
                      dinerNames[uid] = candidateName;
                    }
                    final shareCents = (share.shareAmount * 100).round();
                    dinerCents[uid] =
                        ((dinerCents[uid] as int?) ?? 0) + shareCents;

                    final List rows = dinerRows.putIfAbsent(uid, () => []);
                    rows.add({
                      'name': item.name,
                      'qty': item.quantity,
                      'notes': item.notes,
                      'shareAmount': share.shareAmount,
                      'fullAmount': item.subtotal,
                      'isShared': isShared,
                      'sharedWith': resolvedSharedNames.isNotEmpty
                          ? resolvedSharedNames
                          : item.sharedWithNames.join(', '),
                      'splitCount': item.shareBreakdown.length,
                    });
                  }
                }
              }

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

              Color badgeColorFor(String status) {
                if (status == 'PAID') return CafeColors.paid;
                if (status == 'PARTIAL') return const Color(0xFF1565C0);
                return CafeColors.pending;
              }

              int paidTotalCents = 0;
              for (final p in payments) {
                if (p.status == 'paid') {
                  paidTotalCents += (p.amount * 100).round();
                }
              }
              final remainingCents =
                  (grandTotalCents - paidTotalCents).clamp(0, 99999999);

              final myUid =
                  dinerNames.containsKey(participantId) ? participantId : '';
              final myName =
                  myUid.isNotEmpty ? dinerNames[myUid].toString() : '';
              final myTotalCents =
                  myUid.isNotEmpty ? (dinerCents[myUid] as int? ?? 0) : 0;
              final myStatus =
                  myUid.isNotEmpty ? statusLabelFor(myUid, myName) : '';
              final myRefs = myUid.isNotEmpty ? refsFor(myUid, myName) : '';

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  // --- Highlighted Personal Bill Card ---
                  if (myUid.isNotEmpty) ...[
                    Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [CafeColors.espresso, CafeColors.roast],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: CafeColors.espresso.withAlpha(45),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'YOUR BILL • ${myName.toUpperCase()}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: Color(0xFFFFE0B2),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: myStatus == 'PAID'
                                      ? CafeColors.paid
                                      : CafeColors.caramel,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  myStatus,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            formatRM(myTotalCents / 100.0),
                            style: const TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              letterSpacing: -0.6,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (myRefs.isNotEmpty)
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _copyRef(context, myRefs),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withAlpha(30),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.confirmation_number_outlined,
                                      color: Color(0xFFFFE0B2),
                                      size: 16,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'Ref: $myRefs',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    const Icon(
                                      Icons.copy_rounded,
                                      color: Color(0xFFFFE0B2),
                                      size: 14,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else if (myStatus == 'PAID')
                            const Row(
                              children: [
                                Icon(
                                  Icons.check_circle_rounded,
                                  color: Color(0xFFA5E8AE),
                                  size: 16,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Settled at the counter. Thank you!',
                                  style: TextStyle(
                                    color: Color(0xFFA5E8AE),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          const SizedBox(height: 8),
                          const Text(
                            'Pay directly at the counter — just mention your table number and name.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFFEBDCD0),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ] else ...[
                    Card(
                      color: CafeColors.latte,
                      child: const Padding(
                        padding: EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(
                              Icons.storefront_rounded,
                              color: CafeColors.roast,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Your order total is sent directly to the counter checkout. Mention your table number and name when paying.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: CafeColors.espresso,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // --- Live Kitchen Progress Tracker ---
                  const Text(
                    'KITCHEN STATUS',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: CafeColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...List.generate(sortedOrders.length, (idx) {
                    final order = sortedOrders[idx];
                    final statusStr = order.status.toString();
                    final step = _orderStepIndex(statusStr);
                    final isCancelled = statusStr.toLowerCase() == 'cancelled';

                    final String stepLabel = step == 2
                        ? 'Ready'
                        : (step == 1 ? 'Preparing' : 'Received');
                    final Color stepBg = step == 2
                        ? OrderStatusColors.readyBg
                        : (step == 1
                            ? OrderStatusColors.preparingBg
                            : OrderStatusColors.pendingBg);
                    final Color stepBorder = isCancelled
                        ? CafeColors.danger.withAlpha(90)
                        : (step == 2
                            ? OrderStatusColors.readyBorder
                            : (step == 1
                                ? OrderStatusColors.preparingBorder
                                : OrderStatusColors.pendingBorder));
                    final Color stepText = step == 2
                        ? OrderStatusColors.readyText
                        : (step == 1
                            ? OrderStatusColors.preparingText
                            : OrderStatusColors.pendingText);

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(color: stepBorder, width: 1.2),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        'Order Round ${idx + 1}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: CafeColors.espresso,
                                        ),
                                      ),
                                      if (!isCancelled)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: stepBg,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border:
                                                Border.all(color: stepBorder),
                                          ),
                                          child: Text(
                                            stepLabel,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w800,
                                              color: stepText,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _formatClock(order.submittedAt),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: CafeColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (isCancelled)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: CafeColors.danger.withAlpha(24),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Cancelled by kitchen',
                                  style: TextStyle(
                                    color: CafeColors.danger,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              )
                            else
                              _OrderProgressRow(activeStep: step),
                          ],
                        ),
                      ),
                    );
                  }),

                  const SizedBox(height: 12),
                  const Text(
                    'BILL BREAKDOWN',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: CafeColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),

                  // --- Per-Diner Receipt Cards ---
                  ...dinerNames.entries.map((entry) {
                    final uid = entry.key.toString();
                    final name = entry.value.toString();
                    final rows = dinerRows[uid] as List;
                    final totalCents = dinerCents[uid] as int;
                    final status = statusLabelFor(uid, name);
                    final refs = refsFor(uid, name);
                    final badgeColor = badgeColorFor(status);
                    final avatarColor = dinerAvatarColor(uid);
                    final isMe = uid == participantId;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(
                          color: isMe ? CafeColors.roast : CafeColors.border,
                          width: isMe ? 1.5 : 1,
                        ),
                      ),
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          dividerColor: Colors.transparent,
                        ),
                        child: ExpansionTile(
                          initiallyExpanded: true,
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 4,
                          ),
                          leading: CircleAvatar(
                            backgroundColor: avatarColor,
                            child: Text(
                              dinerInitials(name),
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  isMe ? '$name (You)' : name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: CafeColors.espresso,
                                  ),
                                ),
                              ),
                              Text(
                                formatRM(totalCents / 100.0),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: CafeColors.roast,
                                ),
                              ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeColor.withAlpha(28),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    status,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                                if (refs.isNotEmpty)
                                  InkWell(
                                    onTap: () => _copyRef(context, refs),
                                    child: Text(
                                      'Ref: $refs',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: CafeColors.textMuted,
                                        decoration: TextDecoration.underline,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          children: [
                            const Divider(height: 1),
                            ...rows.map((r) {
                              final m = r as Map;
                              final isShared = m['isShared'] as bool;
                              final notes = m['notes'].toString();
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 9,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: CafeColors.latte,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${m['qty']}×',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: CafeColors.espresso,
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
                                            m['name'].toString(),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: CafeColors.espresso,
                                            ),
                                          ),
                                          if (isShared)
                                            Text(
                                              'Split w/ ${m['sharedWith']} (1/${m['splitCount']} of ${formatRM(m['fullAmount'] as double)})',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: CafeColors.matcha,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          if (notes.isNotEmpty)
                                            Text(
                                              'Note: $notes',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: CafeColors.textMuted,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      formatRM(m['shareAmount'] as double),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: CafeColors.espresso,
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
                  }),

                  // --- Table Summary Footer ---
                  const SizedBox(height: 6),
                  Card(
                    color: CafeColors.latte,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _SummaryRow(
                            label: 'Full Table Grand Total',
                            value: formatRM(grandTotalCents / 100.0),
                            bold: true,
                          ),
                          const SizedBox(height: 6),
                          _SummaryRow(
                            label: 'Paid so far',
                            value: formatRM(paidTotalCents / 100.0),
                            valueColor: CafeColors.paid,
                          ),
                          const Divider(height: 18),
                          _SummaryRow(
                            label: 'Remaining Due',
                            value: formatRM(remainingCents / 100.0),
                            bold: true,
                            valueColor: remainingCents == 0
                                ? CafeColors.paid
                                : CafeColors.espresso,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: () => _backToMenu(context),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.restaurant_menu_rounded),
                    label: const Text('Order More Items'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OrderProgressRow extends StatelessWidget {
  final int activeStep;
  const _OrderProgressRow({required this.activeStep});

  @override
  Widget build(BuildContext context) {
    final labels = ['Received', 'Preparing', 'Ready'];
    final icons = [
      Icons.receipt_rounded,
      Icons.coffee_maker_rounded,
      Icons.room_service_rounded,
    ];
    final colors = [
      OrderStatusColors.pendingSolid,
      OrderStatusColors.preparingSolid,
      OrderStatusColors.readySolid,
    ];

    Widget buildConnector({
      required bool active,
      required Color startColor,
      required Color endColor,
    }) {
      return Container(
        height: 3,
        decoration: BoxDecoration(
          color: active ? null : OrderStatusColors.inactiveLine,
          gradient: active
              ? LinearGradient(colors: [startColor, endColor])
              : null,
        ),
      );
    }

    return Row(
      children: List.generate(3, (i) {
        final done = i <= activeStep;
        final stepColor = colors[i];
        final leftActive = i > 0 && i <= activeStep;
        final rightActive = i < 2 && i < activeStep;

        return Expanded(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: i == 0
                        ? const SizedBox.shrink()
                        : buildConnector(
                            active: leftActive,
                            startColor: Color.lerp(
                                  colors[i - 1],
                                  colors[i],
                                  0.5,
                                ) ??
                                colors[i],
                            endColor: colors[i],
                          ),
                  ),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color:
                          done ? stepColor : OrderStatusColors.inactiveCircle,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color:
                            done ? stepColor : OrderStatusColors.inactiveLine,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      icons[i],
                      size: 17,
                      color:
                          done ? Colors.white : OrderStatusColors.inactiveText,
                    ),
                  ),
                  Expanded(
                    child: i == 2
                        ? const SizedBox.shrink()
                        : buildConnector(
                            active: rightActive,
                            startColor: colors[i],
                            endColor: Color.lerp(
                                  colors[i],
                                  colors[i + 1],
                                  0.5,
                                ) ??
                                colors[i],
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                labels[i],
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: done ? FontWeight.w800 : FontWeight.w500,
                  color: done ? stepColor : OrderStatusColors.inactiveText,
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? valueColor;

  const _SummaryRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: bold ? 15 : 13.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            color: CafeColors.espresso,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 17 : 14,
            fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
            color: valueColor ?? CafeColors.espresso,
          ),
        ),
      ],
    );
  }
}