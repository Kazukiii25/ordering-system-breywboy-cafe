import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/cafe_logo.dart';
import '../../core/formatters.dart';
import '../../core/menu_image.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../models/menu_item.dart';
import 'cart_service.dart';

typedef _JsonMap = Map<String, dynamic>;

const List<String> _kFilterCategories = [
  'All',
  'Coffee',
  'Pasta',
  'Snacks',
  'Non Coffee',
  'Matcha Series',
];

const List<String> _kDrinkQuickNotes = [
  'Less sweet',
  'Extra sweet',
  'No ice',
  'Less ice',
];

const List<String> _kPastaQuickNotes = [
  'Less spicy',
  'Extra spicy',
  'No onion',
];

IconData _categoryIcon(String cat) {
  switch (cat) {
    case 'Coffee':
      return Icons.local_cafe_rounded;
    case 'Pasta':
      return Icons.dinner_dining_rounded;
    case 'Snacks':
      return Icons.bakery_dining_rounded;
    case 'Non Coffee':
      return Icons.local_bar_rounded;
    case 'Matcha Series':
      return Icons.eco_rounded;
    default:
      return Icons.grid_view_rounded;
  }
}

String _formatItemPriceRange(MenuItem item) {
  if (!item.hasTemperatures) return formatRM(item.price);
  final min = item.minPrice;
  final max = item.maxPrice;
  if ((max - min).abs() < 0.001) return formatRM(min);
  return '${formatRM(min)} – ${formatRM(max)}';
}

String _formatAddOnExtraPrice(double price) {
  if (price <= 0) return 'Free';
  return '+${formatRM(price)}';
}

String _extractParticipantName(_JsonMap? data, String pid) {
  if (data == null || pid.isEmpty) return '';
  final rawParticipants = data['participants'];
  if (rawParticipants is Map) {
    final val = rawParticipants[pid]?.toString().trim() ?? '';
    if (val.isNotEmpty) return val;
  }
  final flatVal = data['participants.$pid']?.toString().trim() ?? '';
  if (flatVal.isNotEmpty) return flatVal;
  return '';
}

String _resolveDisplayName(
  ParticipantMap participants,
  String uid,
  String fallback,
) {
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

class _CustomizeResult {
  final String temperature;
  final List<String> addOns;
  final String notes;

  const _CustomizeResult({
    required this.temperature,
    required this.addOns,
    required this.notes,
  });
}

class MenuScreen extends ConsumerStatefulWidget {
  final String tableId;
  final String sessionId;
  final String participantId;

  const MenuScreen({
    super.key,
    required this.tableId,
    required this.sessionId,
    this.participantId = '',
  });

  @override
  ConsumerState<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends ConsumerState<MenuScreen> {
  final _cartService = CartService();
  final _searchCtrl = TextEditingController();
  final Set<String> _addingIds = {};

  String _nickname = 'Guest';
  String _selectedCategory = 'All';
  String _searchQuery = '';
  bool _submitting = false;

  String get _effectiveParticipantId => widget.participantId.isNotEmpty
      ? widget.participantId
      : (FirebaseAuth.instance.currentUser?.uid ?? '');

  @override
  void initState() {
    super.initState();
    _loadNickname();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<String> _fetchFreshNickname(String pid) async {
    if (pid.isEmpty) return '';

    final streamMap =
        ref.read(sessionParticipantsProvider(widget.sessionId)).asData?.value ??
            {};
    final fromStream = streamMap[pid]?.trim() ?? '';
    if (fromStream.isNotEmpty && fromStream.toLowerCase() != 'guest') {
      if (mounted && _nickname != fromStream) {
        setState(() => _nickname = fromStream);
      }
      return fromStream;
    }

    final docRef = FirebaseFirestore.instance
        .collection('tableSessions')
        .doc(widget.sessionId);

    DocumentSnapshot<_JsonMap> snap;
    try {
      snap = await docRef.get(const GetOptions(source: Source.server));
    } catch (_) {
      snap = await docRef.get();
    }

    final fetched = _extractParticipantName(snap.data(), pid);
    if (fetched.isNotEmpty && mounted && _nickname != fetched) {
      setState(() => _nickname = fetched);
    }
    return fetched;
  }

  Future<void> _loadNickname() async {
    User? user = FirebaseAuth.instance.currentUser;
    user ??= (await FirebaseAuth.instance.signInAnonymously()).user;
    final pid = _effectiveParticipantId;
    if (pid.isEmpty) return;

    try {
      final name = await _fetchFreshNickname(pid);
      if (name.isNotEmpty && mounted) {
        setState(() => _nickname = name);
      }
    } catch (_) {
      // Live stream and _addItemToCart will retry automatically.
    }
  }

  Future<void> _addItemToCart(
    MenuItem item, {
    String temperature = '',
    List<String> addOns = const [],
    String notes = '',
  }) async {
    if (_addingIds.contains(item.id)) return;
    setState(() => _addingIds.add(item.id));
    try {
      User? user = FirebaseAuth.instance.currentUser;
      user ??= (await FirebaseAuth.instance.signInAnonymously()).user;
      final pid = _effectiveParticipantId;

      String activeNickname = '';
      try {
        activeNickname = await _fetchFreshNickname(pid);
      } catch (_) {
        activeNickname = '';
      }
      if (activeNickname.isEmpty) {
        final local = _nickname.trim();
        activeNickname = local.isNotEmpty ? local : 'Guest';
      }

      await _cartService.addOrIncrementItem(
        sessionId: widget.sessionId,
        item: item,
        participantId: pid,
        nickname: activeNickname,
        temperature: temperature,
        addOns: addOns,
        notes: notes,
      );
      if (mounted) {
        final addedName = item.displayNameWithOptions(temperature, addOns);
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFF9EE6A8),
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text('$addedName added to shared cart')),
              ],
            ),
            action: SnackBarAction(
              label: 'View',
              textColor: CafeColors.caramel,
              onPressed: _openSharedCartSheet,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add item: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _addingIds.remove(item.id));
    }
  }

  Future<void> _handleQuickAdd(MenuItem item) async {
    if (item.temperatures.length >= 2 || item.hasAddOns) {
      await _openCustomizeSheet(item);
      return;
    }
    final singleTemp =
        item.temperatures.length == 1 ? item.temperatures.first : '';
    await _addItemToCart(item, temperature: singleTemp);
  }

  Future<void> _openCustomizeSheet(MenuItem item) async {
    final result = await showModalBottomSheet<_CustomizeResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CustomizeItemSheet(item: item),
    );

    if (result != null) {
      await _addItemToCart(
        item,
        temperature: result.temperature,
        addOns: result.addOns,
        notes: result.notes,
      );
    }
  }

  void _openBillScreen() {
    final pid = _effectiveParticipantId;
    final suffix = pid.isNotEmpty ? '?p=$pid' : '';
    context.go(
      '/table/${widget.tableId}/session/${widget.sessionId}/bill$suffix',
    );
  }

  void _openSharedCartSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final cartAsync = ref.watch(cartItemsProvider(widget.sessionId));
          final participants = ref
                  .watch(sessionParticipantsProvider(widget.sessionId))
                  .asData
                  ?.value ??
              {};

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.78,
            maxChildSize: 0.94,
            minChildSize: 0.45,
            builder: (_, scrollCtrl) => Container(
              decoration: const BoxDecoration(
                color: CafeColors.cream,
                borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
              ),
              child: cartAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e')),
                data: (items) {
                  int totalCents = 0;
                  final Map estByUid = {};
                  final Map nameByUid = {};

                  for (final c in items) {
                    final lineCents = (c.unitPrice * 100).round() * c.quantity;
                    totalCents += lineCents;
                    final shares = CartService.splitCents(
                      lineCents,
                      c.sharedWithUids.length,
                    );
                    for (int i = 0; i < c.sharedWithUids.length; i++) {
                      final uid = c.sharedWithUids[i];
                      final fallback = i < c.sharedWithNames.length
                          ? c.sharedWithNames[i]
                          : 'Guest';
                      nameByUid[uid] =
                          _resolveDisplayName(participants, uid, fallback);
                      estByUid[uid] =
                          ((estByUid[uid] as int?) ?? 0) + shares[i];
                    }
                  }

                  return Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: CafeColors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: CafeColors.latte,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.shopping_bag_rounded,
                                color: CafeColors.roast,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Shared Cart • Table ${widget.tableId}',
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: CafeColors.espresso,
                                    ),
                                  ),
                                  const Text(
                                    'Tap names on any item to split its price equally',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: CafeColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: items.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(20),
                                        decoration: const BoxDecoration(
                                          color: CafeColors.latte,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.local_cafe_outlined,
                                          size: 40,
                                          color: CafeColors.roast,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      const Text(
                                        'Your table cart is empty',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: CafeColors.espresso,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      const Text(
                                        'Pick drinks or snacks from the menu to start ordering together.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: CafeColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ListView.builder(
                                controller: scrollCtrl,
                                padding: const EdgeInsets.all(16),
                                itemCount: items.length,
                                itemBuilder: (_, i) {
                                  final c = items[i];
                                  final Map optionMap = Map.from(participants);
                                  for (int j = 0;
                                      j < c.sharedWithUids.length;
                                      j++) {
                                    final uid = c.sharedWithUids[j];
                                    final fallback =
                                        j < c.sharedWithNames.length
                                            ? c.sharedWithNames[j]
                                            : 'Guest';
                                    optionMap.putIfAbsent(
                                      uid,
                                      () => _resolveDisplayName(
                                        participants,
                                        uid,
                                        fallback,
                                      ),
                                    );
                                  }

                                  final assignedNames = [
                                    for (int j = 0;
                                        j < c.sharedWithUids.length;
                                        j++)
                                      _resolveDisplayName(
                                        participants,
                                        c.sharedWithUids[j],
                                        j < c.sharedWithNames.length
                                            ? c.sharedWithNames[j]
                                            : 'Guest',
                                      ),
                                  ].join(', ');

                                  final isShared = c.sharedWithUids.length > 1;
                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      c.name,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        fontSize: 15,
                                                        color: CafeColors
                                                            .espresso,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      'Added by ${c.addedByNickname} • ${formatRM(c.unitPrice)} each',
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: CafeColors
                                                            .textMuted,
                                                      ),
                                                    ),
                                                    if (c.notes.isNotEmpty) ...[
                                                      const SizedBox(height: 6),
                                                      Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 8,
                                                          vertical: 3,
                                                        ),
                                                        decoration:
                                                            BoxDecoration(
                                                          color:
                                                              CafeColors.latte,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(6),
                                                        ),
                                                        child: Text(
                                                          'Note: ${c.notes}',
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 11,
                                                            color: CafeColors
                                                                .espresso,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Container(
                                                decoration: BoxDecoration(
                                                  color: CafeColors.cream,
                                                  borderRadius:
                                                      BorderRadius.circular(24),
                                                  border: Border.all(
                                                    color: CafeColors.border,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    IconButton(
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      icon: Icon(
                                                        c.quantity == 1
                                                            ? Icons
                                                                .delete_outline_rounded
                                                            : Icons
                                                                .remove_rounded,
                                                        size: 18,
                                                        color: c.quantity == 1
                                                            ? CafeColors.danger
                                                            : CafeColors
                                                                .espresso,
                                                      ),
                                                      onPressed: () =>
                                                          _cartService
                                                              .updateQuantity(
                                                        widget.sessionId,
                                                        c.id,
                                                        c.quantity - 1,
                                                      ),
                                                    ),
                                                    Padding(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 4,
                                                      ),
                                                      child: Text(
                                                        '${c.quantity}',
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color: CafeColors
                                                              .espresso,
                                                        ),
                                                      ),
                                                    ),
                                                    IconButton(
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      icon: const Icon(
                                                        Icons.add_rounded,
                                                        size: 18,
                                                        color:
                                                            CafeColors.espresso,
                                                      ),
                                                      onPressed: () =>
                                                          _cartService
                                                              .updateQuantity(
                                                        widget.sessionId,
                                                        c.id,
                                                        c.quantity + 1,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 12),
                                          const Text(
                                            'Split price with:',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: CafeColors.textMuted,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: optionMap.entries
                                                .map((entry) {
                                              final targetUid =
                                                  entry.key.toString();
                                              final targetName =
                                                  entry.value.toString();
                                              final selected = c.sharedWithUids
                                                  .contains(targetUid);
                                              final chipColor =
                                                  dinerAvatarColor(targetUid);
                                              return FilterChip(
                                                avatar: CircleAvatar(
                                                  backgroundColor: selected
                                                      ? chipColor
                                                      : CafeColors.border,
                                                  child: Text(
                                                    dinerInitials(targetName),
                                                    style: const TextStyle(
                                                      fontSize: 9,
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                                label: Text(targetName),
                                                selected: selected,
                                                showCheckmark: false,
                                                selectedColor:
                                                    chipColor.withAlpha(34),
                                                side: BorderSide(
                                                  color: selected
                                                      ? chipColor
                                                      : CafeColors.border,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onSelected: (_) async {
                                                  final ok = await _cartService
                                                      .toggleSharedWith(
                                                    sessionId: widget.sessionId,
                                                    cartItemId: c.id,
                                                    targetUid: targetUid,
                                                    targetName: targetName,
                                                  );
                                                  if (!ok && mounted) {
                                                    ScaffoldMessenger.of(
                                                      context,
                                                    ).showSnackBar(
                                                      const SnackBar(
                                                        content: Text(
                                                          'At least one diner must stay assigned to this item.',
                                                        ),
                                                      ),
                                                    );
                                                  }
                                                },
                                              );
                                            }).toList(),
                                          ),
                                          const SizedBox(height: 10),
                                          Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 7,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isShared
                                                  ? CafeColors.matcha
                                                      .withAlpha(22)
                                                  : CafeColors.cream,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    isShared
                                                        ? 'Split ${c.sharedWithUids.length} ways • ${formatRM(c.sharePerPerson)} each'
                                                        : 'Assigned to $assignedNames',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: isShared
                                                          ? CafeColors.matcha
                                                          : CafeColors
                                                              .textMuted,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  formatRM(c.subtotal),
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w800,
                                                    color: CafeColors.espresso,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: const Border(
                            top: BorderSide(color: CafeColors.border),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: CafeColors.espresso.withAlpha(18),
                              blurRadius: 14,
                              offset: const Offset(0, -4),
                            ),
                          ],
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                        child: SafeArea(
                          top: false,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (estByUid.isNotEmpty) ...[
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: estByUid.entries.map((e) {
                                      final uid = e.key.toString();
                                      final name =
                                          nameByUid[uid]?.toString() ?? 'Guest';
                                      final cents = e.value as int;
                                      final color = dinerAvatarColor(uid);
                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color.withAlpha(22),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                            color: color.withAlpha(80),
                                          ),
                                        ),
                                        child: Text(
                                          '$name: ${formatRM(cents / 100.0)}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: color,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              Row(
                                children: [
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Table Total',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: CafeColors.textMuted,
                                        ),
                                      ),
                                      Text(
                                        formatRM(totalCents / 100.0),
                                        style: const TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w900,
                                          color: CafeColors.espresso,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: CafeColors.espresso,
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 14,
                                        ),
                                      ),
                                      onPressed: (_submitting || items.isEmpty)
                                          ? null
                                          : () async {
                                              setState(
                                                () => _submitting = true,
                                              );
                                              try {
                                                await _cartService
                                                    .submitGroupOrder(
                                                  tableId: widget.tableId,
                                                  sessionId: widget.sessionId,
                                                );
                                                if (ctx.mounted) {
                                                  Navigator.pop(ctx);
                                                }
                                                if (mounted) {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    const SnackBar(
                                                      content: Text(
                                                        'Order sent to kitchen & checkout counter!',
                                                      ),
                                                    ),
                                                  );
                                                  _openBillScreen();
                                                }
                                              } catch (e) {
                                                if (mounted) {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    SnackBar(
                                                      content: Text('$e'),
                                                    ),
                                                  );
                                                }
                                              } finally {
                                                if (mounted) {
                                                  setState(
                                                    () => _submitting = false,
                                                  );
                                                }
                                              }
                                            },
                                      icon: _submitting
                                          ? const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Colors.white,
                                              ),
                                            )
                                          : const Icon(
                                              Icons.send_rounded,
                                              size: 18,
                                            ),
                                      label: Text(
                                        _submitting
                                            ? 'Sending...'
                                            : 'Submit Order',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final menuAsync = ref.watch(menuItemsProvider);
    final cartItems =
        ref.watch(cartItemsProvider(widget.sessionId)).asData?.value ?? [];
    final participants = ref
            .watch(sessionParticipantsProvider(widget.sessionId))
            .asData
            ?.value ??
        {};

    // Compute live cart badge counts, total, and current diner's estimated share
    final Map cartQtyByMenu = {};
    int totalItems = 0;
    int cartTotalCents = 0;
    int myShareCents = 0;
    final myPid = _effectiveParticipantId;
    final displayNickname = _resolveDisplayName(participants, myPid, _nickname);

    for (final c in cartItems) {
      totalItems += c.quantity;
      cartQtyByMenu[c.menuItemId] =
          ((cartQtyByMenu[c.menuItemId] as int?) ?? 0) + c.quantity;
      final lineCents = (c.unitPrice * 100).round() * c.quantity;
      cartTotalCents += lineCents;
      final shares =
          CartService.splitCents(lineCents, c.sharedWithUids.length);
      final myIdx = c.sharedWithUids.indexOf(myPid);
      if (myIdx != -1) myShareCents += shares[myIdx];
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Row(
          children: [
            CafeLogo(size: 36, showShadow: false),
            SizedBox(width: 10),
            Text('Breywboy Cafe'),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                backgroundColor: Colors.white,
              ),
              onPressed: _openBillScreen,
              icon: const Icon(Icons.receipt_long_rounded, size: 18),
              label: const Text('My Bill'),
            ),
          ),
        ],
      ),
      bottomNavigationBar: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: totalItems == 0
            ? const SizedBox.shrink()
            : Container(
                key: const ValueKey('sticky-cart-bar'),
                color: Colors.transparent,
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                child: SafeArea(
                  top: false,
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Material(
                        color: CafeColors.espresso,
                        borderRadius: BorderRadius.circular(18),
                        elevation: 8,
                        shadowColor: CafeColors.espresso.withAlpha(90),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: _openSharedCartSheet,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: CafeColors.caramel,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '$totalItems',
                                    style: const TextStyle(
                                      color: CafeColors.espresso,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'View Shared Cart',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15,
                                        ),
                                      ),
                                      if (myShareCents > 0)
                                        Text(
                                          'Your est. share: ${formatRM(myShareCents / 100.0)}',
                                          style: const TextStyle(
                                            color: Color(0xFFE7D6C7),
                                            fontSize: 11.5,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Text(
                                  formatRM(cartTotalCents / 100.0),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: CafeColors.caramel,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: menuAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error loading menu: $e')),
            data: (allItems) {
              final query = _searchQuery.trim().toLowerCase();
              final filtered = allItems.where((item) {
                final matchCat = _selectedCategory == 'All' ||
                    item.category == _selectedCategory;
                final matchQuery = query.isEmpty ||
                    item.name.toLowerCase().contains(query) ||
                    item.category.toLowerCase().contains(query);
                return matchCat && matchQuery;
              }).toList();

              return LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 900
                      ? 3
                      : (constraints.maxWidth >= 600 ? 2 : 1);

                  return CustomScrollView(
                    slivers: [
                      // --- Hero Table Banner ---
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [
                                  CafeColors.espresso,
                                  Color(0xFF5D4037),
                                  CafeColors.roast,
                                ],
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
                            child: Stack(
                              children: [
                                Positioned(
                                  right: -12,
                                  bottom: -14,
                                  child: Icon(
                                    Icons.local_cafe_rounded,
                                    size: 110,
                                    color: Colors.white.withAlpha(18),
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            CafeColors.caramel.withAlpha(55),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color:
                                              CafeColors.caramel.withAlpha(120),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.table_restaurant_rounded,
                                            size: 13,
                                            color: Color(0xFFFFE0B2),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            'TABLE ${widget.tableId}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.7,
                                              color: Color(0xFFFFE0B2),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Hey $displayNickname, ready to sip?',
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Everyone at your table shares one cart — split any item right inside.',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFFEBDCD0),
                                      ),
                                    ),
                                    if (participants.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: participants.entries
                                            .map((entry) {
                                          final pUid = entry.key;
                                          final pName = entry.value;
                                          final isMe = pUid == myPid;
                                          return Container(
                                            padding: const EdgeInsets.fromLTRB(
                                              4,
                                              3,
                                              10,
                                              3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withAlpha(
                                                isMe ? 55 : 28,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                CircleAvatar(
                                                  radius: 10,
                                                  backgroundColor:
                                                      dinerAvatarColor(pUid),
                                                  child: Text(
                                                    dinerInitials(pName),
                                                    style: const TextStyle(
                                                      fontSize: 8.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  isMe ? '$pName (You)' : pName,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // --- Search Bar ---
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (v) =>
                                setState(() => _searchQuery = v),
                            decoration: InputDecoration(
                              hintText: 'Search latte, pasta, matcha...',
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                color: CafeColors.textMuted,
                              ),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ),

                      // --- Category Chips ---
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 58,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            itemCount: _kFilterCategories.length,
                            itemBuilder: (_, idx) {
                              final cat = _kFilterCategories[idx];
                              final selected = _selectedCategory == cat;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  avatar: Icon(
                                    _categoryIcon(cat),
                                    size: 16,
                                    color: selected
                                        ? Colors.white
                                        : CafeColors.roast,
                                  ),
                                  label: Text(cat),
                                  selected: selected,
                                  showCheckmark: false,
                                  selectedColor: CafeColors.espresso,
                                  backgroundColor: Colors.white,
                                  labelStyle: TextStyle(
                                    color: selected
                                        ? Colors.white
                                        : CafeColors.espresso,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                  side: BorderSide(
                                    color: selected
                                        ? CafeColors.espresso
                                        : CafeColors.border,
                                  ),
                                  onSelected: (_) =>
                                      setState(() => _selectedCategory = cat),
                                ),
                              );
                            },
                          ),
                        ),
                      ),

                      // --- Menu Grid or Empty State ---
                      if (filtered.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.search_off_rounded,
                                    size: 46,
                                    color: CafeColors.textMuted,
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'No menu items match your filter.',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: CafeColors.espresso,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  OutlinedButton(
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() {
                                        _searchQuery = '';
                                        _selectedCategory = 'All';
                                      });
                                    },
                                    child: const Text('Clear Filters'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                          sliver: SliverGrid(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                              mainAxisExtent: 166,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (_, i) {
                                final item = filtered[i];
                                final qtyInCart =
                                    (cartQtyByMenu[item.id] as int?) ?? 0;
                                final isBusy = _addingIds.contains(item.id);
                                return _MenuCard(
                                  item: item,
                                  qtyInCart: qtyInCart,
                                  isAdding: isBusy,
                                  onTapCard: item.isAvailable
                                      ? () => _openCustomizeSheet(item)
                                      : null,
                                  onQuickAdd: item.isAvailable
                                      ? () => _handleQuickAdd(item)
                                      : null,
                                );
                              },
                              childCount: filtered.length,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CustomizeItemSheet extends StatefulWidget {
  final MenuItem item;

  const _CustomizeItemSheet({required this.item});

  @override
  State<_CustomizeItemSheet> createState() => _CustomizeItemSheetState();
}

class _CustomizeItemSheetState extends State<_CustomizeItemSheet> {
  final _notesCtrl = TextEditingController();
  final Set<String> _pickedChips = {};
  final Set<String> _selectedAddOns = {};
  late String _selectedTemp;

  @override
  void initState() {
    super.initState();
    _selectedTemp =
        widget.item.hasTemperatures ? widget.item.temperatures.first : '';
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  List<String> get _orderedSelectedAddOns {
    return widget.item.addOns
        .where((addOn) => _selectedAddOns.contains(addOn))
        .toList();
  }

  List<String> get _availableQuickNotes {
    final cat = widget.item.category.trim().toLowerCase();
    if (cat == 'coffee' ||
        cat == 'non coffee' ||
        cat == 'non-coffee' ||
        cat == 'matcha series' ||
        cat == 'matcha') {
      if (_selectedTemp == 'Hot') {
        return _kDrinkQuickNotes
            .where((n) => n != 'No ice' && n != 'Less ice')
            .toList();
      }
      return _kDrinkQuickNotes;
    }
    if (cat == 'pasta') {
      return _kPastaQuickNotes;
    }
    return const [];
  }

  void _selectTemperature(String temp) {
    setState(() {
      _selectedTemp = temp;
      final allowed = _availableQuickNotes.toSet();
      _pickedChips.removeWhere((n) => !allowed.contains(n));
      _notesCtrl.text = _pickedChips.join(', ');
    });
  }

  void _toggleAddOn(String addOn) {
    setState(() {
      if (_selectedAddOns.contains(addOn)) {
        _selectedAddOns.remove(addOn);
      } else {
        _selectedAddOns.add(addOn);
      }
    });
  }

  void _toggleChip(String note) {
    setState(() {
      if (_pickedChips.contains(note)) {
        _pickedChips.remove(note);
      } else {
        _pickedChips.add(note);
      }
      _notesCtrl.text = _pickedChips.join(', ');
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final orderedAddOns = _orderedSelectedAddOns;
    final activePrice = item.totalUnitPrice(_selectedTemp, orderedAddOns);
    final quickNotes = _availableQuickNotes;
    final cat = item.category.trim().toLowerCase();
    final String notesHint = cat == 'pasta'
        ? 'e.g. Less oil, extra sauce'
        : (cat == 'snacks' || cat == 'snack'
            ? 'e.g. Extra sauce, no mayo'
            : 'e.g. Less sweet, less foam');
    final addOnCount = orderedAddOns.length;
    final addOnSuffix = addOnCount == 0
        ? ''
        : (addOnCount == 1 ? ' (+1 add-on)' : ' (+$addOnCount add-ons)');
    final buttonLabel = _selectedTemp.isEmpty
        ? (addOnCount == 0
            ? 'Add to Cart • ${formatRM(activePrice)}'
            : 'Add$addOnSuffix • ${formatRM(activePrice)}')
        : 'Add $_selectedTemp$addOnSuffix • ${formatRM(activePrice)}';

    return SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Container(
              decoration: const BoxDecoration(
                color: CafeColors.cream,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: CafeColors.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        MenuImage(
                          imageUrl: item.imageUrl,
                          width: 78,
                          height: 78,
                          borderRadius: 16,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: CafeColors.latte,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  item.category,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: CafeColors.roast,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                item.name,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: CafeColors.espresso,
                                ),
                              ),
                              const SizedBox(height: 2),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                transitionBuilder: (child, anim) =>
                                    ScaleTransition(
                                  scale: anim,
                                  child: FadeTransition(
                                    opacity: anim,
                                    child: child,
                                  ),
                                ),
                                child: Text(
                                  formatRM(activePrice),
                                  key: ValueKey(
                                    '$_selectedTemp-${orderedAddOns.join(",")}-$activePrice',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: CafeColors.roast,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (item.hasTemperatures) ...[
                      const SizedBox(height: 18),
                      const Text(
                        'Serving Temperature',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: CafeColors.espresso,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          for (int i = 0; i < item.temperatures.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(
                              child: _TempOptionCard(
                                label: item.temperatures[i],
                                price: item.priceForTemperature(
                                  item.temperatures[i],
                                ),
                                selected:
                                    _selectedTemp == item.temperatures[i],
                                onTap: () => _selectTemperature(
                                  item.temperatures[i],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (item.hasAddOns) ...[
                      const SizedBox(height: 18),
                      const Text(
                        'Add-Ons (Optional)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: CafeColors.espresso,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          for (int i = 0; i < item.addOns.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(
                              child: _AddOnOptionCard(
                                label: item.addOns[i],
                                extraPrice: item.priceForAddOn(item.addOns[i]),
                                selected:
                                    _selectedAddOns.contains(item.addOns[i]),
                                onTap: () => _toggleAddOn(item.addOns[i]),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (quickNotes.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const Text(
                        'Quick Preferences',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: CafeColors.espresso,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: quickNotes.map((note) {
                          final selected = _pickedChips.contains(note);
                          return FilterChip(
                            label: Text(note),
                            selected: selected,
                            selectedColor: CafeColors.latte,
                            checkmarkColor: CafeColors.espresso,
                            side: BorderSide(
                              color: selected
                                  ? CafeColors.roast
                                  : CafeColors.border,
                            ),
                            onSelected: (_) => _toggleChip(note),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                    ] else
                      const SizedBox(height: 18),
                    TextField(
                      controller: _notesCtrl,
                      decoration: InputDecoration(
                        labelText: 'Special notes (optional)',
                        hintText: notesHint,
                        prefixIcon: const Icon(Icons.edit_note_rounded),
                      ),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: CafeColors.espresso,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () => Navigator.pop(
                          context,
                          _CustomizeResult(
                            temperature: _selectedTemp,
                            addOns: orderedAddOns,
                            notes: _notesCtrl.text,
                          ),
                        ),
                        icon: const Icon(Icons.add_shopping_cart_rounded),
                        label: Text(buttonLabel),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TempOptionCard extends StatelessWidget {
  final String label;
  final double price;
  final bool selected;
  final VoidCallback onTap;

  const _TempOptionCard({
    required this.label,
    required this.price,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isHot = label == 'Hot';
    final accent = isHot ? const Color(0xFF9A4A12) : const Color(0xFF1F5F8B);
    final selectedBg =
        isHot ? const Color(0xFFFFF3E6) : const Color(0xFFEEF6FC);

    return Material(
      color: selected ? selectedBg : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? accent : CafeColors.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                isHot
                    ? Icons.local_fire_department_rounded
                    : Icons.ac_unit_rounded,
                size: 20,
                color: selected ? accent : CafeColors.textMuted,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? accent : CafeColors.espresso,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      formatRM(price),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? accent : CafeColors.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddOnOptionCard extends StatelessWidget {
  final String label;
  final double extraPrice;
  final bool selected;
  final VoidCallback onTap;

  const _AddOnOptionCard({
    required this.label,
    required this.extraPrice,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isOat = label == 'Oat Milk';
    final isShot = label == 'Extra Shot';
    final icon = isOat
        ? Icons.water_drop_rounded
        : (isShot ? Icons.bolt_rounded : Icons.add_circle_outline_rounded);

    return Material(
      color: selected ? CafeColors.latte : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? CafeColors.roast : CafeColors.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 19,
                color: selected ? CafeColors.roast : CafeColors.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: CafeColors.espresso,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      _formatAddOnExtraPrice(extraPrice),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color:
                            selected ? CafeColors.roast : CafeColors.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
                color: selected ? CafeColors.roast : CafeColors.border,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuCard extends StatelessWidget {
  final MenuItem item;
  final int qtyInCart;
  final bool isAdding;
  final VoidCallback? onTapCard;
  final VoidCallback? onQuickAdd;

  const _MenuCard({
    required this.item,
    required this.qtyInCart,
    required this.isAdding,
    this.onTapCard,
    this.onQuickAdd,
  });

  @override
  Widget build(BuildContext context) {
    final available = item.isAvailable;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTapCard,
        child: Opacity(
          opacity: available ? 1.0 : 0.62,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Stack(
                  children: [
                    MenuImage(
                      imageUrl: item.imageUrl,
                      width: 96,
                      height: 96,
                      borderRadius: 14,
                    ),
                    if (qtyInCart > 0)
                      Positioned(
                        top: 5,
                        left: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: CafeColors.matcha,
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 4,
                              ),
                            ],
                          ),
                          child: Text(
                            '$qtyInCart in cart',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    if (!available)
                      Positioned.fill(
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.black.withAlpha(115),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Text(
                            'SOLD OUT',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.category.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                          color: CafeColors.caramel,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          color: CafeColors.espresso,
                        ),
                      ),
                      if (item.hasTemperatures) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          children: [
                            for (final temp in item.temperatures)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: temp == 'Hot'
                                      ? const Color(0xFFFFF3E6)
                                      : const Color(0xFFEEF6FC),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: temp == 'Hot'
                                        ? const Color(0xFFE7BA8C)
                                        : const Color(0xFFA9CBE6),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      temp == 'Hot'
                                          ? Icons.local_fire_department_rounded
                                          : Icons.ac_unit_rounded,
                                      size: 11,
                                      color: temp == 'Hot'
                                          ? const Color(0xFF9A4A12)
                                          : const Color(0xFF1F5F8B),
                                    ),
                                    const SizedBox(width: 2.5),
                                    Text(
                                      temp,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: temp == 'Hot'
                                            ? const Color(0xFF9A4A12)
                                            : const Color(0xFF1F5F8B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                      const Spacer(),
                      Row(
                        children: [
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _formatItemPriceRange(item),
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  color: CafeColors.roast,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (available)
                            Material(
                              color: CafeColors.espresso,
                              borderRadius: BorderRadius.circular(11),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(11),
                                onTap: onQuickAdd,
                                child: SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: isAdding
                                      ? const Padding(
                                          padding: EdgeInsets.all(9),
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.add_rounded,
                                          color: Colors.white,
                                          size: 20,
                                        ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}