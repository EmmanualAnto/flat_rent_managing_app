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
  final ApiService? api;
  final DataStore? store;

  const UsersScreen({
    super.key,
    this.isRootTab = false,
    this.api,
    this.store,
  });

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

enum _UserUpdateOutcome {
  updated,
  selfPasswordUpdated,
  sessionExpired,
  failed,
}

class _UsersScreenState extends State<UsersScreen> {
  late final ApiService _api = widget.api ?? ApiService();
  late final DataStore _store = widget.store ?? DataStore();
  List<dynamic> _users = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  static bool _isSessionExpiredError(Object e) {
    if (AppConfig.isDemoMode) return false;
    if (e is PostgrestException) {
      final code = (e.code ?? '').toUpperCase();
      if (code == '42501' || code == '403') return false;
      if (const {'28000', '401', 'PGRST301', 'PGRST302'}.contains(code)) {
        return true;
      }
      final msg = e.message.toLowerCase();
      return msg.contains('session') ||
          msg.contains('expired') ||
          msg.contains('revoked') ||
          msg.contains('not authenticated') ||
          msg.contains('unauthorized') ||
          msg.contains('invalid token');
    }
    return false;
  }

  Future<void> _redirectToLogin({
    required String notice,
    required bool isError,
  }) async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.clearSnackBars();
    if (!widget.isRootTab) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    await auth.requireReauthentication(notice: notice, isError: isError);
  }

  Future<void> _load({bool showErrorSnackBar = true}) async {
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
      if (_isSessionExpiredError(e)) {
        await _redirectToLogin(
          notice: 'Your session expired. Please sign in again.',
          isError: true,
        );
        return;
      }
      final status = e.toString();
      final pgCode = e is PostgrestException ? (e.code ?? '') : '';
      final message = (pgCode == '42501' || status.contains('403'))
          ? 'Admin access required for this page'
          : 'Failed to load users — check your connection';
      setState(() {
        _loading = false;
        _error = message;
      });
      if (showErrorSnackBar) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(content: Text(message), backgroundColor: AppTheme.danger),
          );
      }
    }
  }

  Future<void> _showAddDialog() async {
    final res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddUserDialog(
        onSubmit: (u, n, pw, r) => _createUser(u, n, pw, r),
      ),
    );
    if (!mounted) return;
    if (res == '__session_expired__') {
      await _redirectToLogin(
        notice: 'Your session expired. Please sign in again.',
        isError: true,
      );
    }
  }

  Future<String?> _createUser(
    String username,
    String name,
    String password,
    String role,
  ) async {
    if (username.trim().isEmpty || password.isEmpty) {
      return 'Username and password are required';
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
      await _load(showErrorSnackBar: false);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('User created'),
              backgroundColor: AppTheme.success,
            ),
          );
      }
      return null;
    } catch (e) {
      if (_isSessionExpiredError(e)) {
        return '__session_expired__';
      }
      return _errorText(e, 'Failed to create user');
    }
  }

  Future<void> _showEditDialog(dynamic user) async {
    final currentId =
        (context.read<AuthProvider>().user?['id'] as num?)?.toInt();
    final targetId = (user['id'] as num).toInt();
    final isSelf = targetId == currentId;

    final outcome = await showDialog<_UserUpdateOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _EditUserDialog(
        username: '${user['username'] ?? ''}',
        initialName: (user['name'] ?? '') as String,
        initialRole: (user['role'] ?? 'user') as String,
        isSelf: isSelf,
        onSubmit: (name, role, password) => _updateUser(
          targetId,
          name,
          role,
          password,
          isSelf: isSelf,
        ),
      ),
    );

    if (!mounted) return;
    if (outcome == _UserUpdateOutcome.selfPasswordUpdated) {
      await _redirectToLogin(
        notice:
            'Password updated successfully. Please sign in with your new password.',
        isError: false,
      );
    } else if (outcome == _UserUpdateOutcome.sessionExpired) {
      await _redirectToLogin(
        notice: 'Your session expired. Please sign in again.',
        isError: true,
      );
    }
  }

  Future<({_UserUpdateOutcome outcome, String? error})> _updateUser(
    int id,
    String name,
    String role,
    String password, {
    required bool isSelf,
  }) async {
    final auth = context.read<AuthProvider>();
    final currentId = (auth.user?['id'] as num?)?.toInt();
    final changingPassword = password.isNotEmpty;
    try {
      if (AppConfig.isDemoMode) {
        await _store.updateDemoUser(
          id,
          name: name,
          role: role,
          password: changingPassword ? password : null,
          currentAdminId: currentId,
        );
      } else {
        await _api.updateUser(
          id,
          name: name,
          role: role,
          password: changingPassword ? password : null,
        );
      }

      // Updating the currently logged-in account's password revokes all active
      // sessions server-side (`app_admin_update_user`). Do NOT call `_load()`
      // with the revoked token; redirect cleanly to Login with one accurate
      // confirmation banner.
      if (isSelf && changingPassword) {
        return (
          outcome: _UserUpdateOutcome.selfPasswordUpdated,
          error: null,
        );
      }

      if (isSelf) {
        await auth.refreshProfile();
      }
      await _load(showErrorSnackBar: false);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(
                changingPassword
                    ? 'User and password updated successfully.'
                    : 'User updated successfully.',
              ),
              backgroundColor: AppTheme.success,
            ),
          );
      }
      return (outcome: _UserUpdateOutcome.updated, error: null);
    } catch (e) {
      if (_isSessionExpiredError(e)) {
        return (outcome: _UserUpdateOutcome.sessionExpired, error: null);
      }
      return (
        outcome: _UserUpdateOutcome.failed,
        error: _errorText(e, 'Failed to update user'),
      );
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
                  await _load(showErrorSnackBar: false);
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('User deleted'),
                          backgroundColor: AppTheme.success,
                        ),
                      );
                  }
                } catch (e) {
                  if (_isSessionExpiredError(e)) {
                    if (ctx.mounted) Navigator.pop(ctx);
                    await _redirectToLogin(
                      notice: 'Your session expired. Please sign in again.',
                      isError: true,
                    );
                    return;
                  }
                  if (ctx.mounted) setDlg(() => deleting = false);
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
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

class _AddUserDialog extends StatefulWidget {
  final Future<String?> Function(
    String username,
    String name,
    String password,
    String role,
  ) onSubmit;

  const _AddUserDialog({required this.onSubmit});

  @override
  State<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends State<_AddUserDialog> {
  final _formKey = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  String _role = 'user';
  bool _saving = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _submitError;

  @override
  void dispose() {
    _username.dispose();
    _name.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add User'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _username,
                enabled: !_saving,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Username *'),
                onChanged: (_) {
                  if (_submitError != null) setState(() => _submitError = null);
                },
                validator: (v) {
                  final u = (v ?? '').trim();
                  if (u.isEmpty) return 'Username is required.';
                  if (!RegExp(r'^[A-Za-z0-9._-]{3,32}$').hasMatch(u)) {
                    return '3–32 characters (letters, numbers, ., -, _).';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _name,
                enabled: !_saving,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Name (optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _password,
                enabled: !_saving,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_submitError != null) setState(() => _submitError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Password *',
                  helperText: PasswordValidator.helperText,
                  helperMaxLines: 2,
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _obscurePassword
                        ? 'Show password'
                        : 'Hide password',
                    onPressed: _saving
                        ? null
                        : () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                  ),
                ),
                validator: (v) => PasswordValidator.validate(v),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _confirmPassword,
                enabled: !_saving,
                obscureText: _obscureConfirm,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_submitError != null) setState(() => _submitError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Confirm password *',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureConfirm
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _obscureConfirm
                        ? 'Show confirm password'
                        : 'Hide confirm password',
                    onPressed: _saving
                        ? null
                        : () => setState(
                            () => _obscureConfirm = !_obscureConfirm,
                          ),
                  ),
                ),
                validator: (v) {
                  if (v == null || v.isEmpty) {
                    return 'Please confirm the password.';
                  }
                  if (v != _password.text) {
                    return 'Passwords do not match.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _role,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Role'),
                items: const [
                  DropdownMenuItem(value: 'user', child: Text('User')),
                  DropdownMenuItem(value: 'admin', child: Text('Admin')),
                ],
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _role = v ?? 'user'),
              ),
              if (_submitError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _submitError!,
                  style: const TextStyle(
                    color: AppTheme.danger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        LoadingButton(
          label: 'Create',
          loadingLabel: 'Adding user...',
          expanded: false,
          height: 44,
          busy: _saving,
          onPressed: () async {
            if (!_formKey.currentState!.validate()) return;
            setState(() {
              _saving = true;
              _submitError = null;
            });
            final err = await widget.onSubmit(
              _username.text,
              _name.text,
              _password.text,
              _role,
            );
            if (!context.mounted) return;
            if (err == null) {
              Navigator.pop(context, 'created');
            } else if (err == '__session_expired__') {
              Navigator.pop(context, '__session_expired__');
            } else {
              setState(() {
                _saving = false;
                _submitError = err;
              });
            }
          },
        ),
      ],
    );
  }
}

class _EditUserDialog extends StatefulWidget {
  final String username;
  final String initialName;
  final String initialRole;
  final bool isSelf;
  final Future<({_UserUpdateOutcome outcome, String? error})> Function(
    String name,
    String role,
    String password,
  ) onSubmit;

  const _EditUserDialog({
    required this.username,
    required this.initialName,
    required this.initialRole,
    required this.isSelf,
    required this.onSubmit,
  });

  @override
  State<_EditUserDialog> createState() => _EditUserDialogState();
}

class _EditUserDialogState extends State<_EditUserDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  late String _role = widget.initialRole;
  bool _saving = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _submitError;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Edit ${widget.username}'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                enabled: !_saving,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _password,
                enabled: !_saving,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => setState(() => _submitError = null),
                decoration: InputDecoration(
                  labelText: 'Reset password (optional)',
                  helperText: PasswordValidator.helperText,
                  helperMaxLines: 2,
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _obscurePassword
                        ? 'Show password'
                        : 'Hide password',
                    onPressed: _saving
                        ? null
                        : () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                  ),
                ),
                validator: (v) =>
                    PasswordValidator.validate(v, required: false),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _confirmPassword,
                enabled: !_saving,
                obscureText: _obscureConfirm,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_submitError != null) setState(() => _submitError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Confirm new password',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureConfirm
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _obscureConfirm
                        ? 'Show confirm password'
                        : 'Hide confirm password',
                    onPressed: _saving
                        ? null
                        : () => setState(
                            () => _obscureConfirm = !_obscureConfirm,
                          ),
                  ),
                ),
                validator: (v) {
                  if (_password.text.isEmpty) {
                    if (v != null && v.isNotEmpty) {
                      return 'Enter the new password above first.';
                    }
                    return null;
                  }
                  if (v == null || v.isEmpty) {
                    return 'Please confirm the new password.';
                  }
                  if (v != _password.text) {
                    return 'Passwords do not match.';
                  }
                  return null;
                },
              ),
              if (widget.isSelf && _password.text.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.lavender.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    border: Border.all(color: AppTheme.lavenderBorder),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: AppTheme.primaryDark,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Updating your own password will sign you out so you can sign in with your new password.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: AppTheme.primaryDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _role,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Role'),
                items: const [
                  DropdownMenuItem(value: 'user', child: Text('User')),
                  DropdownMenuItem(value: 'admin', child: Text('Admin')),
                ],
                onChanged: (widget.isSelf || _saving)
                    ? null
                    : (v) => setState(() => _role = v ?? 'user'),
              ),
              if (_submitError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _submitError!,
                  style: const TextStyle(
                    color: AppTheme.danger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        LoadingButton(
          label: 'Save',
          loadingLabel: 'Updating...',
          expanded: false,
          height: 44,
          busy: _saving,
          onPressed: () async {
            if (!_formKey.currentState!.validate()) return;
            setState(() {
              _saving = true;
              _submitError = null;
            });
            final res = await widget.onSubmit(
              _name.text,
              _role,
              _password.text,
            );
            if (!context.mounted) return;
            if (res.outcome == _UserUpdateOutcome.updated ||
                res.outcome == _UserUpdateOutcome.selfPasswordUpdated ||
                res.outcome == _UserUpdateOutcome.sessionExpired) {
              Navigator.pop(context, res.outcome);
            } else {
              setState(() {
                _saving = false;
                _submitError = res.error ?? 'Failed to update user.';
              });
            }
          },
        ),
      ],
    );
  }
}
