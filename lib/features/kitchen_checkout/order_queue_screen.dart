import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../models/order_model.dart';

class OrderQueueScreen extends StatelessWidget {
  const OrderQueueScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('orders')
          .where('status', whereIn: ['pending', 'preparing']).snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final orders = snap.data!.docs.map(OrderModel.fromFirestore).toList()
          ..sort((a, b) => a.submittedAt.compareTo(b.submittedAt));

        if (orders.isEmpty) {
          return const Center(child: Text('No active kitchen orders.'));
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: orders.length,
          itemBuilder: (_, i) {
            final o = orders[i];
            final status = o.status.trim().toLowerCase();
            final isPending = status == 'pending';
            final isPreparing = status == 'preparing';
            final nextStatus = isPending ? 'preparing' : 'served';

            final Color statusBg = isPending
                ? OrderStatusColors.pendingBg
                : (isPreparing
                    ? OrderStatusColors.preparingBg
                    : OrderStatusColors.readyBg);
            final Color statusBorder = isPending
                ? OrderStatusColors.pendingBorder
                : (isPreparing
                    ? OrderStatusColors.preparingBorder
                    : OrderStatusColors.readyBorder);
            final Color statusText = isPending
                ? OrderStatusColors.pendingText
                : (isPreparing
                    ? OrderStatusColors.preparingText
                    : OrderStatusColors.readyText);

            final Color buttonColor = isPending
                ? OrderStatusColors.preparingSolid
                : OrderStatusColors.readySolid;

            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: statusBorder, width: 1.3),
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
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Table ${o.tableId}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: CafeColors.espresso,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: statusBg,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: statusBorder),
                                ),
                                child: Text(
                                  o.status.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: statusText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: buttonColor,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => FirebaseFirestore.instance
                              .collection('orders')
                              .doc(o.id)
                              .update({'status': nextStatus}),
                          child: Text('Mark $nextStatus'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...o.items.map(
                      (item) => Text(
                        '• ${item.quantity}× ${item.name} (${item.dinerNickname})'
                        '${item.notes.isNotEmpty ? ' [${item.notes}]' : ''}',
                        style: const TextStyle(color: CafeColors.textDark),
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
}