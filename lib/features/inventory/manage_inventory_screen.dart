import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import '../../models/raw_material.dart';

class ManageInventoryScreen extends ConsumerWidget {
  const ManageInventoryScreen({super.key});

  Future<void> _showAddDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final stockCtrl = TextEditingController();
    final thresholdCtrl = TextEditingController();
    String unit = 'g';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Add Raw Material'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Ingredient Name')),
              TextField(
                controller: stockCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Opening Stock'),
              ),
              TextField(
                controller: thresholdCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Low-Stock Threshold'),
              ),
              DropdownButtonFormField<String>(
                value: unit,
                items: const [
                  DropdownMenuItem(value: 'g', child: Text('Grams (g)')),
                  DropdownMenuItem(value: 'ml', child: Text('Milliliters (ml)')),
                  DropdownMenuItem(value: 'pcs', child: Text('Pieces (pcs)')),
                ],
                onChanged: (v) => setState(() => unit = v ?? 'g'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final stock = double.tryParse(stockCtrl.text);
                final thresh = double.tryParse(thresholdCtrl.text);
                if (name.isEmpty || stock == null || stock < 0 || thresh == null || thresh < 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Enter a valid name and non-negative numbers.'),
                  ));
                  return;
                }

                // Duplicate ingredient name check
                final dup = await FirebaseFirestore.instance
                    .collection('rawMaterials')
                    .where('nameLower', isEqualTo: name.toLowerCase())
                    .get();
                if (dup.docs.isNotEmpty) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Ingredient already exists. Use Restock instead.'),
                    ));
                  }
                  return;
                }

                final mat = RawMaterial(
                  id: '',
                  name: name,
                  currentStock: stock,
                  unit: unit,
                  lowStockThreshold: thresh,
                  isLowStock: stock <= thresh,
                );
                await FirebaseFirestore.instance
                    .collection('rawMaterials')
                    .add(mat.toFirestore());
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showUpdateDialog(
      BuildContext context, RawMaterial mat, {required bool isRestock}) async {
    final ctrl = TextEditingController(
        text: isRestock ? '' : mat.lowStockThreshold.toString());
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isRestock
            ? 'Restock ${mat.name}'
            : 'Adjust Threshold (${mat.name})'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: isRestock
                ? 'Delivery Quantity (${mat.unit})'
                : 'New Low-Stock Threshold (${mat.unit})',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final value = double.tryParse(ctrl.text);
              if (value == null || value < 0) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Quantity cannot be negative.'),
                ));
                return;
              }
              final ref = FirebaseFirestore.instance
                  .collection('rawMaterials')
                  .doc(mat.id);
              if (isRestock) {
                final newStock = mat.currentStock + value;
                await ref.update({
                  'currentStock': FieldValue.increment(value),
                  'isLowStock': newStock <= mat.lowStockThreshold,
                  'updatedAt': FieldValue.serverTimestamp(),
                });
              } else {
                await ref.update({
                  'lowStockThreshold': value,
                  'isLowStock': mat.currentStock <= value,
                  'updatedAt': FieldValue.serverTimestamp(),
                });
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final materialsAsync = ref.watch(rawMaterialsProvider);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddDialog(context),
        icon: const Icon(Icons.add),
        label: const Text('Add Ingredient'),
      ),
      body: materialsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (items) {
          if (items.isEmpty) {
            return const Center(child: Text('No raw materials yet. Tap Add.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 80),
            itemCount: items.length,
            itemBuilder: (_, i) {
              final m = items[i];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: ListTile(
                  leading: Icon(
                    m.isLowStock ? Icons.warning_amber : Icons.inventory_2,
                    color: m.isLowStock ? Colors.red : Colors.green,
                  ),
                  title: Text(m.name),
                  subtitle: Text(
                    'Stock: ${m.currentStock} ${m.unit}  •  Alert ≤ ${m.lowStockThreshold} ${m.unit}',
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      if (m.isLowStock)
                        const Chip(
                          label: Text('LOW', style: TextStyle(color: Colors.white)),
                          backgroundColor: Colors.red,
                        ),
                      TextButton(
                        onPressed: () =>
                            _showUpdateDialog(context, m, isRestock: true),
                        child: const Text('Restock'),
                      ),
                      TextButton(
                        onPressed: () =>
                            _showUpdateDialog(context, m, isRestock: false),
                        child: const Text('Threshold'),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}