import 'package:http/http.dart' as http;

class AppHttpClient {
  static final http.Client shared = http.Client();
}
