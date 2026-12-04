import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class _MockHttpClient extends Mock implements http.Client {}

class _NotifyTestRepository extends BaseRepository {
  _NotifyTestRepository(this._api);

  final ApiService _api;

  @override
  ApiService createApiService() => _api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockHttpClient mockClient;
  late _NotifyTestRepository repository;

  setUpAll(() {
    registerFallbackValue(Uri());
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    installMockSecureStorage();
    ApiService.clearHeadersCache();
    ApiService.onSessionExpired = null;
    ApiService.onMissingBindingSecret = null;
    ApiService.tokenRefreshHandler = null;
    ApiService.readAccessTokenForTest = null;
    await StorageService.saveRequestBindingSecret('binding-secret-xyz');
    ApiService.readAccessTokenForTest = () => 'access-token';
    mockClient = _MockHttpClient();
    repository = _NotifyTestRepository(ApiService(client: mockClient));
  });

  void answerPost(http.Response Function() response) {
    when(() => mockClient.post(
          any(),
          headers: any(named: 'headers'),
          body: any(named: 'body'),
        )).thenAnswer((_) async => response());
  }

  /// Captures AnsiLogger output (it uses `print`) without letting it reach the
  /// console.
  Future<List<String>> captureNotifyLogs() async {
    final logs = <String>[];
    await runZoned(
      () => repository.notifyPartnerOnce(notificationKey: 'driveItemAdded'),
      zoneSpecification: ZoneSpecification(
        print: (_, __, ___, line) => logs.add(line),
      ),
    );
    return logs.where((line) => line.contains('notifyPartnerOnce')).toList();
  }

  test('202 logs the queued notification as accepted, not delivered', () async {
    answerPost(() => http.Response(
          jsonEncode({
            'success': true,
            'queued': true,
            'deduplicated': false,
            'jobId': 7,
            'status': 'pending',
          }),
          202,
        ));

    final logs = await captureNotifyLogs();

    expect(logs, hasLength(1));
    expect(logs.single, contains('accepted/queued'));
    expect(logs.single, isNot(contains('deduplicated')));
    expect(logs.single, isNot(contains('sent')));
  });

  test('202 with deduplicated=true logs a deduplicated acceptance', () async {
    answerPost(() => http.Response(
          jsonEncode({
            'success': true,
            'queued': true,
            'deduplicated': true,
            'jobId': 7,
            'status': 'pending',
          }),
          202,
        ));

    final logs = await captureNotifyLogs();

    expect(logs, hasLength(1));
    expect(logs.single, contains('deduplicated'));
    expect(logs.single, isNot(contains('accepted/queued')));
  });

  test('429 keeps the backend code, request id and message without a success log',
      () async {
    answerPost(() => http.Response(
          jsonEncode({
            'success': false,
            'request_id': 'req-429',
            'error': {
              'code': 'RATE-LIMIT-001',
              'message': 'Too many notification requests',
            },
          }),
          429,
        ));

    final logs = await captureNotifyLogs();

    expect(logs, hasLength(1));
    expect(logs.single, contains('rejected'));
    expect(logs.single, contains('http=429'));
    expect(logs.single, contains('code=RATE-LIMIT-001'));
    expect(logs.single, contains('requestId=req-429'));
    expect(logs.single, contains('Too many notification requests'));
    expect(logs.single, isNot(contains('accepted')));
  });

  test('500 is a rejected request, never a success', () async {
    answerPost(() => http.Response(
          jsonEncode({
            'success': false,
            'request_id': 'req-500',
            'error': {
              'code': 'SYS-FAIL-001',
              'message': 'Internal server error',
            },
          }),
          500,
        ));

    final logs = await captureNotifyLogs();

    expect(logs, hasLength(1));
    expect(logs.single, contains('rejected'));
    expect(logs.single, contains('http=500'));
    expect(logs.single, contains('code=SYS-FAIL-001'));
    expect(logs.single, contains('requestId=req-500'));
    expect(logs.single, isNot(contains('accepted')));
  });

  test('network failures get their own log and never propagate', () async {
    when(() => mockClient.post(
          any(),
          headers: any(named: 'headers'),
          body: any(named: 'body'),
        )).thenThrow(const SocketException('No internet'));

    final logs = await captureNotifyLogs();

    expect(logs, hasLength(1));
    expect(logs.single, contains('network failure'));
    expect(logs.single, contains('No internet'));
    expect(logs.single, isNot(contains('rejected')));
    expect(logs.single, isNot(contains('accepted')));
  });
}
