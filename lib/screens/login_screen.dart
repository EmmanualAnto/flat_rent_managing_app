import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_config.dart';
import '../providers/auth_provider.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/loading_button.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _obscure = true;
  bool _submitting = false;
  bool _demoSigningIn = false;
  String? _errorText;

  bool get _anyBusy => _submitting || _demoSigningIn;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_anyBusy || !_form.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final auth = context.read<AuthProvider>();
      final error = await auth.login(_user.text, _pass.text);
      if (!mounted) return;
      if (error != null) {
        setState(() => _errorText = error);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _loginDemo() async {
    if (_anyBusy) return;
    setState(() {
      _demoSigningIn = true;
      _errorText = null;
    });
    try {
      await context.read<AuthProvider>().loginDemoAdmin();
    } finally {
      if (mounted) setState(() => _demoSigningIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktopSplit = R.sw(context) >= 900;

    final heroPanel = ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.radiusXl),
      child: Stack(
        children: [
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.primaryDark,
                  AppTheme.primaryMid,
                  AppTheme.primary,
                ],
              ),
            ),
            padding: EdgeInsets.fromLTRB(
              24,
              isDesktopSplit ? 44 : 24,
              24,
              isDesktopSplit ? 44 : 26,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BrandLogo(
                  variant: BrandLogoVariant.dark,
                  onDark: true,
                  width: isDesktopSplit ? 160 : 132,
                  height: isDesktopSplit ? 160 : 132,
                ),
                const SizedBox(height: 12),
                Text(
                  'Manage properties, tenants and rent in one place',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                                      fontSize: 13.5,
                                      color: AppTheme.lavender.withValues(alpha: 0.92),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Positioned(
                              top: -28,
                              right: -24,
                              child: IgnorePointer(
                                child: Container(
                                  width: 112,
                                  height: 112,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.white.withValues(alpha: 0.06),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: -36,
                              left: -20,
                              child: IgnorePointer(
                                child: Container(
                                  width: 120,
                                  height: 120,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.white.withValues(alpha: 0.05),
                                  ),
                                ),
                              ),
                            ),
        ],
      ),
    );

    final formPanel = Container(
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusXl),
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
                            const Text(
                              'Welcome Back',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.textPrimary,
                                letterSpacing: -0.35,
                              ),
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              'Sign in with your account details',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            if (_errorText != null) ...[
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.danger.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                                  border: Border.all(
                                    color: AppTheme.danger.withValues(alpha: 0.28),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.error_outline,
                                      size: 18,
                                      color: AppTheme.danger,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _errorText!,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: AppTheme.danger,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            TextFormField(
                              controller: _user,
                              textInputAction: TextInputAction.next,
                              autocorrect: false,
                              autofillHints: const [AutofillHints.username],
                              decoration: const InputDecoration(
                                labelText: 'Username',
                                prefixIcon: Icon(Icons.person_outline),
                              ),
                              validator: (v) =>
                                  v == null || v.trim().isEmpty ? 'Required' : null,
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _pass,
                              obscureText: _obscure,
                              textInputAction: TextInputAction.done,
                              autofillHints: const [AutofillHints.password],
                              onFieldSubmitted: (_) => _submit(),
                              decoration: InputDecoration(
                                labelText: 'Password',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscure
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                  ),
                                  tooltip: _obscure
                                      ? 'Show password'
                                      : 'Hide password',
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                              validator: (v) =>
                                  v == null || v.isEmpty ? 'Required' : null,
                            ),
                            const SizedBox(height: 20),
                            LoadingButton(
                              label: 'Sign In',
                              loadingLabel: 'Signing in...',
                              icon: Icons.login,
                              backgroundColor: AppTheme.primary,
                              busy: _submitting,
                              enabled: !_demoSigningIn,
                              onPressed: _submit,
                            ),
                            if (AppConfig.isDemoMode) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: OutlinedButton.icon(
                                  onPressed: _anyBusy ? null : _loginDemo,
                                  icon: _demoSigningIn
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: AppTheme.primaryDark,
                                          ),
                                        )
                                      : const Icon(Icons.play_circle_outline, size: 18),
                                  label: Text(
                                    _demoSigningIn
                                        ? 'Opening demo...'
                                        : 'Continue as Demo Admin',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: AppTheme.lavender.withValues(alpha: 0.72),
                                    foregroundColor: AppTheme.primaryDark,
                                    side: const BorderSide(color: AppTheme.lavenderBorder),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: AppTheme.insetDecoration(
                                  radius: AppTheme.radiusSm,
                                ),
                                child: const Text(
                                  'Offline Demo Mode · Default: admin / admin123',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            const Text(
                              'Accounts are created by your administrator.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
    );

    return Scaffold(
      backgroundColor: AppTheme.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isDesktopSplit
                    ? 880
                    : (R.isTablet(context) ? 450 : R.maxWidth(context)),
              ),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  child: isDesktopSplit
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(flex: 5, child: heroPanel),
                            const SizedBox(width: 24),
                            Expanded(flex: 6, child: formPanel),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            heroPanel,
                            const SizedBox(height: 16),
                            formPanel,
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
