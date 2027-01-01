import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 表情动图字节缓存（文件 → bytes，有界 LRU）；真正播放交给 [OtterWebpLoop]。
abstract final class OtterExprAnim {
  static const int maxEntries = 24;
  static const int maxBytes = 32 * 1024 * 1024;

  static final LinkedHashMap<String, _CacheEntry> _cache = LinkedHashMap();
  static int _totalBytes = 0;

  static Future<Uint8List?> bytesFor(File file) {
    final path = file.path;
    final hit = _cache.remove(path);
    if (hit != null) {
      // 移动到队尾表示最近使用。
      _cache[path] = hit;
      return hit.future;
    }
    final entry = _CacheEntry();
    final future = _load(file, entry);
    entry.future = future;
    _cache[path] = entry;
    _trim();
    return future;
  }

  static Future<Uint8List?> _load(File file, _CacheEntry entry) async {
    final name = file.uri.pathSegments.isEmpty
        ? file.path
        : file.uri.pathSegments.last;
    try {
      final bytes = await file.readAsBytes();
      if (identical(_cache[file.path], entry)) {
        entry.bytes = bytes.length;
        _totalBytes += bytes.length;
        _trim();
      }
      return bytes;
    } catch (e) {
      debugPrint('[OtterExprAnim] $name failed: $e');
      evict(file.path);
      return null;
    }
  }

  static void _trim() {
    while (_cache.length > maxEntries || (_totalBytes > maxBytes && _cache.length > 1)) {
      final oldestKey = _cache.keys.first;
      final removed = _cache.remove(oldestKey);
      if (removed != null) _totalBytes -= removed.bytes;
    }
  }

  static void evict(String path) {
    final removed = _cache.remove(path);
    if (removed != null) _totalBytes -= removed.bytes;
  }

  static void clear() {
    _cache.clear();
    _totalBytes = 0;
  }

  @visibleForTesting
  static int get cachedEntryCount => _cache.length;

  @visibleForTesting
  static int get cachedByteCount => _totalBytes;
}

class _CacheEntry {
  late final Future<Uint8List?> future;
  int bytes = 0;
}
