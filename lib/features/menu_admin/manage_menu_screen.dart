import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';

typedef _JsonMap = Map<String, dynamic>;

const List<String> _kMenuCategories = [
  'Coffee',
  'Pasta',
  'Snacks',
  'Non Coffee',
  'Matcha Series',
];

const List<String> _kDefaultAddOns = [
  'Oat Milk',
  'Extra Shot',
];

const List<String> _kStatusTabs = [
  'All',
  'Available',
  'Low Stock',
  'Sold Out',
  'With Add-Ons',
];

const List<String> _kMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const List<String> _kImageFieldKeys = [
  'imageUrl',
  'imageURL',
  'image',
  'photoUrl',
  'photoURL',
  'imgUrl',
  'img',
  'photo',
  'image_url',
  'imagePath',
  'thumbnail',
  'imageBase64',
  'base64Image',
];

String _extractImageFieldKey(_JsonMap data) {
  for (final key in _kImageFieldKeys) {
    final val = data[key];
    if (val is String && val.trim().isNotEmpty) return key;
  }
  return 'imageUrl';
}

String _formatRM(double value) => 'RM ${value.toStringAsFixed(2)}';

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString().trim() ?? '') ?? 0.0;
}

double _cleanDouble(double value) {
  final rounded = double.parse(value.toStringAsFixed(2));
  return rounded == 0 ? 0.0 : rounded;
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

String _formatShortId(String id) {
  final upper = id.trim().toUpperCase();
  if (upper.length <= 8) return '#$upper';
  return '#${upper.substring(0, 8)}';
}

String _formatDate(DateTime? dt) {
  if (dt == null) return '—';
  final month = _kMonths[dt.month - 1];
  final day = dt.day.toString().padLeft(2, '0');
  return '$month $day, ${dt.year}';
}

String _csvCell(String raw) {
  final needsQuotes = raw.contains(',') ||
      raw.contains('"') ||
      raw.contains('\n') ||
      raw.contains('\r');
  if (!needsQuotes) return raw;
  return '"${raw.replaceAll('"', '""')}"';
}

String _normalizeTemp(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'hot') return 'Hot';
  if (lower == 'ice' || lower == 'iced' || lower == 'cold') return 'Ice';
  return raw.trim();
}

class _RawMaterialOption {
  final String id;
  final String name;
  final String unit;
  final double currentStock;
  final double lowStockThreshold;

  const _RawMaterialOption({
    required this.id,
    required this.name,
    required this.unit,
    required this.currentStock,
    required this.lowStockThreshold,
  });

  bool get isOutOfStock => currentStock <= 0;
  bool get isLowStock => currentStock <= lowStockThreshold;

  factory _RawMaterialOption.fromFirestore(DocumentSnapshot<_JsonMap> doc) {
    final data = doc.data() ?? {};
    final name = data['name']?.toString().trim() ?? '';
    final unit = data['unit']?.toString().trim() ?? '';
    return _RawMaterialOption(
      id: doc.id,
      name: name.isEmpty ? 'Unnamed Ingredient' : name,
      unit: unit.isEmpty ? 'pcs' : unit,
      currentStock: _toDouble(data['currentStock']),
      lowStockThreshold: _toDouble(data['lowStockThreshold']),
    );
  }
}

class _RecipeEntry {
  final String rawMaterialId;
  final double qtyPerServing;

  const _RecipeEntry({
    required this.rawMaterialId,
    required this.qtyPerServing,
  });

  _JsonMap toMap() => {
        'rawMaterialId': rawMaterialId,
        'qtyPerServing': _cleanQty(qtyPerServing),
      };
}

class _RecipeIngredientStatus {
  final _RecipeEntry entry;
  final _RawMaterialOption? material;

  const _RecipeIngredientStatus({
    required this.entry,
    required this.material,
  });

  bool get isMissing => material == null;

  bool get isOut {
    final m = material;
    if (m == null) return false;
    return m.currentStock <= 0 || m.currentStock < entry.qtyPerServing;
  }

  bool get isLow {
    final m = material;
    if (m == null || isOut) return false;
    return m.currentStock <= m.lowStockThreshold;
  }

  int? get servingsLeft {
    final m = material;
    if (m == null || entry.qtyPerServing <= 0) return null;
    if (m.currentStock <= 0) return 0;
    return (m.currentStock / entry.qtyPerServing).floor();
  }
}

class _RecipeStockInfo {
  final List<_RecipeIngredientStatus> ingredients;
  final int missingCount;
  final int? maxServings;
  final bool isOut;
  final bool isLow;
  final List<String> warningNames;

  const _RecipeStockInfo({
    required this.ingredients,
    required this.missingCount,
    required this.maxServings,
    required this.isOut,
    required this.isLow,
    required this.warningNames,
  });

  bool get hasRecipe => ingredients.isNotEmpty;
  bool get hasMissing => missingCount > 0;
  bool get hasWarning => isOut || isLow || hasMissing;

  String get csvStatus {
    if (!hasRecipe) return 'No Recipe';
    if (isOut) return 'Recipe Out';
    if (isLow) return 'Low Stock';
    if (hasMissing) return 'Missing Ingredient';
    return 'Stock OK';
  }

  String get badgeLabel {
    if (isOut) return 'Recipe Out';
    if (isLow) return 'Low Stock';
    return 'Missing Ing.';
  }

  String get primaryLine {
    if (!hasRecipe) return '—';
    if (isOut) return '0 servings left';
    if (maxServings != null) {
      return '~$maxServings serving${maxServings == 1 ? '' : 's'}';
    }
    return '${ingredients.length} ing.';
  }

  String get secondaryLine {
    if (!hasRecipe) return 'No recipe linked';
    if (isOut) {
      if (warningNames.isEmpty) return 'Out of stock';
      final extra =
          warningNames.length > 1 ? ' +${warningNames.length - 1}' : '';
      return 'Out: ${warningNames.first}$extra';
    }
    if (isLow) {
      if (warningNames.isEmpty) return 'Low ingredient stock';
      final extra =
          warningNames.length > 1 ? ' +${warningNames.length - 1}' : '';
      return 'Low: ${warningNames.first}$extra';
    }
    if (hasMissing) {
      return '$missingCount missing ref${missingCount == 1 ? '' : 's'}';
    }
    return '${ingredients.length} ing. · Stock OK';
  }

  factory _RecipeStockInfo.evaluate(
    _MenuItemDoc item,
    Map<String, _RawMaterialOption> rawMap,
  ) {
    if (item.recipe.isEmpty) {
      return const _RecipeStockInfo(
        ingredients: [],
        missingCount: 0,
        maxServings: null,
        isOut: false,
        isLow: false,
        warningNames: [],
      );
    }

    final statuses = <_RecipeIngredientStatus>[];
    final outNames = <String>[];
    final lowNames = <String>[];
    int missing = 0;
    int? minServings;
    bool anyOut = false;
    bool anyLow = false;

    for (final entry in item.recipe) {
      final mat = rawMap[entry.rawMaterialId];
      final status = _RecipeIngredientStatus(entry: entry, material: mat);
      statuses.add(status);

      if (mat == null) {
        missing++;
        continue;
      }

      final servings = status.servingsLeft;
      if (servings != null && (minServings == null || servings < minServings)) {
        minServings = servings;
      }

      if (status.isOut) {
        anyOut = true;
        outNames.add(mat.name);
      } else if (status.isLow) {
        anyLow = true;
        lowNames.add(mat.name);
      }
    }

    return _RecipeStockInfo(
      ingredients: statuses,
      missingCount: missing,
      maxServings: minServings,
      isOut: anyOut,
      isLow: !anyOut && anyLow,
      warningNames: anyOut ? outNames : lowNames,
    );
  }
}

class _MenuItemDoc {
  final String id;
  final String name;
  final String category;
  final double price;
  final String imageUrl;
  final String imageFieldKey;
  final bool isAvailable;
  final List<String> temperatures;
  final Map<String, double> temperaturePrices;
  final List<String> addOns;
  final Map<String, double> addOnPrices;
  final List<_RecipeEntry> recipe;
  final DateTime? createdAt;
  final String tempPricesKey;
  final String addOnPricesKey;

  const _MenuItemDoc({
    required this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.imageUrl,
    this.imageFieldKey = 'imageUrl',
    required this.isAvailable,
    required this.temperatures,
    required this.temperaturePrices,
    required this.addOns,
    required this.addOnPrices,
    required this.recipe,
    required this.createdAt,
    required this.tempPricesKey,
    required this.addOnPricesKey,
  });

  bool get hasTemperatures => temperatures.isNotEmpty;
  bool get hasAddOns => addOns.isNotEmpty;

  double priceForTemp(String temp) {
    if (temperaturePrices.containsKey(temp)) return temperaturePrices[temp]!;
    final norm = _normalizeTemp(temp);
    if (temperaturePrices.containsKey(norm)) return temperaturePrices[norm]!;
    return price;
  }

  double priceForAddOn(String addOn) {
    if (addOnPrices.containsKey(addOn)) return addOnPrices[addOn]!;
    return 2.0;
  }

  double get minPrice {
    if (!hasTemperatures) return price;
    double? minVal;
    for (final t in temperatures) {
      final p = priceForTemp(t);
      if (minVal == null || p < minVal) minVal = p;
    }
    return minVal ?? price;
  }

  double get maxPrice {
    if (!hasTemperatures) return price;
    double? maxVal;
    for (final t in temperatures) {
      final p = priceForTemp(t);
      if (maxVal == null || p > maxVal) maxVal = p;
    }
    return maxVal ?? price;
  }

  String get priceRangeLabel {
    if (!hasTemperatures) return _formatRM(price);
    final lo = minPrice;
    final hi = maxPrice;
    if ((hi - lo).abs() < 0.001) return _formatRM(lo);
    return '${_formatRM(lo)} – ${_formatRM(hi)}';
  }

  String get priceBreakdownLabel {
    if (hasTemperatures) {
      return temperatures
          .map((t) => '$t ${_formatRM(priceForTemp(t))}')
          .join(' · ');
    }
    if (hasAddOns) {
      return addOns
          .map((a) => '+$a ${_formatRM(priceForAddOn(a))}')
          .join(' · ');
    }
    return 'Single price';
  }

  String get optionsSummary {
    final parts = <String>[];
    if (hasTemperatures) {
      parts.add(temperatures.join(' · '));
    } else {
      parts.add('Standard');
    }
    if (hasAddOns) {
      parts.add('+${addOns.length} add-on${addOns.length == 1 ? '' : 's'}');
    }
    return parts.join(' | ');
  }

  factory _MenuItemDoc.fromFirestore(DocumentSnapshot<_JsonMap> doc) {
    final data = doc.data() ?? {};
    final basePrice = _toDouble(data['price']);
    final imageKey = _extractImageFieldKey(data);

    final rawTemps = (data['temperatures'] as List?) ?? const [];
    final temps = <String>[];
    for (final raw in rawTemps) {
      final label = _normalizeTemp(raw.toString());
      if (label.isNotEmpty && !temps.contains(label)) temps.add(label);
    }

    String tempPricesKey = 'temperaturePrices';
    dynamic rawTempPrices = data['temperaturePrices'];
    if (rawTempPrices == null && data.containsKey('tempPrices')) {
      tempPricesKey = 'tempPrices';
      rawTempPrices = data['tempPrices'];
    }
    final tempPrices = <String, double>{};
    if (rawTempPrices is Map) {
      rawTempPrices.forEach((k, v) {
        final key = _normalizeTemp(k.toString());
        if (key.isNotEmpty) tempPrices[key] = _toDouble(v);
      });
    }

    final rawAddOns = (data['addOns'] as List?) ?? const [];
    final addOns = <String>[];
    for (final raw in rawAddOns) {
      final label = raw.toString().trim();
      if (label.isNotEmpty && !addOns.contains(label)) addOns.add(label);
    }

    String addOnPricesKey = 'addOnPrices';
    dynamic rawAddOnPrices = data['addOnPrices'];
    if (rawAddOnPrices == null && data.containsKey('addonPrices')) {
      addOnPricesKey = 'addonPrices';
      rawAddOnPrices = data['addonPrices'];
    }
    final addOnPrices = <String, double>{};
    if (rawAddOnPrices is Map) {
      rawAddOnPrices.forEach((k, v) {
        final key = k.toString().trim();
        if (key.isNotEmpty) addOnPrices[key] = _toDouble(v);
      });
    }

    final rawRecipe = (data['recipe'] as List?) ?? const [];
    final recipe = <_RecipeEntry>[];
    for (final entry in rawRecipe) {
      if (entry is Map) {
        final matId = entry['rawMaterialId']?.toString().trim() ?? '';
        final qty = _toDouble(entry['qtyPerServing']);
        if (matId.isNotEmpty && qty > 0) {
          recipe.add(_RecipeEntry(rawMaterialId: matId, qtyPerServing: qty));
        }
      }
    }

    DateTime? createdAt;
    final rawCreated = data['createdAt'];
    if (rawCreated is Timestamp) {
      createdAt = rawCreated.toDate();
    }

    final rawName = data['name']?.toString().trim() ?? '';
    final rawCat = data['category']?.toString().trim() ?? '';

    return _MenuItemDoc(
      id: doc.id,
      name: rawName.isEmpty ? 'Untitled Item' : rawName,
      category: rawCat.isEmpty ? 'Coffee' : rawCat,
      price: basePrice,
      imageUrl: data[imageKey]?.toString().trim() ?? '',
      imageFieldKey: imageKey,
      isAvailable: data['isAvailable'] as bool? ?? true,
      temperatures: temps,
      temperaturePrices: tempPrices,
      addOns: addOns,
      addOnPrices: addOnPrices,
      recipe: recipe,
      createdAt: createdAt,
      tempPricesKey: tempPricesKey,
      addOnPricesKey: addOnPricesKey,
    );
  }
}

class ManageMenuScreen extends StatefulWidget {
  const ManageMenuScreen({super.key});

  @override
  State<ManageMenuScreen> createState() => _ManageMenuScreenState();
}

class _ManageMenuScreenState extends State<ManageMenuScreen> {
  final _db = FirebaseFirestore.instance;
  final _searchCtrl = TextEditingController();

  late final Stream<QuerySnapshot<_JsonMap>> _menuStream;
  late final Stream<QuerySnapshot<_JsonMap>> _rawMaterialsStream;

  String _searchQuery = '';
  String _selectedTab = 'All';
  String _categoryFilter = 'All';
  bool _isGridView = false;
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _menuStream = _db.collection('menuItems').snapshots();
    _rawMaterialsStream = _db.collection('rawMaterials').snapshots();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _openItemDialog({
    _MenuItemDoc? initialItem,
    required List<_RawMaterialOption> rawMaterials,
  }) async {
    final savedName = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _MenuItemFormDialog(
        initialItem: initialItem,
        rawMaterials: rawMaterials,
        onSubmit: (_JsonMap payload) async {
          if (initialItem == null) {
            await _db.collection('menuItems').add({
              ...payload,
              'createdAt': FieldValue.serverTimestamp(),
              'updatedAt': FieldValue.serverTimestamp(),
            });
          } else {
            await _db.collection('menuItems').doc(initialItem.id).update({
              ...payload,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
        },
      ),
    );

    if (savedName != null) {
      _showSnack(
        initialItem == null
            ? '$savedName added to menu.'
            : '$savedName updated.',
      );
    }
  }

  Future<void> _openRecipeStockDialog({
    required _MenuItemDoc item,
    required _RecipeStockInfo stockInfo,
    required List<_RawMaterialOption> rawMaterials,
  }) async {
    final editRequested = await showDialog<bool>(
      context: context,
      builder: (ctx) => _RecipeStockDetailDialog(
        item: item,
        stockInfo: stockInfo,
      ),
    );
    if (editRequested == true && mounted) {
      _openItemDialog(initialItem: item, rawMaterials: rawMaterials);
    }
  }

  Future<void> _toggleAvailability(_MenuItemDoc item) async {
    final nextState = !item.isAvailable;
    try {
      await _db.collection('menuItems').doc(item.id).update({
        'isAvailable': nextState,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      _showSnack(
        nextState
            ? '${item.name} marked Available.'
            : '${item.name} marked Sold Out.',
      );
    } catch (e) {
      _showSnack('Could not update status: $e');
    }
  }

  Future<void> _duplicateItem(_MenuItemDoc item) async {
    try {
      await _db.collection('menuItems').add({
        'name': '${item.name} (Copy)',
        'category': item.category,
        'price': item.price,
        'imageUrl': item.imageUrl,
        if (item.imageFieldKey != 'imageUrl') item.imageFieldKey: item.imageUrl,
        'isAvailable': false,
        'temperatures': item.temperatures,
        item.tempPricesKey: item.temperaturePrices,
        'addOns': item.addOns,
        item.addOnPricesKey: item.addOnPrices,
        'recipe': item.recipe.map((r) => r.toMap()).toList(),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      _showSnack('Duplicated ${item.name} as Sold Out.');
    } catch (e) {
      _showSnack('Could not duplicate: $e');
    }
  }

  Future<void> _deleteItems(List<_MenuItemDoc> targets) async {
    if (targets.isEmpty) return;
    final isSingle = targets.length == 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isSingle
              ? 'Delete ${targets.first.name}?'
              : 'Delete ${targets.length} menu items?',
        ),
        content: const Text(
          'This removes the selected item(s) from Firestore. Existing submitted orders remain unaffected.',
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
    if (ok != true) return;

    try {
      for (int i = 0; i < targets.length; i += 400) {
        final chunk = targets.sublist(i, math.min(i + 400, targets.length));
        final batch = _db.batch();
        for (final item in chunk) {
          batch.delete(_db.collection('menuItems').doc(item.id));
        }
        await batch.commit();
      }
      if (mounted) {
        setState(() {
          for (final item in targets) {
            _selectedIds.remove(item.id);
          }
        });
      }
      _showSnack(
        isSingle
            ? '${targets.first.name} deleted.'
            : '${targets.length} menu items deleted.',
      );
    } catch (e) {
      _showSnack('Delete failed: $e');
    }
  }

  Future<void> _bulkSetAvailability(
    List<_MenuItemDoc> targets,
    bool makeAvailable,
  ) async {
    if (targets.isEmpty) return;
    try {
      for (int i = 0; i < targets.length; i += 400) {
        final chunk = targets.sublist(i, math.min(i + 400, targets.length));
        final batch = _db.batch();
        for (final item in chunk) {
          batch.update(_db.collection('menuItems').doc(item.id), {
            'isAvailable': makeAvailable,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }
      if (mounted) {
        setState(() => _selectedIds.clear());
      }
      _showSnack(
        '${targets.length} item${targets.length == 1 ? '' : 's'} marked ${makeAvailable ? 'Available' : 'Sold Out'}.',
      );
    } catch (e) {
      _showSnack('Batch update failed: $e');
    }
  }

  Future<void> _showExportDialog(
    List<_MenuItemDoc> items,
    Map<String, _RecipeStockInfo> stockById,
  ) async {
    final buffer = StringBuffer();
    buffer.writeln(
      'ID,Name,Category,Base Price,Temperature Prices,Add-Ons,Recipe Count,Recipe Stock Status,Low Ingredients,Status,Image URL',
    );
    for (final item in items) {
      final tempsText = item.hasTemperatures
          ? item.temperatures
              .map((t) => '$t: ${item.priceForTemp(t).toStringAsFixed(2)}')
              .join(' | ')
          : 'Standard';
      final addOnsText = item.hasAddOns
          ? item.addOns
              .map((a) => '$a: +${item.priceForAddOn(a).toStringAsFixed(2)}')
              .join(' | ')
          : '';
      final stockInfo = stockById[item.id];
      buffer.writeln([
        _csvCell(item.id),
        _csvCell(item.name),
        _csvCell(item.category),
        _csvCell(item.price.toStringAsFixed(2)),
        _csvCell(tempsText),
        _csvCell(addOnsText),
        _csvCell('${item.recipe.length}'),
        _csvCell(stockInfo?.csvStatus ?? 'No Recipe'),
        _csvCell(stockInfo?.warningNames.join(' | ') ?? ''),
        _csvCell(item.isAvailable ? 'Available' : 'Sold Out'),
        _csvCell(item.imageUrl),
      ].join(','));
    }

    final csv = buffer.toString();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.download_rounded, color: CafeColors.espresso),
            const SizedBox(width: 8),
            Expanded(child: Text('Export Menu (${items.length} items)')),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'CSV preview ready to copy into Excel or Google Sheets:',
                style: TextStyle(fontSize: 13, color: CafeColors.textMuted),
              ),
              const SizedBox(height: 10),
              Container(
                constraints: const BoxConstraints(maxHeight: 240),
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CafeColors.cream,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: CafeColors.border),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    csv,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: CafeColors.espresso,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: CafeColors.espresso),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: csv));
              Navigator.pop(ctx);
              _showSnack('Copied ${items.length} menu rows as CSV.');
            },
            icon: const Icon(Icons.copy_rounded, size: 17),
            label: const Text('Copy CSV'),
          ),
        ],
      ),
    );
  }

  Future<void> _openFilterDialog(List<String> categories) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Filter by Category'),
        children: [
          for (final cat in ['All', ...categories])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, cat),
              child: Row(
                children: [
                  Icon(
                    _categoryFilter == cat
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 18,
                    color: _categoryFilter == cat
                        ? CafeColors.espresso
                        : CafeColors.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    cat == 'All' ? 'All Categories' : cat,
                    style: TextStyle(
                      fontWeight: _categoryFilter == cat
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color: CafeColors.espresso,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null && mounted) {
      setState(() => _categoryFilter = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<_JsonMap>>(
      stream: _rawMaterialsStream,
      builder: (context, rawSnap) {
        final rawMaterials = rawSnap.hasData
            ? (rawSnap.data!.docs
                .map(_RawMaterialOption.fromFirestore)
                .toList()
              ..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              ))
            : const <_RawMaterialOption>[];

        final rawMap = <String, _RawMaterialOption>{
          for (final m in rawMaterials) m.id: m,
        };
        final lowRawCount = rawMaterials.where((m) => m.isLowStock).length;

        return StreamBuilder<QuerySnapshot<_JsonMap>>(
          stream: _menuStream,
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Error loading menu: ${snap.error}'),
                ),
              );
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }

            final allItems = snap.data!.docs
                .map(_MenuItemDoc.fromFirestore)
                .toList()
              ..sort((a, b) {
                final catCmp = a.category
                    .toLowerCase()
                    .compareTo(b.category.toLowerCase());
                if (catCmp != 0) return catCmp;
                return a.name.toLowerCase().compareTo(b.name.toLowerCase());
              });

            final stockById = <String, _RecipeStockInfo>{
              for (final item in allItems)
                item.id: _RecipeStockInfo.evaluate(item, rawMap),
            };

            final categoriesSet = <String>{..._kMenuCategories};
            for (final item in allItems) {
              categoriesSet.add(item.category);
            }
            final categoriesList = categoriesSet.toList();

            // KPI calculations (live from menuItems + rawMaterials)
            final totalCount = allItems.length;
            final availCount = allItems.where((m) => m.isAvailable).length;
            final soldOutCount = totalCount - availCount;
            final activeCategories = allItems.map((m) => m.category).toSet();
            final availPct =
                totalCount == 0 ? 0 : ((availCount / totalCount) * 100).round();
            final soldPct = totalCount == 0
                ? 0
                : ((soldOutCount / totalCount) * 100).round();

            final outRecipeCount =
                stockById.values.where((s) => s.isOut).length;
            final lowOnlyRecipeCount =
                stockById.values.where((s) => !s.isOut && s.isLow).length;
            final missingOnlyCount = stockById.values
                .where((s) => !s.isOut && !s.isLow && s.hasMissing)
                .length;
            final warningRecipeCount =
                outRecipeCount + lowOnlyRecipeCount + missingOnlyCount;

            double sumMinPrices = 0;
            for (final item in allItems) {
              sumMinPrices += item.minPrice;
            }
            final avgPrice = totalCount == 0 ? 0.0 : sumMinPrices / totalCount;

            // Filtering
            final q = _searchQuery.trim().toLowerCase();
            final filtered = allItems.where((item) {
              final stock = stockById[item.id]!;
              final matchQuery = q.isEmpty ||
                  item.name.toLowerCase().contains(q) ||
                  item.category.toLowerCase().contains(q) ||
                  item.id.toLowerCase().contains(q) ||
                  stock.warningNames.any((n) => n.toLowerCase().contains(q));

              final matchCategory =
                  _categoryFilter == 'All' || item.category == _categoryFilter;

              bool matchTab = true;
              switch (_selectedTab) {
                case 'Available':
                  matchTab = item.isAvailable;
                  break;
                case 'Low Stock':
                  matchTab = stock.hasWarning;
                  break;
                case 'Sold Out':
                  matchTab = !item.isAvailable;
                  break;
                case 'With Add-Ons':
                  matchTab = item.hasAddOns;
                  break;
              }
              return matchQuery && matchCategory && matchTab;
            }).toList();

            final selectedItems =
                allItems.where((m) => _selectedIds.contains(m.id)).toList();

            final filteredIds = filtered.map((e) => e.id).toSet();
            final selectedInFilteredCount =
                filteredIds.where(_selectedIds.contains).length;
            final bool? headerCheckValue = filtered.isEmpty
                ? false
                : (selectedInFilteredCount == 0
                    ? false
                    : (selectedInFilteredCount == filtered.length
                        ? true
                        : null));

            final String lowCardSubtitle;
            final Color lowCardColor;
            if (warningRecipeCount == 0) {
              lowCardSubtitle = 'All recipes healthy';
              lowCardColor = CafeColors.paid;
            } else if (outRecipeCount > 0) {
              lowCardSubtitle =
                  '$outRecipeCount out · ${lowOnlyRecipeCount + missingOnlyCount} low';
              lowCardColor = CafeColors.danger;
            } else {
              lowCardSubtitle = lowOnlyRecipeCount > 0
                  ? '$lowOnlyRecipeCount low ingredient${lowOnlyRecipeCount == 1 ? '' : 's'}'
                  : '$missingOnlyCount missing ref${missingOnlyCount == 1 ? '' : 's'}';
              lowCardColor = CafeColors.pending;
            }

            return Stack(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1180),
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        16,
                        16,
                        selectedItems.isNotEmpty ? 96 : 24,
                      ),
                      children: [
                        // --- 1. Header Row (pinned right-side actions) ---
                        _buildHeader(
                          allItems: allItems,
                          filtered: filtered,
                          stockById: stockById,
                          rawMaterials: rawMaterials,
                          warningRecipeCount: warningRecipeCount,
                          outRecipeCount: outRecipeCount,
                        ),
                        const SizedBox(height: 16),

                        // --- 2. 4-Card KPI Strip ---
                        _KpiRow(
                          cards: [
                            _KpiCardData(
                              label: 'TOTAL ITEMS',
                              value: '$totalCount',
                              icon: Icons.restaurant_menu_rounded,
                              accentText: 'Avg ${_formatRM(avgPrice)}',
                              accentColor: CafeColors.roast,
                              trailingNote:
                                  '${activeCategories.length} categories',
                              onTap: () =>
                                  setState(() => _selectedTab = 'All'),
                            ),
                            _KpiCardData(
                              label: 'AVAILABLE',
                              value: '$availCount',
                              icon: Icons.check_circle_outline_rounded,
                              accentText: '↑ $availPct%',
                              accentColor: CafeColors.paid,
                              trailingNote: 'Active now',
                              onTap: () =>
                                  setState(() => _selectedTab = 'Available'),
                            ),
                            _KpiCardData(
                              label: 'LOW RECIPE STOCK',
                              value: '$warningRecipeCount',
                              icon: Icons.warning_amber_rounded,
                              accentText: lowCardSubtitle,
                              accentColor: lowCardColor,
                              trailingNote: '$lowRawCount raw low',
                              onTap: () =>
                                  setState(() => _selectedTab = 'Low Stock'),
                            ),
                            _KpiCardData(
                              label: 'SOLD OUT',
                              value: '$soldOutCount',
                              icon: Icons.pause_circle_outline_rounded,
                              accentText: soldOutCount > 0
                                  ? '↓ $soldPct%'
                                  : '0 paused',
                              accentColor: soldOutCount > 0
                                  ? CafeColors.danger
                                  : CafeColors.textMuted,
                              trailingNote: 'Unavailable',
                              onTap: () =>
                                  setState(() => _selectedTab = 'Sold Out'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // --- 3. Toolbar Row ---
                        _buildToolbar(categoriesList, warningRecipeCount),
                        const SizedBox(height: 12),

                        // --- 4. Data Table or Grid View ---
                        if (allItems.isEmpty)
                          _EmptyMenuCard(
                            title: 'No menu items yet',
                            subtitle:
                                'Add your first drink or dish with pricing, temperature options, and recipe.',
                            actionLabel: 'Add menu item',
                            onAction: () =>
                                _openItemDialog(rawMaterials: rawMaterials),
                          )
                        else if (filtered.isEmpty)
                          _EmptyMenuCard(
                            title: _selectedTab == 'Low Stock'
                                ? 'No low recipe stock items'
                                : 'No items match your filters',
                            subtitle: _selectedTab == 'Low Stock'
                                ? 'All linked recipe ingredients are currently above their low-stock threshold.'
                                : 'Try clearing your search, category filter, or status tab.',
                            actionLabel: _selectedTab == 'Low Stock'
                                ? 'View all items'
                                : 'Clear filters',
                            onAction: () {
                              _searchCtrl.clear();
                              setState(() {
                                _searchQuery = '';
                                _categoryFilter = 'All';
                                _selectedTab = 'All';
                              });
                            },
                          )
                        else if (_isGridView)
                          _buildGridView(filtered, stockById, rawMaterials)
                        else
                          _buildTableView(
                            filtered: filtered,
                            stockById: stockById,
                            headerCheckValue: headerCheckValue,
                            rawMaterials: rawMaterials,
                          ),
                      ],
                    ),
                  ),
                ),

                // --- 5. Floating Bulk Selection Action Bar ---
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 18,
                  child: IgnorePointer(
                    ignoring: selectedItems.isEmpty,
                    child: AnimatedSlide(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      offset: selectedItems.isEmpty
                          ? const Offset(0, 1.4)
                          : Offset.zero,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        opacity: selectedItems.isEmpty ? 0 : 1,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: _BulkActionBar(
                            selectedCount: selectedItems.length,
                            onExport: () =>
                                _showExportDialog(selectedItems, stockById),
                            onEditSingle: selectedItems.length == 1
                                ? () => _openItemDialog(
                                      initialItem: selectedItems.first,
                                      rawMaterials: rawMaterials,
                                    )
                                : null,
                            onMarkAvailable: () =>
                                _bulkSetAvailability(selectedItems, true),
                            onMarkSoldOut: () =>
                                _bulkSetAvailability(selectedItems, false),
                            onDelete: () => _deleteItems(selectedItems),
                            onClear: () =>
                                setState(() => _selectedIds.clear()),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildHeader({
    required List<_MenuItemDoc> allItems,
    required List<_MenuItemDoc> filtered,
    required Map<String, _RecipeStockInfo> stockById,
    required List<_RawMaterialOption> rawMaterials,
    required int warningRecipeCount,
    required int outRecipeCount,
  }) {
    const titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Menu',
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.4,
            color: CafeColors.espresso,
          ),
        ),
        SizedBox(height: 2),
        Text(
          'Manage menu items, pricing, options, and recipe stock alerts',
          style: TextStyle(
            fontSize: 13,
            color: CafeColors.textMuted,
          ),
        ),
      ],
    );

    final lowStockPill = _LowRecipeHeaderPill(
      warningCount: warningRecipeCount,
      outCount: outRecipeCount,
      isActive: _selectedTab == 'Low Stock',
      onTap: () {
        setState(() {
          _selectedTab = _selectedTab == 'Low Stock' ? 'All' : 'Low Stock';
        });
      },
    );

    final exportButton = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: CafeColors.espresso,
        side: const BorderSide(color: CafeColors.border),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      onPressed: () => _showExportDialog(
        filtered.isEmpty ? allItems : filtered,
        stockById,
      ),
      icon: const Icon(Icons.download_rounded, size: 18),
      label: const Text(
        'Export',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
    );

    final addButton = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: CafeColors.espresso,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      onPressed: () => _openItemDialog(rawMaterials: rawMaterials),
      icon: const Icon(Icons.add_rounded, size: 19),
      label: const Text(
        'Add menu item',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 780) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Expanded(child: titleBlock),
              const SizedBox(width: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  lowStockPill,
                  const SizedBox(width: 8),
                  exportButton,
                  const SizedBox(width: 8),
                  addButton,
                ],
              ),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            titleBlock,
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                lowStockPill,
                exportButton,
                addButton,
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildToolbar(List<String> categories, int warningRecipeCount) {
    final filterActive = _categoryFilter != 'All';

    final leftControls = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 265,
          height: 40,
          child: TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _searchQuery = v),
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Search item, ID, or low ingredient',
              hintStyle: const TextStyle(
                fontSize: 13,
                color: CafeColors.textMuted,
              ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 0),
              prefixIcon: const Icon(
                Icons.search_rounded,
                size: 19,
                color: CafeColors.textMuted,
              ),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: CafeColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(
                  color: CafeColors.espresso,
                  width: 1.4,
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              backgroundColor:
                  filterActive ? CafeColors.latte : Colors.white,
              foregroundColor: CafeColors.espresso,
              side: BorderSide(
                color: filterActive ? CafeColors.roast : CafeColors.border,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => _openFilterDialog(categories),
            icon: const Icon(Icons.filter_list_rounded, size: 17),
            label: Text(
              filterActive ? _categoryFilter : 'Filter',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        Container(
          height: 40,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: CafeColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ViewModeButton(
                icon: Icons.grid_view_rounded,
                active: _isGridView,
                tooltip: 'Grid view',
                onTap: () => setState(() => _isGridView = true),
              ),
              _ViewModeButton(
                icon: Icons.format_list_bulleted_rounded,
                active: !_isGridView,
                tooltip: 'List view',
                onTap: () => setState(() => _isGridView = false),
              ),
            ],
          ),
        ),
      ],
    );

    final statusTabs = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: CafeColors.latte.withAlpha(115),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: CafeColors.border),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: _kStatusTabs.map((tab) {
            final active = _selectedTab == tab;
            final label = (tab == 'Low Stock' && warningRecipeCount > 0)
                ? 'Low Stock ($warningRecipeCount)'
                : tab;
            final isWarningTab =
                tab == 'Low Stock' && warningRecipeCount > 0;

            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _selectedTab = tab),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: CafeColors.espresso.withAlpha(16),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active
                        ? (isWarningTab
                            ? CafeColors.pending
                            : CafeColors.espresso)
                        : (isWarningTab
                            ? CafeColors.pending
                            : CafeColors.textMuted),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900) {
          return Row(
            children: [
              Expanded(child: leftControls),
              const SizedBox(width: 12),
              statusTabs,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            leftControls,
            const SizedBox(height: 10),
            statusTabs,
          ],
        );
      },
    );
  }

  Widget _buildTableView({
    required List<_MenuItemDoc> filtered,
    required Map<String, _RecipeStockInfo> stockById,
    required bool? headerCheckValue,
    required List<_RawMaterialOption> rawMaterials,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CafeColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tableWidth = math.max(constraints.maxWidth, 940.0);

          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: Column(
                children: [
                  // --- Table Header ---
                  Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: const BoxDecoration(
                      color: CafeColors.cream,
                      border: Border(
                        bottom: BorderSide(color: CafeColors.border),
                      ),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 40,
                          child: Checkbox(
                            tristate: true,
                            value: headerCheckValue,
                            activeColor: CafeColors.espresso,
                            side: const BorderSide(
                              color: CafeColors.border,
                              width: 1.5,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(5),
                            ),
                            onChanged: (_) {
                              setState(() {
                                if (headerCheckValue == true) {
                                  for (final item in filtered) {
                                    _selectedIds.remove(item.id);
                                  }
                                } else {
                                  for (final item in filtered) {
                                    _selectedIds.add(item.id);
                                  }
                                }
                              });
                            },
                          ),
                        ),
                        const Expanded(
                          flex: 27,
                          child: Text(
                            'Menu Item',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: CafeColors.textMuted,
                            ),
                          ),
                        ),
                        const Expanded(
                          flex: 17,
                          child: Text(
                            'ID & Options',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: CafeColors.textMuted,
                            ),
                          ),
                        ),
                        const Expanded(
                          flex: 20,
                          child: Text(
                            'Price',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: CafeColors.textMuted,
                            ),
                          ),
                        ),
                        const Expanded(
                          flex: 21,
                          child: Text(
                            'Recipe Stock',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: CafeColors.textMuted,
                            ),
                          ),
                        ),
                        const Expanded(
                          flex: 15,
                          child: Text(
                            'Status',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: CafeColors.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 40),
                      ],
                    ),
                  ),

                  // --- Table Rows ---
                  for (int i = 0; i < filtered.length; i++)
                    _buildTableRow(
                      item: filtered[i],
                      stockInfo: stockById[filtered[i].id]!,
                      isLast: i == filtered.length - 1,
                      rawMaterials: rawMaterials,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTableRow({
    required _MenuItemDoc item,
    required _RecipeStockInfo stockInfo,
    required bool isLast,
    required List<_RawMaterialOption> rawMaterials,
  }) {
    final isSelected = _selectedIds.contains(item.id);
    final Color recipeColor = stockInfo.isOut
        ? CafeColors.danger
        : (stockInfo.isLow || stockInfo.hasMissing
            ? CafeColors.pending
            : (stockInfo.hasRecipe
                ? CafeColors.espresso
                : CafeColors.textMuted));

    return Material(
      color: isSelected
          ? CafeColors.latte.withAlpha(78)
          : (stockInfo.isOut
              ? CafeColors.danger.withAlpha(8)
              : Colors.white),
      child: InkWell(
        onTap: () => _openItemDialog(
          initialItem: item,
          rawMaterials: rawMaterials,
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: 74),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            border: isLast
                ? null
                : const Border(
                    bottom: BorderSide(color: CafeColors.border, width: 0.8),
                  ),
          ),
          child: Row(
            children: [
              // Checkbox
              SizedBox(
                width: 40,
                child: Checkbox(
                  value: isSelected,
                  activeColor: CafeColors.espresso,
                  side: const BorderSide(
                    color: CafeColors.border,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                  onChanged: (checked) {
                    setState(() {
                      if (checked == true) {
                        _selectedIds.add(item.id);
                      } else {
                        _selectedIds.remove(item.id);
                      }
                    });
                  },
                ),
              ),

              // Menu Item (Thumbnail + Name + Category)
              Expanded(
                flex: 27,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    children: [
                      _MenuThumb(
                        imageUrl: item.imageUrl,
                        size: 42,
                        borderRadius: 10,
                        enablePreview: true,
                        previewTitle: item.name,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: CafeColors.espresso,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: CafeColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ID & Options / Created Date
              Expanded(
                flex: 17,
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: item.id));
                          _showSnack('Copied ID: ${item.id}');
                        },
                        child: Text(
                          _formatShortId(item.id),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: CafeColors.espresso,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.createdAt != null
                            ? _formatDate(item.createdAt)
                            : item.optionsSummary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: CafeColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Price + Breakdown
              Expanded(
                flex: 20,
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.priceRangeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: CafeColors.espresso,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.priceBreakdownLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: CafeColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Recipe Stock (tap to inspect ingredient levels)
              Expanded(
                flex: 21,
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: stockInfo.hasRecipe
                        ? () => _openRecipeStockDialog(
                              item: item,
                              stockInfo: stockInfo,
                              rawMaterials: rawMaterials,
                            )
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (stockInfo.hasWarning) ...[
                              Icon(
                                stockInfo.isOut
                                    ? Icons.error_outline_rounded
                                    : Icons.warning_amber_rounded,
                                size: 14,
                                color: recipeColor,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                stockInfo.primaryLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: stockInfo.hasWarning
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                  color: recipeColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          stockInfo.secondaryLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: stockInfo.hasWarning
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: stockInfo.hasWarning
                                ? recipeColor
                                : CafeColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Status Pill + optional Recipe Stock warning pill
              Expanded(
                flex: 15,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _StatusBadge(
                      label: item.isAvailable ? 'Available' : 'Sold Out',
                      color:
                          item.isAvailable ? CafeColors.paid : CafeColors.danger,
                      tooltip: 'Tap to toggle status',
                      onTap: () => _toggleAvailability(item),
                    ),
                    if (stockInfo.hasWarning) ...[
                      const SizedBox(height: 5),
                      _StatusBadge(
                        label: stockInfo.badgeLabel,
                        color: stockInfo.isOut
                            ? CafeColors.danger
                            : CafeColors.pending,
                        compact: true,
                        tooltip: 'Tap to check recipe ingredients',
                        onTap: () => _openRecipeStockDialog(
                          item: item,
                          stockInfo: stockInfo,
                          rawMaterials: rawMaterials,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Row Actions
              SizedBox(
                width: 40,
                child: PopupMenuButton<String>(
                  tooltip: 'Item actions',
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    size: 19,
                    color: CafeColors.textMuted,
                  ),
                  onSelected: (action) {
                    switch (action) {
                      case 'edit':
                        _openItemDialog(
                          initialItem: item,
                          rawMaterials: rawMaterials,
                        );
                        break;
                      case 'stock':
                        _openRecipeStockDialog(
                          item: item,
                          stockInfo: stockInfo,
                          rawMaterials: rawMaterials,
                        );
                        break;
                      case 'toggle':
                        _toggleAvailability(item);
                        break;
                      case 'duplicate':
                        _duplicateItem(item);
                        break;
                      case 'copy':
                        Clipboard.setData(ClipboardData(text: item.id));
                        _showSnack('Copied ID: ${item.id}');
                        break;
                      case 'delete':
                        _deleteItems([item]);
                        break;
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Edit item'),
                    ),
                    if (stockInfo.hasRecipe)
                      const PopupMenuItem(
                        value: 'stock',
                        child: Text('Check recipe stock'),
                      ),
                    PopupMenuItem(
                      value: 'toggle',
                      child: Text(
                        item.isAvailable ? 'Mark Sold Out' : 'Mark Available',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'duplicate',
                      child: Text('Duplicate'),
                    ),
                    const PopupMenuItem(
                      value: 'copy',
                      child: Text('Copy full ID'),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        'Delete',
                        style: TextStyle(color: CafeColors.danger),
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

  Widget _buildGridView(
    List<_MenuItemDoc> filtered,
    Map<String, _RecipeStockInfo> stockById,
    List<_RawMaterialOption> rawMaterials,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 920
            ? 3
            : (constraints.maxWidth >= 600 ? 2 : 1);
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: 196,
          ),
          itemCount: filtered.length,
          itemBuilder: (_, idx) {
            final item = filtered[idx];
            final stockInfo = stockById[item.id]!;
            final isSelected = _selectedIds.contains(item.id);
            final Color stockColor = stockInfo.isOut
                ? CafeColors.danger
                : (stockInfo.hasWarning
                    ? CafeColors.pending
                    : CafeColors.textMuted);

            return Material(
              color: isSelected
                  ? CafeColors.latte.withAlpha(78)
                  : Colors.white,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _openItemDialog(
                  initialItem: item,
                  rawMaterials: rawMaterials,
                ),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? CafeColors.espresso
                          : (stockInfo.isOut
                              ? CafeColors.danger.withAlpha(110)
                              : (stockInfo.hasWarning
                                  ? CafeColors.pending.withAlpha(110)
                                  : CafeColors.border)),
                      width: isSelected ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _MenuThumb(
                            imageUrl: item.imageUrl,
                            size: 56,
                            borderRadius: 12,
                            enablePreview: true,
                            previewTitle: item.name,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: CafeColors.espresso,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${item.category} · ${_formatShortId(item.id)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: CafeColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Checkbox(
                            value: isSelected,
                            activeColor: CafeColors.espresso,
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(5),
                            ),
                            onChanged: (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selectedIds.add(item.id);
                                } else {
                                  _selectedIds.remove(item.id);
                                }
                              });
                            },
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        item.priceBreakdownLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: CafeColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      InkWell(
                        onTap: stockInfo.hasRecipe
                            ? () => _openRecipeStockDialog(
                                  item: item,
                                  stockInfo: stockInfo,
                                  rawMaterials: rawMaterials,
                                )
                            : null,
                        child: Text(
                          stockInfo.hasRecipe
                              ? '${stockInfo.primaryLine} · ${stockInfo.secondaryLine}'
                              : 'No recipe linked',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: stockInfo.hasWarning
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: stockColor,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.priceRangeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: CafeColors.roast,
                              ),
                            ),
                          ),
                          if (stockInfo.hasWarning) ...[
                            _StatusBadge(
                              label: stockInfo.badgeLabel,
                              color: stockInfo.isOut
                                  ? CafeColors.danger
                                  : CafeColors.pending,
                              compact: true,
                              tooltip: 'Tap to inspect recipe ingredients',
                              onTap: () => _openRecipeStockDialog(
                                item: item,
                                stockInfo: stockInfo,
                                rawMaterials: rawMaterials,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          _StatusBadge(
                            label: item.isAvailable ? 'Available' : 'Sold Out',
                            color: item.isAvailable
                                ? CafeColors.paid
                                : CafeColors.danger,
                            tooltip: 'Tap to toggle status',
                            onTap: () => _toggleAvailability(item),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _MenuThumb extends StatefulWidget {
  final String imageUrl;
  final double size;
  final double borderRadius;
  final BoxFit fit;
  final bool enablePreview;
  final String? previewTitle;

  const _MenuThumb({
    required this.imageUrl,
    required this.size,
    required this.borderRadius,
    this.fit = BoxFit.cover,
    this.enablePreview = false,
    this.previewTitle,
  });

  @override
  State<_MenuThumb> createState() => _MenuThumbState();
}

class _MenuThumbState extends State<_MenuThumb> {
  Uint8List? _memoryBytes;
  bool _isBase64Source = false;

  @override
  void initState() {
    super.initState();
    _syncImageSource();
  }

  @override
  void didUpdateWidget(covariant _MenuThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _syncImageSource();
    }
  }

  void _syncImageSource() {
    _memoryBytes = null;
    _isBase64Source = false;

    final trimmed = widget.imageUrl.trim();
    if (trimmed.isEmpty) return;

    final lower = trimmed.toLowerCase();
    // 1. Data URI (e.g., data:image/jpeg;base64,...)
    if (lower.startsWith('data:image')) {
      _isBase64Source = true;
      final commaIndex = trimmed.indexOf(',');
      if (commaIndex != -1 && commaIndex + 1 < trimmed.length) {
        final rawBase64 =
            trimmed.substring(commaIndex + 1).replaceAll(RegExp(r'\s+'), '');
        try {
          _memoryBytes = base64Decode(rawBase64);
        } catch (e) {
          debugPrint('Invalid base64 data URI: $e');
        }
      }
      return;
    }

    // 2. Raw base64 string without data: header
    final looksLikeRawBase64 = trimmed.length > 80 &&
        !lower.startsWith('http://') &&
        !lower.startsWith('https://') &&
        !lower.startsWith('//') &&
        !lower.startsWith('assets/') &&
        !lower.startsWith('/assets/') &&
        (trimmed.startsWith('/9j/') ||
            trimmed.startsWith('iVBOR') ||
            trimmed.startsWith('R0lGOD') ||
            trimmed.startsWith('UklGR'));
    if (looksLikeRawBase64) {
      _isBase64Source = true;
      try {
        _memoryBytes = base64Decode(trimmed.replaceAll(RegExp(r'\s+'), ''));
      } catch (e) {
        debugPrint('Invalid raw base64 image: $e');
      }
    }
  }

  Widget _placeholder() => Container(
        width: widget.size,
        height: widget.size,
        color: CafeColors.latte,
        alignment: Alignment.center,
        child: Icon(
          Icons.local_cafe_rounded,
          size: math.min(widget.size * 0.46, 72.0),
          color: CafeColors.roast,
        ),
      );

  Future<void> _openPreview(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 520),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.previewTitle ?? 'Image Preview',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: CafeColors.espresso,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: CafeColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      color: CafeColors.cream,
                      child: InteractiveViewer(
                        minScale: 1,
                        maxScale: 4,
                        child: _MenuThumb(
                          imageUrl: widget.imageUrl,
                          size: 360,
                          borderRadius: 12,
                          fit: BoxFit.contain,
                          enablePreview: false,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = widget.imageUrl.trim();
    final lower = trimmed.toLowerCase();
    Widget child;

    if (trimmed.isEmpty) {
      child = _placeholder();
    } else if (_isBase64Source) {
      final bytes = _memoryBytes;
      child = bytes == null
          ? _placeholder()
          : Image.memory(
              bytes,
              width: widget.size,
              height: widget.size,
              fit: widget.fit,
              gaplessPlayback: true,
              errorBuilder: (_, error, __) {
                debugPrint('Image.memory failed: $error');
                return _placeholder();
              },
            );
    } else if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        trimmed.startsWith('//')) {
      final url = trimmed.startsWith('//') ? 'https:$trimmed' : trimmed;
      child = Image.network(
        url,
        width: widget.size,
        height: widget.size,
        fit: widget.fit,
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        errorBuilder: (_, error, __) {
          debugPrint('Image.network failed ($url): $error');
          return _placeholder();
        },
        loadingBuilder: (_, widgetChild, progress) =>
            progress == null ? widgetChild : _placeholder(),
      );
    } else {
      final cleanPath =
          trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
      child = Image.asset(
        cleanPath,
        width: widget.size,
        height: widget.size,
        fit: widget.fit,
        errorBuilder: (_, error, __) {
          if (!cleanPath.startsWith('assets/')) {
            final prefixed = 'assets/$cleanPath';
            return Image.asset(
              prefixed,
              width: widget.size,
              height: widget.size,
              fit: widget.fit,
              errorBuilder: (_, err2, __) {
                debugPrint(
                  'Image.asset failed ($cleanPath / $prefixed): $err2',
                );
                return _placeholder();
              },
            );
          }
          debugPrint('Image.asset failed ($cleanPath): $error');
          return _placeholder();
        },
      );
    }

    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: child,
      ),
    );

    if (!widget.enablePreview || trimmed.isEmpty) {
      return clipped;
    }

    return Tooltip(
      message: 'Tap to preview image',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => _openPreview(context),
          child: clipped,
        ),
      ),
    );
  }
}

class _LowRecipeHeaderPill extends StatelessWidget {
  final int warningCount;
  final int outCount;
  final bool isActive;
  final VoidCallback onTap;

  const _LowRecipeHeaderPill({
    required this.warningCount,
    required this.outCount,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color color = warningCount == 0
        ? CafeColors.paid
        : (outCount > 0 ? CafeColors.danger : CafeColors.pending);
    final IconData icon = warningCount == 0
        ? Icons.check_circle_outline_rounded
        : (outCount > 0
            ? Icons.error_outline_rounded
            : Icons.warning_amber_rounded);
    final String label = warningCount == 0
        ? 'Recipe Stock OK'
        : '$warningCount Low Recipe Stock';

    return Tooltip(
      message: isActive
          ? 'Showing low recipe stock items (tap to show all)'
          : 'Filter items with low or out-of-stock recipe ingredients',
      child: Material(
        color: isActive ? color : color.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isActive ? color : color.withAlpha(95),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: isActive ? Colors.white : color,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: isActive ? Colors.white : color,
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

class _RecipeStockDetailDialog extends StatelessWidget {
  final _MenuItemDoc item;
  final _RecipeStockInfo stockInfo;

  const _RecipeStockDetailDialog({
    required this.item,
    required this.stockInfo,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          _MenuThumb(
            imageUrl: item.imageUrl,
            size: 38,
            borderRadius: 8,
            enablePreview: true,
            previewTitle: item.name,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: CafeColors.espresso,
                  ),
                ),
                Text(
                  stockInfo.maxServings != null
                      ? 'Estimated: ~${stockInfo.maxServings} servings left'
                      : 'Recipe Ingredient Stock',
                  style: const TextStyle(
                    fontSize: 12,
                    color: CafeColors.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: stockInfo.ingredients.map((ing) {
              final m = ing.material;
              final Color c = ing.isMissing
                  ? CafeColors.pending
                  : (ing.isOut
                      ? CafeColors.danger
                      : (ing.isLow ? CafeColors.pending : CafeColors.paid));
              final String badge = ing.isMissing
                  ? 'Missing'
                  : (ing.isOut ? 'Out' : (ing.isLow ? 'Low' : 'OK'));

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CafeColors.cream,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (ing.isOut || ing.isLow || ing.isMissing)
                        ? c.withAlpha(110)
                        : CafeColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m?.name ??
                                'Deleted (${_formatShortId(ing.entry.rawMaterialId)})',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: CafeColors.espresso,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            m == null
                                ? 'Needs ${_formatQty(ing.entry.qtyPerServing)} per serving (removed from inventory)'
                                : 'Stock: ${_formatQty(m.currentStock)} ${m.unit} (low at ${_formatQty(m.lowStockThreshold)}) · Uses ${_formatQty(ing.entry.qtyPerServing)} ${m.unit}/serving',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: CafeColors.textMuted,
                            ),
                          ),
                          if (ing.servingsLeft != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Can make: ~${ing.servingsLeft} serving${ing.servingsLeft == 1 ? '' : 's'}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: c,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusBadge(
                      label: badge,
                      color: c,
                      compact: true,
                      onTap: () {},
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: CafeColors.espresso),
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.edit_outlined, size: 17),
          label: const Text('Edit Recipe'),
        ),
      ],
    );
  }
}

class _KpiCardData {
  final String label;
  final String value;
  final IconData icon;
  final String accentText;
  final Color accentColor;
  final String trailingNote;
  final VoidCallback onTap;

  const _KpiCardData({
    required this.label,
    required this.value,
    required this.icon,
    required this.accentText,
    required this.accentColor,
    required this.trailingNote,
    required this.onTap,
  });
}

class _KpiRow extends StatelessWidget {
  final List<_KpiCardData> cards;

  const _KpiRow({required this.cards});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 860) {
          return Row(
            children: [
              for (int i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: _KpiStatCard(data: cards[i])),
              ],
            ],
          );
        }
        final cardWidth = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: cards
              .map(
                (c) => SizedBox(
                  width: cardWidth < 155 ? constraints.maxWidth : cardWidth,
                  child: _KpiStatCard(data: c),
                ),
              )
              .toList(),
        );
      },
    );
  }
}

class _KpiStatCard extends StatelessWidget {
  final _KpiCardData data;

  const _KpiStatCard({required this.data});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: data.onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: CafeColors.border),
            boxShadow: [
              BoxShadow(
                color: CafeColors.espresso.withAlpha(8),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(data.icon, size: 16, color: CafeColors.roast),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      data.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: CafeColors.espresso,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.more_vert_rounded,
                    size: 16,
                    color: CafeColors.textMuted,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  data.value,
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                    color: CafeColors.espresso,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      data.accentText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: data.accentColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    data.trailingNote,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: CafeColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewModeButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  const _ViewModeButton({
    required this.icon,
    required this.active,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: active ? CafeColors.latte : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(
            icon,
            size: 18,
            color: active ? CafeColors.espresso : CafeColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final bool compact;
  final String? tooltip;
  final VoidCallback onTap;

  const _StatusBadge({
    required this.label,
    required this.color,
    this.compact = false,
    this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pill = InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: compact ? 3 : 5,
        ),
        decoration: BoxDecoration(
          color: color.withAlpha(28),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: compact ? 5 : 6,
              height: compact ? 5 : 6,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
            SizedBox(width: compact ? 4 : 6),
            Text(
              label,
              style: TextStyle(
                fontSize: compact ? 10.5 : 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );

    if (tooltip == null) return pill;
    return Tooltip(message: tooltip!, child: pill);
  }
}

class _BulkActionBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onExport;
  final VoidCallback? onEditSingle;
  final VoidCallback onMarkAvailable;
  final VoidCallback onMarkSoldOut;
  final VoidCallback onDelete;
  final VoidCallback onClear;

  const _BulkActionBar({
    required this.selectedCount,
    required this.onExport,
    this.onEditSingle,
    required this.onMarkAvailable,
    required this.onMarkSoldOut,
    required this.onDelete,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      elevation: 10,
      shadowColor: CafeColors.espresso.withAlpha(46),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: CafeColors.border),
        ),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                '$selectedCount Selected',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: CafeColors.espresso,
                ),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: CafeColors.espresso,
                backgroundColor: CafeColors.cream,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              onPressed: onExport,
              icon: const Icon(Icons.download_rounded, size: 17),
              label: const Text('Export'),
            ),
            if (onEditSingle != null)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: CafeColors.espresso,
                  backgroundColor: CafeColors.cream,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                onPressed: onEditSingle,
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('Edit Info'),
              )
            else
              PopupMenuButton<String>(
                tooltip: 'Set availability',
                onSelected: (val) {
                  if (val == 'available') {
                    onMarkAvailable();
                  } else {
                    onMarkSoldOut();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'available',
                    child: Text('Mark Available'),
                  ),
                  PopupMenuItem(
                    value: 'sold_out',
                    child: Text('Mark Sold Out'),
                  ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: CafeColors.cream,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.toggle_on_outlined,
                        size: 18,
                        color: CafeColors.espresso,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Set Status',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: CafeColors.espresso,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: CafeColors.danger,
                backgroundColor: CafeColors.danger.withAlpha(18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
              label: const Text('Delete'),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Clear selection',
              onPressed: onClear,
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: CafeColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyMenuCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _EmptyMenuCard({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CafeColors.border),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              color: CafeColors.latte,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.restaurant_menu_rounded,
              size: 36,
              color: CafeColors.roast,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: CafeColors.espresso,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: CafeColors.textMuted),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: CafeColors.espresso),
            onPressed: onAction,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _RecipeRowDraft {
  String rawMaterialId;
  final TextEditingController qtyCtrl;

  _RecipeRowDraft({
    required this.rawMaterialId,
    required this.qtyCtrl,
  });
}

class _MenuItemFormDialog extends StatefulWidget {
  final _MenuItemDoc? initialItem;
  final List<_RawMaterialOption> rawMaterials;
  final Future<void> Function(_JsonMap payload) onSubmit;

  const _MenuItemFormDialog({
    this.initialItem,
    required this.rawMaterials,
    required this.onSubmit,
  });

  @override
  State<_MenuItemFormDialog> createState() => _MenuItemFormDialogState();
}

class _MenuItemFormDialogState extends State<_MenuItemFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _imageCtrl;
  late final TextEditingController _basePriceCtrl;
  late final TextEditingController _hotPriceCtrl;
  late final TextEditingController _icePriceCtrl;

  late String _category;
  late bool _isAvailable;
  late bool _hasHot;
  late bool _hasIce;

  final Map<String, bool> _addOnEnabled = {};
  final Map<String, TextEditingController> _addOnPriceCtrls = {};
  late final List<String> _addOnNames;
  final List<_RecipeRowDraft> _recipeRows = [];

  bool _saving = false;
  String? _errorMsg;

  bool get _isEdit => widget.initialItem != null;

  @override
  void initState() {
    super.initState();
    final item = widget.initialItem;
    _nameCtrl = TextEditingController(text: item?.name ?? '');
    _imageCtrl = TextEditingController(text: item?.imageUrl ?? '');
    _category = item?.category ?? _kMenuCategories.first;
    _isAvailable = item?.isAvailable ?? true;

    _hasHot = item?.temperatures.contains('Hot') ?? false;
    _hasIce = item?.temperatures.contains('Ice') ?? false;

    _basePriceCtrl = TextEditingController(
      text: item != null ? _cleanDouble(item.price).toStringAsFixed(2) : '',
    );
    _hotPriceCtrl = TextEditingController(
      text: (item != null && _hasHot)
          ? _cleanDouble(item.priceForTemp('Hot')).toStringAsFixed(2)
          : '',
    );
    _icePriceCtrl = TextEditingController(
      text: (item != null && _hasIce)
          ? _cleanDouble(item.priceForTemp('Ice')).toStringAsFixed(2)
          : '',
    );

    final addOnSet = <String>{..._kDefaultAddOns};
    if (item != null) addOnSet.addAll(item.addOns);
    _addOnNames = addOnSet.toList();
    for (final a in _addOnNames) {
      final enabled = item?.addOns.contains(a) ?? false;
      _addOnEnabled[a] = enabled;
      final price = item != null && item.addOnPrices.containsKey(a)
          ? item.addOnPrices[a]!
          : 2.0;
      _addOnPriceCtrls[a] = TextEditingController(
        text: _cleanDouble(price).toStringAsFixed(2),
      );
    }

    if (item != null) {
      for (final r in item.recipe) {
        _recipeRows.add(
          _RecipeRowDraft(
            rawMaterialId: r.rawMaterialId,
            qtyCtrl: TextEditingController(text: _formatQty(r.qtyPerServing)),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _imageCtrl.dispose();
    _basePriceCtrl.dispose();
    _hotPriceCtrl.dispose();
    _icePriceCtrl.dispose();
    for (final ctrl in _addOnPriceCtrls.values) {
      ctrl.dispose();
    }
    for (final row in _recipeRows) {
      row.qtyCtrl.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final temperatures = <String>[];
    final tempPrices = <String, double>{};
    double mainPrice = 0;

    if (_hasHot || _hasIce) {
      if (_hasHot) {
        temperatures.add('Hot');
        tempPrices['Hot'] =
            _cleanDouble(double.parse(_hotPriceCtrl.text.trim()));
      }
      if (_hasIce) {
        temperatures.add('Ice');
        tempPrices['Ice'] =
            _cleanDouble(double.parse(_icePriceCtrl.text.trim()));
      }
      mainPrice = tempPrices.values.reduce(math.min);
    } else {
      mainPrice = _cleanDouble(double.parse(_basePriceCtrl.text.trim()));
    }

    final enabledAddOns = <String>[];
    final addOnPrices = <String, double>{};
    for (final a in _addOnNames) {
      if (_addOnEnabled[a] == true) {
        enabledAddOns.add(a);
        final parsed = double.tryParse(_addOnPriceCtrls[a]!.text.trim()) ?? 0;
        addOnPrices[a] = _cleanDouble(parsed);
      }
    }

    final seenMatIds = <String>{};
    final recipeList = <_JsonMap>[];
    for (final row in _recipeRows) {
      if (row.rawMaterialId.isEmpty) continue;
      if (!seenMatIds.add(row.rawMaterialId)) {
        setState(() {
          _errorMsg = 'Duplicate raw material selected in recipe.';
        });
        return;
      }
      final qty = double.tryParse(row.qtyCtrl.text.trim()) ?? 0;
      if (qty > 0) {
        recipeList.add({
          'rawMaterialId': row.rawMaterialId,
          'qtyPerServing': _cleanQty(qty),
        });
      }
    }

    final tempKey = widget.initialItem?.tempPricesKey ?? 'temperaturePrices';
    final addOnKey = widget.initialItem?.addOnPricesKey ?? 'addOnPrices';
    final imageKey = widget.initialItem?.imageFieldKey ?? 'imageUrl';
    final imageValue = _imageCtrl.text.trim();

    final _JsonMap payload = {
      'name': _nameCtrl.text.trim(),
      'category': _category,
      'price': mainPrice,
      'imageUrl': imageValue,
      if (imageKey != 'imageUrl') imageKey: imageValue,
      'isAvailable': _isAvailable,
      'temperatures': temperatures,
      tempKey: tempPrices,
      'addOns': enabledAddOns,
      addOnKey: addOnPrices,
      'recipe': recipeList,
    };

    setState(() {
      _saving = true;
      _errorMsg = null;
    });

    try {
      await widget.onSubmit(payload);
      if (mounted) Navigator.pop(context, _nameCtrl.text.trim());
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMsg = 'Save failed: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoryOptions = <String>{..._kMenuCategories, _category}.toList();

    return AlertDialog(
      title: Text(_isEdit ? 'Edit Menu Item' : 'Add Menu Item'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Preview + Name + Category
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _MenuThumb(
                      imageUrl: _imageCtrl.text.trim(),
                      size: 68,
                      borderRadius: 12,
                      enablePreview: true,
                      previewTitle: _nameCtrl.text.trim().isEmpty
                          ? 'Image Preview'
                          : _nameCtrl.text.trim(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        children: [
                          TextFormField(
                            controller: _nameCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Item Name',
                              hintText: 'e.g. Spanish Latte',
                            ),
                            validator: (v) => (v?.trim().isEmpty ?? true)
                                ? 'Enter an item name.'
                                : null,
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            value: _category,
                            decoration: const InputDecoration(
                              labelText: 'Category',
                            ),
                            items: categoryOptions
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _category = v);
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Image URL / asset / base64
                TextFormField(
                  controller: _imageCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Image URL, Asset Path, or Base64 (optional)',
                    hintText: 'https://... or assets/images/...',
                    prefixIcon: Icon(Icons.image_outlined),
                  ),
                ),
                const SizedBox(height: 12),

                // Availability Switch
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: CafeColors.cream,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: CafeColors.border),
                  ),
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    activeColor: CafeColors.paid,
                    title: Text(
                      _isAvailable ? 'Available' : 'Sold Out',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: CafeColors.espresso,
                      ),
                    ),
                    subtitle: const Text(
                      'Customers can only order available items.',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: _isAvailable,
                    onChanged: (v) => setState(() => _isAvailable = v),
                  ),
                ),
                const SizedBox(height: 16),

                // Temperatures & Pricing
                const Text(
                  'Serving Temperature & Pricing (RM)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: CafeColors.espresso,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('Hot'),
                      selected: _hasHot,
                      selectedColor: const Color(0xFFFFF3E6),
                      checkmarkColor: const Color(0xFF9A4A12),
                      onSelected: (v) => setState(() => _hasHot = v),
                    ),
                    FilterChip(
                      label: const Text('Ice'),
                      selected: _hasIce,
                      selectedColor: const Color(0xFFEEF6FC),
                      checkmarkColor: const Color(0xFF1F5F8B),
                      onSelected: (v) => setState(() => _hasIce = v),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_hasHot || _hasIce)
                  Row(
                    children: [
                      if (_hasHot)
                        Expanded(
                          child: TextFormField(
                            controller: _hotPriceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d*\.?\d*'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Hot Price (RM)',
                              hintText: '9.00',
                            ),
                            validator: (v) {
                              if (!_hasHot) return null;
                              final p = double.tryParse(v?.trim() ?? '');
                              if (p == null || p < 0) return 'Invalid price';
                              return null;
                            },
                          ),
                        ),
                      if (_hasHot && _hasIce) const SizedBox(width: 10),
                      if (_hasIce)
                        Expanded(
                          child: TextFormField(
                            controller: _icePriceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d*\.?\d*'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Ice Price (RM)',
                              hintText: '11.00',
                            ),
                            validator: (v) {
                              if (!_hasIce) return null;
                              final p = double.tryParse(v?.trim() ?? '');
                              if (p == null || p < 0) return 'Invalid price';
                              return null;
                            },
                          ),
                        ),
                    ],
                  )
                else
                  TextFormField(
                    controller: _basePriceCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Price (RM)',
                      hintText: '14.00',
                    ),
                    validator: (v) {
                      if (_hasHot || _hasIce) return null;
                      final p = double.tryParse(v?.trim() ?? '');
                      if (p == null || p < 0) return 'Enter a valid price.';
                      return null;
                    },
                  ),
                const SizedBox(height: 16),

                // Optional Add-Ons
                const Text(
                  'Optional Add-Ons',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: CafeColors.espresso,
                  ),
                ),
                const SizedBox(height: 6),
                for (final a in _addOnNames)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _addOnEnabled[a] ?? false,
                          activeColor: CafeColors.espresso,
                          onChanged: (v) =>
                              setState(() => _addOnEnabled[a] = v ?? false),
                        ),
                        Expanded(
                          child: Text(
                            a,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: CafeColors.espresso,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: TextFormField(
                            controller: _addOnPriceCtrls[a],
                            enabled: _addOnEnabled[a] ?? false,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d*\.?\d*'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              isDense: true,
                              labelText: '+RM',
                            ),
                            validator: (v) {
                              if (_addOnEnabled[a] != true) return null;
                              final p = double.tryParse(v?.trim() ?? '');
                              if (p == null || p < 0) return 'Invalid';
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),

                // Recipe (auto-deduct rawMaterials on order)
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Recipe Ingredients (optional)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: CafeColors.espresso,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: widget.rawMaterials.isEmpty
                          ? null
                          : () {
                              setState(() {
                                _recipeRows.add(
                                  _RecipeRowDraft(
                                    rawMaterialId:
                                        widget.rawMaterials.first.id,
                                    qtyCtrl: TextEditingController(text: '1'),
                                  ),
                                );
                              });
                            },
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('Add'),
                    ),
                  ],
                ),
                if (widget.rawMaterials.isEmpty)
                  const Text(
                    'Add ingredients in Inventory first to link stock deduction.',
                    style: TextStyle(
                      fontSize: 12,
                      color: CafeColors.textMuted,
                    ),
                  )
                else
                  for (int i = 0; i < _recipeRows.length; i++)
                    _buildRecipeRow(i),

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
              : Text(_isEdit ? 'Save Changes' : 'Add menu item'),
        ),
      ],
    );
  }

  Widget _buildRecipeRow(int index) {
    final row = _recipeRows[index];
    final knownIds = widget.rawMaterials.map((m) => m.id).toSet();
    final hasKnown = knownIds.contains(row.rawMaterialId);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              value: row.rawMaterialId,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Ingredient',
              ),
              items: [
                if (!hasKnown)
                  DropdownMenuItem(
                    value: row.rawMaterialId,
                    child: Text(
                      'Deleted (${_formatShortId(row.rawMaterialId)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ...widget.rawMaterials.map((m) {
                  final flag = m.isOutOfStock
                      ? ' · OUT'
                      : (m.isLowStock ? ' · LOW' : '');
                  return DropdownMenuItem(
                    value: m.id,
                    child: Text(
                      '${m.name} (${_formatQty(m.currentStock)} ${m.unit}$flag)',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: m.isOutOfStock
                            ? CafeColors.danger
                            : (m.isLowStock
                                ? CafeColors.pending
                                : CafeColors.espresso),
                        fontWeight: (m.isOutOfStock || m.isLowStock)
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  );
                }),
              ],
              onChanged: (v) {
                if (v != null) setState(() => row.rawMaterialId = v);
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextFormField(
              controller: row.qtyCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
              ],
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Qty/cup',
              ),
              validator: (v) {
                final q = double.tryParse(v?.trim() ?? '');
                if (q == null || q <= 0) return '> 0';
                return null;
              },
            ),
          ),
          IconButton(
            tooltip: 'Remove ingredient',
            onPressed: () {
              setState(() {
                final removed = _recipeRows.removeAt(index);
                removed.qtyCtrl.dispose();
              });
            },
            icon: const Icon(
              Icons.remove_circle_outline_rounded,
              color: CafeColors.danger,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }
}