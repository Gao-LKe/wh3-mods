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

local function rect_overlap(a, b)
  if a == nil or b == nil then
    return false
  end
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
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
  function c:Layout()
    if self.id == "list_box" and type(self.adopted) == "table" then
      local seen = {}
      local ordered = {}
      for i = #self.adopted, 1, -1 do
        local addr = self.adopted[i]
        if not seen[addr] then
          seen[addr] = true
          ordered[#ordered + 1] = addr
        end
      end
      local total = 0
      for i = #ordered, 1, -1 do
        local child = registry[ordered[i]]
        if child ~= nil and child.visible then
          child.x = self.x
          child.y = self.y + total
          total = total + (tonumber(child.h) or 0)
        end
      end
      if total > 0 then
        self.h = total
      end
    end
  end
  function c:SetInteractive() end
  function c:Destroy() end
  c.children = {}
  c.adopted = {}
  function c:Find(name) return self.children[name] end
  function c:Address() return self.id end
  function c:Adopt(addr) self.adopted[#self.adopted + 1] = addr end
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
    if template == "ui/legion_manager/scroll_list.twui.xml" then
      local clip = make_comp("list_clip", "", c)
      local box = make_comp("list_box", "", clip)
      local vs = make_comp("vslider", "", c)
      c.children["list_clip"] = clip
      clip.children["list_box"] = box
      c.children["vslider"] = vs
      registry[id .. "_list_clip"] = clip
      registry[id .. "_list_box"] = box
      registry[id .. "_vslider"] = vs
    end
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

local kill_calls = {}
local disband_should_fail = false
local forces = {}

local cm = {}
function cm:get_local_faction_name() return "empire" end
function cm:get_military_force_by_cqi(cqi)
  local id = tonumber(cqi)
  if id == 901 then
    return {
      general_character = function()
        return {
          get_forename = function() return "names_fore_901" end,
          get_surname = function() return "names_sur_901" end,
        }
      end,
    }
  end
  if id == 998 then
    error("mock force lookup error")
  end
  for i = 1, #forces do
    local f = forces[i]
    if f.mf_cqi == id then
      local count = math.max(0, tonumber(f.unit_count) or 0)
      return {
        unit_list = function()
          local items = {}
          for j = 1, count do
            items[j] = {
              unit_key = function() return "wh3_test_unit_" .. tostring(id) .. "_" .. tostring(j) end,
              command_queue_index = function() return 70000 + id * 100 + j end,
              cqi = function() return 70000 + id * 100 + j end,
            }
          end
          return {
            num_items = function() return #items end,
            item_at = function(_, idx) return items[idx + 1] end,
            item = function(_, idx) return items[idx + 1] end,
          }
        end,
      }
    end
  end
  return nil
end
local pending_battle = false
function cm:is_pending_battle_active()
  return pending_battle == true
end
function cm:kill_character(cqi, destroy, silent)
  kill_calls[#kill_calls + 1] = { cqi = cqi, destroy = destroy, silent = silent }
  if disband_should_fail then
    return false
  end
  for i = 1, #forces do
    if forces[i].char_cqi == cqi then
      table.remove(forces, i)
      break
    end
  end
  return true
end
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
    names_fore_901 = "曼弗雷德",
    names_sur_901 = "冯·卡斯坦因",
    region_onscreen_test_region = "测试地区",
    regions_onscreen_alt_region = "备用地区",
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

forces = {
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

local template_calls = { apply = {}, cancel = 0 }
local mock_templates = {}
function mock_templates.cancel()
  template_calls.cancel = template_calls.cancel + 1
end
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

local function check_card_aligned(label, pa, pb, same_indent)
  local ra = registry["legion_mg_" .. pa]
  local rb = registry["legion_mg_" .. pb]
  if same_indent ~= false then
    check(label .. " row geometry", ra ~= nil and rb ~= nil and ra.x == rb.x and ra.w == rb.w and ra.h == rb.h,
      ra and rb and (tostring(ra.x) .. "," .. tostring(ra.w) .. "," .. tostring(ra.h) .. " vs " .. tostring(rb.x) .. "," .. tostring(rb.w) .. "," .. tostring(rb.h)))
  else
    check(label .. " row height equal", ra ~= nil and rb ~= nil and ra.h == rb.h,
      ra and rb and (tostring(ra.h) .. " vs " .. tostring(rb.h)))
  end
  -- 从第 1 根渐隐竖线往右的四列坐标在所有卡片（成员/主帅/散列）间严格垂直对齐
  local suffixes = {
    "vline_1", "ic_hp", "bar_hp_bg", "bar_hp_fill", "bar_hp_text",
    "ic_move", "bar_ap_bg", "bar_ap_fill", "bar_ap_text",
    "ic_upkeep", "lbl_upkeep_tag", "lbl_upkeep",
    "vline_l", "unit_tray", "vline_r", "btn_2", "btn_4", "btn_5",
  }
  for i = 1, #suffixes do
    local ca = registry["legion_mg_" .. pa .. "_" .. suffixes[i]]
    local cb = registry["legion_mg_" .. pb .. "_" .. suffixes[i]]
    local suf = suffixes[i]
    local width_ok = (suf == "bar_hp_fill" or suf == "bar_ap_fill") or (ca ~= nil and cb ~= nil and ca.w == cb.w)
    check(label .. " aligned " .. suf, ca ~= nil and cb ~= nil and ra ~= nil and rb ~= nil
      and ca.x == cb.x and width_ok and ca.h == cb.h and (ca.y - ra.y) == (cb.y - rb.y),
      ca and cb and ra and rb and (tostring(ca.x) .. "," .. tostring(ca.y - ra.y) .. "," .. tostring(ca.w) .. "," .. tostring(ca.h)
        .. " vs " .. tostring(cb.x) .. "," .. tostring(cb.y - rb.y) .. "," .. tostring(cb.w) .. "," .. tostring(cb.h)))
  end
end

click("legion_mg_entry")
check("panel created", registry["legion_mg_panel"] ~= nil)
check("panel visible", registry["legion_mg_panel"] and registry["legion_mg_panel"].visible == true)
check("panel width expanded for vslider", registry["legion_mg_panel"].w == 1020, registry["legion_mg_panel"].w)
check("scroll list created and visible", registry["legion_mg_scroll_list"] ~= nil and registry["legion_mg_scroll_list"].visible == true)
check("list_box created inside scroll_list", registry["legion_mg_scroll_list_list_box"] ~= nil and registry["legion_mg_scroll_list_list_box"].visible == true)
check("footer pagination hidden in scroll mode", registry["legion_mg_prev_btn"].visible == false
  and registry["legion_mg_page_label"].visible == false
  and registry["legion_mg_next_btn"].visible == false)
check("entry selected", registry["legion_mg_entry"].state == "selected")
check("header summary shows total armies and upkeep", registry["legion_mg_header_summary"] ~= nil
  and registry["legion_mg_header_summary"].visible == true
  and registry["legion_mg_header_summary"].text:match("共 3 支军队") ~= nil,
  registry["legion_mg_header_summary"] and registry["legion_mg_header_summary"].text)
check("new button uses header icon template", registry["legion_mg_new_btn"] ~= nil and registry["legion_mg_new_btn"].template == "ui/legion_manager/header_icon_btn.twui.xml", registry["legion_mg_new_btn"] and registry["legion_mg_new_btn"].template)
check("new button icon-only no text", registry["legion_mg_new_btn"].text == "" and registry["legion_mg_new_btn"].tooltip == "新建军团", registry["legion_mg_new_btn"].text)
check("new button icon image", registry["legion_mg_new_btn_icon"] ~= nil and registry["legion_mg_new_btn_icon"].image == "ui/skins/default/legion_manager_new_legion.png", registry["legion_mg_new_btn_icon"] and registry["legion_mg_new_btn_icon"].image)
check("new button icon visible inside button", registry["legion_mg_new_btn_icon"] ~= nil and registry["legion_mg_new_btn_icon"].visible == true)
check("refresh button uses header icon template", registry["legion_mg_refresh_btn"] ~= nil and registry["legion_mg_refresh_btn"].template == "ui/legion_manager/header_icon_btn.twui.xml", registry["legion_mg_refresh_btn"] and registry["legion_mg_refresh_btn"].template)
check("refresh button icon-only no text", registry["legion_mg_refresh_btn"].text == "" and registry["legion_mg_refresh_btn"].tooltip == "从引擎刷新军团与军队数据", registry["legion_mg_refresh_btn"].text)
check("refresh button icon image", registry["legion_mg_refresh_btn_icon"] ~= nil and registry["legion_mg_refresh_btn_icon"].image == "ui/skins/default/legion_manager_refresh.png", registry["legion_mg_refresh_btn_icon"] and registry["legion_mg_refresh_btn_icon"].image)
check("close button uses close icon template", registry["legion_mg_close_btn"] ~= nil and registry["legion_mg_close_btn"].template == "ui/legion_manager/close_icon_btn.twui.xml" and registry["legion_mg_close_btn_icon"] ~= nil and registry["legion_mg_close_btn_icon"].image == "ui/skins/default/legion_manager_close.png")
check("unassigned row 1 visible", registry["legion_mg_unassigned_row_1"] ~= nil and registry["legion_mg_unassigned_row_1"].visible == true)
check("unassigned row title has leader", registry["legion_mg_unassigned_row_1_title"] ~= nil and registry["legion_mg_unassigned_row_1_title"].text:match("卡尔·弗兰兹") ~= nil, registry["legion_mg_unassigned_row_1_title"] and registry["legion_mg_unassigned_row_1_title"].text)
check("section label rendered", registry["legion_mg_section_1"] ~= nil and registry["legion_mg_section_1"].text:match("军团列表") ~= nil)
check("section count pill hidden", registry["legion_mg_section_1_count"] == nil or registry["legion_mg_section_1_count"].visible == false)
check("unassigned section count pill hidden", registry["legion_mg_section_2_count"] == nil or registry["legion_mg_section_2_count"].visible == false)
-- 散列军队分组支持折叠与展开
check("unassigned section toggle visible", registry["legion_mg_section_2_toggle"] ~= nil and registry["legion_mg_section_2_toggle"].visible == true)
check("unassigned section chevron down when expanded", registry["legion_mg_section_2_diamond"] ~= nil and registry["legion_mg_section_2_diamond"].image == "ui/skins/default/legion_manager_chevron_down.png")
click("legion_mg_section_2_toggle")
check("unassigned rows hidden when collapsed", registry["legion_mg_unassigned_row_1"] ~= nil and registry["legion_mg_unassigned_row_1"].visible == false)
check("unassigned section chevron right when collapsed", registry["legion_mg_section_2_diamond"] ~= nil and registry["legion_mg_section_2_diamond"].image == "ui/skins/default/legion_manager_chevron_right.png")
click("legion_mg_section_2_toggle")
check("unassigned rows restored when expanded", registry["legion_mg_unassigned_row_1"] ~= nil and registry["legion_mg_unassigned_row_1"].visible == true)
-- 点击将领头像选中角色打开底部详情栏并关闭本面板
local selects_before_portrait = #native_calls.selects
click("legion_mg_unassigned_row_1_portrait_btn")
check("portrait click selects character", #native_calls.selects == selects_before_portrait + 1
  and native_calls.selects[#native_calls.selects].class == "CcoCampaignCharacter"
  and native_calls.selects[#native_calls.selects].cqi == 1101
  and native_calls.selects[#native_calls.selects].command == "Select(false)")
check("portrait click closes panel", registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("panel reopened after portrait select", registry["legion_mg_panel"].visible == true)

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

-- 散列卡片（暗金四列布局）：右侧垂直三按钮（上准星定位 / 中齿轮管理 / 下三点更多）；点击卡片空白处不跳转
local una_row = registry["legion_mg_unassigned_row_1"]
local una_btn1 = registry["legion_mg_unassigned_row_1_btn_1"]
local una_btn2 = registry["legion_mg_unassigned_row_1_btn_2"]
local una_btn3 = registry["legion_mg_unassigned_row_1_btn_3"]
local una_btn4 = registry["legion_mg_unassigned_row_1_btn_4"]
local una_btn5 = registry["legion_mg_unassigned_row_1_btn_5"]
check("unassigned card unified height", una_row ~= nil and una_row.h == 126, una_row and una_row.h)
check("unassigned button 1 hidden placeholder", una_btn1 ~= nil and una_btn1.text == "" and una_btn1.visible == false, una_btn1 and tostring(una_btn1.visible))
check("unassigned button 2 locate transparent icon", una_btn2 ~= nil and una_btn2.text == "" and una_btn2.visible == true and una_btn2.template == "ui/legion_manager/icon_button.twui.xml" and una_btn2.tooltip == "镜头定位到该军队", una_btn2 and una_btn2.template)
check("unassigned locate image", registry["legion_mg_unassigned_row_1_btn_ic_2"] ~= nil and registry["legion_mg_unassigned_row_1_btn_ic_2"].image == "ui/skins/default/legion_manager_locate.png")
check("unassigned button 3 remove placeholder hidden", una_btn3 ~= nil and una_btn3.visible == false and una_btn3.text == "" and una_btn3.template == "ui/legion_manager/button.twui.xml", una_btn3 and tostring(una_btn3.visible))
check("unassigned button 4 more transparent icon", una_btn4 ~= nil and una_btn4.text == "" and una_btn4.visible == true and una_btn4.template == "ui/legion_manager/icon_button.twui.xml" and una_btn4.tooltip == "更多操作", una_btn4 and una_btn4.tooltip)
check("unassigned more image", registry["legion_mg_unassigned_row_1_btn_ic_4"] ~= nil and registry["legion_mg_unassigned_row_1_btn_ic_4"].image == "ui/skins/default/legion_manager_more.png", registry["legion_mg_unassigned_row_1_btn_ic_4"] and registry["legion_mg_unassigned_row_1_btn_ic_4"].image)
check("unassigned button 5 force ops transparent icon", una_btn5 ~= nil and una_btn5.text == "" and una_btn5.visible == true and una_btn5.template == "ui/legion_manager/icon_button.twui.xml" and una_btn5.tooltip == "军队管理", una_btn5 and una_btn5.tooltip)
check("unassigned force ops image", registry["legion_mg_unassigned_row_1_btn_ic_5"] ~= nil and registry["legion_mg_unassigned_row_1_btn_ic_5"].image == "ui/skins/default/legion_manager_force_ops.png", registry["legion_mg_unassigned_row_1_btn_ic_5"] and registry["legion_mg_unassigned_row_1_btn_ic_5"].image)
check("unassigned ops column vertically stacked", una_btn2 ~= nil and una_btn5 ~= nil and una_btn4 ~= nil
  and una_btn2.x == una_btn5.x and una_btn5.x == una_btn4.x
  and una_btn2.y + una_btn2.h < una_btn5.y and una_btn5.y + una_btn5.h < una_btn4.y)
check("unassigned locate clears normal buttons", not rect_overlap(una_btn2, una_btn1) and not rect_overlap(una_btn2, una_btn3) and not rect_overlap(una_btn2, una_btn4) and not rect_overlap(una_btn2, una_btn5))
check("unassigned locate clears text labels", not rect_overlap(una_btn2, registry["legion_mg_unassigned_row_1_title"]) and not rect_overlap(una_btn2, registry["legion_mg_unassigned_row_1_lbl_prov"]))
check("unassigned row 1 status hidden", registry["legion_mg_unassigned_row_1_status"] ~= nil and registry["legion_mg_unassigned_row_1_status"].visible == false)
check("unassigned province icon visible", registry["legion_mg_unassigned_row_1_ic_prov"] ~= nil and registry["legion_mg_unassigned_row_1_ic_prov"].visible == true
  and registry["legion_mg_unassigned_row_1_ic_prov"].image == "ui/skins/default/legion_manager_pin.png")
check("unassigned province text rendered", registry["legion_mg_unassigned_row_1_lbl_prov"] ~= nil and registry["legion_mg_unassigned_row_1_lbl_prov"].visible == true
  and registry["legion_mg_unassigned_row_1_lbl_prov"].text == "瑞克领", registry["legion_mg_unassigned_row_1_lbl_prov"] and registry["legion_mg_unassigned_row_1_lbl_prov"].text)
local scroll_before_card_click = #scroll_calls
click("legion_mg_unassigned_row_1")
check("clicking unassigned card body does not locate", #scroll_calls == scroll_before_card_click)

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
check("legion row title", registry["legion_mg_legion_row_1_title"] ~= nil and registry["legion_mg_legion_row_1_title"].text == "第一军团", registry["legion_mg_legion_row_1_title"] and registry["legion_mg_legion_row_1_title"].text)
check("legion row stance pill", registry["legion_mg_legion_row_1_stance_pill"] ~= nil and registry["legion_mg_legion_row_1_stance_pill"].visible == true and registry["legion_mg_legion_row_1_stance_pill"].text == "默认", registry["legion_mg_legion_row_1_stance_pill"] and registry["legion_mg_legion_row_1_stance_pill"].text)
check("empty legion status idle", registry["legion_mg_legion_row_1_status"].text == "待命", registry["legion_mg_legion_row_1_status"].text)
local leg_btn1 = registry["legion_mg_legion_row_1_btn_1"]
local leg_btn2 = registry["legion_mg_legion_row_1_btn_2"]
local leg_btn3 = registry["legion_mg_legion_row_1_btn_3"]
check("legion directive button transparent icon", leg_btn1 ~= nil and leg_btn1.text == "" and leg_btn1.template == "ui/legion_manager/icon_button.twui.xml" and leg_btn1.tooltip == "选择军团指令", leg_btn1 and leg_btn1.tooltip)
check("legion directive icon image", registry["legion_mg_legion_row_1_btn_ic_1"] ~= nil and registry["legion_mg_legion_row_1_btn_ic_1"].image == "ui/skins/default/legion_manager_command.png", registry["legion_mg_legion_row_1_btn_ic_1"] and registry["legion_mg_legion_row_1_btn_ic_1"].image)
check("legion rename button transparent icon", leg_btn2 ~= nil and leg_btn2.text == "" and leg_btn2.template == "ui/legion_manager/icon_button.twui.xml" and leg_btn2.tooltip == "重命名军团", leg_btn2 and leg_btn2.tooltip)
check("legion rename icon image", registry["legion_mg_legion_row_1_btn_ic_2"] ~= nil and registry["legion_mg_legion_row_1_btn_ic_2"].image == "ui/skins/default/legion_manager_rename.png", registry["legion_mg_legion_row_1_btn_ic_2"] and registry["legion_mg_legion_row_1_btn_ic_2"].image)
check("legion delete button transparent icon", leg_btn3 ~= nil and leg_btn3.text == "" and leg_btn3.template == "ui/legion_manager/icon_button.twui.xml" and leg_btn3.tooltip == "删除军团", leg_btn3 and leg_btn3.tooltip)
check("legion delete icon image", registry["legion_mg_legion_row_1_btn_ic_3"] ~= nil and registry["legion_mg_legion_row_1_btn_ic_3"].image == "ui/skins/default/legion_manager_delete.png", registry["legion_mg_legion_row_1_btn_ic_3"] and registry["legion_mg_legion_row_1_btn_ic_3"].image)
check("legion icon buttons clear upkeep label", leg_btn1 ~= nil and registry["legion_mg_legion_row_1_lbl_upkeep"] ~= nil and leg_btn1.x >= registry["legion_mg_legion_row_1_lbl_upkeep"].x + registry["legion_mg_legion_row_1_lbl_upkeep"].w)
check("legion icon buttons no overlap", not rect_overlap(leg_btn1, leg_btn2) and not rect_overlap(leg_btn2, leg_btn3))
check("legion status clears summary block", registry["legion_mg_legion_row_1_status"].x + registry["legion_mg_legion_row_1_status"].w <= registry["legion_mg_legion_row_1_ic_army"].x)

-- 加入主帅成员 101：1 人军团默认 [待命]
local legion_id = legions[1].id
state.add_member(legion_id, 101)
check("member row 1 visible after add", registry["legion_mg_member_row_1"] ~= nil and registry["legion_mg_member_row_1"].visible == true)
check("leader star marker", registry["legion_mg_member_row_1_star"] ~= nil and registry["legion_mg_member_row_1_star"].visible == true)
check("leader glow bg visible", registry["legion_mg_member_row_1_leader_bg"] ~= nil and registry["legion_mg_member_row_1_leader_bg"].visible == true)
check("leader badge visible", registry["legion_mg_member_row_1_leader_badge"] ~= nil and registry["legion_mg_member_row_1_leader_badge"].visible == true and registry["legion_mg_member_row_1_leader_badge"].text == "主帅")
check("member tree line visible", registry["legion_mg_member_row_1_tree_line"] ~= nil and registry["legion_mg_member_row_1_tree_line"].visible == true)
check("legion auto expanded", registry["legion_mg_member_row_1"] ~= nil)
check("single-member legion status idle", registry["legion_mg_legion_row_1_status"].text == "待命", registry["legion_mg_legion_row_1_status"].text)
check("legion stance pill shows leader stance", registry["legion_mg_legion_row_1_stance_pill"].text == "强行军", registry["legion_mg_legion_row_1_stance_pill"].text)
check("leader member card hides status", registry["legion_mg_member_row_1_status"] ~= nil and registry["legion_mg_member_row_1_status"].visible == false and registry["legion_mg_member_row_1_status"].text == "", registry["legion_mg_member_row_1_status"] and registry["legion_mg_member_row_1_status"].text)

-- 加入副队成员 102：2 人军团默认 [跟随主帅]，副队 [跟随主帅]
state.add_member(legion_id, 102)
check("member row 2 visible after add", registry["legion_mg_member_row_2"] ~= nil and registry["legion_mg_member_row_2"].visible == true)
check("two-member legion status follow", registry["legion_mg_legion_row_1_status"].text == "跟随主帅", registry["legion_mg_legion_row_1_status"].text)
check("legion status right of stance pill", registry["legion_mg_legion_row_1_stance_pill"] ~= nil and registry["legion_mg_legion_row_1_status"] ~= nil and registry["legion_mg_legion_row_1_status"].x > registry["legion_mg_legion_row_1_stance_pill"].x)
check("legion units label renamed", registry["legion_mg_legion_row_1_lbl_units"] ~= nil and registry["legion_mg_legion_row_1_lbl_units"].text == "16 队", registry["legion_mg_legion_row_1_lbl_units"] and registry["legion_mg_legion_row_1_lbl_units"].text)
check("leader member status still hidden", registry["legion_mg_member_row_1_status"].visible == false and registry["legion_mg_member_row_1_status"].text == "", registry["legion_mg_member_row_1_status"].text)
check("escort member card hides status", registry["legion_mg_member_row_2_status"] ~= nil and registry["legion_mg_member_row_2_status"].visible == false and registry["legion_mg_member_row_2_status"].text == "", registry["legion_mg_member_row_2_status"] and registry["legion_mg_member_row_2_status"].text)

-- 成员卡片按钮：右侧垂直三按钮（上准星定位 / 中齿轮军队管理 / 下三点更多操作）；点击卡片空白处不跳转
local mem1_row = registry["legion_mg_member_row_1"]
local mem1_btn1 = registry["legion_mg_member_row_1_btn_1"]
local mem1_btn2 = registry["legion_mg_member_row_1_btn_2"]
local mem1_btn3 = registry["legion_mg_member_row_1_btn_3"]
local mem1_btn4 = registry["legion_mg_member_row_1_btn_4"]
local mem1_btn5 = registry["legion_mg_member_row_1_btn_5"]
local scroll_before_mem_click = #scroll_calls
click("legion_mg_member_row_1")
check("clicking member card body does not locate", #scroll_calls == scroll_before_mem_click)
check("leader member button 1 hidden", mem1_btn1 ~= nil and mem1_btn1.visible == false)
check("leader member button 2 locate icon", mem1_btn2 ~= nil and mem1_btn2.text == "" and mem1_btn2.visible == true and mem1_btn2.template == "ui/legion_manager/icon_button.twui.xml" and mem1_btn2.tooltip == "镜头定位到该军队", mem1_btn2 and mem1_btn2.template)
check("leader member locate image", registry["legion_mg_member_row_1_btn_ic_2"] ~= nil and registry["legion_mg_member_row_1_btn_ic_2"].image == "ui/skins/default/legion_manager_locate.png")
check("leader member button 3 hidden placeholder", mem1_btn3 ~= nil and mem1_btn3.text == "" and mem1_btn3.visible == false, mem1_btn3 and tostring(mem1_btn3.visible))
check("leader member button 4 more icon", mem1_btn4 ~= nil and mem1_btn4.text == "" and mem1_btn4.visible == true and mem1_btn4.template == "ui/legion_manager/icon_button.twui.xml" and mem1_btn4.tooltip == "更多操作", mem1_btn4 and mem1_btn4.tooltip)
check("leader member more image", registry["legion_mg_member_row_1_btn_ic_4"] ~= nil and registry["legion_mg_member_row_1_btn_ic_4"].image == "ui/skins/default/legion_manager_more.png", registry["legion_mg_member_row_1_btn_ic_4"] and registry["legion_mg_member_row_1_btn_ic_4"].image)
check("leader member button 5 force ops icon", mem1_btn5 ~= nil and mem1_btn5.text == "" and mem1_btn5.visible == true and mem1_btn5.template == "ui/legion_manager/icon_button.twui.xml" and mem1_btn5.tooltip == "军队管理", mem1_btn5 and mem1_btn5.tooltip)
check("leader member force ops image", registry["legion_mg_member_row_1_btn_ic_5"] ~= nil and registry["legion_mg_member_row_1_btn_ic_5"].image == "ui/skins/default/legion_manager_force_ops.png", registry["legion_mg_member_row_1_btn_ic_5"] and registry["legion_mg_member_row_1_btn_ic_5"].image)
check("member ops column vertically stacked", mem1_btn2 ~= nil and mem1_btn5 ~= nil and mem1_btn4 ~= nil
  and mem1_btn2.x == mem1_btn5.x and mem1_btn5.x == mem1_btn4.x
  and mem1_btn2.y + mem1_btn2.h < mem1_btn5.y and mem1_btn5.y + mem1_btn5.h < mem1_btn4.y)
local mem_title = registry["legion_mg_member_row_1_title"]
local mem_prov = registry["legion_mg_member_row_1_lbl_prov"]
local mem_units = registry["legion_mg_member_row_1_lbl_units"]
local mem_ic_prov = registry["legion_mg_member_row_1_ic_prov"]
check("member province and units on meta line under title", mem_title ~= nil and mem_prov ~= nil and mem_units ~= nil
  and mem_prov.y >= mem_title.y + mem_title.h and mem_prov.y == mem_units.y and mem_units.x >= mem_prov.x + mem_prov.w)
check("member province icon visible", mem_ic_prov ~= nil and mem_ic_prov.visible == true and mem_ic_prov.image == "ui/skins/default/legion_manager_pin.png"
  and mem_ic_prov.x == mem_title.x, mem_ic_prov and mem_ic_prov.image)
check("member province text follows icon", mem_prov ~= nil and mem_ic_prov ~= nil and mem_prov.x >= mem_ic_prov.x + mem_ic_prov.w
  and not rect_overlap(mem_prov, mem_ic_prov), mem_prov and mem_ic_prov and (tostring(mem_prov.x) .. "/" .. tostring(mem_ic_prov.x + mem_ic_prov.w)))
check("member province text rendered", mem_prov ~= nil and mem_prov.visible == true and mem_prov.text == "瑞克领", mem_prov and mem_prov.text)
check("member province does not overlap title/units", not rect_overlap(mem_prov, mem_title) and not rect_overlap(mem_prov, mem_units) and not rect_overlap(mem_ic_prov, mem_title) and not rect_overlap(mem_ic_prov, mem_units))
check("member buttons clear province text", mem1_btn5 ~= nil and mem1_btn4 ~= nil and mem_prov ~= nil
  and mem1_btn5.x >= mem_prov.x + mem_prov.w and mem1_btn4.x >= mem_prov.x + mem_prov.w)
check("member locate clears title and province text", not rect_overlap(mem1_btn2, mem_title) and not rect_overlap(mem1_btn2, mem_prov) and not rect_overlap(mem1_btn2, mem_units))
check("member locate clears grid buttons", not rect_overlap(mem1_btn2, mem1_btn1) and not rect_overlap(mem1_btn2, mem1_btn3) and not rect_overlap(mem1_btn2, mem1_btn4) and not rect_overlap(mem1_btn2, mem1_btn5))
check("member visible buttons no overlap", not rect_overlap(mem1_btn4, mem1_btn5) and not rect_overlap(mem1_btn2, mem1_btn4) and not rect_overlap(mem1_btn2, mem1_btn5) and not rect_overlap(mem1_btn1, mem1_btn4) and not rect_overlap(mem1_btn1, mem1_btn5))
check("member card status hidden after render", registry["legion_mg_member_row_1_status"].visible == false and registry["legion_mg_member_row_1_status"].text == "")
local mem2_btn1 = registry["legion_mg_member_row_2_btn_1"]
local mem2_btn2 = registry["legion_mg_member_row_2_btn_2"]
local mem2_btn3 = registry["legion_mg_member_row_2_btn_3"]
local mem2_btn4 = registry["legion_mg_member_row_2_btn_4"]
local mem2_btn5 = registry["legion_mg_member_row_2_btn_5"]
check("escort member button 1 hidden placeholder", mem2_btn1 ~= nil and mem2_btn1.text == "" and mem2_btn1.visible == false)
check("escort member button 2 locate icon", mem2_btn2 ~= nil and mem2_btn2.text == "" and mem2_btn2.visible == true and mem2_btn2.template == "ui/legion_manager/icon_button.twui.xml")
check("escort member button 3 hidden placeholder", mem2_btn3 ~= nil and mem2_btn3.text == "" and mem2_btn3.visible == false)
check("escort member button 4 more icon", mem2_btn4 ~= nil and mem2_btn4.text == "" and mem2_btn4.visible == true and mem2_btn4.template == "ui/legion_manager/icon_button.twui.xml")
check("escort member button 5 force ops icon", mem2_btn5 ~= nil and mem2_btn5.text == "" and mem2_btn5.visible == true and mem2_btn5.template == "ui/legion_manager/icon_button.twui.xml")
check("hp icon rendered", registry["legion_mg_member_row_1_ic_hp"] ~= nil and registry["legion_mg_member_row_1_ic_hp"].visible == true and registry["legion_mg_member_row_1_ic_hp"].image == "ui/skins/default/legion_manager_hp.png")
check("ap icon rendered", registry["legion_mg_member_row_1_ic_move"] ~= nil and registry["legion_mg_member_row_1_ic_move"].visible == true and registry["legion_mg_member_row_1_ic_move"].image == "ui/skins/default/legion_manager_ap.png")
check("hp bar text right of slim bar", registry["legion_mg_member_row_1_bar_hp_text"] ~= nil and registry["legion_mg_member_row_1_bar_hp_text"].text == "80%"
  and registry["legion_mg_member_row_1_bar_hp_text"].x > registry["legion_mg_member_row_1_bar_hp_bg"].x + registry["legion_mg_member_row_1_bar_hp_bg"].w)
check("ap bar text right of slim bar", registry["legion_mg_member_row_1_bar_ap_text"] ~= nil and registry["legion_mg_member_row_1_bar_ap_text"].text == "80%"
  and registry["legion_mg_member_row_1_bar_ap_text"].x > registry["legion_mg_member_row_1_bar_ap_bg"].x + registry["legion_mg_member_row_1_bar_ap_bg"].w)
check("hp bar fill width proportional", registry["legion_mg_member_row_1_bar_hp_fill"] ~= nil and registry["legion_mg_member_row_1_bar_hp_fill"].w == 113, registry["legion_mg_member_row_1_bar_hp_fill"] and registry["legion_mg_member_row_1_bar_hp_fill"].w)
check("hp bar fill slim height", registry["legion_mg_member_row_1_bar_hp_fill"] ~= nil and registry["legion_mg_member_row_1_bar_hp_fill"].h == 6, registry["legion_mg_member_row_1_bar_hp_fill"] and registry["legion_mg_member_row_1_bar_hp_fill"].h)
check("units capacity text rendered", registry["legion_mg_member_row_1_lbl_units"] ~= nil and registry["legion_mg_member_row_1_lbl_units"].text == "· 10/20队", registry["legion_mg_member_row_1_lbl_units"] and registry["legion_mg_member_row_1_lbl_units"].text)
check("upkeep coin icon visible", registry["legion_mg_member_row_1_ic_upkeep"] ~= nil and registry["legion_mg_member_row_1_ic_upkeep"].visible == true)
check("upkeep label rendered", registry["legion_mg_member_row_1_lbl_upkeep"] ~= nil and registry["legion_mg_member_row_1_lbl_upkeep"].text == "300" and registry["legion_mg_member_row_1_lbl_upkeep_tag"].text == "维护费", registry["legion_mg_member_row_1_lbl_upkeep"] and registry["legion_mg_member_row_1_lbl_upkeep"].text)
check("hp above move", registry["legion_mg_member_row_1_ic_hp"] ~= nil and registry["legion_mg_member_row_1_ic_move"] ~= nil and registry["legion_mg_member_row_1_ic_hp"].y < registry["legion_mg_member_row_1_ic_move"].y)

-- 统一四列对齐：军团主帅/副队左缩进 16px，散列不缩进，但状态/兵牌/操作列垂直严格对齐
local mem2_row = registry["legion_mg_member_row_2"]
local uni_una_row = registry["legion_mg_unassigned_row_1"]
check("unified card heights equal", mem1_row ~= nil and mem2_row ~= nil and uni_una_row ~= nil
  and mem1_row.h == 126 and mem2_row.h == 126 and uni_una_row.h == 126)
check("member indented vs unassigned flush", mem1_row.x == uni_una_row.x + 16 and mem1_row.w == uni_una_row.w - 16)
check("unified card row template same", mem1_row.template == "ui/legion_manager/subrow.twui.xml"
  and uni_una_row.template == mem1_row.template, uni_una_row.template)
check_card_aligned("leader vs escort", "member_row_1", "member_row_2", true)
check_card_aligned("escort vs unassigned", "member_row_2", "unassigned_row_1", false)
check_card_aligned("leader vs unassigned", "member_row_1", "unassigned_row_1", false)
check("leader star shown escort hidden", registry["legion_mg_member_row_1_star"] ~= nil and registry["legion_mg_member_row_1_star"].visible == true
  and registry["legion_mg_member_row_2_star"].visible == false and registry["legion_mg_unassigned_row_1_star"].visible == false)
check("leader title clean with leader badge", registry["legion_mg_member_row_1_title"].text == "卡尔·弗兰兹"
  and registry["legion_mg_member_row_1_leader_badge"].visible == true
  and registry["legion_mg_member_row_2_leader_badge"].visible == false)
check("escort title no leader tag", registry["legion_mg_member_row_2_title"].text == "路德维希", registry["legion_mg_member_row_2_title"].text)
check("unassigned title no leader tag", registry["legion_mg_unassigned_row_1_title"] ~= nil and registry["legion_mg_unassigned_row_1_title"].text == "散列将军", registry["legion_mg_unassigned_row_1_title"] and registry["legion_mg_unassigned_row_1_title"].text)
check("member and unassigned hidden action slots", registry["legion_mg_member_row_1_btn_1"].visible == false
  and registry["legion_mg_member_row_2_btn_1"].visible == false
  and registry["legion_mg_unassigned_row_1_btn_1"].visible == false
  and registry["legion_mg_member_row_1_btn_3"].visible == false
  and registry["legion_mg_member_row_2_btn_3"].visible == false
  and registry["legion_mg_unassigned_row_1_btn_3"].visible == false)
check("member province icon visible", registry["legion_mg_member_row_1_ic_prov"].visible == true
  and registry["legion_mg_member_row_2_ic_prov"].visible == true)
check("unassigned province icon and text", registry["legion_mg_unassigned_row_1_ic_prov"] ~= nil
  and registry["legion_mg_unassigned_row_1_ic_prov"].visible == true
  and registry["legion_mg_unassigned_row_1_lbl_prov"].visible == true
  and registry["legion_mg_unassigned_row_1_lbl_prov"].text == "斯蒂尔兰",
  registry["legion_mg_unassigned_row_1_lbl_prov"] and registry["legion_mg_unassigned_row_1_lbl_prov"].text)
check("unified cards buttons clear text", not rect_overlap(registry["legion_mg_unassigned_row_1_btn_5"], registry["legion_mg_unassigned_row_1_lbl_prov"])
  and not rect_overlap(registry["legion_mg_member_row_1_btn_5"], mem_prov)
  and not rect_overlap(registry["legion_mg_unassigned_row_1_btn_2"], registry["legion_mg_unassigned_row_1_title"])
  and not rect_overlap(registry["legion_mg_unassigned_row_1_btn_2"], registry["legion_mg_unassigned_row_1_lbl_prov"]))

-- 兵牌展示：暗凹托盘（299x119）+ 真实兵牌图（26x54，间距 3，2 行 x 10 列，最多 20 张，无星星符号）
local function uc_comp(row_prefix, idx)
  return registry["legion_mg_" .. row_prefix .. "_uc_" .. tostring(idx)]
end
local mem1_tray = registry["legion_mg_member_row_1_unit_tray"]
check("leader unit tray visible", mem1_tray ~= nil and mem1_tray.visible == true
  and mem1_tray.image == "ui/skins/default/legion_manager_unit_tray.png"
  and mem1_tray.w == 299 and mem1_tray.h == 119)
check("leader unit card 1 visible", uc_comp("member_row_1", 1) ~= nil and uc_comp("member_row_1", 1).visible == true)
check("leader unit card 1 image", uc_comp("member_row_1", 1) ~= nil
  and uc_comp("member_row_1", 1).image == "ui/units/icons/wh3_test_unit_101_1.png",
  uc_comp("member_row_1", 1) and uc_comp("member_row_1", 1).image)
check("leader unit card 10 visible", uc_comp("member_row_1", 10) ~= nil and uc_comp("member_row_1", 10).visible == true
  and uc_comp("member_row_1", 10).image == "ui/units/icons/wh3_test_unit_101_10.png")
check("leader unit card 11 absent", uc_comp("member_row_1", 11) == nil)
check("escort unit card count 6", uc_comp("member_row_2", 6) ~= nil and uc_comp("member_row_2", 6).visible == true
  and (uc_comp("member_row_2", 7) == nil or uc_comp("member_row_2", 7).visible == false))
check("unassigned unit card count 4", uc_comp("unassigned_row_1", 4) ~= nil and uc_comp("unassigned_row_1", 4).visible == true
  and (uc_comp("unassigned_row_1", 5) == nil or uc_comp("unassigned_row_1", 5).visible == false))
check("unit card geometry inside tray", uc_comp("member_row_1", 1) ~= nil and mem1_tray ~= nil
  and uc_comp("member_row_1", 1).x == mem1_tray.x + 6 and uc_comp("member_row_1", 1).y == mem1_tray.y + 4
  and uc_comp("member_row_1", 1).w == 26 and uc_comp("member_row_1", 1).h == 54)
check("unit card columns spaced", uc_comp("member_row_1", 1) ~= nil and uc_comp("member_row_1", 2) ~= nil
  and uc_comp("member_row_1", 2).x == uc_comp("member_row_1", 1).x + 29)
check("unit card 10 in column 10", uc_comp("member_row_1", 1) ~= nil and uc_comp("member_row_1", 10) ~= nil
  and uc_comp("member_row_1", 10).x == uc_comp("member_row_1", 1).x + 9 * 29)
check("unit cards clear metric column", registry["legion_mg_member_row_1_bar_hp_text"] ~= nil and mem1_tray ~= nil
  and mem1_tray.x >= registry["legion_mg_member_row_1_bar_hp_text"].x + registry["legion_mg_member_row_1_bar_hp_text"].w)
check("unit cards clear icon buttons", mem1_tray ~= nil and mem1_btn5 ~= nil
  and mem1_tray.x + mem1_tray.w <= mem1_btn5.x)
check("unassigned unit cards aligned with member tray", uc_comp("unassigned_row_1", 1) ~= nil and uc_comp("member_row_1", 1) ~= nil
  and uc_comp("unassigned_row_1", 1).x == uc_comp("member_row_1", 1).x)
check("unit cards visible inside card height", uc_comp("member_row_1", 1) ~= nil and mem1_row ~= nil
  and mem1_tray.y >= mem1_row.y and mem1_tray.y + mem1_tray.h <= mem1_row.y + mem1_row.h)
local uc_first_geo = uc_comp("member_row_1", 1)
check("unit area left vline template", registry["legion_mg_member_row_1_vline_l"] ~= nil
  and registry["legion_mg_member_row_1_vline_l"].visible == true
  and registry["legion_mg_member_row_1_vline_l"].template == "ui/legion_manager/vline.twui.xml")
check("unit area right vline template", registry["legion_mg_member_row_1_vline_r"] ~= nil
  and registry["legion_mg_member_row_1_vline_r"].visible == true
  and registry["legion_mg_member_row_1_vline_r"].template == "ui/legion_manager/vline.twui.xml")
check("unit area vlines clear content", uc_first_geo ~= nil and mem1_tray ~= nil
  and registry["legion_mg_member_row_1_vline_l"].x + 2 <= mem1_tray.x
  and mem1_tray.x + mem1_tray.w <= registry["legion_mg_member_row_1_vline_r"].x
  and registry["legion_mg_member_row_1_vline_r"].x + 2 <= mem1_btn5.x)
check("unassigned unit area vlines present",
  registry["legion_mg_unassigned_row_1_vline_l"] ~= nil and registry["legion_mg_unassigned_row_1_vline_l"].visible == true
  and registry["legion_mg_unassigned_row_1_vline_r"] ~= nil and registry["legion_mg_unassigned_row_1_vline_r"].visible == true)

-- 成员卡「更多操作」只保留模板 3 项；「军队管理」下拉含招募部队/精英招募/裁撤
click("legion_mg_member_row_2_btn_4")
check("member more menu visible on click", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("member more menu title", registry["legion_mg_menu_title"].text == "更多操作", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("member more menu opens upward", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_member_row_2_btn_4"] ~= nil and registry["legion_mg_menu_panel"].y < registry["legion_mg_member_row_2_btn_4"].y)
check("member more item 1 save template", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "保存模板", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("member more item 2 template recruit", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "模板招募", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
check("member more item 3 template replenish", registry["legion_mg_menu_item_3"] ~= nil and registry["legion_mg_menu_item_3"].text == "模板补员", registry["legion_mg_menu_item_3"] and registry["legion_mg_menu_item_3"].text)
check("member more has exactly 3 items", registry["legion_mg_menu_item_4"] == nil or registry["legion_mg_menu_item_4"].visible == false)

-- 切换到「军队管理」下拉菜单
click("legion_mg_member_row_2_btn_5")
check("force ops menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("force ops menu title", registry["legion_mg_menu_title"].text == "军队管理", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("force ops menu opens upward", registry["legion_mg_menu_panel"].y < registry["legion_mg_member_row_2_btn_5"].y)
check("force ops item 1 setleader", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "设帅", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("force ops item 2 remove", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "移出", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
check("force ops item 3 recruit", registry["legion_mg_menu_item_3"] ~= nil and registry["legion_mg_menu_item_3"].text == "招募部队", registry["legion_mg_menu_item_3"] and registry["legion_mg_menu_item_3"].text)
check("force ops item 4 elite", registry["legion_mg_menu_item_4"] ~= nil and registry["legion_mg_menu_item_4"].text == "精英招募", registry["legion_mg_menu_item_4"] and registry["legion_mg_menu_item_4"].text)
check("force ops item 5 disband", registry["legion_mg_menu_item_5"] ~= nil and registry["legion_mg_menu_item_5"].text == "裁撤", registry["legion_mg_menu_item_5"] and registry["legion_mg_menu_item_5"].text)
check("force ops has exactly 5 items", registry["legion_mg_menu_item_6"] == nil or registry["legion_mg_menu_item_6"].visible == false)
click("legion_mg_menu_item_3")
check("native recruit selects char", #native_calls.selects == 2 and native_calls.selects[2].class == "CcoCampaignCharacter" and native_calls.selects[2].cqi == 1102 and native_calls.selects[2].command == "Select(false)")
check("native recruit button clicked", native_calls.recruit_clicks == 1)
check("panel closed after open recruit", registry["legion_mg_panel"] == nil or registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("panel reopened after recruit", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)
click("legion_mg_member_row_2_btn_5")
click("legion_mg_menu_item_4")
check("native elite selects char", #native_calls.selects == 3 and native_calls.selects[3].cqi == 1102)
check("native elite button clicked", native_calls.elite_clicks == 1)
click("legion_mg_entry")
check("panel reopened after elite recruit", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)

-- 精英招募按钮被原版隐藏时：不点击、保持面板并给出状态提示
native_button_visible.button_renown = false
click("legion_mg_member_row_2_btn_5")
click("legion_mg_menu_item_4")
check("hidden elite still selects char", #native_calls.selects == 4 and native_calls.selects[4].cqi == 1102)
check("hidden elite not clicked", native_calls.elite_clicks == 1)
check("panel kept open when elite hidden", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)
check("hidden elite status shown", registry["legion_mg_status_label"] ~= nil and registry["legion_mg_status_label"].text == "当前没有可招募的精英部队", registry["legion_mg_status_label"] and registry["legion_mg_status_label"].text)
native_button_visible.button_renown = true

-- 军队模板：更多操作中的保存模板 / 模板招募 / 模板补员
click("legion_mg_member_row_2_btn_4")
check("member more item 1 save template", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "保存模板", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("member more item 2 template recruit", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "模板招募", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
check("member more item 3 template replenish", registry["legion_mg_menu_item_3"] ~= nil and registry["legion_mg_menu_item_3"].text == "模板补员", registry["legion_mg_menu_item_3"] and registry["legion_mg_menu_item_3"].text)
check("member more has exactly 3 items", registry["legion_mg_menu_item_4"] == nil or registry["legion_mg_menu_item_4"].visible == false)
click("legion_mg_menu_item_1")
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
click("legion_mg_menu_item_2")
check("template pick menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("template pick menu title", registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("template pick menu widened", registry["legion_mg_menu_panel"].w == 380, registry["legion_mg_menu_panel"].w)
check("template pick first item", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "模板A（5 队）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("template pick tooltip summary", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].tooltip == "剑士 x3\n弓箭手 x2", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].tooltip)
check("template row bind button visible", registry["legion_mg_menu_bind_1"] ~= nil and registry["legion_mg_menu_bind_1"].visible == true and registry["legion_mg_menu_bind_1"].text == "绑定", registry["legion_mg_menu_bind_1"] and registry["legion_mg_menu_bind_1"].text)
check("template row delete button visible", registry["legion_mg_menu_del_1"] ~= nil and registry["legion_mg_menu_del_1"].visible == true and registry["legion_mg_menu_del_1"].text == "删除", registry["legion_mg_menu_del_1"] and registry["legion_mg_menu_del_1"].text)
local tpl_a_id = state.list_templates("empire")[1] and state.list_templates("empire")[1].id
click("legion_mg_menu_bind_1")
local bind_a = state.get_template_binding(102)
check("bind button binds template to army", bind_a ~= nil and bind_a.template_id == tpl_a_id, bind_a and bind_a.template_id)
check("bind status shown", registry["legion_mg_status_label"].text == "已绑定模板「模板A」", registry["legion_mg_status_label"].text)
check("bind keeps template menu open", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("bound row marked", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "模板A（5 队）（已绑定）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("bound row button toggles to unbind", registry["legion_mg_menu_bind_1"] ~= nil and registry["legion_mg_menu_bind_1"].text == "解绑", registry["legion_mg_menu_bind_1"] and registry["legion_mg_menu_bind_1"].text)
click("legion_mg_menu_bind_1")
check("unbind clears binding", state.get_template_binding(102) == nil)
check("unbind status shown", registry["legion_mg_status_label"].text == "已解除模板绑定", registry["legion_mg_status_label"].text)
check("unbound row mark removed", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "模板A（5 队）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("unbound row button back to bind", registry["legion_mg_menu_bind_1"] ~= nil and registry["legion_mg_menu_bind_1"].text == "绑定", registry["legion_mg_menu_bind_1"] and registry["legion_mg_menu_bind_1"].text)
click("legion_mg_menu_bind_1")
check("rebind succeeds", state.get_template_binding(102) ~= nil and state.get_template_binding(102).template_id == tpl_a_id)
check("rebind status shown", registry["legion_mg_status_label"].text == "已绑定模板「模板A」", registry["legion_mg_status_label"].text)
click("legion_mg_menu_item_1")
check("template apply called", #template_calls.apply == 1)
check("template apply tpl name", template_calls.apply[1] ~= nil and template_calls.apply[1].tpl.name == "模板A")
check("template apply army mf", template_calls.apply[1] ~= nil and template_calls.apply[1].army.mf_cqi == 102)
check("template apply char_cqi passed", template_calls.apply[1] ~= nil and template_calls.apply[1].char_cqi == 1102, template_calls.apply[1] and template_calls.apply[1].char_cqi)
check("panel closed before template apply", registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("panel reopened after template apply", registry["legion_mg_panel"] ~= nil and registry["legion_mg_panel"].visible == true)

click("legion_mg_member_row_2_btn_4")
click("legion_mg_menu_item_2")
check("template pick again title", registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("template pick has delete button", registry["legion_mg_menu_del_1"] ~= nil and registry["legion_mg_menu_del_1"].visible == true and registry["legion_mg_menu_del_1"].text == "删除", registry["legion_mg_menu_del_1"] and registry["legion_mg_menu_del_1"].text)
click("legion_mg_menu_del_1")
check("template deleted from state in pick menu", #state.list_templates("empire") == 0)
check("template delete cascades binding", state.get_template_binding(102) == nil)
check("template delete keeps previous status", registry["legion_mg_status_label"].text == "mock template recruiting", registry["legion_mg_status_label"].text)
check("template pick refreshed empty", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "当前种族暂无已保存模板", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_close")

-- 模板补员：已绑定直接调用 apply_template 并关闭面板；未绑定提示并打开模板菜单
local tpl_b = state.save_template("empire", "补员模板", { { key = "sword", count = 3 }, { key = "archer", count = 2 } })
check("replenish template saved", tpl_b ~= nil and tpl_b.id ~= nil)
state.bind_template(102, tpl_b.id)
local apply_before_replenish = #template_calls.apply
click("legion_mg_member_row_2_btn_4")
click("legion_mg_menu_item_3")
check("replenish apply called", #template_calls.apply == apply_before_replenish + 1, #template_calls.apply)
local last_apply = template_calls.apply[#template_calls.apply]
check("replenish uses bound template", last_apply ~= nil and last_apply.tpl ~= nil and last_apply.tpl.id == tpl_b.id, last_apply and last_apply.tpl and last_apply.tpl.id)
check("replenish passes army", last_apply ~= nil and last_apply.army ~= nil and last_apply.army.mf_cqi == 102)
check("replenish passes char_cqi", last_apply ~= nil and last_apply.char_cqi == 1102, last_apply and last_apply.char_cqi)
check("replenish closes panel", registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("replenish reopens panel", registry["legion_mg_panel"].visible == true)
check("replenish status from callback", registry["legion_mg_status_label"].text == "mock template recruiting", registry["legion_mg_status_label"].text)

state.unbind_template(102)
click("legion_mg_member_row_2_btn_4")
click("legion_mg_menu_item_3")
check("replenish unbound status prompt", registry["legion_mg_status_label"].text == "当前军队尚未绑定模板，请先选择模板绑定", registry["legion_mg_status_label"].text)
check("replenish unbound opens template menu", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("replenish unbound template menu title", registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("replenish unbound template menu item", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "补员模板（5 队）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("replenish unbound keeps panel open", registry["legion_mg_panel"].visible == true)
local apply_before_unbound = #template_calls.apply
check("replenish unbound does not apply", apply_before_unbound == apply_before_replenish + 1)

-- 重新绑定其它模板可覆盖旧绑定（模板B 绑定后覆盖）
local tpl_c = state.save_template("empire", "覆盖模板", { { key = "sword", count = 1 } })
click("legion_mg_menu_bind_1")
check("bind 补员模板 from menu", state.get_template_binding(102) ~= nil and state.get_template_binding(102).template_id == tpl_b.id)
check("template menu now marks 补员模板", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "补员模板（5 队）（已绑定）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_bind_2")
check("rebind to other template overrides", state.get_template_binding(102) ~= nil and state.get_template_binding(102).template_id == tpl_c.id, state.get_template_binding(102) and state.get_template_binding(102).template_id)
check("override marks new row", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "覆盖模板（1 队）（已绑定）", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
check("override clears old mark", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "补员模板（5 队）", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_close")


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
check("garrison status", registry["legion_mg_status_label"].text == "已下达驻守行省：斯蒂尔兰", registry["legion_mg_status_label"].text)

-- 军团任务状态展示（驻守 / 攻击 / 攻占）；成员卡不显示状态
state.set_legion_directive(legion_id, { mode = "garrison", province_key = "stirland" })
check("legion status shows garrison", registry["legion_mg_legion_row_1_status"].text == "驻守行省：斯蒂尔兰", registry["legion_mg_legion_row_1_status"].text)
check("member card hides status with garrison", registry["legion_mg_member_row_2_status"].visible == false and registry["legion_mg_member_row_2_status"].text == "", registry["legion_mg_member_row_2_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "force", target_id = 901 })
check("legion status shows attack with engine force name", registry["legion_mg_legion_row_1_status"].text == "攻击敌军：曼弗雷德 冯·卡斯坦因", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "force", target_id = 101 })
check("legion status shows attack with snapshot force name", registry["legion_mg_legion_row_1_status"].text == "攻击敌军：卡尔·弗兰兹", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "region", target_id = "test_region" })
check("legion status shows attack with region name", registry["legion_mg_legion_row_1_status"].text == "攻击敌军：测试地区", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "region", target_id = "alt_region" })
check("legion status shows attack with alt region prefix", registry["legion_mg_legion_row_1_status"].text == "攻击敌军：备用地区", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "region", target_id = "unknown_region" })
check("legion status attack region fallback id", registry["legion_mg_legion_row_1_status"].text == "攻击敌军：unknown_region", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "force", target_id = 999 })
check("legion status attack missing name fallback", registry["legion_mg_legion_row_1_status"].text == "攻击敌军", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack", target_kind = "force", target_id = 998 })
check("legion status attack engine error tolerated", registry["legion_mg_legion_row_1_status"].text == "攻击敌军", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "attack" })
check("legion status attack no target fallback", registry["legion_mg_legion_row_1_status"].text == "攻击敌军", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "conquer", province_key = "sylvan" })
check("legion status shows conquer", registry["legion_mg_legion_row_1_status"].text == "攻占行省：希尔瓦尼亚", registry["legion_mg_legion_row_1_status"].text)
check("member card hides status with conquer", registry["legion_mg_member_row_2_status"].visible == false and registry["legion_mg_member_row_2_status"].text == "", registry["legion_mg_member_row_2_status"].text)
state.set_legion_directive(legion_id, { mode = "garrison", province_key = "unknown_prov" })
check("legion status falls back to province key", registry["legion_mg_legion_row_1_status"].text == "驻守行省：unknown_prov", registry["legion_mg_legion_row_1_status"].text)
state.set_legion_directive(legion_id, { mode = "conquer", province_key = "unknown_prov" })
check("legion status conquer falls back to province key", registry["legion_mg_legion_row_1_status"].text == "攻占行省：unknown_prov", registry["legion_mg_legion_row_1_status"].text)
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
click("legion_mg_unassigned_row_1_btn_5")
check("unassigned force ops menu title before join", registry["legion_mg_menu_title"].text == "军队管理", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("unassigned force ops join item", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "加入军团", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
click("legion_mg_menu_item_1")
check("join menu visible", registry["legion_mg_menu_panel"].visible == true)
check("join menu title", registry["legion_mg_menu_title"].text == "加入军团")
check("join menu item legion name", registry["legion_mg_menu_item_1"].text == "帝国第一军团")
click("legion_mg_menu_item_1")
check("force joined", state.get_legion_by_mf(201) == legion_id)
check("joined expanded", registry["legion_mg_member_row_3"] ~= nil and registry["legion_mg_member_row_3"].visible == true)
check("joined member card hides status", registry["legion_mg_member_row_3_status"].visible == false and registry["legion_mg_member_row_3_status"].text == "", registry["legion_mg_member_row_3_status"].text)
check("joined member button 1 hidden placeholder", registry["legion_mg_member_row_3_btn_1"].visible == false)
check("joined member button 2 locate icon", registry["legion_mg_member_row_3_btn_2"].text == "" and registry["legion_mg_member_row_3_btn_2"].visible == true and registry["legion_mg_member_row_3_btn_2"].template == "ui/legion_manager/icon_button.twui.xml")
check("joined member button 3 hidden placeholder", registry["legion_mg_member_row_3_btn_3"].visible == false)
check("joined member button 4 more icon", registry["legion_mg_member_row_3_btn_4"].text == "" and registry["legion_mg_member_row_3_btn_4"].visible == true and registry["legion_mg_member_row_3_btn_4"].template == "ui/legion_manager/icon_button.twui.xml")
check("joined member button 5 ops icon", registry["legion_mg_member_row_3_btn_5"] ~= nil and registry["legion_mg_member_row_3_btn_5"].text == "" and registry["legion_mg_member_row_3_btn_5"].visible == true and registry["legion_mg_member_row_3_btn_5"].template == "ui/legion_manager/icon_button.twui.xml")
check("joined member more image", registry["legion_mg_member_row_3_btn_ic_4"] ~= nil and registry["legion_mg_member_row_3_btn_ic_4"].image == "ui/skins/default/legion_manager_more.png")
check("joined member ops image", registry["legion_mg_member_row_3_btn_ic_5"] ~= nil and registry["legion_mg_member_row_3_btn_ic_5"].image == "ui/skins/default/legion_manager_force_ops.png")
check("unassigned rows hidden after join", registry["legion_mg_unassigned_row_1"].visible == false)

-- 移出成员联动 cancel_legion
click("legion_mg_member_row_3_btn_5")
check("joined force ops menu title", registry["legion_mg_menu_title"].text == "军队管理")
click("legion_mg_menu_item_2")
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
check("unassigned row 1 AP refreshed on F open", registry["legion_mg_unassigned_row_1_bar_ap_text"] ~= nil
  and registry["legion_mg_unassigned_row_1_bar_ap_text"].text == "55%",
  registry["legion_mg_unassigned_row_1_bar_ap_text"] and registry["legion_mg_unassigned_row_1_bar_ap_text"].text)
check("new unassigned force row rendered", registry["legion_mg_unassigned_row_4_title"] ~= nil
  and registry["legion_mg_unassigned_row_4_title"].text:match("新来将军") ~= nil,
  registry["legion_mg_unassigned_row_4_title"] and registry["legion_mg_unassigned_row_4_title"].text)
click("legion_mg_close_btn")
forces[1].ap_percent = 45
click("legion_mg_entry")
check("entry open refreshes AP", registry["legion_mg_panel"].visible == true
  and registry["legion_mg_unassigned_row_1_bar_ap_text"] ~= nil
  and registry["legion_mg_unassigned_row_1_bar_ap_text"].text == "45%",
  registry["legion_mg_unassigned_row_1_bar_ap_text"] and registry["legion_mg_unassigned_row_1_bar_ap_text"].text)

-- 设帅联动 cancel_legion
click("legion_mg_new_btn")
registry["legion_mg_dialog_input"].text = "第二军团"
click("legion_mg_dialog_ok")
local legions_now = state.get_all_legions()
check("second legion created", #legions_now == 1 and legions_now[1].name == "第二军团")
local legion2_id = legions_now[1] and legions_now[1].id
state.add_member(legion2_id, 101)
state.add_member(legion2_id, 102)
click("legion_mg_member_row_2_btn_5")
check("set leader via force ops menu", registry["legion_mg_menu_title"].text == "军队管理")
click("legion_mg_menu_item_1")
check("set_leader cancelled legion orders", last_order_call() ~= nil
  and last_order_call().name == "cancel_legion" and last_order_call().legion_id == legion2_id,
  last_order_call() and last_order_call().name)
check("set_leader changed state leader", state.get_legion(legion2_id).leader_mf_cqi == 102,
  state.get_legion(legion2_id) and state.get_legion(legion2_id).leader_mf_cqi)

-- 散列军队共用「更多操作」/「军队管理」菜单：模板保存 / 模板招募 / 模板补员
check("unassigned 2 is 新来将军", registry["legion_mg_unassigned_row_2_title"] ~= nil and registry["legion_mg_unassigned_row_2_title"].text:match("新来将军") ~= nil,
  registry["legion_mg_unassigned_row_2_title"] and registry["legion_mg_unassigned_row_2_title"].text)
click("legion_mg_unassigned_row_2_btn_4")
check("unassigned more menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("unassigned more menu title", registry["legion_mg_menu_title"].text == "更多操作", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("unassigned more item 1 save template", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "保存模板", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("unassigned more item 2 template recruit", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "模板招募", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
check("unassigned more item 3 template replenish", registry["legion_mg_menu_item_3"] ~= nil and registry["legion_mg_menu_item_3"].text == "模板补员", registry["legion_mg_menu_item_3"] and registry["legion_mg_menu_item_3"].text)
check("unassigned more has exactly 3 items", registry["legion_mg_menu_item_4"] == nil or registry["legion_mg_menu_item_4"].visible == false)
click("legion_mg_menu_item_1")
check("unassigned save template dialog visible", registry["legion_mg_dialog_panel"].visible == true and registry["legion_mg_dialog_title"].text == "保存军队模板")
registry["legion_mg_dialog_input"].text = "散列模板"
click("legion_mg_dialog_ok")
local tpl_x = nil
for i = 1, #state.list_templates("empire") do
  local t = state.list_templates("empire")[i]
  if t.name == "散列模板" then tpl_x = t end
end
check("unassigned template saved in state", tpl_x ~= nil and tpl_x.total == 5)
check("unassigned save template status", registry["legion_mg_status_label"].text == "已保存模板「散列模板」（5 队）", registry["legion_mg_status_label"].text)
check("unassigned save template dialog closed", registry["legion_mg_dialog_panel"].visible == false)

-- 散列军队模板招募
local tpl_list = state.list_templates("empire")
local x_index = nil
for i = 1, #tpl_list do
  if tpl_list[i].id == tpl_x.id then x_index = i end
end
check("saved unassigned template in list", x_index ~= nil, #tpl_list)
click("legion_mg_unassigned_row_2_btn_4")
click("legion_mg_menu_item_2")
check("unassigned template pick menu title", registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("unassigned template pick row visible", registry["legion_mg_menu_item_" .. tostring(x_index)] ~= nil
  and registry["legion_mg_menu_item_" .. tostring(x_index)].text == "散列模板（5 队）",
  registry["legion_mg_menu_item_" .. tostring(x_index)] and registry["legion_mg_menu_item_" .. tostring(x_index)].text)
local apply_before_unassigned = #template_calls.apply
click("legion_mg_menu_item_" .. tostring(x_index))
check("unassigned template recruit apply called", #template_calls.apply == apply_before_unassigned + 1, #template_calls.apply)
local unassigned_apply = template_calls.apply[#template_calls.apply]
check("unassigned template recruit army mf", unassigned_apply ~= nil and unassigned_apply.army ~= nil and unassigned_apply.army.mf_cqi == 301,
  unassigned_apply and unassigned_apply.army and unassigned_apply.army.mf_cqi)
check("unassigned template recruit char cqi", unassigned_apply ~= nil and unassigned_apply.char_cqi == 1301, unassigned_apply and unassigned_apply.char_cqi)
check("unassigned template recruit tpl", unassigned_apply ~= nil and unassigned_apply.tpl ~= nil and unassigned_apply.tpl.id == tpl_x.id)
check("unassigned template recruit closes panel", registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("panel reopened after unassigned template recruit", registry["legion_mg_panel"].visible == true)

-- 散列军队未绑定模板补员：提示并打开模板菜单引导绑定
state.unbind_template(301)
click("legion_mg_unassigned_row_2_btn_4")
click("legion_mg_menu_item_3")
check("unassigned replenish unbound status prompt", registry["legion_mg_status_label"].text == "当前军队尚未绑定模板，请先选择模板绑定", registry["legion_mg_status_label"].text)
check("unassigned replenish unbound opens template menu", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true
  and registry["legion_mg_menu_title"].text == "选择军队模板", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
click("legion_mg_menu_bind_" .. tostring(x_index))
local binding_301 = state.get_template_binding(301)
check("unassigned menu bind binds template", binding_301 ~= nil and binding_301.template_id == tpl_x.id, binding_301 and binding_301.template_id)
check("unassigned bind status shown", registry["legion_mg_status_label"].text == "已绑定模板「散列模板」", registry["legion_mg_status_label"].text)
check("unassigned bound row marked", registry["legion_mg_menu_item_" .. tostring(x_index)] ~= nil
  and registry["legion_mg_menu_item_" .. tostring(x_index)].text == "散列模板（5 队）（已绑定）",
  registry["legion_mg_menu_item_" .. tostring(x_index)] and registry["legion_mg_menu_item_" .. tostring(x_index)].text)
click("legion_mg_menu_close")

-- 散列军队已绑定模板补员
local apply_before_unassigned_bound = #template_calls.apply
click("legion_mg_unassigned_row_2_btn_4")
click("legion_mg_menu_item_3")
check("unassigned bound replenish apply called", #template_calls.apply == apply_before_unassigned_bound + 1, #template_calls.apply)
local unassigned_bound_apply = template_calls.apply[#template_calls.apply]
check("unassigned bound replenish tpl", unassigned_bound_apply ~= nil and unassigned_bound_apply.tpl ~= nil and unassigned_bound_apply.tpl.id == tpl_x.id)
check("unassigned bound replenish army mf", unassigned_bound_apply ~= nil and unassigned_bound_apply.army ~= nil and unassigned_bound_apply.army.mf_cqi == 301)
check("unassigned bound replenish closes panel", registry["legion_mg_panel"].visible == false)
click("legion_mg_entry")
check("unassigned bound replenish reopens panel", registry["legion_mg_panel"].visible == true)
check("unassigned bound replenish status", registry["legion_mg_status_label"].text == "mock template recruiting", registry["legion_mg_status_label"].text)

-- 裁撤：成员「更多操作」末尾裁撤 + 二次确认弹窗（取消不改状态）
local tpl_d = state.save_template("empire", "裁撤模板", { { key = "sword", count = 1 } })
state.bind_template(102, tpl_d.id)
click("legion_mg_member_row_1_btn_5")
check("member force ops menu title before disband", registry["legion_mg_menu_title"].text == "军队管理", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("leader force ops has no setleader", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "移出", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("member force ops disband item before click", registry["legion_mg_menu_item_4"] ~= nil and registry["legion_mg_menu_item_4"].text == "裁撤", registry["legion_mg_menu_item_4"] and registry["legion_mg_menu_item_4"].text)
click("legion_mg_menu_item_4")
check("disband confirm dialog visible", registry["legion_mg_dialog_panel"] ~= nil and registry["legion_mg_dialog_panel"].visible == true)
check("disband dialog compact height", registry["legion_mg_dialog_panel"].h == 118, registry["legion_mg_dialog_panel"].h)
check("disband dialog title", registry["legion_mg_dialog_title"].text == "裁撤军队", registry["legion_mg_dialog_title"] and registry["legion_mg_dialog_title"].text)
check("disband dialog hides input", registry["legion_mg_dialog_input"] ~= nil and registry["legion_mg_dialog_input"].visible == false)
check("disband dialog shows message", registry["legion_mg_dialog_msg"] ~= nil and registry["legion_mg_dialog_msg"].visible == true
  and registry["legion_mg_dialog_msg"].text:match("路德维希") ~= nil and registry["legion_mg_dialog_msg"].text:match("6 队") ~= nil,
  registry["legion_mg_dialog_msg"] and registry["legion_mg_dialog_msg"].text)
check("disband dialog ok text", registry["legion_mg_dialog_ok"].text == "裁撤", registry["legion_mg_dialog_ok"].text)
click("legion_mg_dialog_cancel")
check("disband cancel closes dialog", registry["legion_mg_dialog_panel"].visible == false)
check("disband cancel keeps member", state.get_legion(legion2_id) ~= nil and #state.get_legion(legion2_id).members == 2)
check("disband cancel no kill", #kill_calls == 0, #kill_calls)

-- 裁撤确认成功：销毁军队、取消军团订单、取消模板会话、清理绑定并刷新
local order_count_before_member_disband = #order_calls
local template_cancel_before = template_calls.cancel
click("legion_mg_member_row_1_btn_5")
click("legion_mg_menu_item_4")
click("legion_mg_dialog_ok")
check("member disband kill called", #kill_calls == 1 and kill_calls[1].cqi == 1102 and kill_calls[1].destroy == true and kill_calls[1].silent == true,
  kill_calls[1] and (tostring(kill_calls[1].cqi) .. "/" .. tostring(kill_calls[1].destroy) .. "/" .. tostring(kill_calls[1].silent)))
check("member disband cancels legion orders", #order_calls == order_count_before_member_disband + 1
  and last_order_call().name == "cancel_legion" and last_order_call().legion_id == legion2_id,
  last_order_call() and last_order_call().name)
check("member disband cancels template session", template_calls.cancel == template_cancel_before + 1)
check("member disband removes from state", state.get_legion_by_mf(102) == nil and #state.get_legion(legion2_id).members == 1)
check("member disband updates leader", state.get_legion(legion2_id).leader_mf_cqi == 101, state.get_legion(legion2_id).leader_mf_cqi)
check("member disband clears binding", state.get_template_binding(102) == nil)
check("member disband status includes army and legion", registry["legion_mg_status_label"].text == "已裁撤军队「路德维希」（军团「第二军团」）", registry["legion_mg_status_label"].text)
check("member disband dialog closed", registry["legion_mg_dialog_panel"].visible == false)
check("member disband hides removed row", registry["legion_mg_member_row_2"] == nil or registry["legion_mg_member_row_2"].visible == false)

-- 散列军队：第 4 个按钮（军队管理）含裁撤并弹出共享确认框；失败显示错误，成功清理
click("legion_mg_unassigned_row_2_btn_5")
check("unassigned force ops menu visible", registry["legion_mg_menu_panel"] ~= nil and registry["legion_mg_menu_panel"].visible == true)
check("unassigned force ops menu title", registry["legion_mg_menu_title"].text == "军队管理", registry["legion_mg_menu_title"] and registry["legion_mg_menu_title"].text)
check("unassigned force ops item 1 join", registry["legion_mg_menu_item_1"] ~= nil and registry["legion_mg_menu_item_1"].text == "加入军团", registry["legion_mg_menu_item_1"] and registry["legion_mg_menu_item_1"].text)
check("unassigned force ops has no remove", registry["legion_mg_menu_item_2"] ~= nil and registry["legion_mg_menu_item_2"].text == "招募部队", registry["legion_mg_menu_item_2"] and registry["legion_mg_menu_item_2"].text)
check("unassigned force ops item 3 elite", registry["legion_mg_menu_item_3"] ~= nil and registry["legion_mg_menu_item_3"].text == "精英招募", registry["legion_mg_menu_item_3"] and registry["legion_mg_menu_item_3"].text)
check("unassigned force ops item 4 disband", registry["legion_mg_menu_item_4"] ~= nil and registry["legion_mg_menu_item_4"].text == "裁撤", registry["legion_mg_menu_item_4"] and registry["legion_mg_menu_item_4"].text)
check("unassigned force ops has exactly 4 items", registry["legion_mg_menu_item_5"] == nil or registry["legion_mg_menu_item_5"].visible == false)
click("legion_mg_menu_item_4")
check("unassigned confirm dialog visible", registry["legion_mg_dialog_panel"].visible == true)
check("unassigned confirm title", registry["legion_mg_dialog_title"].text == "裁撤军队", registry["legion_mg_dialog_title"] and registry["legion_mg_dialog_title"].text)
check("unassigned confirm shows force name and units", registry["legion_mg_dialog_msg"] ~= nil and registry["legion_mg_dialog_msg"].text:match("新来将军") ~= nil
  and registry["legion_mg_dialog_msg"].text:match("5 队") ~= nil, registry["legion_mg_dialog_msg"] and registry["legion_mg_dialog_msg"].text)

-- 战斗守卫失败
pending_battle = true
local kill_before_battle = #kill_calls
click("legion_mg_dialog_ok")
check("disband during battle rejected", #kill_calls == kill_before_battle)
check("disband battle error status", registry["legion_mg_status_label"].text == "战斗进行中，无法裁撤", registry["legion_mg_status_label"].text)
check("disband battle keeps force", state.get_legion_by_mf(301) == nil and registry["legion_mg_unassigned_row_2"] ~= nil and registry["legion_mg_unassigned_row_2"].visible == true)
check("disband battle dialog closed", registry["legion_mg_dialog_panel"].visible == false)
pending_battle = false

-- 引擎销毁失败
click("legion_mg_unassigned_row_2_btn_5")
click("legion_mg_menu_item_4")
disband_should_fail = true
click("legion_mg_dialog_ok")
check("disband fail kill attempted", #kill_calls == kill_before_battle + 1 and kill_calls[#kill_calls].cqi == 1301, #kill_calls)
check("disband fail status", registry["legion_mg_status_label"].text == "裁撤失败", registry["legion_mg_status_label"].text)
check("disband fail keeps unassigned row", registry["legion_mg_unassigned_row_2"] ~= nil and registry["legion_mg_unassigned_row_2"].visible == true)
disband_should_fail = false

-- 散列军队裁撤成功
local order_count_before_unassigned = #order_calls
local template_cancel_before_unassigned = template_calls.cancel
click("legion_mg_unassigned_row_2_btn_5")
click("legion_mg_menu_item_4")
click("legion_mg_dialog_ok")
check("unassigned disband kill called", #kill_calls == kill_before_battle + 2 and kill_calls[#kill_calls].cqi == 1301, #kill_calls)
check("unassigned disband no legion cancel", #order_calls == order_count_before_unassigned, #order_calls)
check("unassigned disband cancels template session", template_calls.cancel == template_cancel_before_unassigned + 1)
check("unassigned disband clears binding", state.get_template_binding(301) == nil)
check("unassigned disband status", registry["legion_mg_status_label"].text == "已裁撤军队「新来将军」", registry["legion_mg_status_label"].text)
check("unassigned disband row hidden", registry["legion_mg_unassigned_row_2"] == nil or registry["legion_mg_unassigned_row_2"].visible == false)
check("unassigned disband dialog closed", registry["legion_mg_dialog_panel"].visible == false)

-- 兵牌超过 20 个：只显示前 20 张，多余不显示
forces[#forces + 1] = mk_force(401, "大军", 24, 100, 10, 100, "stirland")
state.notify_state_changed()
if registry["legion_mg_panel"] == nil or registry["legion_mg_panel"].visible ~= true then
  click("legion_mg_entry")
end
local big_row_index = nil
for i = 1, 6 do
  local t = registry["legion_mg_unassigned_row_" .. tostring(i) .. "_title"]
  if t ~= nil and t.text:match("大军") ~= nil then
    big_row_index = i
  end
end
check("big army unassigned row rendered", big_row_index ~= nil, big_row_index)
if big_row_index ~= nil then
  local prefix = "unassigned_row_" .. tostring(big_row_index)
  check("big army unit card 20 visible", uc_comp(prefix, 20) ~= nil and uc_comp(prefix, 20).visible == true
    and uc_comp(prefix, 20).image == "ui/units/icons/wh3_test_unit_401_20.png",
    uc_comp(prefix, 20) and uc_comp(prefix, 20).image)
  check("big army unit card 21 not shown", uc_comp(prefix, 21) == nil or uc_comp(prefix, 21).visible == false)
  check("big army unit card 24 not shown", uc_comp(prefix, 24) == nil or uc_comp(prefix, 24).visible == false)
end

-- 滚动溢出验证：追加多支军队超过可视高度后，vslider 显示且 list_box 高度大于 list_clip，所有卡片同屏铺开
for k = 1, 5 do
  forces[#forces + 1] = mk_force(500 + k, "增援" .. tostring(k), 3, 200, 50, 100, "stirland")
end
state.notify_state_changed()
local lb = registry["legion_mg_scroll_list_list_box"]
local lc = registry["legion_mg_scroll_list_list_clip"]
local vs = registry["legion_mg_scroll_list_vslider"]
check("overflow shows vslider", vs ~= nil and vs.visible == true)
check("overflow grows list_box taller than list_clip", lb ~= nil and lc ~= nil and lb.h > lc.h, lb and lc and (tostring(lb.h) .. "/" .. tostring(lc.h)))
check("overflow renders last force without pagination", registry["legion_mg_unassigned_row_7_title"] ~= nil and registry["legion_mg_unassigned_row_7_title"].visible == true and registry["legion_mg_unassigned_row_7_title"].text == "增援5", registry["legion_mg_unassigned_row_7_title"] and registry["legion_mg_unassigned_row_7_title"].text)
check("row hosts adopted directly into list_box", lb ~= nil and #lb.adopted >= 9 and registry["legion_mg_member_host_1"] ~= nil and registry["legion_mg_member_host_1"].parent == lb)

-- 顶栏排序按钮：位于刷新左侧，含 3 项排序（按名称 / 按维护费 / 按军队数量）；军团不排，仅军团内与散军内排序
local sort_btn = registry["legion_mg_sort_btn"]
local refresh_btn = registry["legion_mg_refresh_btn"]
local new_btn = registry["legion_mg_new_btn"]
check("sort button visible left of refresh", sort_btn ~= nil and sort_btn.visible == true
  and refresh_btn ~= nil and new_btn ~= nil
  and sort_btn.x + sort_btn.w < refresh_btn.x and new_btn.x + new_btn.w < sort_btn.x)
check("sort button icon image", registry["legion_mg_sort_btn_icon"] ~= nil
  and registry["legion_mg_sort_btn_icon"].image == "ui/skins/default/legion_manager_sort.png")

-- 准备两个军团（验证军团本身顺序不改变）与军团内/散军内多支不同维护费/兵队/名称的军队
local leg_z = state.create_legion("Z军团")
state.add_member(legion2_id, 501) -- 增援1: 3队 upkeep 50
state.add_member(legion2_id, 401) -- 大军: 24队 upkeep 10
-- 此时军团顺序应固定为：1=第二军团, 2=Z军团
check("legion order before sort", registry["legion_mg_legion_row_1_title"].text == "第二军团"
  and registry["legion_mg_legion_row_2_title"].text == "Z军团")

-- 打开排序菜单，校验恰好 3 项
click("legion_mg_sort_btn")
check("sort menu visible", registry["legion_mg_menu_panel"].visible == true and registry["legion_mg_menu_title"].text == "军队排序")
check("sort item 1 name", registry["legion_mg_menu_item_1"].text == "按名称")
check("sort item 2 upkeep", registry["legion_mg_menu_item_2"].text == "按维护费（从大到小）")
check("sort item 3 units", registry["legion_mg_menu_item_3"].text == "按军队数量（从大到小）")
check("sort menu has exactly 3 items", registry["legion_mg_menu_item_4"] == nil or registry["legion_mg_menu_item_4"].visible == false)

-- 选择「按维护费（从大到小）」：第二军团内 卡尔(300) > 增援1(50) > 大军(10)；散军内 散列将军(100) > 增援2..5(50)
click("legion_mg_menu_item_2")
check("sort upkeep keeps legion order", registry["legion_mg_legion_row_1_title"].text == "第二军团"
  and registry["legion_mg_legion_row_2_title"].text == "Z军团")
check("sort upkeep orders legion members desc", registry["legion_mg_member_row_1_title"].text == "卡尔·弗兰兹"
  and registry["legion_mg_member_row_2_title"].text == "增援1"
  and registry["legion_mg_member_row_3_title"].text == "大军",
  registry["legion_mg_member_row_1_title"].text .. "/" .. registry["legion_mg_member_row_2_title"].text .. "/" .. registry["legion_mg_member_row_3_title"].text)
check("sort upkeep orders unassigned desc", registry["legion_mg_unassigned_row_1_title"].text == "散列将军",
  registry["legion_mg_unassigned_row_1_title"].text)

-- 选择「按军队数量（从大到小）」：第二军团内 大军(24) > 卡尔(10) > 增援1(3)；散军内 散列将军(4) > 增援2..5(3)
click("legion_mg_sort_btn")
check("sort menu marks current upkeep", registry["legion_mg_menu_item_2"].text == "按维护费（从大到小）（当前）")
click("legion_mg_menu_item_3")
check("sort units keeps legion order", registry["legion_mg_legion_row_1_title"].text == "第二军团"
  and registry["legion_mg_legion_row_2_title"].text == "Z军团")
check("sort units orders legion members desc", registry["legion_mg_member_row_1_title"].text == "大军"
  and registry["legion_mg_member_row_2_title"].text == "卡尔·弗兰兹"
  and registry["legion_mg_member_row_3_title"].text == "增援1",
  registry["legion_mg_member_row_1_title"].text .. "/" .. registry["legion_mg_member_row_2_title"].text .. "/" .. registry["legion_mg_member_row_3_title"].text)
check("sort units orders unassigned desc", registry["legion_mg_unassigned_row_1_title"].text == "散列将军")

-- 选择「按名称」：军团顺序不变，军团内部按名称稳定排序
click("legion_mg_sort_btn")
click("legion_mg_menu_item_1")
check("sort name keeps legion order", registry["legion_mg_legion_row_1_title"].text == "第二军团"
  and registry["legion_mg_legion_row_2_title"].text == "Z军团")
check("sort name orders legion members asc", registry["legion_mg_member_row_1_title"].text <= registry["legion_mg_member_row_2_title"].text
  and registry["legion_mg_member_row_2_title"].text <= registry["legion_mg_member_row_3_title"].text)
check("sort name orders unassigned asc", registry["legion_mg_unassigned_row_1_title"].text <= registry["legion_mg_unassigned_row_2_title"].text)

print(string.format("SUMMARY: %d passed, %d failed", passed, failed))
if #out_msgs > 0 then
  print("LOG: " .. table.concat(out_msgs, " | "))
end
return failed
