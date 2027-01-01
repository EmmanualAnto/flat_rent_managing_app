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
  bool _submittedOnce = false;
  String? _errorText;

  bool get _anyBusy => _submitting || _demoSigningIn;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _clearBannersOnEdit() {
    if (_errorText != null) {
      setState(() => _errorText = null);
    }
    final auth = context.read<AuthProvider>();
    if (auth.sessionNotice != null) {
      auth.clearSessionNotice();
    }
  }

  Future<void> _submit() async {
    if (_anyBusy) return;
    setState(() => _submittedOnce = true);
    if (!_form.currentState!.validate()) return;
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

  InputDecoration _inputDecoration({
    required String label,
    required String hint,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      hintStyle: const TextStyle(
        fontSize: 13.5,
        color: Color(0xFF9498B3),
        fontWeight: FontWeight.w400,
      ),
      filled: true,
      fillColor: AppTheme.inputFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      prefixIcon: Icon(prefixIcon, size: 20, color: AppTheme.textSecondary),
      suffixIcon: suffixIcon,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.primary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.danger, width: 1.6),
      ),
    );
  }

  Widget _buildDesktopBrandPanel() {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.primaryDark,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppTheme.primaryDark,
            Color(0xFF28237A),
          ],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 38, vertical: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.apartment_rounded,
                      size: 13,
                      color: AppTheme.lavender,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'PROPERTY MANAGEMENT',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.9,
                        color: AppTheme.lavender,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              const Center(
                child: BrandLogo(
                  variant: BrandLogoVariant.dark,
                  onDark: true,
                  width: 140,
                  height: 140,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Simple, accurate rent and property operations.',
                style: AppTheme.headingStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ).copyWith(height: 1.3),
              ),
              const SizedBox(height: 8),
              Text(
                'Manage buildings, leases, rent collection and monthly statements from one workspace.',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: AppTheme.lavender.withValues(alpha: 0.84),
                ),
              ),
              const SizedBox(height: 24),
              const _FeatureBullet(
                icon: Icons.domain_outlined,
                title: 'Properties & Units',
                subtitle: 'Track buildings, occupancy and lease schedules',
              ),
              const SizedBox(height: 14),
              const _FeatureBullet(
                icon: Icons.receipt_long_outlined,
                title: 'Rent & Advance Ledger',
                subtitle: 'Handle partial payments, credits and receipts',
              ),
              const SizedBox(height: 14),
              const _FeatureBullet(
                icon: Icons.assessment_outlined,
                title: 'Monthly Reports',
                subtitle: 'Generate clean PDF and Excel rent statements',
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Container(
              padding: const EdgeInsets.only(top: 14),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 15,
                    color: AppTheme.lavender.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Protected account-isolated access',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.lavender.withValues(alpha: 0.82),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactBrandHeader({required bool isTablet}) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppTheme.primaryDark,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppTheme.primaryDark,
            Color(0xFF28237A),
          ],
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        isTablet ? 28 : 20,
        isTablet ? 28 : 22,
        isTablet ? 28 : 20,
        isTablet ? 26 : 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          BrandLogo(
            variant: BrandLogoVariant.dark,
            onDark: true,
            width: isTablet ? 104 : 88,
            height: isTablet ? 104 : 88,
          ),
          const SizedBox(height: 10),
          Text(
            'Manage properties, tenants and rent in one place',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: isTablet ? 13.5 : 12.5,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: AppTheme.lavender.withValues(alpha: 0.88),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBanner({
    required String message,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormPanel({
    required bool isDesktopSplit,
    required bool isTablet,
    required String? sessionNotice,
    required bool sessionNoticeIsError,
  }) {
    final horizontalPad = isDesktopSplit ? 40.0 : (isTablet ? 28.0 : 20.0);
    final verticalPad = isDesktopSplit ? 42.0 : (isTablet ? 28.0 : 22.0);

    return Container(
      color: AppTheme.cardBg,
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPad,
        vertical: verticalPad,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Welcome Back',
            style: AppTheme.headingStyle(
              fontSize: isDesktopSplit ? 24 : 21,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Sign in with your account details',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: AppTheme.textSecondary,
            ),
          ),
          if (sessionNotice != null && _errorText == null) ...[
            const SizedBox(height: 16),
            _buildBanner(
              message: sessionNotice,
              color: sessionNoticeIsError ? AppTheme.warning : AppTheme.success,
              icon: sessionNoticeIsError
                  ? Icons.info_outline_rounded
                  : Icons.check_circle_outline_rounded,
            ),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 16),
            _buildBanner(
              message: _errorText!,
              color: AppTheme.danger,
              icon: Icons.error_outline_rounded,
            ),
          ],
          SizedBox(height: isDesktopSplit ? 24 : 18),
          TextFormField(
            controller: _user,
            enabled: !_anyBusy,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.username],
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: AppTheme.textPrimary,
            ),
            onChanged: (_) => _clearBannersOnEdit(),
            decoration: _inputDecoration(
              label: 'Username',
              hint: 'Enter your username',
              prefixIcon: Icons.person_outline_rounded,
            ),
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Required' : null,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _pass,
            enabled: !_anyBusy,
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.password],
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: AppTheme.textPrimary,
            ),
            onChanged: (_) => _clearBannersOnEdit(),
            onFieldSubmitted: (_) => _submit(),
            decoration: _inputDecoration(
              label: 'Password',
              hint: 'Enter your password',
              prefixIcon: Icons.lock_outline_rounded,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                tooltip: _obscure ? 'Show password' : 'Hide password',
                onPressed: _anyBusy
                    ? null
                    : () => setState(() => _obscure = !_obscure),
              ),
            ),
            validator: (v) => v == null || v.isEmpty ? 'Required' : null,
          ),
          SizedBox(height: isDesktopSplit ? 24 : 20),
          LoadingButton(
            label: 'Sign In',
            loadingLabel: 'Signing in...',
            icon: Icons.login_rounded,
            backgroundColor: AppTheme.primary,
            height: 50,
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
                    : const Icon(Icons.play_circle_outline_rounded, size: 18),
                label: Text(
                  _demoSigningIn
                      ? 'Opening demo...'
                      : 'Continue as Demo Admin',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.lavender.withValues(alpha: 0.65),
                  foregroundColor: AppTheme.primaryDark,
                  side: const BorderSide(color: AppTheme.lavenderBorder),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: AppTheme.insetDecoration(radius: AppTheme.radiusSm),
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
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.only(top: 14),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppTheme.border)),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.admin_panel_settings_outlined,
                  size: 14,
                  color: AppTheme.textSecondary,
                ),
                SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Accounts are created by your administrator.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final noticeState = context.select<
      AuthProvider,
      ({String? notice, bool isError})
    >(
      (a) => (
        notice: a.sessionNotice,
        isError: a.sessionNoticeIsError,
      ),
    );

    final width = R.sw(context);
    final isDesktopSplit = width >= 960;
    final isTablet = width >= 600 && width < 960;

    final cardDecoration = BoxDecoration(
      color: AppTheme.cardBg,
      borderRadius: BorderRadius.circular(isDesktopSplit ? 24 : AppTheme.radiusXl),
      border: Border.all(color: AppTheme.border),
      boxShadow: [
        BoxShadow(
          color: AppTheme.primaryDark.withValues(alpha: 0.06),
          blurRadius: 30,
          offset: const Offset(0, 12),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: AppTheme.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.symmetric(
              horizontal: isDesktopSplit ? 32 : (isTablet ? 24 : 16),
              vertical: isDesktopSplit ? 32 : 20,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isDesktopSplit
                    ? 940
                    : (isTablet ? 460 : R.maxWidth(context)),
              ),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  autovalidateMode: _submittedOnce
                      ? AutovalidateMode.onUserInteraction
                      : AutovalidateMode.disabled,
                  child: Container(
                    decoration: cardDecoration,
                    clipBehavior: Clip.antiAlias,
                    child: isDesktopSplit
                        ? IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 46,
                                  child: _buildDesktopBrandPanel(),
                                ),
                                Expanded(
                                  flex: 54,
                                  child: _buildFormPanel(
                                    isDesktopSplit: true,
                                    isTablet: false,
                                    sessionNotice: noticeState.notice,
                                    sessionNoticeIsError: noticeState.isError,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildCompactBrandHeader(isTablet: isTablet),
                              _buildFormPanel(
                                isDesktopSplit: false,
                                isTablet: isTablet,
                                sessionNotice: noticeState.notice,
                                sessionNoticeIsError: noticeState.isError,
                              ),
                            ],
                          ),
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

class _FeatureBullet extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _FeatureBullet({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Icon(icon, size: 17, color: AppTheme.lavender),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: AppTheme.lavender.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
