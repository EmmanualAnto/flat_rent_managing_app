import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../providers/app_provider.dart';

/// Centralized, customer-friendly error mapper for Flat Rent Manager.
///
/// Translates PostgreSQL SQLSTATE codes, PostgREST errors, timeouts, and
/// network exceptions into clear, polite, actionable messages while ensuring
/// raw SQL errors, constraint names, RPC names, stack traces, and Dart
/// internal exception types are never shown to customers.
class ErrorMapper {
  ErrorMapper._();

  static bool _looksLikeNetworkError(Object error) {
    final raw = error.toString().toLowerCase();
    return raw.contains('socketexception') ||
        raw.contains('clientexception') ||
        raw.contains('handshakeexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('connection refused') ||
        raw.contains('connection reset') ||
        raw.contains('connection closed') ||
        raw.contains('network is unreachable') ||
        raw.contains('xmlhttprequest') ||
        raw.contains('failed to fetch');
  }

  /// Maps any [error] into a concise, actionable customer-facing message.
  ///
  /// When [uncertainFinancial] is `true` (e.g. a payment RPC timed out or
  /// lost connection before receiving a response), the message explicitly
  /// warns that the payment may already have been saved and instructs the
  /// owner to refresh and verify before retrying.
  static String friendly(
    Object error, {
    String? action,
    bool uncertainFinancial = false,
  }) {
    if (error is CrudFailure) return error.message;
    if (error is PaymentReview) {
      return 'Rent details changed in another session. Please review the updated amounts before recording.';
    }

    if (error is TimeoutException) {
      if (uncertainFinancial) {
        return 'The request timed out before confirmation. Your payment may already have been saved — please refresh to verify before retrying.';
      }
      return 'The request timed out. Check your internet connection and try again.';
    }

    if (error is PostgrestException) {
      return _mapPostgrest(
        error,
        action: action,
        uncertainFinancial: uncertainFinancial,
      );
    }

    if (_looksLikeNetworkError(error)) {
      if (uncertainFinancial) {
        return 'Connection was lost before confirmation. Your payment may already have been recorded — please refresh to verify before retrying.';
      }
      return 'Unable to reach the server. Check your internet connection and try again.';
    }

    if (error is FormatException) {
      return 'Received an unexpected response from the server. Please refresh and try again.';
    }

    if (error is ArgumentError && error.message != null) {
      final msg = error.message.toString().trim();
      if (msg.isNotEmpty && !_looksTechnical(msg)) return msg;
    }

    if (error is StateError) {
      final msg = error.message.trim();
      if (msg.isNotEmpty && !_looksTechnical(msg)) return msg;
    }

    if (uncertainFinancial) {
      return 'Could not confirm the payment outcome. Please refresh to verify whether it was recorded before retrying.';
    }
    return action != null
        ? 'Could not $action. Please check your connection and try again.'
        : 'Something went wrong. Please try again.';
  }

  static bool _looksTechnical(String msg) {
    final lower = msg.toLowerCase();
    return lower.contains('relation ') ||
        lower.contains('column ') ||
        lower.contains('constraint ') ||
        lower.contains('pgrst') ||
        lower.contains('sqlstate') ||
        lower.contains('function public.') ||
        lower.contains('schema cache') ||
        lower.contains('syntax error') ||
        lower.contains('null value in column') ||
        lower.contains('invalid input syntax') ||
        lower.contains('exception:') ||
        lower.contains('instance of ');
  }

  static String _mapPostgrest(
    PostgrestException e, {
    String? action,
    bool uncertainFinancial = false,
  }) {
    final code = (e.code ?? '').toUpperCase().trim();
    final msg = e.message.trim();
    final lower = msg.toLowerCase();

    // Authentication / expired or revoked session
    if (code == '28000' ||
        code == '401' ||
        code == 'PGRST301' ||
        code == 'PGRST302') {
      if (lower.contains('current password is incorrect')) {
        return 'Current password is incorrect.';
      }
      return 'Your session has expired. Please sign in again.';
    }

    // Password / admin validation errors (22023)
    if (code == '22023') {
      if (lower.contains('current password is required')) {
        return 'Enter your current password.';
      }
      if (lower.contains('password must be at least 8')) {
        return 'Password must be at least 8 characters.';
      }
      if (lower.contains('72 bytes')) {
        return 'Password must be 72 bytes or fewer.';
      }
      if (lower.contains('at least one letter and one number')) {
        return 'Password must include at least one letter and one number.';
      }
      if (lower.contains('password is required') ||
          lower.contains('password cannot be empty')) {
        return 'Password is required.';
      }
      if (lower.contains('last active admin') ||
          lower.contains('last admin')) {
        return 'At least one active administrator account must remain.';
      }
    }

    // Authorization / permission denied
    if (code == '42501' || code == '403') {
      if (lower.contains('admin access')) {
        return 'Admin access is required for this action.';
      }
      return action != null
          ? 'You do not have permission to $action.'
          : 'You do not have permission to perform this action.';
    }

    // Optimistic concurrency / stale version conflict
    if (code == '40001') {
      if (lower.contains('document metadata is outdated')) {
        return 'Document list is outdated. Refreshing latest data — please retry.';
      }
      if (lower.contains('without explicit deletion')) {
        return 'Documents were updated in another session. Please refresh and try again.';
      }
      return 'This record was modified in another session. Refreshing latest data — please review and try again.';
    }

    // Missing / deleted record
    if (code == 'P0002') {
      if (lower.contains('document not found')) {
        return 'This document was already removed or updated. Refreshing list.';
      }
      if (lower.contains('user not found')) {
        return 'That user account could not be found.';
      }
      return 'This record could not be found or was already removed. Please refresh.';
    }

    // Foreign-key / linked records constraint
    if (code == '23503') {
      return action != null
          ? 'Cannot $action because linked records exist.'
          : 'This record cannot be changed because linked records exist.';
    }

    // Unique / duplicate constraint
    if (code == '23505') {
      if (lower.contains('username') && lower.contains('taken')) {
        return msg;
      }
      if (lower.contains('request key') || lower.contains('different payload')) {
        return 'This request was already submitted with different details. Refresh and try again.';
      }
      return 'A matching record already exists. Check for duplicates and try again.';
    }

    // Invalid parameter / check constraint
    if (code == '22023' || code == '23514') {
      if (msg.isNotEmpty && !_looksTechnical(msg)) {
        return msg;
      }
      return 'Please check the entered values and try again.';
    }

    // Business rule exception raised by RPC
    if (code == 'P0001') {
      if (msg.isNotEmpty && !_looksTechnical(msg)) {
        return msg;
      }
      return 'This action is not allowed for the current record state.';
    }

    // Gateway / temporary server errors
    if (code == '500' ||
        code == '502' ||
        code == '503' ||
        code == '504' ||
        code == 'PGRST202') {
      if (uncertainFinancial) {
        return 'The server did not confirm your payment in time. It may already have been recorded — please refresh to verify before retrying.';
      }
      return 'The service is temporarily unavailable. Please try again in a moment.';
    }

    if (msg.isNotEmpty && !_looksTechnical(msg)) {
      return msg;
    }

    if (uncertainFinancial) {
      return 'Could not confirm the payment outcome. Please refresh to verify whether it was recorded before retrying.';
    }
    return action != null
        ? 'Could not $action. Please check your connection and try again.'
        : 'Could not complete the request. Please try again.';
  }
}
