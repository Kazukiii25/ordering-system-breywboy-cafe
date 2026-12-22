import 'package:cloud_firestore/cloud_firestore.dart';

const List<String> kCoffeeAddOns = [
  'Oat Milk',
  'Extra Shot',
];

// Default extra price (RM) used when an existing Coffee item has no saved addOnPrices yet.
const Map<String, double> kDefaultAddOnPrices = {
  'Oat Milk': 2.00,
  'Extra Shot': 2.00,
};

bool isTemperatureCategory(String category) {
  final normalized =
      category.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ');
  return normalized == 'coffee' ||
      normalized == 'non coffee' ||
      normalized == 'matcha series';
}

bool isCoffeeCategory(String category) {
  final normalized =
      category.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ');
  return normalized == 'coffee';
}

String normalizeTemperatureLabel(String raw) {
  final value = raw.trim().toLowerCase();
  if (value == 'hot') return 'Hot';
  if (value == 'ice' || value == 'iced') return 'Ice';
  return raw.trim();
}

String normalizeAddOnLabel(String raw) {
  final value = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ');
  if (value == 'oat milk') return 'Oat Milk';
  if (value == 'extra shot') return 'Extra Shot';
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
  final List<String> addOns;
  final Map<String, double> addOnPrices;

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
    this.addOns = const [],
    this.addOnPrices = const {},
  });

  bool get hasTemperatures => temperatures.isNotEmpty;

  bool get hasAddOns => addOns.isNotEmpty;

  double priceForTemperature(String? temp) {
    if (temp == null || temp.trim().isEmpty) return price;
    final key = normalizeTemperatureLabel(temp);
    final match = temperaturePrices[key];
    if (match != null && match > 0) return match;
    return price;
  }

  double priceForAddOn(String addOn) {
    final key = normalizeAddOnLabel(addOn);
    final match = addOnPrices[key];
    if (match != null && match >= 0) return match;
    return kDefaultAddOnPrices[key] ?? 0.0;
  }

  double totalUnitPrice(String? temp, List<String> selectedAddOns) {
    double total = priceForTemperature(temp);
    for (final addOn in selectedAddOns) {
      total += priceForAddOn(addOn);
    }
    return total;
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
    return displayNameWithOptions(temp, const []);
  }

  String displayNameWithOptions(String? temp, List<String> selectedAddOns) {
    final cleanTemp = (temp == null || temp.trim().isEmpty)
        ? ''
        : normalizeTemperatureLabel(temp);
    final parts = <String>[
      if (cleanTemp.isNotEmpty) cleanTemp,
      for (final a in selectedAddOns) '+${normalizeAddOnLabel(a)}',
    ];
    if (parts.isEmpty) return name;
    return '$name (${parts.join(', ')})';
  }

  factory MenuItem.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    final category = data['category']?.toString() ?? 'General';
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

    final addOns = <String>[];
    final hasExplicitAddOnsKey = data.containsKey('addOns');
    final rawAddOns = data['addOns'];
    if (rawAddOns is List) {
      for (final entry in rawAddOns) {
        final label = normalizeAddOnLabel(entry.toString());
        if (label.isNotEmpty && !addOns.contains(label)) {
          addOns.add(label);
        }
      }
    } else if (!hasExplicitAddOnsKey && isCoffeeCategory(category)) {
      // Existing Coffee documents saved before add-ons were introduced default to both options.
      addOns.addAll(kCoffeeAddOns);
    }

    final addOnPrices = <String, double>{};
    final rawAddOnPrices = data['addOnPrices'];
    if (rawAddOnPrices is Map) {
      rawAddOnPrices.forEach((key, value) {
        final label = normalizeAddOnLabel(key.toString());
        final parsed = value is num
            ? value.toDouble()
            : double.tryParse(value?.toString() ?? '');
        if (label.isNotEmpty && parsed != null && parsed >= 0) {
          addOnPrices[label] = parsed;
        }
      });
    }
    for (final addOn in addOns) {
      if (!addOnPrices.containsKey(addOn)) {
        addOnPrices[addOn] = kDefaultAddOnPrices[addOn] ?? 0.0;
      }
    }

    return MenuItem(
      id: doc.id,
      name: data['name'] ?? '',
      category: category,
      price: basePrice,
      imageUrl: data['imageUrl'] ?? '',
      isAvailable: data['isAvailable'] ?? true,
      recipe: rawRecipe
          .map((e) => RecipeIngredient.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      temperatures: temps,
      temperaturePrices: tempPrices,
      addOns: addOns,
      addOnPrices: addOnPrices,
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
        'addOns': addOns,
        'addOnPrices': addOnPrices,
      };
}