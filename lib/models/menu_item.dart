import 'package:cloud_firestore/cloud_firestore.dart';

String normalizeTemperatureLabel(String raw) {
  final value = raw.trim().toLowerCase();
  if (value == 'hot') return 'Hot';
  if (value == 'ice' || value == 'iced') return 'Ice';
  return raw.trim();
}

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
  final List<String> temperatures;
  final Map<String, double> temperaturePrices;

  MenuItem({
    required this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.imageUrl,
    required this.isAvailable,
    required this.recipe,
    this.temperatures = const [],
    this.temperaturePrices = const {},
  });

  bool get hasTemperatures => temperatures.isNotEmpty;

  double priceForTemperature(String? temp) {
    if (temp == null || temp.trim().isEmpty) return price;
    final key = normalizeTemperatureLabel(temp);
    final match = temperaturePrices[key];
    if (match != null && match > 0) return match;
    return price;
  }

  double get minPrice {
    if (temperatures.isEmpty) return price;
    final values = temperatures
        .map((t) => priceForTemperature(t))
        .where((p) => p > 0)
        .toList();
    if (values.isEmpty) return price;
    return values.reduce((a, b) => a < b ? a : b);
  }

  double get maxPrice {
    if (temperatures.isEmpty) return price;
    final values = temperatures
        .map((t) => priceForTemperature(t))
        .where((p) => p > 0)
        .toList();
    if (values.isEmpty) return price;
    return values.reduce((a, b) => a > b ? a : b);
  }

  String displayNameWithTemp(String? temp) {
    if (temp == null || temp.trim().isEmpty) return name;
    return '$name (${normalizeTemperatureLabel(temp)})';
  }

  factory MenuItem.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final basePrice = (data['price'] as num? ?? 0).toDouble();
    final rawRecipe = data['recipe'] as List<dynamic>? ?? [];

    final temps = <String>[];
    final rawTemps = data['temperatures'];
    if (rawTemps is List) {
      for (final entry in rawTemps) {
        final label = normalizeTemperatureLabel(entry.toString());
        if (label.isNotEmpty && !temps.contains(label)) {
          temps.add(label);
        }
      }
    }

    final tempPrices = <String, double>{};
    final rawTempPrices = data['temperaturePrices'];
    if (rawTempPrices is Map) {
      rawTempPrices.forEach((key, value) {
        final label = normalizeTemperatureLabel(key.toString());
        final parsed = value is num
            ? value.toDouble()
            : double.tryParse(value?.toString() ?? '');
        if (label.isNotEmpty && parsed != null && parsed > 0) {
          tempPrices[label] = parsed;
        }
      });
    }
    for (final t in temps) {
      if (!tempPrices.containsKey(t) && basePrice > 0) {
        tempPrices[t] = basePrice;
      }
    }

    return MenuItem(
      id: doc.id,
      name: data['name'] ?? '',
      category: data['category'] ?? 'General',
      price: basePrice,
      imageUrl: data['imageUrl'] ?? '',
      isAvailable: data['isAvailable'] ?? true,
      recipe: rawRecipe
          .map((e) => RecipeIngredient.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      temperatures: temps,
      temperaturePrices: tempPrices,
    );
  }

  Map<String, dynamic> toFirestore() => {
        'name': name.trim(),
        'category': category.trim(),
        'price': price,
        'imageUrl': imageUrl,
        'isAvailable': isAvailable,
        'recipe': recipe.map((r) => r.toMap()).toList(),
        'temperatures': temperatures,
        'temperaturePrices': temperaturePrices,
      };
}