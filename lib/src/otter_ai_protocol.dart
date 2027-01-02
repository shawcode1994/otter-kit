import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'otter_ai_models.dart';

/// 支持代理失败后直连重试的纯 HTTP 客户端。
///
/// 默认使用系统代理设置；当请求因代理不可达、拒绝连接、隧道失败或 HTTP 407 失败时，
/// 对可重放的 [http.Request] 自动回退至 `findProxy = (_) => 'DIRECT'` 直连重试一次。
class OtterAiHttpClient extends http.BaseClient {
  OtterAiHttpClient({
    http.Client? primaryClient,
    http.Client Function()? directClientFactory,
    this.connectionTimeout = const Duration(seconds: 20),
    this.enableDirectRetry = true,
  }) : _primary = primaryClient ?? http.Client(),
       _directFactory =
           directClientFactory ?? (() => _buildDirectClient(connectionTimeout));

  final http.Client _primary;
  final http.Client Function() _directFactory;
  final Duration connectionTimeout;
  final bool enableDirectRetry;

  http.Client? _direct;
  bool _closed = false;
  bool _retriedDirect = false;

  /// 生命周期内是否触发过直连重试。
  bool get retriedDirect => _retriedDirect;

  static http.Client _buildDirectClient(Duration timeout) {
    final io = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'DIRECT';
    return IOClient(io);
  }

  /// 判断异常是否属于代理或传输层建连失败（可安全回退直连重试）。
  static bool isProxyFailure(Object error) {
    if (error is SocketException) return true;
    final lower = '$error'.toLowerCase();
    return lower.contains('proxy') ||
        lower.contains('tunnel') ||
        lower.contains('407') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection closed') ||
        lower.contains('broken pipe') ||
        lower.contains('socketexception') ||
        lower.contains('timed out');
  }

  static http.Request _cloneRequest(http.Request src) =>
      http.Request(src.method, src.url)
        ..headers.addAll(src.headers)
        ..followRedirects = src.followRedirects
        ..maxRedirects = src.maxRedirects
        ..persistentConnection = src.persistentConnection
        ..encoding = src.encoding
        ..bodyBytes = src.bodyBytes;

  Future<http.StreamedResponse> _sendDirect(http.Request request) {
    _retriedDirect = true;
    final client = _direct ??= _directFactory();
    return client.send(request);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed) {
      throw http.ClientException('OtterAiHttpClient is closed.', request.url);
    }
    final canRetry = enableDirectRetry && request is http.Request;
    final snapshot = canRetry ? _cloneRequest(request) : null;
    try {
      final resp = await _primary.send(request);
      if (canRetry && !_closed && resp.statusCode == 407) {
        try {
          await resp.stream.drain<void>();
        } on Object {
          // 忽略代理 407 响应体清理错误，继续尝试直连。
        }
        return await _sendDirect(snapshot!);
      }
      return resp;
    } on Object catch (e) {
      if (!canRetry || _closed || !isProxyFailure(e)) rethrow;
      return _sendDirect(snapshot!);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _primary.close();
    _direct?.close();
    _direct = null;
  }
}

abstract class _OtterSseParserBase {
  final StringBuffer _text = StringBuffer();
  final StringBuffer _thinking = StringBuffer();
  int promptTokens = 0;
  int completionTokens = 0;
  int cachedTokens = 0;
  bool streamedAny = false;

  dynamic _decodeSseData(String line) {
    final data = extractOtterSseData(line);
    if (data == null || data == '[DONE]') return null;
    try {
      return jsonDecode(data);
    } on FormatException {
      return null;
    }
  }

  void _emitText(List<OtterAiSseDelta> out, String value) {
    streamedAny = true;
    _text.write(value);
    out.add(OtterAiSseDelta.text(value));
  }

  void _emitThinking(List<OtterAiSseDelta> out, String value) {
    streamedAny = true;
    _thinking.write(value);
    out.add(OtterAiSseDelta.thinking(value));
  }

  OtterAiRoundResult _buildResult({
    List<OtterAiThinkingBlock> thinkingBlocks = const [],
    List<OtterAiToolCall> toolCalls = const [],
  }) => OtterAiRoundResult(
    text: _text.toString(),
    thinking: _thinking.toString(),
    thinkingBlocks: thinkingBlocks,
    toolCalls: toolCalls,
    promptTokens: promptTokens,
    completionTokens: completionTokens,
    cachedTokens: cachedTokens,
  );
}

/// OpenAI / OpenAI 兼容 `/chat/completions` SSE 增量累加器。
class OtterOpenAiSseParser extends _OtterSseParserBase {
  final Map<int, OtterAiToolCall> _toolCalls = {};

  List<OtterAiSseDelta> feedLine(String line) {
    final decoded = _decodeSseData(line);
    if (decoded is! Map) return const [];

    final err = decoded['error'];
    if (err is Map) throw StateError('${err['message'] ?? err}');

    final usage = decoded['usage'];
    if (usage is Map) {
      final pt = otterAsInt(usage['prompt_tokens']);
      if (pt != null) promptTokens = pt;
      final ct = otterAsInt(usage['completion_tokens']);
      if (ct != null) completionTokens = ct;
      final details = usage['prompt_tokens_details'];
      final cached =
          (details is Map ? otterAsInt(details['cached_tokens']) : null) ??
          otterAsInt(usage['prompt_cache_hit_tokens']);
      if (cached != null) cachedTokens = cached;
    }

    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) return const [];
    final first = choices.first;
    final delta = first is Map ? first['delta'] : null;
    if (delta is! Map) return const [];

    final out = <OtterAiSseDelta>[];
    final reasoning =
        otterNonEmptyStr(delta['reasoning_content']) ??
        otterNonEmptyStr(delta['reasoning']);
    if (reasoning != null) _emitThinking(out, reasoning);

    final content = otterNonEmptyStr(delta['content']);
    if (content != null) _emitText(out, content);

    final tcs = delta['tool_calls'];
    if (tcs is List) {
      for (final tc in tcs) {
        if (tc is! Map) continue;
        streamedAny = true;
        final idx = otterAsInt(tc['index']) ?? 0;
        final entry = _toolCalls.putIfAbsent(
          idx,
          () => OtterAiToolCall(id: 'call_$idx', name: ''),
        );
        final id = otterNonEmptyStr(tc['id']);
        if (id != null) entry.id = id;
        final fn = tc['function'];
        if (fn is Map) {
          final name = fn['name'];
          if (name is String && name.isNotEmpty) entry.name += name;
          final args = fn['arguments'];
          if (args is String && args.isNotEmpty) entry.rawArguments += args;
        }
      }
    }
    return out;
  }

  OtterAiRoundResult finish() {
    final keys = _toolCalls.keys.toList()..sort();
    return _buildResult(
      toolCalls: [
        for (final k in keys)
          if (_toolCalls[k]!.name.trim().isNotEmpty) _toolCalls[k]!,
      ],
    );
  }
}

/// Anthropic `/v1/messages` SSE 增量累加器（完整捕获 `thinking` + `signature_delta` 与 `tool_use`）。
class OtterAnthropicSseParser extends _OtterSseParserBase {
  final Map<int, OtterAiThinkingBlock> _thinkingBlocks = {};
  final Map<int, OtterAiToolCall> _toolCalls = {};
  final Map<int, Map<String, dynamic>> _initialToolInputs = {};
  final Set<int> _sawToolJsonDelta = {};

  void _applyUsage(dynamic usage) {
    if (usage is! Map) return;
    final it = otterAsInt(usage['input_tokens']);
    if (it != null) promptTokens = it;
    final cr = otterAsInt(usage['cache_read_input_tokens']);
    if (cr != null) cachedTokens = cr;
    final ot = otterAsInt(usage['output_tokens']);
    if (ot != null) completionTokens = ot;
  }

  List<OtterAiSseDelta> feedLine(String line) {
    final decoded = _decodeSseData(line);
    if (decoded is! Map) return const [];

    final out = <OtterAiSseDelta>[];
    switch (decoded['type']) {
      case 'error':
        final err = decoded['error'];
        final msg = err is Map ? '${err['message'] ?? err}' : '$err';
        throw StateError('Anthropic stream error: $msg');
      case 'message_start':
        final msg = decoded['message'];
        if (msg is Map) _applyUsage(msg['usage']);
      case 'message_delta':
        _applyUsage(decoded['usage']);
      case 'content_block_start':
        _handleBlockStart(decoded, out);
      case 'content_block_delta':
        _handleBlockDelta(decoded, out);
    }
    return out;
  }

  void _handleBlockStart(Map decoded, List<OtterAiSseDelta> out) {
    final idx = otterAsInt(decoded['index']) ?? 0;
    final cb = decoded['content_block'];
    if (cb is! Map) return;
    switch (cb['type']) {
      case 'thinking':
        final entry = _thinkingBlocks.putIfAbsent(
          idx,
          OtterAiThinkingBlock.new,
        );
        final t = otterNonEmptyStr(cb['thinking']);
        if (t != null) {
          entry.thinking += t;
          _emitThinking(out, t);
        }
        final sig = otterNonEmptyStr(cb['signature']);
        if (sig != null) entry.signature += sig;
      case 'redacted_thinking':
        final rawData = otterNonEmptyStr(cb['data']);
        if (rawData != null) {
          _thinkingBlocks[idx] = OtterAiThinkingBlock(redactedData: rawData);
        }
      case 'text':
        final t = otterNonEmptyStr(cb['text']);
        if (t != null) _emitText(out, t);
      case 'tool_use':
        streamedAny = true;
        final id = otterNonEmptyStr(cb['id']) ?? 'toolu_$idx';
        final name = cb['name'] is String ? cb['name'] as String : '';
        _toolCalls[idx] = OtterAiToolCall(id: id, name: name);
        final input = cb['input'];
        if (input is Map && input.isNotEmpty) {
          _initialToolInputs[idx] = Map<String, dynamic>.from(input);
        }
    }
  }

  void _handleBlockDelta(Map decoded, List<OtterAiSseDelta> out) {
    final idx = otterAsInt(decoded['index']) ?? 0;
    final delta = decoded['delta'];
    if (delta is! Map) return;
    switch (delta['type']) {
      case 'text_delta':
        final t = otterNonEmptyStr(delta['text']);
        if (t != null) _emitText(out, t);
      case 'thinking_delta':
        final t = otterNonEmptyStr(delta['thinking']);
        if (t != null) {
          _thinkingBlocks
              .putIfAbsent(idx, OtterAiThinkingBlock.new)
              .thinking += t;
          _emitThinking(out, t);
        }
      case 'signature_delta':
        final sig = otterNonEmptyStr(delta['signature']);
        if (sig != null) {
          _thinkingBlocks
              .putIfAbsent(idx, OtterAiThinkingBlock.new)
              .signature += sig;
        }
      case 'input_json_delta':
        final pj = delta['partial_json'];
        final tc = _toolCalls[idx];
        if (pj is String && tc != null) {
          streamedAny = true;
          _sawToolJsonDelta.add(idx);
          tc.rawArguments += pj;
        }
    }
  }

  OtterAiRoundResult finish() {
    final tKeys = _thinkingBlocks.keys.toList()..sort();
    final blocks = [
      for (final k in tKeys)
        if (_thinkingBlocks[k]!.isRedacted ||
            _thinkingBlocks[k]!.thinking.isNotEmpty ||
            _thinkingBlocks[k]!.signature.isNotEmpty)
          _thinkingBlocks[k]!,
    ];
    final cKeys = _toolCalls.keys.toList()..sort();
    final calls = <OtterAiToolCall>[];
    for (final k in cKeys) {
      final tc = _toolCalls[k]!;
      if (tc.name.trim().isEmpty) continue;
      if (!_sawToolJsonDelta.contains(k) &&
          tc.rawArguments.isEmpty &&
          _initialToolInputs.containsKey(k)) {
        tc.rawArguments = jsonEncode(_initialToolInputs[k]);
      }
      calls.add(tc);
    }
    return _buildResult(thinkingBlocks: blocks, toolCalls: calls);
  }
}

/// Google Gemini `:streamGenerateContent?alt=sse` 增量累加器（支持 `thought` 与 `thoughtSignature`）。
class OtterGeminiSseParser extends _OtterSseParserBase {
  final List<OtterAiToolCall> _toolCalls = [];
  String? _pendingThoughtSignature;

  List<OtterAiSseDelta> feedLine(String line) {
    final decoded = _decodeSseData(line);
    if (decoded == null) return const [];
    return feedDecoded(decoded);
  }

  List<OtterAiSseDelta> feedDecoded(dynamic decoded) {
    final out = <OtterAiSseDelta>[];
    if (decoded is List) {
      for (final item in decoded) {
        out.addAll(feedDecoded(item));
      }
      return out;
    }
    if (decoded is! Map) return out;

    final err = decoded['error'];
    if (err is Map) throw StateError('${err['message'] ?? err}');

    final usage = decoded['usageMetadata'];
    if (usage is Map) {
      final pt = otterAsInt(usage['promptTokenCount']);
      if (pt != null) promptTokens = pt;
      final thoughts = otterAsInt(usage['thoughtsTokenCount']) ?? 0;
      final ct = otterAsInt(usage['candidatesTokenCount']);
      if (ct != null) {
        completionTokens = ct + thoughts;
      } else if (thoughts > 0) {
        completionTokens = thoughts;
      }
      final cached = otterAsInt(usage['cachedContentTokenCount']);
      if (cached != null) cachedTokens = cached;
    }

    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      final feedback = decoded['promptFeedback'];
      if (feedback is Map && feedback['blockReason'] != null) {
        throw StateError('请求被安全策略拦截（${feedback['blockReason']}）');
      }
      return out;
    }
    final first = candidates.first;
    final content = first is Map ? first['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) return out;

    for (final part in parts) {
      if (part is! Map) continue;
      final isThought = part['thought'] == true;
      final partSig =
          otterNonEmptyStr(part['thoughtSignature']) ??
          otterNonEmptyStr(part['thought_signature']);
      final t = otterNonEmptyStr(part['text']);
      if (t != null) {
        if (isThought) {
          if (partSig != null) _pendingThoughtSignature = partSig;
          _emitThinking(out, t);
        } else {
          _emitText(out, t);
        }
      } else if (isThought && partSig != null) {
        _pendingThoughtSignature = partSig;
      }

      final fc = part['functionCall'];
      if (fc is Map) {
        final name = otterNonEmptyStr(fc['name']);
        if (name == null) continue;
        streamedAny = true;
        final rawArgsVal = fc['args'];
        final rawArgs = rawArgsVal == null
            ? '{}'
            : (rawArgsVal is String ? rawArgsVal : jsonEncode(rawArgsVal));
        final sig =
            partSig ??
            otterNonEmptyStr(fc['thoughtSignature']) ??
            otterNonEmptyStr(fc['thought_signature']) ??
            _pendingThoughtSignature;
        if (sig != null && sig == _pendingThoughtSignature) {
          _pendingThoughtSignature = null;
        }
        _toolCalls.add(
          OtterAiToolCall(
            id: otterNonEmptyStr(fc['id']) ?? 'gemini_call_${_toolCalls.length}',
            name: name,
            rawArguments: rawArgs,
            thoughtSignature: sig,
          ),
        );
      }
    }
    return out;
  }

  OtterAiRoundResult finish() =>
      _buildResult(toolCalls: List<OtterAiToolCall>.of(_toolCalls));
}
