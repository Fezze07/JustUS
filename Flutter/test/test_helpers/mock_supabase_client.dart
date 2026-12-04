import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

class MockSupabaseClient extends Mock implements sb.SupabaseClient {}

class MockRealtimeChannel extends Mock implements sb.RealtimeChannel {}

class MockRealtimeClient extends Mock implements sb.RealtimeClient {}

class MockGoTrueClient extends Mock implements sb.GoTrueClient {}

/// Registers the fallbacks mocktail needs for the realtime matchers.
void registerRealtimeFallbacks() {
  registerFallbackValue(MockRealtimeChannel() as sb.RealtimeChannel);
}

/// Minimal fake of the external Supabase surface used by
/// `RealtimeSyncScope` / `RealtimeSyncService`.
///
/// Only the process boundary is faked: the scope, service, connection and
/// handlers stay real. Table callbacks are captured so a test can emit a
/// payload, and [removedChannels] proves the connection disposed its channel.
class RealtimeTestClient {
  RealtimeTestClient() {
    when(() => channel.onPostgresChanges(
          event: sb.PostgresChangeEvent.all,
          schema: any(named: 'schema'),
          table: any(named: 'table'),
          callback: any(named: 'callback'),
        )).thenAnswer((invocation) {
      final named = invocation.namedArguments;
      tableCallbacks[named[#table] as String] =
          named[#callback] as void Function(sb.PostgresChangePayload);
      return channel;
    });
    when(() => channel.subscribe(any())).thenAnswer((invocation) {
      statusCallback = invocation.positionalArguments[0]
          as void Function(sb.RealtimeSubscribeStatus, Object?)?;
      return channel;
    });
    when(() => client.channel(any())).thenReturn(channel);
    when(() => client.realtime).thenReturn(realtimeClient);
    when(() => client.auth).thenReturn(goTrue);
    when(() => goTrue.onAuthStateChange)
        .thenAnswer((_) => authChanges.stream);
    when(() => client.removeChannel(any())).thenAnswer((invocation) async {
      removedChannels
          .add(invocation.positionalArguments.first as sb.RealtimeChannel);
      return 'removed';
    });
    when(() => realtimeClient.setAuth(any())).thenAnswer((_) async {});
  }

  final MockSupabaseClient client = MockSupabaseClient();
  final MockRealtimeChannel channel = MockRealtimeChannel();
  final MockRealtimeClient realtimeClient = MockRealtimeClient();
  final MockGoTrueClient goTrue = MockGoTrueClient();
  final StreamController<sb.AuthState> authChanges =
      StreamController<sb.AuthState>.broadcast();
  final Map<String, void Function(sb.PostgresChangePayload)> tableCallbacks = {};
  final List<sb.RealtimeChannel> removedChannels = [];
  void Function(sb.RealtimeSubscribeStatus, Object?)? statusCallback;

  Future<void> dispose() => authChanges.close();
}
