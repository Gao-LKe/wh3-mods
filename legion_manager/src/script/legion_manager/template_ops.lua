-- 军团管理 业务层：模板服务（template_ops.lua）
-- 职责：军队模板保存/列表/绑定、模板招募与补员（含原版招募卡异步点击）、兵种构成读取。
-- 依赖注入：set_env(env)、init(state, forces)；模板数据持久化由 state.lua 负责。

local M = {}

local env = {}
local unpack_fn = unpack or table.unpack
local active_session_id = 0
local active_session = nil
local unit_key_cache = {}

local STEP_DELAY_MS = 100
local OPEN_DELAY_MS = 200

local function log(msg)
  local out_fn = env.out
  if type(out_fn) == "function" then
    pcall(out_fn, "[legion_manager][template_ops] " .. tostring(msg))
  end
end

local function safe_call(fn, ...)
  local ok, res = pcall(fn, ...)
  if ok then
    return res
  end
  return nil
end

-- cqi <= 0 一律视为无效
local function valid_cqi(v)
  local n = tonumber(v)
  if n == nil or n ~= n or n <= 0 then
    return nil
  end
  return n
end

-- 统一的安全 find_uicomponent 包装：查找不存在或底层抛错时返回 nil
local function find_uic(root, ...)
  local find_fn = env.find_uicomponent
  if type(find_fn) ~= "function" then
    return nil
  end
  return safe_call(find_fn, root, ...)
end

local function clear_active_session(session_id)
  if active_session ~= nil and active_session.id == session_id then
    active_session = nil
  end
end

local function is_null_interface(obj)
  if obj == nil then
    return true
  end
  local v = safe_call(function()
    return obj:is_null_interface()
  end)
  return v == true
end

local function schedule(fn, delay_ms)
  local ms = delay_ms or 0
  local core = env.core
  local cm = env.cm
  local tm = core ~= nil and core.get_tm ~= nil and safe_call(function()
    return core:get_tm()
  end) or nil
  if tm ~= nil and type(tm.real_callback) == "function" then
    local ok = pcall(function()
      tm:real_callback(fn, ms)
    end)
    if ok then
      return
    end
  end
  if cm ~= nil and type(cm.real_callback) == "function" then
    local ok = pcall(function()
      cm:real_callback(fn, ms)
    end)
    if ok then
      return
    end
  end
  if cm ~= nil and type(cm.callback) == "function" then
    local ok = pcall(function()
      cm:callback(fn, math.max(0.05, ms / 1000))
    end)
    if ok then
      return
    end
  end
  fn()
end

function M.set_env(new_env)
  env = new_env or {}
  unit_key_cache = {}
end

function M.cancel()
  active_session_id = active_session_id + 1
  active_session = nil
end

-- 仅取消目标军队的模板招募会话；成功取消时通过原会话 on_status 提示并刷新 UI
function M.cancel_for_force(mf_cqi)
  local target_mf = valid_cqi(mf_cqi)
  if target_mf == nil or active_session == nil or active_session.mf_cqi ~= target_mf then
    return false
  end
  local session = active_session
  active_session_id = active_session_id + 1
  active_session = nil
  if type(session.on_status) == "function" then
    local msg = session.is_zh
      and "该军队已裁撤，模板招募已停止"
      or "Army disbanded; template recruitment stopped"
    pcall(session.on_status, msg)
  end
  return true
end

-- ---------------- 军队与兵种读取 ----------------

-- 判断单位是否为领主或英雄（兼容原版与第三方 Mod 英雄）
local function is_character_unit(unit)
  if unit == nil then
    return true
  end
  local uclass = safe_call(function()
    return unit:unit_class()
  end)
  if uclass == "com" then
    return true
  end
  local ucat = safe_call(function()
    return unit:unit_category()
  end)
  if ucat == "character" or ucat == "hero" then
    return true
  end
  local cco = env.cco
  local ucqi = safe_call(function()
    return unit:cqi()
  end)
  if ucqi ~= nil and cco ~= nil then
    local has_char_ctx = safe_call(function()
      local cu = cco("CcoCampaignUnit", tostring(ucqi))
      if cu == nil then
        return false
      end
      local ch = cu:Call("CharacterContext")
      return ch ~= nil and ch ~= false and tostring(ch) ~= ""
    end)
    if has_char_ctx then
      return true
    end
  end
  return false
end

function M.get_unit_display_name(unit_key)
  if type(unit_key) ~= "string" or unit_key == "" then
    return ""
  end
  local cco = env.cco
  if cco ~= nil then
    local name = safe_call(function()
      local rec = cco("CcoMainUnitRecord", unit_key)
      if rec ~= nil then
        return rec:Call("Name")
      end
      return nil
    end)
    if type(name) == "string" and name ~= "" and name:match("^cco %(") == nil then
      return name
    end
  end
  local common = env.common
  if common ~= nil and type(common.get_localised_string) == "function" then
    local loc = safe_call(function()
      return common.get_localised_string("land_units_onscreen_name_" .. unit_key)
    end)
    if type(loc) == "string" and loc ~= "" and loc:match("^land_units_onscreen_name_") == nil then
      return loc
    end
  end
  return tostring(unit_key)
end

local function localised_char_name(character)
  local common = env.common
  if character == nil or common == nil or type(common.get_localised_string) ~= "function" then
    return ""
  end
  local fn_str = safe_call(function()
    return common.get_localised_string(character:get_forename())
  end) or ""
  local sn_str = safe_call(function()
    return common.get_localised_string(character:get_surname())
  end) or ""
  local name
  if fn_str ~= "" and sn_str ~= "" then
    name = fn_str .. " " .. sn_str
  else
    name = (fn_str ~= "" and fn_str) or sn_str
  end
  return name:match("^%s*(.-)%s*$") or ""
end

-- 获取成员军队信息：优先按 mf_cqi 取 military force，再补 character/faction/culture
function M.get_army_info(char_cqi, mf_cqi)
  local cm = env.cm
  if cm == nil then
    return nil
  end
  local mf = nil
  local target_mf = valid_cqi(mf_cqi)
  if target_mf ~= nil and type(cm.get_military_force_by_cqi) == "function" then
    mf = safe_call(function()
      return cm:get_military_force_by_cqi(target_mf)
    end)
  end
  local character = nil
  local query_char_cqi = valid_cqi(char_cqi)
  if query_char_cqi ~= nil and type(cm.get_character_by_cqi) == "function" then
    character = safe_call(function()
      return cm:get_character_by_cqi(query_char_cqi)
    end)
  end
  if is_null_interface(character) then
    character = nil
  end
  if is_null_interface(mf) then
    mf = nil
  end
  if mf == nil and character ~= nil then
    if safe_call(function()
      return character:has_military_force()
    end) then
      mf = safe_call(function()
        return character:military_force()
      end)
      if is_null_interface(mf) then
        mf = nil
      end
    end
  end
  if mf == nil then
    return nil
  end
  if safe_call(function()
    return mf:is_armed_citizenry()
  end) then
    return nil
  end
  local general = safe_call(function()
    return mf:general_character()
  end)
  if is_null_interface(general) then
    general = nil
  end
  if character == nil then
    character = general
  end
  local faction = nil
  if mf ~= nil then
    faction = safe_call(function()
      return mf:faction()
    end)
  end
  if is_null_interface(faction) and character ~= nil then
    faction = safe_call(function()
      return character:faction()
    end)
  end
  if is_null_interface(faction) then
    faction = nil
  end
  if faction ~= nil and safe_call(function()
    return faction:is_human()
  end) == false then
    return nil
  end
  local culture = faction ~= nil and safe_call(function()
    return faction:culture()
  end) or ""
  if type(culture) ~= "string" or culture == "" then
    culture = faction ~= nil and safe_call(function()
      return faction:subculture()
    end) or ""
  end
  if type(culture) ~= "string" then
    culture = ""
  end
  local resolved_mf_cqi = target_mf
  if resolved_mf_cqi == nil then
    resolved_mf_cqi = valid_cqi(safe_call(function()
      return mf:command_queue_index()
    end))
  end
  local resolved_char_cqi = valid_cqi(char_cqi)
  if resolved_char_cqi == nil and (character ~= nil or general ~= nil) then
    local char_obj = character or general
    resolved_char_cqi = valid_cqi(safe_call(function()
      return char_obj:cqi()
    end))
    if resolved_char_cqi == nil then
      resolved_char_cqi = valid_cqi(safe_call(function()
        return char_obj:command_queue_index()
      end))
    end
  end
  return {
    mf = mf,
    mf_cqi = resolved_mf_cqi,
    char_cqi = resolved_char_cqi or 0,
    character = character,
    general = general,
    faction = faction,
    culture = culture,
    lord_name = localised_char_name(character or general),
  }
end

-- 读取普通兵种构成（排除领主与英雄）
function M.read_army_composition(army_or_mf)
  local mf = army_or_mf
  if type(army_or_mf) == "table" and army_or_mf.mf ~= nil then
    mf = army_or_mf.mf
  end
  local counts = {}
  local ordered_keys = {}
  local total = 0
  if is_null_interface(mf) then
    return { counts = counts, ordered = {}, total = 0 }
  end
  local unit_list = safe_call(function()
    return mf:unit_list()
  end)
  if unit_list == nil then
    return { counts = counts, ordered = {}, total = 0 }
  end
  local num = tonumber(safe_call(function()
    return unit_list:num_items()
  end)) or 0
  for i = 0, num - 1 do
    local unit = safe_call(function()
      return unit_list:item_at(i)
    end)
    if unit == nil then
      unit = safe_call(function()
        return unit_list:item(i)
      end)
    end
    if unit ~= nil and not is_null_interface(unit) and not is_character_unit(unit) then
      local uk = safe_call(function()
        return unit:unit_key()
      end)
      if type(uk) == "string" and uk ~= "" then
        if counts[uk] == nil then
          counts[uk] = 0
          ordered_keys[#ordered_keys + 1] = uk
        end
        counts[uk] = counts[uk] + 1
        total = total + 1
      end
    end
  end
  local ordered = {}
  for i = 1, #ordered_keys do
    local uk = ordered_keys[i]
    ordered[#ordered + 1] = { key = uk, count = counts[uk] }
  end
  return { counts = counts, ordered = ordered, total = total }
end

function M.format_composition_summary(units_ordered, max_items, is_zh)
  if type(units_ordered) ~= "table" or #units_ordered == 0 then
    return is_zh and "（无普通兵种）" or "(No regular units)"
  end
  local parts = {}
  local limit = max_items or #units_ordered
  for i = 1, math.min(#units_ordered, limit) do
    local item = units_ordered[i]
    local name = M.get_unit_display_name(item.key)
    parts[#parts + 1] = string.format("%s x%d", name, tonumber(item.count) or 0)
  end
  if #units_ordered > limit then
    if is_zh then
      parts[#parts + 1] = string.format("...等共 %d 种", #units_ordered)
    else
      parts[#parts + 1] = string.format("... (%d types)", #units_ordered)
    end
  end
  return table.concat(parts, "\n")
end

function M.next_default_name(culture, lord_name, existing_list, is_zh)
  local used = {}
  local list = type(existing_list) == "table" and existing_list or {}
  for i = 1, #list do
    used[list[i].name] = true
  end
  local idx = #list + 1
  local prefix = tostring(lord_name or ""):match("^%s*(.-)%s*$") or ""
  while true do
    local name
    if is_zh then
      if prefix ~= "" then
        name = prefix .. " 模板 #" .. tostring(idx)
      else
        name = "军队模板 #" .. tostring(idx)
      end
    else
      if prefix ~= "" then
        name = prefix .. " Template #" .. tostring(idx)
      else
        name = "Army Template #" .. tostring(idx)
      end
    end
    if used[name] == nil then
      return name
    end
    idx = idx + 1
  end
end

-- ---------------- 模板招募引擎 ----------------

local function get_recruitment_button()
  local core = env.core
  local root = core ~= nil and safe_call(function()
    return core:get_ui_root()
  end) or nil
  if root == nil or env.find_uicomponent == nil then
    return nil
  end
  local paths = {
    { "hud_center_docker", "hud_center", "button_recruitment" },
    { "hud_campaign", "hud_center", "button_group_army", "button_recruitment" },
    { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army", "button_recruitment" },
    { "button_recruitment" },
  }
  for i = 1, #paths do
    local btn = find_uic(root, unpack_fn(paths[i]))
    if btn ~= nil then
      return btn
    end
  end
  return nil
end

local function get_recruitment_options()
  local core = env.core
  local root = core ~= nil and safe_call(function()
    return core:get_ui_root()
  end) or nil
  if root == nil or env.find_uicomponent == nil then
    return nil
  end
  local units_panel = find_uic(root, "units_panel")
  if units_panel == nil then
    return nil
  end
  local main_panel = find_uic(units_panel, "main_units_panel") or units_panel
  return find_uic(main_panel, "recruitment_docker", "recruitment_options")
end

local function is_recruitment_panel_open()
  local ro = get_recruitment_options()
  if ro == nil or safe_call(function()
    return ro:Visible()
  end) ~= true then
    return false
  end
  local lb = find_uic(ro, "recruitment_listbox")
  return lb ~= nil and safe_call(function()
    return lb:Visible()
  end) == true
end

local function get_card_unit_key(card)
  if card == nil or type(card.GetContextObjectId) ~= "function" then
    return nil
  end
  local ctx_id = safe_call(function()
    return card:GetContextObjectId("CcoMainUnitRecord")
  end)
  if type(ctx_id) ~= "string" or ctx_id == "" then
    return nil
  end
  if unit_key_cache[ctx_id] ~= nil then
    return unit_key_cache[ctx_id]
  end
  local cco = env.cco
  if cco ~= nil then
    local key = safe_call(function()
      local rec = cco("CcoMainUnitRecord", ctx_id)
      if rec ~= nil then
        return rec:Call("Key")
      end
      return nil
    end)
    if type(key) == "string" and key ~= "" and key:match("^cco %(") == nil then
      unit_key_cache[ctx_id] = key
      return key
    end
  end
  return tostring(ctx_id)
end

local function inspect_units_panel_queue()
  local core = env.core
  local root = core ~= nil and safe_call(function()
    return core:get_ui_root()
  end) or nil
  if root == nil or env.find_uicomponent == nil then
    return nil, {}
  end
  local units_panel = find_uic(root, "units_panel")
  if units_panel == nil then
    return nil, {}
  end
  local main_panel = find_uic(units_panel, "main_units_panel")
  local container = nil
  if main_panel ~= nil then
    container = find_uic(main_panel, "units")
  end
  if container == nil then
    container = find_uic(units_panel, "units")
  end
  if container == nil then
    return nil, {}
  end
  local slot_count = tonumber(safe_call(function()
    return container:ChildCount()
  end))
  if slot_count == nil then
    return nil, {}
  end
  local queued_counts = {}
  local UIComp = env.UIComponent
  for i = 0, slot_count - 1 do
    local addr = safe_call(function()
      return container:Find(i)
    end)
    local child = addr
    if addr ~= nil and UIComp ~= nil then
      child = safe_call(function()
        return UIComp(addr)
      end) or addr
    end
    if child ~= nil then
      local raw_id = safe_call(function()
        return child:Id()
      end) or ""
      local low_id = tostring(raw_id):lower()
      if low_id:match("^landunit") == nil and low_id:match("^agentunit") == nil then
        if low_id:match("^queuedunit") ~= nil or low_id:match("^temp_merc_") ~= nil then
          if safe_call(function()
            return child:Visible()
          end) == true then
            local uk = get_card_unit_key(child)
            if uk ~= nil then
              queued_counts[uk] = (queued_counts[uk] or 0) + 1
            end
          end
        end
      end
    end
  end
  return slot_count, queued_counts
end

local function is_card_recruitable(card)
  if card == nil or safe_call(function()
    return card:Visible()
  end) ~= true then
    return false
  end
  local state = safe_call(function()
    return card:CurrentState()
  end) or ""
  if state == "inactive" or state == "locked" or state == "disabled" then
    return false
  end
  local locked_icon = find_uic(card, "icon_locked")
  if locked_icon ~= nil and safe_call(function()
    return locked_icon:Visible()
  end) then
    return false
  end
  return true
end

local SKIP_SUBTREES = {
  hslider = true,
  vslider = true,
  header = true,
  title_docker = true,
  title_plaque = true,
  footer = true,
  frame = true,
  better_recruit_filter_bar = true,
}

local EMPTY_CARDS = {}

-- 扫描一次招募列表，返回 unit_key -> cards 映射；单次 apply_template 内复用，点击后失效重建
local function collect_cards_by_unit()
  local cards_by_key = {}
  local ro = get_recruitment_options()
  if ro == nil or safe_call(function()
    return ro:Visible()
  end) ~= true then
    return cards_by_key
  end
  local listbox = find_uic(ro, "recruitment_listbox")
  if listbox == nil or safe_call(function()
    return listbox:Visible()
  end) ~= true then
    return cards_by_key
  end
  local UIComp = env.UIComponent
  local function add_card(uk, entry)
    local list = cards_by_key[uk]
    if list == nil then
      list = {}
      cards_by_key[uk] = list
    end
    list[#list + 1] = entry
  end
  local function scan(node, in_global, parent_id, depth)
    if node == nil or depth > 24 then
      return
    end
    if safe_call(function()
      return node:Visible()
    end) ~= true then
      return
    end
    local raw_id = safe_call(function()
      return node:Id()
    end) or ""
    local nid = tostring(raw_id):lower()
    if SKIP_SUBTREES[nid] or nid:sub(1, 16) == "dont_recruit_ov_" then
      return
    end
    local is_glob = in_global or (nid:match("global") ~= nil)
    local is_card_candidate = (nid == "recruitment_item")
      or (nid:match("_recruitable") ~= nil)
      or (parent_id == "list_box" and nid ~= "list_clip" and nid ~= "list_box"
        and nid:match("pool") == nil and nid:match("list") == nil
        and nid:match("slider") == nil and nid:match("header") == nil)
    if is_card_candidate then
      local uk = get_card_unit_key(node)
      if uk ~= nil then
        if is_card_recruitable(node) then
          local ok_p, _, y = pcall(function()
            return node:Position()
          end)
          add_card(uk, {
            card = node,
            is_global = is_glob,
            y = (ok_p and tonumber(y)) or 0,
          })
        end
        return
      end
    end
    local count = tonumber(safe_call(function()
      return node:ChildCount()
    end)) or 0
    for i = 0, count - 1 do
      local addr = safe_call(function()
        return node:Find(i)
      end)
      local child = addr
      if addr ~= nil and UIComp ~= nil then
        child = safe_call(function()
          return UIComp(addr)
        end) or addr
      end
      if child ~= nil then
        scan(child, is_glob, nid, depth + 1)
      end
    end
  end
  scan(listbox, false, "recruitment_options", 0)
  for _, list in pairs(cards_by_key) do
    table.sort(list, function(a, b)
      if a.is_global ~= b.is_global then
        return not a.is_global
      end
      return a.y < b.y
    end)
  end
  return cards_by_key
end

-- 对指定己方军队应用模板：按局部/全局招募卡异步点击补齐差额
function M.apply_template(opts)
  opts = type(opts) == "table" and opts or {}
  local army = opts.army
  local tpl = opts.tpl
  local is_zh = opts.is_zh == true
  local on_status = type(opts.on_status) == "function" and opts.on_status or function() end
  local function T(zh, en)
    return is_zh and zh or en
  end

  if army == nil or army.mf == nil or is_null_interface(army.mf) then
    on_status(T("未选中有效的己方野战军队", "No valid player field army selected"))
    return
  end
  if type(tpl) ~= "table" or type(tpl.units) ~= "table" then
    on_status(T("模板数据无效", "Invalid template data"))
    return
  end

  active_session_id = active_session_id + 1
  local my_session = active_session_id
  local target_char_cqi = valid_cqi(opts.char_cqi) or valid_cqi(army.char_cqi) or 0
  local target_mf_cqi = valid_cqi(opts.mf_cqi) or valid_cqi(army.mf_cqi)
    or valid_cqi(safe_call(function()
      return army.mf:command_queue_index()
    end)) or 0
  if target_mf_cqi > 0 then
    active_session = {
      id = my_session,
      mf_cqi = target_mf_cqi,
      is_zh = is_zh,
      on_status = on_status,
    }
  else
    active_session = nil
  end

  local function end_session()
    clear_active_session(my_session)
  end

  local function report_chain_error(err)
    log("template chain error: " .. tostring(err))
    pcall(on_status, "Error: " .. tostring(err))
    end_session()
  end

  local function guarded(fn)
    return function()
      if my_session ~= active_session_id then
        return
      end
      local ok, err = pcall(fn)
      if not ok then
        report_chain_error(err)
      end
    end
  end

  local function proceed()
    if my_session ~= active_session_id then
      return
    end
    local comp = M.read_army_composition(army.mf)
    local _, queued_counts = inspect_units_panel_queue()
    local todo_queue = {}
    for i = 1, #tpl.units do
      local item = tpl.units[i]
      local have = (comp.counts[item.key] or 0) + (queued_counts[item.key] or 0)
      local need = (tonumber(item.count) or 0) - have
      for _ = 1, need do
        todo_queue[#todo_queue + 1] = item.key
      end
    end
    if #todo_queue == 0 then
      end_session()
      on_status(T("当前军队已满足该模板，无需补招", "Army already matches template"))
      return
    end

    local panel_open = is_recruitment_panel_open()
    if not panel_open then
      local btn = get_recruitment_button()
      if btn == nil or safe_call(function()
        return btn:Visible()
      end) ~= true then
        end_session()
        on_status(T("当前军队无法打开招募栏（可能位于不可招募状态）", "Cannot open recruitment panel for this army"))
        return
      end
      local st = safe_call(function()
        return btn:CurrentState()
      end) or ""
      if st == "inactive" or st == "locked" or st == "disabled" then
        end_session()
        on_status(T("当前不可招募（可能位于敌方领土、海上或处于不可招募姿态）",
          "Cannot recruit right now (enemy territory, at sea, or invalid stance)"))
        return
      end
    end

    local recruited_count = 0
    local skipped_count = 0
    local failed_keys = {}
    local idx = 1
    local cards_cache = nil

    local function get_cards_for_unit(uk)
      if cards_cache == nil then
        cards_cache = collect_cards_by_unit()
      end
      return cards_cache[uk] or EMPTY_CARDS
    end

    local function finish()
      if my_session ~= active_session_id then
        return
      end
      end_session()
      if recruited_count > 0 and skipped_count == 0 then
        on_status(T(
          string.format("完成：已加入招募队列 %d 队", recruited_count),
          string.format("Done: queued %d unit(s)", recruited_count)
        ))
      elseif recruited_count > 0 and skipped_count > 0 then
        on_status(T(
          string.format("已加入队列 %d 队，尚缺 %d 队（槽位/资金/建筑不足或已满编）", recruited_count, skipped_count),
          string.format("Queued %d, %d missing (slots/funds/buildings/cap)", recruited_count, skipped_count)
        ))
      else
        on_status(T(
          "未能招募任何兵种（可能资金/槽位/建筑不足，或当前区域无对应兵种）",
          "Could not recruit any units (insufficient funds/slots/buildings)"
        ))
      end
      log(string.format("template '%s' done: recruited=%d skipped=%d", tostring(tpl.name), recruited_count, skipped_count))
    end

    local run_step
    local function step(try_global_only)
      if my_session ~= active_session_id then
        return
      end
      if idx > #todo_queue then
        finish()
        return
      end
      if not is_recruitment_panel_open() then
        end_session()
        on_status(T("招募栏已关闭，已停止自动招募", "Recruitment panel closed; stopped"))
        return
      end
      local uk = todo_queue[idx]
      if failed_keys[uk] then
        skipped_count = skipped_count + 1
        idx = idx + 1
        run_step(false)
        return
      end
      local candidates = get_cards_for_unit(uk)
      local chosen = nil
      local has_global_fallback = false
      for i = 1, #candidates do
        local entry = candidates[i]
        if try_global_only then
          if entry.is_global then
            chosen = entry
            break
          end
        else
          if chosen == nil then
            chosen = entry
          elseif entry.is_global then
            has_global_fallback = true
          end
        end
      end
      if chosen == nil then
        log(string.format("step[%d/%d] uk=%s no recruitable card (candidates=%d)",
          idx, #todo_queue, tostring(uk), #candidates))
        failed_keys[uk] = true
        skipped_count = skipped_count + 1
        idx = idx + 1
        run_step(false)
        return
      end

      local before_slots = select(1, inspect_units_panel_queue())
      local before_treasury = safe_call(function()
        return army.faction:treasury()
      end) or 0
      local clicked = safe_call(function()
        chosen.card:SimulateLClick()
        return true
      end)
      -- 点击后招募队列/可用卡状态可能变化，失效缓存
      cards_cache = nil
      if not clicked then
        if not try_global_only and not chosen.is_global and has_global_fallback then
          run_step(true)
        else
          failed_keys[uk] = true
          skipped_count = skipped_count + 1
          idx = idx + 1
          run_step(false)
        end
        return
      end
      schedule(guarded(function()
        local after_slots = select(1, inspect_units_panel_queue())
        local after_treasury = safe_call(function()
          return army.faction:treasury()
        end) or before_treasury
        local slot_grew = before_slots ~= nil and after_slots ~= nil and after_slots > before_slots
        if slot_grew or after_treasury < before_treasury then
          recruited_count = recruited_count + 1
          idx = idx + 1
          run_step(false)
        elseif not try_global_only and not chosen.is_global and has_global_fallback then
          run_step(true)
        else
          failed_keys[uk] = true
          skipped_count = skipped_count + 1
          idx = idx + 1
          run_step(false)
        end
      end), STEP_DELAY_MS)
    end
    run_step = guarded(step)

    on_status(T(
      string.format("正在按模板补招（共需 %d 队）...", #todo_queue),
      string.format("Recruiting from template (%d needed)...", #todo_queue)
    ))

    if panel_open then
      schedule(guarded(function()
        step(false)
      end), 10)
    else
      schedule(guarded(function()
        local btn = get_recruitment_button()
        if btn ~= nil then
          safe_call(function()
            btn:SimulateLClick()
          end)
        end
        schedule(guarded(function()
          if not is_recruitment_panel_open() then
            end_session()
            on_status(T("无法打开招募栏（当前可能处于不可招募状态）", "Failed to open recruitment panel"))
            return
          end
          step(false)
        end), OPEN_DELAY_MS)
      end), 10)
    end
  end
  local run_proceed = guarded(proceed)

  local cuim = env.cuim
  local has_sel_reader = cuim ~= nil and type(cuim.get_char_selected_cqi) == "function"
  local function read_selected_cqi()
    if not has_sel_reader then
      return nil
    end
    return valid_cqi(safe_call(function()
      return cuim:get_char_selected_cqi()
    end))
  end
  local function select_target_cqi()
    if target_char_cqi > 0 and env.common ~= nil and type(env.common.call_context_command) == "function" then
      safe_call(function()
        env.common.call_context_command("CcoCampaignCharacter", target_char_cqi, "Select(false)")
      end)
    end
  end

  local cur_sel = read_selected_cqi()
  if target_char_cqi > 0 and env.common ~= nil and type(env.common.call_context_command) == "function" and cur_sel ~= target_char_cqi then
    select_target_cqi()
  end

  if not has_sel_reader then
    run_proceed()
    return
  end
  if target_char_cqi <= 0 then
    end_session()
    on_status(T("无法确定目标角色，已停止模板招募", "Could not determine target character; template recruitment stopped"))
    return
  end
  if read_selected_cqi() == target_char_cqi then
    run_proceed()
    return
  end

  local attempts = 0
  local run_wait
  local function wait_for_selection()
    if my_session ~= active_session_id then
      return
    end
    attempts = attempts + 1
    select_target_cqi()
    if read_selected_cqi() == target_char_cqi then
      run_proceed()
      return
    end
    if attempts >= 10 then
      end_session()
      on_status(T("无法选中目标角色，请先手动选中该军队后重试", "Failed to select target character; select the army and retry"))
      return
    end
    schedule(run_wait, 80)
  end
  run_wait = guarded(wait_for_selection)
  schedule(run_wait, 80)
end


-- ---------------- 模板业务动作（供 UI 调用） ----------------

local state_ref = nil

function M.init(state_module, forces_module)
  state_ref = state_module
end

function M.get_force_army(char_cqi, mf_cqi)
  local ok, army = pcall(M.get_army_info, char_cqi, mf_cqi)
  if ok and type(army) == "table" then
    return army
  end
  return nil
end

function M.default_template_name(mf_cqi, char_cqi, is_zh)
  local army = M.get_force_army(char_cqi, mf_cqi)
  if army == nil then
    return nil
  end
  local list = {}
  if state_ref ~= nil and type(state_ref.list_templates) == "function" then
    local ok, res = pcall(state_ref.list_templates, army.culture)
    if ok and type(res) == "table" then
      list = res
    end
  end
  if type(M.next_default_name) == "function" then
    local ok, name = pcall(M.next_default_name, army.culture, army.lord_name, list, is_zh == true)
    if ok and type(name) == "string" and name ~= "" then
      return name
    end
  end
  return is_zh and "军队模板 #1" or "Army Template #1"
end

-- 返回当前军队、该文化模板列表（带已绑定标记由 UI 比对）与当前绑定模板 id
function M.list_for_army(mf_cqi, char_cqi)
  local army = M.get_force_army(char_cqi, mf_cqi)
  if army == nil then
    return nil, {}, nil
  end
  local list = {}
  if state_ref ~= nil and type(state_ref.list_templates) == "function" then
    local ok, res = pcall(state_ref.list_templates, army.culture)
    if ok and type(res) == "table" then
      list = res
    end
  end
  local bound_tid = nil
  if state_ref ~= nil and type(state_ref.get_template_binding) == "function" then
    local ok_b, binding = pcall(state_ref.get_template_binding, mf_cqi)
    if ok_b and type(binding) == "table" then
      bound_tid = binding.template_id
    end
  end
  return army, list, bound_tid
end

function M.bind_template(mf_cqi, template_id)
  if state_ref == nil or type(state_ref.bind_template) ~= "function" then
    return false
  end
  local ok, res = pcall(state_ref.bind_template, mf_cqi, template_id)
  return ok and res ~= nil and res ~= false
end

function M.unbind_template(mf_cqi)
  if state_ref == nil or type(state_ref.unbind_template) ~= "function" then
    return false
  end
  local ok, res = pcall(state_ref.unbind_template, mf_cqi)
  return ok and res == true
end

function M.remove_template(template_id)
  if state_ref == nil or type(state_ref.remove_template) ~= "function" then
    return false
  end
  local ok, res = pcall(state_ref.remove_template, template_id)
  return ok and res == true
end

function M.get_bound_template(mf_cqi)
  if state_ref == nil or type(state_ref.get_template_binding) ~= "function" then
    return nil
  end
  if type(state_ref.get_template) ~= "function" then
    return nil
  end
  local ok_b, binding = pcall(state_ref.get_template_binding, mf_cqi)
  if not ok_b or type(binding) ~= "table" or binding.template_id == nil then
    return nil
  end
  local ok_t, tpl = pcall(state_ref.get_template, binding.template_id)
  if ok_t and type(tpl) == "table" then
    return tpl
  end
  return nil
end

-- 保存当前军队为模板：返回 ok, { saved = {...} } 或 ok=false, { err_key = "..." }
function M.save_template_from_army(mf_cqi, char_cqi, name)
  local army = M.get_force_army(char_cqi, mf_cqi)
  if army == nil then
    return false, { err_key = "menu_invalid_army" }
  end
  local comp = nil
  if type(M.read_army_composition) == "function" then
    local ok, res = pcall(M.read_army_composition, army.mf)
    if ok and type(res) == "table" then
      comp = res
    end
  end
  if comp == nil or (tonumber(comp.total) or 0) <= 0 then
    return false, { err_key = "status_template_no_units" }
  end
  local saved = nil
  if state_ref ~= nil and type(state_ref.save_template) == "function" then
    local ok, res = pcall(state_ref.save_template, army.culture, name, comp.ordered)
    if ok and type(res) == "table" then
      saved = res
    end
  end
  if saved == nil then
    return false, { err_key = "status_template_save_failed" }
  end
  return true, { saved = saved }
end

-- 对指定军队应用模板（模板招募/补员）：异步状态通过 opts.on_status 回调返回
function M.apply_for_force(mf_cqi, char_cqi, tpl, opts)
  opts = type(opts) == "table" and opts or {}
  local army = M.get_force_army(char_cqi, mf_cqi)
  if army == nil then
    return false, { err_key = "menu_invalid_army" }
  end
  local effective_char_cqi = valid_cqi(char_cqi) or valid_cqi(army.char_cqi) or 0
  local effective_mf_cqi = valid_cqi(mf_cqi) or valid_cqi(army.mf_cqi) or 0
  local ok_apply, err_apply = pcall(M.apply_template, {
    army = army,
    tpl = tpl,
    char_cqi = effective_char_cqi,
    mf_cqi = effective_mf_cqi,
    is_zh = opts.is_zh == true,
    on_status = opts.on_status,
  })
  if not ok_apply then
    return false, { error = tostring(err_apply) }
  end
  return true, {}
end

return M
