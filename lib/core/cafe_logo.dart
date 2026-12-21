import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'theme.dart';

class CafeLogo extends StatelessWidget {
  final double size;
  final bool showShadow;
  final bool showBorder;
  final Color? borderColor;
  final double? borderWidth;

  const CafeLogo({
    super.key,
    this.size = 104,
    this.showShadow = true,
    this.showBorder = true,
    this.borderColor,
    this.borderWidth,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = borderColor ?? CafeColors.espresso;
    final effectiveWidth = borderWidth ?? (size >= 80 ? 3.0 : 1.8);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: CafeColors.espresso.withAlpha(42),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      foregroundDecoration: showBorder
          ? BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: effectiveColor,
                width: effectiveWidth,
              ),
            )
          : null,
      child: ClipOval(
        child: SvgPicture.asset(
          'assets/images/logo.svg',
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      ),
    );
  }
}