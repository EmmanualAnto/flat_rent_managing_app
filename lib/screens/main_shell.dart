import '../widgets/lease_rates.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../providers/auth_provider.dart';
import '../responsive.dart';
import '../services/app_navigation.dart';
import '../theme.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_loading.dart';
import '../widgets/brand_logo.dart';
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

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _index = 0;
  bool _retryingSync = false;
  bool? _sidebarCollapsedOverride;

  // Tabs are created only the first time they are opened, so startup does not
  // build every screen before the first frame.
  final Map<int, Widget> _pageCache = {};

  void _returnToHomeTab() {
    if (!mounted || _index == 0) return;
    setState(() => _index = 0);
    AppNavigationController.instance.setNonHomeTab(false);
  }

  void _selectTab(int nextIndex) {
    if (nextIndex == _index) return;
    setState(() => _index = nextIndex);
    AppNavigationController.instance.setNonHomeTab(nextIndex != 0);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppNavigationController.instance.attachMainShell(
      onNonHomeTab: _index != 0,
      returnToHome: _returnToHomeTab,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = context.read<AuthProvider>().user;
      final p=context.read<AppProvider>();
      p.bindSession('${user?['id']}').then((_)=>_notify(p));
    });
  }

  bool _notifying = false;
  Future<void> _notify(AppProvider p) async {
    if (!mounted ||
        _notifying ||
        p.loading ||
        p.refreshing ||
        !p.isOnline ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _notifying = true;
    try {
      await notifyRates(context, p);
    } finally {
      _notifying = false;
    }
  }

  @override
  void dispose() {
    AppNavigationController.instance.detachMainShell(_returnToHomeTab);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    final p = context.read<AppProvider>();
    p.refreshPeriod();
    if (ModalRoute.of(context)?.isCurrent == true) p.loadAll().then((_) => _notify(p));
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
          return isAdmin
              ? const UsersScreen(isRootTab: true)
              : const SizedBox.shrink();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final shellSync = context.select<
      AppProvider,
      ({bool refreshing, bool loading, bool isOnline})
    >(
      (p) => (
        refreshing: p.refreshing,
        loading: p.loading,
        isOnline: p.isOnline,
      ),
    );
    final authState = context.select<
      AuthProvider,
      ({bool isAdmin, bool mustChangePassword, String displayName})
    >(
      (a) => (
        isAdmin: a.isAdmin,
        mustChangePassword: a.mustChangePassword,
        displayName: a.displayName,
      ),
    );
    final isAdmin = authState.isAdmin;
    final width = R.sw(context);
    final useDesktopSidebar = width >= 1024;
    final useRail = width >= 600 && width < 1024;
    final sidebarExpanded = useDesktopSidebar &&
        !(_sidebarCollapsedOverride ?? (width < 1200));

    // Keep mobile NavigationBar focused on the 5 core workflows; admins can
    // open Users from the Account sheet on mobile or directly in tablet/desktop nav.
    final tabCount = ((useRail || useDesktopSidebar) && isAdmin) ? 6 : 5;
    final activeIndex = _index >= tabCount ? 0 : _index;
    if (activeIndex == 0 && _index != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _returnToHomeTab());
    }

    final pages = List<Widget>.generate(tabCount, (i) {
      if (i == activeIndex) return _buildPage(i, isAdmin);
      return _pageCache[i] ?? const SizedBox.shrink();
    });

    final hasBanner =
        (!shellSync.isOnline && !shellSync.refreshing) ||
        authState.mustChangePassword;

    final showBackgroundSyncBar = shellSync.refreshing && !shellSync.loading;

    final mainContent = Column(
      children: [
        if (showBackgroundSyncBar)
          const SafeArea(
            bottom: false,
            child: BrandedProgressBar(height: 2),
          ),
        if (hasBanner)
          SafeArea(
            bottom: false,
            top: !showBackgroundSyncBar,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!shellSync.isOnline && !shellSync.refreshing)
                  Material(
                    color: AppTheme.warning,
                    child: InkWell(
                      onTap: _retryingSync
                          ? null
                          : () => _retrySync(context.read<AppProvider>()),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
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
                              const Icon(
                                Icons.cloud_off,
                                size: 18,
                                color: Colors.white,
                              ),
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
                if (authState.mustChangePassword)
                  Material(
                    color: AppTheme.primaryDark,
                    child: InkWell(
                      onTap: () => showChangePasswordDialog(context),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.key_outlined,
                              size: 18,
                              color: AppTheme.lavender,
                            ),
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

    if (useDesktopSidebar) {
      return Scaffold(
        resizeToAvoidBottomInset: false,
        body: Row(
          children: [
            _DesktopSidebar(
              expanded: sidebarExpanded,
              selectedIndex: activeIndex,
              isAdmin: isAdmin,
              displayName: authState.displayName,
              roleLabel: authState.isAdmin ? 'Admin' : 'Staff',
              onSelect: _selectTab,
              onToggleExpand: () => setState(() {
                _sidebarCollapsedOverride = sidebarExpanded;
              }),
              onOpenAccount: () => showAccountSheet(context),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: mainContent),
          ],
        ),
      );
    }

    if (useRail) {
      return Scaffold(
        resizeToAvoidBottomInset: false,
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: activeIndex,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: BrandLogo(
                  variant: BrandLogoVariant.symbolLight,
                  width: 34,
                  height: 34,
                ),
              ),
              trailing: const Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: 14),
                    child: AccountMenuButton(),
                  ),
                ),
              ),
              onDestinationSelected: _selectTab,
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

    final mq = MediaQuery.of(context);
    // Keep the mobile NavigationBar anchored beneath the software keyboard
    // instead of pushing it upward. Subtract the NavigationBar's occupied
    // height (70dp + 1dp top border + bottom safe area) from viewInsets so
    // inner tab Scaffolds resize flush with the keyboard's top edge.
    final bottomBarHeight = 71.0 + mq.padding.bottom;
    final adjustedBottomInset =
        (mq.viewInsets.bottom - bottomBarHeight).clamp(0.0, double.infinity);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: MediaQuery(
        data: mq.copyWith(
          viewInsets: mq.viewInsets.copyWith(bottom: adjustedBottomInset),
        ),
        child: mainContent,
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppTheme.cardBg,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        child: NavigationBar(
          selectedIndex: activeIndex,
          elevation: 0,
          onDestinationSelected: _selectTab,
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

class _DesktopSidebar extends StatelessWidget {
  final bool expanded;
  final int selectedIndex;
  final bool isAdmin;
  final String displayName;
  final String roleLabel;
  final ValueChanged<int> onSelect;
  final VoidCallback onToggleExpand;
  final VoidCallback onOpenAccount;

  const _DesktopSidebar({
    required this.expanded,
    required this.selectedIndex,
    required this.isAdmin,
    required this.displayName,
    required this.roleLabel,
    required this.onSelect,
    required this.onToggleExpand,
    required this.onOpenAccount,
  });

  @override
  Widget build(BuildContext context) {
    final items = <({IconData icon, IconData activeIcon, String label})>[
      (icon: Icons.dashboard_outlined, activeIcon: Icons.dashboard, label: 'Home'),
      (icon: Icons.business_outlined, activeIcon: Icons.business, label: 'Properties'),
      (icon: Icons.people_outline, activeIcon: Icons.people, label: 'Tenants'),
      (icon: Icons.payments_outlined, activeIcon: Icons.payments, label: 'Payments'),
      (icon: Icons.bar_chart_outlined, activeIcon: Icons.bar_chart, label: 'Reports'),
      if (isAdmin)
        (
          icon: Icons.manage_accounts_outlined,
          activeIcon: Icons.manage_accounts,
          label: 'Users',
        ),
    ];

    final initial =
        displayName.trim().isNotEmpty ? displayName.trim()[0].toUpperCase() : 'U';

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width: expanded ? 232 : 76,
      color: AppTheme.cardBg,
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                expanded ? 16 : 12,
                16,
                expanded ? 10 : 12,
                12,
              ),
              child: Row(
                mainAxisAlignment: expanded
                    ? MainAxisAlignment.spaceBetween
                    : MainAxisAlignment.center,
                children: [
                  if (expanded)
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: BrandLogo(
                          variant: BrandLogoVariant.horizontal,
                          height: 30,
                        ),
                      ),
                    )
                  else
                    const BrandLogo(
                      variant: BrandLogoVariant.symbolLight,
                      width: 32,
                      height: 32,
                    ),
                  if (expanded)
                    IconButton(
                      tooltip: 'Collapse sidebar',
                      onPressed: onToggleExpand,
                      icon: const Icon(
                        Icons.chevron_left_rounded,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            if (!expanded)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: IconButton(
                  tooltip: 'Expand sidebar',
                  onPressed: onToggleExpand,
                  icon: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final item = items[i];
                  final selected = i == selectedIndex;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Tooltip(
                      message: expanded ? '' : item.label,
                      child: Material(
                        color: selected ? AppTheme.lavender : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                          onTap: () => onSelect(i),
                          child: Container(
                            height: 48,
                            padding: EdgeInsets.symmetric(
                              horizontal: expanded ? 14 : 0,
                            ),
                            child: Row(
                              mainAxisAlignment: expanded
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.center,
                              children: [
                                Icon(
                                  selected ? item.activeIcon : item.icon,
                                  size: 21,
                                  color: selected
                                      ? AppTheme.primary
                                      : AppTheme.textSecondary,
                                ),
                                if (expanded) ...[
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: selected
                                            ? AppTheme.primaryDark
                                            : AppTheme.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Tooltip(
                message: expanded ? 'Account' : '$displayName ($roleLabel)',
                child: Material(
                  color: AppTheme.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    onTap: onOpenAccount,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: expanded ? 10 : 8,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisAlignment: expanded
                            ? MainAxisAlignment.start
                            : MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: const BoxDecoration(
                              color: AppTheme.primary,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                          if (expanded) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    displayName.isNotEmpty ? displayName : 'User',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    roleLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.unfold_more_rounded,
                              size: 18,
                              color: AppTheme.textSecondary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
