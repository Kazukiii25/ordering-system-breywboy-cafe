import 'package:cloud_firestore/cloud_firestore.dart';

class RawMaterial {
  final String id;
  final String name;
  final double currentStock;
  final String unit;
  final double lowStockThreshold;
  final bool isLowStock;

  RawMaterial({
    required this.id,
    required this.name,
    required this.currentStock,
    required this.unit,
    required this.lowStockThreshold,
    required this.isLowStock,
  });

  factory RawMaterial.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return RawMaterial(
      id: doc.id,
      name: data['name'] ?? '',
      currentStock: (data['currentStock'] as num? ?? 0).toDouble(),
      unit: data['unit'] ?? 'g',
      lowStockThreshold: (data['lowStockThreshold'] as num? ?? 0).toDouble(),
      isLowStock: data['isLowStock'] ?? false,
    );
  }

  Map<String, dynamic> toFirestore() => {
        'name': name.trim(),
        'nameLower': name.trim().toLowerCase(),
        'currentStock': currentStock,
        'unit': unit,
        'lowStockThreshold': lowStockThreshold,
        'isLowStock': currentStock <= lowStockThreshold,
        'updatedAt': FieldValue.serverTimestamp(),
      };
}