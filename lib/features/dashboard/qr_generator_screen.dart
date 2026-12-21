import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/theme.dart';

class QrGeneratorScreen extends StatefulWidget {
  const QrGeneratorScreen({super.key});

  @override
  State<QrGeneratorScreen> createState() => _QrGeneratorScreenState();
}

class _QrGeneratorScreenState extends State<QrGeneratorScreen> {
  final TextEditingController _baseUrlCtrl = TextEditingController(
    text: Uri.base.origin.contains('localhost')
        ? 'https://ordering-system-breywboy-cafe.vercel.app'
        : Uri.base.origin,
  );
  bool _adding = false;

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    super.dispose();
  }

  String get _cleanBaseUrl {
    final raw = _baseUrlCtrl.text.trim();
    if (raw.isEmpty) return 'https://ordering-system-breywboy-cafe.vercel.app';
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  Future<void> _addTable() async {
    if (_adding) return;
    setState(() => _adding = true);

    try {
      final tablesRef = FirebaseFirestore.instance.collection('tables');
      final snap = await tablesRef.get();

      int maxNum = 0;
      for (final doc in snap.docs) {
        final match = RegExp(
          r'^T(\d+)$',
          caseSensitive: false,
        ).firstMatch(doc.id);
        if (match != null) {
          final parsed = int.tryParse(match.group(1) ?? '') ?? 0;
          if (parsed > maxNum) maxNum = parsed;
        }
      }

      final nextId = 'T${(maxNum + 1).toString().padLeft(2, '0')}';
      await tablesRef.doc(nextId).set({
        'qrCodeUrl': '$_cleanBaseUrl/table/$nextId',
        'status': 'available',
        'activeSessionId': null,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added Table $nextId')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to add table: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseUrl = _cleanBaseUrl;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _baseUrlCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Hosted Vercel Base URL',
                    hintText: 'https://ordering-system-breywboy-cafe.vercel.app',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: CafeColors.roast,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                ),
                onPressed: _adding ? null : _addTable,
                icon: _adding
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.add_rounded),
                label: Text(_adding ? 'Adding...' : 'Add Table'),
              ),
            ],
          ),
          const SizedBox(height: 18),
            Expanded(
            child: StreamBuilder(
              stream: FirebaseFirestore.instance
                  .collection('tables')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final docs = [...snapshot.data!.docs]
                  ..sort((a, b) => a.id.compareTo(b.id));

                if (docs.isEmpty) {
                  return const Center(
                    child: Text(
                      'No tables yet. Tap Add Table to create Table T01.',
                      style: TextStyle(color: CafeColors.textMuted),
                    ),
                  );
                }

                return SingleChildScrollView(
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: docs.map((doc) {
                      final tableId = doc.id;
                      final qrUrl = '$baseUrl/table/$tableId';

                      return Container(
                        width: 240,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: CafeColors.border),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Table $tableId',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: CafeColors.espresso,
                              ),
                            ),
                            const SizedBox(height: 10),
                            QrImageView(
                              data: qrUrl,
                              version: QrVersions.auto,
                              size: 160,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              qrUrl,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 11,
                                color: CafeColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}