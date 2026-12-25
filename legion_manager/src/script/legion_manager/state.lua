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
local MAX_CHAIN_PROVINCES = 64
local last_good_json = ""

-- 关键事件日志：受调试开关控制（LEGION_MANAGER_DEBUG_LOG）
local function event_log(msg)
  if rawget(_G, "LEGION_MANAGER_DEBUG_LOG") ~= true then
    return
  end
  local io_lib = env.io
  if io_lib == nil then
    io_lib = io
  end
  if type(io_lib) == "table" and type(io_lib.open) == "function" then
    pcall(function()
      local f = io_lib.open("legion_manager_events.log", "a")
      if f ~= nil then
        f:write("[state] " .. tostring(msg) .. "\n")
        f:close()
      end
    end)
  end
end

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

local VALID_DIRECTIVE_STATUS = { no_winning_target = true }

local function normalize_directive_status(status)
  if type(status) == "string" and VALID_DIRECTIVE_STATUS[status] then
    return status
  end
  return nil
end

local function new_directive(mode, province_key, target_kind, target_id, target_char_cqi, chain_provinces, target_status)
  return {
    mode = mode or "none",
    province_key = province_key,
    target_kind = target_kind,
    target_id = target_id,
    target_char_cqi = target_char_cqi,
    chain_provinces = copy_string_array(chain_provinces),
    target_status = normalize_directive_status(target_status),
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
    normalize_chain_provinces(d.chain_provinces, d.province_key), d.target_status)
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

local function is_empty_directive(d)
  if type(d) ~= "table" then
    return true
  end
  if d.mode ~= nil and d.mode ~= "none" then
    return false
  end
  if d.province_key ~= nil or d.target_kind ~= nil or d.target_id ~= nil
    or d.target_char_cqi ~= nil or d.target_status ~= nil then
    return false
  end
  local chain = d.chain_provinces
  return type(chain) ~= "table" or #chain == 0
end

-- 军团成员清空后的统一清理：清空指令并解除战后定位；返回是否发生变更
local function clear_empty_legion_state(legion)
  if legion == nil or #(legion.members or {}) > 0 then
    return false
  end
  local changed = false
  if not is_empty_directive(legion.directive) then
    legion.directive = empty_directive()
    changed = true
  end
  if legion.id ~= nil and store.post_battle_legion_id == legion.id then
    store.post_battle_legion_id = nil
    changed = true
  end
  return changed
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
  clear_empty_legion_state(legion)
  return true
end

local VALID_LEGION_MODES = { none = true, garrison = true, attack = true, conquer = true }
local VALID_COMBAT_STYLES = { cautious = true, balanced = true, aggressive = true }
local DEFAULT_COMBAT_STYLE = "balanced"

local function normalize_combat_style(style)
  if type(style) == "string" and VALID_COMBAT_STYLES[style] then
    return style
  end
  return DEFAULT_COMBAT_STYLE
end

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
    return new_directive("garrison", d.province_key, nil, nil, nil, nil, d.target_status)
  elseif mode == "conquer" then
    return new_directive("conquer", d.province_key, nil, nil, nil,
      normalize_chain_provinces(d.chain_provinces, d.province_key), d.target_status)
  end
  return new_directive("attack", nil, d.target_kind, d.target_id, to_int(d.target_char_cqi), nil, d.target_status)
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
end

function M.reset(faction_key)
  store = new_empty_store(type(faction_key) == "string" and faction_key or "")
  mf_to_legion = {}
  last_good_json = ""
end

function M.is_empty()
  return #store.legion_order == 0 and #store.templates == 0
end

-- ---------------- 序列化 ----------------

function M.serialize()
  if json == nil then
    event_log("serialize skipped: json module missing; fallback len=" .. tostring(#last_good_json))
    return last_good_json
  end
  local legions_out = {}
  for id, legion in pairs(store.legions) do
    legions_out[id] = {
      id = legion.id,
      name = legion.name,
      leader_mf_cqi = legion.leader_mf_cqi,
      members = array_copy(legion.members),
      directive = copy_directive(legion.directive),
      combat_style = normalize_combat_style(legion.combat_style),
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
  local ok_enc, encoded = pcall(json.encode, doc)
  if not ok_enc or type(encoded) ~= "string" or encoded == "" then
    event_log("serialize failed: " .. tostring(encoded) .. "; fallback len=" .. tostring(#last_good_json))
    return last_good_json
  end
  last_good_json = encoded
  return encoded
end

function M.deserialize(json_str)
  if json == nil or type(json_str) ~= "string" or json_str == "" then
    store = new_empty_store("")
    mf_to_legion = {}
    event_log("deserialize failed: empty input or json module missing")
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
    event_log("deserialize failed: parse error=" .. tostring(data) .. " raw_len=" .. tostring(#json_str))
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
            combat_style = normalize_combat_style(raw.combat_style),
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
  for _, id in ipairs(store.legion_order) do
    clear_empty_legion_state(store.legions[id])
  end
  last_good_json = json_str
  event_log("deserialize ok legions=" .. tostring(#new_store.legion_order)
    .. " templates=" .. tostring(#new_store.templates) .. " raw_len=" .. tostring(#json_str))
  return true
end

-- ---------------- 活跃军队读取（委托 forces 数据层） ----------------

local function get_active_forces()
  local forces = env.forces
  if forces ~= nil and type(forces.get_player_active_forces) == "function" then
    local ok, list, set_by_cqi, read_ok = pcall(function()
      return forces.get_player_active_forces()
    end)
    if ok and type(list) == "table" then
      local set = type(set_by_cqi) == "table" and set_by_cqi or {}
      if type(set_by_cqi) ~= "table" then
        for _, item in ipairs(list) do
          if type(item) == "table" and item.mf_cqi ~= nil then
            set[item.mf_cqi] = true
          end
        end
      end
      -- read_ok == false 表示引擎读取失败（不是真的没有军队）；旧桩/旧返回值缺省视为成功
      return list, set, read_ok ~= false
    end
  end
  return {}, {}, false
end

-- 读取军队存活存在集合（reconcile 用）：优先 forces 轻量接口，避免构建全部详情
local function get_active_force_ids()
  local forces = env.forces
  if forces == nil then
    return {}, false
  end
  if type(forces.get_player_active_force_ids) == "function" then
    local ok, present_ids, read_ok = pcall(function()
      return forces.get_player_active_force_ids()
    end)
    if ok and type(present_ids) == "table" then
      local alive = {}
      for k, v in pairs(present_ids) do
        if v then
          alive[k] = true
        end
      end
      return alive, read_ok ~= false
    end
  end
  if type(forces.get_player_active_forces) == "function" then
    local ok, list, set_by_cqi, read_ok, present_ids = pcall(function()
      return forces.get_player_active_forces()
    end)
    if ok and type(list) == "table" then
      local alive = {}
      -- 新接口第 4 返回值 present_ids 优先：详情缺失不影响存活
      if type(present_ids) == "table" then
        for k, v in pairs(present_ids) do
          if v then
            alive[k] = true
          end
        end
      end
      if next(alive) == nil then
        -- 兼容旧接口：回退到 set_by_cqi 与详情列表
        if type(set_by_cqi) == "table" then
          for k, v in pairs(set_by_cqi) do
            if v then
              alive[k] = true
            end
          end
        end
        for _, item in ipairs(list) do
          if type(item) == "table" and item.mf_cqi ~= nil then
            alive[item.mf_cqi] = true
          end
        end
      end
      return alive, read_ok ~= false
    end
  end
  return {}, false
end

-- ---------------- 状态核对（reconcile_state） ----------------
-- 只清理业务状态（失效成员/主帅/模板绑定/战后标记），不构建 UI 快照、不推送 UI。

function M.reconcile_state()
  local alive, read_ok = get_active_force_ids()
  alive = alive or {}
  if read_ok == false then
    event_log("reconcile skipped: force read failed")
    return false
  end
  local alive_count = 0
  for _ in pairs(alive) do
    alive_count = alive_count + 1
  end
  if alive_count == 0 then
    local has_member = false
    for _, legion in pairs(store.legions) do
      if #legion.members > 0 then
        has_member = true
        break
      end
    end
    if has_member then
      -- 引擎成功返回但一支军队都没有：保守跳过，避免一次性清空所有军团成员
      event_log("reconcile skipped: active force set empty; legions=" .. tostring(#store.legion_order))
      return false
    end
  end

  local changed = false
  -- 枚举缺失复核缓存：mf -> 是否存活（仅明确查不到才判死；无法验证时保守保留）
  local verify_cache = {}

  local function is_member_alive(mf)
    if alive[mf] then
      return true
    end
    if verify_cache[mf] ~= nil then
      return verify_cache[mf]
    end
    local verdict = true
    local forces = env.forces
    if forces ~= nil and type(forces.force_exists) == "function" then
      local ok, exists = pcall(forces.force_exists, mf)
      if ok and exists == false then
        verdict = false
      end
    end
    verify_cache[mf] = verdict
    return verdict
  end

  local function process_legion(legion)
    local new_members = {}
    local members_changed = false
    for _, mf in ipairs(legion.members) do
      if is_member_alive(mf) then
        if not alive[mf] then
          event_log("reconcile keep member (cqi verified) legion=" .. tostring(legion.id)
            .. " mf=" .. tostring(mf))
        end
        new_members[#new_members + 1] = mf
      else
        members_changed = true
        event_log("reconcile remove member legion=" .. tostring(legion.id)
          .. " mf=" .. tostring(mf) .. " alive_count=" .. tostring(alive_count))
        if mf_to_legion[mf] == legion.id then
          mf_to_legion[mf] = nil
        end
      end
    end
    if members_changed then
      legion.members = new_members
      changed = true
    end
    if clear_empty_legion_state(legion) then
      changed = true
    end
    if legion.leader_mf_cqi == nil or find_member_index(legion.members, legion.leader_mf_cqi) == nil then
      local new_leader = legion.members[1]
      if legion.leader_mf_cqi ~= new_leader then
        event_log("reconcile leader change legion=" .. tostring(legion.id)
          .. " old=" .. tostring(legion.leader_mf_cqi) .. " new=" .. tostring(new_leader))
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
    if type(b) ~= "table" or not tpl_exists[b.template_id] or not is_member_alive(mf) then
      store.template_bindings[mf] = nil
      changed = true
    end
  end

  mf_to_legion = rebuild_index_from_legions()
  return changed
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
    combat_style = normalize_combat_style(legion.combat_style),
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

  local forces_list = get_active_forces() or {}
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
    -- 详情 char_cqi 可能是 0（未解析）：仅正数才采纳，否则回退 hint
    local detail_char_cqi = to_int(detail.char_cqi)
    if detail_char_cqi == nil or detail_char_cqi <= 0 then
      detail_char_cqi = to_int(char_cqi_hint)
    end
    kill_cqi = detail_char_cqi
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
  event_log("disband_force mf=" .. tostring(mf) .. " char_cqi=" .. tostring(kill_cqi))

  local lid = mf_to_legion[mf]
  local was_leader = false
  local new_leader = nil
  if lid ~= nil then
    local legion = store.legions[lid]
    if legion ~= nil then
      was_leader = (legion.leader_mf_cqi == mf)
      -- 空军团清理（指令与战后定位）由 remove_member_internal 统一处理
      remove_member_internal(legion, mf)
      new_leader = legion.leader_mf_cqi
    end
  end
  mf_to_legion = rebuild_index_from_legions()
  store.template_bindings[mf] = nil
  local forces = env.forces
  if forces ~= nil and type(forces.mark_pending_disband) == "function" then
    pcall(forces.mark_pending_disband, mf, kill_cqi)
  end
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
    combat_style = DEFAULT_COMBAT_STYLE,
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

  return id
end

function M.delete_legion(legion_id)
  local id = to_int(legion_id)
  local legion = id ~= nil and store.legions[id] or nil
  if legion == nil then
    return false
  end
  event_log("delete_legion id=" .. tostring(id) .. " name=" .. tostring(legion.name)
    .. " members=" .. tostring(#legion.members))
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
  return true
end

function M.set_legion_directive(legion_id, directive_tbl)
  local legion = get_legion_raw(legion_id)
  if legion == nil then
    return false
  end
  legion.directive = normalize_legion_directive(directive_tbl)
  return true
end

function M.set_legion_combat_style(legion_id, style)
  local legion = get_legion_raw(legion_id)
  if legion == nil then
    return false
  end
  if type(style) ~= "string" or not VALID_COMBAT_STYLES[style] then
    return false
  end
  legion.combat_style = style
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
  return copy_template_binding(binding)
end

function M.unbind_template(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil or store.template_bindings[mf] == nil then
    return false
  end
  store.template_bindings[mf] = nil
  return true
end

return M
