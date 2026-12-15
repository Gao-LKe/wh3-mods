-- UI 层离线烟测：mock WH3 UI 组件与 core/cm，驱动真实 state.lua + ui.lua。
-- 仅用于开发期自检，不进入 pack。
-- 运行：uv run --no-project --with lupa python tools/run_lua.py tools/test_ui.lua

local this = debug.getinfo(1, "S").source
if this:sub(1, 1) == "@" then
  this = this:sub(2)
end
local root_dir = this:match("^(.*)[/\\]tools[/\\][^/\\]+$") or "."
root_dir = root_dir:gsub("\\", "/")

package.path = root_dir .. "/src/?.lua;" .. package.path

local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then
    passed = passed + 1
  else
    failed = failed + 1
    print("[FAIL] " .. name .. (detail ~= nil and (" :: " .. tostring(detail)) or ""))
  end
end

local registry = {}
local order = {}

local function make_comp(id, template, parent)
  local c = {
    id = id, template = template, parent = parent,
    visible = false, text = "", state = "active", disabled = false,
    x = 0, y = 0, w = 100, h = 30, priority = 0,
    tooltip = "", image = "",
  }
  function c:IsValid() return true end
  function c:Id() return self.id end
  function c:Position() return self.x, self.y end
  function c:Width() return self.w end
  function c:Height() return self.h end
  function c:Visible() return self.visible end
  function c:VisibleFromRoot() return self.visible end
  function c:SetVisible(v) self.visible = v == true end
  function c:SetText(t) self.text = tostring(t or "") end
  function c:SetStateText(t) self.text = tostring(t or "") end
  function c:GetStateText() return self.text end
  function c:SetTooltipText(t) self.tooltip = tostring(t or "") end
  function c:SetState(s) self.state = tostring(s) end
  function c:CurrentState() return self.state end
  function c:SetDisabled(v) self.disabled = v == true end
  function c:SetImagePath(p) self.image = tostring(p or "") end
  function c:SetCanResizeWidth() end
  function c:SetCanResizeHeight() end
  function c:Resize(w, h) self.w = w; self.h = h end
  function c:MoveTo(x, y) self.x = x; self.y = y end
  function c:SetDockingPoint() end
  function c:SetDockOffset() end
  function c:PropagatePriority(p) self.priority = p end
  function c:Layout() end
  function c:SetInteractive() end
  function c:Destroy() end
  function c:ChildCount() return 0 end
  return c
end

local root = make_comp("root")
root.w, root.h, root.visible = 1920, 1080, true
local hud = make_comp("hud_campaign")
hud.visible = true
local docker = make_comp("faction_buttons_docker")
local group = make_comp("button_group_management")
group.visible = true

local listeners = {}
local ui_created_cbs = {}
local ui_destroyed_cbs = {}
local scroll_calls = {}
local native_calls = { selects = {}, recruit_clicks = 0, elite_clicks = 0 }
local native_button_visible = { button_recruitment = true, button_renown = true }
local selected_cqi = 0

local core = {}
function core:is_ui_created() return true end
function core:get_ui_root() return root end
function core:get_or_create_component(id, template, parent)
  local c = registry[id]
  if c == nil then
    c = make_comp(id, template, parent)
    registry[id] = c
    order[#order + 1] = c
  end
  return c
end
function core:add_listener(name, event, condition, callback, persistent)
  listeners[#listeners + 1] = { name = name, event = event, condition = condition, callback = callback, persistent = persistent }
end
function core:add_ui_created_callback(fn) ui_created_cbs[#ui_created_cbs + 1] = fn end
function core:add_ui_destroyed_callback(fn) ui_destroyed_cbs[#ui_destroyed_cbs + 1] = fn end

local cm = {}
function cm:get_local_faction_name() return "empire" end
function cm:get_camera_position() return 10, 20, 3.5, 0.5, 9 end
function cm:scroll_camera_from_current(smooth, duration, pos)
  scroll_calls[#scroll_calls + 1] = { smooth = smooth, duration = duration, pos = pos }
end

local common = {}
function common.get_context_value(key)
  if key == "LocLanguage" then return "CN" end
  return nil
end
function common.call_context_command(class_name, cqi, command)
  native_calls.selects[#native_calls.selects + 1] = { class = class_name, cqi = cqi, command = command }
  if class_name == "CcoCampaignCharacter" and command == "Select(false)" then
    selected_cqi = cqi
  end
end
function common.get_localised_string(key)
  local map = {
    provinces_onscreen_reikland = "瑞克领",
    provinces_onscreen_stirland = "斯蒂尔兰",
    provinces_onscreen_sylvan = "希尔瓦尼亚",
  }
  return map[key] or key
end

local out_msgs = {}
local function out(msg) out_msgs[#out_msgs + 1] = tostring(msg) end

local env = {
  cm = cm, core = core, common = common,
  cuim = { get_char_selected_cqi = function() return selected_cqi end },
  cco = function() return nil end,
  find_uicomponent = function(parent, ...)
    local names = { ... }
    local last = names[#names]
    if last == "button_recruitment" then
      return {
        Visible = function() return native_button_visible.button_recruitment == true end,
        CurrentState = function() return "active" end,
        SimulateLClick = function() native_calls.recruit_clicks = native_calls.recruit_clicks + 1 end,
      }
    end
    if last == "button_renown" or last == "button_mercenary_recruit_renown" then
      return {
        Visible = function() return native_button_visible.button_renown == true end,
        CurrentState = function() return "active" end,
        SimulateLClick = function() native_calls.elite_clicks = native_calls.elite_clicks + 1 end,
      }
    end
    if names[1] == "hud_campaign" then return hud end
    if names[1] == "faction_buttons_docker" and names[2] == "button_group_management" then return group end
    return nil
  end,
  UIComponent = function(addr) return addr end,
  out = out,
}

local state = require("script/legion_manager/state")
local ui = require("script/legion_manager/ui")

local function mk_force(mf, name, units, strength, upkeep, ap, province, stance)
  return {
    mf_cqi = mf, char_cqi = mf + 1000, leader_name = name,
    unit_count = units, strength = strength, upkeep = upkeep, ap_percent = ap, hp_percent = 80,
    province_key = province, province_name = common.get_localised_string("provinces_onscreen_" .. province),
    pos_x = 1, pos_y = 2, display_x = 10 + mf, display_y = 20 + mf,
    stance = stance or "MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT",
  }
end

local forces = {
  mk_force(101, "卡尔·弗兰兹", 10, 1000, 300, 80, "reikland", "MILITARY_FORCE_ACTIVE_STANCE_TYPE_MARCH"),
  mk_force(102, "路德维希", 6, 500, 150, 60, "reikland"),
  mk_force(201, "散列将军", 4, 300, 100, 100, "stirland"),
}
state.set_env({
  cm = cm, common = common, cco = function() return nil end, out = out,
})
state.set_force_provider(function()
  local list, set = {}, {}
  for i = 1, #forces do
    list[i] = forces[i]
    set[forces[i].mf_cqi] = true
  end
  return list, set
end)
state.reset("empire")

local order_calls = {}
local function last_order_call()
  return order_calls[#order_calls]
end

local mock_orders = {
  busy = false,
  provinces = {
    { province_key = "reikland", province_name = "瑞克领", region_count = 4 },
    { province_key = "stirland", province_name = "斯蒂尔兰", region_count = 3 },
  },
  enemy_forces = {
    { kind = "force", id = 901, name = "曼弗雷德", faction_name = "吸血鬼伯爵", province_name = "席尔瓦尼亚", unit_count = 12 },
  },
  enemy_provinces = {
    { province_key = "sylvan", province_name = "希尔瓦尼亚", enemy_region_count = 2 },
  },
}
local default_provinces = mock_orders.provinces
local default_enemy_forces = mock_orders.enemy_forces
local default_enemy_provinces = mock_orders.enemy_provinces

function mock_orders.is_busy() return mock_orders.busy end
function mock_orders.cancel_queue()
  order_calls[#order_calls + 1] = { name = "cancel_queue" }
  mock_orders.busy = false
end
function mock_orders.cancel_legion(legion_id)
  order_calls[#order_calls + 1] = { name = "cancel_legion", legion_id = legion_id }
end
function mock_orders.order_follow_legion(legion_id)
  order_calls[#order_calls + 1] = { name = "order_follow_legion", legion_id = legion_id }
  if mock_orders.follow_fail then
    return false, "err_not_in_legion"
  end
  return true, "ok_follow"
end
function mock_orders.order_garrison_legion(legion_id, province_key)
  order_calls[#order_calls + 1] = { name = "order_garrison_legion", legion_id = legion_id, province_key = province_key }
  return true, "orders_ok"
end
function mock_orders.order_attack_legion(legion_id, target)
  order_calls[#order_calls + 1] = { name = "order_attack_legion", legion_id = legion_id, target = target }
  return true, "orders_ok"
end
function mock_orders.order_conquer_legion(legion_id, province_key)
  order_calls[#order_calls + 1] = { name = "order_conquer_legion", legion_id = legion_id, province_key = province_key }
  return true, "orders_ok"
end
function mock_orders.get_player_provinces(anchor_mf) return mock_orders.provinces end
function mock_orders.get_nearby_enemy_forces(anchor_mf) return mock_orders.enemy_forces end
function mock_orders.get_nearby_enemy_provinces(anchor_mf) return mock_orders.enemy_provinces end

local template_calls = { apply = {} }
local mock_templates = {}
function mock_templates.get_army_info(char_cqi, mf_cqi)
  local mf = tonumber(mf_cqi) or 0
  return {
    mf = "mock_mf_" .. tostring(mf),
    mf_cqi = mf,
    char_cqi = char_cqi,
    culture = "empire",
    lord_name = "路德维希",
  }
end
function mock_templates.read_army_composition(army_mf)
  return {
    counts = { sword = 3, archer = 2 },
    ordered = { { key = "sword", count = 3 }, { key = "archer", count = 2 } },
    total = 5,
  }
end
function mock_templates.format_composition_summary(units, max_items, zh)
  return "剑士 x3\n弓箭手 x2"
end
function mock_templates.next_default_name(culture, lord_name, list, zh)
  return (zh and (tostring(lord_name or "") .. " 模板 #" .. tostring(#(list or {}) + 1)) or ("Template #" .. tostring(#(list or {}) + 1)))
end
function mock_templates.apply_template(opts)
  template_calls.apply[#template_calls.apply + 1] = { army = opts.army, tpl = opts.tpl, char_cqi = opts.char_cqi }
  if type(opts.on_status) == "function" then
    opts.on_status("mock template recruiting")
  end
end

ui.set_env(env)
ui.init(state, mock_orders, mock_templates)
state.set_on_change(function()
  ui.on_state_changed(state.get_ui_snapshot())
end)

check("listeners registered", #listeners == 2)
local click_lis, hotkey_lis = nil, nil
for i = 1, #listeners do
  if listeners[i].event == "ComponentLClickUp" then click_lis = listeners[i] end
  if listeners[i].event == "ShortcutPressed" then hotkey_lis = listeners[i] end
end
check("click listener present", click_lis ~= nil)
check("click listener name", click_lis and click_lis.name == "legion_manager_ui_click")
check("hotkey listener present", hotkey_lis ~= nil)
check("hotkey listener name", hotkey_lis and hotkey_lis.name == "legion_manager_ui_hotkey")
check("entry mounted at init", registry["legion_mg_entry"] ~= nil)
check("entry image set", registry["legion_mg_entry"] ~= nil)
check("entry state active", registry["legion_mg_entry"] and registry["legion_mg_entry"].state == "active")

local function click(id)
  local lis = click_lis
  if lis == nil then return end
  local ctx = { string = id }
  check("condition accepts " .. id, lis.condition(ctx) == true)
  lis.callback(ctx)
end

click("legion_mg_entry")
check("panel created", registry["legion_mg_panel"] ~= nil)
check("panel visible", registry["legion_mg_panel"] and registry["legion_mg_panel"].visible == true)
check("entry selected", registry["legion_mg_entry"].state == "selected")
check("unassigned row 1 visible", registry["legion_mg_unassigned_row_1"] ~= nil and registry["legion_mg_unassigned_row_1"].visible == true)
check("unassigned row title has leader", registry["legion_mg_unassigned_row_1_title"] ~= nil and registry["legion_mg_unassigned_row_1_title"].text:match("卡尔·弗兰兹") ~= nil, registry["legion_mg_unassigned_row_1_title"] and registry["legion_mg_unassigned_row_1_title"].text)
check("section label rendered", registry["legion_mg_section_1"] ~= nil and registry["legion_mg_section_1"].text:match("军团列表") ~= nil)

-- 快捷键 F 开关面板（兼容 script_F / f 两种事件名）
local function press_shortcut(name)
  local lis = hotkey_lis
  if lis == nil then return end
  local ctx = { string = name }
  local ok_cond, cond = pcall(lis.condition, ctx)
  if ok_cond and cond then lis.callback(ctx) end
end
press_shortcut("script_F")
check("hotkey F closes panel", registry["legion_mg_panel"].visible == false)
check("hotkey F entry active", registry["legion_mg_entry"].state == "active")
press_shortcut("f")
check("hotkey f opens panel", registry["legion_mg_panel"].visible == true)
check("hotkey f entry selected", registry["legion_mg_entry"].state == "selected")
check("hotkey rejects other key", hotkey_lis ~= nil and hotkey_lis.condition({ string = "script_G" }) == false)
check("hotkey rejects shift f", hotkey_lis ~= nil and hotkey_lis.condition({ string = "script_shift_F" }) == false)

-- 散列卡片：无指令按钮、仅加入军团与定位、隐藏状态标签
local una_btn1 = registry["legion_mg_unassigned_row_1_btn_1"]
local una_btn2 = registry["legion_mg_unassigned_row_1_btn_2"]
local una_btn3 = registry["legion_mg_unassigned_row_1_btn_3"]
check("unassigned button 1 is join", una_btn1 ~= nil and una_btn1.text == "加入军团 ▾", una_btn1 and una_btn1.text)
check("unassigned button 2 is locate icon", una_btn2 ~= nil and una_btn2.text == "" and una_btn2.visible == true)
check("unassigned has no directive button", una_btn3 ~= nil and una_btn3.visible == false)
check("unassigned row 1 status hidden", registry["legion_mg_unassigned_row_1_status"] ~= nil and registry["legion_mg_unassigned_row_1_status"].visible == false)

-- 新建军团
click("legion_mg_new_btn")
check("dialog visible", registry["legion_mg_dialog_panel"] ~= nil and registry["legion_mg_dialog_panel"].visible == true)
registry["legion_mg_dialog_input"].text = "第一军团"
click("legion_mg_dialog_ok")
local legions = state.get_all_legions()
check("legion created", #legions == 1)
check("legion name", legions[1] and legions[1].name == "第一军团")
check("dialog hidden", registry["legion_mg_dialog_panel"].visible == false)
check("legion row visible", registry["legion_mg_legion_row_1"] ~= nil and registry["legion_mg_legion_row_1"].visible == true)
check("legion row title", registry["legion_mg_legion_row_1_title"] ~= nil and registry["legion_mg_legion_row_1_title"].text == "第一军团[默认]", registry["legion_mg_legion_row_1_title"] and registry["legion_mg_legion_row_1_title"].text)
check("empty legion status idle", registry["legion_mg_legion_row_1_status"].text == "待命", registry["legion_mg_legion_row_1_status"].text)

-- 加入主帅成员 101：1 人军团默认 [待命]
local legion_id = legions[1].id
state.add_member(legion_id, 101)
check("member row 1 visible after add", registry["legion_mg_member_row_1"] ~= nil and registry["legion_mg_member_row_1"].visible == true)
check("leader star marker", registry["legion_mg_member_row_1_star"] ~= nil and registry["legion_mg_member_row_1_star"].visible == true)
check("legion auto expanded", registry["legion_mg_member_row_1"] ~= nil)
check("single-member legion status idle", registry["legion_mg_legion_row_1_status"].text == "待命", registry["legion_mg_legion_row_1_status"].text)
check("legion title shows leader stance", registry["legion_mg_legion_row_1_title"].text == "第一军团[强行军]", registry["legion_mg_legion_row_1_title"].text)
check("leader member status idle", registry["legion_mg_member_row_1_status"].text == "[待命]", registry["legion_mg_member_row_1_status"].text)

-- 加入副队成员 102：2 人军团默认 [跟随主帅]，副队 [跟随主帅]
state.add_member(legion_id, 102)
check("member row 2 visible after add", registry["legion_mg_member_row_2"] ~= nil and registry["legion_mg_member_row_2"].visible == true)
check("two-member legion status follow", registry["legion_mg_legion_row_1_status"].text == "跟随主帅", registry["legion_mg_legion_row_1_status"].text)
check("legion status right of name", registry["legion_mg_legion_row_1_title"] ~= nil and registry["legion_mg_legion_row_1_status"] ~= nil and registry["legion_mg_legion_row_1_status"].x > registry["legion_mg_legion_row_1_title"].x)
check("legion status aligned with units label", registry["legion_mg_legion_row_1_status"] ~= nil and registry["legion_mg_legion_row_1_lbl_units"] ~= nil and registry["legion_mg_legion_row_1_status"].x == registry["legion_mg_legion_row_1_lbl_units"].x, registry["legion_mg_legion_row_1_lbl_units"] and registry["legion_mg_legion_row_1_lbl_units"].x)
check("legion units label renamed", registry["legion_mg_legion_row_1_lbl_units"] ~= nil and registry["legion_mg_legion_row_1_lbl_units"].text == "16 队", registry["legion_mg_legion_row_1_lbl_units"] and registry["legion_mg_legion_row_1_lbl_units"].text)
check("leader member status still idle", registry["legion_mg_member_row_1_status"].text == "[待命]", registry["legion_mg_member_row_1_status"].text)
check("escort member status follow", registry["legion_mg_member_row_2_status"].text == "[跟随主帅]", registry["legion_mg_member_row_2_status"].text)

-- 成员卡片按钮 2x2：设帅 | 查看位置 / 移出 | 下拉图标
local mem1_btn1 = registry["legion_mg_member_row_1_btn_1"]
local mem1_btn2 = registry["legion_mg_member_row_1_btn_2"]
local mem1_btn3 = registry["legion_mg_member_row_1_btn_3"]
local mem1_btn4 = registry["legion_mg_member_row_1_btn_4"]
check("leader member button 1 hidden", mem1_btn1 ~= nil and mem1_btn1.visible == false)
check("leader member button 2 locate icon", mem1_btn2 ~= nil and mem1_btn2.text == "" and mem1_btn2.visible == true)
check("leader member locate image", registry["legion_mg_member_row_1_btn_ic_2"] ~= nil and registry["legion_mg_member_row_1_btn_ic_2"].image == "ui/skins/default/icon_pin.png")
check("leader member button 3 remove", mem1_btn3 ~= nil and mem1_btn3.text == "移出" and mem1_btn3.visible == true, mem1_btn3 and mem1_btn3.text)
check("leader member button 4 dropdown icon", mem1_btn4 ~= nil and mem1_btn4.text == "" and mem1_btn4.visible == true)
check("leader member dropdown image", registry["legion_mg_member_row_1_btn_ic_4"] ~= nil and registry["legion_mg_member_row_1_btn_ic_4"].image == "ui/skins/default/legion_manager_dropdown.png")
local mem2_btn1 = registry["legion_mg_member_row_2_btn_1"]
local mem2_btn2 = registry["legion_mg_member_row_2_btn_2"]
local mem2_btn3 = registry["legion_mg_member_row_2_btn_3"]
local mem2_btn4 = registry["legion_mg_member_row_2_btn_4"]
check("escort member button 1 setleader", mem2_btn1 ~= nil and mem2_btn1.text == "设帅" and mem2_btn1.visible == true)
check("escort member button 2 locate icon", mem2_btn2 ~= nil and mem2_btn2.text == "" and mem2_btn2.visible == true)
check("escort member button 3 remove", mem2_btn3 ~= nil and mem2_btn3.text == "移出")
check("escort member button 4 dropdown icon", mem2_btn4 ~= nil and mem2_btn4.text == "" and mem2_btn4.visible == true)
check("hp label rendered", registry["legion_mg_member_row_1_lbl_hp"] ~= nil and registry["legion_mg_member_row_1_lbl_hp"].text == "HP", registry["legion_mg_member_row_1_lbl_hp"] and registry["legion_mg_member_row_1_lbl_hp"].text)
check("move label rendered", registry["legion_mg_member_row_1_lbl_move"] ~= nil and registry["legion_mg_member_row_1_lbl_move"].text == "行动力", registry["legion_mg_member_row_1_lbl_move"] and registry["legion_mg_member_row_1_lbl_move"].text)
check("hp bar text rendered", registry["legion_mg_member_row_1_bar_hp_text"] ~= nil and registry["legion_mg_member_row_1_bar_hp_text"].text == "80%", registry["legion_mg_member_row_1_bar_hp_text"] and registry["legion_mg_member_row_1_bar_hp_text"].text)
check("ap bar text rendered", registry["legion_mg_member_row_1_bar_ap_text"] ~= nil and registry["legion_mg_member_row_1_bar_ap_text"].text == "80%", registry["legion_mg_member_row_1_bar_ap_text"] and registry["legion_mg_member_row_1_bar_ap_text"].text)
check("hp bar fill width proportional", registry["legion_mg_member_row_1_bar_hp_fill"] ~= nil and registry["legion_mg_member_row_1_bar_hp_fill"].w == 99, registry["legion_mg_member_row_1_bar_hp_fill"] and registry["legion_mg_member_row_1_bar_hp_fill"].w)
check("hp bar fill full height", registry["legion_mg_member_row_1_bar_hp_fill"] ~= nil and registry["legion_mg_member_row_1_bar_hp_fill"].h == 16, registry["legion_mg_member_row_1_bar_hp_fill"] and registry["legion_mg_member_row_1_bar_hp_fill"].h)
check("units capacity text rendered", registry["legion_mg_member_row_1_lbl_units"] ~= nil and registry["legion_mg_member_row_1_lbl_units"].text == "10/20 队", registry["legion_mg_member_row_1_lbl_units"] and registry["legion_mg_member_row_1_lbl_units"].text)
check("upkeep coin icon visible", registry["legion_mg_member_row_1_ic_upkeep"] ~= nil and registry["legion_mg_member_row_1_ic_upkeep"].visible == true)
check("upkeep label rendered", registry["legion_mg_member_row_1_lbl_upkeep"] ~= nil and registry["legion_mg_member_row_1_lbl_upkeep"].text == "维护费 300", registry["legion_mg_member_row_1_lbl_upkeep"] and registry["legion_mg_member_row_1_lbl_upkeep"].text)
check("hp above move", registry["legion_mg_member_row_1_lbl_hp"] ~= nil and registry["legion_mg_member_row_1_lbl_move"] ~= nil and registry["legion_mg_member_row_1_lbl_hp"].y < registry["legion_mg_member_row_1_lbl_move"].y)

-- 成员卡片更多操作下拉列（点击按钮展开）
click("legion_mg_member_row_2_btn_4")
check("member more menu visible on click", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("member more menu title", registry["legion_mg_menu_title"].text == "更多操作", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("member more menu opens upward", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_member_row_2_btn_4"] ~= nil and registry["legion_mg_menu_panel"].y < registry["legion_mg_member_row_2_btn_4"].y)
check("member more item 1 recruit", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "招募部队", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_item_1")
check("native recruit selects char", #native_calls.selects == 1 and native_calls.selects[1].class == "CcoCampaignCharacter" and native_calls.selects[1].cqi == 1102 and native_calls.selects[1].command == "Select(false)")
check("native recruit button clicked", native_calls.recruit_clicks == 1)
check("panel closed after open recruit", registry["legion_mg_panel"] == nil or registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("panel reopened after recruit", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)
click("legion_mg_member_row_2_btn_4")
check("member more item 2 elite", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "精英招募", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
click("legion_mg_menu_item_2")
check("native elite selects char", #native_calls.selects == 2 and native_calls.selects[2].cqi == 1102)
check("native elite button clicked", native_calls.elite_clicks == 1)
click("legion_mg_entry")
check("panel reopened after elite recruit", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)

-- 精英招募按钮被原版隐藏时：不点击、保持面板并给出状态提示
native_button_visible.button_renown = false
click("legion_mg_member_row_2_btn_4")
click("legion_mg_menu_item_2")
check("hidden elite still selects char", #native_calls.selects == 3 and native_calls.selects[3].cqi == 1102)
check("hidden elite not clicked", native_calls.elite_clicks == 1)
check("panel kept open when elite hidden", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)
check("hidden elite status shown", registry["legion_mg_status_label"] ~= nil and registry["legion_mg_status_label"].text == "当前没有可招募的精英部队", registry["legion_mg_status_label"] and registry["legion_mg_status_label"].text)
native_button_visible.button_renown = true

-- 军队模板：更多操作中的保存模板 / 模板招募 / 删除模板
click("legion_mg_member_row_2_btn_4")
check("member more item 3 save template", registry["legion_mg_menu_item_3"] ~= nil and registry["legion_mg_menu_item_3"].text == "保存模板", registry["legion_mg_menu_item_3"] and registry["legion_mg_menu_item_3"].text)
check("member more item 4 template recruit", registry["legion_mg_menu_item_4"] ~= nil and registry["legion_mg_menu_item_4"].text == "模板招募", registry["legion_mg_menu_item_4"] and registry["legion_mg_menu_item_4"].text)
check("member more no separate delete item", registry["legion_mg_menu_item_5"] == nil or registry["legion_mg_menu_item_5"].visible == false)
click("legion_mg_menu_item_3")
check("save template dialog visible", registry["legion_mg_dialog_panel"] ~= nil and registry["legion_mg_dialog_panel"].visible == true)
check("save template dialog title", registry["legion_mg_dialog_title"] ~= nil and registry["legion_mg_dialog_title"].text == "保存军队模板")
check("save template default name", registry["legion_mg_dialog_input"] ~= nil and registry["legion_mg_dialog_input"].text == "路德维希 模板 #1", registry["legion_mg_dialog_input"] and registry["legion_mg_dialog_input"].text)
registry["legion_mg_dialog_input"].text = "模板A"
click("legion_mg_dialog_ok")
check("save template stored in state", #state.list_templates("empire") == 1 and state.list_templates("empire")[1].name == "模板A", #state.list_templates("empire"))
check("save template stored total", state.list_templates("empire")[1] ~= nil and state.list_templates("empire")[1].total == 5)
check("save template status", registry["legion_mg_status_label"].text == "已保存模板「模板A」（5 队）", registry["legion_mg_status_label"].text)
check("save template dialog closed", registry["legion_mg_dialog_panel"].visible == false)

click("legion_mg_member_row_2_btn_4")
click("legion_mg_menu_item_4")
check("template pick menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("template pick menu title", registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("template pick first item", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "模板A（5 队）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("template pick tooltip summary", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].tooltip == "剑士 x3\n弓箭手 x2", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].tooltip)
click("legion_mg_menu_item_1")
check("template apply called", #template_calls.apply == 1)
check("template apply tpl name", template_calls.apply[1] ~= nil and template_calls.apply[1].tpl.name == "模板A")
check("template apply army mf", template_calls.apply[1] ~= nil and template_calls.apply[1].army.mf_cqi == 102)
check("template apply char_cqi passed", template_calls.apply[1] ~= nil and template_calls.apply[1].char_cqi == 1102, template_calls.apply[1] and template_calls.apply[1].char_cqi)
check("panel closed before template apply", registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("panel reopened after template apply", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)

click("legion_mg_member_row_2_btn_4")
click("legion_mg_menu_item_4")
check("template pick again title", registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("template pick has delete button", registry["legion_mg_menu_del_1"] ~= nil and registry["legion_mg_menu_del_1"].visible == true and registry["legion_mg_menu_del_1"].text == "删除", registry["legion_mg_menu_del_1"] and registry["legion_mg_menu_del_1"].text)
click("legion_mg_menu_del_1")
check("template deleted from state in pick menu", #state.list_templates("empire") == 0)
check("template delete keeps previous status", registry["legion_mg_status_label"].text == "mock template recruiting", registry["legion_mg_status_label"].text)
check("template pick refreshed empty", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "当前种族暂无已保存模板", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)


-- 定位：成员第 2 个按钮为查看位置，不弹指令菜单
local menu_before = registry["legion_mg_menu_panel"]
local scroll_before = #scroll_calls
click("legion_mg_member_row_2_btn_2")
check("member locate scrolls camera", #scroll_calls == scroll_before + 1)
check("member locate duration", scroll_calls[#scroll_calls].duration == 0.5)
check("member locate uses live d,b,h", scroll_calls[#scroll_calls].pos[3] == 3.5 and scroll_calls[#scroll_calls].pos[4] == 0.5 and scroll_calls[#scroll_calls].pos[5] == 9)
check("member locate opens no directive menu", menu_before == nil or registry["legion_mg_menu_panel"].visible == false)

-- 军团指令菜单：4 项（驻守行省 / 攻击敌军 / 攻占行省 / 跟随主帅（默认））
click("legion_mg_legion_row_1_btn_1")
check("legion menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("legion menu title", registry["legion_mg_menu_title"].text == "军团指令")
check("legion menu item 1 garrison", registry["legion_mg_menu_item_1"].text == "驻守行省...", registry["legion_mg_menu_item_1"].text)
check("legion menu item 2 attack enemy", registry["legion_mg_menu_item_2"].text == "攻击敌军...", registry["legion_mg_menu_item_2"].text)
check("legion menu item 3 conquer province", registry["legion_mg_menu_item_3"].text == "攻占行省...", registry["legion_mg_menu_item_3"].text)
check("legion menu item 4 follow default", registry["legion_mg_menu_item_4"].text == "跟随主帅（默认）", registry["legion_mg_menu_item_4"].text)
check("legion menu item 4 tip updated", registry["legion_mg_menu_item_4"].tooltip == "清除作战目标，团内副队默认跟随主帅", registry["legion_mg_menu_item_4"].tooltip)
check("legion menu has exactly 4 items", registry["legion_mg_menu_item_5"] == nil or registry["legion_mg_menu_item_5"].visible == false)

-- 跟随主帅（默认）
click("legion_mg_menu_item_4")
check("follow legion dispatched", last_order_call() ~= nil and last_order_call().name == "order_follow_legion" and last_order_call().legion_id == legion_id, last_order_call() and last_order_call().name)
check("follow legion status", registry["legion_mg_status_label"].text == "已设为跟随主帅", registry["legion_mg_status_label"].text)
check("menu closed after follow", registry["legion_mg_menu_panel"].visible == false)
check("state directive none after follow", state.get_legion(legion_id).directive.mode == "none")

-- 跟随主帅（默认）在 orders 缺失接口时回退 set_idle_legion
local saved_follow = mock_orders.order_follow_legion
mock_orders.order_follow_legion = nil
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_4")
check("follow fallback status idle", registry["legion_mg_status_label"].text == "已清空指令", registry["legion_mg_status_label"].text)
check("follow fallback directive none", state.get_legion(legion_id).directive.mode == "none")
mock_orders.order_follow_legion = saved_follow

-- 停止按钮：仅在指令队列忙碌时可见
check("stop hidden when idle", registry["legion_mg_stop_btn"] ~= nil and registry["legion_mg_stop_btn"].visible == false)
mock_orders.busy = true
click("legion_mg_refresh_btn")
check("stop visible when busy", registry["legion_mg_stop_btn"].visible == true)
click("legion_mg_stop_btn")
check("cancel queue called", last_order_call() ~= nil and last_order_call().name == "cancel_queue")
check("stop status", registry["legion_mg_status_label"].text == "已停止当前指令队列。")
check("stop hidden after cancel", registry["legion_mg_stop_btn"].visible == false)

-- 指令失败文案（orders 返回 msg_key）
mock_orders.follow_fail = true
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_4")
check("follow failure localized", last_order_call() ~= nil and last_order_call().name == "order_follow_legion")
check("order failure message localized", registry["legion_mg_status_label"].text == "该军队不在军团中", registry["legion_mg_status_label"].text)
mock_orders.follow_fail = false

-- 重命名
click("legion_mg_legion_row_1_btn_2")
check("rename dialog visible", registry["legion_mg_dialog_panel"].visible == true)
check("rename initial text", registry["legion_mg_dialog_input"].text == "第一军团")
registry["legion_mg_dialog_input"].text = "帝国第一军团"
click("legion_mg_dialog_ok")
check("rename applied", state.get_legion(legion_id).name == "帝国第一军团")
check("rename status", registry["legion_mg_status_label"].text == "已重命名军团为：帝国第一军团")

-- 军团指令：驻守行省选择
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_1")
check("province menu title", registry["legion_mg_menu_title"].text == "选择驻守行省")
check("province item 1", registry["legion_mg_menu_item_1"].text == "瑞克领", registry["legion_mg_menu_item_1"].text)
check("province item 2", registry["legion_mg_menu_item_2"].text == "斯蒂尔兰", registry["legion_mg_menu_item_2"].text)
click("legion_mg_menu_item_2")
check("garrison order dispatched", last_order_call() ~= nil and last_order_call().name == "order_garrison_legion" and last_order_call().legion_id == legion_id and last_order_call().province_key == "stirland", last_order_call() and last_order_call().name)
check("garrison status", registry["legion_mg_status_label"].text == "已下达驻守：斯蒂尔兰")

-- 军团任务状态展示（驻守 / 攻击 / 攻占）
state.set_legion_directive(legion_id, { mode = "garrison", province_key = "stirland" })
check("legion status shows garrison", registry["legion_mg_legion_row_1_status"].text == "驻守：斯蒂尔兰", registry["legion_mg_legion_row_1_status"].text)
check("member status shows garrison", registry["legion_mg_member_row_2_status"].text == "[驻守：斯蒂尔兰]", registry["legion_mg_member_row_2_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "force", target_id = 901 })
check("legion status shows attack", registry["legion_mg_legion_row_1_status"].text == "攻击敌军", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "conquer", province_key = "sylvan" })
check("legion status shows conquer", registry["legion_mg_legion_row_1_status"].text == "攻占：希尔瓦尼亚", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "none" })
check("legion status back to follow", registry["legion_mg_legion_row_1_status"].text == "跟随主帅", registry["legion_mg_legion_row_1_status"].text)

-- 军团指令：攻击敌军目标选择
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_2")
check("enemy force menu title", registry["legion_mg_menu_title"].text == "选择敌军（当前与相邻行省）")
check("enemy force item text", registry["legion_mg_menu_item_1"].text == "[敌军] 曼弗雷德 (12队) - 席尔瓦尼亚", registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_item_1")
check("attack enemy dispatched", last_order_call() ~= nil and last_order_call().name == "order_attack_legion" and last_order_call().legion_id == legion_id and last_order_call().target.kind == "force" and last_order_call().target.id == 901, last_order_call() and last_order_call().name)
check("attack enemy status", registry["legion_mg_status_label"].text == "已下达集结攻击敌军：[敌军] 曼弗雷德 (12队) - 席尔瓦尼亚", registry["legion_mg_status_label"].text)

-- 军团指令：攻占行省选择
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_3")
check("conquer province menu title", registry["legion_mg_menu_title"].text == "选择攻占行省（当前与相邻行省）")
check("conquer province item text", registry["legion_mg_menu_item_1"].text == "希尔瓦尼亚（2 座敌城）", registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_item_1")
check("conquer province dispatched", last_order_call() ~= nil and last_order_call().name == "order_conquer_legion" and last_order_call().legion_id == legion_id and last_order_call().province_key == "sylvan", last_order_call() and last_order_call().name)
check("conquer province status", registry["legion_mg_status_label"].text == "已下达攻占行省：希尔瓦尼亚", registry["legion_mg_status_label"].text)

-- 行省菜单分页（10 个行省，每页 8 项）
local many_provinces = {}
for i = 1, 10 do
  many_provinces[i] = { province_key = "prov" .. i, province_name = "行省" .. i, region_count = i }
end
mock_orders.provinces = many_provinces
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_1")
check("province page 1 shows 8th", registry["legion_mg_menu_item_8"] ~= nil and registry["legion_mg_menu_item_8"].visible == true)
check("province page 1 shows 1st", registry["legion_mg_menu_item_1"].text == "行省1")
check("province pager visible", registry["legion_mg_menu_page"] ~= nil and registry["legion_mg_menu_page"].visible == true)
check("province pager label 1/2", registry["legion_mg_menu_page"].text == "1 / 2")
click("legion_mg_menu_next")
check("province page 2 shows 9th", registry["legion_mg_menu_item_1"].text == "行省9")
check("province page 2 shows 10th", registry["legion_mg_menu_item_2"].text == "行省10")
check("province page 2 hides 3rd slot", registry["legion_mg_menu_item_3"].visible == false)
check("province pager label 2/2", registry["legion_mg_menu_page"].text == "2 / 2")
click("legion_mg_menu_next")
check("province pager clamps at last", registry["legion_mg_menu_page"].text == "2 / 2")
click("legion_mg_menu_prev")
check("province pager back to 1/2", registry["legion_mg_menu_page"].text == "1 / 2")
click("legion_mg_menu_close")
check("menu closed by close button", registry["legion_mg_menu_panel"].visible == false)

-- 空列表禁用提示
mock_orders.provinces = {}
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_1")
check("no province hint", registry["legion_mg_menu_item_1"].text == "当前与相邻行省内暂无己方行省", registry["legion_mg_menu_item_1"].text)
check("no province disabled", registry["legion_mg_menu_item_1"].disabled == true)
click("legion_mg_menu_close")
mock_orders.enemy_forces = {}
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_2")
check("no enemy force hint", registry["legion_mg_menu_item_1"].text == "当前与相邻行省视野内无已开战敌军", registry["legion_mg_menu_item_1"].text)
check("no enemy force disabled", registry["legion_mg_menu_item_1"].disabled == true)
click("legion_mg_menu_close")
mock_orders.enemy_provinces = {}
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_3")
check("no enemy province hint", registry["legion_mg_menu_item_1"].text == "当前与相邻行省内无可攻占敌方行省", registry["legion_mg_menu_item_1"].text)
check("no enemy province disabled", registry["legion_mg_menu_item_1"].disabled == true)
click("legion_mg_menu_close")
mock_orders.provinces = default_provinces
mock_orders.enemy_forces = default_enemy_forces
mock_orders.enemy_provinces = default_enemy_provinces

-- 散列军队加入军团
check("unassigned row title now 201", registry["legion_mg_unassigned_row_1_title"] ~= nil and registry["legion_mg_unassigned_row_1_title"].text:match("散列将军") ~= nil, registry["legion_mg_unassigned_row_1_title"] and registry["legion_mg_unassigned_row_1_title"].text)
check("remaining unassigned status hidden", registry["legion_mg_unassigned_row_1_status"].visible == false)
click("legion_mg_unassigned_row_1_btn_1")
check("join menu visible", registry["legion_mg_menu_panel"].visible == true)
check("join menu title", registry["legion_mg_menu_title"].text == "加入军团")
check("join menu item legion name", registry["legion_mg_menu_item_1"].text == "帝国第一军团")
click("legion_mg_menu_item_1")
check("force joined", state.get_legion_by_mf(201) == legion_id)
check("joined expanded", registry["legion_mg_member_row_3"] ~= nil and registry["legion_mg_member_row_3"].visible == true)
check("joined member status follow", registry["legion_mg_member_row_3_status"].text == "[跟随主帅]", registry["legion_mg_member_row_3_status"].text)
check("joined member button 1 setleader", registry["legion_mg_member_row_3_btn_1"].text == "设帅" and registry["legion_mg_member_row_3_btn_1"].visible == true)
check("joined member button 2 locate icon", registry["legion_mg_member_row_3_btn_2"].text == "" and registry["legion_mg_member_row_3_btn_2"].visible == true)
check("joined member button 3 remove", registry["legion_mg_member_row_3_btn_3"].text == "移出")
check("joined member button 4 dropdown icon", registry["legion_mg_member_row_3_btn_4"].text == "" and registry["legion_mg_member_row_3_btn_4"].visible == true)
check("unassigned rows hidden after join", registry["legion_mg_unassigned_row_1"].visible == false)

-- 移出成员联动 cancel_legion
click("legion_mg_member_row_3_btn_3")
check("remove member cancelled legion orders", last_order_call() ~= nil and last_order_call().name == "cancel_legion" and last_order_call().legion_id == legion_id, last_order_call() and last_order_call().name)
check("member removed from state", state.get_legion_by_mf(201) == nil)
check("remove member status", registry["legion_mg_status_label"].text == "已将军队移出军团")

-- 折叠军团
click("legion_mg_legion_row_1")
check("legion collapsed", registry["legion_mg_member_row_1"] ~= nil and registry["legion_mg_member_row_1"].visible == false)

-- on_orders_status 状态栏展示
ui.on_orders_status("orders_post_battle_follow")
check("post battle follow status shown", registry["legion_mg_status_label"].text == "战斗结束，军团已转为跟随主帅", registry["legion_mg_status_label"].text)
ui.on_orders_status("orders_unknown_untranslated")
check("unknown status keeps previous text", registry["legion_mg_status_label"].text == "战斗结束，军团已转为跟随主帅", registry["legion_mg_status_label"].text)

-- 删除军团联动 cancel_legion
click("legion_mg_legion_row_1_btn_3")
check("delete legion cancelled orders", last_order_call() ~= nil and last_order_call().name == "cancel_legion" and last_order_call().legion_id == legion_id, last_order_call() and last_order_call().name)
check("legion deleted", #state.get_all_legions() == 0)
check("delete legion status", registry["legion_mg_status_label"].text == "已删除军团：帝国第一军团", registry["legion_mg_status_label"].text)
check("unassigned rows restored", registry["legion_mg_unassigned_row_1"] ~= nil and registry["legion_mg_unassigned_row_1"].visible == true)
check("restored unassigned status hidden", registry["legion_mg_unassigned_row_1_status"].visible == false)

-- 关闭面板
click("legion_mg_close_btn")
check("panel hidden", registry["legion_mg_panel"].visible == false)
check("entry active", registry["legion_mg_entry"].state == "active")

-- 打开面板实时同步：面板关闭期间修改 AP / 新增散列军队，重新打开立即反映
forces[1].ap_percent = 55
forces[#forces + 1] = mk_force(301, "新来将军", 5, 400, 120, 70, "stirland")
hud.visible = false
press_shortcut("f")
check("hud hidden F keeps panel closed", registry["legion_mg_panel"].visible == false)
hud.visible = true
press_shortcut("f")
check("hud visible F opens panel", registry["legion_mg_panel"].visible == true)
check("unassigned row 1 AP refreshed on F open", registry["legion_mg_unassigned_row_1_lbl_move"] ~= nil
  and registry["legion_mg_unassigned_row_1_lbl_move"].text == "行动力 55%",
  registry["legion_mg_unassigned_row_1_lbl_move"] and registry["legion_mg_unassigned_row_1_lbl_move"].text)
check("new unassigned force row rendered", registry["legion_mg_unassigned_row_4_title"] ~= nil
  and registry["legion_mg_unassigned_row_4_title"].text:match("新来将军") ~= nil,
  registry["legion_mg_unassigned_row_4_title"] and registry["legion_mg_unassigned_row_4_title"].text)
click("legion_mg_close_btn")
forces[1].ap_percent = 45
click("legion_mg_entry")
check("entry open refreshes AP", registry["legion_mg_panel"].visible == true
  and registry["legion_mg_unassigned_row_1_lbl_move"] ~= nil
  and registry["legion_mg_unassigned_row_1_lbl_move"].text == "行动力 45%",
  registry["legion_mg_unassigned_row_1_lbl_move"] and registry["legion_mg_unassigned_row_1_lbl_move"].text)

-- 设帅联动 cancel_legion
click("legion_mg_new_btn")
registry["legion_mg_dialog_input"].text = "第二军团"
click("legion_mg_dialog_ok")
local legions_now = state.get_all_legions()
check("second legion created", #legions_now == 1 and legions_now[1].name == "第二军团")
local legion2_id = legions_now[1] and legions_now[1].id
state.add_member(legion2_id, 101)
state.add_member(legion2_id, 102)
click("legion_mg_member_row_2_btn_1")
check("set_leader cancelled legion orders", last_order_call() ~= nil
  and last_order_call().name == "cancel_legion" and last_order_call().legion_id == legion2_id,
  last_order_call() and last_order_call().name)
check("set_leader changed state leader", state.get_legion(legion2_id).leader_mf_cqi == 102,
  state.get_legion(legion2_id) and state.get_legion(legion2_id).leader_mf_cqi)

print(string.format("SUMMARY: %d passed, %d failed", passed, failed))
if #out_msgs > 0 then
  print("LOG: " .. table.concat(out_msgs, " | "))
end
return failed
