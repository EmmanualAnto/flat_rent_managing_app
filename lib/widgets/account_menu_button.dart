import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_config.dart';
import '../providers/app_provider.dart';
import '../providers/auth_provider.dart';
import '../responsive.dart';
import '../screens/users_screen.dart';
import '../theme.dart';
import '../utils/password_validator.dart';
import 'brand_logo.dart';
import 'loading_button.dart';

/// Shared AppBar account button (`48x48dp`) that opens the Account & Actions
/// bottom sheet (profile, change password, admin user management, demo reset,
/// and sign out).
class AccountMenuButton extends StatelessWidget {
  final VoidCallback? onManageUsers;
  const AccountMenuButton({super.key, this.onManageUsers});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final name = auth.displayName.trim();
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'U';

    return IconButton(
      tooltip: 'Account',
      onPressed: () => showAccountSheet(context, onManageUsers: onManageUsers),
      icon: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: AppTheme.lavender,
          shape: BoxShape.circle,
          border: Border.all(
            color: AppTheme.lavenderBorder,
          ),
        ),
        child: Center(
          child: Text(
            initial,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.primaryDark,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAccountSheet(
  BuildContext context, {
  VoidCallback? onManageUsers,
}) async {
  final auth = context.read<AuthProvider>();
  final app = context.read<AppProvider>();

  await R.showAdaptiveSheetOrDialog<void>(
    context,
    maxDialogWidth: 460,
    builder: (sheetCtx) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!R.isTablet(context)) AppTheme.sheetHandle(),
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: BrandLogo(
                  variant: BrandLogoVariant.horizontal,
                  height: 28,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: AppTheme.insetDecoration(),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [AppTheme.primaryDark, AppTheme.primary],
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          auth.displayName.isNotEmpty
                              ? auth.displayName[0].toUpperCase()
                              : 'U',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.displayName.isNotEmpty ? auth.displayName : 'User',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '@${auth.username}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppTheme.statusChip(
                      auth.isAdmin ? 'Admin' : 'User',
                      auth.isAdmin ? AppTheme.primary : AppTheme.vacant,
                    ),
                  ],
                ),
              ),
              if (AppConfig.isDemoMode) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.lavender.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    border: Border.all(
                      color: AppTheme.primary.withValues(alpha: 0.18),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.offline_pin_outlined, size: 18, color: AppTheme.primary),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Offline Demo Mode — changes stay on this device',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: AppTheme.primaryDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _sheetActionTile(
                icon: Icons.key_outlined,
                iconColor: AppTheme.primary,
                iconBg: AppTheme.lavender,
                title: 'Change Password',
                onTap: () {
                  Navigator.pop(sheetCtx);
                  showChangePasswordDialog(context);
                },
              ),
              if (auth.isAdmin)
                _sheetActionTile(
                  icon: Icons.manage_accounts_outlined,
                  iconColor: AppTheme.primary,
                  iconBg: AppTheme.lavender,
                  title: 'Manage Users',
                  subtitle: 'Add or edit staff accounts',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    if (onManageUsers != null) {
                      onManageUsers();
                    } else {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const UsersScreen()),
                      );
                    }
                  },
                ),
              if (AppConfig.isDemoMode)
                _sheetActionTile(
                  icon: Icons.restart_alt,
                  iconColor: AppTheme.warning,
                  iconBg: AppTheme.warning.withValues(alpha: 0.12),
                  title: 'Reset Demo Data',
                  subtitle: 'Restore original sample records',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _confirmResetDemoData(context, app, auth);
                  },
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Divider(),
              ),
              _sheetActionTile(
                icon: Icons.logout,
                iconColor: AppTheme.danger,
                iconBg: AppTheme.danger.withValues(alpha: 0.1),
                title: 'Sign Out',
                titleColor: AppTheme.danger,
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await auth.logout();
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _sheetActionTile({
  required IconData icon,
  required Color iconColor,
  required Color iconBg,
  required String title,
  String? subtitle,
  Color titleColor = AppTheme.textPrimary,
  required VoidCallback onTap,
}) {
  return ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radiusMd)),
    leading: AppTheme.iconBadge(icon, color: iconColor, background: iconBg, size: 40, iconSize: 20),
    title: Text(
      title,
      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: titleColor),
    ),
    subtitle: subtitle != null
        ? Text(subtitle, style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary))
        : null,
    trailing: Icon(Icons.chevron_right, size: 20, color: AppTheme.textSecondary.withValues(alpha: 0.7)),
    onTap: onTap,
  );
}

Future<void> showChangePasswordDialog(BuildContext context) async {
  final auth = context.read<AuthProvider>();
  final changed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ChangePasswordDialog(auth: auth),
  );
  if (changed == true && context.mounted) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Password updated'),
          backgroundColor: AppTheme.success,
        ),
      );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  final AuthProvider auth;
  const _ChangePasswordDialog({required this.auth});

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _obscureCurrent = true;
  bool _obscureNext = true;
  bool _obscureConfirm = true;
  String? _submitError;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change Password'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _current,
                enabled: !_saving,
                obscureText: _obscureCurrent,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Current password',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureCurrent
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _obscureCurrent
                        ? 'Show current password'
                        : 'Hide current password',
                    onPressed: _saving
                        ? null
                        : () => setState(
                            () => _obscureCurrent = !_obscureCurrent,
                          ),
                  ),
                ),
                validator: (v) =>
                    v == null || v.isEmpty ? 'Enter your current password' : null,
                onChanged: (_) {
                  if (_submitError != null) setState(() => _submitError = null);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _next,
                enabled: !_saving,
                obscureText: _obscureNext,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'New password',
                  helperText: PasswordValidator.helperText,
                  helperMaxLines: 2,
                  prefixIcon: const Icon(Icons.key_outlined),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureNext
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _obscureNext
                        ? 'Show new password'
                        : 'Hide new password',
                    onPressed: _saving
                        ? null
                        : () => setState(() => _obscureNext = !_obscureNext),
                  ),
                ),
                validator: (v) => PasswordValidator.validate(v),
                onChanged: (_) {
                  if (_submitError != null) setState(() => _submitError = null);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _confirm,
                enabled: !_saving,
                obscureText: _obscureConfirm,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Confirm new password',
                  prefixIcon: const Icon(Icons.check_circle_outline),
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
                  if (v == null || v.isEmpty) return 'Confirm your new password';
                  if (v != _next.text) return 'Passwords do not match';
                  return null;
                },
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
          onPressed: _saving ? null : () => Navigator.pop(context, false),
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
            final error = await widget.auth.changePassword(
              _current.text,
              _next.text,
            );
            if (!context.mounted) return;
            if (error != null) {
              setState(() {
                _saving = false;
                _submitError = error;
              });
              return;
            }
            Navigator.pop(context, true);
          },
        ),
      ],
    );
  }
}

Future<void> _confirmResetDemoData(
  BuildContext context,
  AppProvider app,
  AuthProvider auth,
) async {
  bool resetting = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) => AlertDialog(
        title: const Text('Reset Demo Data'),
        content: const Text(
          'Discard local demo edits and restore the original sample dataset?',
        ),
        actions: [
          TextButton(
            onPressed: resetting ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          LoadingButton(
            label: 'Reset',
            loadingLabel: 'Resetting...',
            backgroundColor: AppTheme.warning,
            expanded: false,
            height: 44,
            busy: resetting,
            onPressed: () async {
              setDlg(() => resetting = true);
              try {
                await app.resetDemoData();
                await auth.loginDemoAdmin();
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Demo data restored to defaults'),
                    backgroundColor: AppTheme.success,
                  ),
                );
              } catch (_) {
                if (ctx.mounted) setDlg(() => resetting = false);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not reset demo data'),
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
