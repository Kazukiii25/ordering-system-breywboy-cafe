import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'cafe_logo.dart';
import 'theme.dart';

class PortalNavItem {
  final String label;
  final IconData icon;
  final IconData? selectedIcon;
  final Widget screen;

  const PortalNavItem({
    required this.label,
    required this.icon,
    this.selectedIcon,
    required this.screen,
  });
}

class PortalNavigationScope extends InheritedWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const PortalNavigationScope({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required super.child,
  });

  static PortalNavigationScope? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<PortalNavigationScope>();
  }

  @override
  bool updateShouldNotify(PortalNavigationScope oldWidget) =>
      oldWidget.selectedIndex != selectedIndex;
}

class PortalShell extends StatefulWidget {
  final String subtitle;
  final String fallbackRole;
  final List<PortalNavItem> items;

  const PortalShell({
    super.key,
    required this.subtitle,
    required this.fallbackRole,
    required this.items,
  });

  static void jumpTo(BuildContext context, int index) {
    PortalNavigationScope.maybeOf(context)?.onSelect(index);
  }

  @override
  State<PortalShell> createState() => _PortalShellState();
}

class _PortalShellState extends State<PortalShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _selectedIndex = 0;

  @override
  void didUpdateWidget(covariant PortalShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedIndex >= widget.items.length && widget.items.isNotEmpty) {
      _selectedIndex = 0;
    }
  }

  void _selectIndex(int index, {bool closeDrawer = false}) {
    if (index < 0 || index >= widget.items.length) return;
    setState(() => _selectedIndex = index);
    if (closeDrawer && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
      Navigator.of(context).pop();
    }
  }

  Widget _buildSidebar({
    required int activeIndex,
    required bool inDrawer,
  }) {
    return Container(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 22, 16, 18),
            child: Row(
              children: [
                const CafeLogo(size: 42, showShadow: false),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Breywboy Cafe',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: CafeColors.espresso,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CafeColors.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            color: CafeColors.border.withOpacity(0.9),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              itemCount: widget.items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final item = widget.items[index];
                final selected = index == activeIndex;
                return _SidebarNavTile(
                  label: item.label,
                  icon: selected ? (item.selectedIcon ?? item.icon) : item.icon,
                  selected: selected,
                  onTap: () => _selectIndex(index, closeDrawer: inDrawer),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildTopBar({required bool isWide}) {
    return Container(
      height: 70,
      padding: EdgeInsets.symmetric(horizontal: isWide ? 24 : 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: CafeColors.border.withOpacity(0.9)),
        ),
        boxShadow: [
          BoxShadow(
            color: CafeColors.espresso.withOpacity(0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          if (!isWide)
            IconButton(
              tooltip: 'Menu',
              icon: const Icon(Icons.menu_rounded),
              color: CafeColors.espresso,
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            ),
          const Spacer(),
          PortalUserMenu(fallbackRole: widget.fallbackRole),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 840;
    final activeIndex = _selectedIndex.clamp(0, widget.items.length - 1);

    final contentColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTopBar(isWide: isWide),
        Expanded(
          child: IndexedStack(
            index: activeIndex,
            children: widget.items.map((item) => item.screen).toList(),
          ),
        ),
      ],
    );

    return PortalNavigationScope(
      selectedIndex: activeIndex,
      onSelect: (index) => _selectIndex(index),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: CafeColors.cream,
        drawer: isWide
            ? null
            : Drawer(
                width: 264,
                backgroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                child: SafeArea(
                  child: _buildSidebar(activeIndex: activeIndex, inDrawer: true),
                ),
              ),
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isWide)
                Container(
                  width: 248,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      right: BorderSide(color: CafeColors.border.withOpacity(0.9)),
                    ),
                  ),
                  child: _buildSidebar(activeIndex: activeIndex, inDrawer: false),
                ),
              Expanded(child: contentColumn),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarNavTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarNavTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? CafeColors.roast : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      elevation: selected ? 2 : 0,
      shadowColor: CafeColors.espresso.withOpacity(0.22),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        hoverColor: selected ? CafeColors.roast : CafeColors.cream,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? Colors.white : CafeColors.textMuted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : CafeColors.espresso,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PortalUserMenu extends StatefulWidget {
  final String fallbackRole;

  const PortalUserMenu({
    super.key,
    required this.fallbackRole,
  });

  @override
  State<PortalUserMenu> createState() => _PortalUserMenuState();
}

class _PortalUserMenuState extends State<PortalUserMenu> {
  StreamSubscription<User?>? _authSub;
  String? _loadedUid;
  String? _firestoreName;
  String? _firestoreRole;

  @override
  void initState() {
    super.initState();
    _loadProfileFor(FirebaseAuth.instance.currentUser);
    _authSub = FirebaseAuth.instance.authStateChanges().listen(_loadProfileFor);
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  Future<void> _loadProfileFor(User? user) async {
    if (user == null) {
      if (mounted) {
        setState(() {
          _loadedUid = null;
          _firestoreName = null;
          _firestoreRole = null;
        });
      }
      return;
    }
    if (user.uid == _loadedUid) return;
    _loadedUid = user.uid;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final data = doc.data();
      final rawName = (data?['name'] ??
              data?['fullName'] ??
              data?['displayName'] ??
              data?['username'])
          ?.toString();
      final rawRole = data?['role']?.toString();
      if (mounted && user.uid == _loadedUid) {
        setState(() {
          _firestoreName = rawName;
          _firestoreRole = rawRole;
        });
      }
    } catch (_) {
      // Falls back to FirebaseAuth displayName / email / fallbackRole
    }
  }

  String _formatRole(String? raw) {
    final cleaned = (raw ?? widget.fallbackRole).trim();
    if (cleaned.isEmpty) return widget.fallbackRole;
    return cleaned[0].toUpperCase() + cleaned.substring(1).toLowerCase();
  }

  String _nameFromEmail(String? email) {
    if (email == null || email.trim().isEmpty) return '';
    final local = email.split('@').first.trim();
    final words = local
        .split(RegExp(r'[._-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .toList();
    return words.join(' ');
  }

  String _resolveDisplayName(User? user, String roleLabel) {
    final fs = _firestoreName?.trim() ?? '';
    if (fs.isNotEmpty) return fs;
    final authName = user?.displayName?.trim() ?? '';
    if (authName.isNotEmpty) return authName;
    final emailName = _nameFromEmail(user?.email);
    if (emailName.isNotEmpty) return emailName;
    return roleLabel;
  }

  String _buildInitials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'[\s._-]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) {
      final word = parts.first;
      return (word.length >= 2 ? word.substring(0, 2) : word).toUpperCase();
    }
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  void _showProfileDialog({
    required String name,
    required String email,
    required String role,
    required String initials,
  }) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: CafeColors.roast,
                child: Text(
                  initials,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: CafeColors.espresso,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      role,
                      style: const TextStyle(
                        color: CafeColors.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Email',
                style: TextStyle(
                  color: CafeColors.textMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                email.isNotEmpty ? email : '—',
                style: const TextStyle(
                  color: CafeColors.espresso,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Assigned Role',
                style: TextStyle(
                  color: CafeColors.textMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                role,
                style: const TextStyle(
                  color: CafeColors.espresso,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text(
                'Close',
                style: TextStyle(
                  color: CafeColors.roast,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _logout() async {
    await FirebaseAuth.instance.signOut();
    if (mounted) {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final roleLabel = _formatRole(_firestoreRole);
    final displayName = _resolveDisplayName(user, roleLabel);
    final initials = _buildInitials(displayName);
    final email = user?.email ?? '';
    final showText = MediaQuery.sizeOf(context).width >= 480;

    return PopupMenuButton<String>(
      tooltip: 'Account menu',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: CafeColors.espresso.withOpacity(0.16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: CafeColors.border.withOpacity(0.85)),
      ),
      onSelected: (value) {
        if (value == 'profile') {
          _showProfileDialog(
            name: displayName,
            email: email,
            role: roleLabel,
            initials: initials,
          );
        } else if (value == 'logout') {
          _logout();
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: 'profile',
          height: 44,
          child: Row(
            children: [
              Icon(
                Icons.person_outline_rounded,
                size: 18,
                color: CafeColors.textMuted,
              ),
              SizedBox(width: 12),
              Text(
                'Profile',
                style: TextStyle(
                  color: CafeColors.espresso,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 10),
        const PopupMenuItem<String>(
          value: 'logout',
          height: 44,
          child: Row(
            children: [
              Icon(
                Icons.logout_rounded,
                size: 18,
                color: Color(0xFFB44C3A),
              ),
              SizedBox(width: 12),
              Text(
                'Logout',
                style: TextStyle(
                  color: Color(0xFFB44C3A),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 19,
              backgroundColor: CafeColors.roast,
              child: Text(
                initials,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            if (showText) ...[
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: CafeColors.espresso,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      roleLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: CafeColors.textMuted,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(width: 4),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: CafeColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

// Kept for backward compatibility if referenced anywhere else
class PortalAppBarTitle extends StatelessWidget {
  const PortalAppBarTitle({super.key});

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        CafeLogo(size: 36, showShadow: false),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'Ordering System for Breywboy Cafe',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: CafeColors.espresso,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
        ),
      ],
    );
  }
}

class PortalRoleBadge extends StatefulWidget {
  final String fallbackRole;

  const PortalRoleBadge({
    super.key,
    required this.fallbackRole,
  });

  @override
  State<PortalRoleBadge> createState() => _PortalRoleBadgeState();
}

class _PortalRoleBadgeState extends State<PortalRoleBadge> {
  StreamSubscription<User?>? _authSub;
  String? _loadedUid;
  String? _roleLabel;

  @override
  void initState() {
    super.initState();
    _loadRoleFor(FirebaseAuth.instance.currentUser);
    _authSub = FirebaseAuth.instance.authStateChanges().listen(_loadRoleFor);
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  Future<void> _loadRoleFor(User? user) async {
    if (user == null) {
      if (mounted) {
        setState(() {
          _loadedUid = null;
          _roleLabel = null;
        });
      }
      return;
    }
    if (user.uid == _loadedUid) return;
    _loadedUid = user.uid;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final raw = doc.data()?['role']?.toString();
      if (mounted && user.uid == _loadedUid) {
        setState(() => _roleLabel = raw);
      }
    } catch (_) {
      // Keeps fallbackRole if the user profile read fails
    }
  }

  String _formatRole(String? raw) {
    final cleaned = (raw ?? widget.fallbackRole).trim();
    if (cleaned.isEmpty) return widget.fallbackRole;
    return cleaned[0].toUpperCase() + cleaned.substring(1).toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    final label = _formatRole(_roleLabel);
    final isAdmin = label.toLowerCase() == 'admin';
    final bgColor = isAdmin ? CafeColors.espresso : CafeColors.matcha;
    final iconColor = isAdmin ? CafeColors.caramel : Colors.white;
    final icon = isAdmin
        ? Icons.admin_panel_settings_rounded
        : Icons.badge_outlined;

    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: iconColor),
            const SizedBox(width: 5),
            Text(
              'Role: $label',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}