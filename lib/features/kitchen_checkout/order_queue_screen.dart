import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../models/order_model.dart';
import '../../core/portal_header.dart';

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
          itemCount: orders.length,
          itemBuilder: (_, i) {
            final o = orders[i];
            final nextStatus =
                o.status == 'pending' ? 'preparing' : 'served';
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Table ${o.tableId} • ${o.status.toUpperCase()}',
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        FilledButton(
                          onPressed: () => FirebaseFirestore.instance
                              .collection('orders')
                              .doc(o.id)
                              .update({'status': nextStatus}),
                          child: Text('Mark $nextStatus'),
                        ),
                      ],
                    ),
                    ...o.items.map((item) => Text(
                          '• ${item.quantity}× ${item.name} (${item.dinerNickname})'
                          '${item.notes.isNotEmpty ? ' [${item.notes}]' : ''}',
                        )),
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