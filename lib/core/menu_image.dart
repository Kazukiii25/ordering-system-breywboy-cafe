import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

class MenuImage extends StatefulWidget {
  final String imageUrl;
  final double width;
  final double height;
  final double borderRadius;

  const MenuImage({
    super.key,
    required this.imageUrl,
    this.width = 56,
    this.height = 56,
    this.borderRadius = 8,
  });

  @override
  State<MenuImage> createState() => _MenuImageState();
}

class _MenuImageState extends State<MenuImage> {
  Uint8List? _cachedBytes;

  @override
  void initState() {
    super.initState();
    _decodeIfBase64();
  }

  @override
  void didUpdateWidget(covariant MenuImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _decodeIfBase64();
    }
  }

  void _decodeIfBase64() {
    final raw = widget.imageUrl.trim();
    if (raw.startsWith('data:image')) {
      final parts = raw.split(',');
      if (parts.length == 2) {
        try {
          _cachedBytes = base64Decode(parts[1]);
          return;
        } catch (_) {
          _cachedBytes = null;
          return;
        }
      }
    }
    _cachedBytes = null;
  }

  Widget _placeholder() {
    return Container(
      width: widget.width,
      height: widget.height,
      color: const Color(0xFFF3ECE7),
      child: Icon(
        Icons.local_cafe,
        color: const Color(0xFF6F4E37),
        size: widget.width * 0.45,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.imageUrl.trim();
    Widget child;

    if (_cachedBytes != null) {
      child = Image.memory(
        _cachedBytes!,
        width: widget.width,
        height: widget.height,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _placeholder(),
      );
    } else if (url.startsWith('http://') || url.startsWith('https://')) {
      child = Image.network(
        url,
        width: widget.width,
        height: widget.height,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _placeholder(),
      );
    } else {
      child = _placeholder();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: child,
    );
  }
}