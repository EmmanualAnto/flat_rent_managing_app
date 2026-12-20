import 'package:intl/intl.dart';

/// Centralized user-facing date formatting & parsing utilities.
///
/// All full dates presented in the UI, receipts, exports, and reminders use
/// `dd-MM-yyyy` while internal storage, Supabase payloads, and chronological
/// sorting continue using ISO `yyyy-MM-dd` / `DateTime`.
class DateFormatters {
  DateFormatters._();

  static final DateFormat _displayFormat = DateFormat('dd-MM-yyyy');
  static final DateFormat _displayDateTimeFormat = DateFormat('dd-MM-yyyy HH:mm');
  static final DateFormat _storageFormat = DateFormat('yyyy-MM-dd');

  static final RegExp _isoDatePrefix = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\s].*)?$');
  static final RegExp _dmyPattern = RegExp(r'^(\d{1,2})-(\d{1,2})-(\d{4})$');
  static final RegExp _slashDmyPattern = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$');

  /// Parses an ISO (`yyyy-MM-dd` / ISO-8601) or `dd-MM-yyyy` / `dd/MM/yyyy`
  /// string into a local calendar [DateTime] without timezone day shifts.
  static DateTime? tryParseDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final dmy = _dmyPattern.firstMatch(trimmed) ?? _slashDmyPattern.firstMatch(trimmed);
    if (dmy != null) {
      final day = int.parse(dmy.group(1)!);
      final month = int.parse(dmy.group(2)!);
      final year = int.parse(dmy.group(3)!);
      return _validatedLocalDate(year, month, day);
    }

    final iso = _isoDatePrefix.firstMatch(trimmed);
    if (iso != null) {
      final year = int.parse(iso.group(1)!);
      final month = int.parse(iso.group(2)!);
      final day = int.parse(iso.group(3)!);
      return _validatedLocalDate(year, month, day);
    }

    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;
    final local = parsed.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  static DateTime? _validatedLocalDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final candidate = DateTime(year, month, day);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day) {
      return null;
    }
    return candidate;
  }

  /// Formats a [DateTime] or date [String] as `dd-MM-yyyy`.
  ///
  /// Returns [fallback] when [value] is null or empty.
  static String formatDate(Object? value, {String fallback = '-'}) {
    if (value == null) return fallback;
    if (value is DateTime) {
      final local = value.isUtc ? value.toLocal() : value;
      return _displayFormat.format(DateTime(local.year, local.month, local.day));
    }
    final raw = value.toString().trim();
    if (raw.isEmpty) return fallback;
    final parsed = tryParseDate(raw);
    if (parsed == null) return raw;
    return _displayFormat.format(parsed);
  }

  /// Formats a [DateTime] or ISO timestamp [String] preserving time as
  /// `dd-MM-yyyy HH:mm` when a time component exists, or `dd-MM-yyyy` for
  /// date-only strings.
  static String formatDateTime(Object? value, {String fallback = '-'}) {
    if (value == null) return fallback;
    if (value is DateTime) {
      final local = value.isUtc ? value.toLocal() : value;
      return _displayDateTimeFormat.format(local);
    }
    final raw = value.toString().trim();
    if (raw.isEmpty) return fallback;
    if (!raw.contains('T') && !raw.contains(':')) {
      return formatDate(raw, fallback: fallback);
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return formatDate(raw, fallback: fallback);
    final local = parsed.toLocal();
    return _displayDateTimeFormat.format(local);
  }

  /// Converts a [DateTime] or user/API date [String] into `yyyy-MM-dd` for
  /// internal storage and Supabase/API serialization.
  static String toStorageDate(Object? value, {String fallback = ''}) {
    if (value == null) return fallback;
    if (value is DateTime) {
      final local = value.isUtc ? value.toLocal() : value;
      return _storageFormat.format(DateTime(local.year, local.month, local.day));
    }
    final raw = value.toString().trim();
    if (raw.isEmpty) return fallback;
    final parsed = tryParseDate(raw);
    if (parsed == null) return raw;
    return _storageFormat.format(parsed);
  }

  /// Matches a search [query] against both the `dd-MM-yyyy` display format
  /// and the stored `yyyy-MM-dd` string.
  static bool matchesDateQuery(String? rawDate, String query) {
    if (rawDate == null || rawDate.trim().isEmpty) return false;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final display = formatDate(rawDate, fallback: '').toLowerCase();
    final raw = rawDate.trim().toLowerCase();
    return display.contains(q) || raw.contains(q);
  }
}
