import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'family_config.dart';
import 'otter_expr_anim.dart';

typedef _ManifestEntry = ({String md5, int bytes});

/// 表情资源管理（v5 四区扁平契约）。
///
/// - 包内静帧：`assets/otter/expr/still/<key>.webp`（270×270）
/// - 远端动图：`library/common/expr/anim/<key>.webp`（540×540，按需缓存）
/// - 远端静帧：`library/common/expr/still/<key>.webp`（270×270）
abstract final class OtterExprStore {
  static const _fallbackBase = '${FamilyConfig.defaultLibraryBase}common/expr/';

  /// 远端动图最大解码目标尺寸（px，供 OtterExprImage 按 DPR 裁剪解码）。
  static const int animSize = 540;

  /// 本地缓存目录世代名（v5 隔离并自动清理旧世代缓存）。
  static String _version = 'v5';
  static String get version => _version;

  static final Set<String> _prunedRoots = {};
  static Map<String, _ManifestEntry>? _manifestMeta;
  static Future<void>? _manifestRefresh;
  static bool _manifestCheckedRemote = false;

  /// 进行中与已成功的 Future：按 `key` 缓存（有界 LRU，上限 32）。
  static const int _maxAnimCacheEntries = 32;
  static final Map<String, Future<File?>> _anim = {};

  /// 调试日志开关（默认仅出错时输出，避免刷屏）。
  static bool verboseLogging = false;

  /// App 启动时可选配置本地缓存世代名。
  static void configure({required String version}) {
    _version = version;
    _prunedRoots.clear();
    _manifestMeta = null;
    _manifestRefresh = null;
    _manifestCheckedRemote = false;
    _anim.clear();
  }

  static String stillAssetPath(String key) =>
      'assets/otter/expr/still/$key.webp';

  static String get _remoteBase {
    final url = FamilyConfig.current.value?.exprBase ?? '';
    return url.isNotEmpty ? url : _fallbackBase;
  }

  static Uri remoteAnimUri(String key) =>
      Uri.parse('${_remoteBase}anim/$key.webp');

  static Uri remoteStillUri(String key) =>
      Uri.parse('${_remoteBase}still/$key.webp');

  /// 清理 `otter-expr/` 下除当前 [version] 外的旧世代缓存目录。
  @visibleForTesting
  static Future<void> pruneStaleCachesIn(Directory exprParent) async {
    if (!await exprParent.exists()) return;
    try {
      await for (final entity in exprParent.list(followLinks: false)) {
        final name = entity.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .lastOrNull;
        if (name == null || name == _version) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<Directory> _cacheRoot() async {
    final dir = await getApplicationSupportDirectory();
    final parent = Directory('${dir.path}/otter-expr');
    final pruneKey = '${parent.path}#$_version';
    if (_prunedRoots.add(pruneKey)) {
      await pruneStaleCachesIn(parent);
    }
    final root = Directory('${parent.path}/$_version');
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  static Map<String, _ManifestEntry> _parseManifest(Map<String, dynamic> json) {
    final files = json['files'] as Map<String, dynamic>? ?? {};
    return {
      for (final e in files.entries)
        if (e.value is Map)
          e.key: (
            md5: (e.value as Map)['md5'] as String? ?? '',
            bytes: ((e.value as Map)['bytes'] as num?)?.toInt() ?? 0,
          ),
    };
  }

  static Future<Map<String, _ManifestEntry>> _loadLocalManifest() async {
    if (_manifestMeta != null) return _manifestMeta!;
    final cache = await _cacheRoot();
    final manifestFile = File('${cache.path}/manifest.json');
    if (await manifestFile.exists()) {
      try {
        final raw = await manifestFile.readAsString();
        final json = jsonDecode(raw) as Map<String, dynamic>;
        _manifestMeta = _parseManifest(json);
        return _manifestMeta!;
      } catch (_) {}
    }
    return const {};
  }

  static Future<void> _invalidateStale(
    Directory root,
    Map<String, _ManifestEntry> prev,
    Map<String, _ManifestEntry> next,
  ) async {
    const prefix = 'anim/';
    for (final entry in next.entries) {
      if (!entry.key.startsWith(prefix) || !entry.key.endsWith('.webp')) {
        continue;
      }
      final fileName = entry.key.substring(prefix.length);
      if (fileName.contains('/')) continue;
      final key = fileName.substring(0, fileName.length - 5);
      final dest = File('${root.path}/${entry.key}');
      if (!await dest.exists()) continue;
      final oldMeta = prev[entry.key];
      final md5Changed =
          oldMeta != null && oldMeta.md5.isNotEmpty && entry.value.md5 != oldMeta.md5;
      final sizeChanged =
          entry.value.bytes > 0 && await dest.length() != entry.value.bytes;
      if (md5Changed || sizeChanged) {
        try {
          await dest.delete();
        } catch (_) {}
        OtterExprAnim.evict(dest.path);
        _anim.remove(key);
        if (verboseLogging) {
          debugPrint('[OtterExprStore] evicted stale ${entry.key}');
        }
      }
    }
  }

  static Future<void> _refreshRemoteManifest() {
    final existing = _manifestRefresh;
    if (existing != null) return existing;
    final fut = () async {
      try {
        final cache = await _cacheRoot();
        final prev = await _loadLocalManifest();
        final manifestFile = File('${cache.path}/manifest.json');
        final url = Uri.parse('${_remoteBase}manifest.json');
        final r = await http.get(url).timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) {
          throw StateError('expr manifest ${r.statusCode}');
        }
        final json = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        final next = _parseManifest(json);
        await _invalidateStale(cache, prev, next);
        await manifestFile.parent.create(recursive: true);
        final tmp = File('${manifestFile.path}.part');
        await tmp.writeAsBytes(r.bodyBytes);
        await tmp.rename(manifestFile.path);
        _manifestMeta = next;
        _manifestCheckedRemote = true;
      } catch (e) {
        if (verboseLogging) {
          debugPrint('[OtterExprStore] manifest refresh failed: $e');
        }
      } finally {
        _manifestRefresh = null;
      }
    }();
    _manifestRefresh = fut;
    return fut;
  }

  /// 清空内存任务缓存（如切换环境或测试）。
  static void clearMemoryCache() {
    _anim.clear();
    _manifestMeta = null;
    _manifestCheckedRemote = false;
  }

  /// 获取本地动图缓存文件；命中缓存立即返回不阻塞 manifest，未命中走 OSS 下载。
  static Future<File?> animFile(String key) {
    final existing = _anim.remove(key);
    if (existing != null) {
      _anim[key] = existing;
      return existing;
    }
    while (_anim.length >= _maxAnimCacheEntries) {
      _anim.remove(_anim.keys.first);
    }
    late final Future<File?> fut;
    fut = _fetchAnim(
      key,
      onFail: () {
        if (identical(_anim[key], fut)) _anim.remove(key);
      },
    );
    _anim[key] = fut;
    return fut;
  }

  static Future<File?> _fetchAnim(
    String key, {
    required VoidCallback onFail,
  }) async {
    final name = 'anim/$key.webp';
    try {
      final root = await _cacheRoot();
      final dest = File('${root.path}/$name');
      final hasLocal = await dest.exists() && await dest.length() > 512;
      if (hasLocal) {
        // 命中本地缓存立刻返回；后台刷新 manifest 并按 md5/bytes 自动淘汰过期文件。
        if (!_manifestCheckedRemote) {
          unawaited(_refreshRemoteManifest());
        }
        return dest;
      }
      final url = remoteAnimUri(key);
      final r = await http.get(url).timeout(const Duration(seconds: 45));
      if (r.statusCode != 200) {
        debugPrint('[OtterExprStore] $name → HTTP ${r.statusCode}');
        onFail();
        return null;
      }
      await dest.parent.create(recursive: true);
      final tmp = File('${dest.path}.part');
      await tmp.writeAsBytes(r.bodyBytes);
      await tmp.rename(dest.path);
      if (verboseLogging) {
        debugPrint('[OtterExprStore] $name cached ${r.bodyBytes.length}B');
      }
      return dest;
    } catch (e, st) {
      debugPrint('[OtterExprStore] $name failed: $e');
      assert(() {
        if (verboseLogging) debugPrint('$st');
        return true;
      }());
      onFail();
      return null;
    }
  }
}
