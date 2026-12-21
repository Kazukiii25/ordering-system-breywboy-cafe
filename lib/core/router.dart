import 'package:go_router/go_router.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/register_screen.dart';
import '../features/dashboard/admin_dashboard_screen.dart';
import '../features/kitchen_checkout/staff_shell_screen.dart';
import '../features/ordering/menu_screen.dart';
import '../features/ordering/qr_join_screen.dart';
import '../features/split_bill/split_bill_screen.dart';
import 'role_guard.dart';

final appRouter = GoRouter(
  initialLocation: '/login',
  routes: [
    GoRoute(
      path: '/login',
      builder: (_, __) => const LoginScreen(),
    ),
    GoRoute(
      path: '/register',
      builder: (_, __) => const RegisterScreen(),
    ),
    // Customer QR routes
    GoRoute(
      path: '/table/:tableId',
      builder: (_, state) =>
          QrJoinScreen(tableId: state.pathParameters['tableId']!),
    ),
    GoRoute(
      path: '/table/:tableId/session/:sessionId',
      builder: (_, state) => MenuScreen(
        tableId: state.pathParameters['tableId']!,
        sessionId: state.pathParameters['sessionId']!,
        participantId: state.uri.queryParameters['p'] ?? '',
      ),
    ),
    GoRoute(
      path: '/table/:tableId/session/:sessionId/bill',
      builder: (_, state) => SplitBillScreen(
        tableId: state.pathParameters['tableId']!,
        sessionId: state.pathParameters['sessionId']!,
        participantId: state.uri.queryParameters['p'] ?? '',
      ),
    ),
    // Staff & Admin protected routes
    GoRoute(
      path: '/staff',
      builder: (_, __) => const RoleGuard(
        allowedRoles: ['staff', 'admin'],
        child: StaffShellScreen(),
      ),
    ),
    GoRoute(
      path: '/admin',
      builder: (_, __) => const RoleGuard(
        allowedRoles: ['admin'],
        child: AdminHomeScreen(),
      ),
    ),
  ],
);