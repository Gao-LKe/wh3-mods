-- 军团管理 实时军队数据层（forces.lua）
-- 职责：从战役引擎实时读取己方活跃军队详情（兵力/战力/维护/AP/HP/行省/姿态/坐标）
-- 与稳定字段缓存（领主名/头像），并过滤已下达裁撤但引擎尚未同步移除的军队。
-- 环境由入口脚本 set_env(env) 注入；不持有业务状态、不构建 UI 快照。

local M = {}

local env = {}
-- 军队重属性缓存（mf_cqi -> { leader_name, portrait_path, char_cqi }）：仅缓存稳定 CCO 字段，HP/行动力每次实时读取
local force_detail_cache = {}
-- 已下达裁撤但引擎尚未同步移除的军队（mf_cqi -> { char_cqi, checks }）
local pending_disband = {}
local PENDING_DISBAND_MAX_CHECKS = 20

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

  -- 轻量数值字段、HP 与行动力每次实时读取；仅稳定 CCO 属性（头像/名称）按 mf_cqi 缓存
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
    }
    force_detail_cache[mf_cqi] = cached
  end

  local hp_percent = fetch_force_hp_percent(mf, mf_cqi)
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
    hp_percent = hp_percent,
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
    return {}, {}, false
  end
  local ok_key, faction_key = pcall(function()
    return cm:get_local_faction_name(true)
  end)
  if not ok_key or faction_key == nil then
    return {}, {}, false
  end
  local ok_f, faction = pcall(function()
    return cm:get_faction(faction_key)
  end)
  if not ok_f or faction == nil then
    return {}, {}, false
  end
  local ok_list, mf_list = pcall(function()
    return faction:military_force_list()
  end)
  if not ok_list or mf_list == nil then
    return {}, {}, false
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
  if count > 0 and not use_item_at and not use_item then
    return {}, {}, false
  end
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
  return list, set_by_cqi, true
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

function M.set_env(new_env)
  env = new_env or {}
  force_detail_cache = {}
  pending_disband = {}
end

function M.reset()
  force_detail_cache = {}
  pending_disband = {}
end

function M.invalidate_cache()
  force_detail_cache = {}
end

function M.mark_pending_disband(mf_cqi, char_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return
  end
  force_detail_cache[mf] = nil
  pending_disband[mf] = { char_cqi = to_int(char_cqi) or char_cqi, checks = 0 }
end

function M.get_player_active_forces()
  local list, set_by_cqi, read_ok = fetch_forces_from_engine()
  local filtered, filtered_set = filter_pending_disband(list, set_by_cqi)
  return filtered, filtered_set, read_ok
end

return M
