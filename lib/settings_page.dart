import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:giantesswaltz_app/main.dart';
import 'package:giantesswaltz_app/forum_model.dart';
import 'package:giantesswaltz_app/local_mcp_server.dart';
import 'package:giantesswaltz_app/new_thread_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'miui_theme.dart';
import 'app_glass.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  double _imageTimeout = 15.0;
  double _cacheMaxObjects = 1000.0;
  double _cacheStaleDays = 7.0;
  double _cardOpacity = 0.7;
  String _transitionType = "default";
  String _colorSchemeMode = "default";
  Color _seedColorValue = MiuiTheme.primaryColor;
  bool _isLoading = true;
  bool _mcpTokenVisible = false;
  bool _mcpBusy = false;

  static const Map<String, String> _transitionLabels = {
    "default": "默认",
    "fade": "淡入淡出",
    "slide_left": "左侧滑入",
    "slide_up": "底部上滑",
    "scale": "缩放动画",
    "slide_right": "右侧滑入",
    "rotation": "旋转动画",
  };

  static const List<Color> _presetColors = [
    Color(0xFF1677FF), // 小米蓝
    Color(0xFFFF6B00), // 橙色
    Color(0xFF00B365), // 绿色
    Color(0xFFE53935), // 红色
    Color(0xFF9C27B0), // 紫色
    Color(0xFF00BCD4), // 青色
    Color(0xFFFF9800), // 琥珀
    Color(0xFF795548), // 棕色
    Color(0xFF607D8B), // 蓝灰
    Color(0xFFE91E63), // 粉色
    Color(0xFF3F51B5), // 靛蓝
    Color(0xFFFF5722), // 深橙
  ];

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  // 【液态玻璃】开关：实时生效，底层不支持着色器时库会自动回退到近似效果
  Future<void> _setLiquidGlass(bool val) async {
    useLiquidGlass.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('use_liquid_glass', val);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(val ? "已开启液态玻璃" : "已恢复原有外观"),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 800),
        ),
      );
    }
  }

  Future<void> _setMcpEnabled(bool value) async {
    if (_mcpBusy) return;
    setState(() => _mcpBusy = true);
    final ok = await LocalMcpService.instance.setEnabled(value);
    if (!mounted) return;
    setState(() => _mcpBusy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (value ? "本地 MCP 服务已启动" : "本地 MCP 服务已停止")
              : LocalMcpService.instance.status.value,
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _copyMcpText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text("$label已复制"),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 900),
      ),
    );
  }

  Future<void> _regenerateMcpToken() async {
    await LocalMcpService.instance.regenerateToken();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("MCP Token 已重置，旧 Token 立即失效"),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _imageTimeout = (prefs.getInt('image_timeout_seconds') ?? 15).toDouble();
      _cacheMaxObjects = (prefs.getInt('cache_max_objects') ?? 1000).toDouble();
      _cacheStaleDays = (prefs.getInt('cache_stale_days') ?? 7).toDouble();
      _cardOpacity = prefs.getDouble('forum_card_opacity') ?? 0.7;
      _transitionType =
          prefs.getString('transition_animation_type') ?? "default";
      _colorSchemeMode = prefs.getString('color_scheme_mode') ?? "default";
      final int? seedVal = prefs.getInt('seed_color');
      if (seedVal != null) _seedColorValue = Color(seedVal);
      _isLoading = false;
    });
  }

  Future<void> _saveIntSetting(String key, int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, value);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("设置已保存，重启 App 后生效"),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildColorModeChip(String label, String mode) {
    final isSelected = _colorSchemeMode == mode;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => _setColorMode(mode),
      selectedColor: MiuiTheme.primaryColor.withOpacity(0.15),
      labelStyle: TextStyle(
        color: isSelected ? MiuiTheme.primaryColor : MiuiTheme.textSecondary,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
        fontSize: 13,
      ),
      side: BorderSide(
        color: isSelected
            ? MiuiTheme.primaryColor
            : Colors.grey.withOpacity(0.3),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    );
  }

  Future<void> _setColorMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    if (mode == "default") {
      seedColor.value = null;
      colorSchemeMode.value = "default";
      await prefs.setString('color_scheme_mode', "default");
      await prefs.remove('seed_color');
      setState(() {
        _colorSchemeMode = "default";
        _seedColorValue = MiuiTheme.primaryColor;
      });
    } else {
      setState(() => _colorSchemeMode = mode);
      await prefs.setString('color_scheme_mode', mode);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("主题色彩已更新"),
          behavior: SnackBarBehavior.floating,
          duration: Duration(milliseconds: 800),
        ),
      );
    }
  }

  Future<void> _selectPresetColor(Color color) async {
    final prefs = await SharedPreferences.getInstance();
    seedColor.value = color;
    colorSchemeMode.value = "preset";
    await prefs.setInt('seed_color', color.value);
    await prefs.setString('color_scheme_mode', "preset");
    setState(() {
      _seedColorValue = color;
      _colorSchemeMode = "preset";
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("主题色彩已更新"),
          behavior: SnackBarBehavior.floating,
          duration: Duration(milliseconds: 800),
        ),
      );
    }
  }

  Future<void> _extractFromWallpaper(String wallpaperPath) async {
    final color = await extractWallpaperColor(wallpaperPath);
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    seedColor.value = color;
    colorSchemeMode.value = "wallpaper";
    await prefs.setInt('seed_color', color.value);
    await prefs.setString('color_scheme_mode', "wallpaper");
    setState(() {
      _seedColorValue = color;
      _colorSchemeMode = "wallpaper";
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("已从壁纸提取主题色"),
          behavior: SnackBarBehavior.floating,
          duration: Duration(milliseconds: 800),
        ),
      );
    }
  }

  Future<void> _resetToDefaultColor() async {
    final prefs = await SharedPreferences.getInstance();
    seedColor.value = null;
    colorSchemeMode.value = "default";
    await prefs.setString('color_scheme_mode', "default");
    await prefs.remove('seed_color');
    setState(() {
      _colorSchemeMode = "default";
      _seedColorValue = MiuiTheme.primaryColor;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("已恢复默认色彩"),
          behavior: SnackBarBehavior.floating,
          duration: Duration(milliseconds: 800),
        ),
      );
    }
  }

  /// 开发测试：跳转到发帖页面 (fid=111 测试区)
  Future<void> _testNewThread() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NewThreadPage(
          fid: "111",
          baseUrl: currentBaseUrl.value,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: MiuiTheme.primaryColor),
        ),
      );
    }

    return ValueListenableBuilder<String?>(
      valueListenable: customWallpaperPath,
      builder: (context, path, _) {
        return Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          appBar: forumAppBar(context, title: const Text("高级设置")),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _buildSectionHeader("外观与动画"),
              const SizedBox(height: 10),
              _buildSettingCard(
                children: [
                  _buildSettingTitle("分区卡片透明度 (需自定义背景)"),
                  const SizedBox(height: 2),
                  Text(
                    "控制背景图片上方卡片与列表项的透明度",
                    style: TextStyle(
                      fontSize: 12,
                      color: MiuiTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<String?>(
                    valueListenable: customWallpaperPath,
                    builder: (context, wallpaperPath, _) {
                      final bool hasWallpaper = wallpaperPath != null;
                      return Slider(
                        value: _cardOpacity,
                        min: 0.1,
                        max: 1.0,
                        divisions: 18,
                        activeColor: hasWallpaper
                            ? MiuiTheme.primaryColor
                            : Colors.grey,
                        inactiveColor: Colors.grey.withOpacity(0.3),
                        label: "${(_cardOpacity * 100).toInt()}%",
                        onChanged: hasWallpaper
                            ? (v) => setState(() => _cardOpacity = v)
                            : null,
                        onChangeEnd: hasWallpaper
                            ? (v) async {
                                forumCardOpacity.value = v;
                                final prefs =
                                    await SharedPreferences.getInstance();
                                await prefs.setDouble('forum_card_opacity', v);
                              }
                            : null,
                      );
                    },
                  ),
                  Center(
                    child: Text(
                      "当前: ${(_cardOpacity * 100).toInt()}%",
                      style: const TextStyle(
                        color: MiuiTheme.primaryColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _buildSettingCard(
                children: [
                  _buildSettingTitle("页面切换动画"),
                  const SizedBox(height: 2),
                  Text(
                    "选择页面跳转时的过渡动画效果",
                    style: TextStyle(
                      fontSize: 12,
                      color: MiuiTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _showTransitionPicker(context),
                      icon: const Icon(Icons.animation, size: 18),
                      label: Text(_transitionLabels[_transitionType] ?? "默认"),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MiuiTheme.primaryColor,
                        side: const BorderSide(color: MiuiTheme.primaryColor),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),
              _buildSettingCard(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(
                      Icons.blur_on,
                      color: MiuiTheme.primaryColor,
                    ),
                    title: const Text("液态玻璃 (实验性)"),
                    subtitle: const Text(
                      "为各页标题栏、导航和阅读工具栏开启玻璃效果。立即生效；低性能设备建议保持关闭。",
                    ),
                    value: AppGlassScope.enabledOf(context),
                    activeColor: MiuiTheme.primaryColor,
                    onChanged: _setLiquidGlass,
                  ),
                ],
              ),

              const SizedBox(height: 16),
              _buildSettingCard(
                children: [
                  _buildSettingTitle("主题色彩 (MD3 动态取色)"),
                  const SizedBox(height: 2),
                  Text(
                    "选择默认色彩、预设颜色或从壁纸提取主题色",
                    style: TextStyle(
                      fontSize: 12,
                      color: MiuiTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Mode toggle: default / preset / wallpaper
                  Wrap(
                    spacing: 8,
                    children: [
                      _buildColorModeChip("默认", "default"),
                      _buildColorModeChip("预设", "preset"),
                      _buildColorModeChip("壁纸", "wallpaper"),
                    ],
                  ),
                  // Preset color grid (only visible in preset mode)
                  if (_colorSchemeMode == "preset") ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _presetColors.map((color) {
                        final isSelected = _seedColorValue.value == color.value;
                        return GestureDetector(
                          onTap: () => _selectPresetColor(color),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSelected
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 3,
                              ),
                              boxShadow: isSelected
                                  ? [
                                      BoxShadow(
                                        color: color.withOpacity(0.5),
                                        blurRadius: 8,
                                        spreadRadius: 1,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: isSelected
                                ? const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 20,
                                  )
                                : null,
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                  // Wallpaper extract button
                  if (_colorSchemeMode == "wallpaper") ...[
                    const SizedBox(height: 12),
                    ValueListenableBuilder<String?>(
                      valueListenable: customWallpaperPath,
                      builder: (context, wallpaperPath, _) {
                        return SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: wallpaperPath != null
                                ? () => _extractFromWallpaper(wallpaperPath)
                                : null,
                            icon: const Icon(Icons.palette, size: 18),
                            label: Text(
                              wallpaperPath != null ? "从壁纸提取主题色" : "请先设置自定义壁纸",
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: MiuiTheme.primaryColor,
                              side: const BorderSide(
                                color: MiuiTheme.primaryColor,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        );
                      },
                    ),
                    if (_colorSchemeMode == "wallpaper" &&
                        _seedColorValue != MiuiTheme.primaryColor) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: _seedColorValue,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            "已提取主题色",
                            style: TextStyle(
                              fontSize: 12,
                              color: MiuiTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                  // Reset to default
                  if (_colorSchemeMode != "default") ...[
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _resetToDefaultColor,
                      icon: const Icon(Icons.restore, size: 16),
                      label: const Text("恢复默认色彩"),
                      style: TextButton.styleFrom(
                        foregroundColor: MiuiTheme.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 24),
              _buildSectionHeader("网络与加载引擎"),
              const SizedBox(height: 10),
              _buildSettingCard(
                children: [
                  _buildSettingTitle("图片下载超时时间 (秒)"),
                  const SizedBox(height: 2),
                  Text(
                    "国内直连备用域名时速度极慢。调小此值可让卡住的图片尽早报错；调大此值适合下载高清原图。",
                    style: TextStyle(
                      fontSize: 12,
                      color: MiuiTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Slider(
                    value: _imageTimeout,
                    min: 5,
                    max: 60,
                    divisions: 11,
                    activeColor: MiuiTheme.primaryColor,
                    label: "${_imageTimeout.toInt()} 秒",
                    onChanged: (v) => setState(() => _imageTimeout = v),
                    onChangeEnd: (v) =>
                        _saveIntSetting('image_timeout_seconds', v.toInt()),
                  ),
                  Center(
                    child: Text(
                      "当前: ${_imageTimeout.toInt()} 秒",
                      style: const TextStyle(
                        color: MiuiTheme.primaryColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              _buildSectionHeader("本地 AI / MCP"),
              const SizedBox(height: 10),
              _buildMcpCard(),

              const SizedBox(height: 20),
              _buildSectionHeader("图片缓存策略"),
              const SizedBox(height: 10),
              _buildSettingCard(
                children: [
                  _buildSettingTitle("最大图片缓存数量 (张)"),
                  const SizedBox(height: 4),
                  Slider(
                    value: _cacheMaxObjects,
                    min: 200,
                    max: 3000,
                    divisions: 14,
                    activeColor: MiuiTheme.primaryColor,
                    label: "${_cacheMaxObjects.toInt()} 张",
                    onChanged: (v) => setState(() => _cacheMaxObjects = v),
                    onChangeEnd: (v) =>
                        _saveIntSetting('cache_max_objects', v.toInt()),
                  ),
                  Center(
                    child: Text(
                      "当前: ${_cacheMaxObjects.toInt()} 张",
                      style: const TextStyle(
                        color: MiuiTheme.primaryColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _buildSettingTitle("缓存最长保留时间 (天)"),
                  const SizedBox(height: 4),
                  Slider(
                    value: _cacheStaleDays,
                    min: 1,
                    max: 30,
                    divisions: 29,
                    activeColor: MiuiTheme.primaryColor,
                    label: "${_cacheStaleDays.toInt()} 天",
                    onChanged: (v) => setState(() => _cacheStaleDays = v),
                    onChangeEnd: (v) =>
                        _saveIntSetting('cache_stale_days', v.toInt()),
                  ),
                  Center(
                    child: Text(
                      "当前: ${_cacheStaleDays.toInt()} 天",
                      style: const TextStyle(
                        color: MiuiTheme.primaryColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: MiuiTheme.orange.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: MiuiTheme.orange),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "更改以上设置需彻底关闭并重新打开 App 才会生效。",
                        style: TextStyle(color: MiuiTheme.orange, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 40),

              // ============ 开发测试区 ============
              _buildSectionHeader("开发测试"),
              const SizedBox(height: 10),
              _buildSettingCard(
                children: [
                  _buildSettingTitle("API 发帖测试 (fid=111 测试区)"),
                  const SizedBox(height: 2),
                  Text(
                    "点击后自动获取 formhash 并向测试区发一条帖子，用于验证 API 发帖是否可用。",
                    style: TextStyle(
                      fontSize: 12,
                      color: MiuiTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _testNewThread,
                      icon: const Icon(Icons.send, size: 18),
                      label: Text("发送测试帖"),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MiuiTheme.orange,
                        side: const BorderSide(color: MiuiTheme.orange),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 40),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMcpCard() {
    final service = LocalMcpService.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([
        service.enabled,
        service.status,
        service.endpoint,
        service.token,
      ]),
      builder: (context, _) {
        final running = service.enabled.value;
        return _buildSettingCard(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.hub, color: MiuiTheme.primaryColor),
              title: const Text("本地 MCP 服务（实验性）"),
              subtitle: const Text(
                "仅监听 127.0.0.1，向本地 AI 客户端提供只读搜索、读帖、标签和图片能力。",
              ),
              value: running,
              activeColor: MiuiTheme.primaryColor,
              onChanged: _mcpBusy ? null : _setMcpEnabled,
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: MiuiTheme.orange.withOpacity(0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber, size: 16, color: MiuiTheme.orange),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "AI 客户端连接后可以读取你账号可见的论坛内容。请只把 Token 配置给可信客户端；电脑端使用需自行通过 adb reverse 转发，不要改绑到局域网。开启后会用前台服务降低后台被暂停的概率，但强制停止或系统清理仍会终止。",
                      style: TextStyle(fontSize: 12, color: MiuiTheme.orange),
                    ),
                  ),
                ],
              ),
            ),
            if (running || service.status.value.startsWith('启动失败')) ...[
              const Divider(height: 24),
              Row(
                children: [
                  Icon(
                    running ? Icons.check_circle : Icons.error_outline,
                    size: 18,
                    color: running ? MiuiTheme.green : MiuiTheme.red,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      service.status.value,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                "服务地址",
                style: TextStyle(
                  fontSize: 12,
                  color: MiuiTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                service.endpoint.value,
                style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
              ),
              const SizedBox(height: 10),
              Text(
                "Bearer Token",
                style: TextStyle(
                  fontSize: 12,
                  color: MiuiTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      _mcpTokenVisible
                          ? service.token.value
                          : service.maskedToken,
                      style: const TextStyle(
                        fontSize: 13,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _mcpTokenVisible
                          ? Icons.visibility_off
                          : Icons.visibility,
                      size: 18,
                    ),
                    onPressed: () =>
                        setState(() => _mcpTokenVisible = !_mcpTokenVisible),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        _copyMcpText(service.endpoint.value, "服务地址"),
                    icon: const Icon(Icons.link, size: 16),
                    label: const Text("复制地址"),
                  ),
                  OutlinedButton.icon(
                    onPressed: service.token.value.isEmpty
                        ? null
                        : () => _copyMcpText(service.token.value, "Token"),
                    icon: const Icon(Icons.key, size: 16),
                    label: const Text("复制 Token"),
                  ),
                  OutlinedButton.icon(
                    onPressed: service.token.value.isEmpty
                        ? null
                        : () => _copyMcpText(
                            'Bearer ${service.token.value}',
                            "Bearer 请求头值",
                          ),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text("复制 Bearer 值"),
                  ),
                  TextButton.icon(
                    onPressed: service.token.value.isEmpty
                        ? null
                        : _regenerateMcpToken,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text("重置 Token"),
                    style: TextButton.styleFrom(
                      foregroundColor: MiuiTheme.orange,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                "限流策略：搜索至少 15 秒一次；正文读取串行；图片最多 2 并发。客户端请求头：Authorization: Bearer <Token>。ADB 转发示例：adb reverse tcp:${LocalMcpService.port} tcp:${LocalMcpService.port}",
                style: TextStyle(fontSize: 11, color: MiuiTheme.textSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                "后台保活：开启时会启动前台服务并显示常驻通知；Android 13+ 可能请求通知权限。强制停止或划掉卡片仍可能终止服务。RikkaHub 的 Header Name 填 Authorization，Header Value 填 Bearer <Token>。",
                style: TextStyle(fontSize: 11, color: MiuiTheme.textSecondary),
              ),
            ],
          ],
        );
      },
    );
  }

  void _showTransitionPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      child: Text(
                        "选择页面切换动画",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const Divider(),
                    ..._transitionLabels.entries.map((entry) {
                      final bool isSelected = _transitionType == entry.key;
                      return ListTile(
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? MiuiTheme.primaryColor.withOpacity(0.1)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            _iconForTransition(entry.key),
                            color: isSelected
                                ? MiuiTheme.primaryColor
                                : Colors.grey,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          entry.value,
                          style: TextStyle(
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.normal,
                            color: isSelected
                                ? MiuiTheme.primaryColor
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        trailing: isSelected
                            ? const Icon(
                                Icons.check_circle,
                                color: MiuiTheme.primaryColor,
                                size: 20,
                              )
                            : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        onTap: () async {
                          setState(() => _transitionType = entry.key);
                          transitionAnimationType.value = entry.key;
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setString(
                            'transition_animation_type',
                            entry.key,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text("已切换为: ${entry.value}"),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        },
                      );
                    }),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  IconData _iconForTransition(String type) {
    switch (type) {
      case "fade":
        return Icons.blur_on;
      case "slide_left":
        return Icons.arrow_back_ios;
      case "slide_up":
        return Icons.vertical_align_top;
      case "scale":
        return Icons.zoom_out_map;
      case "slide_right":
        return Icons.arrow_forward_ios;
      case "rotation":
        return Icons.rotate_right;
      default:
        return Icons.swipe;
    }
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 15,
        color: MiuiTheme.primaryColor,
      ),
    );
  }

  Widget _buildSettingTitle(String title) {
    return Text(
      title,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 14,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  Widget _buildSettingCard({required List<Widget> children}) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}
