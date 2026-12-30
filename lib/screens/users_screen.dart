import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_config.dart';
import '../providers/auth_provider.dart';
import '../responsive.dart';
import '../services/api_service.dart';
import '../services/data_store.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import '../utils/error_mapper.dart';
import '../utils/password_validator.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/app_loading.dart';
import '../widgets/loading_button.dart';
import '../widgets/screen_skeletons.dart';

/// Pulls a customer-friendly message out of a failed RPC or local demo call.
String _errorText(Object e, String fallback) =>
    ErrorMapper.friendly(e, action: fallback.toLowerCase());

class UsersScreen extends StatefulWidget {
  final bool isRootTab;
  const UsersScreen({super.key, this.isRootTab = false});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  final ApiService _api = ApiService();
  final DataStore _store = DataStore();
  List<dynamic> _users = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final u = AppConfig.isDemoMode
          ? await _store.getDemoUsers()
          : await _api.getUsers();
      if (!mounted) return;
      setState(() {
        _users = u;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final status = e.toString();
      final pgCode = e is PostgrestException ? (e.code ?? '') : '';
      final message = (pgCode == '42501' || status.contains('403'))
          ? 'Admin access required for this page'
          : (pgCode == '28000' || status.contains('401'))
              ? 'Session expired — please sign in again'
              : 'Failed to load users — check your connection';
      setState(() {
        _loading = false;
        _error = message;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppTheme.danger),
      );
    }
  }

  Future<void> _showAddDialog() async {
    final username = TextEditingController();
    final name = TextEditingController();
    final password = TextEditingController();
    String role = 'user';
    bool saving = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Add User'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: username,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Username *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Name (optional)'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Password *',
                    helperText: PasswordValidator.helperText,
                    helperMaxLines: 2,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: role,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Role'),
                  items: const [
                    DropdownMenuItem(value: 'user', child: Text('User')),
                    DropdownMenuItem(value: 'admin', child: Text('Admin')),
                  ],
                  onChanged: saving ? null : (v) => setDlg(() => role = v ?? 'user'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Create',
              loadingLabel: 'Adding user...',
              expanded: false,
              height: 44,
              busy: saving,
              onPressed: () async {
                final u = username.text.trim();
                if (u.isEmpty || password.text.isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Username and password are required.'),
                      backgroundColor: AppTheme.danger,
                    ),
                  );
                  return;
                }
                if (!RegExp(r'^[A-Za-z0-9._-]{3,32}$').hasMatch(u)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Username must be 3–32 characters (letters, numbers, dot, dash, or underscore).',
                      ),
                      backgroundColor: AppTheme.danger,
                    ),
                  );
                  return;
                }
                final passwordError = PasswordValidator.validate(password.text);
                if (passwordError != null) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(
                      content: Text(passwordError),
                      backgroundColor: AppTheme.danger,
                    ),
                  );
                  return;
                }
                setDlg(() => saving = true);
                final ok = await _createUser(
                  username.text,
                  name.text,
                  password.text,
                  role,
                );
                if (!ctx.mounted) return;
                if (ok) {
                  Navigator.pop(ctx);
                } else {
                  setDlg(() => saving = false);
                }
              },
            ),
          ],
        ),
      ),
    );
    username.dispose();
    name.dispose();
    password.dispose();
  }

  Future<bool> _createUser(
    String username,
    String name,
    String password,
    String role,
  ) async {
    if (username.trim().isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Username and password are required'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return false;
    }
    try {
      if (AppConfig.isDemoMode) {
        await _store.createDemoUser(
          username: username,
          name: name,
          password: password,
          role: role,
        );
      } else {
        await _api.createUser(
          username: username,
          name: name,
          password: password,
          role: role,
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('User created'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_errorText(e, 'Failed to create user')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
      return false;
    }
  }

  Future<void> _showEditDialog(dynamic user) async {
    final name = TextEditingController(text: (user['name'] ?? '') as String);
    final password = TextEditingController();
    String role = (user['role'] ?? 'user') as String;
    final isSelf = user['id'] == context.read<AuthProvider>().user?['id'];
    bool saving = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Edit ${user['username']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Reset password (optional)',
                    helperText: PasswordValidator.helperText,
                    helperMaxLines: 2,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: role,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Role'),
                  items: const [
                    DropdownMenuItem(value: 'user', child: Text('User')),
                    DropdownMenuItem(value: 'admin', child: Text('Admin')),
                  ],
                  onChanged: (isSelf || saving)
                      ? null
                      : (v) => setDlg(() => role = v ?? 'user'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Save',
              loadingLabel: 'Updating...',
              expanded: false,
              height: 44,
              busy: saving,
              onPressed: () async {
                final passwordError = PasswordValidator.validate(
                  password.text,
                  required: false,
                );
                if (passwordError != null) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(
                      content: Text(passwordError),
                      backgroundColor: AppTheme.danger,
                    ),
                  );
                  return;
                }
                setDlg(() => saving = true);
                final ok = await _updateUser(
                  user['id'] as int,
                  name.text,
                  role,
                  password.text,
                );
                if (!ctx.mounted) return;
                if (ok) {
                  Navigator.pop(ctx);
                } else {
                  setDlg(() => saving = false);
                }
              },
            ),
          ],
        ),
      ),
    );
    name.dispose();
    password.dispose();
  }

  Future<bool> _updateUser(
    int id,
    String name,
    String role,
    String password,
  ) async {
    final currentId = (context.read<AuthProvider>().user?['id'] as num?)?.toInt();
    try {
      if (AppConfig.isDemoMode) {
        await _store.updateDemoUser(
          id,
          name: name,
          role: role,
          password: password.isEmpty ? null : password,
          currentAdminId: currentId,
        );
      } else {
        await _api.updateUser(
          id,
          name: name,
          role: role,
          password: password.isEmpty ? null : password,
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('User updated'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_errorText(e, 'Failed to update user')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
      return false;
    }
  }

  Future<void> _deleteUser(int id, String username) async {
    final auth = context.read<AuthProvider>();
    if (id == auth.user?['id']) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot delete your own account'),
          backgroundColor: AppTheme.warning,
        ),
      );
      return;
    }
    bool deleting = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Delete User'),
          content: Text(
            'Delete "$username"? This permanently removes their account and data.',
          ),
          actions: [
            TextButton(
              onPressed: deleting ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Delete',
              loadingLabel: 'Deleting...',
              backgroundColor: AppTheme.danger,
              expanded: false,
              height: 44,
              busy: deleting,
              onPressed: () async {
                setDlg(() => deleting = true);
                final currentId = (auth.user?['id'] as num?)?.toInt();
                try {
                  if (AppConfig.isDemoMode) {
                    await _store.deleteDemoUser(id, currentAdminId: currentId);
                  } else {
                    await _api.deleteUser(id);
                  }
                  await _load();
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('User deleted'),
                        backgroundColor: AppTheme.success,
                      ),
                    );
                  }
                } catch (e) {
                  if (ctx.mounted) setDlg(() => deleting = false);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(_errorText(e, 'Failed to delete user')),
                        backgroundColor: AppTheme.danger,
                      ),
                    );
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppHeaderBar(
        title: 'Users',
        showBackButton: !widget.isRootTab,
        showAccount: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: _load,
          ),
        ],
      ),
      floatingActionButton: AppFab(
        heroTag: 'users_add',
        onPressed: _showAddDialog,
        icon: Icons.person_add_alt_1_rounded,
        label: 'Add User',
      ),
      body: R.constrain(
        context,
        child: _loading && _users.isEmpty
            ? const UsersSkeleton()
            : _error != null && _users.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.admin_panel_settings_outlined,
                            size: 56,
                            color: AppTheme.textSecondary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: AppTheme.textSecondary),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : _users.isEmpty
                    ? const Center(child: Text('No users yet'))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: Column(
                          children: [
                            if (_loading && _users.isNotEmpty)
                              const BrandedProgressBar(height: 2),
                            Expanded(
                              child: ListView.builder(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            16,
                            104 + MediaQuery.paddingOf(context).bottom,
                          ),
                          itemCount:
                              _users.length + (AppConfig.isDemoMode ? 1 : 0),
                          itemBuilder: (context, i) {
                            if (AppConfig.isDemoMode && i == 0) {
                              return Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.lavender.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                                  border: Border.all(
                                    color: AppTheme.primary.withValues(alpha: 0.2),
                                  ),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.info_outline,
                                        size: 18, color: AppTheme.primary),
                                    SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Demo Mode — user changes are saved locally on this device.',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: AppTheme.primaryDark),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            final u = _users[AppConfig.isDemoMode ? i - 1 : i];
                            final isAdmin = u['role'] == 'admin';
                            final isActive = (u['is_active'] ?? true) as bool;
                            final mustChange =
                                u['must_change_password'] == true;
                            final lastLogin = u['last_login_at']?.toString();
                            final isSelf = u['id'] ==
                                context.read<AuthProvider>().user?['id'];
                            final subtitleParts = <String>[
                              '@${u['username']}${isSelf ? ' (you)' : ''}',
                              if (!isActive) 'Disabled',
                              if (mustChange) 'Temp password',
                              if (lastLogin != null && lastLogin.isNotEmpty)
                                'Last login: ${DateFormatters.formatDate(lastLogin)}',
                            ];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: AppTheme.cardDecoration(
                                radius: AppTheme.radiusLg,
                              ),
                              child: ListTile(
                                leading: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: !isActive
                                        ? AppTheme.surfaceSubtle
                                        : (isAdmin
                                            ? AppTheme.lavender
                                            : AppTheme.vacant.withValues(alpha: 0.12)),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Center(
                                    child: Text(
                                      (u['username'] ?? '?')
                                          .toString()
                                          .substring(0, 1)
                                          .toUpperCase(),
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: !isActive
                                            ? AppTheme.textSecondary
                                            : (isAdmin
                                                ? AppTheme.primaryDark
                                                : AppTheme.vacant),
                                      ),
                                    ),
                                  ),
                                ),
                                title: Text(
                                  '${u['name'] ?? ''}'.isEmpty
                                      ? (u['username'] ?? '').toString()
                                      : '${u['name']}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  subtitleParts.join(' · '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 12.5,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AppTheme.statusChip(
                                      !isActive
                                          ? 'Disabled'
                                          : (isAdmin ? 'Admin' : 'User'),
                                      !isActive
                                          ? AppTheme.danger
                                          : (isAdmin
                                              ? AppTheme.primary
                                              : AppTheme.vacant),
                                    ),
                                    PopupMenuButton<String>(
                                      tooltip: 'User actions',
                                      onSelected: (v) {
                                        if (v == 'edit') _showEditDialog(u);
                                        if (v == 'delete') {
                                          _deleteUser(
                                            u['id'] as int,
                                            (u['username'] ?? '').toString(),
                                          );
                                        }
                                      },
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(
                                            value: 'edit', child: Text('Edit')),
                                        PopupMenuItem(
                                            value: 'delete',
                                            child: Text('Delete')),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                            ),
                          ],
                        ),
                      ),
      ),
    );
  }
}
