import 'dart:io' show SocketException;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/auth/model/permissions.dart';

/// Fallback messages for Postgres error codes when `.message` is empty.
const Map<String, String> knownPostgrestErrorMessages = {
  '42501': 'You do not have permission to do that.',
  'P0002': 'That record was not found, or its state has changed.',
  '22023': 'That action is not allowed right now.',
};

const String _networkErrorMessage =
    'No internet connection — please check and try again.';

bool _isNetworkError(Object error) {
  if (error is SocketException) return true;

  if (error is PostgrestException) {
    final msg = error.message.toLowerCase();
    if (msg.isEmpty && error.code == null) return true;
    if (_networkKeywords.any(msg.contains)) return true;
  }

  final text = error.toString().toLowerCase();
  return _networkKeywords.any(text.contains);
}

const List<String> _networkKeywords = [
  'failed to fetch',
  'network request failed',
  'connection failed',
  'connection refused',
  'connection reset',
  'connection timed out',
  'network is unreachable',
  'host lookup failed',
  'software caused connection abort',
  'timeout',
  'socket',
  'no address associated with hostname',
];

/// Turns a caught error into a short, user-facing sentence for a toast.
String friendlyErrorMessage(Object error) {
  if (error is PermissionDenied) return error.toString();
  if (_isNetworkError(error)) return _networkErrorMessage;
  if (error is StateError) return error.message;
  if (error is PostgrestException) {
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
    return knownPostgrestErrorMessages[error.code] ??
        'Request was rejected (${error.code}).';
  }
  if (error is AuthException) return error.message;
  return 'Could not save: $error';
}
