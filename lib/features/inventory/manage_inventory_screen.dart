import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';

typedef _JsonMap = Map<String, dynamic>;

const String _kCustomUnitOption = 'Custom...';

const List<String> _kPresetUnits = [
  'kg',
  'g',
  'L',
  'ml',
  'pcs',
  'carton',
  'can',
  'bottle',
  'bag',
  'pack',
  'tin',
  'tub',
  'loaf',
  'jug',
  'case',
  'box',
];

const List<String> _kStatusFilters = [
  'All',
  'Low Stock',
  'Out of Stock',
  'In Stock',
];

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString().trim() ?? '') ?? 0;
}

double _cleanQty(double value) {
  final rounded = double.parse(value.toStringAsFixed(4));
  return rounded == 0 ? 0.0 : rounded;
}

String _formatQty(double value) {
  final cleaned = _cleanQty(value);
  if (cleaned == cleaned.roundToDouble()) return cleaned.toInt().toString();
  final fixed = cleaned.toStringAsFixed(3);
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

class _RawMaterial {
  final String id;
  final String name;
  final double currentStock;
  final double lowStockThreshold;
  final String unit;

  const _RawMaterial({
    required this.id,
    required this.name,
    required this.currentStock,
    required this.lowStockThreshold,
    required this.unit,
  });

  bool get isOutOfStock => currentStock <= 0;
  bool get isLowStock => currentStock <= lowStockThreshold;

  factory _RawMaterial.fromFirestore(DocumentSnapshot<_JsonMap> doc) {
    final data = doc.data() ?? {};
    final rawName = data['name']?.toString().trim() ?? '';
    final rawUnit = data['unit']?.toString().trim() ?? '';
    return _RawMaterial(
      id: doc.id,
      name: rawName.isEmpty ? 'Unnamed Ingredient' : rawName,
      currentStock: _toDouble(data['currentStock']),
      lowStockThreshold: _toDouble(data['lowStockThreshold']),
      unit: rawUnit.isEmpty ? 'pcs' : rawUnit,
    );
  }
}

class ManageInventoryScreen extends StatefulWidget {
  const ManageInventoryScreen({super.key});

  @override
  State<ManageInventoryScreen> createState() => _ManageInventoryScreenState();
}

class _ManageInventoryScreenState extends State<ManageInventoryScreen> {
  final _db = FirebaseFirestore.instance;
  final _searchCtrl = TextEditingController();

  late final Stream<QuerySnapshot<_JsonMap>> _materialsStream;
  String _searchQuery = '';
  String _statusFilter = 'All';

  @override
  void initState() {
    super.initState();
    _materialsStream = _db.collection('rawMaterials').snapshots();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openAddDialog(List<_RawMaterial> allItems) async {
    final existingNames =
        allItems.map((e) => e.name.trim().toLowerCase()).toSet();

    final savedName = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RawMaterialFormDialog(
        existingNames: existingNames,
        onSubmit: ({
          required String name,
          required double stock,
          required double threshold,
          required String unit,
        }) async {
          final cleanStock = _cleanQty(stock);
          final cleanThreshold = _cleanQty(threshold);
          await _db.collection('rawMaterials').add({
            'name': name,
            'currentStock': cleanStock,
            'lowStockThreshold': cleanThreshold,
            'unit': unit,
            'isLowStock': cleanStock <= cleanThreshold,
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        },
      ),
    );

    if (savedName != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$savedName added to inventory.')),
      );
    }
  }

  Future<void> _openEditDialog(
    _RawMaterial item,
    List<_RawMaterial> allItems,
  ) async {
    final existingNames = allItems
        .where((e) => e.id != item.id)
        .map((e) => e.name.trim().toLowerCase())
        .toSet();

    final savedName = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RawMaterialFormDialog(
        initialItem: item,
        existingNames: existingNames,
        onSubmit: ({
          required String name,
          required double stock,
          required double threshold,
          required String unit,
        }) async {
          final cleanStock = _cleanQty(stock);
          final cleanThreshold = _cleanQty(threshold);
          await _db.collection('rawMaterials').doc(item.id).update({
            'name': name,
            'currentStock': cleanStock,
            'lowStockThreshold': cleanThreshold,
            'unit': unit,
            'isLowStock': cleanStock <= cleanThreshold,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        },
      ),
    );

    if (savedName != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$savedName updated.')),
      );
    }
  }

  Future<void> _openAdjustStockDialog(_RawMaterial item) async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AdjustStockDialog(
        item: item,
        onAdjust: ({required double delta}) async {
          final ref = _db.collection('rawMaterials').doc(item.id);
          return _db.runTransaction<double>((tx) async {
            final snap = await tx.get(ref);
            if (!snap.exists) {
              throw Exception('Ingredient no longer exists.');
            }
            final data = snap.data() ?? {};
            final cur = _toDouble(data['currentStock']);
            final thresh = _toDouble(data['lowStockThreshold']);
            final next = _cleanQty(cur + delta);
            if (next < 0) {
              throw Exception(
                'Cannot deduct more than current stock (${_formatQty(cur)} ${item.unit}).',
              );
            }
            tx.update(ref, {
              'currentStock': next,
              'isLowStock': next <= thresh,
              'updatedAt': FieldValue.serverTimestamp(),
            });
            return next;
          });
        },
      ),
    );

    if (message != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Future<void> _confirmDelete(_RawMaterial item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${item.name}?'),
        content: const Text(
          'This removes the raw material from inventory. Any menu recipe linked to this material ID will skip stock deduction until updated.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CafeColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await _db.collection('rawMaterials').doc(item.id).delete();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${item.name} deleted.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete: $e')),
        );
      }
    }
  }

  int _severityRank(_RawMaterial m) {
    if (m.isOutOfStock) return 0;
    if (m.isLowStock) return 1;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<_JsonMap>>(
      stream: _materialsStream,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Error loading inventory: ${snap.error}'),
            ),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final allItems =
            snap.data!.docs.map(_RawMaterial.fromFirestore).toList()
              ..sort((a, b) {
                final rankDiff = _severityRank(a).compareTo(_severityRank(b));
                if (rankDiff != 0) return rankDiff;
                return a.name.toLowerCase().compareTo(b.name.toLowerCase());
              });

        final outCount = allItems.where((m) => m.isOutOfStock).length;
        final lowOnlyCount =
            allItems.where((m) => !m.isOutOfStock && m.isLowStock).length;
        final totalLowCount = allItems.where((m) => m.isLowStock).length;

        final q = _searchQuery.trim().toLowerCase();
        final filtered = allItems.where((m) {
          final matchQuery = q.isEmpty ||
              m.name.toLowerCase().contains(q) ||
              m.unit.toLowerCase().contains(q);
          bool matchStatus = true;
          switch (_statusFilter) {
            case 'Low Stock':
              matchStatus = m.isLowStock && !m.isOutOfStock;
              break;
            case 'Out of Stock':
              matchStatus = m.isOutOfStock;
              break;
            case 'In Stock':
              matchStatus = !m.isLowStock;
              break;
          }
          return matchQuery && matchStatus;
        }).toList();

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // --- Header + Add Button ---
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Inventory Management',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: CafeColors.espresso,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Track raw materials, units, and low-stock alerts.',
                          style: TextStyle(
                            fontSize: 13,
                            color: CafeColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: CafeColors.espresso,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                      onPressed: () => _openAddDialog(allItems),
                      icon: const Icon(Icons.add_rounded, size: 20),
                      label: const Text('Add Raw Material'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // --- KPI Strip (Full-Width Responsive) ---
                LayoutBuilder(
                  builder: (context, constraints) {
                    final kpiTiles = [
                      _KpiTile(
                        label: 'Total Ingredients',
                        value: '${allItems.length}',
                        icon: Icons.inventory_2_rounded,
                        accent: CafeColors.roast,
                      ),
                      _KpiTile(
                        label: 'Low Stock',
                        value: '$lowOnlyCount',
                        icon: Icons.warning_amber_rounded,
                        accent: CafeColors.pending,
                      ),
                      _KpiTile(
                        label: 'Out of Stock',
                        value: '$outCount',
                        icon: Icons.error_outline_rounded,
                        accent: CafeColors.danger,
                      ),
                    ];

                    if (constraints.maxWidth >= 720) {
                      return Row(
                        children: [
                          Expanded(child: kpiTiles[0]),
                          const SizedBox(width: 14),
                          Expanded(child: kpiTiles[1]),
                          const SizedBox(width: 14),
                          Expanded(child: kpiTiles[2]),
                        ],
                      );
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        kpiTiles[0],
                        const SizedBox(height: 10),
                        kpiTiles[1],
                        const SizedBox(height: 10),
                        kpiTiles[2],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),

                // --- Search Bar ---
                TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Search ingredient or unit...',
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
                const SizedBox(height: 10),

                // --- Status Filter Chips ---
                SizedBox(
                  height: 44,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: _kStatusFilters.length,
                    itemBuilder: (_, idx) {
                      final label = _kStatusFilters[idx];
                      final selected = _statusFilter == label;
                      String chipText = label;
                      if (label == 'Low Stock' && lowOnlyCount > 0) {
                        chipText = 'Low Stock ($lowOnlyCount)';
                      } else if (label == 'Out of Stock' && outCount > 0) {
                        chipText = 'Out of Stock ($outCount)';
                      } else if (label == 'All' && totalLowCount > 0) {
                        chipText = 'All (${allItems.length})';
                      }

                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(chipText),
                          selected: selected,
                          showCheckmark: false,
                          selectedColor: CafeColors.espresso,
                          backgroundColor: Colors.white,
                          labelStyle: TextStyle(
                            color:
                                selected ? Colors.white : CafeColors.espresso,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                          side: BorderSide(
                            color: selected
                                ? CafeColors.espresso
                                : CafeColors.border,
                          ),
                          onSelected: (_) =>
                              setState(() => _statusFilter = label),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),

                // --- List / Empty States ---
                if (allItems.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: const BoxDecoration(
                              color: CafeColors.latte,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.inventory_2_outlined,
                              size: 40,
                              color: CafeColors.roast,
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'No raw materials yet',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: CafeColors.espresso,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Add your first ingredient with opening stock, low-stock threshold, and unit.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: CafeColors.textMuted),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: CafeColors.espresso,
                            ),
                            onPressed: () => _openAddDialog(allItems),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add Raw Material'),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (filtered.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.search_off_rounded,
                            size: 40,
                            color: CafeColors.textMuted,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'No ingredients match your filter.',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: CafeColors.espresso,
                            ),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {
                                _searchQuery = '';
                                _statusFilter = 'All';
                              });
                            },
                            child: const Text('Clear Filters'),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  ...filtered.map(
                    (item) => _RawMaterialCard(
                      key: ValueKey(item.id),
                      item: item,
                      onAdjust: () => _openAdjustStockDialog(item),
                      onEdit: () => _openEditDialog(item, allItems),
                      onDelete: () => _confirmDelete(item),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RawMaterialCard extends StatelessWidget {
  final _RawMaterial item;
  final VoidCallback onAdjust;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _RawMaterialCard({
    super.key,
    required this.item,
    required this.onAdjust,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final Color statusColor = item.isOutOfStock
        ? CafeColors.danger
        : (item.isLowStock ? CafeColors.pending : CafeColors.paid);
    final String statusLabel = item.isOutOfStock
        ? 'OUT OF STOCK'
        : (item.isLowStock ? 'LOW STOCK' : 'IN STOCK');

    final double barCeiling = item.lowStockThreshold <= 0
        ? (item.currentStock > 0 ? item.currentStock : 1)
        : ((item.lowStockThreshold * 2) > item.currentStock
            ? (item.lowStockThreshold * 2)
            : item.currentStock);
    final double progress =
        barCeiling <= 0 ? 0 : (item.currentStock / barCeiling).clamp(0.0, 1.0);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: statusColor.withAlpha(24),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    item.isOutOfStock
                        ? Icons.error_outline_rounded
                        : (item.isLowStock
                            ? Icons.warning_amber_rounded
                            : Icons.inventory_2_rounded),
                    color: statusColor,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.name,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: CafeColors.espresso,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withAlpha(26),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: statusColor.withAlpha(90),
                              ),
                            ),
                            child: Text(
                              statusLabel,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.4,
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: item.id));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Copied ID: ${item.id}'),
                            ),
                          );
                        },
                        child: Text(
                          'ID: ${item.id} (tap to copy)',
                          style: const TextStyle(
                            fontSize: 11,
                            color: CafeColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${_formatQty(item.currentStock)} ${item.unit}',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: item.isOutOfStock
                            ? CafeColors.danger
                            : CafeColors.espresso,
                      ),
                    ),
                    Text(
                      'Low at: ${_formatQty(item.lowStockThreshold)} ${item.unit}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: CafeColors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 7,
                backgroundColor: CafeColors.latte,
                valueColor: AlwaysStoppedAnimation<Color>(statusColor),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: CafeColors.danger,
                    side: BorderSide(color: CafeColors.danger.withAlpha(110)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 17),
                  label: const Text('Delete'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: const Text('Edit'),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: CafeColors.matcha,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  onPressed: onAdjust,
                  icon: const Icon(Icons.swap_vert_rounded, size: 18),
                  label: const Text('Restock / Adjust'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RawMaterialFormDialog extends StatefulWidget {
  final _RawMaterial? initialItem;
  final Set<String> existingNames;
  final Future<void> Function({
    required String name,
    required double stock,
    required double threshold,
    required String unit,
  }) onSubmit;

  const _RawMaterialFormDialog({
    this.initialItem,
    required this.existingNames,
    required this.onSubmit,
  });

  @override
  State<_RawMaterialFormDialog> createState() => _RawMaterialFormDialogState();
}

class _RawMaterialFormDialogState extends State<_RawMaterialFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _stockCtrl;
  late final TextEditingController _thresholdCtrl;
  late final TextEditingController _customUnitCtrl;

  late String _selectedUnit;
  bool _saving = false;
  String? _errorMsg;

  bool get _isEdit => widget.initialItem != null;

  @override
  void initState() {
    super.initState();
    final item = widget.initialItem;
    _nameCtrl = TextEditingController(text: item?.name ?? '');
    _stockCtrl = TextEditingController(
      text: item != null ? _formatQty(item.currentStock) : '',
    );
    _thresholdCtrl = TextEditingController(
      text: item != null ? _formatQty(item.lowStockThreshold) : '',
    );

    if (item != null && !_kPresetUnits.contains(item.unit)) {
      _selectedUnit = _kCustomUnitOption;
      _customUnitCtrl = TextEditingController(text: item.unit);
    } else {
      _selectedUnit = item?.unit ?? _kPresetUnits.first;
      _customUnitCtrl = TextEditingController();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _stockCtrl.dispose();
    _thresholdCtrl.dispose();
    _customUnitCtrl.dispose();
    super.dispose();
  }

  String get _resolvedUnit => _selectedUnit == _kCustomUnitOption
      ? _customUnitCtrl.text.trim()
      : _selectedUnit;

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      final trimmedName = _nameCtrl.text.trim();
      await widget.onSubmit(
        name: trimmedName,
        stock: double.parse(_stockCtrl.text.trim()),
        threshold: double.parse(_thresholdCtrl.text.trim()),
        unit: _resolvedUnit,
      );
      if (mounted) Navigator.pop(context, trimmedName);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMsg = 'Failed to save: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final stockPreview = double.tryParse(_stockCtrl.text.trim());
    final threshPreview = double.tryParse(_thresholdCtrl.text.trim());
    final showStatusPreview = stockPreview != null && threshPreview != null;

    Color previewColor = CafeColors.paid;
    String previewText = 'Status: In Stock';
    if (showStatusPreview) {
      if (stockPreview <= 0) {
        previewColor = CafeColors.danger;
        previewText = 'Status: Out of Stock';
      } else if (stockPreview <= threshPreview) {
        previewColor = CafeColors.pending;
        previewText = 'Status: Low Stock Alert';
      }
    }

    return AlertDialog(
      title: Text(_isEdit ? 'Edit Raw Material' : 'Add Raw Material'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Ingredient Name
                TextFormField(
                  controller: _nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Ingredient Name',
                    hintText: 'e.g. Espresso Coffee Beans',
                    prefixIcon: Icon(Icons.label_outline_rounded),
                  ),
                  validator: (val) {
                    final cleaned = val?.trim() ?? '';
                    if (cleaned.isEmpty) {
                      return 'Please enter an ingredient name.';
                    }
                    if (widget.existingNames.contains(cleaned.toLowerCase())) {
                      return '"$cleaned" already exists in inventory.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),

                // 2. Opening Stock (Current Stock when editing)
                TextFormField(
                  controller: _stockCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _isEdit ? 'Current Stock' : 'Opening Stock',
                    hintText: 'e.g. 10',
                    prefixIcon: const Icon(Icons.inventory_2_outlined),
                  ),
                  validator: (val) {
                    final parsed = double.tryParse(val?.trim() ?? '');
                    if (parsed == null) {
                      return _isEdit
                          ? 'Enter a valid current stock.'
                          : 'Enter a valid opening stock.';
                    }
                    if (parsed < 0) return 'Stock cannot be negative.';
                    return null;
                  },
                ),
                const SizedBox(height: 14),

                // 3. Low-Stock Threshold
                TextFormField(
                  controller: _thresholdCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Low-Stock Threshold',
                    hintText: 'e.g. 5',
                    prefixIcon: Icon(Icons.warning_amber_rounded),
                  ),
                  validator: (val) {
                    final parsed = double.tryParse(val?.trim() ?? '');
                    if (parsed == null) {
                      return 'Enter a valid threshold.';
                    }
                    if (parsed < 0) return 'Threshold cannot be negative.';
                    return null;
                  },
                ),
                const SizedBox(height: 14),

                // 4. Unit
                DropdownButtonFormField<String>(
                  value: _selectedUnit,
                  decoration: const InputDecoration(
                    labelText: 'Unit',
                    prefixIcon: Icon(Icons.straighten_rounded),
                  ),
                  items: [
                    ..._kPresetUnits.map(
                      (u) => DropdownMenuItem(value: u, child: Text(u)),
                    ),
                    const DropdownMenuItem(
                      value: _kCustomUnitOption,
                      child: Text(_kCustomUnitOption),
                    ),
                  ],
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() => _selectedUnit = val);
                  },
                ),
                if (_selectedUnit == _kCustomUnitOption) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _customUnitCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Custom Unit',
                      hintText: 'e.g. scoop, tray, sachet',
                      prefixIcon: Icon(Icons.edit_outlined),
                    ),
                    validator: (val) {
                      if (_selectedUnit == _kCustomUnitOption &&
                          (val?.trim().isEmpty ?? true)) {
                        return 'Please enter a custom unit.';
                      }
                      return null;
                    },
                  ),
                ],
                if (showStatusPreview) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: previewColor.withAlpha(24),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: previewColor.withAlpha(90)),
                    ),
                    child: Text(
                      previewText,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: previewColor,
                      ),
                    ),
                  ),
                ],
                if (_errorMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _errorMsg!,
                    style: const TextStyle(
                      color: CafeColors.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: CafeColors.espresso),
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(_isEdit ? 'Save Changes' : 'Add Material'),
        ),
      ],
    );
  }
}

class _AdjustStockDialog extends StatefulWidget {
  final _RawMaterial item;
  final Future<double> Function({required double delta}) onAdjust;

  const _AdjustStockDialog({
    required this.item,
    required this.onAdjust,
  });

  @override
  State<_AdjustStockDialog> createState() => _AdjustStockDialogState();
}

class _AdjustStockDialogState extends State<_AdjustStockDialog> {
  final _formKey = GlobalKey<FormState>();
  final _qtyCtrl = TextEditingController();

  bool _isRestock = true;
  bool _saving = false;
  String? _errorMsg;

  @override
  void dispose() {
    _qtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final qty = double.parse(_qtyCtrl.text.trim());
    final delta = _isRestock ? qty : -qty;

    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      final newStock = await widget.onAdjust(delta: delta);
      if (mounted) {
        final action = _isRestock ? 'Restocked' : 'Deducted';
        Navigator.pop(
          context,
          '$action ${_formatQty(qty)} ${widget.item.unit} of ${widget.item.name}. Now: ${_formatQty(newStock)} ${widget.item.unit}.',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMsg = '$e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final entered = double.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final preview = _cleanQty(
      _isRestock ? item.currentStock + entered : item.currentStock - entered,
    );

    return AlertDialog(
      title: Text(item.name),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Current stock: ${_formatQty(item.currentStock)} ${item.unit}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: CafeColors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Restock (+)'),
                      selected: _isRestock,
                      showCheckmark: false,
                      selectedColor: CafeColors.paid.withAlpha(36),
                      onSelected: (_) => setState(() => _isRestock = true),
                    ),
                    ChoiceChip(
                      label: const Text('Deduct (-)'),
                      selected: !_isRestock,
                      showCheckmark: false,
                      selectedColor: CafeColors.danger.withAlpha(32),
                      onSelected: (_) => setState(() => _isRestock = false),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _qtyCtrl,
                  autofocus: true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _isRestock
                        ? 'Quantity to add (${item.unit})'
                        : 'Quantity to deduct (${item.unit})',
                    hintText: 'e.g. 5',
                  ),
                  validator: (val) {
                    final parsed = double.tryParse(val?.trim() ?? '');
                    if (parsed == null || parsed <= 0) {
                      return 'Enter a quantity greater than 0.';
                    }
                    if (!_isRestock && parsed > item.currentStock) {
                      return 'Exceeds current stock (${_formatQty(item.currentStock)} ${item.unit}).';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [1, 5, 10, 25].map((preset) {
                    return ActionChip(
                      label: Text('${_isRestock ? '+' : '-'}$preset'),
                      onPressed: () {
                        setState(() => _qtyCtrl.text = '$preset');
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                if (entered > 0)
                  Text(
                    'New stock: ${_formatQty(preview)} ${item.unit}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color:
                          preview < 0 ? CafeColors.danger : CafeColors.espresso,
                    ),
                  ),
                if (_errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _errorMsg!,
                    style: const TextStyle(
                      color: CafeColors.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: _isRestock ? CafeColors.matcha : CafeColors.danger,
          ),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(_isRestock ? 'Add Stock' : 'Deduct Stock'),
        ),
      ],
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
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CafeColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: accent.withAlpha(28),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: accent, size: 26),
          ),
          const SizedBox(width: 16),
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
                    fontSize: 13.5,
                    color: CafeColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    color: CafeColors.espresso,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}