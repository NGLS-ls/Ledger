# 第三方声明

Ledger 使用 [AGPL-3.0-only](LICENSE)。以下项目保留各自的许可和版权声明。

- Flutter、Dart、material_ui、crypto 及其他依赖的版本见 [pubspec.lock](app/pubspec.lock)。在应用「设置 → 关于」点版本号查看开源许可。随发行提供的源码压缩包另含构建时生成的 `FLUTTER-NOTICES.txt`。
- [Lucide](https://lucide.dev/license)、Feather 与 flutter_lucide 的许可见 [Lucide-LICENSE.txt](app/assets/Lucide-LICENSE.txt)。界面还使用 Flutter 提供的 Material Icons 和设备系统字体。
- 汇率由 [ExchangeRate-API](https://www.exchangerate-api.com/) 提供，数字资产报价来自 [CoinGecko](https://www.coingecko.com/)。
- 常用品牌目录保存名称、检索标识和资源地址。可选的联网资源包括[完美图标补全计划](https://github.com/pzcn/Perfect-Icons-Completion-Project)、[Dashboard Icons](https://github.com/homarr-labs/dashboard-icons)、[selfh.st](https://selfh.st/icons/) 和各品牌站点。缓存、用户导入的图片和第三方商标不属于项目的开源授权范围。文档截图中的品牌标识仅用于展示应用界面，权利归各自所有者。发布衍生作品前请分别核对图片和服务的使用条件。
- Ledger 是独立项目，与存根及所列品牌无隶属或合作关系。存根 v4 是支持导入的数据格式。测试账本为虚构数据。

## 本机文字识别

- [Tesseract4Android 4.9.0](https://github.com/adaptech-cz/Tesseract4Android/tree/4.9.0) 提供 Android 识别接口和原生引擎。原生依赖与声明见上游项目。
- 简体中文模型来自 [tessdata_fast 4.1.0](https://github.com/tesseract-ocr/tessdata_fast/tree/4.1.0)，未作修改。模型和接口使用 [Apache License 2.0](app/android/app/src/main/assets/Tesseract-LICENSE.txt)。
