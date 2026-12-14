# 开发历史

## 2026-12-11
- 确定 Mod 方向：《我不想招募它》，定位为 WH3 纯 UI + Lua 脚本 Mod，通过招募面板内“管理隐藏”模式控制兵种隐藏，跨存档持久化，MVP 覆盖本地招募与全局招募。
- 初始化工作空间 `.Agent/` 文档结构，并安装 RPFM v5.3.4 至 `M:\devEnv\rpfm`。
- 编写 PFH5 解包工具 `tools/pack_tool.py`，解包并分析了参考 Mod `3743254314`（`!better_recruitment_ui.pack`），摸清 `units_panel` -> `recruitment_options` -> `title_docker/button_holder` 与 `recruitment_listbox` 结构。
- 实现 MVP 首版代码：
  - `src/script/campaign/mod/dont_recruit_it.lua`
  - `src/ui/campaign ui/dont_recruit_card_overlay.twui.xml`
  - `tools/build_pack.ps1`（纯 PowerShell 零依赖打包器）
- 成功打包生成 `dist/!dont_recruit_it.pack` 并部署至游戏 `data/` 目录。
- 首测遇到进战役读档阶段崩溃（经 `loadfast_log.txt` 与 EventLog 定位发生在 `all mods loaded` → `first tick` 窗口，与 `cm:add_loading_game_callback` 读空表默认值及 `twwh3-memreader_plus.dll` 叠加相关）；已彻底移除存档回调（改为纯文件零存档触碰）、对齐 `twui.xml` 原版 `8-4-4-16` GUID，并补齐 UTF-8 BOM 剥离，复测顺利进战役。
- 按实测反馈迭代 UI 与体验：
  - 封面图改为纯脚本绘制的经典金框暖金羊皮纸中英双语风格（`tools/gen_cover.ps1` → `dist/!dont_recruit_it.png`）。
  - 遮罩去绿、减弱红色压暗并将居中红叉放大至 46×46；清空管理按钮 Tooltip；管理模式卡片悬停仅显示对应本地化兵种名。
  - 修复隐藏后横向滚动条未收缩、末尾多出黑块问题（严格自底向上重排 + 实测可见卡片右边界同步 `Resize` `list_box`）。
  - 扩展支持精英招募（RoR），经运行时诊断确认 WH3 9.0 精英招募走 `mercenary_display` + `tx_recruitment_options` 的 `Available Mercenaries` state 与本地化标题 `{{tr:regiments_of_renown_header}}`，已收敛为严格白名单（仅管辖正常招募 + 精英招募，其余招募池自动隐藏管理按钮）。
  - 修复原版单开时手动 `list_box:Resize()` 连带压缩卡片宽度的缺陷（改为纯自底向上 `Layout()` + 越界归位）。
  - 解包分析 `pj_recruitment_ui`（`2790774407`）并联合实机日志定位双宽屏 Mod（`pj_recruitment_ui` + `a_full_view_recruitment_ui`）叠加将右上角 `button_holder` 推出可见区的问题；补监听 `units_recruitment` / `mercenary_recruitment`、锁死按钮宽高，并实现超宽时自动迁移至顶栏左上角，清理调试代码后部署至游戏 `data/` 准备上传。

## 2026-12-12
- 接入与 `army_templates` 共用的顶栏右侧无边框横向工具栏 `wh3_recruit_side_bar`（挂载 `recruitment_options -> title_docker`，原生 `SetDockingPoint(3)` + `SetDockOffset(-72, 8)`，原生父子 0ms 同显隐，替换自定义 32×32 金色眼睛图标 `ui/dont_recruit_it/icon_eye.png`）。
- 拆拍优化打开体验：兵牌隐藏改为 0ms 当帧立即执行 + 10ms 异步兜底（消除打开闪现），工具栏延迟 0.25s 与 `army_templates` 同拍显示。
- 性能优化：新增 `ctx_id → unit_key` 静态缓存、遍历剪枝跳过非卡片分支、仅对实际发生显隐变动的 `list_box` 及其 `listview` 局部重排（移除外层 `recruitment_options:Layout()`）。
- 修复管理模式展开隐藏兵牌后横向滚动条上限未同步的问题：通过 `listview` 1px 抖动 `Resize(w - 1, h)` → `Resize(w, h)` + `Layout()`（并在下一帧 `10ms` 补刷一次）强制触发 C++ `OnResized` 更新 `hslider` 完整滚动范围，实测通过。
