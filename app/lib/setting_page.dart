part of 'services.dart';

/// Shared destinations for Settings, Search and links in the local manual.
/// Keep a distinct command only where search needs more context than the row.
enum SettingPage {
  setup('待设置项', '清单 预算 账期 恢复提醒'),
  book('记账', '分类 计划 周期账单 到期自动记账 长按加号', command: '记账设置'),
  budget('预算与账期', '概览显示 每月预算 每周预算 分类预算 账期 每周起始日 月报起始日 发薪日'),
  payments('自动记账', '微信支付 支付宝 通知记账 支付通知记账 支付成功页 自动入账 待确认 Payment alerts'),
  speech('语音与图片', '语音整理 语音记账 转写后整理 端侧模型 在线整理 Qwen3', command: '语音整理'),
  receipt('图片整理', '图片识别设置 截图整理 照片整理 票据整理 快速整理 端侧模型 在线整理 OCR Receipt cleanup'),
  reminders('通知与提醒', '账单提醒 通知 权限 提前时间 到期提醒', command: '账单提醒'),
  rates('币种与汇率', '汇率 币种 外币 折合 报价', command: '汇率与币价'),
  data('数据与备份', '恢复 导出 导入 文件 Excel XLSX CSV JSON'),
  layout('页面布局', '界面布置 概览布局 首页布局 报告布局 编辑布局 显示 隐藏 排序 小卡 预算吊牌 今日价签'),
  appearance('外观', '深色 浅色 触感 振动 震动 日历水池 控件样式 底栏 简约 液态玻璃 青野 霜露 金穗'),
  language('语言', 'English 中文 language'),
  lock('隐私与安全', '应用锁 隐藏金额 保护膜 隐私 指纹 生物识别 锁定', command: '应用锁'),
  network('联网', '网络 隐私'),
  assistant('AI 助手', 'AI 密钥 服务商 DeepSeek Gemini 模型', command: '助手设置'),
  computer('连接电脑', '电脑助手 局域网 MCP Agent 整理账单'),
  guide('使用引导', '教程 新手 第一次 演示 操作入门 Guide Tour'),
  sample('示例账本', '切换 个人账本 重置示例账本 补全往年示例 Sample Demo'),
  about('关于', '关于 升级 更新 下载新版 国内镜像 蓝奏云 提取码 GitHub Release', command: '版本与来源');

  const SettingPage(this.title, this.keywords, {String? command})
    : command = command ?? title;

  final String title, keywords, command;
  String get path => switch (this) {
    payments => '${book.path} → $title',
    speech => '${book.path} → $title → 语音整理',
    receipt => '${book.path} → ${speech.title} → 图片整理',
    _ => '设置 → $title',
  };
}
