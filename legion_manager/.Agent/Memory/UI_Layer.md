# UI 层与打包（阶段一骨架 + 阶段二指令接线）

## 文件
- `src/script/legion_manager/ui.lua`：模块接口 `set_env(env)` / `init(state, orders)` / `on_state_changed(snapshot)` / `on_orders_status()`。单例聚合监听 `ComponentLClickUp`（`legion_mg_` 前缀），所有点击经 `cm:real_callback(fn, 10)` 延迟出同步栈后处理。
- `src/ui/legion_manager/`：`panel` / `header` / `label` / `row` / `subrow` / `button` / `accent` / `input` / `icon` / `portrait_frame` / `badge_label` / `value_label` 共 12 个 v142 模板；全部 `uniqueguid` 与 `this` 为独立 `8-4-4-16` UUID。
- `src/ui/skins/default/legion_manager_wheel.png`：64×64 透明底金色燕尾战旗轮盘图标。
- `tools/gen_twui.py`：重新生成模板（每次生成全新 UUID）。
- `tools/gen_assets.py`：Pillow 生成轮盘图标与 512×512 双语封面 `dist/!legion_manager.png`。
- `tools/build_pack.ps1`：零依赖 PFH5 打包，输出 `dist/!legion_manager.pack`。
- `tools/test_ui.lua`：mock UI/core/cm/orders 驱动真实 `state.lua + ui.lua` 的离线烟测。

## UI 结构约定
- 入口按钮：`hud_campaign -> faction_buttons_docker -> button_group_management`，模板 `round_hud_button_toggle.twui.xml`，id `legion_mg_entry`，创建后 `group:Layout()`，面板开关同步 `selected/active`。
- 面板 id `legion_mg_panel`，宽 860、自适应屏幕居中偏右、Priority 120；扁平化虚拟列表按像素高度分页，页内依次渲染「军团列表」分区、军团行/成员子行、金色分割线、「散列军队」分区、散列行。
- 菜单面板 Priority 145、输入弹窗 Priority 155；均挂 `hud_campaign`，菜单定位到被点按钮下方并做屏幕边界钳制，同一时刻仅 1 个。
- 控件池按需创建并复用：`get_or_create_component` 固定 id，渲染时仅更新文本/位置/显隐与 Lua 侧 `panel_clicks` 映射；新控件创建后单独 `PropagatePriority(121/122/146)`。

## 关键实现点
- `state.reconcile()` 在打开面板、刷新、存档前调用；面板显示数据全部来自 `on_state_changed` 快照。
- `on_state_changed` 只记录快照并按需调度刷新，避免在 state 写操作同步栈内重排 UI。
- 定位：`cm:get_camera_position()` 取第 3/4/5 返回值作为 `d/b/h`（与 T0 的 `local _, _, d, b, h` 一致），回退 `d=12,b=0,h=10`；`scroll_camera_from_current(false, 0.5, {display_x, display_y, d, b, h})`。
- 指令菜单：顶栏 `[停止]` 仅在 `orders.is_busy()` 为真时显示，点击调用 `orders.cancel_queue()`；军团指令菜单为「驻守行省... / 集结攻击... / 待命」，成员与散列菜单为「跟随主帅 / 单独攻击... / 待命」。
- 行省与攻击目标均复用同一浮层菜单：数据分别来自 `orders.get_player_provinces()` / `orders.get_visible_enemy_targets()`；超过 8 项时底部渲染 `< 页码 >` 翻页（组件槽位 1–8 复用，不按数据条数扩容）。
- 指令返回值 `(ok, msg_key)` 统一经 `finish_order` 处理：成功显示动作文案；失败优先 `common.get_localised_string(msg_key)`，其次 UI 内 `err_*` / `orders_cancelled` 中英映射，最后回退「指令下达失败」，不直接暴露原始 key。
- 模板与 UI 代码均不使用 `string.find` / `str:find`，包含判断统一 `sub` / `match`。

## 踩坑
- `set_image` 曾定义在 `layout_buttons` 之后，Lua 局部函数不提升，导致带图标的定位/加入按钮在渲染时调用全局 `set_image`（nil）并中断该行后续按钮的点击映射。已将其前移到 `layout_buttons` 之前。

## 验证
- `uv run --no-project --with lupa python tools/run_lua.py tools/test_state.lua` → 300 passed。
- `uv run --no-project --with lupa python tools/run_lua.py tools/test_ui.lua` → 128 passed（阶段二行省/目标选择、分页、停止队列、指令转发、错误文案映射）。
- `powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/build_pack.ps1` → 13 files；pack 内路径为 `script\...` 与 `ui\...`。
- 待办：游戏内实机验证入口挂载、中文输入、菜单/弹窗层级与 `lua_mod_log.txt` 零报错。

## 快捷键
- 常驻监听 `ShortcutPressed`（key `legion_manager_ui_hotkey`）：匹配 `f` / `script_f` / `key_f` 时 `defer` 后切换面板开关（输入弹窗打开时忽略，避免输入字母 F 被拦截）；入口按钮 tooltip 已标注按 F。

## 成员卡片扩展（2026-12-15）
- 下行信息区：原「行动力」位置改为 `HP：xx%`（`force.hp_percent`，来自 `CcoCampaignMilitaryForce.AverageHealthPercentage/HealthPercent` 优先、`CcoCampaignUnit.HealthPercent` 平均回退）；行动力图标与文本右移到 HP 右侧。
- 成员卡片「移出」按钮右侧新增 `▾` 更多操作下拉按钮（`open_member_more` → `build_member_more_menu`）；下拉列 items 预留扩展，当前显示占位「暂无可用操作」，后续成员扩展按钮直接往 items 表追加。
