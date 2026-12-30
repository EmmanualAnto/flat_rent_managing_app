import '../widgets/lease_rates.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/receipt_service.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import '../utils/error_mapper.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/document_attachments.dart';
import '../widgets/edit_tenant_dialog.dart';
import '../widgets/loading_button.dart';
import '../widgets/rent_receipt_widget.dart';
import '../widgets/screen_skeletons.dart';
import 'collect_rent_screen.dart';

class TenantDetailsScreen extends StatelessWidget {
  final int tenantId;
  const TenantDetailsScreen({super.key, required this.tenantId});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final t = p.getTenant(tenantId);
    if (t == null) {
      if (p.loading) {
        return const Scaffold(
          appBar: AppHeaderBar(title: 'Tenant Details'),
          body: TenantDetailsSkeleton(),
        );
      }
      return const Scaffold(
        appBar: AppHeaderBar(title: 'Tenant'),
        body: Center(child: Text('Tenant not found')),
      );
    }

    final leases = p.getLeasesByTenant(tenantId);
    Lease? activeLease;
    try {
      activeLease = leases.firstWhere((l) => l.moveOutDate == null);
    } catch (_) {}

    if (activeLease != null &&
        (activeLease.flatNumber == null ||
            activeLease.flatNumber!.isEmpty ||
            activeLease.buildingName == null ||
            activeLease.buildingName!.isEmpty)) {
      final flat = p.getFlat(activeLease.flatId);
      final building = flat != null ? p.getBuilding(flat.buildingId) : null;
      activeLease = activeLease.copyWith(
        tenantName: t.name,
        tenantPhone: t.phone,
        flatNumber: activeLease.flatNumber ?? (flat?.flatNumber ?? ''),
        buildingName: activeLease.buildingName ?? (building?.buildingName ?? ''),
        buildingId: building?.id ?? activeLease.buildingId,
      );
    }

    final displayName = t.name.isNotEmpty ? t.name : 'Unnamed Tenant';
    final initial = t.name.trim().isNotEmpty ? t.name.trim()[0].toUpperCase() : '?';
    final isActive = activeLease != null;
    final flatSubtitle = activeLease != null
        ? [
            if (activeLease.flatNumber?.isNotEmpty == true)
              'Flat ${activeLease.flatNumber}',
            if (activeLease.buildingName?.isNotEmpty == true)
              activeLease.buildingName!,
          ].join(' · ')
        : (leases.isNotEmpty ? 'Moved Out' : 'No Lease');

    return Scaffold(
      appBar: AppHeaderBar(
        title: t.name.isNotEmpty ? t.name : 'Tenant Details',
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit Tenant',
            onPressed: () => showEditTenantDialog(context, t),
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (v) {
              if (v == 'delete') _deleteTenant(context, t, p);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(Icons.delete_outline, size: 20, color: AppTheme.danger),
                  title: Text('Delete Tenant', style: TextStyle(color: AppTheme.danger)),
                  dense: true,
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          child: R.constrain(
            context,
            child: Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: AppTheme.heroDecoration(radius: AppTheme.radiusLg),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Center(
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: -0.25,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  flatSubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppTheme.lavender.withValues(alpha: 0.9),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? AppTheme.success.withValues(alpha: 0.25)
                                  : Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              isActive ? 'Active' : 'Inactive',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (t.phone.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.phone,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.lavender.withValues(alpha: 0.95),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Call ${t.phone}',
                              onPressed: () => WhatsAppHelper.callPhone(phone: t.phone),
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.white.withValues(alpha: 0.14),
                              ),
                              icon: const Icon(Icons.phone_outlined, color: Colors.white, size: 19),
                            ),
                            if (activeLease != null) ...[
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: 'Notify Tenant',
                                onPressed: () => _notify(context, t, activeLease!),
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                                ),
                                icon: const Icon(Icons.chat_outlined, color: Colors.white, size: 19),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (_, constraints) {
                    final leftCol = Column(
                      children: [
                        _infoCard(
                          'Contact Information',
                          icon: Icons.contact_mail_outlined,
                          children: [
                            _phoneRow(context, 'Phone', t.phone),
                            if (t.phone2.isNotEmpty)
                              _phoneRow(context, 'Alternate Phone', t.phone2),
                            if (t.ksebNo.isNotEmpty) _row('KSEB Consumer No', t.ksebNo),
                            if (t.address.isNotEmpty) _row('Address', t.address),
                          ],
                        ),
                        if (activeLease != null) ..._buildLeaseSection(context, t, activeLease),
                        _DocumentSection(tenant: t),
                      ],
                    );

                    final rightCol = leases.isEmpty
                        ? null
                        : Column(
                            children: [
                              _infoCard(
                                'Lease History',
                                icon: Icons.history_edu_outlined,
                                children: leases.map((l) {
                                  String flatLabel = l.flatNumber ?? '';
                                  String bldLabel = l.buildingName ?? '';
                                  if (flatLabel.isEmpty || bldLabel.isEmpty) {
                                    final flat = p.getFlat(l.flatId);
                                    if (flat != null) {
                                      if (flatLabel.isEmpty) flatLabel = flat.flatNumber;
                                      final bld = p.getBuilding(flat.buildingId);
                                      if (bldLabel.isEmpty) bldLabel = bld?.buildingName ?? '';
                                    }
                                  }
                                  final historicalDue = l.moveOutDate != null
                                      ? p.computeLeaseDues(l).pendingRent
                                      : 0.0;
                                  return Column(children:[ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      '${flatLabel.isNotEmpty ? 'Flat $flatLabel' : '-'} · ${bldLabel.isNotEmpty ? bldLabel : '-'}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${DateFormatters.formatDate(l.leaseStart)} → ${DateFormatters.formatDate(l.leaseEnd)} · Deposit ₹${l.securityDeposit.toStringAsFixed(0)}'
                                      '${l.advanceMonths > 0 ? ' · ${l.advanceMonths}m adv' : ''} · '
                                      '${l.moveOutDate != null ? 'Moved out ${DateFormatters.formatDate(l.moveOutDate)}' : 'Active'}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                    trailing: Text(
                                      '₹${p.rentFor(l).toStringAsFixed(0)}',
                                      style: AppTheme.moneyStyle(
                                        fontSize: 14,
                                        color: AppTheme.primaryDark,
                                      ),
                                    ),
                                  ),
                                  if(historicalDue>0.005 && l.id!=null)
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: Padding(
                                        padding: const EdgeInsets.only(bottom: 6),
                                        child: OutlinedButton.icon(
                                          onPressed: () => Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => CollectRentScreen(
                                                leaseId: l.id!,
                                                tenantName: t.name,
                                                flatNo: flatLabel,
                                                collectTotalPending: true,
                                              ),
                                            ),
                                          ),
                                          icon: const Icon(Icons.payments_outlined, size: 16),
                                          label: Text('Settle Pending (₹${moneyInput(historicalDue)})'),
                                        ),
                                      ),
                                    ),
                                  if(l.moveOutDate!=null) LeaseRates(l)]);
                                }).toList(),
                              ),
                              _infoCard(
                                'Payment History',
                                icon: Icons.receipt_long_outlined,
                                children: [
                                  _PaymentHistory(leases: leases),
                                ],
                              ),
                            ],
                          );

                    if (constraints.maxWidth >= 880 && rightCol != null) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 5, child: leftCol),
                          const SizedBox(width: 16),
                          Expanded(flex: 6, child: rightCol),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        leftCol,
                        ?rightCol,
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _infoCard(
    String title, {
    IconData? icon,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppTheme.sectionHeader(title, icon: icon),
          const Divider(),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );
  }

  Widget _phoneRow(BuildContext context, String label, String phone) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: AppTheme.textSecondary, fontSize: 12)),
                Text(phone,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        color: AppTheme.textPrimary)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Call $phone',
            style: IconButton.styleFrom(backgroundColor: AppTheme.lavender),
            onPressed: () => WhatsAppHelper.callPhone(phone: phone),
            icon: const Icon(Icons.phone_outlined, color: AppTheme.primary, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value,
      {Color? valueColor, bool isMoney = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(label,
                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13.5)),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: isMoney
                  ? AppTheme.moneyStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: valueColor ?? AppTheme.textPrimary,
                    )
                  : TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: valueColor ?? AppTheme.textPrimary,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _notify(BuildContext ctx, Tenant t, Lease lease) {
    WhatsAppHelper.showNotifySheet(ctx, tenant: t, lease: lease);
  }

  List<Widget> _buildLeaseSection(BuildContext ctx, Tenant t, Lease al) {
    final provider = ctx.read<AppProvider>();
    final dues = provider.computeLeaseDues(al);
    final pendingRent = dues.pendingRent;
    final advanceAmount = dues.advanceAmount;
    final monthlyRent = provider.rentFor(al);

    return [
      _infoCard(
        'Current Lease & Rent',
        icon: Icons.assignment_outlined,
        children: [
          _row('Flat', al.flatNumber ?? '-'),
          _row('Building', al.buildingName ?? '-'),
          _row('Monthly Rent', '₹${monthlyRent.toStringAsFixed(0)}', isMoney: true),
          LeaseRates(provider.getLease(al.id!)!),
          _row('Security Deposit', '₹${al.securityDeposit.toStringAsFixed(0)}',
              isMoney: true),
          if (al.advanceMonths > 0) _row('Advance Months', '${al.advanceMonths} mo'),
          _row('Lease Period', '${DateFormatters.formatDate(al.leaseStart)} → ${DateFormatters.formatDate(al.leaseEnd)}'),
          if (al.moveOutDate != null) _row('Move Out Date', DateFormatters.formatDate(al.moveOutDate!)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
            child: Column(
              children: [
                _row(
                  'Pending Rent',
                  '₹${pendingRent.toStringAsFixed(0)}',
                  isMoney: true,
                  valueColor: pendingRent > 0 ? AppTheme.danger : AppTheme.success,
                ),
                const Divider(),
                _row(
                  'Advance Credit',
                  '₹${advanceAmount.toStringAsFixed(0)}',
                  isMoney: true,
                  valueColor:
                      advanceAmount > 0 ? AppTheme.info : AppTheme.textSecondary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (_, constraints) {
              final collectBtn = ElevatedButton.icon(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => CollectRentScreen(
                      leaseId: al.id!,
                      tenantName: t.name,
                      flatNo: al.flatNumber ?? '',
                    ),
                  ),
                ),
                icon: const Icon(Icons.payments, size: 18),
                label: const Text(
                  'Collect Rent',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
              );
              final notifyBtn = OutlinedButton.icon(
                onPressed: () => _notify(ctx, t, al),
                icon: const Icon(Icons.notifications_outlined, size: 18),
                label: const Text(
                  'Notify',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              );
              final stackThreshold =
                  MediaQuery.textScalerOf(ctx).scale(1) > 1.15 ? 350.0 : 310.0;
              if (constraints.maxWidth < stackThreshold) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    collectBtn,
                    const SizedBox(height: 10),
                    notifyBtn,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: collectBtn),
                  const SizedBox(width: 10),
                  Expanded(child: notifyBtn),
                ],
              );
            },
          ),
          if (al.moveOutDate == null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _moveOut(ctx, al, provider),
                icon: const Icon(Icons.exit_to_app, size: 18),
                label: const Text('Move Out Tenant'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.danger,
                  side: BorderSide(color: AppTheme.danger.withValues(alpha: 0.45)),
                ),
              ),
            ),
          ],
        ],
      ),
      if (t.amenities.isNotEmpty)
        _infoCard(
          'Amenities',
          icon: Icons.chair_outlined,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: t.amenities.map((a) {
                final name = a['name'] as String? ?? '';
                final count = a['count'] as int? ?? 1;
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.lavender,
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    border: Border.all(
                        color: AppTheme.primary.withValues(alpha: 0.2)),
                  ),
                  child: Text(
                    '$name × $count',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryDark,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
    ];
  }

  void _moveOut(BuildContext ctx, Lease lease, AppProvider p) {
    final tenant = p.getTenant(lease.tenantId);
    final hasAmenities = tenant != null && tenant.amenities.isNotEmpty;
    bool movingOut = false;

    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Move Out Tenant'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Confirm move out for ${lease.tenantName ?? tenant?.name ?? 'tenant'} from Flat ${lease.flatNumber ?? '-'}?',
                ),
                const SizedBox(height: 10),
                Text(
                  'Security Deposit: ₹${lease.securityDeposit.toStringAsFixed(0)}',
                  style: AppTheme.moneyStyle(fontSize: 14),
                ),
                if (hasAmenities) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Amenities to verify:',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  ...tenant.amenities.map((a) {
                    final name = a['name'] as String? ?? '';
                    final count = a['count'] as int? ?? 1;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle_outline,
                              size: 16, color: AppTheme.warning),
                          const SizedBox(width: 8),
                          Text('$name × $count', style: const TextStyle(fontSize: 13)),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: movingOut ? null : () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Confirm Move Out',
              loadingLabel: 'Moving out...',
              icon: Icons.check_circle,
              backgroundColor: AppTheme.danger,
              expanded: false,
              busy: movingOut,
              onPressed: () async {
                setDlg(() => movingOut = true);
                try {
                  await p.moveOut(
                    lease.id!,
                    isoDay(indiaNow()),
                  );
                  if (!dCtx.mounted) return;
                  Navigator.pop(dCtx);
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(
                      content: Text(
                        p.isOnline
                            ? 'Tenant moved out'
                            : 'Moved out offline — queued for sync',
                      ),
                      backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
                    ),
                  );
        } catch (e) {
          if (dCtx.mounted) setDlg(() => movingOut = false);
          if (ctx.mounted) {
            ScaffoldMessenger.of(ctx).showSnackBar(
              SnackBar(
                content: Text(ErrorMapper.friendly(e)),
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

  void _deleteTenant(BuildContext ctx, Tenant t, AppProvider p) {
    final check = p.checkTenantDeletion(t.id!);
    if (!check.allowed) {
      showDialog(
        context: ctx,
        builder: (dCtx) => AlertDialog(
          title: const Text('Cannot Delete Tenant'),
          content: Text(check.reason ?? 'This tenant cannot be deleted right now.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final displayName = t.name.isNotEmpty ? t.name : 'this tenant';
    bool deleting = false;
    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Delete Tenant'),
          content: Text('Permanently delete $displayName? This cannot be undone.'),
          actions: [
            TextButton(
              onPressed: deleting ? null : () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Delete',
              loadingLabel: 'Deleting...',
              icon: Icons.delete,
              backgroundColor: AppTheme.danger,
              expanded: false,
              busy: deleting,
              onPressed: () async {
                setDlg(() => deleting = true);
                try {
                  await p.deleteTenant(t.id!);
                  if (!dCtx.mounted) return;
                  Navigator.pop(dCtx);
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx, true);
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Tenant deleted'),
                      backgroundColor: AppTheme.success,
                    ),
                  );
                } catch (e) {
                  if (dCtx.mounted) setDlg(() => deleting = false);
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(ErrorMapper.friendly(e)),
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
}

class _DocumentSection extends StatelessWidget {
  final Tenant tenant;
  const _DocumentSection({required this.tenant});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      padding: const EdgeInsets.all(16),
      child: DocumentsEditor(
        tenantId: tenant.id,
        documents: tenant.documents,
        emptyText: 'No documents attached. Add ID proof, agreement or photos.',
        onAddDocuments: tenant.id == null
            ? null
            : (added) async {
                final p = context.read<AppProvider>();
                await p.addTenantDocuments(
                  tenant.id!,
                  added,
                  expectedTenantUpdatedAt: tenant.updatedAt,
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        p.isOnline ? 'Documents updated' : 'Documents saved locally',
                      ),
                      backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
                    ),
                  );
                }
              },
        onRemoveDocument: tenant.id == null
            ? null
            : (doc, index) async {
                final p = context.read<AppProvider>();
                await p.deleteTenantDocument(
                  tenant.id!,
                  doc,
                  docIndex: index,
                  expectedTenantUpdatedAt: tenant.updatedAt,
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        p.isOnline ? 'Document removed' : 'Document removed locally',
                      ),
                      backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
                    ),
                  );
                }
              },
        onChanged: (docs) async {
          final updated = Tenant(
            id: tenant.id,
            name: tenant.name,
            phone: tenant.phone,
            phone2: tenant.phone2,
            ksebNo: tenant.ksebNo,
            address: tenant.address,
            idProof: tenant.idProof,
            documents: docs,
            amenities: tenant.amenities,
            updatedAt: tenant.updatedAt,
          );
          final p = context.read<AppProvider>();
          await p.updateTenant(updated);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  p.isOnline ? 'Documents updated' : 'Documents saved locally',
                ),
                backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
              ),
            );
          }
        },
      ),
    );
  }
}

class _PaymentHistory extends StatefulWidget {
  final List<Lease> leases;
  const _PaymentHistory({required this.leases});

  @override
  State<_PaymentHistory> createState() => _PaymentHistoryState();
}

class _PaymentHistoryState extends State<_PaymentHistory> {
  bool _showAll = false;
  int? _sharingId;

  Future<void> _sendReceiptOnWhatsApp(BuildContext ctx, RentPayment pmt) async {
    if (_sharingId != null) return;
    final p = context.read<AppProvider>();
    final lease = p.getLease(pmt.leaseId) ??
        widget.leases.firstWhere(
          (l) => l.id == pmt.leaseId,
          orElse: () => Lease(tenantId: 0, flatId: 0, leaseStart: '', leaseEnd: ''),
        );
    final flat = p.getFlat(lease.flatId);
    final bld = flat != null ? p.getBuilding(flat.buildingId) : null;
    final flatNo = pmt.flatNumber ?? lease.flatNumber ?? flat?.flatNumber;
    final bldName = pmt.buildingName ?? lease.buildingName ?? bld?.buildingName;

    setState(() => _sharingId = pmt.id ?? -1);
    try {
      final data = ReceiptData.fromPayment(
        pmt,
        provider: p,
        lease: lease.id != null ? lease : null,
        flatNumber: flatNo,
        buildingName: bldName,
      );
      await ReceiptService.sendReceiptViaWhatsApp(ctx, data: data);
    } finally {
      if (mounted) setState(() => _sharingId = null);
    }
  }

  Future<void> _shareReceiptImage(BuildContext ctx, RentPayment pmt) async {
    if (_sharingId != null) return;
    final p = context.read<AppProvider>();
    final lease = p.getLease(pmt.leaseId) ??
        widget.leases.firstWhere(
          (l) => l.id == pmt.leaseId,
          orElse: () => Lease(tenantId: 0, flatId: 0, leaseStart: '', leaseEnd: ''),
        );
    final flat = p.getFlat(lease.flatId);
    final bld = flat != null ? p.getBuilding(flat.buildingId) : null;
    final flatNo = pmt.flatNumber ?? lease.flatNumber ?? flat?.flatNumber;
    final bldName = pmt.buildingName ?? lease.buildingName ?? bld?.buildingName;

    setState(() => _sharingId = pmt.id ?? -1);
    try {
      final data = ReceiptData.fromPayment(
        pmt,
        provider: p,
        lease: lease.id != null ? lease : null,
        flatNumber: flatNo,
        buildingName: bldName,
      );
      await ReceiptService.shareReceiptImage(ctx, data: data);
    } finally {
      if (mounted) setState(() => _sharingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final payments = <RentPayment>[
      for (final l in widget.leases)
        if (l.id != null) ...p.getPaymentsByLease(l.id!),
    ]..sort((a, b) => b.paymentDate.compareTo(a.paymentDate));

    if (payments.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: Text(
          'No payments recorded yet',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    final visible = _showAll ? payments : payments.take(10).toList();
    const monthNames = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];

    return Column(
      children: [
        ...visible.asMap().entries.map((entry) {
          final index = entry.key;
          final pmt = entry.value;
          final originalRent=pmt.monthlyRent;
          final periodLabel = (pmt.month >= 1 && pmt.month <= 12)
              ? '${monthNames[pmt.month - 1]} ${pmt.year}'
              : '${pmt.month}/${pmt.year}';
          final statusLabel = pmt.advanceOnly ? "Advance" : pmt.settled
              ? 'Settled'
              : (pmt.status == 'paid'
                  ? 'Paid'
                  : (pmt.status == 'partial' ? 'Partial' : 'Pending'));
          final statusColor = (pmt.settled || pmt.status == 'paid')
              ? AppTheme.success
              : (pmt.status == 'partial' ? AppTheme.warning : AppTheme.danger);

          return Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              border: index < visible.length - 1
                  ? const Border(bottom: BorderSide(color: AppTheme.border))
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '₹${pmt.amountPaid.toStringAsFixed(0)}',
                            style: AppTheme.moneyStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: statusColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$periodLabel · ${pmt.paymentMethod} · ${DateFormatters.formatDate(pmt.paymentDate)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Send receipt on WhatsApp',
                      icon: const Icon(
                        Icons.chat_outlined,
                        size: 20,
                        color: AppTheme.success,
                      ),
                      onPressed: _sharingId != null
                          ? null
                          : () => _sendReceiptOnWhatsApp(context, pmt),
                    ),
                    IconButton(
                      tooltip: 'Share receipt',
                      icon: _sharingId == (pmt.id ?? -1)
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppTheme.primary,
                              ),
                            )
                          : const Icon(
                              Icons.share_outlined,
                              size: 20,
                              color: AppTheme.primary,
                            ),
                      onPressed: _sharingId != null
                          ? null
                          : () => _shareReceiptImage(context, pmt),
                    ),
                    AppTheme.statusChip(statusLabel, statusColor),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    if (originalRent != null)
                      Text(
                        'Original Rent: ₹${originalRent.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    if (pmt.discount > 0) ...[
                      Text(
                        'Discount Granted: -₹${pmt.discount.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.info,
                        ),
                      ),
                      Text(
                        'Net Payable: ₹${pmt.amount.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ] else if (originalRent != null &&
                        (pmt.amount - originalRent).abs() > 0.5)
                      Text(
                        'Net Payable: ₹${pmt.amount.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    if(pmt.advance>0) Text('Rent settled by cash: ₹${moneyInput(pmt.rentCash)}'),
                    if (pmt.balance > 0)
                      Text(
                        'Remaining Balance: ₹${pmt.balance.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.danger,
                        ),
                      )
                    else if (pmt.advance > 0)
                      Text(
                        'Advance Payment: ₹${moneyInput(pmt.advance)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.info,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        }),
        if (payments.length > 10)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _showAll = !_showAll),
              child: Text(
                _showAll ? 'Show less' : 'Show all ${payments.length} payments',
              ),
            ),
          ),
      ],
    );
  }
}
