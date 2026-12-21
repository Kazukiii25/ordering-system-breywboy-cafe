import 'package:flutter/material.dart';
import '../../core/formatters.dart';
import '../../core/menu_image.dart';
import '../../core/theme.dart';

class TemperatureChoice {
  final String temperature;
  final double price;

  const TemperatureChoice({
    required this.temperature,
    required this.price,
  });
}

Future<TemperatureChoice?> showTemperaturePickerDialog(
  BuildContext context, {
  required String name,
  required String imageUrl,
  required List<String> temperatures,
  required Map<String, double> temperaturePrices,
  required double fallbackPrice,
}) {
  return showDialog<TemperatureChoice>(
    context: context,
    builder: (_) => _TemperaturePickerDialog(
      name: name,
      imageUrl: imageUrl,
      temperatures: temperatures,
      temperaturePrices: temperaturePrices,
      fallbackPrice: fallbackPrice,
    ),
  );
}

class _TemperaturePickerDialog extends StatefulWidget {
  final String name;
  final String imageUrl;
  final List<String> temperatures;
  final Map<String, double> temperaturePrices;
  final double fallbackPrice;

  const _TemperaturePickerDialog({
    required this.name,
    required this.imageUrl,
    required this.temperatures,
    required this.temperaturePrices,
    required this.fallbackPrice,
  });

  @override
  State<_TemperaturePickerDialog> createState() =>
      _TemperaturePickerDialogState();
}

class _TemperaturePickerDialogState extends State<_TemperaturePickerDialog> {
  late String _selectedTemp;

  @override
  void initState() {
    super.initState();
    _selectedTemp = widget.temperatures.first;
  }

  double _priceFor(String temp) {
    final p = widget.temperaturePrices[temp];
    return (p != null && p > 0) ? p : widget.fallbackPrice;
  }

  @override
  Widget build(BuildContext context) {
    final activePrice = _priceFor(_selectedTemp);

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                MenuImage(
                  imageUrl: widget.imageUrl,
                  width: 64,
                  height: 64,
                  borderRadius: 14,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.name,
                        style: const TextStyle(
                          color: CafeColors.espresso,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formatRM(activePrice),
                        style: const TextStyle(
                          color: CafeColors.roast,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Choose serving temperature',
                style: TextStyle(
                  color: CafeColors.textMuted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (int i = 0; i < widget.temperatures.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: _TempOptionTile(
                      label: widget.temperatures[i],
                      price: _priceFor(widget.temperatures[i]),
                      selected: _selectedTemp == widget.temperatures[i],
                      onTap: () => setState(
                        () => _selectedTemp = widget.temperatures[i],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: CafeColors.roast,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: () => Navigator.pop(
            context,
            TemperatureChoice(
              temperature: _selectedTemp,
              price: activePrice,
            ),
          ),
          child: Text('Add · ${formatRM(activePrice)}'),
        ),
      ],
    );
  }
}

class _TempOptionTile extends StatelessWidget {
  final String label;
  final double price;
  final bool selected;
  final VoidCallback onTap;

  const _TempOptionTile({
    required this.label,
    required this.price,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isHot = label == 'Hot';
    final accent = isHot ? const Color(0xFF9A4A12) : const Color(0xFF1F5F8B);
    final bg = selected
        ? (isHot ? const Color(0xFFFFF3E6) : const Color(0xFFEEF6FC))
        : CafeColors.cream;

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? accent : CafeColors.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            Icon(
              isHot
                  ? Icons.local_fire_department_rounded
                  : Icons.ac_unit_rounded,
              size: 24,
              color: selected ? accent : CafeColors.textMuted,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                color: selected ? accent : CafeColors.espresso,
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              formatRM(price),
              style: TextStyle(
                color: selected ? accent : CafeColors.textMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}