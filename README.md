# copymanga（拷贝漫画 iOS 重构版）

从官方安卓 APK `copymanga.release_20261110_3.1.1.apk` 出发、**从零新建**的 Flutter 工程，
界面按官方客户端复刻，接口层复用 kira 的拷贝漫画 `/api/v3` 逻辑。目标产物是可 sideload 的 iOS 安装包（IPA）。

## 现在到了哪一步

| 项 | 状态 |
|---|---|
| 工程骨架（iOS / Android / Web） | 已完成 |
| 接口层（线路池、请求头、重试、线路自愈） | 已完成并实测通过 |
| 首页 / 详情 / 阅读器 / 搜索 / 书架 / 我的 / 底部导航 | 已完成 |
| 静态检查 | `flutter analyze lib` → No issues found |
| 编译验证 | `flutter build web --release` 通过（Linux 无 Xcode，iOS 只能靠 Actions） |
| 接口全链路冒烟 | 通过（含章节评论/漫画评论） |
| 评论（章节吐槽 + 漫画评论） | 已接入，可翻页 |
| App 图标 / 显示名 | 已用 APK 内置 logo 生成 iOS 全尺寸图标，显示名 `拷貝漫畫` |
| 真机 IPA | **未产出**，需要在 GitHub Actions 上跑一次 |

接口实测输出（`test/api_smoke_test.dart`）：

```
首页: 横幅19 推荐3 排行6 专题4
推荐: 6 条, 首个=社長與酒與星
详情: 社長與酒與星 / 作者 ずり騎士@zurikishi / 連載中
章节: 54 话, 第一话=第01話
正文: 20 张图, 首图=https://ss.mangafunb.fun/s/shezhangyujiuyuxing/...jpg.h1500x.webp
```

## 目录

```
lib/
  main.dart              入口：启动时刷新线路与版本号
  api/copy_api.dart      接口层（单例 CopyApi.instance）
  api/copy_models.dart   Comic / Chapter / ChapterDetail / CopyHome 等模型
  theme/copy_theme.dart  品牌色 #1FA9E2、渐变顶栏、火焰橙
  widgets/copy_widgets.dart  封面、漫画卡、分组标题、空/错状态
  pages/  home / comic_list / comic_detail / reader / search / bookshelf / profile / root
  utils/favorites.dart   本地书架（SharedPreferences）
test/api_smoke_test.dart 接口全链路测试
.github/workflows/ios.yml 未签名 IPA 流水线
```

接口层要点：

- 请求头 `User-Agent: COPY/{version}` + `source: copyApp` + `platform: 3` + `webp: 1`，**不需要签名、不需要 token**
- 信封 `{code,message,results}`；`code != 200` 或 `results` 为空壳（null）都会自动换下一个线路
- 线路池默认 `api.copy202601.com`，备选 `api.manga2026.xyz` / `api.copy4000.com` / `api.copy2000.online` 等；启动时从 `system/network2` 拉官方线路池、从 `system/appVersion/last` 刷新版本号
- 线路池来源：APK `libapp.so` 里挖出的官方域名（`api.copy202602.com` / `api.manga2026.xyz` / `mapi.*`）+ 启动时从多家 `system/network2` 合并来的路由，全部持久化到本地，下次启动直接复用上次跑通的线路
- 已实测端点：`/api/v3/recs`、`/api/v3/ranks`、`/api/v3/comic2/{path_word}`、`/api/v3/comic/{pw}/group/default/chapters`、`/api/v3/comic/{pw}/chapter/{uuid}`、`/api/v3/search/comic`

## 怎么拿到 IPA

Linux 上没有 Xcode，IPA 必须由 macOS runner 构建。工程里已写好流水线，你需要做的：

```bash
cd copymanga
git init && git add . && git commit -m "init"
git remote add origin https://github.com/<你的账号>/<仓库名>.git
git push -u origin main
```

push 后到仓库 **Actions** 页看 `Build unsigned IPA`，绿了就能在 artifact 里下载 `copymanga-unsigned-ipa`，
解压得到 `copymanga-unsigned.ipa`。**未签名 IPA 装不上真机**，装之前需要自己签一次：

- 有 Mac：用 Xcode / Sideloadly / AltStore 用你自己的 Apple ID 重签
- 无 Mac：用 iOS 侧签名工具（Esign / TrollStore 环境等）导入自己的证书重签

## 手感优化（对齐 iOS 习惯）

- 页面切换用 iOS 横向推入 + 侧滑返回手势（`CupertinoPageTransitionsBuilder`），不再是安卓淡入
- 全局 `BouncingScrollPhysics`，关掉了安卓那圈蓝色水波纹
- 封面/正文图淡入 160–220ms，不再硬切
- 详情页加载态改成骨架屏；底部导航切页淡入 + 轻触反馈
- 我的页新增「接口體檢」：逐线路逐接口打印耗时与返回质量，真机排查直接截图

## 线路这件事的坑（重要）

拷贝漫画的接口分裂成好几套频道：

- `api.copy202601.com` / `api.copy4000.com` / `api.copy2000.online` 这一组，对本频道的漫画会返回 `code=200` 但 `results` 为空（detail 空、章节 0 条），评论接口倒是能用
- `api.manga2026.xyz` 和它 `network2` 下发的 `mapi.hotmangas*` / `mapi.*.club` 集群才有真实书库（章节 100+/225、评论上千条）
- 个别节点会临时返回 HTML 拦截页，重试第二次往往就放行

所以客户端现在的策略是：并发竞速 + 按内容质量判定胜出者 + 失败二次重试 + 命中线路持久化，
避免出现「详情能开、章节 0 条」这种半死不活的状态。真机如果还是不行，去「我的 → 固定線路」手动钉一条能用的。

## 已知差距（还没做到"完全一样"）

1. **底部导航**：官方是「精選 / 輕小說 / 寫真 / 去登陸」，本工程是「精選 / 書架 / 我的」。要不要严格照官方四项，等你拍板。
2. **UI 是合理近似**，没有和官方截图做逐像素比对（本机跑不了图形界面、也没有 Mac 截图）。首页顶栏、四分栏、轮播、三列推荐、更多/換一批、专题、热门榜都按官方版式做了，细节间距/字号仍可能有偏差。
3. **评论只能看不能发**（发评论要登录 token，登录没接）。**登录与会员章节未接**。当前是纯只读浏览；`/api/v3/login` 已确认存在但没接，付费/会员章节会读不到正文。
4. **图标是从 APK 内 150×150 的 logo 放大生成的**，1024 尺寸会偏软；APK 里的 launcher 图标在加固资源里，后续可以再抽一次换真图。
5. 广告 SDK（穿山甲/友盟/爱加密）全部丢弃，Android 专属，与 iOS 无关。

## 本机跑测试的坑

云主机上有畸形代理环境变量，直接跑会报 `Invalid proxy configuration`，要清掉再跑：

```bash
env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY \
  flutter test test/api_smoke_test.dart
```
