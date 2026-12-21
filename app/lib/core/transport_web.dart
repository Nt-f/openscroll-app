import 'package:http/browser_client.dart';
import 'package:http/http.dart' as http;

const isWeb = true;

/// Cross-origin proxies need the browser to carry the store cookies, which it
/// only does with credentials. Same-origin needs nothing.
http.Client createClient({required bool withCredentials}) => BrowserClient()..withCredentials = withCredentials;
