import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 水獭家族公共配置（v5.0.0 四区素材库契约，源自 `otter-hub/sites/family.json`）。
///
/// 四区 OSS 布局：
/// - `library/common/`（含 `common/expr/`、`common/vendors/` 等跨端共享素材）
/// - `library/media/`（各 App 官网 / 商店宣传媒体：`media/<app>/`）
/// - `library/apps/`（各 App 图标、启动素材与业务数据：`apps/<app>/`）
/// - `library/release/`（安装包发布目录）
///
/// 先读本地缓存，再依次拉取 OSS 公开配置与官网配置；远端 `schema` 高于
/// [FamilyConfig.schema] 时忽略并沿用本地缓存。
class FamilyConfig {
  FamilyConfig._(this._raw);

  final Map<String, Object?> _raw;

  static const schema = 1;
  static const defaultLibraryBase =
      'https://otter.oss-cn-beijing.aliyuncs.com/library/';
  static const remotes = [
    'https://otter.oss-cn-beijing.aliyuncs.com/library/family.json',
    'https://otter.appshaw.cn/family.json',
  ];

  /// 当前生效的配置；远端拉到新版时会替换并通知监听者。
  static final current = ValueNotifier<FamilyConfig?>(null);

  static Future<bool>? _loading;

  /// 启动时调用一次，重复调用复用同一次请求；`remote: false` 仅读缓存。
  static Future<bool> load({bool remote = true}) =>
      _loading ??= _load(remote: remote);

  /// 手动刷新（如「检查更新」）。
  static Future<bool> refresh() => _loading = _load(remote: true);

  static Future<bool> _load({required bool remote}) async {
    final cache = await _cacheFile();
    try {
      if (cache != null && cache.existsSync()) {
        current.value = _parse(await cache.readAsString()) ?? current.value;
      }
    } catch (_) {}
    if (!remote) return false;
    for (final url in remotes) {
      try {
        final r = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 6));
        if (r.statusCode != 200) continue;
        final body = utf8.decode(r.bodyBytes);
        final cfg = _parse(body);
        if (cfg == null) continue;
        current.value = cfg;
        await cache?.writeAsString(body);
        return true;
      } catch (_) {}
    }
    return false;
  }

  static FamilyConfig? _parse(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map<String, Object?>) return null;
      final s = j['schema'];
      if (s is! int || s > schema) return null;
      return FamilyConfig._(j);
    } catch (_) {
      return null;
    }
  }

  static Future<File?> _cacheFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/family.json');
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static FamilyConfig? parse(String text) => _parse(text);

  /// 规范化 App ID（短名 `git` → `otter-git`，全名保持不变）。
  static String normalizeAppId(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith('otter-') ? trimmed : 'otter-$trimmed';
  }

  Map<String, Object?> get _family => _map(_raw['family']);

  String get familySite => _str(_family['site']);

  /// 公开素材库根 URL（`…/library/`）。
  String get libraryBase {
    final raw = _str(_family['library']);
    return _ensureSlash(raw.isNotEmpty ? raw : defaultLibraryBase);
  }

  /// 公开公共素材根 URL（`…/library/common/`）。
  String get commonBase {
    final raw = _str(_family['common']);
    return _ensureSlash(raw.isNotEmpty ? raw : '${libraryBase}common/');
  }

  /// 公开表情包根 URL（`…/library/common/expr/`）。
  String get exprBase {
    final raw = _str(_family['expr']);
    return _ensureSlash(raw.isNotEmpty ? raw : '${commonBase}expr/');
  }

  /// 公开宣传媒体根 URL（`…/library/media/`）。
  String get mediaBase {
    final raw = _str(_family['mediaRoot']);
    return _ensureSlash(raw.isNotEmpty ? raw : '${libraryBase}media/');
  }

  /// 公开 App 资产根 URL（`…/library/apps/`）。
  String get appsBase {
    final raw = _str(_family['apps']);
    return _ensureSlash(raw.isNotEmpty ? raw : '${libraryBase}apps/');
  }

  /// App 公开素材根 URL（`…/library/apps/<app>/`）。
  String appBase(String appId) => '$appsBase${normalizeAppId(appId)}/';

  /// App 官网/宣传媒体根 URL（`…/library/media/<app>/`）。
  String appMediaBase(String appId) {
    final id = normalizeAppId(appId);
    final tpl = _str(_family['media']);
    if (tpl.isNotEmpty) {
      return _ensureSlash(tpl.replaceAll('{app}', id));
    }
    return '$mediaBase$id/';
  }

  /// App 数据与美术资源根 URL（`…/library/apps/<app>/data/`）。
  String appDataBase(String appId) {
    final id = normalizeAppId(appId);
    final tpl = _str(_family['data']);
    if (tpl.isNotEmpty) {
      return _ensureSlash(tpl.replaceAll('{app}', id));
    }
    return '${appBase(id)}data/';
  }

  /// 安装包下载地址（直连阿里云 OSS；[file] 为空时返回官网下载区 URL）。
  String releaseUrl(
    String appId,
    String version, {
    String file = '',
    bool global = false,
  }) {
    final id = normalizeAppId(appId);
    final rel = _map(_family['releases']);
    final key = file.isEmpty ? 'page' : (global ? 'global' : 'cn');
    final siteBase = familySite.isNotEmpty
        ? _ensureSlash(familySite)
        : 'https://otter.appshaw.cn/';
    final fallback = switch (key) {
      'cn' || 'global' => '${libraryBase}release/{app}/v{version}/{file}',
      _ => '$siteBase{app}/#download',
    };
    final tpl = _str(rel[key]).isNotEmpty ? _str(rel[key]) : fallback;
    return tpl
        .replaceAll('{app}', id)
        .replaceAll('{version}', version)
        .replaceAll('{file}', file);
  }

  /// 家族官网成员页，`from` 标注来源 App。
  String members(String from) =>
      _str(_family['members']).replaceAll('{from}', from);

  /// 查询某个 App，支持短名（`git` / `gametime` / `link`）与全名（`otter-*`）。
  FamilyApp? app(String id) {
    final apps = _map(_raw['apps']);
    String resolvedId = id;
    Object? raw = apps[id];
    if (raw == null) {
      final alt = id.startsWith('otter-')
          ? id.substring('otter-'.length)
          : 'otter-$id';
      raw = apps[alt];
      if (raw != null) resolvedId = alt;
    }
    return raw is Map<String, Object?> ? FamilyApp._(resolvedId, raw) : null;
  }
}

/// 家族里的一个 App 配置项。
class FamilyApp {
  FamilyApp._(this.id, this._raw);

  final String id;
  final Map<String, Object?> _raw;

  String get name => _str(_raw['name']);
  String get en => _str(_raw['en']);
  String get from => _str(_raw['from']);
  String get site => _str(_raw['site']);
  String get icon => _str(_raw['icon']);
  String get latest => _str(_raw['latest']);
  bool get hidden => _raw['hidden'] == true;
  bool get deploySite => _raw['deploySite'] != false;

  List<String> get platforms => [
    for (final p in (_raw['platforms'] as List?) ?? const [])
      if (p is String) p,
  ];

  List<String> get colors => [
    for (final c in (_raw['colors'] as List?) ?? const [])
      if (c is String) c,
  ];

  Map<String, String> get stores => {
    for (final e in _map(_raw['stores']).entries)
      if (e.value is String) e.key: e.value as String,
  };

  Map<String, Object?> get _download => _map(_raw['download']);

  Map<String, String> get downloadFiles => {
    for (final e in _map(_download['files']).entries)
      if (e.value is String) e.key: e.value as String,
  };

  /// 已开放下载的版本；无安装包配置时退回 [latest]。
  String get available {
    final v = _str(_download['version']);
    return v.isEmpty ? latest : v;
  }

  /// 产品官网下载区地址；无安装包时为官网首页。
  String get downloadPage =>
      _download.isEmpty ? site : '${site.split('#').first}#download';

  List<FamilyRelease> get changelog => [
    for (final e in (_raw['changelog'] as List?) ?? const [])
      if (e is Map<String, Object?>) FamilyRelease._(e),
  ];

  /// [available] 比 [current] 新：仅提示已可下载版本。
  bool hasUpdate(String current) => compareVersions(available, current) > 0;
}

/// 一条版本更新记录。
class FamilyRelease {
  FamilyRelease._(this._raw);

  final Map<String, Object?> _raw;

  String get version => _str(_raw['version']);
  String get date => _str(_raw['date']);

  /// 正文；需要英文而未填写时回退中文。
  String text({bool en = false}) {
    final s = en ? _str(_raw['en']) : '';
    return s.isEmpty ? _str(_raw['zh']) : s;
  }
}

/// 比较 `主.次.补丁`：a 新返回正数，相同返回 0。
int compareVersions(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('+').first.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

String _ensureSlash(String s) => s.endsWith('/') ? s : '$s/';

Map<String, Object?> _map(Object? v) =>
    v is Map<String, Object?> ? v : const {};

String _str(Object? v) => v is String ? v : '';
