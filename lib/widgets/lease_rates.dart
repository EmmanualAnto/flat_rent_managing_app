import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../theme.dart';
import '../utils/error_mapper.dart';
import '../utils/date_formatters.dart';
import '../utils/rent_calculator.dart';

String _money(double n) => '₹${n.toStringAsFixed(n % 1 == 0 ? 0 : 2)}';
String _date(DateTime d) => DateFormatters.formatDate(d);

class LeaseRates extends StatelessWidget {
  final Lease lease;
  const LeaseRates(this.lease, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.read<AppProvider>();
    final now = indiaNow();
    final active = lease.moveOutDate == null;
    final cutoff = DateTime.tryParse(lease.moveOutDate ?? '') ?? now;
    final rates = [
      RentChange(-1, lease.startMonth, lease.monthlyRent),
      ...(lease.changes.toList()..sort((a, b) => a.date.compareTo(b.date))),
    ];
    final current = rates.lastWhere(
      (c) => !c.date.isAfter(cutoff),
      orElse: () => rates.first,
    );
    void form([RentChange? old, bool cancel = false]) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RateForm(lease, p, old, cancel),
      );
    }

    return Column(
      children: [
        if (active)
          TextButton.icon(
            onPressed: form,
            icon: const Icon(Icons.edit_calendar_outlined),
            label: const Text('Change Rent'),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text(
            'Rent Change History',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          children: [
            for (final c in rates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text('${_money(c.amount)}  ·  ${_date(c.date)}'),
                subtitle: Text(
                  c.date.isAfter(cutoff)
                      ? (active ? 'Scheduled' : 'Not applied')
                      : c == current
                      ? (active ? 'Current' : 'Final')
                      : 'Previous',
                ),
                trailing: active && c.id != -1 && c.date.isAfter(now)
                    ? PopupMenuButton<String>(
                        onSelected: (s) => form(c, s == 'cancel'),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(
                            value: 'cancel',
                            child: Text('Cancel change'),
                          ),
                        ],
                      )
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}

class _RateForm extends StatefulWidget {
  final Lease lease;
  final AppProvider provider;
  final RentChange? old;
  final bool cancel;
  const _RateForm(this.lease, this.provider, this.old, this.cancel);
  @override
  State<_RateForm> createState() => _RateState();
}

class _RateState extends State<_RateForm> {
  late final now = indiaNow();
  late DateTime date = widget.old?.date ?? DateTime(now.year, now.month + 1);
  late final amount = TextEditingController(
    text: widget.old?.amount.toString() ?? '',
  );
  bool busy = false;
  String? failure;
  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.lease, p = widget.provider;
    final payments = p.getPaymentsByLease(l.id!);
    final n = double.tryParse(amount.text.trim()) ?? 0;
    final next = widget.cancel
        ? null
        : RentChange(DateTime.now().microsecondsSinceEpoch, date, n);
    Lease? candidate;
    String? problem;
    try {
      candidate = RentCalculator.revise(l, payments, widget.old, next, now);
    } on StateError catch (e) {
      problem = e.message;
    }
    final flat = p.getFlat(l.flatId);
    final result = candidate;
    final diff = (result?.rate(date) ?? l.rate(date)) - l.rate(date);
    final affected = <String>[];
    for (
      var d = l.startMonth;
      result != null && !d.isAfter(now);
      d = DateTime(d.year, d.month + 1)
    ) {
      if (l.rate(d) != result.rate(d)) affected.add(_date(d));
    }
    double pending(Lease lease) => RentCalculator.computeLeaseDues(
      lease: lease,
      monthlyRent: lease.monthlyRent,
      payments: payments,
      asOf: DateTime(now.year, now.month + 1),
    ).pendingRent;
    final boundaries = {
      date,
      if (widget.old != null) widget.old!.date,
      ...l.changes.map((c) => c.date),
    }.toList()..sort();
    final impact = <String>[];
    if (result != null) {
      for (int i = 0; i < boundaries.length; i++) {
        final d = boundaries[i];
        if (l.rate(d) == result.rate(d)) continue;
        final until = i + 1 < boundaries.length
            ? ' through ${_date(boundaries[i + 1].subtract(const Duration(days: 1)))}'
            : ' until lease ends';
        impact.add(
          '${_date(d)}$until\n${_money(l.rate(d))} → ${_money(result.rate(d))}',
        );
      }
    }
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.cancel ? 'Cancel rent change?' : 'Change Rent'),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${p.getTenant(l.tenantId)?.name ?? l.tenantName} · ${flat?.flatNumber ?? l.flatNumber} — ${p.getBuilding(flat?.buildingId ?? -1)?.buildingName ?? l.buildingName}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text('Current monthly rent  ${_money(l.currentRent)}'),
              const SizedBox(height: 16),
              if (!widget.cancel) ...[
                TextField(
                  controller: amount,
                  enabled: !busy,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'New monthly rent (₹)',
                  ),
                  onChanged: (_) => setState(() => failure = null),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.calendar_month),
                  label: Text('Effective from ${_date(date)}'),
                  onPressed: busy
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: date.isBefore(l.startMonth)
                                ? l.startMonth
                                : date,
                            firstDate: l.startMonth,
                            lastDate: DateTime(2199, 12, 31),
                            helpText: 'Choose a month • starts on day 1',
                          );
                          if (mounted && picked != null) {
                            setState(() {
                              date = rentalMonth(picked);
                              failure = null;
                            });
                          }
                        },
                ),
              ],
              if (result != null) ...[
                if (diff != 0)
                  Text(
                    '${diff > 0 ? "Increase" : "Decrease"} of ${_money(diff.abs())} per month',
                    style: const TextStyle(
                      color: AppTheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                Text(impact.join('\n')),
                if (affected.isNotEmpty)
                  Text(
                    'Unpaid periods: ${affected.join(", ")}\nOutstanding including this month\n${_money(pending(l))} → ${_money(pending(result))}',
                  ),
              ],
              if (failure != null || problem != null && amount.text.isNotEmpty)
                Text(
                  failure ?? problem!,
                  style: const TextStyle(color: AppTheme.danger),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: busy || result == null
                ? null
                : () async {
                    setState(() => busy = true);
                    try {
                      await p.changeRent(l, widget.old, next);
                      if (context.mounted) Navigator.pop(context);
                    } catch (e) {
                      if (mounted) {
                        setState(() {
                          failure = ErrorMapper.friendly(e, action: 'update rent');
                          busy = false;
                        });
                      }
                    }
                  },
            child: Text(busy ? 'Saving…' : 'Confirm'),
          ),
        ],
      ),
    );
  }
}

Future<void> notifyRates(BuildContext context, AppProvider p) async {
  final now = indiaNow();
  final notices = [
    for (final l in p.leases)
      if (l.moveOutDate == null)
        for (final c in l.changes)
          if (c.due(now)) (l, c),
  ];
  if (notices.isEmpty) return;
  var saving = false;
  String? error;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => PopScope(
        canPop: false,
        child: AlertDialog(
          scrollable: true,
          icon: const Icon(Icons.check_circle, color: AppTheme.primary),
          title: const Text('Rent Updated'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (l, c) in notices) ...[
                Text(
                  '${l.flatNumber} — ${l.buildingName}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  'Tenant: ${l.tenantName}\nPrevious rent: ${_money(l.rate(DateTime(c.date.year, c.date.month - 1)))}\nNew rent: ${_money(c.amount)}\nEffective from: ${_date(c.date)}',
                ),
                const SizedBox(height: 12),
              ],
              if (error != null) Text(error!),
            ],
          ),
          actions: [
            if (error != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Later'),
              ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      update(() => saving = true);
                      try {
                        await p.acknowledge([
                          for (final pair in notices) pair.$2.id,
                        ]);
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        if (ctx.mounted) {
                          update(() {
                            saving = false;
                            error =
                                'Unable to save acknowledgement. Please retry.';
                          });
                        }
                      }
                    },
              child: Text(saving ? 'Saving…' : 'Got it'),
            ),
          ],
        ),
      ),
    ),
  );
}
