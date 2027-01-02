import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otter_kit/otter_kit.dart';

void main() {
  group('URL normalizers', () {
    test('normalizeOpenAiBaseUrl appends /v1 when missing', () {
      expect(normalizeOpenAiBaseUrl(''), otterDefaultOpenAiBaseUrl);
      expect(
        normalizeOpenAiBaseUrl('https://api.deepseek.com/'),
        'https://api.deepseek.com/v1',
      );
      expect(
        normalizeOpenAiBaseUrl('https://open.bigmodel.cn/api/paas/v4/'),
        'https://open.bigmodel.cn/api/paas/v4',
      );
    });

    test('openAiCompletionsUrl handles /v1, /openai, and full path', () {
      expect(
        openAiCompletionsUrl(''),
        'https://api.openai.com/v1/chat/completions',
      );
      expect(
        openAiCompletionsUrl('https://proxy.example.com'),
        'https://proxy.example.com/v1/chat/completions',
      );
      expect(
        openAiCompletionsUrl(
          'https://generativelanguage.googleapis.com/v1beta/openai/',
        ),
        'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
      );
      expect(
        openAiCompletionsUrl('https://proxy.example.com/v1/chat/completions/'),
        'https://proxy.example.com/v1/chat/completions',
      );
    });

    test('anthropicMessagesUrl falls back off openai host', () {
      expect(
        anthropicMessagesUrl(''),
        'https://api.anthropic.com/v1/messages',
      );
      expect(
        anthropicMessagesUrl('https://api.openai.com/v1'),
        'https://api.anthropic.com/v1/messages',
      );
      expect(
        anthropicMessagesUrl('https://claude.example.com/v1/'),
        'https://claude.example.com/v1/messages',
      );
      expect(
        anthropicMessagesUrl('https://claude.example.com/messages'),
        'https://claude.example.com/messages',
      );
    });

    test('geminiStreamUrl handles models prefix and alt=sse', () {
      expect(
        geminiStreamUrl('', 'models/gemini-2.5-pro'),
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:streamGenerateContent?alt=sse',
      );
      expect(
        geminiStreamUrl(
          'https://gemini.example.com/v1',
          'gemini-2.5-flash',
        ),
        'https://gemini.example.com/v1/models/gemini-2.5-flash:streamGenerateContent?alt=sse',
      );
      expect(
        geminiStreamUrl(
          'https://gemini.example.com/v1beta/models/m:streamGenerateContent?key=x',
          'm',
        ),
        'https://gemini.example.com/v1beta/models/m:streamGenerateContent?key=x&alt=sse',
      );
    });
  });

  group('OtterAiHttpClient direct retry', () {
    test('retries direct on SocketException proxy failure', () async {
      var primaryHits = 0;
      var directHits = 0;
      final client = OtterAiHttpClient(
        primaryClient: MockClient((req) async {
          primaryHits++;
          throw const SocketException('Connection refused (127.0.0.1:7890)');
        }),
        directClientFactory: () => MockClient((req) async {
          directHits++;
          return http.Response(req.body, 200);
        }),
      );
      addTearDown(client.close);

      final resp = await client.post(
        Uri.parse('https://api.example.com/v1/chat/completions'),
        body: '{"ping":true}',
      );
      expect(resp.statusCode, 200);
      expect(resp.body, '{"ping":true}');
      expect(primaryHits, 1);
      expect(directHits, 1);
      expect(client.retriedDirect, isTrue);
    });

    test('retries direct on HTTP 407 proxy auth error', () async {
      var directHits = 0;
      final client = OtterAiHttpClient(
        primaryClient: MockClient((req) async => http.Response('auth', 407)),
        directClientFactory: () => MockClient((req) async {
          directHits++;
          return http.Response('ok', 200);
        }),
      );
      addTearDown(client.close);

      final resp = await client.post(
        Uri.parse('https://api.example.com/v1/chat/completions'),
        body: '{}',
      );
      expect(resp.statusCode, 200);
      expect(resp.body, 'ok');
      expect(directHits, 1);
    });
  });

  group('SSE parsers', () {
    test('OtterOpenAiSseParser parses thinking, text, tool calls, usage', () {
      final parser = OtterOpenAiSseParser();
      final deltas = <OtterAiSseDelta>[];
      final lines = [
        ': keepalive',
        'data: {"choices":[{"delta":{"reasoning_content":"plan "}}]}',
        'data: {"choices":[{"delta":{"content":"hi "}}]}',
        'data: {"choices":[{"delta":{"content":"there"}}]}',
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"read_","arguments":"{\\"path\\":"}}]}}]}',
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"file","arguments":"\\"a.dart\\"}"}}]}}]}',
        'data: {"usage":{"prompt_tokens":12,"completion_tokens":8,"prompt_tokens_details":{"cached_tokens":4}}}',
        'data: [DONE]',
      ];
      for (final line in lines) {
        deltas.addAll(parser.feedLine(line));
      }

      expect(deltas.length, 3);
      expect(deltas[0].kind, OtterAiSseDeltaKind.thinking);
      expect(deltas[0].value, 'plan ');
      expect(deltas[1].kind, OtterAiSseDeltaKind.text);
      expect(deltas[1].value, 'hi ');

      final res = parser.finish();
      expect(res.thinking, 'plan ');
      expect(res.text, 'hi there');
      expect(res.toolCalls.length, 1);
      expect(res.toolCalls.first.id, 'c1');
      expect(res.toolCalls.first.name, 'read_file');
      expect(res.toolCalls.first.rawArguments, '{"path":"a.dart"}');
      expect(res.promptTokens, 12);
      expect(res.completionTokens, 8);
      expect(res.cachedTokens, 4);
      expect(parser.streamedAny, isTrue);
    });

    test('OtterAnthropicSseParser parses thinking signature, text, tool_use, usage', () {
      final parser = OtterAnthropicSseParser();
      final lines = [
        'data: {"type":"message_start","message":{"usage":{"input_tokens":20,"cache_read_input_tokens":5}}}',
        'data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}',
        'data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"step 1"}}',
        'data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_abc"}}',
        'data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":"ok"}}',
        'data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"!"}}',
        'data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"tu_1","name":"lookup","input":{}}}',
        'data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"q\\":"}}',
        'data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\\"otter\\"}"}}',
        'data: {"type":"message_delta","usage":{"output_tokens":15}}',
      ];
      for (final line in lines) {
        parser.feedLine(line);
      }

      final res = parser.finish();
      expect(res.thinking, 'step 1');
      expect(res.thinkingBlocks.length, 1);
      expect(res.thinkingBlocks.first.signature, 'sig_abc');
      expect(res.text, 'ok!');
      expect(res.toolCalls.length, 1);
      expect(res.toolCalls.first.id, 'tu_1');
      expect(res.toolCalls.first.name, 'lookup');
      expect(jsonDecode(res.toolCalls.first.rawArguments), {'q': 'otter'});
      expect(res.promptTokens, 20);
      expect(res.cachedTokens, 5);
      expect(res.completionTokens, 15);
    });

    test('OtterGeminiSseParser parses thought signature, text, functionCall, usage', () {
      final parser = OtterGeminiSseParser();
      final lines = [
        'data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"hmm","thoughtSignature":"ts_1"}]}}]}',
        'data: {"candidates":[{"content":{"parts":[{"text":"answer"}]}}]}',
        'data: {"candidates":[{"content":{"parts":[{"functionCall":{"name":"get_info","args":{"id":7}}}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":6,"thoughtsTokenCount":4,"cachedContentTokenCount":2}}',
      ];
      for (final line in lines) {
        parser.feedLine(line);
      }

      final res = parser.finish();
      expect(res.thinking, 'hmm');
      expect(res.text, 'answer');
      expect(res.toolCalls.length, 1);
      expect(res.toolCalls.first.id, 'gemini_call_0');
      expect(res.toolCalls.first.name, 'get_info');
      expect(jsonDecode(res.toolCalls.first.rawArguments), {'id': 7});
      expect(res.toolCalls.first.thoughtSignature, 'ts_1');
      expect(res.promptTokens, 10);
      expect(res.completionTokens, 10);
      expect(res.cachedTokens, 2);
    });

    test('parseOtterToolArguments and stripOtterAdditionalProperties', () {
      final ok = parseOtterToolArguments('{"a":1}');
      expect(ok.error, isNull);
      expect(ok.args, {'a': 1});

      final bad = parseOtterToolArguments('[1,2]');
      expect(bad.args, isNull);
      expect(bad.error, isNotNull);

      final cleaned = stripOtterAdditionalProperties({
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'x': {'type': 'string', 'additionalProperties': false},
        },
      });
      expect(cleaned, {
        'type': 'object',
        'properties': {
          'x': {'type': 'string'},
        },
      });
    });
  });
}
