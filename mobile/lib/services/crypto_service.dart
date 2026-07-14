import 'dart:convert';
import 'package:crypto/crypto.dart';

class Hasher {
  static final Hasher instance = Hasher._();
  Hasher._();

  String hashPassword(String password) {
    final bytes = utf8.encode(password);
    return sha256.convert(bytes).toString();
  }
}