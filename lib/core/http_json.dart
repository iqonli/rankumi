import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'constants.dart';
import 'system_proxy.dart';
import 'errors.dart';

/// 轻量 JSON HTTP 客户端：统一 UA、超时和有限重试。
class JsonHttp {
  JsonHttp({http.Client? client})
    : _client = client ?? SystemProxy.createClient();

  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 20);

  Map<String, String> _headers(Map<String, String>? extra) => {
    'User-Agent': kUserAgent,
    'Accept': 'application/json',
    ...?extra,
  };

  Future<dynamic> getJson(
    Uri uri, {
    Map<String, String>? headers,
    int retries = 2,
  }) {
    return _withRetry(
      () => _client.get(uri, headers: _headers(headers)).timeout(_timeout),
      retries: retries,
    );
  }

  Future<dynamic> postJson(
    Uri uri, {
    Object? body,
    Map<String, String>? headers,
    int retries = 0,
  }) {
    return _withRetry(
      () => _client
          .post(
            uri,
            headers: {..._headers(headers), 'Content-Type': 'application/json'},
            body: body == null ? null : jsonEncode(body),
          )
          .timeout(_timeout),
      retries: retries,
    );
  }

  Future<dynamic> postForm(
    Uri uri,
    Map<String, String> fields, {
    int retries = 0,
  }) {
    return _withRetry(
      () => _client
          .post(uri, headers: _headers(null), body: fields)
          .timeout(_timeout),
      retries: retries,
    );
  }

  Future<dynamic> _withRetry(
    Future<http.Response> Function() request, {
    required int retries,
  }) async {
    var attempt = 0;
    while (true) {
      try {
        final response = await request();
        final status = response.statusCode;
        if (status >= 200 && status < 300) {
          if (response.bodyBytes.isEmpty) return null;
          return jsonDecode(utf8.decode(response.bodyBytes));
        }
        final retryable = status == 429 || status >= 500;
        if (retryable && attempt < retries) {
          attempt++;
          final seconds = int.tryParse(response.headers['retry-after'] ?? '');
          await Future<void>.delayed(
            seconds != null && seconds > 0
                ? Duration(seconds: seconds > 30 ? 30 : seconds)
                : Duration(milliseconds: 400 * attempt),
          );
          continue;
        }
        throw ApiException(
          '请求失败（HTTP $status）',
          statusCode: status,
          body: response.body,
        );
      } on TimeoutException {
        if (attempt < retries) {
          attempt++;
          continue;
        }
        throw ApiException('请求超时，请检查网络后重试');
      } on http.ClientException catch (error) {
        if (attempt < retries) {
          attempt++;
          continue;
        }
        throw ApiException('网络连接失败：${error.message}');
      }
    }
  }

  void close() => _client.close();
}
