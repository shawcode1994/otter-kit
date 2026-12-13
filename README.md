# otter-kit

水獭家族共用 Dart 包（`otter_kit` 2.0.0）与声明式 CLI 工具链。

## 目录结构

- `pubspec.yaml` / `lib/` / `test/`：Flutter 共用库（`FamilyConfig`、`OtterExprStore`、`OtterSplashStore`、`OtterExprImage`、`OtterWebpLoop`），严格遵循 v2 零遗留路径契约。
- `tool/`：家族统一 CLI（`tool/otter`），涵盖素材构建（`brand_build.py` / `export.py`）、声明式 App 素材同步与平台图标生成（`app/assets.py`）、官网媒体与试用页同步（`app/site.py` / `sync_site.py`）、OSS 真相库同步（`sync_oss.py`）、视频入库（`film.py`）、发版枢纽（`release/`）与契约检查（`check.py`）。
- `docs/FAMILY.md`：水獭家族架构、路径契约与发版完整说明。

## 在 App 中引入

```yaml
dependencies:
  otter_kit:
    git:
      url: https://github.com/shawcode1994/otter-kit.git
      ref: kit-v2.0.0
```

本地联调可在 App 根目录添加（已被 `.gitignore` 忽略的）`pubspec_overrides.yaml`：

```yaml
dependency_overrides:
  otter_kit:
    path: ../otter-kit
```

## 验证命令

```bash
flutter test
python3 -m py_compile tool/*.py tool/app/*.py tool/release/*.py tool/site/*.py
./tool/otter check
```
