import 'package:flutter/material.dart';
import '../../core/portal_header.dart';
import '../dashboard/admin_dashboard_screen.dart';
import '../dashboard/qr_generator_screen.dart';
import '../inventory/manage_inventory_screen.dart';
import '../menu_admin/manage_menu_screen.dart';
import 'order_queue_screen.dart';
import 'verify_payment_screen.dart';

class StaffShellScreen extends StatelessWidget {
  final bool isAdmin;

  const StaffShellScreen({
    super.key,
    this.isAdmin = false,
  });

  @override
  Widget build(BuildContext context) {
    final items = isAdmin
        ? const <PortalNavItem>[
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
          ]
        : const <PortalNavItem>[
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
          ];

    return PortalShell(
      subtitle: isAdmin ? 'Admin Dashboard' : 'Staff Dashboard',
      fallbackRole: isAdmin ? 'Admin' : 'Staff',
      items: items,
    );
  }
}