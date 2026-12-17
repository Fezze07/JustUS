import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:justus/all_imports.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

class _NoopTransport implements Transport {
  @override
  Future<SentryId?> send(SentryEnvelope envelope) async => null;
}

class _CapturedSpan {
  _CapturedSpan(SentrySpanV2 span)
      : name = span.name,
        status = span.status,
        startTimestamp = span.startTimestamp,
        endTimestamp = span.endTimestamp,
        attributes = {
          for (final entry in span.attributes.entries)
            entry.key: entry.value.value,
        };

  final String name;
  final SentrySpanStatusV2 status;
  final DateTime startTimestamp;
  final DateTime? endTimestamp;
  final Map<String, dynamic> attributes;

  Duration? get duration => endTimestamp?.difference(startTimestamp);

  String get text =>
      '$name ${status.name} $startTimestamp $endTimestamp $attributes';
}

class _FakeInnerClient extends http.BaseClient {
  _FakeInnerClient(this.onSend);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) onSend;
  int sendCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sendCount++;
    return onSend(request);
  }
}

class _FakeTelemetrySpan implements HttpTelemetrySpan {
  _FakeTelemetrySpan({
    this.throwOnAttributes = false,
    this.throwOnStatus = false,
    this.throwOnEnd = false,
  });

  final bool throwOnAttributes;
  final bool throwOnStatus;
  final bool throwOnEnd;
  final Map<String, Object?> attributes = {};
  SentrySpanStatusV2? status;
  int attributeCalls = 0;
  int statusCalls = 0;
  int endCalls = 0;

  @override
  void setAttributes(Map<String, SentryAttribute> values) {
    attributeCalls++;
    if (throwOnAttributes) throw StateError('attributes failed');
    for (final entry in values.entries) {
      attributes[entry.key] = entry.value.value;
    }
  }

  @override
  void setStatus(SentrySpanStatusV2 value) {
    statusCalls++;
    if (throwOnStatus) throw StateError('status failed');
    status = value;
  }

  @override
  void end() {
    endCalls++;
    if (throwOnEnd) throw StateError('end failed');
  }
}

class _FakeTelemetry implements HttpTelemetry {
  _FakeTelemetry({this.throwOnStart = false, this.span});

  final bool throwOnStart;
  final _FakeTelemetrySpan? span;
  int startCalls = 0;

  @override
  HttpTelemetrySpan? startSpan(
    String name, {
    required Map<String, SentryAttribute> attributes,
  }) {
    startCalls++;
    if (throwOnStart) throw StateError('start failed');
    return span;
  }
}

void main() {
  late List<_CapturedSpan> spans;

  setUpAll(() async {
    spans = [];
    await Sentry.init((options) {
      options.dsn = 'https://public@example.com/1';
      options.tracesSampleRate = 1.0;
      options.transport = _NoopTransport();
      options.beforeSendSpan = (span, hint) {
        spans.add(_CapturedSpan(span));
      };
    });
  });

  tearDownAll(() async {
    await Sentry.close();
  });

  setUp(() {
    spans.clear();
  });

  Future<List<_CapturedSpan>> waitForSpans(int count) async {
    for (var i = 0; i < 100 && spans.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return spans;
  }

  test('successful request records one privacy-safe headers-time span',
      () async {
    final logs = <String>[];
    final inner = _FakeInnerClient((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
    });
    final client = LoggingHttpClient(inner, tag: 'ApiService');
    final request = http.Request(
      'GET',
      Uri.parse(
        'https://justus.example/api/v1/media/file?filename=private-photo.jpg',
      ),
    )..headers['Authorization'] = 'Bearer secret-access-token';

    late http.StreamedResponse response;
    await runZoned(
      () async {
        response = await client.send(request);
      },
      zoneSpecification: ZoneSpecification(
        print: (_, __, ___, line) => logs.add(line),
      ),
    );
    await waitForSpans(1);

    expect(response.statusCode, 200);
    expect(spans, hasLength(1));
    final span = spans.first;
    expect(span.name, 'GET api.v1.media.file');
    expect(span.status, SentrySpanStatusV2.ok);
    expect(
      span.duration,
      greaterThanOrEqualTo(const Duration(milliseconds: 50)),
    );
    expect(
      span.attributes.keys
          .where((key) => key == 'service.category' || key.startsWith('http.')),
      unorderedEquals([
        'service.category',
        'http.request.method',
        'http.route',
        'http.response.status_code',
        'http.outcome',
        'http.time_to_headers_ms',
      ]),
    );
    expect(span.attributes['service.category'], 'backend_api');
    expect(span.attributes['http.request.method'], 'GET');
    expect(span.attributes['http.route'], 'api.v1.media.file');
    expect(span.attributes['http.response.status_code'], 200);
    expect(span.attributes['http.outcome'], 'success');
    expect(
      span.attributes['http.time_to_headers_ms'] as int,
      greaterThanOrEqualTo(50),
    );

    expect(logs.join('\n'), contains('filename=private-photo.jpg'));
    expect(logs.join('\n'), contains('<----- 200'));
    expect(span.text, isNot(contains('private-photo')));
    expect(span.text, isNot(contains('secret-access-token')));
    expect(span.text, isNot(contains('justus.example')));
    expect(span.text, isNot(contains('Authorization')));
  });

  test('span ends when headers arrive and excludes body consumption', () async {
    final body = StreamController<List<int>>();
    final inner = _FakeInnerClient((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      return http.StreamedResponse(body.stream, 200);
    });
    final client = LoggingHttpClient(inner, tag: 'ApiService');

    final response = await client.send(
      http.Request(
          'POST', Uri.parse('https://justus.example/api/v1/media/complete')),
    );
    await waitForSpans(1);

    expect(spans, hasLength(1));
    final span = spans.single;
    expect(
      span.duration,
      greaterThanOrEqualTo(const Duration(milliseconds: 30)),
    );
    final headersEnd = span.endTimestamp;

    final drained = response.stream.drain<void>();
    body.add(utf8.encode('response-body'));
    await body.close();
    await drained;

    expect(spans, hasLength(1));
    expect(spans.single.endTimestamp, headersEnd);
    expect(spans.single.duration, span.duration);
  });

  test('HTTP error response is marked as an error span', () async {
    final inner = _FakeInnerClient((request) async {
      return http.StreamedResponse(const Stream<List<int>>.empty(), 503);
    });
    final client = LoggingHttpClient(inner, tag: 'ApiService');

    final response = await client.send(
      http.Request(
          'GET', Uri.parse('https://justus.example/api/v1/app-version')),
    );
    await waitForSpans(1);

    expect(response.statusCode, 503);
    expect(spans, hasLength(1));
    final span = spans.single;
    expect(span.name, 'GET api.v1.app-version');
    expect(span.status, SentrySpanStatusV2.error);
    expect(span.attributes['http.response.status_code'], 503);
    expect(span.attributes['http.outcome'], 'http_error');
    expect(span.attributes['http.time_to_headers_ms'], isA<int>());
  });

  test('transport exception is rethrown unchanged and marked internal_error',
      () async {
    final logs = <String>[];
    const error = SocketException('boom secret-token');
    final inner = _FakeInnerClient((request) async {
      throw error;
    });
    final client = LoggingHttpClient(inner, tag: 'ApiService');

    await runZoned(
      () async {
        await expectLater(
          client.send(
            http.Request('POST',
                Uri.parse('https://justus.example/api/v1/media/delete')),
          ),
          throwsA(same(error)),
        );
      },
      zoneSpecification: ZoneSpecification(
        print: (_, __, ___, line) => logs.add(line),
      ),
    );
    await waitForSpans(1);

    expect(spans, hasLength(1));
    final span = spans.single;
    expect(span.name, 'POST api.v1.media.delete');
    expect(span.status, SentrySpanStatusV2.error);
    expect(
      span.attributes.keys
          .where((key) => key == 'service.category' || key.startsWith('http.')),
      unorderedEquals([
        'service.category',
        'http.request.method',
        'http.route',
        'http.outcome',
      ]),
    );
    expect(span.attributes['service.category'], 'backend_api');
    expect(span.attributes['http.request.method'], 'POST');
    expect(span.attributes['http.route'], 'api.v1.media.delete');
    expect(span.attributes['http.outcome'], 'internal_error');
    expect(span.text, isNot(contains('boom secret-token')));
    expect(span.text, isNot(contains('justus.example')));
    expect(logs.join('\n'), contains('boom secret-token'));
  });

  test('Supabase and dynamic routes are normalized without leaking data',
      () async {
    final cases = <(String, String, String)>[
      (
        'https://proj.supabase.co/rest/v1/messages?select=*&id=eq.123&apikey=supabase-key',
        'SupabaseService',
        'supabase.rest.messages',
      ),
      (
        'https://proj.supabase.co/rest/v1/rpc/create_invite?secret=rpc-secret',
        'SupabaseService',
        'supabase.rest.rpc.create_invite',
      ),
      (
        'https://proj.supabase.co/auth/v1/token?grant_type=password',
        'SupabaseService',
        'supabase.auth.token',
      ),
      (
        'https://proj.supabase.co/storage/v1/object/sign/drive/private/photo.jpg?token=signed-secret',
        'SupabaseService',
        'supabase.storage.object',
      ),
      (
        'https://proj.supabase.co/rest/v1/UPPER-Case-Table',
        'SupabaseService',
        'supabase.rest',
      ),
      (
        'https://justus.example/api/v1/users/alice?token=user-secret',
        'ApiService',
        'other',
      ),
      (
        'https://external.example/signed/secret-path?sig=external-secret',
        'ApiService',
        'other',
      ),
    ];
    const forbidden = [
      'supabase-key',
      'rpc-secret',
      'signed-secret',
      'user-secret',
      'external-secret',
      'eq.123',
      'drive/private',
      'photo.jpg',
      'UPPER-Case-Table',
      'alice',
      'secret-path',
      'proj.supabase.co',
      'justus.example',
      'external.example',
      'grant_type',
    ];

    for (final (url, tag, expectedRoute) in cases) {
      spans.clear();
      final inner = _FakeInnerClient((request) async =>
          http.StreamedResponse(const Stream<List<int>>.empty(), 200));
      final client = LoggingHttpClient(inner, tag: tag);
      final request = http.Request('GET', Uri.parse(url))
        ..headers['Authorization'] = 'Bearer access-token-secret'
        ..headers['apikey'] = 'header-apikey-secret';

      await client.send(request);
      await waitForSpans(1);

      expect(spans, hasLength(1), reason: url);
      final span = spans.single;
      expect(span.attributes['http.route'], expectedRoute, reason: url);
      expect(
        span.attributes['service.category'],
        tag == 'SupabaseService' ? 'supabase' : 'backend_api',
        reason: url,
      );
      expect(span.name, '${request.method} $expectedRoute', reason: url);
      for (final value in forbidden) {
        expect(span.text, isNot(contains(value)), reason: '$url leaked $value');
      }
      expect(span.text, isNot(contains('access-token-secret')));
      expect(span.text, isNot(contains('header-apikey-secret')));
    }
  });

  group('telemetry failure isolation', () {
    http.Request getRequest() => http.Request(
          'GET',
          Uri.parse('https://justus.example/api/v1/app-version'),
        );

    test('span creation failure still sends successful request once',
        () async {
      final inner = _FakeInnerClient((request) async =>
          http.StreamedResponse(const Stream<List<int>>.empty(), 200));
      final telemetry = _FakeTelemetry(throwOnStart: true);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      final response = await client.send(getRequest());

      expect(response.statusCode, 200);
      expect(inner.sendCount, 1);
      expect(telemetry.startCalls, 1);
    });

    test('span creation failure preserves the underlying exception', () async {
      const error = SocketException('connection refused');
      final inner = _FakeInnerClient((request) async => throw error);
      final telemetry = _FakeTelemetry(throwOnStart: true);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      await expectLater(client.send(getRequest()), throwsA(same(error)));
      expect(inner.sendCount, 1);
      expect(telemetry.startCalls, 1);
    });

    test('attribute recording failure keeps response and sends once', () async {
      final inner = _FakeInnerClient((request) async =>
          http.StreamedResponse(const Stream<List<int>>.empty(), 200));
      final span = _FakeTelemetrySpan(throwOnAttributes: true);
      final telemetry = _FakeTelemetry(span: span);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      final response = await client.send(getRequest());

      expect(response.statusCode, 200);
      expect(inner.sendCount, 1);
      expect(span.attributeCalls, 1);
      expect(span.endCalls, 1);
    });

    test('status assignment failure keeps error response and sends once',
        () async {
      final inner = _FakeInnerClient((request) async =>
          http.StreamedResponse(const Stream<List<int>>.empty(), 503));
      final span = _FakeTelemetrySpan(throwOnStatus: true);
      final telemetry = _FakeTelemetry(span: span);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      final response = await client.send(getRequest());

      expect(response.statusCode, 503);
      expect(inner.sendCount, 1);
      expect(span.statusCalls, 1);
      expect(span.attributes['http.response.status_code'], 503);
      expect(span.endCalls, 1);
    });

    test('span end failure keeps successful response', () async {
      final inner = _FakeInnerClient((request) async =>
          http.StreamedResponse(const Stream<List<int>>.empty(), 200));
      final span = _FakeTelemetrySpan(throwOnEnd: true);
      final telemetry = _FakeTelemetry(span: span);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      final response = await client.send(getRequest());

      expect(response.statusCode, 200);
      expect(inner.sendCount, 1);
      expect(span.endCalls, 1);
    });

    test('span end failure preserves the underlying exception', () async {
      const error = SocketException('timed out');
      final inner = _FakeInnerClient((request) async => throw error);
      final span = _FakeTelemetrySpan(throwOnEnd: true);
      final telemetry = _FakeTelemetry(span: span);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      await expectLater(client.send(getRequest()), throwsA(same(error)));
      expect(inner.sendCount, 1);
      expect(span.endCalls, 1);
    });

    test('all telemetry failures keep a successful response and send once',
        () async {
      final inner = _FakeInnerClient((request) async =>
          http.StreamedResponse(const Stream<List<int>>.empty(), 200));
      final span = _FakeTelemetrySpan(
        throwOnAttributes: true,
        throwOnStatus: true,
        throwOnEnd: true,
      );
      final telemetry = _FakeTelemetry(span: span);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      final response = await client.send(getRequest());

      expect(response.statusCode, 200);
      expect(inner.sendCount, 1);
      expect(telemetry.startCalls, 1);
      expect(span.attributeCalls, 1);
      expect(span.endCalls, 1);
    });

    test('all telemetry failures preserve the original transport exception',
        () async {
      const error = SocketException('offline');
      final inner = _FakeInnerClient((request) async => throw error);
      final span = _FakeTelemetrySpan(
        throwOnAttributes: true,
        throwOnStatus: true,
        throwOnEnd: true,
      );
      final telemetry = _FakeTelemetry(span: span);
      final client = LoggingHttpClient(inner,
          tag: 'ApiService', telemetry: telemetry);

      await expectLater(client.send(getRequest()), throwsA(same(error)));
      expect(inner.sendCount, 1);
      expect(telemetry.startCalls, 1);
      expect(span.attributeCalls, 1);
      expect(span.statusCalls, 1);
      expect(span.endCalls, 1);
    });
  });
}
