import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/cafe_logo.dart';

class QrJoinScreen extends StatefulWidget {
  final String tableId;
  const QrJoinScreen({super.key, required this.tableId});

  @override
  State<QrJoinScreen> createState() => _QrJoinScreenState();
}

class _QrJoinScreenState extends State<QrJoinScreen> {
  final _nicknameCtrl = TextEditingController();
  bool _checking = true;
  bool _joining = false;
  String? _error;
  String? _sessionId;

  String get _displayTableNumber =>
      widget.tableId.replaceFirst(RegExp(r'^[Tt]'), '');

  @override
  void initState() {
    super.initState();
    _initTableSession();
  }

  Future<void> _initTableSession() async {
    setState(() {
      _checking = true;
      _error = null;
    });

    try {
      // 1. Silent anonymous sign-in for guest diners
      User? user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        user = (await FirebaseAuth.instance.signInAnonymously()).user;
      }

      final db = FirebaseFirestore.instance;
      final tableRef = db.collection('tables').doc(widget.tableId);
      final tableSnap = await tableRef.get();

      if (!tableSnap.exists) {
        setState(() {
          _error = 'Invalid or expired QR code for table "${widget.tableId}".';
          _checking = false;
        });
        return;
      }

      String? activeSessionId = tableSnap.data()?['activeSessionId'];
      if (activeSessionId != null) {
        final sSnap =
            await db.collection('tableSessions').doc(activeSessionId).get();
        if (!sSnap.exists || sSnap.data()?['status'] != 'active') {
          activeSessionId = null;
        }
      }

      // 2. Create a new session only if none is active for this table
      if (activeSessionId == null) {
        final newSessionRef = await db.collection('tableSessions').add({
          'tableId': widget.tableId,
          'status': 'active',
          'participants': {},
          'createdAt': FieldValue.serverTimestamp(),
          'closedAt': null,
        });
        activeSessionId = newSessionRef.id;
        await tableRef.update({
          'activeSessionId': activeSessionId,
          'status': 'occupied',
        });
      }

      setState(() {
        _sessionId = activeSessionId;
        _checking = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Connection error: $e';
        _checking = false;
      });
    }
  }

  Future<void> _join() async {
    final name = _nicknameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a nickname.')),
      );
      return;
    }

    setState(() => _joining = true);
    try {
      final uid = FirebaseAuth.instance.currentUser!.uid;
      await FirebaseFirestore.instance
          .collection('tableSessions')
          .doc(_sessionId!)
          .update({'participants.$uid': name});
      if (!mounted) return;
      context.go('/table/${widget.tableId}/session/$_sessionId');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Failed to join: $e')));
      }
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  void dispose() {
    _nicknameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.qr_code_2, size: 64, color: Colors.red),
                const SizedBox(height: 12),
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _initTableSession,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('Welcome - Table $_displayTableNumber'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Center(child: CafeLogo(size: 120)),
                const SizedBox(height: 20),
                const Text(
                  'Join the live shared cart for your table.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _nicknameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Your Nickname (e.g., Ali)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _joining ? null : _join,
                    child: _joining
                        ? const CircularProgressIndicator()
                        : const Text('Join Table Session'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}