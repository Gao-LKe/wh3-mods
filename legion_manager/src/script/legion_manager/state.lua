-- 军团管理 状态核心（Single Source of Truth + Single Writer）
-- 运行时主存 store + 反向索引 mf_to_legion；所有写操作均通过本模块 Mutation API 完成。
-- 本模块由入口脚本 require 加载，不依赖全局对象，环境由 set_env(env) 注入。

-- 多路径安全加载 json 模块（兼容 WH3 各运行环境与测试）
local function load_json_module()
  local names = {
    "script.legion_manager.json",
    "script/legion_manager/json",
    "legion_manager.json",
  }
  if type(require) == "function" then
    for i = 1, #names do
      local ok, mod = pcall(require, names[i])
      if ok and type(mod) == "table" then
        return mod
      end
    end
  end
  local ok_file, chunk = pcall(loadfile, "script/legion_manager/json.lua")
  if ok_file and type(chunk) == "function" then
    local ok_run, mod = pcall(chunk)
    if ok_run and type(mod) == "table" then
      return mod
    end
  end
  return nil
end

local json = load_json_module()

local M = {}

local env = {}
local on_change_cb = nil
local injected_force_provider = nil
local last_snapshot = nil
-- 军队重属性缓存（mf_cqi -> { leader_name, portrait_path, unit_count, unit_capacity, strength, upkeep, ap_percent, hp_percent, char_cqi }）
local force_detail_cache = {}
-- 已下达裁撤但引擎尚未同步移除的军队（mf_cqi -> { char_cqi, checks }）
local pending_disband = {}
local PENDING_DISBAND_MAX_CHECKS = 20
local MAX_CHAIN_PROVINCES = 64

local function normalize_chain_provinces(chain, current_province_key)
  local out = {}
  if type(chain) ~= "table" then
    return out
  end
  local seen = {}
  for i = 1, #chain do
    local pk = chain[i]
    if type(pk) == "string" and pk ~= "" and pk ~= current_province_key and not seen[pk] then
      seen[pk] = true
      out[#out + 1] = pk
      if #out >= MAX_CHAIN_PROVINCES then
        break
      end
    end
  end
  return out
end

local function copy_string_array(arr)
  local out = {}
  if type(arr) == "table" then
    for i = 1, #arr do
      out[i] = arr[i]
    end
  end
  return out
end

local function new_directive(mode, province_key, target_kind, target_id, target_char_cqi, chain_provinces)
  return {
    mode = mode or "none",
    province_key = province_key,
    target_kind = target_kind,
    target_id = target_id,
    target_char_cqi = target_char_cqi,
    chain_provinces = copy_string_array(chain_provinces),
  }
end

local function empty_directive()
  return new_directive("none")
end

local function copy_directive(d)
  if type(d) ~= "table" then
    return empty_directive()
  end
  return new_directive(d.mode or "none", d.province_key, d.target_kind, d.target_id, d.target_char_cqi,
    normalize_chain_provinces(d.chain_provinces, d.province_key))
end

local function array_copy(arr)
  local out = {}
  if type(arr) == "table" then
    for i = 1, #arr do
      out[i] = arr[i]
    end
  end
  return out
end

local function new_empty_store(faction_key)
  return {
    version = 1,
    faction_key = faction_key or "",
    next_legion_id = 1,
    legion_order = {},
    legions = {},
    post_battle_legion_id = nil,
    next_template_id = 1,
    templates = {},
    template_bindings = {},
  }
end

local store = new_empty_store("")
local mf_to_legion = {}

local function notify_change()
  if type(on_change_cb) == "function" then
    pcall(on_change_cb)
  end
end

local function to_int(v)
  if type(v) == "number" then
    if v == math.floor(v) then
      return v
    end
    return nil
  elseif type(v) == "string" then
    local n = tonumber(v)
    if n ~= nil and n == math.floor(n) then
      return n
    end
  end
  return nil
end

local function sanitize_template_text(s)
  s = tostring(s or "")
  s = s:gsub("[\t\r\n]+", " ")
  s = s:match("^%s*(.-)%s*$") or ""
  return s
end

local function normalize_template_units(units_ordered)
  local out = {}
  if type(units_ordered) ~= "table" then
    return out
  end
  for i = 1, #units_ordered do
    local item = units_ordered[i]
    if type(item) == "table" then
      local key = sanitize_template_text(item.key)
      local count = to_int(item.count)
      if key ~= "" and count ~= nil and count > 0 then
        out[#out + 1] = { key = key, count = count }
      end
    end
  end
  return out
end

local function calc_template_total(units)
  local total = 0
  for i = 1, #(units or {}) do
    total = total + (to_int(units[i].count) or 0)
  end
  return total
end

local function copy_template(tpl)
  if type(tpl) ~= "table" then
    return nil
  end
  local units = {}
  for i = 1, #(tpl.units or {}) do
    units[i] = { key = tpl.units[i].key, count = tpl.units[i].count }
  end
  return {
    id = tpl.id,
    culture = tpl.culture,
    name = tpl.name,
    units = units,
    total = tpl.total or calc_template_total(units),
  }
end

local function find_member_index(members, mf)
  for i = 1, #members do
    if members[i] == mf then
      return i
    end
  end
  return nil
end

local function get_legion_raw(id)
  local lid = to_int(id)
  if lid == nil then
    return nil
  end
  return store.legions[lid]
end

-- 移除成员后维护主帅与索引（不负责 notify）
local function remove_member_internal(legion, mf)
  local idx = find_member_index(legion.members, mf)
  if idx == nil then
    return false
  end
  table.remove(legion.members, idx)
  if mf_to_legion[mf] == legion.id then
    mf_to_legion[mf] = nil
  end
  if legion.leader_mf_cqi == nil or find_member_index(legion.members, legion.leader_mf_cqi) == nil then
    legion.leader_mf_cqi = legion.members[1]
  end
  return true
end

local VALID_LEGION_MODES = { none = true, garrison = true, attack = true, conquer = true }

local function normalize_legion_directive(d)
  if type(d) ~= "table" then
    return empty_directive()
  end
  local mode = d.mode
  if type(mode) ~= "string" or not VALID_LEGION_MODES[mode] then
    mode = "none"
  end
  if mode == "none" then
    return empty_directive()
  elseif mode == "garrison" then
    return new_directive("garrison", d.province_key, nil, nil, nil)
  elseif mode == "conquer" then
    return new_directive("conquer", d.province_key, nil, nil, nil,
      normalize_chain_provinces(d.chain_provinces, d.province_key))
  end
  return new_directive("attack", nil, d.target_kind, d.target_id, to_int(d.target_char_cqi))
end

local function rebuild_index_from_legions()
  local index = {}
  for id, legion in pairs(store.legions) do
    for _, mf in ipairs(legion.members) do
      if index[mf] == nil then
        index[mf] = id
      end
    end
  end
  mf_to_legion = index
  return index
end

-- ---------------- 环境与配置 ----------------

function M.set_env(new_env)
  env = new_env or {}
  force_detail_cache = {}
  pending_disband = {}
end

function M.set_on_change(cb)
  on_change_cb = cb
end

function M.set_force_provider(fn)
  injected_force_provider = fn
end

function M.invalidate_force_cache()
  force_detail_cache = {}
end

-- 外部事件（如姿态切换）后主动通知 UI 重新构建快照
function M.notify_state_changed()
  notify_change()
end

function M.get_last_snapshot()
  return last_snapshot
end

function M.reset(faction_key)
  store = new_empty_store(type(faction_key) == "string" and faction_key or "")
  mf_to_legion = {}
  last_snapshot = nil
  force_detail_cache = {}
  pending_disband = {}
  notify_change()
end

-- ---------------- 序列化 ----------------

function M.serialize()
  if json == nil then
    return ""
  end
  local legions_out = {}
  for id, legion in pairs(store.legions) do
    legions_out[id] = {
      id = legion.id,
      name = legion.name,
      leader_mf_cqi = legion.leader_mf_cqi,
      members = array_copy(legion.members),
      directive = copy_directive(legion.directive),
    }
  end
  local templates_out = {}
  for i = 1, #store.templates do
    local tpl = store.templates[i]
    local units_out = {}
    for j = 1, #(tpl.units or {}) do
      units_out[j] = { key = tpl.units[j].key, count = tpl.units[j].count }
    end
    templates_out[i] = {
      id = tpl.id,
      culture = tpl.culture,
      name = tpl.name,
      units = units_out,
      total = tpl.total,
    }
  end
  local bindings_out = {}
  local binding_keys = {}
  for mf in pairs(store.template_bindings) do
    binding_keys[#binding_keys + 1] = mf
  end
  table.sort(binding_keys)
  for i = 1, #binding_keys do
    local b = store.template_bindings[binding_keys[i]]
    if b ~= nil then
      bindings_out[#bindings_out + 1] = { mf_cqi = b.mf_cqi, template_id = b.template_id }
    end
  end
  local doc = {
    version = store.version,
    faction_key = store.faction_key,
    next_legion_id = store.next_legion_id,
    legion_order = array_copy(store.legion_order),
    legions = legions_out,
    post_battle_legion_id = store.post_battle_legion_id,
    next_template_id = store.next_template_id,
    templates = templates_out,
    template_bindings = bindings_out,
  }
  return json.encode(doc)
end

function M.deserialize(json_str)
  if json == nil or type(json_str) ~= "string" or json_str == "" then
    store = new_empty_store("")
    mf_to_legion = {}
    last_snapshot = nil
    return false
  end
  local ok_parse, data = pcall(function()
    local decoded = json.decode(json_str)
    if type(decoded) ~= "table" or next(decoded) == nil or decoded[1] ~= nil then
      error("decoded value is not an object")
    end
    return decoded
  end)
  if not ok_parse or type(data) ~= "table" then
    store = new_empty_store("")
    mf_to_legion = {}
    last_snapshot = nil
    return false
  end

  local new_store = new_empty_store("")
  new_store.version = to_int(data.version) or 1
  if type(data.faction_key) == "string" then
    new_store.faction_key = data.faction_key
  end

  local max_id = 0
  if type(data.legions) == "table" then
    for k, raw in pairs(data.legions) do
      if type(raw) == "table" then
        local id = to_int(raw.id) or to_int(k)
        if id ~= nil and id > 0 and new_store.legions[id] == nil then
          local name = raw.name
          if type(name) ~= "string" or name == "" then
            name = "军团 #" .. string.format("%.0f", id)
          end
          local members = {}
          local seen_member = {}
          if type(raw.members) == "table" then
            local entries = {}
            for mk, mv in pairs(raw.members) do
              local m = to_int(mv)
              if m ~= nil then
                entries[#entries + 1] = { key = to_int(mk) or 0, val = m }
              end
            end
            table.sort(entries, function(a, b)
              return a.key < b.key
            end)
            for _, e in ipairs(entries) do
              if not seen_member[e.val] then
                seen_member[e.val] = true
                members[#members + 1] = e.val
              end
            end
          end
          local leader = to_int(raw.leader_mf_cqi)
          if leader == nil or not seen_member[leader] then
            leader = members[1]
          end
          new_store.legions[id] = {
            id = id,
            name = name,
            leader_mf_cqi = leader,
            members = members,
            directive = normalize_legion_directive(raw.directive),
          }
          if id > max_id then
            max_id = id
          end
        end
      end
    end
  end

  -- legion_order：保留合法项并补齐遗漏军团
  local order = {}
  local in_order = {}
  if type(data.legion_order) == "table" then
    local entries = {}
    for ok_key, ov in pairs(data.legion_order) do
      local id = to_int(ov)
      if id ~= nil then
        entries[#entries + 1] = { key = to_int(ok_key) or 0, val = id }
      end
    end
    table.sort(entries, function(a, b)
      return a.key < b.key
    end)
    for _, e in ipairs(entries) do
      if new_store.legions[e.val] ~= nil and not in_order[e.val] then
        in_order[e.val] = true
        order[#order + 1] = e.val
      end
    end
  end
  local missing = {}
  for id in pairs(new_store.legions) do
    if not in_order[id] then
      missing[#missing + 1] = id
    end
  end
  table.sort(missing)
  for _, id in ipairs(missing) do
    order[#order + 1] = id
  end
  new_store.legion_order = order

  local next_id = to_int(data.next_legion_id) or 1
  if next_id < max_id + 1 then
    next_id = max_id + 1
  end
  if next_id < 1 then
    next_id = 1
  end
  new_store.next_legion_id = next_id

  -- 跨团互斥：按 legion_order 优先保留第一个归属
  local index = {}
  for _, id in ipairs(order) do
    local legion = new_store.legions[id]
    local kept = {}
    for _, mf in ipairs(legion.members) do
      if index[mf] == nil then
        index[mf] = id
        kept[#kept + 1] = mf
      end
    end
    if #kept ~= #legion.members then
      legion.members = kept
      if legion.leader_mf_cqi ~= nil and index[legion.leader_mf_cqi] ~= id then
        legion.leader_mf_cqi = kept[1]
      end
    end
  end

  local pb_id = to_int(data.post_battle_legion_id)
  if pb_id ~= nil and new_store.legions[pb_id] ~= nil then
    new_store.post_battle_legion_id = pb_id
  end

  local max_tpl_id = 0
  if type(data.templates) == "table" then
    local entries = {}
    for k, raw in pairs(data.templates) do
      if type(raw) == "table" then
        entries[#entries + 1] = { key = to_int(k) or 0, raw = raw }
      end
    end
    table.sort(entries, function(a, b)
      local ai = to_int(a.raw.id) or a.key
      local bi = to_int(b.raw.id) or b.key
      if ai ~= bi then
        return ai < bi
      end
      return a.key < b.key
    end)
    local seen_tpl = {}
    for _, entry in ipairs(entries) do
      local raw = entry.raw
      local id = to_int(raw.id)
      local culture = sanitize_template_text(raw.culture)
      local name = sanitize_template_text(raw.name)
      local units = normalize_template_units(raw.units)
      if id == nil or id <= 0 then
        id = max_tpl_id + 1
      end
      if id > 0 and not seen_tpl[id] and culture ~= "" and name ~= "" and #units > 0 then
        seen_tpl[id] = true
        new_store.templates[#new_store.templates + 1] = {
          id = id,
          culture = culture,
          name = name,
          units = units,
          total = calc_template_total(units),
        }
        if id > max_tpl_id then
          max_tpl_id = id
        end
      end
    end
  end
  local next_tpl_id = to_int(data.next_template_id) or 1
  if next_tpl_id < max_tpl_id + 1 then
    next_tpl_id = max_tpl_id + 1
  end
  if next_tpl_id < 1 then
    next_tpl_id = 1
  end
  new_store.next_template_id = next_tpl_id

  -- 军队模板绑定：仅保留有效军队且引用已存在模板的条目（按数组顺序首次出现优先）
  if type(data.template_bindings) == "table" then
    local entries = {}
    for k, raw in pairs(data.template_bindings) do
      if type(raw) == "table" then
        entries[#entries + 1] = { key = to_int(k) or 0, raw = raw }
      end
    end
    table.sort(entries, function(a, b)
      return a.key < b.key
    end)
    local tpl_exists = {}
    for i = 1, #new_store.templates do
      tpl_exists[new_store.templates[i].id] = true
    end
    for _, e in ipairs(entries) do
      local mf = to_int(e.raw.mf_cqi)
      local tid = to_int(e.raw.template_id)
      if mf ~= nil and mf > 0 and tid ~= nil and tid > 0
        and new_store.template_bindings[mf] == nil and tpl_exists[tid] then
        new_store.template_bindings[mf] = { mf_cqi = mf, template_id = tid }
      end
    end
  end

  store = new_store
  mf_to_legion = index
  last_snapshot = nil
  pending_disband = {}
  notify_change()
  return true
end

-- ---------------- 玩家活跃军队派生读取 ----------------

local function safe_call(obj, method, ...)
  if obj == nil then
    return nil
  end
  local ok_fn, fn = pcall(function()
    return obj[method]
  end)
  if not ok_fn or type(fn) ~= "function" then
    return nil
  end
  local ok, result = pcall(fn, obj, ...)
  if ok then
    return result
  end
  return nil
end

local function first_call(obj, methods)
  for i = 1, #methods do
    local v = safe_call(obj, methods[i])
    if v ~= nil then
      return v
    end
  end
  return nil
end

local function localise(key)
  if key == nil then
    return ""
  end
  local common = env.common
  if common ~= nil and type(common.get_localised_string) == "function" then
    local ok, s = pcall(common.get_localised_string, key)
    if ok and type(s) == "string" then
      return s
    end
  end
  return tostring(key)
end

local function fetch_leader_name(gen)
  if gen == nil then
    return ""
  end
  local ok_cqi, cqi = pcall(function()
    return gen:cqi()
  end)
  if not ok_cqi or cqi == nil then
    cqi = safe_call(gen, "command_queue_index")
  end
  if cqi ~= nil and env.cco ~= nil then
    local ok_name, name = pcall(function()
      return env.cco("CcoCampaignCharacter", tostring(cqi)):Call("Name")
    end)
    if ok_name and type(name) == "string" and name ~= "" then
      return name
    end
  end
  local fore = localise(safe_call(gen, "get_forename"))
  local sur = localise(safe_call(gen, "get_surname"))
  if sur ~= "" then
    if fore ~= "" then
      return fore .. " " .. sur
    end
    return sur
  end
  return fore
end

local function fetch_portrait_path(char_cqi)
  if char_cqi == nil or char_cqi == 0 or env.cco == nil then
    return ""
  end
  local ok_ctx, ctx = pcall(function()
    return env.cco("CcoCampaignCharacter", tostring(char_cqi))
  end)
  if not ok_ctx or ctx == nil then
    return ""
  end
  -- 优先取 Portholes 正脸特写头像（PortraitPath），其次回退竖版兵牌（ImageCardPath）
  local exprs = {
    "PortraitPath",
    "ImageCardPath",
    "UnitContext.UnitRecordContext.IconPath",
    "AgentSubtypeRecordContext.AssociatedUnitOverride.IconPath",
  }
  for i = 1, #exprs do
    local ok, path = pcall(function()
      return ctx:Call(exprs[i])
    end)
    if ok and type(path) == "string" and path ~= "" then
      return path
    end
  end
  return ""
end

local function normalize_hp_percent(value)
  local n = tonumber(value)
  if n == nil then
    return nil
  end
  if n <= 1.0001 then
    n = n * 100
  end
  if n < 0 then
    return 0
  end
  if n > 100 then
    return 100
  end
  return n
end

local function fetch_unit_health_percent(unit)
  local cqi = to_int(first_call(unit, { "cqi", "command_queue_index" }))
  if cqi == nil or env.cco == nil then
    return nil
  end
  local ok_ctx, ctx = pcall(function()
    return env.cco("CcoCampaignUnit", tostring(cqi))
  end)
  if not ok_ctx or ctx == nil then
    return nil
  end
  local exprs = { "HealthPercent", "CampaignUnitContext.HealthPercent", "UnitContext.HealthPercent" }
  for i = 1, #exprs do
    local ok, value = pcall(function()
      return ctx:Call(exprs[i])
    end)
    if ok then
      local n = normalize_hp_percent(value)
      if n ~= nil then
        return n
      end
    end
  end
  return nil
end

local function fetch_force_hp_percent(mf, mf_cqi)
  if mf_cqi ~= nil and env.cco ~= nil then
    local ok_f, fctx = pcall(function()
      return env.cco("CcoCampaignMilitaryForce", tostring(mf_cqi))
    end)
    if ok_f and fctx ~= nil then
      local force_exprs = { "AverageHealthPercentage", "HealthPercent" }
      for i = 1, #force_exprs do
        local ok, value = pcall(function()
          return fctx:Call(force_exprs[i])
        end)
        if ok then
          local n = normalize_hp_percent(value)
          if n ~= nil then
            return n
          end
        end
      end
    end
  end
  local unit_list = safe_call(mf, "unit_list")
  local count = tonumber(safe_call(unit_list, "num_items")) or 0
  local sum, n = 0, 0
  for i = 0, count - 1 do
    local unit = safe_call(unit_list, "item_at", i)
    if unit == nil then
      unit = safe_call(unit_list, "item", i)
    end
    if unit ~= nil then
      local hp = fetch_unit_health_percent(unit)
      if hp ~= nil then
        sum = sum + hp
        n = n + 1
      end
    end
  end
  if n > 0 then
    return sum / n
  end
  return 0
end

local function build_force_detail(mf)
  local has_general = safe_call(mf, "has_general")
  if not has_general then
    return nil
  end
  if safe_call(mf, "is_armed_citizenry") then
    return nil
  end
  local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
  if mf_cqi == nil then
    return nil
  end
  local gen = safe_call(mf, "general_character")
  local char_cqi = to_int(first_call(gen, { "cqi", "command_queue_index" })) or 0

  -- 轻量数值字段每次实时读取；仅昂贵 CCO 属性（头像/名称/血量）按 mf_cqi 缓存
  local unit_list = safe_call(mf, "unit_list")
  local unit_count = safe_call(unit_list, "num_items") or 0
  local unit_capacity = to_int(safe_call(mf, "unit_capacity"))
  if unit_capacity == nil or unit_capacity < 1 then
    unit_capacity = 20
  end
  if unit_count > unit_capacity then
    unit_capacity = unit_count
  end

  local cached = force_detail_cache[mf_cqi]
  if cached == nil or (char_cqi ~= 0 and cached.char_cqi ~= 0 and cached.char_cqi ~= char_cqi) then
    cached = {
      char_cqi = char_cqi,
      leader_name = fetch_leader_name(gen),
      portrait_path = fetch_portrait_path(char_cqi),
      hp_percent = fetch_force_hp_percent(mf, mf_cqi),
      hp_unit_count = unit_count,
    }
    force_detail_cache[mf_cqi] = cached
  elseif cached.hp_unit_count ~= unit_count then
    cached.hp_percent = fetch_force_hp_percent(mf, mf_cqi)
    cached.hp_unit_count = unit_count
  end

  local strength = safe_call(mf, "strength") or 0
  local upkeep = safe_call(mf, "upkeep") or 0
  local ap_percent = safe_call(gen, "action_points_remaining_percent") or 0

  local province_key = ""
  local province_name = ""
  if safe_call(gen, "has_region") then
    local region = safe_call(gen, "region")
    if region ~= nil then
      local pk = safe_call(region, "province_name")
      if pk ~= nil then
        province_key = tostring(pk)
        province_name = localise("provinces_onscreen_" .. province_key)
      end
    end
  end

  local stance = first_call(mf, { "active_stance", "stance" })
  if stance == nil then
    stance = first_call(gen, { "active_stance", "stance" })
  end
  if stance == nil then
    stance = ""
  end

  local pos_x = first_call(gen, { "logical_position_x", "position_x", "display_position_x" }) or 0
  local pos_y = first_call(gen, { "logical_position_y", "position_y", "display_position_y" }) or 0
  local display_x = first_call(gen, { "display_position_x" }) or pos_x
  local display_y = first_call(gen, { "display_position_y" }) or pos_y

  return {
    mf_cqi = mf_cqi,
    char_cqi = cached.char_cqi,
    leader_name = cached.leader_name,
    portrait_path = cached.portrait_path,
    unit_count = unit_count,
    unit_capacity = unit_capacity,
    strength = strength,
    upkeep = upkeep,
    ap_percent = ap_percent,
    hp_percent = cached.hp_percent,
    province_key = province_key,
    province_name = province_name,
    pos_x = pos_x,
    pos_y = pos_y,
    display_x = display_x,
    display_y = display_y,
    stance = tostring(stance),
  }
end

local function fetch_forces_from_engine()
  local cm = env.cm
  if cm == nil then
    return {}, {}
  end
  local ok_key, faction_key = pcall(function()
    return cm:get_local_faction_name(true)
  end)
  if not ok_key or faction_key == nil then
    return {}, {}
  end
  local ok_f, faction = pcall(function()
    return cm:get_faction(faction_key)
  end)
  if not ok_f or faction == nil then
    return {}, {}
  end
  local ok_list, mf_list = pcall(function()
    return faction:military_force_list()
  end)
  if not ok_list or mf_list == nil then
    return {}, {}
  end
  local count = tonumber(safe_call(mf_list, "num_items")) or 0
  local list = {}
  local set_by_cqi = {}
  local function has_method(obj, name)
    if obj == nil then
      return false
    end
    local ok, fn = pcall(function()
      return obj[name]
    end)
    return ok and type(fn) == "function"
  end
  local use_item_at = has_method(mf_list, "item_at")
  local use_item = has_method(mf_list, "item")
  for i = 0, count - 1 do
    local mf = nil
    if use_item_at then
      local ok_item, value = pcall(function()
        return mf_list:item_at(i)
      end)
      if ok_item and value ~= nil then
        mf = value
      end
    end
    if mf == nil and use_item then
      local ok_item, value = pcall(function()
        return mf_list:item(i)
      end)
      if ok_item then
        mf = value
      end
    end
    if mf ~= nil then
      local ok_detail, detail = pcall(build_force_detail, mf)
      if ok_detail and detail ~= nil then
        list[#list + 1] = detail
        set_by_cqi[detail.mf_cqi] = true
      end
    end
  end
  return list, set_by_cqi
end

-- 过滤已裁撤但引擎尚未同步移除的军队；确认引擎已移除后清理标记，超过上限释放防止永久隐藏
local function filter_pending_disband(list, set_by_cqi)
  if next(pending_disband) == nil or type(list) ~= "table" then
    return list, set_by_cqi
  end
  local present = {}
  for i = 1, #list do
    local item = list[i]
    if type(item) == "table" and item.mf_cqi ~= nil then
      present[item.mf_cqi] = true
    end
  end
  for mf, info in pairs(pending_disband) do
    if not present[mf] then
      pending_disband[mf] = nil
    else
      info.checks = (info.checks or 0) + 1
      if info.checks > PENDING_DISBAND_MAX_CHECKS then
        pending_disband[mf] = nil
      end
    end
  end
  local filtered = {}
  for i = 1, #list do
    local item = list[i]
    local mf = type(item) == "table" and item.mf_cqi or nil
    if mf ~= nil and pending_disband[mf] ~= nil then
      if type(set_by_cqi) == "table" then
        set_by_cqi[mf] = nil
      end
    else
      filtered[#filtered + 1] = item
    end
  end
  return filtered, set_by_cqi
end

function M.get_player_active_forces()
  if type(injected_force_provider) == "function" then
    local ok, list, set_by_cqi = pcall(injected_force_provider)
    if ok and type(list) == "table" then
      local set = type(set_by_cqi) == "table" and set_by_cqi or {}
      if type(set_by_cqi) ~= "table" then
        for _, item in ipairs(list) do
          if type(item) == "table" and item.mf_cqi ~= nil then
            set[item.mf_cqi] = true
          end
        end
      end
      list, set = filter_pending_disband(list, set)
      return list, set
    end
    return {}, {}
  end
  local list, set = fetch_forces_from_engine()
  return filter_pending_disband(list, set)
end

-- ---------------- 渲染快照 ----------------

local function copy_force_view(f)
  return {
    mf_cqi = f.mf_cqi,
    char_cqi = f.char_cqi or 0,
    leader_name = f.leader_name or "",
    portrait_path = f.portrait_path or "",
    unit_count = f.unit_count or 0,
    unit_capacity = f.unit_capacity or 20,
    strength = f.strength or 0,
    upkeep = f.upkeep or 0,
    ap_percent = f.ap_percent or 0,
    hp_percent = f.hp_percent or 0,
    province_key = f.province_key or "",
    province_name = f.province_name or "",
    pos_x = f.pos_x or 0,
    pos_y = f.pos_y or 0,
    display_x = f.display_x or 0,
    display_y = f.display_y or 0,
    stance = f.stance or "",
  }
end

local function build_snapshot(forces_list)
  local force_by_cqi = {}
  local ordered_forces = {}
  for _, f in ipairs(forces_list or {}) do
    if type(f) == "table" and f.mf_cqi ~= nil then
      local view = copy_force_view(f)
      force_by_cqi[view.mf_cqi] = view
      ordered_forces[#ordered_forces + 1] = view
    end
  end

  local assigned = {}
  local seen_legion = {}
  local snapshot_legions = {}

  local function process_legion(id)
    if seen_legion[id] then
      return
    end
    seen_legion[id] = true
    local legion = store.legions[id]
    if legion == nil then
      return
    end
    local members_detail = {}
    local total_unit_count = 0
    local total_strength = 0
    local total_upkeep = 0
    local leader_detail = nil
    for _, mf in ipairs(legion.members) do
      local view = force_by_cqi[mf]
      if view ~= nil and not assigned[mf] then
        assigned[mf] = true
        local detail = copy_force_view(view)
        detail.legion_id = legion.id
        detail.effective_directive = M.get_effective_directive(mf)
        members_detail[#members_detail + 1] = detail
        total_unit_count = total_unit_count + (detail.unit_count or 0)
        total_strength = total_strength + (detail.strength or 0)
        total_upkeep = total_upkeep + (detail.upkeep or 0)
        if mf == legion.leader_mf_cqi then
          leader_detail = detail
        end
      end
    end
    if leader_detail == nil and #members_detail > 0 then
      leader_detail = members_detail[1]
    end
    snapshot_legions[#snapshot_legions + 1] = {
      id = legion.id,
      name = legion.name,
      leader_mf_cqi = legion.leader_mf_cqi,
      leader_name = leader_detail ~= nil and leader_detail.leader_name or "",
      leader_stance = leader_detail ~= nil and (leader_detail.stance or "") or "",
      leader = leader_detail,
      members = members_detail,
      force_count = #members_detail,
      total_unit_count = total_unit_count,
      total_strength = total_strength,
      total_upkeep = total_upkeep,
      directive = copy_directive(legion.directive),
    }
  end

  for _, id in ipairs(store.legion_order) do
    process_legion(id)
  end
  for id in pairs(store.legions) do
    process_legion(id)
  end

  local unassigned = {}
  for _, view in ipairs(ordered_forces) do
    if not assigned[view.mf_cqi] then
      assigned[view.mf_cqi] = true
      local detail = copy_force_view(view)
      detail.legion_id = nil
      detail.effective_directive = M.get_effective_directive(view.mf_cqi)
      unassigned[#unassigned + 1] = detail
    end
  end

  return {
    faction_key = store.faction_key,
    legions = snapshot_legions,
    unassigned = unassigned,
  }
end

function M.get_ui_snapshot()
  local forces_list = M.get_player_active_forces() or {}
  local snapshot = build_snapshot(forces_list)
  last_snapshot = snapshot
  return snapshot
end

-- ---------------- 核对（reconcile） ----------------

function M.reconcile()
  local forces_list, active_set = M.get_player_active_forces()
  forces_list = forces_list or {}
  local alive = {}
  for k, v in pairs(active_set or {}) do
    if v then
      alive[k] = true
    end
  end
  for _, f in ipairs(forces_list) do
    if type(f) == "table" and f.mf_cqi ~= nil then
      alive[f.mf_cqi] = true
    end
  end

  local changed = false

  local function process_legion(legion)
    local new_members = {}
    local members_changed = false
    for _, mf in ipairs(legion.members) do
      if alive[mf] then
        new_members[#new_members + 1] = mf
      else
        members_changed = true
        if mf_to_legion[mf] == legion.id then
          mf_to_legion[mf] = nil
        end
      end
    end
    if members_changed then
      legion.members = new_members
      changed = true
    end
    if legion.leader_mf_cqi == nil or find_member_index(legion.members, legion.leader_mf_cqi) == nil then
      local new_leader = legion.members[1]
      if legion.leader_mf_cqi ~= new_leader then
        legion.leader_mf_cqi = new_leader
        changed = true
      end
    end
  end

  for id, legion in pairs(store.legions) do
    if store.legions[id] ~= nil then
      process_legion(legion)
    end
  end

  if store.post_battle_legion_id ~= nil then
    local pb_legion = store.legions[store.post_battle_legion_id]
    if pb_legion == nil or #pb_legion.members == 0 then
      store.post_battle_legion_id = nil
      changed = true
    end
  end

  -- 清理已消灭军队或已失效模板的模板绑定
  local tpl_exists = {}
  for i = 1, #store.templates do
    tpl_exists[store.templates[i].id] = true
  end
  for mf, b in pairs(store.template_bindings) do
    if not alive[mf] or type(b) ~= "table" or not tpl_exists[b.template_id] then
      store.template_bindings[mf] = nil
      changed = true
    end
  end

  mf_to_legion = rebuild_index_from_legions()
  local snapshot = build_snapshot(forces_list)
  last_snapshot = snapshot
  return changed, snapshot
end

-- ---------------- 查询接口 ----------------

function M.get_legion(id)
  local legion = get_legion_raw(id)
  if legion == nil then
    return nil
  end
  return {
    id = legion.id,
    name = legion.name,
    leader_mf_cqi = legion.leader_mf_cqi,
    members = array_copy(legion.members),
    directive = copy_directive(legion.directive),
  }
end

function M.get_all_legions()
  local result = {}
  for _, id in ipairs(store.legion_order) do
    local legion = M.get_legion(id)
    if legion ~= nil then
      result[#result + 1] = legion
    end
  end
  return result
end

function M.get_legion_by_mf(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return nil
  end
  return mf_to_legion[mf]
end

-- ---------------- 裁撤军队（整军销毁：领主 + 全部兵牌） ----------------

function M.disband_force(mf_cqi, char_cqi_hint)
  local mf = to_int(mf_cqi)
  if mf == nil or mf <= 0 then
    return false, "err_bad_force"
  end
  local cm = env.cm
  if cm == nil then
    return false, "err_no_engine"
  end
  if type(cm.is_pending_battle_active) == "function" then
    local ok_b, active = pcall(function()
      return cm:is_pending_battle_active()
    end)
    if ok_b and active == true then
      return false, "err_disband_battle"
    end
  end
  if type(cm.is_processing_battle) == "function" then
    local ok_b, processing = pcall(function()
      return cm:is_processing_battle()
    end)
    if ok_b and processing == true then
      return false, "err_disband_battle"
    end
  end
  if type(cm.is_local_players_turn) == "function" then
    local ok_t, is_turn = pcall(function()
      return cm:is_local_players_turn(true)
    end)
    if ok_t and is_turn == false then
      return false, "err_not_player_turn"
    end
  end

  local forces_list = M.get_player_active_forces() or {}
  local detail = nil
  for i = 1, #forces_list do
    local item = forces_list[i]
    if type(item) == "table" and item.mf_cqi == mf then
      detail = item
      break
    end
  end
  if detail == nil then
    return false, "err_no_force"
  end

  -- 解析数字 CQI：优先引擎 force 的 general_character（kill_character 数字分支会销毁整支军队）
  local kill_cqi = nil
  local engine_force = nil
  if type(cm.get_military_force_by_cqi) == "function" then
    local ok_f, f = pcall(function()
      return cm:get_military_force_by_cqi(mf)
    end)
    if ok_f then
      engine_force = f
    end
  end
  if engine_force ~= nil then
    local gen = safe_call(engine_force, "general_character")
    if gen ~= nil then
      kill_cqi = to_int(safe_call(gen, "command_queue_index")) or to_int(safe_call(gen, "cqi"))
    end
    local faction = safe_call(engine_force, "faction")
    if faction ~= nil and safe_call(faction, "is_human") == false then
      return false, "err_not_player"
    end
  end
  if kill_cqi == nil then
    kill_cqi = to_int(detail.char_cqi) or to_int(char_cqi_hint)
  end
  if kill_cqi == nil or kill_cqi <= 0 then
    return false, "err_no_character"
  end

  local killed = false
  if type(cm.kill_character) == "function" then
    local ok_k, res = pcall(function()
      return cm:kill_character(kill_cqi, true, true)
    end)
    killed = ok_k and res ~= false
  elseif type(cm.kill_character_and_commanded_unit) == "function" then
    local ok_k = pcall(function()
      cm:kill_character_and_commanded_unit("character_cqi:" .. tostring(kill_cqi), true, true)
    end)
    killed = ok_k
  end
  if not killed then
    return false, "err_disband_failed"
  end

  local lid = mf_to_legion[mf]
  local was_leader = false
  local new_leader = nil
  if lid ~= nil then
    local legion = store.legions[lid]
    if legion ~= nil then
      was_leader = (legion.leader_mf_cqi == mf)
      remove_member_internal(legion, mf)
      if #legion.members == 0 then
        legion.directive = empty_directive()
        if store.post_battle_legion_id == lid then
          store.post_battle_legion_id = nil
        end
      end
      new_leader = legion.leader_mf_cqi
    end
  end
  mf_to_legion = rebuild_index_from_legions()
  store.template_bindings[mf] = nil
  force_detail_cache[mf] = nil
  pending_disband[mf] = { char_cqi = kill_cqi, checks = 0 }
  notify_change()
  return true, {
    mf_cqi = mf,
    char_cqi = kill_cqi,
    legion_id = lid,
    was_leader = was_leader,
    new_leader_mf_cqi = new_leader,
  }
end

function M.get_effective_directive(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return empty_directive()
  end
  local lid = mf_to_legion[mf]
  local legion = lid ~= nil and store.legions[lid] or nil
  if legion == nil then
    return empty_directive()
  end
  local d = legion.directive
  if type(d) == "table" and d.mode ~= nil and d.mode ~= "none" then
    return copy_directive(d)
  end
  if legion.leader_mf_cqi ~= nil and legion.leader_mf_cqi ~= mf then
    return new_directive("follow")
  end
  return empty_directive()
end

function M.set_post_battle_legion(legion_id)
  if legion_id == nil then
    store.post_battle_legion_id = nil
    return true
  end
  local id = to_int(legion_id)
  if id == nil or store.legions[id] == nil then
    return false
  end
  store.post_battle_legion_id = id
  return true
end

function M.get_post_battle_legion()
  local id = store.post_battle_legion_id
  if id ~= nil and store.legions[id] == nil then
    store.post_battle_legion_id = nil
    return nil
  end
  return store.post_battle_legion_id
end

function M.consume_post_battle_legion()
  local id = M.get_post_battle_legion()
  store.post_battle_legion_id = nil
  return id
end

-- ---------------- Mutation 接口 ----------------

function M.create_legion(name, initial_leader_mf_cqi)
  local id = store.next_legion_id
  store.next_legion_id = id + 1
  if type(name) ~= "string" or name == "" then
    name = "军团 #" .. string.format("%.0f", id)
  end
  local legion = {
    id = id,
    name = name,
    leader_mf_cqi = nil,
    members = {},
    directive = empty_directive(),
  }
  store.legions[id] = legion
  store.legion_order[#store.legion_order + 1] = id

  local mf = to_int(initial_leader_mf_cqi)
  if mf ~= nil then
    local old_id = mf_to_legion[mf]
    if old_id ~= nil and old_id ~= id then
      local old = store.legions[old_id]
      if old ~= nil then
        remove_member_internal(old, mf)
      end
    end
    legion.members[1] = mf
    legion.leader_mf_cqi = mf
    mf_to_legion[mf] = id
  end

  notify_change()
  return id
end

function M.delete_legion(legion_id)
  local id = to_int(legion_id)
  local legion = id ~= nil and store.legions[id] or nil
  if legion == nil then
    return false
  end
  for _, mf in ipairs(legion.members) do
    if mf_to_legion[mf] == id then
      mf_to_legion[mf] = nil
    end
  end
  if store.post_battle_legion_id == id then
    store.post_battle_legion_id = nil
  end
  store.legions[id] = nil
  for i = #store.legion_order, 1, -1 do
    if store.legion_order[i] == id then
      table.remove(store.legion_order, i)
    end
  end
  notify_change()
  return true
end

function M.rename_legion(legion_id, new_name)
  local legion = get_legion_raw(legion_id)
  if legion == nil then
    return false
  end
  if type(new_name) ~= "string" or new_name == "" then
    return false
  end
  legion.name = new_name
  notify_change()
  return true
end

function M.add_member(legion_id, mf_cqi)
  local target = get_legion_raw(legion_id)
  local mf = to_int(mf_cqi)
  if target == nil or mf == nil then
    return false
  end
  if find_member_index(target.members, mf) ~= nil then
    return false
  end
  local old_id = mf_to_legion[mf]
  if old_id ~= nil and old_id ~= target.id then
    local old = store.legions[old_id]
    if old ~= nil then
      remove_member_internal(old, mf)
    end
  elseif old_id == target.id then
    mf_to_legion[mf] = nil
  end
  target.members[#target.members + 1] = mf
  mf_to_legion[mf] = target.id
  if target.leader_mf_cqi == nil then
    target.leader_mf_cqi = mf
  end
  notify_change()
  return true
end

function M.remove_member(legion_id, mf_cqi)
  local legion = get_legion_raw(legion_id)
  local mf = to_int(mf_cqi)
  if legion == nil or mf == nil then
    return false
  end
  if not remove_member_internal(legion, mf) then
    return false
  end
  notify_change()
  return true
end

function M.set_leader(legion_id, mf_cqi)
  local legion = get_legion_raw(legion_id)
  local mf = to_int(mf_cqi)
  if legion == nil or mf == nil then
    return false
  end
  local idx = find_member_index(legion.members, mf)
  if idx == nil then
    return false
  end
  if idx ~= 1 then
    table.remove(legion.members, idx)
    table.insert(legion.members, 1, mf)
  end
  legion.leader_mf_cqi = mf
  notify_change()
  return true
end

function M.set_legion_directive(legion_id, directive_tbl)
  local legion = get_legion_raw(legion_id)
  if legion == nil then
    return false
  end
  legion.directive = normalize_legion_directive(directive_tbl)
  notify_change()
  return true
end

-- ---------------- 军队模板存储（随本存档 JSON 持久化） ----------------

function M.list_templates(culture)
  local out = {}
  local filter = type(culture) == "string" and culture ~= "" and culture or nil
  for i = 1, #store.templates do
    local tpl = store.templates[i]
    if filter == nil or tpl.culture == filter then
      out[#out + 1] = copy_template(tpl)
    end
  end
  return out
end

function M.get_template(template_id)
  local tid = to_int(template_id)
  if tid == nil then
    return nil
  end
  for i = 1, #store.templates do
    if store.templates[i].id == tid then
      return copy_template(store.templates[i])
    end
  end
  return nil
end

function M.save_template(culture, name, units_ordered)
  local c = sanitize_template_text(culture)
  local n = sanitize_template_text(name)
  local units = normalize_template_units(units_ordered)
  if c == "" or n == "" or #units == 0 then
    return nil
  end
  local total = calc_template_total(units)
  for i = 1, #store.templates do
    local existing = store.templates[i]
    if existing.culture == c and existing.name == n then
      existing.units = units
      existing.total = total
      notify_change()
      return copy_template(existing)
    end
  end
  local id = store.next_template_id
  store.next_template_id = id + 1
  local tpl = {
    id = id,
    culture = c,
    name = n,
    units = units,
    total = total,
  }
  store.templates[#store.templates + 1] = tpl
  notify_change()
  return copy_template(tpl)
end

function M.remove_template(template_id)
  local tid = to_int(template_id)
  if tid == nil then
    return false
  end
  for i = 1, #store.templates do
    if store.templates[i].id == tid then
      table.remove(store.templates, i)
      for mf, b in pairs(store.template_bindings) do
        if type(b) == "table" and b.template_id == tid then
          store.template_bindings[mf] = nil
        end
      end
      notify_change()
      return true
    end
  end
  return false
end

-- ---------------- 军队模板绑定（mf_cqi -> template_id，随存档 JSON 持久化） ----------------

local function copy_template_binding(b)
  if type(b) ~= "table" then
    return nil
  end
  return { mf_cqi = b.mf_cqi, template_id = b.template_id }
end

local function template_id_exists(tid)
  for i = 1, #store.templates do
    if store.templates[i].id == tid then
      return true
    end
  end
  return false
end

function M.get_template_binding(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return nil
  end
  return copy_template_binding(store.template_bindings[mf])
end

function M.list_template_bindings()
  local out = {}
  local keys = {}
  for mf in pairs(store.template_bindings) do
    keys[#keys + 1] = mf
  end
  table.sort(keys)
  for i = 1, #keys do
    local b = copy_template_binding(store.template_bindings[keys[i]])
    if b ~= nil then
      out[#out + 1] = b
    end
  end
  return out
end

function M.bind_template(mf_cqi, template_id)
  local mf = to_int(mf_cqi)
  local tid = to_int(template_id)
  if mf == nil or mf <= 0 or tid == nil or tid <= 0 or not template_id_exists(tid) then
    return nil
  end
  local binding = { mf_cqi = mf, template_id = tid }
  store.template_bindings[mf] = binding
  notify_change()
  return copy_template_binding(binding)
end

function M.unbind_template(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil or store.template_bindings[mf] == nil then
    return false
  end
  store.template_bindings[mf] = nil
  notify_change()
  return true
end

return M
