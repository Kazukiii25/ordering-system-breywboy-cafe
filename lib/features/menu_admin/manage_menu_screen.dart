import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import '../../core/formatters.dart';
import '../../core/menu_image.dart';
import '../../core/providers.dart';
import '../../models/menu_item.dart';
import '../../models/raw_material.dart';
import '../../core/portal_header.dart';

const List<String> kMenuCategories = [
  'Coffee',
  'Pasta',
  'Snacks',
  'Non Coffee',
  'Matcha Series',
];

class ManageMenuScreen extends ConsumerStatefulWidget {
  const ManageMenuScreen({super.key});

  @override
  ConsumerState<ManageMenuScreen> createState() => _ManageMenuScreenState();
}

class _ManageMenuScreenState extends ConsumerState<ManageMenuScreen> {
  String _filterCategory = 'All';

  Future<void> _openEditor(
    List<RawMaterial> allMaterials, {
    MenuItem? existing,
  }) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _MenuEditorDialog(
        allMaterials: allMaterials,
        existing: existing,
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
    final materials = ref.watch(rawMaterialsProvider).asData?.value ?? [];
    final filterOptions = ['All', ...kMenuCategories];

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(materials),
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
            child: menuAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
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
                        title: Text('${item.name} (${formatRM(item.price)})'),
                        subtitle: Text(
                          '${item.category} • ${item.recipe.length} recipe link(s)'
                          '${item.isAvailable ? '' : ' • Out of Stock'}',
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
                              onPressed: () =>
                                  _openEditor(materials, existing: item),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete, color: Colors.red),
                              onPressed: () => _confirmDelete(item),
                            ),
                          ],
                        ),
                      ),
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

class _MenuEditorDialog extends StatefulWidget {
  final List<RawMaterial> allMaterials;
  final MenuItem? existing;

  const _MenuEditorDialog({
    required this.allMaterials,
    this.existing,
  });

  @override
  State<_MenuEditorDialog> createState() => _MenuEditorDialogState();
}

class _MenuEditorDialogState extends State<_MenuEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _qtyCtrl;

  late String _category;
  late String _imageUrl;
  late List<RecipeIngredient> _recipe;
  RawMaterial? _selectedMat;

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
    // Do not dump huge base64 strings into the URL text box
    _urlCtrl = TextEditingController(text: isBase64 ? '' : existingImg);
    _qtyCtrl = TextEditingController();

    _category = (existing != null && kMenuCategories.contains(existing.category))
        ? existing.category
        : kMenuCategories.first;

    _imageUrl = existingImg;
    _imageInfo = isBase64 ? 'Uploaded photo attached' : '';
    _recipe = List<RecipeIngredient>.from(existing?.recipe ?? []);
    _selectedMat =
        widget.allMaterials.isNotEmpty ? widget.allMaterials.first : null;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _urlCtrl.dispose();
    _qtyCtrl.dispose();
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
        _urlCtrl.clear();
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

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final price = double.tryParse(_priceCtrl.text.trim());
    if (name.isEmpty || price == null || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter an item name and price > RM 0.00.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final item = MenuItem(
        id: widget.existing?.id ?? '',
        name: name,
        category: _category,
        price: price,
        imageUrl: _imageUrl.trim(),
        isAvailable: widget.existing?.isAvailable ?? true,
        recipe: _recipe,
      );
      final col = FirebaseFirestore.instance.collection('menuItems');
      if (widget.existing == null) {
        await col.add(item.toFirestore());
      } else {
        await col.doc(widget.existing!.id).update(item.toFirestore());
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save item: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                                  _urlCtrl.clear();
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
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Or paste direct image URL (optional)',
                  hintText: 'https://...',
                  isDense: true,
                ),
                onChanged: (val) => setState(() {
                  _imageUrl = val.trim();
                  _imageInfo = '';
                }),
              ),
              const SizedBox(height: 16),

              // --- Name, Category Dropdown & Price ---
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
                      if (val != null) setState(() => _category = val);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _priceCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Price (RM)'),
              ),

              // --- Optional Recipe Ingredients ---
              const Divider(height: 28),
              const Text(
                'Recipe Ingredients (optional)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              if (widget.allMaterials.isEmpty)
                const Text(
                  'Add raw materials in Inventory first to link recipes.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: DropdownButton<RawMaterial>(
                        isExpanded: true,
                        value: _selectedMat,
                        items: widget.allMaterials
                            .map(
                              (m) => DropdownMenuItem<RawMaterial>(
                                value: m,
                                child: Text('${m.name} (${m.unit})'),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => _selectedMat = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 72,
                      child: TextField(
                        controller: _qtyCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'Qty'),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle),
                      onPressed: () {
                        final q = double.tryParse(_qtyCtrl.text.trim());
                        if (_selectedMat != null && q != null && q > 0) {
                          setState(() {
                            _recipe.removeWhere(
                              (r) => r.rawMaterialId == _selectedMat!.id,
                            );
                            _recipe.add(
                              RecipeIngredient(
                                rawMaterialId: _selectedMat!.id,
                                materialName: _selectedMat!.name,
                                qtyPerServing: q,
                                unit: _selectedMat!.unit,
                              ),
                            );
                            _qtyCtrl.clear();
                          });
                        }
                      },
                    ),
                  ],
                ),
              ..._recipe.map(
                (r) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${r.materialName}: ${r.qtyPerServing} ${r.unit}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _recipe.remove(r)),
                  ),
                ),
              ),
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