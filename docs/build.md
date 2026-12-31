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
python -B tools/test_ledger_mcp.py
python -B tools/test_ledger_phone.py
```

本地构建使用测试签名和应用 ID `dev.sierror.ledger`。签名发行版使用 `dev.sierror.ledger.stable`。标准构建产物为 `app/build/app/outputs/flutter-apk/app-release.apk`。

## 离线语音

首次 Android 构建会运行 [prepare_voice.py](../tools/prepare_voice.py)，从 k2-fsa 的 GitHub Releases 下载约 168 MiB 的运行库和模型，并检查 SHA-256。缓存位于 `app/android/.gradle/ledger-speech`。也可在仓库根目录先运行 `python3 tools/prepare_voice.py`，再用 `--offline` 核对缓存。安装包已包含语音模型，用户无需另行下载。

## 自行签名

用自己的密钥库设置 `LEDGER_KEYSTORE`（绝对路径）、`LEDGER_STORE_PASSWORD`、`LEDGER_KEY_ALIAS`、`LEDGER_KEY_PASSWORD`，再运行下列命令。长期发布的分支请更换应用 ID 和 `app/lib/connections.dart` 中的仓库地址，并同步电脑助手的源码链接。

```powershell
pwsh -NoProfile -File app/mobile.ps1 publish -Architecture universal
python -B tools/prepare_source.py app/build/Ledger-1.0.2-universal-signed.apk Ledger-1.0.2-source.zip
```

`publish` 仅在本地签名。源码包从当前 Git 提交生成，构建前先提交并核对工作树。[GitHub Actions](../.github/workflows/ci.yml) 在推送、拉取请求和手动运行时验证测试与双架构构建，不持有正式密钥，也不会自动发布。联网测试和需要本地图片样本的测试默认跳过。
