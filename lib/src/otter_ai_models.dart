import 'dart:convert';

/// 底层流式传输协议（零 Genkit，纯 HTTP SSE）。
enum OtterAiProtocol { openAiCompat, anthropic, gemini }

/// 默认协议端点前缀。
const String otterDefaultOpenAiBaseUrl = 'https://api.openai.com/v1';
const String otterDefaultAnthropicBaseUrl = 'https://api.anthropic.com';
const String otterDefaultGeminiBaseUrl =
    'https://generativelanguage.googleapis.com';

/// 协议无关的工具描述定义。
class OtterAiToolSpec {
  const OtterAiToolSpec({
    required this.name,
    required this.description,
    required this.schema,
    this.write = false,
    this.label = '',
  });

  final String name;
  final String description;
  final Map<String, dynamic> schema;

  /// 会修改配置或状态的工具标记（供上层决定是否弹确认卡）。
  final bool write;

  /// 界面展示名称。
  final String label;
}

/// 运行结束状态。
enum OtterAiEnd { done, aborted, failed }

/// 单次对话回合（含多轮工具调用）累计的 Token 用量。
class OtterAiTurnUsage {
  const OtterAiTurnUsage({
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.cachedTokens = 0,
    this.rounds = 0,
  });

  final int promptTokens;
  final int completionTokens;
  final int cachedTokens;
  final int rounds;

  int get totalTokens => promptTokens + completionTokens;
  bool get hasAny => promptTokens > 0 || completionTokens > 0;

  OtterAiTurnUsage add({
    int promptTokens = 0,
    int completionTokens = 0,
    int cachedTokens = 0,
    int rounds = 1,
  }) => OtterAiTurnUsage(
    promptTokens: this.promptTokens + promptTokens,
    completionTokens: this.completionTokens + completionTokens,
    cachedTokens: this.cachedTokens + cachedTokens,
    rounds: this.rounds + rounds,
  );
}

/// 一次完整运行（可能跨多轮工具调用）的最终结果。
class OtterAiRunResult {
  const OtterAiRunResult(
    this.end, {
    this.text = '',
    this.thinking = '',
    this.error,
    this.usage = const OtterAiTurnUsage(),
    this.emittedAnyOutput = false,
  });

  final OtterAiEnd end;
  final String text;
  final String thinking;
  final String? error;
  final OtterAiTurnUsage usage;
  final bool emittedAnyOutput;
}

/// 思考内容块（保留 Anthropic cryptographic `signature` 或 `redacted_thinking` 数据）。
class OtterAiThinkingBlock {
  OtterAiThinkingBlock({
    this.thinking = '',
    this.signature = '',
    this.redactedData,
  });

  String thinking;
  String signature;
  final String? redactedData;

  bool get isRedacted => redactedData != null && redactedData!.isNotEmpty;
}

/// 模型发起的单个工具调用（保留原始 JSON 参数与 Gemini `thoughtSignature`）。
class OtterAiToolCall {
  OtterAiToolCall({
    required this.id,
    required this.name,
    this.rawArguments = '',
    this.thoughtSignature,
  });

  String id;
  String name;
  String rawArguments;
  String? thoughtSignature;
}

/// 单行 SSE 解析出的文本或思考增量。
enum OtterAiSseDeltaKind { text, thinking }

class OtterAiSseDelta {
  const OtterAiSseDelta(this.kind, this.value);

  const OtterAiSseDelta.text(this.value) : kind = OtterAiSseDeltaKind.text;
  const OtterAiSseDelta.thinking(this.value)
    : kind = OtterAiSseDeltaKind.thinking;

  final OtterAiSseDeltaKind kind;
  final String value;
}

/// 单轮模型响应汇总。
class OtterAiRoundResult {
  const OtterAiRoundResult({
    this.text = '',
    this.thinking = '',
    this.thinkingBlocks = const [],
    this.toolCalls = const [],
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.cachedTokens = 0,
  });

  final String text;
  final String thinking;
  final List<OtterAiThinkingBlock> thinkingBlocks;
  final List<OtterAiToolCall> toolCalls;
  final int promptTokens;
  final int completionTokens;
  final int cachedTokens;
}

/// 协议无关的多轮对话消息。
sealed class OtterAiWireMessage {
  const OtterAiWireMessage();
}

final class OtterAiUserWireMessage extends OtterAiWireMessage {
  const OtterAiUserWireMessage(this.text);
  final String text;
}

final class OtterAiAssistantWireMessage extends OtterAiWireMessage {
  const OtterAiAssistantWireMessage({
    this.text = '',
    this.thinking = '',
    this.thinkingBlocks = const [],
    this.toolCalls = const [],
  });

  final String text;
  final String thinking;
  final List<OtterAiThinkingBlock> thinkingBlocks;
  final List<OtterAiToolCall> toolCalls;
}

final class OtterAiToolResultWireMessage extends OtterAiWireMessage {
  const OtterAiToolResultWireMessage({
    required this.toolCallId,
    required this.toolName,
    required this.content,
  });

  final String toolCallId;
  final String toolName;
  final String content;
}

/// 严格解析模型工具调用参数 JSON，拒绝静默回退为空对象。
({Map<String, dynamic>? args, String? error}) parseOtterToolArguments(
  String rawArguments,
) {
  final trimmed = rawArguments.trim();
  if (trimmed.isEmpty) {
    return (args: <String, dynamic>{}, error: null);
  }
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is Map) {
      return (args: Map<String, dynamic>.from(decoded), error: null);
    }
    return (args: null, error: '参数必须是 JSON 对象');
  } on FormatException catch (e) {
    return (args: null, error: e.message);
  } on Object catch (e) {
    return (args: null, error: '$e');
  }
}

/// 递归移除 Gemini REST API 不接受的 `additionalProperties` 字段。
dynamic stripOtterAdditionalProperties(dynamic value) {
  if (value is Map) {
    final out = <String, dynamic>{};
    value.forEach((k, v) {
      final key = '$k';
      if (key == 'additionalProperties') return;
      out[key] = stripOtterAdditionalProperties(v);
    });
    return out;
  }
  if (value is List) {
    return [for (final item in value) stripOtterAdditionalProperties(item)];
  }
  return value;
}

int? otterAsInt(dynamic v) => v is num ? v.toInt() : null;

String? otterNonEmptyStr(dynamic v) {
  if (v is! String) return null;
  return v.isEmpty ? null : v;
}

String? extractOtterSseData(String line) {
  final trimmed = line.trim();
  if (!trimmed.startsWith('data:')) return null;
  final data = trimmed.substring(5).trim();
  return data.isEmpty ? null : data;
}

String _stripTrailingSlashes(String raw) {
  var base = raw.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return base;
}

final RegExp _versionSuffixRe = RegExp(r'/v\d+[a-z]*$');

/// OpenAI / OpenAI 兼容基础地址归一化（缺省补 `/v1`）。
String normalizeOpenAiBaseUrl(
  String raw, {
  String defaultBaseUrl = otterDefaultOpenAiBaseUrl,
}) {
  final base = _stripTrailingSlashes(raw);
  if (base.isEmpty) return _stripTrailingSlashes(defaultBaseUrl);
  if (_versionSuffixRe.hasMatch(base)) return base;
  return '$base/v1';
}

/// OpenAI / OpenAI 兼容 `/chat/completions` 端点归一化。
String openAiCompletionsUrl(
  String raw, {
  String defaultBaseUrl = otterDefaultOpenAiBaseUrl,
}) {
  var base = _stripTrailingSlashes(raw);
  if (base.isEmpty) base = _stripTrailingSlashes(defaultBaseUrl);
  if (base.endsWith('/chat/completions')) return base;
  if (_versionSuffixRe.hasMatch(base) || base.endsWith('/openai')) {
    return '$base/chat/completions';
  }
  return '$base/v1/chat/completions';
}

/// Anthropic `/v1/messages` 端点归一化。
String anthropicMessagesUrl(String raw) {
  final base = _stripTrailingSlashes(raw);
  if (base.isEmpty || base.toLowerCase().contains('api.openai.com')) {
    return '$otterDefaultAnthropicBaseUrl/v1/messages';
  }
  if (base.endsWith('/v1/messages') || base.endsWith('/messages')) return base;
  if (base.endsWith('/v1')) return '$base/messages';
  return '$base/v1/messages';
}

/// Google Gemini `:streamGenerateContent?alt=sse` 端点归一化。
String geminiStreamUrl(String raw, String model) {
  var base = _stripTrailingSlashes(raw);
  if (base.isEmpty || base.toLowerCase().contains('api.openai.com')) {
    base = otterDefaultGeminiBaseUrl;
  }
  if (base.contains(':streamGenerateContent')) {
    if (base.contains('alt=sse')) return base;
    return base.contains('?') ? '$base&alt=sse' : '$base?alt=sse';
  }
  final modelName = model.trim().replaceFirst(RegExp(r'^models/'), '');
  if (base.endsWith('/v1beta') || base.endsWith('/v1')) {
    return '$base/models/$modelName:streamGenerateContent?alt=sse';
  }
  return '$base/v1beta/models/$modelName:streamGenerateContent?alt=sse';
}
