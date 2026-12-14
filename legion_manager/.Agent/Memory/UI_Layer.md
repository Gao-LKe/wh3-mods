# UI 层与打包（阶段一任务 B 实现记录）

## 文件
- `src/script/legion_manager/ui.lua`：模块接口 `set_env(env)` / `init(state)` / `on_state_changed(snapshot)`。单例聚合监听 `ComponentLClickUp`（`legion_mg_` 前缀），所有点击经 `cm:real_callback(fn, 10)` 延迟出同步栈后处理。
- `src/ui/legion_manager/`：`panel` / `header` / `label` / `row` / `subrow` / `button` / `accent` / `input` 共 8 个 v142 模板；全部 `uniqueguid` 与 `this` 为独立 `8-4-4-16` UUID。
- `src/ui/skins/default/legion_manager_wheel.png`：64×64 透明底金色燕尾战旗轮盘图标。
- `tools/gen_twui.py`：重新生成 8 个模板（每次生成全新 UUID）。
- `tools/gen_assets.py`：Pillow 生成轮盘图标与 512×512 双语封面 `dist/!legion_manager.png`。
- `tools/build_pack.ps1`：零依赖 PFH5 打包，输出 `dist/!legion_manager.pack`。
- `tools/test_ui.lua`：mock UI/core/cm 驱动真实 `state.lua + ui.lua` 的离线烟测。

## UI 结构约定
- 入口按钮：`hud_campaign -> faction_buttons_docker -> button_group_management`，模板 `round_hud_button_toggle.twui.xml`，id `legion_mg_entry`，创建后 `group:Layout()`，面板开关同步 `selected/active`。
- 面板 id `legion_mg_panel`，宽 820、自适应屏幕居中偏右、Priority 120；扁平化虚拟列表按像素高度分页，页内依次渲染「军团列表」分区、军团行/成员子行、金色分割线、「散列军队」分区、散列行。
- 菜单面板 Priority 145、输入弹窗 Priority 155；均挂 `hud_campaign`，菜单定位到被点按钮下方并做屏幕边界钳制，同一时刻仅 1 个。
- 控件池按需创建并复用：`get_or_create_component` 固定 id，渲染时仅更新文本/位置/显隐与 Lua 侧 `panel_clicks` 映射；新控件创建后单独 `PropagatePriority(121/122/146)`。

## 关键实现点
- `state.reconcile()` 在打开面板、刷新、存档前调用；面板显示数据全部来自 `on_state_changed` 快照。
- `on_state_changed` 只记录快照并按需调度刷新，避免在 state 写操作同步栈内重排 UI。
- 定位：`cm:get_camera_position()` 取第 3/4/5 返回值作为 `d/b/h`（与 T0 的 `local _, _, d, b, h` 一致），回退 `d=12,b=0,h=10`；`scroll_camera_from_current(false, 0.5, {display_x, display_y, d, b, h})`。
- 指令菜单阶段一只接通「待命 / 跟随主帅」，驻守、集结攻击、单独攻击为二期占位项，点击后收起菜单并在底栏提示。
- 模板与 UI 代码均不使用 `string.find` / `str:find`，包含判断统一 `sub` / `match`。

## 验证
- `uv run --no-project --with lupa python tools/run_lua.py tools/test_state.lua` → 294 passed。
- `uv run --no-project --with lupa python tools/run_lua.py tools/test_ui.lua` → 55 passed。
- `powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/build_pack.ps1` → 13 files；pack 内路径为 `script\...` 与 `ui\...`。
- 待办：游戏内实机验证入口挂载、中文输入、菜单/弹窗层级与 `lua_mod_log.txt` 零报错。
