-- 军队模板服务层离线测试（军队读取 / 差额 / 默认名 / 应用前置校验）
-- 运行：uv run --no-project --with lupa python tools/run_lua.py tools/test_templates.lua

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
local function eq(name, actual, expected)
  if actual == expected then
    check(name, true)
  else
    check(name, false, "expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
  end
end
local function section(title) print("== " .. title .. " ==") end

local function make_unit(uclass, ucat, key)
  local u = { _class = uclass, _cat = ucat, _key = key, _null = false }
  function u:is_null_interface() return self._null end
  function u:unit_class() return self._class end
  function u:unit_category() return self._cat end
  function u:unit_key() return self._key end
  function u:cqi() return nil end
  return u
end

local function make_list(items)
  local list = { items = items }
  function list:num_items() return #items end
  function list:item_at(i) return items[i + 1] end
  return list
end

section("templates reader")

local units = {
  make_unit("com", "character", "lord_key"),
  make_unit("inf", "hero", "hero_key"),
  make_unit("inf", "infantry", "sword"),
  make_unit("inf", "infantry", "sword"),
  make_unit("inf", "infantry", "sword"),
  make_unit("missile", "missile", "archer"),
  make_unit("missile", "missile", "archer"),
}

local faction = {
  _human = true,
  _culture = "empire",
  _subculture = "empire",
}
function faction:is_null_interface() return false end
function faction:is_human() return self._human end
function faction:culture() return self._culture end
function faction:subculture() return self._subculture end
function faction:treasury() return 1000 end

local general = {
  _forename = "fore_key",
  _surname = "sur_key",
  _null = false,
}
function general:is_null_interface() return self._null end
function general:get_forename() return self._forename end
function general:get_surname() return self._surname end
function general:faction() return faction end
function general:has_military_force() return true end
function general:military_force() return mf end

local mf = {
  _null = false,
}
function mf:is_null_interface() return self._null end
function mf:is_armed_citizenry() return false end
function mf:faction() return faction end
function mf:general_character() return general end
function mf:command_queue_index() return 501 end
function mf:unit_list() return make_list(units) end

local cm = {}
function cm:get_military_force_by_cqi(cqi)
  if tonumber(cqi) == 501 then return mf end
  return nil
end
function cm:get_character_by_cqi(cqi)
  if tonumber(cqi) == 1001 then return general end
  return nil
end

local common = {}
local loc = { fore_key = "卡尔", sur_key = "弗兰兹", land_units_onscreen_name_sword = "剑士" }
function common.get_localised_string(key) return loc[key] or key end

local templates = require("script/legion_manager/templates")
templates.set_env({
  cm = cm,
  core = {
    get_ui_root = function() return nil end,
  },
  common = common,
  cco = function() return nil end,
  find_uicomponent = function() return nil end,
  UIComponent = function(x) return x end,
  out = function() end,
})

local army = templates.get_army_info(1001, 501)
check("army info resolved", army ~= nil and army.mf == mf)
eq("army culture", army and army.culture, "empire")
eq("army lord name localized", army and army.lord_name, "卡尔 弗兰兹")
eq("army mf cqi", army and army.mf_cqi, 501)

local comp = templates.read_army_composition(army)
eq("composition excludes lord/hero", comp.total, 5)
eq("composition sword count", comp.counts.sword, 3)
eq("composition archer count", comp.counts.archer, 2)
eq("composition ordered first", comp.ordered[1].key, "sword")
eq("composition ordered second", comp.ordered[2].key, "archer")

eq("unit display name via common", templates.get_unit_display_name("sword"), "剑士")
eq("unit display name fallback", templates.get_unit_display_name("unknown_unit"), "unknown_unit")
eq("next default name zh", templates.next_default_name("empire", "卡尔", {}, true), "卡尔 模板 #1")
eq("next default name avoids duplicate", templates.next_default_name("empire", "卡尔", {
  { name = "卡尔 模板 #1" },
}, true), "卡尔 模板 #2")
eq("next default name en", templates.next_default_name("empire", "", {}, false), "Army Template #1")

local summary = templates.format_composition_summary(comp.ordered, 8, true)
check("summary includes counts", summary:match("x3") ~= nil and summary:match("x2") ~= nil)

section("templates apply guards")

local statuses = {}
local function on_status(msg) statuses[#statuses + 1] = msg end
templates.apply_template({ army = nil, tpl = { units = {} }, is_zh = true, on_status = on_status })
check("invalid army guard", statuses[#statuses] ~= nil and statuses[#statuses]:match("未选中") ~= nil, statuses[#statuses])

local before = #statuses
templates.apply_template({
  army = army,
  tpl = { name = "same", units = { { key = "sword", count = 3 }, { key = "archer", count = 2 } } },
  is_zh = true,
  on_status = on_status,
})
check("already satisfied guard", #statuses == before + 1 and statuses[#statuses]:match("无需补招") ~= nil, statuses[#statuses])

before = #statuses
templates.apply_template({
  army = army,
  tpl = { name = "more", units = { { key = "sword", count = 5 } } },
  is_zh = true,
  on_status = on_status,
})
check("missing recruit button guard", #statuses == before + 1 and statuses[#statuses]:match("无法打开招募栏") ~= nil, statuses[#statuses])

section("templates apply selection / queued / zero-cost")

local function make_node(id, opts)
  opts = opts or {}
  local node = {
    id = id,
    children = opts.children or {},
    child_names = opts.child_names or {},
    visible = opts.visible ~= false,
    state = opts.state or "active",
    ctx_id = opts.ctx_id,
    on_click = opts.on_click,
  }
  function node:Id() return self.id end
  function node:Visible() return self.visible end
  function node:CurrentState() return self.state end
  function node:Position() return 0, 0 end
  function node:ChildCount() return #self.children end
  function node:Find(i) return self.children[i + 1] end
  function node:GetContextObjectId()
    return self.ctx_id
  end
  function node:SimulateLClick()
    if type(self.on_click) == "function" then
      self.on_click(self)
    end
  end
  return node
end

local function make_find_uic()
  return function(parent, ...)
    local names = { ... }
    local cur = parent
    for i = 1, #names do
      if cur == nil or cur.child_names == nil then
        return nil
      end
      cur = cur.child_names[names[i]]
    end
    return cur
  end
end

local treasury2 = 700
local click_count = 0
local units_children = {}
local card_node = make_node("recruitment_item", {
  ctx_id = "ctx_sword",
  on_click = function()
    click_count = click_count + 1
    units_children[#units_children + 1] = make_node("QueuedUnit" .. tostring(click_count + 1), {
      ctx_id = "ctx_sword",
    })
  end,
})
local listbox_node = make_node("recruitment_listbox", { children = { card_node } })
local options_node = make_node("recruitment_options", {
  child_names = { recruitment_listbox = listbox_node },
})
local recruitment_docker_node = make_node("recruitment_docker", {
  child_names = { recruitment_options = options_node },
})
local units_node = make_node("units", { children = units_children })
units_children[1] = make_node("LandUnit0")
units_children[2] = make_node("QueuedUnit1", { ctx_id = "ctx_sword" })
local main_units_node = make_node("main_units_panel", {
  child_names = {
    units = units_node,
    recruitment_docker = recruitment_docker_node,
  },
})
local units_panel_node = make_node("units_panel", {
  child_names = { main_units_panel = main_units_node },
})
local root_node = make_node("root", {
  child_names = { units_panel = units_panel_node },
})

local cco_calls_unit_record = 0
local function cco2(class_name, ctx_id)
  if class_name == "CcoMainUnitRecord" then
    cco_calls_unit_record = cco_calls_unit_record + 1
    if ctx_id == "ctx_sword" then
      return {
        Call = function(_, field)
          if field == "Key" then
            return "sword"
          end
          return nil
        end,
      }
    end
  end
  return nil
end

local faction2 = { _human = true, _culture = "empire" }
function faction2:is_null_interface() return false end
function faction2:is_human() return self._human end
function faction2:culture() return self._culture end
function faction2:subculture() return self._culture end
function faction2:treasury() return treasury2 end

local general2 = {}
function general2:is_null_interface() return false end
function general2:get_forename() return "fore_key" end
function general2:get_surname() return "sur_key" end
function general2:faction() return faction2 end
function general2:cqi() return 2001 end
function general2:command_queue_index() return 9001 end

local mf2 = {}
function mf2:is_null_interface() return false end
function mf2:is_armed_citizenry() return false end
function mf2:faction() return faction2 end
function mf2:general_character() return general2 end
function mf2:command_queue_index() return 502 end
function mf2:unit_list() return make_list({ make_unit("inf", "infantry", "sword") }) end

local cm2 = {}
function cm2:get_military_force_by_cqi(cqi)
  if tonumber(cqi) == 502 then return mf2 end
  return nil
end
function cm2:get_character_by_cqi(cqi)
  if tonumber(cqi) == 2001 then return general2 end
  return nil
end
function cm2:callback(fn, delay) fn() end

local selected_cqi2 = 0
local select_calls = {}
local common2 = {
  get_localised_string = common.get_localised_string,
  call_context_command = function(class_name, cqi, command)
    select_calls[#select_calls + 1] = { class = class_name, cqi = cqi, command = command }
    if class_name == "CcoCampaignCharacter" and command == "Select(false)" then
      selected_cqi2 = cqi
    end
  end,
}
local cuim2 = {}
function cuim2:get_char_selected_cqi() return selected_cqi2 end

templates.set_env({
  cm = cm2,
  core = { get_ui_root = function() return root_node end },
  common = common2,
  cuim = cuim2,
  cco = cco2,
  find_uicomponent = make_find_uic(),
  UIComponent = function(x) return x end,
  out = function() end,
})

local army2 = templates.get_army_info(nil, 502)
check("army info resolves char_cqi from general", army2 ~= nil and army2.char_cqi == 2001, army2 and army2.char_cqi)

local statuses2 = {}
templates.apply_template({
  army = army2,
  tpl = { name = "queued-zero-cost", units = { { key = "sword", count = 3 } } },
  is_zh = true,
  on_status = function(msg) statuses2[#statuses2 + 1] = msg end,
})
check("apply selects target char first", #select_calls == 1 and select_calls[1].class == "CcoCampaignCharacter"
  and select_calls[1].cqi == 2001 and select_calls[1].command == "Select(false)", #select_calls)
check("selected cqi updated", selected_cqi2 == 2001, selected_cqi2)
check("queued card deducted so only 1 click", click_count == 1, click_count)
check("unit key cache avoids second cco call", cco_calls_unit_record == 1, cco_calls_unit_record)
check("zero-cost recruit counts slot growth", statuses2[#statuses2] ~= nil
  and statuses2[#statuses2]:match("完成：已加入招募队列 1 队") ~= nil, statuses2[#statuses2])
check("zero-cost recruit grew units container", units_node:ChildCount() == 3, units_node:ChildCount())

local before2 = #statuses2
templates.apply_template({
  army = army2,
  tpl = { name = "satisfied-by-queue", units = { { key = "sword", count = 3 } } },
  is_zh = true,
  on_status = function(msg) statuses2[#statuses2 + 1] = msg end,
})
check("queued units satisfy template", #statuses2 == before2 + 1
  and statuses2[#statuses2]:match("无需补招") ~= nil, statuses2[#statuses2])
check("cache hit across queue scan keeps cco calls 1", cco_calls_unit_record == 1, cco_calls_unit_record)
check("satisfied-by-queue does not reselect", #select_calls == 1, #select_calls)

print(string.format("templates tests: %d passed, %d failed", passed, failed))
return failed
