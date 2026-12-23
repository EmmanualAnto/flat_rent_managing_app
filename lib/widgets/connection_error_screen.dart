import 'package:flutter/material.dart';
import '../theme.dart';
import 'brand_logo.dart';

/// Branded full-screen state shown when a saved session could not be verified
/// because of a temporary problem (offline, timeout, server error). The saved
/// session is kept; the user can retry or sign in with a different account.
class ConnectionErrorScreen extends StatelessWidget {
  final VoidCallback onRetry;
  final VoidCallback onUseDifferentAccount;

  const ConnectionErrorScreen({
    super.key,
    required this.onRetry,
    required this.onUseDifferentAccount,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandLogo(
                    variant: BrandLogoVariant.symbolLight,
                    width: 64,
                    height: 64,
                  ),
                  const SizedBox(height: 20),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      color: AppTheme.lavender,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.cloud_off_rounded,
                      color: AppTheme.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Can\u2019t reach the server',
                    textAlign: TextAlign.center,
                    style: AppTheme.headingStyle(fontSize: 20),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'We couldn\u2019t verify your session. Your account is still '
                    'signed in \u2014 check your connection and try again.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Try again'),
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: onUseDifferentAccount,
                    child: const Text('Sign in with a different account'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
