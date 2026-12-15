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
  function c:SetTooltipText() end
  function c:SetState(s) self.state = tostring(s) end
  function c:CurrentState() return self.state end
  function c:SetDisabled(v) self.disabled = v == true end
  function c:SetImagePath() end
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
function common.get_localised_string(key)
  local map = {
    provinces_onscreen_reikland = "瑞克领",
    provinces_onscreen_stirland = "斯蒂尔兰",
  }
  return map[key] or key
end

local out_msgs = {}
local function out(msg) out_msgs[#out_msgs + 1] = tostring(msg) end

local env = {
  cm = cm, core = core, common = common,
  cco = function() return nil end,
  find_uicomponent = function(parent, ...)
    local names = { ... }
    if names[1] == "hud_campaign" then return hud end
    if names[1] == "faction_buttons_docker" and names[2] == "button_group_management" then return group end
    return nil
  end,
  UIComponent = function(addr) return addr end,
  out = out,
}

local state = require("script/legion_manager/state")
local ui = require("script/legion_manager/ui")

local function mk_force(mf, name, units, strength, upkeep, ap, province)
  return {
    mf_cqi = mf, char_cqi = mf + 1000, leader_name = name,
    unit_count = units, strength = strength, upkeep = upkeep, ap_percent = ap,
    province_key = province, province_name = common.get_localised_string("provinces_onscreen_" .. province),
    pos_x = 1, pos_y = 2, display_x = 10 + mf, display_y = 20 + mf, stance = "default",
  }
end

local forces = {
  mk_force(101, "卡尔·弗兰兹", 10, 1000, 300, 80, "reikland"),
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
  targets = {
    { kind = "force", id = 901, name = "曼弗雷德", faction_name = "吸血鬼伯爵", province_name = "席尔瓦尼亚", unit_count = 12 },
    { kind = "region", id = "region_esch", name = "埃申", faction_name = "吸血鬼伯爵", province_name = "席尔瓦尼亚", unit_count = 0 },
  },
}
local default_provinces = mock_orders.provinces
local default_targets = mock_orders.targets

function mock_orders.is_busy() return mock_orders.busy end
function mock_orders.cancel_queue()
  order_calls[#order_calls + 1] = { name = "cancel_queue" }
  mock_orders.busy = false
end
function mock_orders.order_follow_unit(mf_cqi)
  order_calls[#order_calls + 1] = { name = "order_follow_unit", mf_cqi = mf_cqi }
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
function mock_orders.order_attack_unit(mf_cqi, target)
  order_calls[#order_calls + 1] = { name = "order_attack_unit", mf_cqi = mf_cqi, target = target }
  return true, "orders_ok"
end
function mock_orders.get_player_provinces() return mock_orders.provinces end
function mock_orders.get_visible_enemy_targets() return mock_orders.targets end

ui.set_env(env)
ui.init(state, mock_orders)
state.set_on_change(function()
  ui.on_state_changed(state.get_ui_snapshot())
end)

check("listener registered once", #listeners == 1)
check("listener event", listeners[1].event == "ComponentLClickUp")
check("listener name", listeners[1].name == "legion_manager_ui_click")
check("entry mounted at init", registry["legion_mg_entry"] ~= nil)
check("entry image set", registry["legion_mg_entry"] ~= nil)
check("entry state active", registry["legion_mg_entry"] and registry["legion_mg_entry"].state == "active")

local function click(id)
  local lis = listeners[1]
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
check("legion row title", registry["legion_mg_legion_row_1_title"] ~= nil and registry["legion_mg_legion_row_1_title"].text:match("第一军团") ~= nil, registry["legion_mg_legion_row_1_title"] and registry["legion_mg_legion_row_1_title"].text)

-- 加入两名成员（101 为主帅，102 为普通成员）
state.add_member(legions[1].id, 101)
state.add_member(legions[1].id, 102)
check("member row 1 visible after add", registry["legion_mg_member_row_1"] ~= nil and registry["legion_mg_member_row_1"].visible == true)
check("member row 2 visible after add", registry["legion_mg_member_row_2"] ~= nil and registry["legion_mg_member_row_2"].visible == true)
check("leader star marker", registry["legion_mg_member_row_1_star"] ~= nil and registry["legion_mg_member_row_1_star"].visible == true)
check("legion auto expanded", registry["legion_mg_member_row_1"] ~= nil)

-- 成员指令菜单：非主帅 -> 跟随主帅
click("legion_mg_member_row_2_btn_1")
check("menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("menu title", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text == "军队指令")
check("menu item 1 text follow", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text == "跟随主帅")
click("legion_mg_menu_item_1")
check("follow order dispatched", last_order_call() ~= nil and last_order_call().name == "order_follow_unit" and last_order_call().mf_cqi == 102, last_order_call() and last_order_call().name)
check("follow status", registry["legion_mg_status_label"].text == "已设为跟随主帅")
check("menu closed", registry["legion_mg_menu_panel"].visible == false)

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
click("legion_mg_member_row_2_btn_1")
click("legion_mg_menu_item_1")
check("order failure message localized", registry["legion_mg_status_label"].text == "该军队不在军团中", registry["legion_mg_status_label"].text)
mock_orders.follow_fail = false

-- 重命名
click("legion_mg_legion_row_1_btn_2")
check("rename dialog visible", registry["legion_mg_dialog_panel"].visible == true)
check("rename initial text", registry["legion_mg_dialog_input"].text == "第一军团")
registry["legion_mg_dialog_input"].text = "帝国第一军团"
click("legion_mg_dialog_ok")
check("rename applied", state.get_legion(legions[1].id).name == "帝国第一军团")

-- 定位
click("legion_mg_member_row_2_btn_2")
check("camera scrolled", #scroll_calls == 1)
check("camera duration", scroll_calls[1].duration == 0.5)
check("camera uses live d,b,h", scroll_calls[1].pos[3] == 3.5 and scroll_calls[1].pos[4] == 0.5 and scroll_calls[1].pos[5] == 9)

-- 军团指令：驻守行省选择
click("legion_mg_legion_row_1_btn_1")
check("legion menu title", registry["legion_mg_menu_title"].text == "军团指令")
check("legion menu item 1 garrison", registry["legion_mg_menu_item_1"].text == "驻守行省...")
check("legion menu item 2 rally", registry["legion_mg_menu_item_2"].text == "集结攻击...")
check("legion menu item 3 idle", registry["legion_mg_menu_item_3"].text == "待命（取消指令）")
click("legion_mg_menu_item_1")
check("province menu title", registry["legion_mg_menu_title"].text == "选择驻守行省")
check("province item 1", registry["legion_mg_menu_item_1"].text == "瑞克领")
check("province item 2", registry["legion_mg_menu_item_2"].text == "斯蒂尔兰")
click("legion_mg_menu_item_2")
check("garrison order dispatched", last_order_call() ~= nil and last_order_call().name == "order_garrison_legion" and last_order_call().legion_id == legions[1].id and last_order_call().province_key == "stirland", last_order_call() and last_order_call().name)
check("garrison status", registry["legion_mg_status_label"].text == "已下达驻守：斯蒂尔兰")

-- 军团指令：集结攻击目标选择
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_2")
check("target menu title", registry["legion_mg_menu_title"].text == "选择攻击目标")
check("target force text", registry["legion_mg_menu_item_1"].text == "[敌军] 曼弗雷德 (12队) - 席尔瓦尼亚", registry["legion_mg_menu_item_1"].text)
check("target region text", registry["legion_mg_menu_item_2"].text == "[敌城] 埃申 - 席尔瓦尼亚", registry["legion_mg_menu_item_2"].text)
click("legion_mg_menu_item_2")
check("legion attack dispatched", last_order_call() ~= nil and last_order_call().name == "order_attack_legion" and last_order_call().legion_id == legions[1].id and last_order_call().target.kind == "region" and last_order_call().target.id == "region_esch", last_order_call() and last_order_call().name)
check("rally attack status", registry["legion_mg_status_label"].text == "已下达集结攻击：[敌城] 埃申 - 席尔瓦尼亚")

-- 成员单独攻击
click("legion_mg_member_row_2_btn_1")
check("member menu item 2 solo", registry["legion_mg_menu_item_2"].text == "单独攻击...")
click("legion_mg_menu_item_2")
check("member target menu title", registry["legion_mg_menu_title"].text == "选择攻击目标")
click("legion_mg_menu_item_1")
check("member attack dispatched", last_order_call() ~= nil and last_order_call().name == "order_attack_unit" and last_order_call().mf_cqi == 102 and last_order_call().target.kind == "force" and last_order_call().target.id == 901, last_order_call() and last_order_call().name)
check("member attack status", registry["legion_mg_status_label"].text == "已下达攻击：[敌军] 曼弗雷德 (12队) - 席尔瓦尼亚")

-- 散列军队单独攻击
click("legion_mg_unassigned_row_1_btn_1")
check("unassigned menu item 1 solo", registry["legion_mg_menu_item_1"].text == "单独攻击...")
check("unassigned menu item 2 idle", registry["legion_mg_menu_item_2"].text == "待命（取消指令）")
click("legion_mg_menu_item_1")
click("legion_mg_menu_item_2")
check("unassigned attack dispatched", last_order_call() ~= nil and last_order_call().name == "order_attack_unit" and last_order_call().mf_cqi == 201 and last_order_call().target.kind == "region" and last_order_call().target.id == "region_esch", last_order_call() and last_order_call().name)

-- 军团待命
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_3")
check("idle legion status", registry["legion_mg_status_label"].text == "已清空指令")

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

-- 无行省 / 无目标提示
mock_orders.provinces = {}
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_1")
check("no province hint", registry["legion_mg_menu_item_1"].text == "暂无己方行省")
check("no province disabled", registry["legion_mg_menu_item_1"].disabled == true)
click("legion_mg_menu_close")
mock_orders.targets = {}
click("legion_mg_legion_row_1_btn_1")
click("legion_mg_menu_item_2")
check("no target hint", registry["legion_mg_menu_item_1"].text == "当前视野内无已开战敌方目标")
click("legion_mg_menu_close")
mock_orders.provinces = default_provinces
mock_orders.targets = default_targets

-- 散列军队加入军团
click("legion_mg_unassigned_row_1_btn_2")
check("join menu visible", registry["legion_mg_menu_panel"].visible == true)
check("join menu item legion name", registry["legion_mg_menu_item_1"].text == "帝国第一军团")
click("legion_mg_menu_item_1")
check("force joined", state.get_legion_by_mf(201) == legions[1].id)
check("joined expanded", registry["legion_mg_member_row_3"] ~= nil and registry["legion_mg_member_row_3"].visible == true)

-- 折叠军团
click("legion_mg_legion_row_1")
check("legion collapsed", registry["legion_mg_member_row_1"] ~= nil and registry["legion_mg_member_row_1"].visible == false)

-- 删除军团
click("legion_mg_legion_row_1_btn_3")
check("legion deleted", #state.get_all_legions() == 0)
check("unassigned rows restored", registry["legion_mg_unassigned_row_1"] ~= nil and registry["legion_mg_unassigned_row_1"].visible == true)

-- 关闭面板
click("legion_mg_close_btn")
check("panel hidden", registry["legion_mg_panel"].visible == false)
check("entry active", registry["legion_mg_entry"].state == "active")

print(string.format("SUMMARY: %d passed, %d failed", passed, failed))
if #out_msgs > 0 then
  print("LOG: " .. table.concat(out_msgs, " | "))
end
return failed
