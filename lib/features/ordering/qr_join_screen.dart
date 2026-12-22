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

  Future<User> _ensureUser() async {
    User? user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      user = (await FirebaseAuth.instance.signInAnonymously()).user;
    }
    if (user == null) {
      throw Exception('Unable to start guest session. Please retry.');
    }
    return user;
  }

  Future<void> _initTableSession() async {
    setState(() {
      _checking = true;
      _error = null;
    });

    try {
      // 1. Ensure device is authenticated for Firestore security rules
      await _ensureUser();

      final db = FirebaseFirestore.instance;
      final tableRef = db.collection('tables').doc(widget.tableId);

      // 2. Transaction always reads live server data and prevents duplicate sessions
      final sessionId = await db.runTransaction<String?>((tx) async {
        final tableSnap = await tx.get(tableRef);
        if (!tableSnap.exists) return null;

        final tableData = tableSnap.data();
        final rawActiveId = tableData?['activeSessionId']?.toString().trim();
        String? activeSessionId =
            (rawActiveId != null && rawActiveId.isNotEmpty)
                ? rawActiveId
                : null;

        if (activeSessionId != null) {
          final sSnap = await tx.get(
            db.collection('tableSessions').doc(activeSessionId),
          );
          if (!sSnap.exists || sSnap.data()?['status'] != 'active') {
            activeSessionId = null;
          }
        }

        if (activeSessionId == null) {
          final newSessionRef = db.collection('tableSessions').doc();
          tx.set(newSessionRef, {
            'tableId': widget.tableId,
            'status': 'active',
            'participants': {},
            'createdAt': FieldValue.serverTimestamp(),
            'closedAt': null,
          });
          activeSessionId = newSessionRef.id;
          tx.update(tableRef, {
            'activeSessionId': activeSessionId,
            'status': 'occupied',
          });
        }

        return activeSessionId;
      });

      if (!mounted) return;
      if (sessionId == null) {
        setState(() {
          _error = 'Invalid or expired QR code for table "${widget.tableId}".';
          _checking = false;
        });
        return;
      }

      setState(() {
        _sessionId = sessionId;
        _checking = false;
      });
    } catch (e) {
      if (!mounted) return;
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
      await _ensureUser();
      final db = FirebaseFirestore.instance;
      final tableRef = db.collection('tables').doc(widget.tableId);

      // Unique ID per join so two phones never overwrite each other even if
      // both share the same logged-in Staff/Admin FirebaseAuth account.
      final participantId = db.collection('tableSessions').doc().id;

      final finalSessionId = await db.runTransaction<String>((tx) async {
        final tableSnap = await tx.get(tableRef);
        if (!tableSnap.exists) {
          throw Exception(
            'Invalid or expired QR code for table "${widget.tableId}".',
          );
        }

        final tableData = tableSnap.data();
        final rawActiveId = tableData?['activeSessionId']?.toString().trim();
        String? activeId =
            (rawActiveId != null && rawActiveId.isNotEmpty)
                ? rawActiveId
                : null;

        Map<String, dynamic>? existingSessionData;
        if (activeId != null) {
          final sSnap = await tx.get(
            db.collection('tableSessions').doc(activeId),
          );
          if (sSnap.exists && sSnap.data()?['status'] == 'active') {
            existingSessionData = sSnap.data();
          } else {
            activeId = null;
          }
        }

        if (activeId == null) {
          final newSessionRef = db.collection('tableSessions').doc();
          tx.set(newSessionRef, {
            'tableId': widget.tableId,
            'status': 'active',
            'participants': {participantId: name},
            'createdAt': FieldValue.serverTimestamp(),
            'closedAt': null,
          });
          tx.update(tableRef, {
            'activeSessionId': newSessionRef.id,
            'status': 'occupied',
          });
          return newSessionRef.id;
        }

        // Preserve every existing diner and append the new unique participantId
        final Map<String, dynamic> updatedParticipants = {};
        final rawParticipants = existingSessionData?['participants'];
        if (rawParticipants is Map) {
          rawParticipants.forEach((k, v) {
            final existingName = v?.toString().trim() ?? '';
            if (existingName.isNotEmpty) {
              updatedParticipants[k.toString()] = existingName;
            }
          });
        }
        existingSessionData?.forEach((k, v) {
          if (k.startsWith('participants.')) {
            final oldId = k.substring('participants.'.length);
            final existingName = v?.toString().trim() ?? '';
            if (oldId.isNotEmpty && existingName.isNotEmpty) {
              updatedParticipants.putIfAbsent(oldId, () => existingName);
            }
          }
        });
        updatedParticipants[participantId] = name;

        final sessionRef = db.collection('tableSessions').doc(activeId);
        tx.update(sessionRef, {'participants': updatedParticipants});
        return activeId;
      });

      if (!mounted) return;
      context.go(
        '/table/${widget.tableId}/session/$finalSessionId?p=$participantId',
      );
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
                if (_sessionId != null)
                  StreamBuilder<DocumentSnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('tableSessions')
                        .doc(_sessionId!)
                        .snapshots(),
                    builder: (context, snap) {
                      final data = snap.data?.data();
                      final raw = data is Map ? data['participants'] : null;
                      final List<String> names = [];
                      if (raw is Map) {
                        raw.forEach((_, v) {
                          final n = v?.toString().trim() ?? '';
                          if (n.isNotEmpty) names.add(n);
                        });
                      }
                      if (names.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Chip(
                          avatar: const Icon(
                            Icons.people_alt_rounded,
                            size: 16,
                          ),
                          label: Text(
                            'At table now: ${names.join(', ')}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 16),
                TextField(
                  controller: _nicknameCtrl,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _joining ? null : _join(),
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
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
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