part of 'services.dart';

// Perfect Icons Completion Project, default theme. Public package IDs only.
// https://github.com/pzcn/Perfect-Icons-Completion-Project
const perfectRevision = '901f78a777e3462324a2cd4a29f337488440516b';

// For store entries reuse their existing package name. Some entries have
// only a website or iOS ID, so provide their Android mapping explicitly.
const _perfectPackages = <String>{
  'com.eg.android.AlipayGphone', // 支付宝
  'com.tencent.mm', // 微信
  'cmb.pb', // 招商银行
  'com.icbc', // 中国工商银行
  'com.chinamworld.main', // 中国建设银行
  'com.android.bankabc', // 中国农业银行
  'com.chinamworld.bocmbci', // 中国银行
  'com.bankcomm.Bankcomm', // 交通银行
  'com.unionpay', // 云闪付
  'com.jingdong.app.mall', // 京东
  'com.taobao.taobao', // 淘宝
  'com.xunmeng.pinduoduo', // 拼多多
  'com.sankuai.meituan', // 美团
  'com.lucky.luckyclient', // 瑞幸咖啡
  'com.starbucks.cn', // 星巴克
  'com.mcdonalds.gma.cn', // 麦当劳
  'com.yek.android.kfc.activitys', // 肯德基
  'com.ss.android.ugc.aweme', // 抖音
  'tv.danmaku.bili', // 哔哩哔哩
  'com.tencent.qqlive', // 腾讯视频
  'com.netease.cloudmusic', // 网易云音乐
  'com.tencent.qqmusic', // QQ音乐
  'com.tencent.mobileqq', // QQ
  'com.MobileTicket', // 铁路12306
  'com.sdu.didi.psnger', // 滴滴出行
  'com.jd.jrapp', // 京东金融
  'com.yitong.mbank.psbc', // 中国邮政储蓄银行
  'com.pingan.paces.ccms', // 平安口袋银行
  'com.ecitic.bank.mobile', // 中信银行
  'com.greenpoint.android.mc10086.activity', // 中国移动
  'com.sinovatech.unicom.ui', // 中国联通
  'com.ct.client', // 中国电信
  'com.tencent.tmgp.sgame', // 王者荣耀
  'com.tencent.tmgp.pubgmhd', // 和平精英
  'cn.com.spdb.mobilebank.per', // 浦发银行
  'com.cib.cibmb', // 兴业银行
  'com.cebbank.mobile.cemb', // 光大银行
  'cn.com.cmbc.newmbank', // 民生银行
  'com.cgbchina.xpt', // 广发银行
  'com.webank.wemoney', // 微众银行
  'com.mybank.android.phone', // 网商银行
  'com.cmbchina.ccd.pluto.cmbActivity', // 掌上生活
  'com.bankcomm.maidanba', // 买单吧
  'com.citiccard.mobilebank', // 动卡空间
  'com.cs_credit_bank', // 发现精彩
  'cn.gov.pbc.dcep', // 数字人民币
  'com.chinatelecom.bestpayclient', // 翼支付
  'cn.com.hzb.mobilebank.per', // 杭州银行
  'com.yitong.cd.mbank.android', // 成都银行
  'cn.com.csbank', // 长沙银行
  'com.csii.xm', // 厦门银行
  'com.hxb.mobile.client', // 华夏银行
  'com.csii.gdnx.mobilebank', // 广东农信
  'com.jxnxs.mobile.bank', // 江西农商
  'com.csii.zybk.ui', // 中原银行
  'com.jlmobile', // 吉林银行
  'com.magicpoint.mobile.bank', // 重庆农村商业银行
  'com.yitong.fjnx.mbank.android', // 福建农信
  'com.yitong.zjrc.mfs.android', // 浙江农商银行
  'com.duxiaoman.wallet', // 度小满
  'com.suning.mobile.epa', // 苏宁金融
  'cn.com.bmac.nfc', // 北京一卡通
  'com.gzyct.yctwallet', // 羊城通
  'com.szt.pay', // 深圳通
  'com.chinarainbow.tft', // 天府通
  'com.tmri.app.main', // 交管12123
  'enfc.metro', // 亿通行
  'com.infothinker.gzmetro', // 广州地铁
  'com.jingyao.easybike', // 哈啰
  'cn.caocaokeji.user', // 曹操出行
  'com.t3go.passenger', // T3出行
  'com.didapinche.booking', // 嘀嗒出行
  'com.huaxiaozhu.rider', // 花小猪打车
  'com.szzc', // 神州租车
  'com.lalamove.huolala.client', // 货拉拉
  'com.autonavi.minimap', // 高德地图
  'com.baidu.BaiduMap', // 百度地图
  'com.tencent.map', // 腾讯地图
  'com.ovital.ovitalMap', // 奥维互动地图
  'cn.com.hkgt.gasapp', // 易捷加油
  'cn.TuHu.android', // 途虎养车
  'com.ygkj.chelaile.standard', // 车来了
  'com.mygolbs.mybus', // 掌上公交
  'com.chehejia.oc.m01', // 理想汽车
  'com.xiaopeng.mycarinfo', // 小鹏汽车
  'com.byd.aeri.caranywhere', // 比亚迪
  'com.mi.car.mobile', // 小米汽车
  'ctrip.android.view', // 携程旅行
  'com.taobao.trip', // 飞猪旅行
  'com.Qunar', // 去哪儿旅行
  'com.tongcheng.android', // 同程旅行
  'com.htinns', // 华住会
  'com.ziipin.homeinn', // 如家酒店
  'com.mfw.roadbook', // 马蜂窝
  'com.umetrip.android.msky.app', // 航旅纵横
  'com.csair.mbp', // 南方航空
  'com.rytong.airchina', // 中国国航
  'com.rytong.ceair', // 东方航空
  'com.china3s.android', // 春秋航空
  'com.air.sz', // 深圳航空
  'com.ecommerce.xmnair', // 厦门航空
  'com.sf.activity', // 顺丰速运
  'com.fcbox.hiveconsumer', // 丰巢
  'com.kun.ems', // 邮政EMS
  'com.yunda.app', // 韵达快递
  'com.dianping.v1', // 大众点评
  'me.ele', // 淘宝闪购
  'com.taobao.litetao', // 淘宝特价版
};

const _perfectById = <String, String>{
  'ios-518966501': 'com.tmall.wireless', // 天猫
  'ios-417200582': 'com.achievo.vipshop', // 唯品会
  'ios-510909506': 'com.taobao.idlefish', // 闲鱼
  'ios-1012871328': 'com.shizhuang.duapp', // 得物
  'ios-741292507': 'com.xingin.xhs', // 小红书
  'ios-424598114': 'com.suning.mobile.ebuy', // 苏宁易购
  'ios-1024958046': 'com.xiaomi.shop', // 小米商城
  'ios-1455432631': 'com.vmall.client', // 华为商城
  'ios-737310995': 'com.sankuai.meituan.takeoutnew', // 美团外卖
  'ios-1444411068': 'com.meituan.retail.v.android', // 小象超市
  'ios-951610982': 'com.cainiao.wireless', // 菜鸟
  'ios-504274740': 'com.sankuai.movie', // 猫眼
  'ios-876336838': 'com.ximalaya.ting.android', // 喜马拉雅
  'ios-336141475': 'com.youku.phone', // 优酷视频
  'ios-629774477': 'com.hunantv.imgo.activity', // 芒果TV
  'ios-472208016': 'com.kugou.android', // 酷狗音乐
  'ios-952059546': 'com.tencent.weread', // 微信读书
  'ios-534174796': 'com.qidian.QDReader', // 起点读书
  'ios-432274380': 'com.zhihu.android', // 知乎
  'ios-440948110': 'com.smile.gifmaker', // 快手
  'ios-1472502819': 'com.kuaishou.nebula', // 快手极速版
  'ios-350962117': 'com.sina.weibo', // 微博
  'ios-1484048379': 'com.tencent.wemeet.app', // 腾讯会议
  'ios-473225145': 'com.tencent.androidqqmail', // QQ邮箱
  'ios-930368978': 'com.alibaba.android.rimet', // 钉钉
  'ios-1087897068': 'com.tencent.wework', // 企业微信
  'ios-382201985': 'com.baidu.searchbox', // 百度
  'ios-547166701': 'com.baidu.netdisk', // 百度网盘
  'ios-477927812': 'com.baidu.tieba', // 百度贴吧
  'ios-6755949705': 'com.quark.browser', // 夸克网盘
  'ios-586871187': 'com.UCMobile', // UC浏览器
  'ios-1494661473': 'com.alicloud.databox', // 阿里云盘
  'ios-981011420': 'com.alibaba.aliyun', // 阿里云
  'ios-1503466530': 'com.xunlei.downloadprovider', // 迅雷
  'ios-599852710': 'cn.wps.moffice_eng', // WPS
  'ios-952694580': 'com.gotokeep.keep', // Keep
  'ios-906632439': 'com.hupu.games', // 虎扑
  'ios-1426252715': 'com.bilibili.comic', // 哔哩哔哩漫画
  'ios-863882795': 'air.tv.douyu.android', // 斗鱼
  'ios-871095743': 'com.huya.kiwi', // 虎牙直播
  'ios-957323480': 'com.xiaomi.smarthome', // 米家
  'ios-1468454200': 'com.dragon.read', // 番茄小说
  'ios-1319788668': 'com.netease.uu', // UU加速器
  'ios-590217303': 'com.taobao.qianniu', // 千牛
  'ios-1232131998': 'com.ss.android.auto', // 懂车帝
  'ios-434209233': 'com.moji.mjweather', // 墨迹天气
  'ios-847764912': 'com.nowcasting.activity', // 彩云天气
  'ios-1270594280': 'com.xiaomi.mico', // 小米音箱
  'ios-460979760': 'com.xiachufang', // 下厨房
  'ios-897003024': 'com.netease.mail', // 网易邮箱大师
  'ios-1550540905': 'com.jd.jdlogistic', // 京东快递
  'ios-916139408': 'com.baidu.input', // 百度输入法
  'ios-1618175312': 'com.tencent.wetype', // 微信输入法
  'ios-1500875111': 'com.jd.jdlite', // 京东特价版
  'ios-1470182559': 'com.mihoyo.hyperion', // 米游社
  'ios-1467190251': 'com.miHoYo.Yuanshen', // 原神
  'ios-1523037824': 'com.miHoYo.hkrpg', // 崩坏：星穹铁道
  'ios-1454663939': 'com.hypergryph.arknights', // 明日方舟
  'ios-1336435685': 'com.tencent.gamehelper.pg', // 和平营地
  'ios-475666808': 'com.tencent.qt.qtl', // 掌上英雄联盟
  'ios-1330863325': 'com.netease.dwrg', // 第五人格
  'ios-895670960': 'com.netease.onmyoji', // 阴阳师
  'ios-1042545880': 'com.tencent.tmgp.cf', // 穿越火线：枪战王者
  'ios-1170457573': 'com.bilibili.azurlane', // 碧蓝航线
  'ios-841140063': 'com.netease.hearthstone', // 炉石传说
  'ios-1435567000': 'com.netease.mrzh', // 明日之后
  'ios-1455054000': 'com.tencent.lolm', // 英雄联盟手游
  'ios-1478101301': 'com.tencent.jkchess', // 金铲铲之战
  'ios-1102305688': 'com.tencent.gamehelper.smoba', // 王者营地
  'ios-1444595166': 'com.taptap', // TapTap
  'ios-1600482450': 'com.moutai.mall', // i茅台
  'ios-1359055423': 'com.netease.gl', // 网易大神
  'ios-1134496215': 'com.ss.android.article.video', // 西瓜视频
  'ios-426340811': 'com.baidu.wenku', // 百度文库
  'ios-1446829613': 'com.ylmf.androidclient', // 115生活
  'ios-651323845': 'com.yipiao', // 智行火车票
  'ios-385919493': 'com.cubic.autohome', // 汽车之家
  'ios-1472477795': 'com.ccb.longjiLife', // 建行生活
  'ios-6740233629': 'com.dongqiudi.news', // 懂球帝
  'ios-1426355645': 'cn.xuexi.android', // 学习强国
  'ios-584660358': 'com.fenbi.android.servant', // 粉笔
  'ios-6466733523': 'com.aliyun.tongyi', // 千问
  'ios-1002314698': 'com.wm.dmall', // 多点
  'ios-1347663353': 'com.lianjia.beike', // 贝壳
  'ios-518213356': 'com.smzdm.client.android', // 什么值得买
  'ios-448165862': 'com.immomo.momo', // MOMO陌陌
};
