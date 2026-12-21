import 'package:cloud_firestore/cloud_firestore.dart';

class RecipeIngredient {
  final String rawMaterialId;
  final String materialName;
  final double qtyPerServing;
  final String unit;

  RecipeIngredient({
    required this.rawMaterialId,
    required this.materialName,
    required this.qtyPerServing,
    required this.unit,
  });

  factory RecipeIngredient.fromMap(Map<String, dynamic> map) => RecipeIngredient(
        rawMaterialId: map['rawMaterialId'] ?? '',
        materialName: map['materialName'] ?? '',
        qtyPerServing: (map['qtyPerServing'] as num? ?? 0).toDouble(),
        unit: map['unit'] ?? '',
      );

  Map<String, dynamic> toMap() => {
        'rawMaterialId': rawMaterialId,
        'materialName': materialName,
        'qtyPerServing': qtyPerServing,
        'unit': unit,
      };
}

class MenuItem {
  final String id;
  final String name;
  final String category;
  final double price;
  final String imageUrl;
  final bool isAvailable;
  final List<RecipeIngredient> recipe;

  MenuItem({
    required this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.imageUrl,
    required this.isAvailable,
    required this.recipe,
  });

  factory MenuItem.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final rawRecipe = data['recipe'] as List<dynamic>? ?? [];
    return MenuItem(
      id: doc.id,
      name: data['name'] ?? '',
      category: data['category'] ?? 'General',
      price: (data['price'] as num? ?? 0).toDouble(),
      imageUrl: data['imageUrl'] ?? '',
      isAvailable: data['isAvailable'] ?? true,
      recipe: rawRecipe
          .map((e) => RecipeIngredient.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toFirestore() => {
        'name': name.trim(),
        'category': category.trim(),
        'price': price,
        'imageUrl': imageUrl,
        'isAvailable': isAvailable,
        'recipe': recipe.map((r) => r.toMap()).toList(),
      };
}