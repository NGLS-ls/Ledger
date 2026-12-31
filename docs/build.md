# 构建 Ledger

使用 Flutter 3.50.4、JDK 17、Android SDK 36、NDK 28.2.13676358 和 Python 3.12。首次构建需联网下载依赖。先配置好 Flutter 的 Android 工具链。

```sh
cd app
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub --target-platform android-arm64,android-x64
cd ..
pwsh -NoProfile -File app/mobile.ps1 schedule -Offline
pwsh -NoProfile -File app/mobile.ps1 lint -Offline
python -B tools/test_ledger_mcp.py
python -B tools/test_ledger_phone.py
```

首次构建后可运行上面的 Android Release Lint。若依赖尚未缓存，去掉 `-Offline`。Windows 上脚本只对 Flutter 生成的 SDK 路径转义盘符冒号，不屏蔽检查项。

本地构建使用测试签名和应用 ID `dev.sierror.ledger`。签名发行版使用 `dev.sierror.ledger.stable`。标准构建产物为 `app/build/app/outputs/flutter-apk/app-release.apk`。

## 旧账兼容

在仓库根目录运行 `python -B tools/check_legacy_books.py`。需要 Python 3.12、Dart SDK、本地标签 v1.0.0、v1.0.1 和 1.0.2 的基准提交 `9281016`。脚本使用各版示例账本的原始导出代码，再由当前版本导入、保存、冷启动并重新导出，比较余额、账户标识、流水方向、金额、周期及所有导出字段。仅在信任本地历史代码时运行。

## 页面检查

在 `app` 目录运行 `flutter test --no-pub tool/layout_review.dart`。默认使用内存中的示例账本，按 360 × 780 深色、390 × 844 浅色依次打开主要页面和帮助面板。无需接手机或配置 API。

要保存截图，指定有权在本机使用的中文字体。以下命令中的路径请替换为本机文件。

```sh
flutter test --no-pub --concurrency=1 --dart-define=LEDGER_REVIEW_ALL=true --dart-define=LEDGER_REVIEW_FONT=/path/to/font.ttf tool/layout_review.dart
```

- `LEDGER_REVIEW_REDMI=true` 改用 1280 × 2772、520 dpi、标准字号的深浅色两组布局。配合本地字体可导出原尺寸界面图。可用 `--plain-name "使用引导"` 逐步检查引导。
- `LEDGER_REVIEW_ALL=true` 运行 8 种屏幕与字号组合，覆盖 320 dp 窄屏、200% 字号和 600 dp 宽屏。
- `LEDGER_REVIEW_HIDDEN=true` 隐藏金额，`LEDGER_REVIEW_ENGLISH=true` 切换英文。可用 `--plain-name "全部设置"` 限定入口。
- 截图保存在 `app/build/layout-review/`。仅供检查布局和阅读顺序。系统权限、真实键盘及动效需另做设备验证。

## 截图识别

Android 从 Maven Central 获取 ONNX Runtime 1.24.3。PP-OCRv6 tiny 的检测和识别模型已放在 [assets/ocr](../app/android/app/src/main/assets/ocr)，无需另行下载。模型来源和许可见[第三方声明](../NOTICE.md)。更新模型时同步核对来源、许可与 [prepare_source.py](../tools/prepare_source.py) 中的 SHA-256。打包源码时会分别校验 Git 提交和 APK 中的模型、各架构原生库与许可文件。

## 离线语音

首次 Android 构建会运行 [prepare_voice.py](../tools/prepare_voice.py)，从 k2-fsa 的 GitHub Releases 下载约 168 MiB 的运行库和模型，并检查 SHA-256。缓存位于 `app/android/.gradle/ledger-speech`。也可在仓库根目录先运行 `python3 tools/prepare_voice.py`，再用 `--offline` 核对缓存。安装包已包含语音模型，用户无需另行下载。

### 可选端侧模型

Android 运行库使用 Google Maven 的 LiteRT-LM 0.20.1。文本模型不参与 APK 构建。从「设置」进入「语音整理」或「图片整理」，选择「端侧模型」可直接下载或从文件导入。两处共用同一份模型，各自决定是否使用。导入仅接受[指定的 Qwen3 0.6B INT4 非思考版](https://huggingface.co/litert-community/Qwen3-0.6B-int4/resolve/677c3daa175e7950962460ef052355a7f92e3049/qwen3_0.6b_nothink_q4_block32_ekv1280.litertlm)，347,251,840 字节，SHA-256 为 `2df6821ec12702dafd33915e7a1a1adc7c4b053f3672fd9555dfaf3a114c4139`。两种路径共用大小和摘要校验。变更模型时同时核对来源、许可、摘要、旧缓存命名、设备兼容、冷启动耗时和纠错样例。

## 自行签名

用自己的密钥库设置 `LEDGER_KEYSTORE`（绝对路径）、`LEDGER_STORE_PASSWORD`、`LEDGER_KEY_ALIAS`、`LEDGER_KEY_PASSWORD`，再运行下列命令。长期发布的分支请更换应用 ID 和 `app/lib/connections.dart` 中的仓库地址，并同步电脑助手的源码链接。

```powershell
pwsh -NoProfile -File app/mobile.ps1 publish -Architecture universal
python -B tools/prepare_source.py app/build/Ledger-1.1.0-universal-signed.apk Ledger-1.1.0-source.zip
```

`publish` 仅在本地签名。源码包从当前 Git 提交生成，构建前先提交并核对工作树。[GitHub Actions](../.github/workflows/ci.yml) 在推送、拉取请求和手动运行时验证测试与双架构构建，不持有正式密钥，也不会自动发布。联网测试和需要本地图片样本的测试默认跳过。
