# WH3 底层技术一手调研（T0）

> 来源：本机 `data_script.pack`、参考创意工坊 Mod `3809644140`（`!!wyccc_ui_buttons.pack`）以及同级 `army_templates/`。

## 1. 右下角回合结束轮盘 UI 挂载（实证：`!!wyccc_ui_buttons.pack`）
- **父容器路径**：`hud_campaign -> faction_buttons_docker -> button_group_management`
  - 代码参考：`script/wyccc_mechanic_drawer/view.lua:231-235`
  ```lua
  local root = core:get_ui_root()
  local hud = find_uicomponent(root, "hud_campaign")
  local group = hud and find_uicomponent(hud, "faction_buttons_docker", "button_group_management")
  ```
- **按钮模板**：`ui/templates/round_hud_button_toggle.twui.xml`
  - 创建：`core:get_or_create_component("legion_mg_entry", "ui/templates/round_hud_button_toggle.twui.xml", group)`
  - 图标：`entry:SetImagePath("ui/skins/default/icon_army.png", 0)`（或自定义图标路径）
  - 排版：创建或显隐切换后调 `group:Layout()`，由引擎原生自动排布进轮盘弧形按钮组，零覆写原版 UI，且与其他轮盘 Mod 完全共存。
  - 状态同步：面板开/关时同步 `entry:SetState(opened and "selected" or "active")`（通过 `entry:CurrentState():sub(1, 8) == "selected"` 判断，避开 `str:find`）。

## 2. 自定义皮肤与控件模板规范（v142）
- 参考 `!!wyccc_ui_buttons.pack`（`ui/wyccc_topbar_settings/*.twui.xml`）与 `army_templates`（`army_templates_input.twui.xml`）：
  - 全套基础组件仅依赖原版 `ui/skins/default/1x1_blank_white.png` 与 `ui/skins/default/panel_back_border.png`（零额外贴图风险），配 WH3 原生深棕底 `#1C1D19FF` + 金边 + 暖金字 `#E8DABFFF` / `#F4D9A3FF`。
  - 需要独立 `uniqueguid`（格式 `8-4-4-16`），`panel` / `header` / `label` / `row` / `button` / `accent` / `input`（`callback_id="TextInput"` 支持中文输入）。
  - 所有组件使用 `SetCanResizeWidth(true)` / `SetCanResizeHeight(true)` + `Resize(w, h, false)` + `SetDockingPoint(0)` + `MoveTo(x, y)` 绝对布局，并在子控件创建后统一调 `PropagatePriority(120+)`。

## 3. 玩家军队实时派生属性 API（实证：`data_script.pack`）
- **获取玩家派系与野战军队**：
  - `local faction = cm:get_faction(cm:get_local_faction_name(true))`
  - 遍历 `faction:military_force_list()`（`0` 到 `num_items() - 1`），过滤 `mf:has_general() and not mf:is_armed_citizenry()`（出处：`lib_campaign_manager.lua:L5348`、`lib_campaign_invasion_manager.lua:L1227`）。
- **核心属性**：
  - 军队主键：`mf:command_queue_index()`
  - 领主对象：`local gen = mf:general_character()`
  - 领主显示名：优先 `pcall` 读 `cco("CcoCampaignCharacter", tostring(gen:cqi())):Call("Name")`，回退 `common.get_localised_string(gen:get_forename())` + `common.get_localised_string(gen:get_surname())`（出处：`lib_campaign_manager.lua:L3665`）。
  - 维护费：`mf:upkeep()`（出处：`lib_campaign_manager.lua:L3642`）
  - 兵牌数：`mf:unit_list():num_items()`（出处：`lib_campaign_manager.lua:L3687`）
  - 军力/战力：`mf:strength()`（出处：`lib_campaign_manager.lua:L9094`）
  - 剩余行动力%：`gen:action_points_remaining_percent()`（出处：`lib_campaign_manager.lua:L6350`）
  - 所在行省：`gen:has_region()` → `gen:region():province_name()` → `common.get_localised_string("provinces_onscreen_" .. prov_key)`（出处：`lib_campaign_manager.lua:L4980`、`wh3_dlc29_archaon_narrative.lua:L684`）。
  - 镜头定位：`local _, _, d, b, h = cm:get_camera_position()` → `cm:scroll_camera_from_current(false, 0.6, { gen:display_position_x(), gen:display_position_y(), d, b, h })`（出处：`lib_campaign_manager.lua:L12659`）。

## 4. 存档与事件 API（实证：`data_script.pack`）
- **存档回调**（须在模块加载阶段注册，因 `LoadingGame` 早于 `first_tick`）：
  - `cm:add_saving_game_callback(function(context) cm:save_named_value("legion_manager_json", str, context) end)`（出处：`lib_campaign_manager.lua:L1645`）
  - `cm:add_loading_game_callback(function(context) local str = cm:load_named_value("legion_manager_json", "", context) end)`（出处：`lib_campaign_manager.lua:L1166, L1195`）
  - 默认值传 `""`（绝不传 `{}` 表）。
- **核心事件（阶段一）**：
  - 玩家回合开始：`FactionTurnStart`（条件 `context:faction():is_human()`）
  - UI 点击聚合：`ComponentLClickUp`（按前缀 `legion_mg_` 过滤）
- **二期指令已备 API**（先记档，阶段二启用）：
  - 敌对派系：`faction:factions_at_war_with()`；可见性：`character:is_visible_to_faction(player_faction_key)`；移动与攻击：`cm:move_to` / `cm:attack` / `cm:attack_region`；停步监控：`cm:notify_on_character_movement` / `cm:notify_on_character_halt`；熔断事件：`PendingBattle` / `DilemmaIssuedEvent`。
