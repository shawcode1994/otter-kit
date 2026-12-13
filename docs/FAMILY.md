# 水獭家族 v2：架构 · 素材 · 工具链 · 发版

家族唯一长文规范（零遗留契约）。

## 仓库职责

| 仓 | 职责 | 说明 |
|----|------|------|
| `otter-kit/` | 共用 Dart 包（`otter_kit` 2.0.0）与全家族 CLI 工具链 `tool/` | 独立仓，打 `kit-v2.x.y` 标签 |
| `otter-site/` | 纯静态官网（`site/`）与全局配置 `family.json` | 推送 `main` 自动同步阿里云 OSS `ottersite` 桶并同步 `library/family.json` |
| `otter-library/` | 全家族素材真相源，与 OSS `library/` 严格扁平同构 | 无 `latest/`、无 `catalog/`、不存平台派生图标树 |
| `otter-films/` | 全家族视频工程、无损原始截图 `raw/` 与商店图工作区 | 硬链接入 `otter-library/<app>/media/` |
| `otter-git` / `otter-tools` | 桌面 App（macOS / Windows） | `otter.json` 声明式素材接入 |
| `otter-gametime` / `otter-days` | 移动 App（iOS / Android） | `otter.json` 声明式素材接入 |
| `otter-link` / `otter-link-site` | 全端代理 App（私有源码）与独立官网/Release | 版本号与 `otter-site/family.json` 同步校对 |

## OSS 与 `otter-library/` v2 布局

根地址：`https://otter.oss-cn-beijing.aliyuncs.com/library/`

```
otter-library/
  common/                 # otter_black.png, otter_white.png, logo_otter.png, vendors/, flags/, fonts/
  expr/                   # manifest.json, still/{270,540}/*.webp, anim/{270,540}/*.webp
  <app>/                  # otter-git, otter-tools, otter-gametime, otter-link, otter-days
    icon.png              # 1024px 圆角主标
    logo_badge.png        # 512px 角标层
    splash/               # sys.png, dart.png, anim.mp4
    media/                # promo.mp4, promo.zh.vtt, poster.jpg, og.jpg, shots/, store/
    data/                 # 业务数据集与美术资源（如 games.json, games/, badges/, avatars/, art/）
  private/                # 仅私有备份，App 不直链
    brand/<app>/          # icon.png, dart.png, anim.mp4, 可选 badge.svg
    brand/silhouette.png
    ip/
    avatars/
    expr/1080/{still,anim}/
    expr/source/{still,video}/
    archive/
```

`family.json` 在每次官网发布（`sync_site.py`）和素材库发布（`sync_oss.py`）时同步写入：
- `oss://ottersite/family.json`（`https://otter.appshaw.cn/family.json`）
- `oss://otter/library/family.json`（`https://otter.oss-cn-beijing.aliyuncs.com/library/family.json`）

## App 内部 `assets/` 契约

全部 5 个 App 统一遵守单一忽略规则 `/assets/otter/`，由 `./tool/otter assets` 按 `otter.json` 硬链拉取：

```
assets/otter/
  brand/
    icon.png
    logo_badge.png
    otter_black.png
    otter_white.png
    logo_otter.png
    splash/
      sys.png
      dart.png
  expr/still/270/*.webp   # 120 枚包内静帧（anim 留在 OSS 运行时按需缓存）
  common/<name>/          # 按 otter.json assets.common 声明拉取（如 vendors, flags）
```

业务扩展树由 `otter.json` 的 `assets.extraTrees` 声明（例如 `{"from": "otter-gametime/data/badges", "to": "assets/app/badges"}`）。

平台图标不存入 `otter-library` 或 OSS，而由 `otter assets` 按 `platforms` 直接在本地生成：
- `macos`: `macos/Runner/Assets.xcassets/{AppIcon.appiconset,MenuBarIcon.imageset}`
- `windows`: `windows/runner/resources/app_icon.ico`（可选 `assets/otter/tray/tray_icon.ico`）
- `ios`: `ios/Runner/Assets.xcassets/AppIcon.appiconset`
- `android`: 合并写入 `android/app/src/main/res/`（严禁 `rmtree`，保护 `flutter_native_splash`）

## 常用 CLI 命令

```bash
# 契约与门禁
./tool/otter check                     # 检查 kit / library / site / link-site
./tool/otter check .                   # 在 App 仓内检查 otter.json / assets / .gitignore / pubspec / lib

# 素材真相库
./tool/otter lib brand                 # private/brand → common/ + <app>/{icon,logo_badge,splash}
./tool/otter lib export                # private/expr/source → private/expr/1080 + expr/{still,anim}/{270,540}
./tool/otter lib publish --bump --keep-none --delete-stale --notes "…"
./tool/otter lib pull

# App 素材与平台图标
./tool/otter assets                    # 拉取声明素材并本地生成平台图标
./tool/otter assets check              # 仅校验不修改

# 官网与宣传片
./tool/otter film pull <app>
./tool/otter film ingest <app>
./tool/otter site demo|shots|art|promo|all
./tool/otter site publish [--dry] [--delete-stale]

# 打包与发版
./tool/otter package [--notarize|--skip-build|--keep-old]
./tool/otter ship --no-wait --push
./tool/otter mirror <app> <ver>
./tool/otter status [app]
```

## `otter_kit` 依赖约定

- App 的 `pubspec.yaml` 中必须使用 `git:` 依赖（指向 `otter-kit` 的 `kit-v2.0.0` 或更新标签），严禁写死本地 `path:`。
- 本地联调可创建不入库的 `pubspec_overrides.yaml` 指向 `../otter-kit`。
- 禁止出现任何旧路径遗留：`config/family.json`、`still_270`、`anim_270`、`expr/v3/`、`assets/brand/`、`library/latest/`、`library/catalog/`。
