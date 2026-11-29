# agent.md — GiantessWaltz Flutter 客户端

> 本项目档案由 Claude 编写，供下次会话快速恢复上下文。**项目约 90% 由 AI vibe-coding 生成**，代码冗余、重复定义、注释多于实现是常态，动手前务必先读相关文件确认现状。

## 一句话

一个面向 **GiantessWaltz 论坛（Discuz! X3.4 架构）** 的第三方 Flutter 安卓客户端：原生 API 驱动（不爬网页），Cookie 鉴权，主打离线整本阅读 / 小说模式 / 自定义壁纸 / 双线路切换。

- 版本：v3.1.3（`kAppVersion`，forum_model.dart；Android 构建版本 `3.1.3+6`）
- 仓库：https://github.com/fangzny1/Giantesswaltz_APP
- 更新服务器：kUpdateUrl = `https://fangzny-myupdate-gw-app.hf.space/update`（Python FastAPI）
- 网络是核心：**主要围绕 Discuz 移动端 JSON API + Cookie 续命 + Cloudflare 对抗** 展开，所有疑难 bug 基本都在这条链路上。

## 技术栈

- Flutter (Dart)，主目标 Android；ios/web/linux/macos/windows 目录都在但未深度维护
- 网络：[dio](http://pub.dev/packages/dio) + [native_dio_adapter](http://pub.dev/packages/native_dio_adapter)（图片下载加速）
- HTML 渲染：flutter_widget_from_html；WebView：[webview_flutter](http://pub.dev/packages/webview_flutter)（隐藏 WebView 预热带 Cookie）
- 特效：[liquid_glass_renderer](http://pub.dev/packages/liquid_glass_renderer) v0.2.0-dev.4（LiquidGlass，**非默认**，用于导航、标题栏和阅读工具栏）
- 缓存：flutter_cache_manager + flutter_cache_manager_dio + SharedPreferences
- 持久化：SharedPreferences（大量 JSON 字符串直接存里面）
- 其它：app_links（深链）、receive_sharing_intent（分享唤起）、image_picker、file_picker、cached_network_image、url_launcher

## 目录与关键文件

```
lib/
  main.dart               ★ 3632 行，程序入口 + MainScreen + ForumHomePage(首页大厅) + ProfilePage(个人中心)
  http_service.dart       HttpService 单例：getHtml / reviveSession / hosts直连模式(useHostsMode)
  forum_model.dart        全局状态 + 数据模型。currentBaseUrl、globalImageCache、cookieVersion 都在这
  thread_list_page.dart   板块帖子列表
  thread_detail_page.dart 帖子详情（从 WebView 抽取 HTML 渲染 / 小说模式入口）
  ultra_reader_page.dart  小说模式
  gallery_reader_page.dart 图片阅读
  login_page.dart         登录（跳官方 Web 网页登录，捕获 Cookie）
  cloudflare_solver.dart  Cloudflare 对抗（自动点击验证等）
  settings_page.dart      高级设置
  其余:
  offline_manager / offline_list_page / history_manager / history_page
  bookmark_page / favorite_page / search_page / user_detail_page / notification_page
  new_thread_page / reply_native_page / image_preview_page / image_download_service
  first_launch_page / miui_theme(主题) / cache_helper / general_webview_page
```

## 核心全局状态（多处 import 直接引用）

- `currentBaseUrl`（ValueNotifier\<String>，forum_model.dart）：当前线路域名，默认 `https://giantesswaltz.org/`，备用 `https://gtswaltz.org/`
- `currentUser` / `currentUserUid` / `currentUserAvatar`（ValueNotifier）
- `currentTheme`、`customWallpaperPath`、`transparentBarsEnabled`、`forumCardOpacity`、`transitionAnimationType`、`colorSchemeMode`、`seedColor`
- `useDioProxyLoader`（Dio 强力加载 vs WebView 原生加载）
- `cookieVersion`（ValueNotifier\<int>，forum_model.dart）：任何写入 `saved_cookie_string` 的地方都应 bump 它，否则 ThreadDetailPage 等持有 `_userCookies` 缓存的页面不刷新，会出现"图片必须重进模式才好"的玄学问题
- `globalImageCache`（late CacheManager）：自定义图片缓存，key 为 `gn_forum_imageCache_v5`
- `forumKey`：GlobalKey\<_ForumHomePageState>，供其它页面调 `refreshData()`

持久化 key（SharedPreferences）：
`saved_cookie_string` / `username` / `uid` / `avatar` / `selected_base_url` / `use_hosts_mode` / `use_dio_proxy` / `home_page_cache` / `hot_threads_cache_v2` / `custom_wallpaper` / `theme_mode` / `transition_animation_type` / `seed_color` / `cache_max_objects` / `cache_stale_days` 等。

## 网络链路（ Debug 时先理清这条）

1. 启动：读 `selected_base_url` → 设 currentBaseUrl；`HttpOverrides` 全局放宽证书校验
2. 首页 `_fetchData()`（main.dart）：先 **Dio 强力模式** `_fetchDataByDio()` 带 Cookie 直取 `api/mobile/index.php?version=4&module=forumindex`；失败/掉登录 → 隐藏 WebView 访问 `forum.php?mobile=2` 预热带刷新 Session → 再试一次
3. 掉登录判断：JSON 含 `"error":"to_login"`；续命 = 模拟浏览器请求 forum.php 302 链路抓 set-cookie
4. 抓数据统一走 `HttpService.getHtml()`，带 Hosts 直连（`useHostsMode && kDirectIp=104.128.90.178`）与 3 次重试 + 自愈
5. `_processData()` 解析 Variables → 同步 acth/saltkey/新 cookie 并写回 prefs，同时渲染分区/板块

**Cloudflare**：遇到会被 `HttpService` 抛 `CLOUDFLARE`；由 cloudflare_solver.dart 处理。

## 平板双栏导航系统（重要）

判定：`_isTabletMode(context)` = `宽度>600 && 横屏`（main.dart 顶部）。

- `openOnTablet(context, page)`：平板 → 右侧根页面（`tabletRightRootPage` + `tabletNavigatorKey` 的 `pushAndRemoveUntil`）；手机 → `Navigator.push`
- `adaptivePush(context, page)`：平板 → 压入右侧 Navigator（用于帖子详情等二级页面）；手机 → `Navigator.push`
- 右侧容器：`Navigator(key: tabletNavigatorKey)`，由 `tabletRightRootPage` 驱动
- 返回键：外层 PopScope 拦截，平板先返回右侧 Navigator，再双击退出

**约定：所有"打开页面"在平板下都必须走 `adaptivePush`/`openOnTablet`，否则会整屏盖住双栏。**

## ✅ Bug 1（已修复）：切换线路后一直转圈、退不出来

**位置**：ProfilePage._showDomainSwitchDialog + _changeDomain（main.dart ~3051–3180）

**根因（已定位，竞态）**：`_showDomainSwitchDialog` 里回调传的是 **Radio 弹窗自己的 `ctx`**（`_changeDomain(ctx, ...)`）。`_changeDomain` 全程用这个 `ctx`：先 `Navigator.pop` 关掉 Radio 弹窗，再 `showDialog` 弹转圈，收尾/异常分支再 `Navigator.pop` 关转圈。中间缓存清理/Cookie 迁移要 2s+，等跑完 `ctx` 指向的 element 已 deactivated，`Navigator.of(context)` 抛 `FlutterError`；catch 里再 pop 又抛一次，转圈弹窗 `canPop:false`+`barrierDismissible:false`，**物理键也退不出**。缓存清理快时可能在弹窗退出动画窗口内碰巧关掉，所以表现为偶发。

**已修复方案**：外层 `_showDomainSwitchDialog` 捕获 ProfilePage 自身 context（`final pageContext = context;`）传给 `_changeDomain`；且 `_changeDomain` 新增 `closeLoadingDialog()` 用 `Navigator.of(context, rootNavigator: true).canPop()` 兜底关闭，成功/失败（try+finally 语义）都能关掉。**

## ✅ Bug 2（已修复）：平板模式下头像入口未适配双栏

**位置**：main.dart 两处 `_jumpToMyPosts`（ForumHomePage / ProfilePage）+ 通知铃铛 + 登录入口

**修复方案**：`openOnTablet`/`adaptivePush` 返回类型从 void 改为 `Future<dynamic>?`（返回 push 的 Future，供 await）；两处 `_jumpToMyPosts`、首页通知铃铛、两处登录入口（“立即重新登录”/“登录账号”）全部改用 `adaptivePush`，平板下压入右侧面板而不再整屏盖住双栏。UserDetailPage 内点帖子本就 `adaptivePush`，链路已通。

## ✅ Bug 3（已修复）：切换线路后"暂无内容 / 登录态失效"，重启才好

**位置**：http_service.dart `getHtml` + main.dart `_changeDomain`

**根因**：切线路时旧域名的 `saved_cookie_string` 被原样塞给新域名 → 新域名 API 判 `to_login`。`getHtml` 原来只对"网络异常"续命重试，对 **200 但内容是 to_login** 的响应直接放行 → 所有页面显示"暂无内容/登录失效"；恢复靠 WebView 预热碰运气 + 冷启动重跑全流程。

**修复（3 个小改动，未重写现有流程）**：
1. `HttpService.getHtml`：API 返回含 `to_login` 时，本次调用内 `reviveSession()` 续命 + `continue` 重试一次（`toLoginHealed` 标志防循环；续命后仍失效则照常返回原响应，页面照旧弹"重新登录"）
2. `_changeDomain`：切线路成功后额外清 WebView 缓存（`WebViewController().clearCache()`，防止隐藏 WebView 沿用旧域名缓存导致"怎么都上不去、重启才好"）
3. `_changeDomain`：清掉 `home_page_cache` / `hot_threads_cache_v2` / `hot_thread_cache` 三个旧文本缓存，避免残留旧域名数据

注意：若服务器本身对新域名鉴权有差异（两域名非同一实例），可能仍有短暂等待或需要手动重登——此修复目标是让 App 自动完成"续命→重试"，不再依赖重启。

## 发帖：选了主题分类仍提示未选（已修复）

- `lib/new_thread_page.dart`：`fid` 是版块 ID，`typeid` 是版块内的主题分类。桌面模板的 `#typeid_ctrl` 只显示名称；Discuz `simulateSelect` 会把原生 `select` 缩成一个当前值，完整分类 ID 在 `#typeid_ctrl_menu li` 的 **JS 属性 `k_value`**，不是 HTML attribute，也不是列表序号。未转换的模板直接读 `option.value`。
- `_sendPost` 用 Flutter 当前选择覆盖打开页面时的 `typeid` 快照，最终 `FormData` 中只有一个同名字段。`0` 是未选占位值，是否必选看表单，不要把所有板块都设成必选。
- 不发帖也能复核：登录测试专区（`fid=111`）的发帖页，切换分类后检查 `new FormData(document.getElementById('postform')).getAll('typeid')`。例如本次“灵感交流”是 `["104"]`，不是第 2 项的 `["2"]`；不要在客户端硬编码示例 ID。
- 高级发帖还有一层 **模板 `sortid`**，不是 `typeid`。从本版 `switchpost` 标签读取可选模板，切换要重新加载表单，保留该页真实的 `sortid` / `selectsortid`。`111` 初次进入是普通帖，`123` 默认原创；转载 / 二创增加原作标题、作者、来源、网址，翻译另有选填的中文标题。另见 Sizebox 的“模型发布”、极限领域的“含付费链结”；不要按版块写死字段或必填性。
- `thread_post_options.dart` 读取模板行的 `th` / `.rq` / 说明和真实选项。多选（如 `typeoption[Nclass][]`）在 FormData 是重复键，不是逗号串；`AIclass=0` 是合法单选。`tags` 是另一个文本字段，提交前由站点 `updateTagStringByClass(true)` 合并属性标签。投票和悬赏是 `special`，走独立网页表单，不走普通帖提交。
- 验证模板差异可选这些入口：聊天广场（`51`）普通帖；文章大赛（`164`）只列原创；Pixiv 辑（`146`）普通帖 / 转载；Sizebox（`54`）模型发布有“关联作品分类”；极限领域（`125`）付费链接有“网站类型 / 货币类型”。实际以当前账号在发帖页获得的模板为准。

## ✅ 签名问题（已解决：统一 Release 签名入库）

**改动**（commit `f013d78`）：
- 生成专用 release keystore：`android/app/gw_release.jks`（alias `gw_release`，密码见 `android/key.properties`，**已提交仓库**）
- `android/app/build.gradle.kts`：新增 `signingConfigs.release` 从 key.properties 读取；release 构建**优先用 gw_release 签名**，文件缺失时自动回退 debug 签名，保证仓库 clone 也能编译
- `.gitignore`（根 + android）已去掉对 key.properties / .jks 的忽略，注明签名密钥有意入库

**影响**：
- 之前 Windows 上用该机器 debug.keystore 打的旧 Release APK，与现在 gw_release.jks 打的**签名不同** → 老用户覆盖安装会失败，必须先卸载（需在 GitHub Release 里说明）
- 之后所有机器（这台 Linux + 旧 Windows）只要 `git pull` 拿到最新代码，打的 release APK 签名一致，可互相覆盖安装
- keytool 在 `/home/mnski/.jdks/temurin-25.0.4/bin/keytool`（PATH 里没有 java，构建需自己设 JAVA_HOME 或用 Android Studio JBR `/home/mnski/android-studio/jbr`）

## ✨ LiquidGlass 液态玻璃效果（非默认）

- 依赖 `liquid_glass_renderer: ^0.2.0-dev.4`（已 pub get）
- 全局开关：`lib/app_glass.dart` 的 `useLiquidGlass`，沿用 prefs key `use_liquid_glass`，**默认 false**。入口：高级设置 → 外观与动画 → 液态玻璃 (实验性)。`AppGlassScope` 位于 Navigator 之上，已打开的页面也响应开关。
- 标准页面用 `forumAppBar`；手机底栏、平板侧栏、折叠标题栏和小说 / 画廊 / 帖子阅读工具栏复用 `AppGlassSurface`。关闭时不用玻璃渲染层，沿用原主题、渐变和壁纸透明设置。不要在列表项、正文或图片上逐个创建玻璃层。
- 注意：需要 Impeller（Flutter 3.47 安卓默认开启，Manifest 里无禁用项）；低端机/老设备慎开，有性能开销；当前是"尝试"级特性。

## 🤖 本地只读 MCP（实验性）

- 实现在 `lib/local_mcp_server.dart`，入口是高级设置里的“本地 AI / MCP”；启动初始化在 `main.dart` 的 `LocalMcpService.instance.initialize()`。依赖固定为 `mcp_dart: 2.4.4`。
- 安全边界：**默认关闭**、只监听 `127.0.0.1:39281/mcp`、Bearer Token 必填、只读。Token 存 SharedPreferences：`local_mcp_token`；开关 key 是 `local_mcp_enabled`。电脑端使用示例是 `adb reverse tcp:39281 tcp:39281`，不要改成监听 LAN。
- 工具只有 `search_threads` / `read_thread` / `fetch_image`。不要加发帖、回复、编辑、删除或签到工具。
- 限流是有意保守：搜索全局串行且至少 15 秒一次；正文 API 串行且启动间隔 1.2 秒；图片最多 2 并发、启动间隔 350ms；排队也有上限，避免 AI 客户端一次塞入长时间 backlog。
- Discuz 搜索第一页会先跳转生成 `searchid`；翻页必须使用 `search.php?mod=forum&searchid=...&orderby=lastpost&ascdesc=desc&searchsubmit=yes&page=N`，不能给 `srchtxt` 原搜索 URL 直接追加 `page`。MCP 会返回/缓存 `searchId`（约 50 分钟内复用），也允许调用方显式传回。
- `threadsortshow.optionlist` 里 checkbox/radio/select 是标签，其他类型是元数据。多个标签用 `&nbsp;` / NBSP 分隔；不要按普通空格硬拆，否则英文多词标签会被切碎。
- 图片读取只允许 giantesswaltz.org / gtswaltz.org / gtsproject.org 及子域、HTTP(S) 80/443；手动跟随最多 3 次重定向并在跳转前重新校验，避免开放重定向 SSRF。附件域名 gtsproject.org 实测公开图不需要 Cookie，**不要把论坛 Cookie 发到附件域**；流式读取并在超过 5MiB 时中止。
- Android 后台保活通过原生 `McpForegroundService`（`android/app/src/main/kotlin/com/example/gw_app/`）和 `MethodChannel('com.example.gw_app/mcp_foreground_service')`；Manifest 使用 `specialUse` FGS 类型。它是降低冻结/被杀概率，不是绝对常驻：强制停止、划掉卡片或系统清理仍可能终止 Dart 进程。
- MCP 开启后最多自动请求一次 Android 13+ 通知权限，手动打开开关也会请求；设置页有“复制 Bearer 值”，RikkaHub 应填 Header Name `Authorization`、Header Value `Bearer <Token>`。搜索页在“搜贴”模式输入纯数字或 `tid=数字` 会直接打开对应帖子。
- Android 后台/杀进程仍可能停止服务；这是实验功能，不能承诺后台常驻。测试见 `test/local_mcp_server_test.dart`，覆盖了 Token 拒绝/初始化/tools list 与真实帖子 fixture 解析。

## 构建 / 运行命令

```bash
# 国内网络优先走镜像，否则 pub get 会超时
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
export JAVA_HOME=/home/mnski/.jdks/temurin-25.0.4   # PATH 里没有 java，需要手动指

flutter pub get
flutter run            # 联机调试
flutter build apk --release        # 产物在 build/app/outputs/，签名用 gw_release.jks
# 仓库里有 move_apks.ps1（Windows 脚本，移动产物），对应 Linux 可自行写一个
```

## 工程约定 / 常见坑

- **vibe 代码特征**：存在大量重复实现（如两个 `_jumpToMyPosts`、多个 cookie merge）、复制粘贴的 setState、print 中文日志。**搜索替代实现时多看几个文件。**
- `_safeMergeCookies`（main.dart 321 行）与 `mergeCookies`（forum_model.dart 68 行）是两个版本，别混用。
- 全局图片并发用 `PoliteFileService`（本站图故意 50ms 限流，外链全速）。
- SharedPreferences 里 `home_page_cache` / `hot_threads_cache_v2` 是首页秒开缓存；改 UI 或切换线路后记得清。
- 首页首帧后发起一次刷新，WebView 初始化完成不要再重复发起；本地首页缓存只渲染列表，不应触发热帖请求或写回旧会话。板块列表和用户详情走 `HttpService`，不需要空 WebView 占位。
- 改 HTML 渲染相关主要在 thread_detail_page.dart / ultra_reader_page.dart，里面维护着自己的 cookie 快照 `_userCookies`，要用 `cookieVersion` 推失效。
- Android `local.properties` 里 SDK 路径、`.flutter-plugins-dependencies` 别提交到 git。
- 性能 / Rust 评估见 `DEVELOPMENT.md` 第 5 节。优先量离线全文搜索的全库扫描（`offline_search_service.dart`）和备份 ZIP 的峰值内存（`offline_transfer.dart`）；小说打印页解析已走后台 `compute`，不要因为在线阅读等待就重写解析器。

## 会话速查

看代码优先读：main.dart（路由/首页/个人中心）、http_service.dart（网络骨架）、forum_model.dart（全局状态/模型）。
改导航 → 先想平板双栏，用 `adaptivePush`/`openOnTablet`。
改网络 → 想 Cookie 链路，bump `cookieVersion`。