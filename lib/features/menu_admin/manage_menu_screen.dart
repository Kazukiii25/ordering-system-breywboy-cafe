import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import '../../core/formatters.dart';
import '../../core/menu_image.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../models/menu_item.dart';

const List<String> kMenuCategories = [
  'Coffee',
  'Pasta',
  'Snacks',
  'Non Coffee',
  'Matcha Series',
];

bool _isTemperatureCategory(String category) {
  final normalized =
      category.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ');
  return normalized == 'coffee' || normalized == 'non coffee';
}

List<String> _parseTemperatures(Object? raw) {
  if (raw is! List) return const [];
  final result = <String>[];
  for (final entry in raw) {
    final value = entry.toString().trim().toLowerCase();
    if (value == 'hot' && !result.contains('Hot')) {
      result.add('Hot');
    } else if ((value == 'ice' || value == 'iced') && !result.contains('Ice')) {
      result.add('Ice');
    }
  }
  return result;
}

Map<String, double> _parseTemperaturePrices(
  Object? raw,
  List<String> temps,
  double fallbackPrice,
) {
  final result = <String, double>{};
  if (raw is Map) {
    raw.forEach((key, value) {
      final k = key.toString().trim().toLowerCase();
      final parsed = value is num
          ? value.toDouble()
          : double.tryParse(value?.toString() ?? '');
      if (parsed != null && parsed > 0) {
        if (k == 'hot') result['Hot'] = parsed;
        if (k == 'ice' || k == 'iced') result['Ice'] = parsed;
      }
    });
  }
  for (final temp in temps) {
    if (!result.containsKey(temp) && fallbackPrice > 0) {
      result[temp] = fallbackPrice;
    }
  }
  return result;
}

String _formatPriceSummary(
  double fallbackPrice,
  List<String> temps,
  Map<String, double> tempPrices,
) {
  final prices = <double>[];
  for (final t in temps) {
    final p = tempPrices[t];
    if (p != null && p > 0) prices.add(p);
  }
  if (prices.isEmpty) return formatRM(fallbackPrice);
  final minPrice = prices.reduce((a, b) => a < b ? a : b);
  final maxPrice = prices.reduce((a, b) => a > b ? a : b);
  if ((maxPrice - minPrice).abs() < 0.001) {
    return formatRM(minPrice);
  }
  return '${formatRM(minPrice)} – ${formatRM(maxPrice)}';
}

class ManageMenuScreen extends ConsumerStatefulWidget {
  const ManageMenuScreen({super.key});

  @override
  ConsumerState<ManageMenuScreen> createState() => _ManageMenuScreenState();
}

class _ManageMenuScreenState extends ConsumerState<ManageMenuScreen> {
  String _filterCategory = 'All';

  Future<void> _openEditor({
    MenuItem? existing,
    List<String> initialTemperatures = const [],
    Map<String, double> initialTemperaturePrices = const {},
  }) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _MenuEditorDialog(
        existing: existing,
        initialTemperatures: initialTemperatures,
        initialTemperaturePrices: initialTemperaturePrices,
      ),
    );
  }

  Future<void> _confirmDelete(MenuItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Menu Item'),
        content: Text('Remove "${item.name}" from the menu?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await FirebaseFirestore.instance
        .collection('menuItems')
        .doc(item.id)
        .delete();
  }

  @override
  Widget build(BuildContext context) {
    final menuAsync = ref.watch(menuItemsProvider);
    final filterOptions = ['All', ...kMenuCategories];

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('Add Menu Item'),
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: filterOptions.map((cat) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: _filterCategory == cat,
                    onSelected: (_) => setState(() => _filterCategory = cat),
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('menuItems')
                  .snapshots(),
              builder: (_, rawSnap) {
                final tempsById = <String, List<String>>{};
                final tempPricesById = <String, Map<String, double>>{};

                for (final doc in rawSnap.data?.docs ?? const []) {
                  final rawData = doc.data();
                  if (rawData is Map) {
                    final temps = _parseTemperatures(rawData['temperatures']);
                    final rawPrice = rawData['price'];
                    final fallbackPrice = rawPrice is num
                        ? rawPrice.toDouble()
                        : (double.tryParse(rawPrice?.toString() ?? '') ?? 0.0);
                    tempsById[doc.id] = temps;
                    tempPricesById[doc.id] = _parseTemperaturePrices(
                      rawData['temperaturePrices'],
                      temps,
                      fallbackPrice,
                    );
                  }
                }

                return menuAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Error: $e')),
                  data: (allItems) {
                    final items = _filterCategory == 'All'
                        ? allItems
                        : allItems
                            .where((i) => i.category == _filterCategory)
                            .toList();

                    if (items.isEmpty) {
                      return Center(
                        child: Text(
                          _filterCategory == 'All'
                              ? 'No menu items yet. Tap Add Menu Item.'
                              : 'No items in $_filterCategory yet.',
                        ),
                      );
                    }

                    return ListView.builder(
                      padding: const EdgeInsets.only(bottom: 88),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i];
                        final isDrink = _isTemperatureCategory(item.category);
                        final List<String> temps = isDrink
                            ? (tempsById[item.id] ?? [])
                            : [];
                        final Map<String, double> tempPrices = isDrink
                            ? (tempPricesById[item.id] ?? {})
                            : {};
                        final priceSummary = isDrink
                            ? _formatPriceSummary(item.price, temps, tempPrices)
                            : formatRM(item.price);

                        return Card(
                          margin: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: ListTile(
                            leading: MenuImage(
                              imageUrl: item.imageUrl,
                              width: 56,
                              height: 56,
                            ),
                            title: Text('${item.name} ($priceSummary)'),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    item.isAvailable
                                        ? item.category
                                        : '${item.category} • Out of Stock',
                                  ),
                                  for (final temp in temps)
                                    _TemperatureBadge(
                                      label: temp,
                                      price: tempPrices[temp] ?? item.price,
                                    ),
                                ],
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Switch(
                                  value: item.isAvailable,
                                  onChanged: (val) => FirebaseFirestore.instance
                                      .collection('menuItems')
                                      .doc(item.id)
                                      .update({'isAvailable': val}),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit),
                                  onPressed: () => _openEditor(
                                    existing: item,
                                    initialTemperatures: temps,
                                    initialTemperaturePrices: tempPrices,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete,
                                    color: Colors.red,
                                  ),
                                  onPressed: () => _confirmDelete(item),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TemperatureBadge extends StatelessWidget {
  final String label;
  final double price;

  const _TemperatureBadge({
    required this.label,
    required this.price,
  });

  @override
  Widget build(BuildContext context) {
    final isHot = label == 'Hot';
    final bg = isHot ? const Color(0xFFFFF3E6) : const Color(0xFFEEF6FC);
    final border = isHot ? const Color(0xFFE7BA8C) : const Color(0xFFA9CBE6);
    final fg = isHot ? const Color(0xFF9A4A12) : const Color(0xFF1F5F8B);
    final text = price > 0 ? '$label · ${formatRM(price)}' : label;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isHot ? Icons.local_fire_department_rounded : Icons.ac_unit_rounded,
            size: 12,
            color: fg,
          ),
          const SizedBox(width: 3),
          Text(
            text,
            style: TextStyle(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuEditorDialog extends StatefulWidget {
  final MenuItem? existing;
  final List<String> initialTemperatures;
  final Map<String, double> initialTemperaturePrices;

  const _MenuEditorDialog({
    this.existing,
    this.initialTemperatures = const [],
    this.initialTemperaturePrices = const {},
  });

  @override
  State<_MenuEditorDialog> createState() => _MenuEditorDialogState();
}

class _MenuEditorDialogState extends State<_MenuEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _hotPriceCtrl;
  late final TextEditingController _icePriceCtrl;

  late String _category;
  late String _imageUrl;
  late bool _hasHot;
  late bool _hasIce;

  String _imageInfo = '';
  bool _processingImage = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final existingImg = existing?.imageUrl ?? '';
    final isBase64 = existingImg.startsWith('data:image');

    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _priceCtrl = TextEditingController(
      text: existing != null ? existing.price.toStringAsFixed(2) : '',
    );

    final hotInitial = widget.initialTemperaturePrices['Hot'];
    final iceInitial = widget.initialTemperaturePrices['Ice'];
    _hotPriceCtrl = TextEditingController(
      text: (hotInitial != null && hotInitial > 0)
          ? hotInitial.toStringAsFixed(2)
          : (existing != null ? existing.price.toStringAsFixed(2) : ''),
    );
    _icePriceCtrl = TextEditingController(
      text: (iceInitial != null && iceInitial > 0)
          ? iceInitial.toStringAsFixed(2)
          : (existing != null ? existing.price.toStringAsFixed(2) : ''),
    );

    _category = (existing != null && kMenuCategories.contains(existing.category))
        ? existing.category
        : kMenuCategories.first;

    _imageUrl = existingImg;
    _imageInfo = existingImg.isEmpty
        ? ''
        : (isBase64 ? 'Uploaded photo attached' : 'Current photo attached');

    final normalizedTemps =
        widget.initialTemperatures.map((t) => t.trim().toLowerCase()).toSet();
    if (_isTemperatureCategory(_category) && normalizedTemps.isNotEmpty) {
      _hasHot = normalizedTemps.contains('hot');
      _hasIce =
          normalizedTemps.contains('ice') || normalizedTemps.contains('iced');
    } else {
      _hasHot = true;
      _hasIce = true;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _hotPriceCtrl.dispose();
    _icePriceCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final picker = ImagePicker();
    final XFile? file = await picker.pickImage(source: ImageSource.gallery);
    if (file == null) return;

    setState(() => _processingImage = true);
    await Future.delayed(Duration.zero);

    try {
      final rawBytes = await file.readAsBytes();
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw Exception('Unsupported format. Please choose a JPG or PNG image.');
      }

      // Shrink longest edge to max 400px so it stays well below Firestore's 1 MB doc limit
      final img.Image resized;
      if (decoded.width >= decoded.height && decoded.width > 400) {
        resized = img.copyResize(decoded, width: 400);
      } else if (decoded.height > decoded.width && decoded.height > 400) {
        resized = img.copyResize(decoded, height: 400);
      } else {
        resized = decoded;
      }

      final jpgBytes = img.encodeJpg(resized, quality: 65);
      if (jpgBytes.length > 500000) {
        throw Exception('Image is still too large after compression.');
      }

      final dataUrl = 'data:image/jpeg;base64,${base64Encode(jpgBytes)}';
      if (!mounted) return;
      setState(() {
        _imageUrl = dataUrl;
        _imageInfo =
            'Photo ready (${(jpgBytes.length / 1024).toStringAsFixed(0)} KB)';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Image error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _processingImage = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _showError('Please enter an item name.');
      return;
    }

    final isDrink = _isTemperatureCategory(_category);
    double basePrice = 0;
    final List<String> temperatures = [];
    final Map<String, double> temperaturePrices = {};

    if (isDrink) {
      if (!_hasHot && !_hasIce) {
        _showError('Please select at least Hot or Ice for this drink.');
        return;
      }

      if (_hasHot) {
        final hotPrice = double.tryParse(_hotPriceCtrl.text.trim());
        if (hotPrice == null || hotPrice <= 0) {
          _showError('Please enter a valid Hot price > RM 0.00.');
          return;
        }
        temperatures.add('Hot');
        temperaturePrices['Hot'] = hotPrice;
      }

      if (_hasIce) {
        final icePrice = double.tryParse(_icePriceCtrl.text.trim());
        if (icePrice == null || icePrice <= 0) {
          _showError('Please enter a valid Ice price > RM 0.00.');
          return;
        }
        temperatures.add('Ice');
        temperaturePrices['Ice'] = icePrice;
      }

      // Base price stores the lowest selected option so legacy screens show a valid starting price
      final prices = temperaturePrices.values.toList();
      basePrice = prices.reduce((a, b) => a < b ? a : b);
    } else {
      final parsed = double.tryParse(_priceCtrl.text.trim());
      if (parsed == null || parsed <= 0) {
        _showError('Please enter a price > RM 0.00.');
        return;
      }
      basePrice = parsed;
    }

    setState(() => _saving = true);
    try {
      final payload = <String, dynamic>{
        'name': name,
        'category': _category,
        'price': basePrice,
        'imageUrl': _imageUrl.trim(),
        'isAvailable': widget.existing?.isAvailable ?? true,
        'temperatures': temperatures,
        'temperaturePrices': temperaturePrices,
      };

      final col = FirebaseFirestore.instance.collection('menuItems');
      if (widget.existing == null) {
        payload['recipe'] = [];
        await col.add(payload);
      } else {
        await col.doc(widget.existing!.id).update(payload);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        _showError('Failed to save item: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDrink = _isTemperatureCategory(_category);

    return AlertDialog(
      title: Text(widget.existing == null ? 'Add Menu Item' : 'Edit Menu Item'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // --- Picture Picker & Preview (No Firebase Storage) ---
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  MenuImage(
                    imageUrl: _imageUrl,
                    width: 84,
                    height: 84,
                    borderRadius: 12,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _processingImage ? null : _pickPhoto,
                              icon: _processingImage
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.upload, size: 18),
                              label: const Text('Pick Photo'),
                            ),
                            if (_imageUrl.isNotEmpty)
                              TextButton.icon(
                                onPressed: () => setState(() {
                                  _imageUrl = '';
                                  _imageInfo = '';
                                }),
                                icon: const Icon(Icons.close, size: 18),
                                label: const Text('Remove'),
                              ),
                          ],
                        ),
                        if (_imageInfo.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            _imageInfo,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.green.shade700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // --- Name & Category Dropdown ---
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Item Name'),
              ),
              const SizedBox(height: 12),
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Category',
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _category,
                    items: kMenuCategories
                        .map(
                          (cat) => DropdownMenuItem<String>(
                            value: cat,
                            child: Text(cat),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() {
                        _category = val;
                        if (_isTemperatureCategory(val)) {
                          final fallback = _priceCtrl.text.trim();
                          if (fallback.isNotEmpty) {
                            if (_hotPriceCtrl.text.trim().isEmpty) {
                              _hotPriceCtrl.text = fallback;
                            }
                            if (_icePriceCtrl.text.trim().isEmpty) {
                              _icePriceCtrl.text = fallback;
                            }
                          }
                        }
                      });
                    },
                  ),
                ),
              ),

              // --- Hot / Ice Options & Separate Prices ---
              if (isDrink) ...[
                const SizedBox(height: 16),
                const Text(
                  'Serving Temperature & Price',
                  style: TextStyle(
                    color: CafeColors.espresso,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('Hot'),
                      avatar: Icon(
                        Icons.local_fire_department_rounded,
                        size: 16,
                        color: _hasHot ? Colors.white : CafeColors.roast,
                      ),
                      selected: _hasHot,
                      showCheckmark: false,
                      backgroundColor: CafeColors.cream,
                      selectedColor: CafeColors.roast,
                      side: BorderSide(
                        color: _hasHot ? CafeColors.roast : CafeColors.border,
                      ),
                      labelStyle: TextStyle(
                        color: _hasHot ? Colors.white : CafeColors.espresso,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                      onSelected: (selected) =>
                          setState(() => _hasHot = selected),
                    ),
                    FilterChip(
                      label: const Text('Ice'),
                      avatar: Icon(
                        Icons.ac_unit_rounded,
                        size: 16,
                        color: _hasIce ? Colors.white : CafeColors.roast,
                      ),
                      selected: _hasIce,
                      showCheckmark: false,
                      backgroundColor: CafeColors.cream,
                      selectedColor: CafeColors.roast,
                      side: BorderSide(
                        color: _hasIce ? CafeColors.roast : CafeColors.border,
                      ),
                      labelStyle: TextStyle(
                        color: _hasIce ? Colors.white : CafeColors.espresso,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                      onSelected: (selected) =>
                          setState(() => _hasIce = selected),
                    ),
                  ],
                ),
                if (!_hasHot && !_hasIce)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'Please select at least Hot or Ice.',
                      style: TextStyle(
                        color: Color(0xFFB44C3A),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      if (_hasHot)
                        Expanded(
                          child: TextField(
                            controller: _hotPriceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Hot Price (RM)',
                              hintText: 'e.g. 9.00',
                              prefixIcon: Icon(
                                Icons.local_fire_department_rounded,
                                size: 18,
                                color: Color(0xFF9A4A12),
                              ),
                            ),
                          ),
                        ),
                      if (_hasHot && _hasIce) const SizedBox(width: 12),
                      if (_hasIce)
                        Expanded(
                          child: TextField(
                            controller: _icePriceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Ice Price (RM)',
                              hintText: 'e.g. 10.00',
                              prefixIcon: Icon(
                                Icons.ac_unit_rounded,
                                size: 18,
                                color: Color(0xFF1F5F8B),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ] else ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _priceCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price (RM)'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: (_saving || _processingImage) ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}