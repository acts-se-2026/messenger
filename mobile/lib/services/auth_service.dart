import 'http_service.dart';

class AuthService {
  final HttpService _http = HttpService.instance;

  Future<bool> login(String username, String password) async {
    final response = await _http.post(
      "/login",
      {
        "username": username,
        "password": password
      }
    );

    return response.statusCode == 200;
  }

  Future<bool> register(String username, String password) async {
    final response = await _http.post(
      "/register",
      {
        "username": username,
        "password": password
      }
    );

    return response.statusCode == 200 || response.statusCode == 201;
  }
}