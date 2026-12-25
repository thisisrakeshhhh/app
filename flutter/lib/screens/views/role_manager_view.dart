import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../theme/airbnb_theme.dart';

/// Minimal organization-scoped Role Manager CRUD screen wired to /roles backend APIs.
class RoleManagerView extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;

  const RoleManagerView({
    super.key,
    required this.api,
    this.authService,
  });

  @override
  State<RoleManagerView> createState() => _RoleManagerViewState();
}

class _RoleManagerViewState extends State<RoleManagerView> {
  List<Map<String, dynamic>> _roles = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRoles();
  }

  Future<Map<String, String>> _headers() async {
    String? token;
    try {
      token = await widget.authService?.getValidAccessToken();
    } catch (_) {}
    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Uri _uri(String path) => Uri.parse('${widget.api.cloudflareUrl}$path');

  Future<void> _loadRoles() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await http.get(_uri('/roles'), headers: await _headers());
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        setState(() {
          _error = data['error']?.toString() ?? 'Failed to load roles (${res.statusCode})';
          _loading = false;
        });
        return;
      }
      final raw = (data['roles'] as List<dynamic>? ?? []);
      setState(() {
        _roles = raw.cast<Map<String, dynamic>>();
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Could not load roles: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openCreateOrEditDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: existing?['name']?.toString() ?? '');
    final codeCtrl = TextEditingController(text: existing?['code']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    final isEdit = existing != null;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isEdit ? 'Edit Role' : 'Create Role'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Role Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: codeCtrl,
                enabled: !isEdit,
                decoration: const InputDecoration(labelText: 'Role Code (e.g. DISPATCH_HELPER)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isEdit ? 'Save' : 'Create'),
          ),
        ],
      ),
    );

    if (saved != true || !mounted) return;
    final payload = {
      'name': nameCtrl.text.trim(),
      if (!isEdit) 'code': codeCtrl.text.trim(),
      'description': descCtrl.text.trim(),
    };

    try {
      final res = isEdit
          ? await http.put(_uri('/roles/${existing['id']}'), headers: await _headers(), body: jsonEncode(payload))
          : await http.post(_uri('/roles'), headers: await _headers(), body: jsonEncode(payload));
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (!mounted) return;
      if (res.statusCode >= 200 && res.statusCode < 300) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(isEdit ? 'Role updated' : 'Role created')),
        );
        await _loadRoles();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['error']?.toString() ?? 'Operation failed'), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Network error: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _deleteRole(Map<String, dynamic> role) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Role'),
        content: Text('Delete "${role['name']}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    try {
      final res = await http.delete(_uri('/roles/${role['id']}'), headers: await _headers());
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (!mounted) return;
      if (res.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Role deleted')));
        await _loadRoles();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['error']?.toString() ?? 'Cannot delete role'), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Network error: $e'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Role Manager'),
        backgroundColor: Colors.white,
        foregroundColor: AirbnbTheme.dark,
        elevation: 0,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadRoles),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openCreateOrEditDialog(),
        icon: const Icon(Icons.add),
        label: const Text('New Role'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _roles.length,
                  itemBuilder: (ctx, i) {
                    final r = _roles[i];
                    final isProtected = r['isProtected'] == true;
                    final employees = (r['assignedEmployees'] as List<dynamic>? ?? []);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        r['name']?.toString() ?? '',
                                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                      ),
                                      Text(
                                        '${r['code']} • ${employees.length} employee(s)',
                                        style: const TextStyle(fontSize: 12, color: AirbnbTheme.grey),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 20),
                                  onPressed: () => _openCreateOrEditDialog(existing: r),
                                ),
                                IconButton(
                                  icon: Icon(
                                    isProtected ? Icons.lock_outline : Icons.delete_outline,
                                    size: 20,
                                    color: isProtected ? AirbnbTheme.grey : Colors.red,
                                  ),
                                  onPressed: () => _deleteRole(r),
                                ),
                              ],
                            ),
                            if ((r['description']?.toString() ?? '').isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(r['description'].toString(), style: const TextStyle(fontSize: 12)),
                            ],
                            if (employees.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: employees.map((e) {
                                  final m = e as Map<String, dynamic>;
                                  return Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      m['fullName']?.toString() ?? m['username']?.toString() ?? 'Staff',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
