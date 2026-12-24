import 'package:http/http.dart' as http;
import 'package:justus/all_imports.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

abstract interface class HttpTelemetrySpan {
  void setAttributes(Map<String, SentryAttribute> attributes);
  void setStatus(SentrySpanStatusV2 status);
  void end();
}

abstract interface class HttpTelemetry {
  HttpTelemetrySpan? startSpan(
    String name, {
    required Map<String, SentryAttribute> attributes,
  });
}

class _SentryHttpTelemetry implements HttpTelemetry {
  const _SentryHttpTelemetry();

  @override
  HttpTelemetrySpan? startSpan(
    String name, {
    required Map<String, SentryAttribute> attributes,
  }) =>
      _SentryHttpTelemetrySpan(
        Sentry.startInactiveSpan(name, attributes: attributes),
      );
}

class _SentryHttpTelemetrySpan implements HttpTelemetrySpan {
  _SentryHttpTelemetrySpan(this._span);

  final SentrySpanV2 _span;

  @override
  void setAttributes(Map<String, SentryAttribute> attributes) {
    _span.setAttributes(attributes);
  }

  @override
  void setStatus(SentrySpanStatusV2 status) {
    _span.status = status;
  }

  @override
  void end() {
    _span.end();
  }
}

class LoggingHttpClient extends http.BaseClient {
  final http.Client _inner;
  final String _tag;
  final HttpTelemetry _telemetry;

  LoggingHttpClient(this._inner, {required this._tag, HttpTelemetry? telemetry})
      : _telemetry = telemetry ?? const _SentryHttpTelemetry();

  static final _supabaseSegment = RegExp(r'^[a-z][a-z0-9_]{0,39}$');
  static final _methodPattern = RegExp(r'^[A-Z]{1,10}$');
  static final Map<String, String> _backendRoutes = {
    for (final path in const [
      ApiRoutes.appVersion,
      ApiRoutes.authInstallationId,
      ApiRoutes.authInstallationIdRevoke,
      ApiRoutes.authInstallationIdRevokeAll,
      ApiRoutes.authInvite,
      ApiRoutes.authInviteUser,
      ApiRoutes.authLoginRiskCheck,
      ApiRoutes.authLoginAttempt,
      ApiRoutes.authSessionBind,
      ApiRoutes.mediaUploadUrls,
      ApiRoutes.mediaComplete,
      ApiRoutes.mediaFile,
      ApiRoutes.mediaDelete,
      ApiRoutes.notifyPartner,
      ApiRoutes.notifyReminderCooldown,
      ApiRoutes.partnershipCancelAccept,
      ApiRoutes.userWipe,
    ])
      path: path.substring(1).replaceAll('/', '.'),
  };

  String _serviceCategory() {
    switch (_tag) {
      case 'SupabaseService':
        return 'supabase';
      case 'ApiService':
        return 'backend_api';
      case 'Auth':
        return 'auth';
      default:
        return 'other';
    }
  }

  String _method(String rawMethod) {
    final upper = rawMethod.toUpperCase();
    return _methodPattern.hasMatch(upper) ? upper : 'OTHER';
  }

  String _normalizeEndpoint(Uri uri) {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length >= 3 && segments[1] == 'v1') {
      if (segments[0] == 'rest') {
        if (segments[2] == 'rpc' && segments.length >= 4) {
          final rpc = segments[3];
          return _supabaseSegment.hasMatch(rpc)
              ? 'supabase.rest.rpc.$rpc'
              : 'supabase.rest.rpc';
        }
        final table = segments[2];
        return _supabaseSegment.hasMatch(table)
            ? 'supabase.rest.$table'
            : 'supabase.rest';
      }
      if (segments[0] == 'auth') {
        final endpoint = segments[2];
        return _supabaseSegment.hasMatch(endpoint)
            ? 'supabase.auth.$endpoint'
            : 'supabase.auth';
      }
      if (segments[0] == 'storage') {
        final endpoint = segments[2];
        return _supabaseSegment.hasMatch(endpoint)
            ? 'supabase.storage.$endpoint'
            : 'supabase.storage';
      }
    }
    final backendRoute = _backendRoutes[uri.path];
    if (backendRoute != null) return backendRoute;
    return 'other';
  }

  String _formatRequestDescription(http.BaseRequest request) {
    final uri = request.url;
    final pathSegments = uri.pathSegments;
    if (pathSegments.isEmpty) {
      return '${request.method} ${uri.toString()}';
    }

    // Check if it's Supabase REST API
    if (pathSegments.length >= 3 &&
        pathSegments[0] == 'rest' &&
        pathSegments[1] == 'v1') {
      final tableName = pathSegments[2];
      final queryParams = uri.queryParameters;

      // Handle RPC calls (e.g. /rest/v1/rpc/function_name)
      if (tableName == 'rpc' && pathSegments.length >= 4) {
        final rpcName = pathSegments[3];
        String rpcParams = '';
        if (queryParams.isNotEmpty) {
          rpcParams = ' params($queryParams)';
        } else if (request is http.Request && request.body.isNotEmpty) {
          rpcParams = ' body(${request.body})';
        }
        return 'RPC ${request.method} $rpcName$rpcParams';
      }

      final select = queryParams['select'];
      final selectStr = select != null ? ' select($select)' : '';

      // Extract filters (any query parameter that is not select, order, limit, offset, columns, or format)
      final filters = <String>[];
      queryParams.forEach((key, value) {
        if (!['select', 'order', 'limit', 'offset', 'columns', 'format']
            .contains(key)) {
          filters.add('$key=$value');
        }
      });
      final filterStr =
          filters.isNotEmpty ? ' where(${filters.join(', ')})' : '';

      final order = queryParams['order'];
      final orderStr = order != null ? ' order($order)' : '';

      final limit = queryParams['limit'];
      final limitStr = limit != null ? ' limit($limit)' : '';

      return 'REST ${request.method} $tableName$selectStr$filterStr$orderStr$limitStr';
    }

    // Check if it's Auth API
    if (pathSegments.length >= 3 &&
        pathSegments[0] == 'auth' &&
        pathSegments[1] == 'v1') {
      final endpoint = pathSegments.sublist(2).join('/');
      return 'AUTH ${request.method} /$endpoint';
    }

    // Check if it's Storage API
    if (pathSegments.length >= 3 &&
        pathSegments[0] == 'storage' &&
        pathSegments[1] == 'v1') {
      final endpoint = pathSegments.sublist(2).join('/');
      return 'STORAGE ${request.method} /$endpoint';
    }

    // Default fallback to method + URL for general API
    return '${request.method} ${uri.toString()}';
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final stopwatch = Stopwatch()..start();
    final description = _formatRequestDescription(request);
    final method = _method(request.method);
    final route = _normalizeEndpoint(request.url);

    _logRequest('---> $description started...');

    final span = _startSpan('$method $route', {
      'service.category': SentryAttribute.string(_serviceCategory()),
      'http.request.method': SentryAttribute.string(method),
      'http.route': SentryAttribute.string(route),
    });

    try {
      final response = await _inner.send(request);
      stopwatch.stop();
      final elapsed = stopwatch.elapsedMilliseconds;
      _recordResponse(span, response.statusCode, elapsed);
      _logResponse(
          '<----- ${response.statusCode} - (${elapsed}ms) $description');
      return response;
    } catch (e) {
      stopwatch.stop();
      final elapsed = stopwatch.elapsedMilliseconds;
      _recordError(span);
      _logError('<----- $description failed (${elapsed}ms): $e');
      rethrow;
    } finally {
      _endSpan(span);
    }
  }

  HttpTelemetrySpan? _startSpan(
    String name,
    Map<String, SentryAttribute> attributes,
  ) {
    try {
      return _telemetry.startSpan(name, attributes: attributes);
    } catch (_) {
      return null;
    }
  }

  void _recordResponse(
    HttpTelemetrySpan? span,
    int statusCode,
    int elapsedMs,
  ) {
    _setAttributes(span, {
      'http.response.status_code': SentryAttribute.int(statusCode),
      'http.outcome':
          SentryAttribute.string(statusCode >= 400 ? 'http_error' : 'success'),
      'http.time_to_headers_ms': SentryAttribute.int(elapsedMs),
    });
    if (statusCode >= 400) {
      _setStatus(span, SentrySpanStatusV2.error);
    }
  }

  void _recordError(HttpTelemetrySpan? span) {
    _setAttributes(span, {
      'http.outcome': SentryAttribute.string('internal_error'),
    });
    _setStatus(span, SentrySpanStatusV2.error);
  }

  void _setAttributes(
    HttpTelemetrySpan? span,
    Map<String, SentryAttribute> attributes,
  ) {
    if (span == null) return;
    try {
      span.setAttributes(attributes);
    } catch (e) {
      _logError('Telemetry setAttributes failed: $e');
    }
  }

  void _setStatus(HttpTelemetrySpan? span, SentrySpanStatusV2 status) {
    if (span == null) return;
    try {
      span.setStatus(status);
    } catch (e) {
      _logError('Telemetry setStatus failed: $e');
    }
  }

  void _endSpan(HttpTelemetrySpan? span) {
    if (span == null) return;
    try {
      span.end();
    } catch (e) {
      _logError('Telemetry span end failed: $e');
    }
  }

  void _logRequest(String message) {
    if (_tag == 'SupabaseService') {
      AnsiLogger.supabase(message, tag: _tag);
    } else if (_tag == 'ApiService') {
      AnsiLogger.api(message, tag: _tag);
    } else if (_tag == 'Auth') {
      AnsiLogger.auth(message, tag: _tag);
    } else {
      AnsiLogger.log(message, color: AnsiLogger.white, tag: _tag);
    }
  }

  void _logResponse(String message) {
    if (_tag == 'SupabaseService') {
      AnsiLogger.supabase(message, tag: _tag);
    } else if (_tag == 'ApiService') {
      AnsiLogger.api(message, tag: _tag);
    } else if (_tag == 'Auth') {
      AnsiLogger.auth(message, tag: _tag);
    } else {
      AnsiLogger.log(message, color: AnsiLogger.white, tag: _tag);
    }
  }

  void _logError(String message) {
    AnsiLogger.error(message, tag: _tag);
  }
}
