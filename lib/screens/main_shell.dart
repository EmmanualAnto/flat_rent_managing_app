import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../providers/auth_provider.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_loading.dart';
import 'home_screen.dart';
import 'payments_screen.dart';
import 'properties_screen.dart';
import 'reports_screen.dart';
import 'tenants_screen.dart';
import 'users_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  bool _retryingSync = false;

  // Tabs are created only the first time they are opened, so startup does not
  // build every screen before the first frame.
  final Map<int, Widget> _pageCache = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = context.read<AuthProvider>().user;
      context.read<AppProvider>().bindSession('${user?['id']}');
    });
  }

  Future<void> _retrySync(AppProvider p) async {
    if (_retryingSync) return;
    setState(() => _retryingSync = true);
    try {
      await p.retrySync();
    } finally {
      if (mounted) setState(() => _retryingSync = false);
    }
  }
  Widget _buildPage(int i, bool isAdmin) {
    return _pageCache.putIfAbsent(i, () {
      switch (i) {
        case 0:
          return const HomeScreen();
        case 1:
          return const PropertiesScreen();
        case 2:
          return const TenantsScreen();
        case 3:
          return const PaymentsScreen();
        case 4:
          return const ReportsScreen();
        default:
          return isAdmin ? const UsersScreen() : const SizedBox.shrink();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final auth = context.watch<AuthProvider>();
    final isAdmin = auth.isAdmin;
    final useRail = R.isWide(context);

    // Keep mobile NavigationBar focused on the 5 core workflows; admins can
    // open Users from the Account sheet on mobile or directly in the wide rail.
    final tabCount = (useRail && isAdmin) ? 6 : 5;
    final activeIndex = _index >= tabCount ? 0 : _index;

    final pages = List<Widget>.generate(tabCount, (i) {
      if (i == activeIndex) return _buildPage(i, isAdmin);
      return _pageCache[i] ?? const SizedBox.shrink();
    });

    final hasBanner = (!p.isOnline && !p.refreshing) || auth.mustChangePassword;

    final mainContent = Column(
      children: [
        if (p.refreshing)
          const SafeArea(
            bottom: false,
            child: BrandedProgressBar(height: 2),
          ),
        if (hasBanner)
          SafeArea(
            bottom: false,
            top: !p.refreshing,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!p.isOnline && !p.refreshing)
                  Material(
                    color: AppTheme.warning,
                    child: InkWell(
                      onTap: _retryingSync ? null : () => _retrySync(p),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_retryingSync)
                              const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            else
                              const Icon(Icons.cloud_off, size: 18, color: Colors.white),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _retryingSync
                                    ? 'Retrying sync...'
                                    : 'Offline — tap to retry sync',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (auth.mustChangePassword)
                  Material(
                    color: AppTheme.primaryDark,
                    child: InkWell(
                      onTap: () => showChangePasswordDialog(context),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.key_outlined, size: 18, color: AppTheme.lavender),
                            SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'You are using a temporary password — tap to change it',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(child: IndexedStack(index: activeIndex, children: pages)),
      ],
    );

    if (useRail) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: activeIndex,
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppTheme.primaryDark, AppTheme.primary],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.apartment, color: Colors.white, size: 22),
                ),
              ),
              onDestinationSelected: (i) {
                if (i != activeIndex) setState(() => _index = i);
              },
              destinations: [
                const NavigationRailDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: Text('Home'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.business_outlined),
                  selectedIcon: Icon(Icons.business),
                  label: Text('Properties'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.people_outline),
                  selectedIcon: Icon(Icons.people),
                  label: Text('Tenants'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.payments_outlined),
                  selectedIcon: Icon(Icons.payments),
                  label: Text('Payments'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.bar_chart_outlined),
                  selectedIcon: Icon(Icons.bar_chart),
                  label: Text('Reports'),
                ),
                if (isAdmin)
                  const NavigationRailDestination(
                    icon: Icon(Icons.manage_accounts_outlined),
                    selectedIcon: Icon(Icons.manage_accounts),
                    label: Text('Users'),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: mainContent),
          ],
        ),
      );
    }

    return Scaffold(
      body: mainContent,
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppTheme.cardBg,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        child: NavigationBar(
          selectedIndex: activeIndex,
          elevation: 0,
          onDestinationSelected: (i) {
            if (i != activeIndex) setState(() => _index = i);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.business_outlined),
              selectedIcon: Icon(Icons.business),
              label: 'Properties',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: 'Tenants',
            ),
            NavigationDestination(
              icon: Icon(Icons.payments_outlined),
              selectedIcon: Icon(Icons.payments),
              label: 'Payments',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart),
              label: 'Reports',
            ),
          ],
        ),
      ),
    );
  }
}
