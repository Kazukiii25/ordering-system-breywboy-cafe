import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../inventory/manage_inventory_screen.dart';
import '../menu_admin/manage_menu_screen.dart';
import 'order_queue_screen.dart';
import 'verify_payment_screen.dart';

class StaffShellScreen extends StatelessWidget {
  const StaffShellScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Breywboy Staff Portal'),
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
            tabs: [
              Tab(icon: Icon(Icons.kitchen), text: 'Orders'),
              Tab(icon: Icon(Icons.point_of_sale), text: 'Checkouts'),
              Tab(icon: Icon(Icons.restaurant_menu), text: 'Menu'),
              Tab(icon: Icon(Icons.inventory), text: 'Inventory'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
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