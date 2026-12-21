import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/formatters.dart';
import '../../core/menu_image.dart';
import '../../core/providers.dart';
import '../../models/menu_item.dart';
import 'cart_service.dart';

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
  String _nickname = 'Guest';
  bool _submitting = false;

  String get _effectiveParticipantId => widget.participantId.isNotEmpty
      ? widget.participantId
      : (FirebaseAuth.instance.currentUser?.uid ?? '');

  @override
  void initState() {
    super.initState();
    _loadNickname();
  }

  Future<void> _loadNickname() async {
    User? user = FirebaseAuth.instance.currentUser;
    user ??= (await FirebaseAuth.instance.signInAnonymously()).user;
    final pid = _effectiveParticipantId;
    if (pid.isEmpty) return;

    final snap = await FirebaseFirestore.instance
        .collection('tableSessions')
        .doc(widget.sessionId)
        .get();
    final rawParticipants = snap.data()?['participants'];
    if (rawParticipants is Map && mounted) {
      setState(() => _nickname = rawParticipants[pid]?.toString() ?? 'Guest');
    }
  }

  Future<void> _addWithNotes(MenuItem item) async {
    final notesCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add ${item.name}'),
        content: TextField(
          controller: notesCtrl,
          decoration: const InputDecoration(
            labelText: 'Special notes (optional, e.g. Less sweet)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add to Cart'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    User? user = FirebaseAuth.instance.currentUser;
    user ??= (await FirebaseAuth.instance.signInAnonymously()).user;
    final pid = _effectiveParticipantId;

    await _cartService.addOrIncrementItem(
      sessionId: widget.sessionId,
      item: item,
      participantId: pid,
      nickname: _nickname,
      notes: notesCtrl.text,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${item.name} added to shared cart')),
      );
    }
  }

  void _openSharedCartSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final cartAsync = ref.watch(cartItemsProvider(widget.sessionId));
          final participants =
              ref.watch(sessionParticipantsProvider(widget.sessionId)).asData?.value ??
                  {};

          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.75,
            maxChildSize: 0.92,
            builder: (_, scrollCtrl) => cartAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (items) {
                int totalCents = 0;
                final Map estByName = {};

                for (final c in items) {
                  final lineCents = (c.unitPrice * 100).round() * c.quantity;
                  totalCents += lineCents;
                  final shares =
                      CartService.splitCents(lineCents, c.sharedWithUids.length);
                  for (int i = 0; i < c.sharedWithUids.length; i++) {
                    final name = i < c.sharedWithNames.length
                        ? c.sharedWithNames[i]
                        : 'Guest';
                    estByName[name] = ((estByName[name] as int?) ?? 0) + shares[i];
                  }
                }

                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(
                        'Shared Cart — Table ${widget.tableId}',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Tap diner names on any item to split its price equally.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      const Divider(),
                      Expanded(
                        child: items.isEmpty
                            ? const Center(child: Text('Shared cart is empty.'))
                            : ListView.builder(
                                controller: scrollCtrl,
                                itemCount: items.length,
                                itemBuilder: (_, i) {
                                  final c = items[i];
                                  // Build chip options from all active session participants
                                  final Map optionMap = Map.from(participants);
                                  for (int j = 0;
                                      j < c.sharedWithUids.length;
                                      j++) {
                                    optionMap.putIfAbsent(
                                      c.sharedWithUids[j],
                                      () => j < c.sharedWithNames.length
                                          ? c.sharedWithNames[j]
                                          : 'Guest',
                                    );
                                  }

                                  final isShared = c.sharedWithUids.length > 1;
                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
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
                                                            FontWeight.bold,
                                                        fontSize: 15,
                                                      ),
                                                    ),
                                                    Text(
                                                      'Added by ${c.addedByNickname} • ${formatRM(c.unitPrice)} each'
                                                      '${c.notes.isNotEmpty ? ' • ${c.notes}' : ''}',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors
                                                            .grey.shade700,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: () =>
                                                    _cartService.updateQuantity(
                                                  widget.sessionId,
                                                  c.id,
                                                  c.quantity - 1,
                                                ),
                                              ),
                                              Text(
                                                '${c.quantity}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed: () =>
                                                    _cartService.updateQuantity(
                                                  widget.sessionId,
                                                  c.id,
                                                  c.quantity + 1,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          const Text(
                                            'Share price with:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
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
                                              return FilterChip(
                                                label: Text(targetName),
                                                selected: selected,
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
                                          const SizedBox(height: 6),
                                          Text(
                                            isShared
                                                ? 'Item total: ${formatRM(c.subtotal)} → ${formatRM(c.sharePerPerson)} each (${c.sharedWithUids.length} sharing)'
                                                : 'Item total: ${formatRM(c.subtotal)} (${c.sharedWithNames.join(', ')})',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: isShared
                                                  ? Colors.green.shade800
                                                  : Colors.brown.shade700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      if (estByName.isNotEmpty) ...[
                        const Divider(),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: estByName.entries.map((e) {
                              final cents = e.value as int;
                              return Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  '${e.key}: ${formatRM(cents / 100.0)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Total: ${formatRM(totalCents / 100.0)}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          FilledButton(
                            onPressed: (_submitting || items.isEmpty)
                                ? null
                                : () async {
                                    setState(() => _submitting = true);
                                    try {
                                      await _cartService.submitGroupOrder(
                                        tableId: widget.tableId,
                                        sessionId: widget.sessionId,
                                      );
                                      if (ctx.mounted) Navigator.pop(ctx);
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Order sent to kitchen & checkout counter!',
                                            ),
                                          ),
                                        );
                                        final pid = _effectiveParticipantId;
                                        final suffix =
                                            pid.isNotEmpty ? '?p=$pid' : '';
                                        context.go(
                                          '/table/${widget.tableId}/session/${widget.sessionId}/bill$suffix',
                                        );
                                      }
                                    } catch (e) {
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(content: Text('$e')),
                                        );
                                      }
                                    } finally {
                                      if (mounted) {
                                        setState(() => _submitting = false);
                                      }
                                    }
                                  },
                            child: _submitting
                                ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text('Submit Order'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final menuAsync = ref.watch(menuItemsProvider);
    final cartCount = ref
            .watch(cartItemsProvider(widget.sessionId))
            .asData
            ?.value
            .fold<int>(0, (sum, i) => sum + i.quantity) ??
        0;

    return Scaffold(
      appBar: AppBar(
        title: Text('Table ${widget.tableId} • $_nickname'),
        actions: [
          TextButton.icon(
            onPressed: () {
              final pid = _effectiveParticipantId;
              final suffix = pid.isNotEmpty ? '?p=$pid' : '';
              context.go(
                '/table/${widget.tableId}/session/${widget.sessionId}/bill$suffix',
              );
            },
            icon: const Icon(Icons.receipt_long),
            label: const Text('My Bill'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openSharedCartSheet,
        icon: const Icon(Icons.shopping_cart),
        label: Text('Cart ($cartCount)'),
      ),
      body: menuAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (items) => ListView.builder(
          padding: const EdgeInsets.only(bottom: 88),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final item = items[i];
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: ListTile(
                leading: MenuImage(
                  imageUrl: item.imageUrl,
                  width: 56,
                  height: 56,
                ),
                title: Text(item.name),
                subtitle: Text('${item.category} • ${formatRM(item.price)}'),
                trailing: item.isAvailable
                    ? FilledButton.tonal(
                        onPressed: () => _addWithNotes(item),
                        child: const Text('Add'),
                      )
                    : const Chip(label: Text('Out of Stock')),
              ),
            );
          },
        ),
      ),
    );
  }
}