-- 军团管理 业务层：军团逻辑管理与指令操作（legion_ops.lua）
-- 上层：军团 CRUD、设帅/成员管理、指令校验与写入 state、目标选取与每回合规划、指令取消、目标查询；
-- 下层 orders.lua 只负责按具体目标/坐标执行（execute_follow / execute_combat / execute_defend / execute_attack）。
-- 依赖注入：set_env(env)、init(state, orders, forces, on_status_cb)；不直接操作 UI 控件或文案。

local M = {}

local env = {}
local state_ref = nil
local orders_ref = nil
local forces_ref = nil
local on_orders_status = nil

local BIG_DISTANCE = 1e12
local NEARBY_PROVINCE_HOPS = 1
local AUTO_SCORE_AVOID_RATIO = 0.65
local PREDICTION_INACCURACY_WEIGHT = 0.5
-- 作战风格 -> 选目标可打阈值（effective = ratio - 0.5 * inaccuracy）
local DEFAULT_COMBAT_STYLE = "balanced"
local COMBAT_STYLE_THRESHOLDS = {
  cautious = 0.60,
  balanced = 0.50,
  aggressive = 0.35,
}
local MAX_CONQUER_CHAIN_STEPS = 8
local cached_prov_graph = nil
local ensure_province_graph

local function debug_enabled()
  local g = rawget(_G, "LEGION_MANAGER_DEBUG_LOG")
  if g ~= nil then
    return g == true
  end
  return false
end

local function file_log(msg)
  if not debug_enabled() then
    return
  end
  local io_lib = env.io or io
  if type(io_lib) == "table" and type(io_lib.open) == "function" then
    pcall(function()
      local f = io_lib.open("legion_manager_debug.log", "a")
      if f ~= nil then
        f:write("[legion_ops] " .. tostring(msg) .. "\n")
        f:close()
      end
    end)
  end
end

local function log(msg)
  file_log(msg)
  local out_fn = env.out
  if type(out_fn) == "function" then
    pcall(out_fn, "[legion_manager][legion_ops] " .. tostring(msg))
  end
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
  local ok, value = pcall(fn, obj, ...)
  if ok then
    return value
  end
  return nil
end

-- 被毁灭/废弃的城池：区域已废弃或 settlement 为空接口，均不能作为攻击目标
local function is_region_destroyed(region)
  if region == nil then
    return true
  end
  if safe_call(region, "is_null_interface") == true then
    return true
  end
  if safe_call(region, "is_abandoned") == true then
    return true
  end
  local settlement = safe_call(region, "settlement")
  if settlement ~= nil and safe_call(settlement, "is_null_interface") == true then
    return true
  end
  return false
end

local function first_number(obj, names)
  for i = 1, #names do
    local v = safe_call(obj, names[i])
    if type(v) == "number" and v - v == 0 then
      return v
    end
  end
  return nil
end

local function to_int(v)
  if type(v) == "number" then
    if v - v == 0 and v == math.floor(v) then
      return v
    end
    return nil
  elseif type(v) == "string" then
    local n = tonumber(v)
    if n ~= nil and n - n == 0 and n == math.floor(n) then
      return n
    end
  end
  return nil
end

local function list_count(list)
  return tonumber(safe_call(list, "num_items")) or 0
end

local function list_item(list, index)
  local v = safe_call(list, "item_at", index)
  if v == nil then
    v = safe_call(list, "item", index)
  end
  return v
end

local function for_each_item(list, fn)
  local count = list_count(list)
  for i = 0, count - 1 do
    local item = list_item(list, i)
    if item ~= nil then
      local ok, err = pcall(fn, item, i)
      if not ok then
        log("list item callback failed: " .. tostring(err))
      end
    end
  end
end

local function localise(key, fallback)
  if type(key) ~= "string" or key == "" then
    return fallback or ""
  end
  local common = env.common
  if common ~= nil and type(common.get_localised_string) == "function" then
    local ok, s = pcall(common.get_localised_string, key)
    if ok and type(s) == "string" and s ~= "" then
      return s
    end
  end
  return fallback or key
end

local function get_player_key()
  local cm = env.cm
  if cm == nil then
    return ""
  end
  local ok, key = pcall(function()
    return cm:get_local_faction_name(true)
  end)
  if ok and type(key) == "string" then
    return key
  end
  return ""
end

local function get_faction(key)
  local cm = env.cm
  if cm == nil or type(key) ~= "string" or key == "" then
    return nil
  end
  local ok, faction = pcall(function()
    return cm:get_faction(key)
  end)
  if ok and faction ~= nil then
    return faction
  end
  return nil
end

local function entity_pos(obj)
  local x = first_number(obj, { "logical_position_x", "position_x", "display_position_x" })
  local y = first_number(obj, { "logical_position_y", "position_y", "display_position_y" })
  return x, y
end

local function get_region_pos(region)
  if region == nil then
    return nil, nil
  end
  local settlement = safe_call(region, "settlement")
  if settlement ~= nil then
    local sx, sy = entity_pos(settlement)
    if sx ~= nil and sy ~= nil then
      return sx, sy
    end
  end
  return nil, nil
end

local function char_province_key(char)
  if char == nil then
    return ""
  end
  if safe_call(char, "has_region") ~= true then
    return ""
  end
  local region = safe_call(char, "region")
  if region == nil then
    return ""
  end
  local key = safe_call(region, "province_name")
  if type(key) == "string" then
    return key
  end
  return ""
end

local function char_cqi_of(obj)
  if obj == nil then
    return nil
  end
  local cqi = to_int(safe_call(obj, "cqi"))
  if cqi == nil then
    cqi = to_int(safe_call(obj, "command_queue_index"))
  end
  return cqi
end

local function char_display_name(char)
  if char == nil then
    return ""
  end
  local cqi = char_cqi_of(char)
  if cqi ~= nil and env.cco ~= nil then
    local ok, name = pcall(function()
      return env.cco("CcoCampaignCharacter", tostring(cqi)):Call("Name")
    end)
    if ok and type(name) == "string" and name ~= "" then
      return name
    end
  end
  local fore = localise(safe_call(char, "get_forename"), "")
  local sur = localise(safe_call(char, "get_surname"), "")
  if sur ~= "" then
    if fore ~= "" then
      return fore .. " " .. sur
    end
    return sur
  end
  return fore
end

local function dist_sq(ax, ay, bx, by)
  local dx = (ax or 0) - (bx or 0)
  local dy = (ay or 0) - (by or 0)
  return dx * dx + dy * dy
end

local function get_anchor_info(anchor_mf_cqi)
  local mf_id = to_int(anchor_mf_cqi)
  if mf_id == nil then
    return nil
  end
  -- 优先直接按 mf_cqi 取将领与坐标，避免为单个锚点触发全部军队详情（HP/头像/CCO）构建
  local cm = env.cm
  if cm ~= nil then
    local ok_f, mf = pcall(function()
      return cm:get_military_force_by_cqi(mf_id)
    end)
    if ok_f and mf ~= nil then
      local gen = safe_call(mf, "general_character")
      if gen ~= nil then
        local px, py = entity_pos(gen)
        return {
          pos_x = px or 0,
          pos_y = py or 0,
          province_key = char_province_key(gen),
        }
      end
    end
  end
  if forces_ref ~= nil and type(forces_ref.get_player_active_forces) == "function" then
    local ok, list = pcall(forces_ref.get_player_active_forces)
    if ok and type(list) == "table" then
      for i = 1, #list do
        local f = list[i]
        if type(f) == "table" and to_int(f.mf_cqi) == mf_id then
          return {
            pos_x = tonumber(f.pos_x) or 0,
            pos_y = tonumber(f.pos_y) or 0,
            province_key = type(f.province_key) == "string" and f.province_key or "",
          }
        end
      end
    end
  end
  return nil
end

-- ---------------- 依赖注入与生命周期 ----------------

function M.set_env(new_env)
  env = new_env or {}
  cached_prov_graph = nil
end

function M.init(state_module, orders_module, forces_module, status_cb)
  state_ref = state_module
  orders_ref = orders_module
  forces_ref = forces_module
  if type(status_cb) == "function" then
    on_orders_status = status_cb
  else
    on_orders_status = nil
  end
  cached_prov_graph = nil
end

-- ---------------- 目标选取与指令规划（上层策略） ----------------

local function logical_pos(obj)
  if obj == nil then
    return nil, nil
  end
  local x = first_number(obj, { "logical_position_x" })
  local y = first_number(obj, { "logical_position_y" })
  if x == nil or y == nil then
    return nil, nil
  end
  return x, y
end

local function get_region_logical_pos(region)
  if region == nil then
    return nil, nil
  end
  local settlement = safe_call(region, "settlement")
  if settlement == nil then
    return nil, nil
  end
  return logical_pos(settlement)
end

local function distance_or_big(ax, ay, bx, by)
  if ax == nil or ay == nil or bx == nil or by == nil then
    return BIG_DISTANCE
  end
  return dist_sq(ax, ay, bx, by)
end

local function get_force_runtime_info(mf_cqi)
  local mf_id = to_int(mf_cqi)
  local cm = env.cm
  if mf_id == nil or cm == nil then
    return nil
  end
  local ok, mf = pcall(function()
    return cm:get_military_force_by_cqi(mf_id)
  end)
  if not ok or mf == nil then
    return nil
  end
  if safe_call(mf, "has_general") ~= true or safe_call(mf, "is_armed_citizenry") == true then
    return nil
  end
  local gen = safe_call(mf, "general_character")
  if gen == nil then
    return nil
  end
  local faction = safe_call(mf, "faction")
  local faction_key = safe_call(faction, "name")
  if type(faction_key) ~= "string" then
    faction_key = ""
  end
  local px, py = logical_pos(gen)
  return {
    mf_cqi = mf_id,
    mf = mf,
    gen = gen,
    char_cqi = char_cqi_of(gen),
    faction_key = faction_key,
    province_key = char_province_key(gen),
    has_pos = (px ~= nil and py ~= nil),
    pos_x = px or 0,
    pos_y = py or 0,
  }
end

local function normalize_target(target)
  if type(target) ~= "table" then
    return nil
  end
  if target.kind == "force" then
    local id = to_int(target.id)
    if id == nil then
      return nil
    end
    return { kind = "force", id = id, char_cqi = to_int(target.char_cqi) }
  elseif target.kind == "region" then
    if type(target.id) ~= "string" or target.id == "" then
      return nil
    end
    return { kind = "region", id = target.id }
  end
  return nil
end

local function resolve_attack_target(target)
  local normalized = normalize_target(target)
  if normalized == nil then
    return nil
  end
  if normalized.kind == "force" and normalized.char_cqi == nil then
    local pre = get_force_runtime_info(normalized.id)
    if pre ~= nil then
      normalized.char_cqi = pre.char_cqi
    end
  end
  return normalized
end

local function inspect_target(target)
  if orders_ref == nil or type(orders_ref.inspect_target) ~= "function" then
    return { ok = false, reason = "no_orders", clear = false }
  end
  local ok, res = pcall(orders_ref.inspect_target, target)
  if ok and type(res) == "table" then
    return res
  end
  return { ok = false, reason = "inspect_failed", clear = false }
end

-- 单次规划范围内的只读缓存：引擎状态在同步规划期间不变，缓存 inspect/reach/prediction/扫描结果
local function new_plan_cache()
  return {
    inspect = {},
    reach = {},
    region_candidates = {},
    force_entries = nil,
    predictions = {},
    legion_scores = {},
    force_scores = {},
  }
end

local function target_cache_key(target)
  if type(target) ~= "table" then
    return "?"
  end
  return tostring(target.kind) .. ":" .. tostring(target.id) .. ":" .. tostring(target.char_cqi or "")
end

local function get_plan_player(cache)
  if type(cache) == "table" then
    if cache.player_loaded then
      return cache.player_key, cache.player_faction
    end
    local key = get_player_key()
    local faction = get_faction(key)
    cache.player_key = key
    cache.player_faction = faction
    cache.player_loaded = true
    return key, faction
  end
  local key = get_player_key()
  return key, get_faction(key)
end

local function get_plan_war_list(player_faction, cache)
  if type(cache) == "table" then
    if cache.war_list_loaded then
      return cache.war_list
    end
    cache.war_list = safe_call(player_faction, "factions_at_war_with")
    cache.war_list_loaded = true
    return cache.war_list
  end
  return safe_call(player_faction, "factions_at_war_with")
end

local function cached_inspect_target(target, cache)
  if type(cache) ~= "table" then
    return inspect_target(target)
  end
  if cache.inspect == nil then
    cache.inspect = {}
  end
  local key = target_cache_key(target)
  local hit = cache.inspect[key]
  if hit == nil then
    hit = inspect_target(target)
    cache.inspect[key] = hit
  end
  return hit
end

local function cached_can_reach_now(legion_id, target, cache)
  if type(cache) ~= "table" then
    local ok_r, can = pcall(orders_ref.can_reach_target_now, legion_id, target)
    return ok_r and can == true
  end
  if cache.reach == nil then
    cache.reach = {}
  end
  local key = tostring(legion_id) .. "|" .. target_cache_key(target)
  local hit = cache.reach[key]
  if hit == nil then
    local ok_r, can = pcall(orders_ref.can_reach_target_now, legion_id, target)
    hit = ok_r and can == true
    cache.reach[key] = hit
  end
  return hit
end

local function cached_prediction(legion_id, cand, cache)
  if orders_ref == nil or type(orders_ref.get_legion_target_prediction) ~= "function" then
    return nil
  end
  local target = { kind = cand.kind, id = cand.id }
  if type(cache) == "table" then
    if cache.predictions == nil then
      cache.predictions = {}
    end
    local key = tostring(legion_id) .. "|" .. tostring(cand.kind) .. ":" .. tostring(cand.id)
    local hit = cache.predictions[key]
    if hit ~= nil then
      if hit == false then
        return nil
      end
      return hit
    end
    local ok_p, res = pcall(orders_ref.get_legion_target_prediction, legion_id, target)
    if ok_p and type(res) == "table" and res.available == true and type(res.ratio) == "number" then
      cache.predictions[key] = res
      return res
    end
    cache.predictions[key] = false
    return nil
  end
  local ok_p, res = pcall(orders_ref.get_legion_target_prediction, legion_id, target)
  if ok_p and type(res) == "table" and res.available == true and type(res.ratio) == "number" then
    return res
  end
  return nil
end

local function cached_legion_score(legion_id, cache)
  if orders_ref == nil or type(orders_ref.estimate_legion_score) ~= "function" then
    return 0
  end
  if type(cache) == "table" then
    if cache.legion_scores == nil then
      cache.legion_scores = {}
    end
    local key = tostring(legion_id)
    local hit = cache.legion_scores[key]
    if hit ~= nil then
      return hit
    end
    local ok_ls, v = pcall(orders_ref.estimate_legion_score, legion_id)
    local score = (ok_ls and type(v) == "number") and v or 0
    cache.legion_scores[key] = score
    return score
  end
  local ok_ls, v = pcall(orders_ref.estimate_legion_score, legion_id)
  if ok_ls and type(v) == "number" then
    return v
  end
  return 0
end

local function cached_force_score(cand, cache)
  if orders_ref == nil or type(orders_ref.estimate_force_score) ~= "function" then
    return 0
  end
  if type(cache) == "table" then
    if cache.force_scores == nil then
      cache.force_scores = {}
    end
    local key = tostring(cand.kind) .. ":" .. tostring(cand.id)
    local hit = cache.force_scores[key]
    if hit ~= nil then
      return hit
    end
    local ok_es, v = pcall(orders_ref.estimate_force_score, cand.mf, cand.gen)
    local score = (ok_es and type(v) == "number") and v or 0
    cache.force_scores[key] = score
    return score
  end
  local ok_es, v = pcall(orders_ref.estimate_force_score, cand.mf, cand.gen)
  if ok_es and type(v) == "number" then
    return v
  end
  return 0
end

local function target_error_key(reason)
  local r = tostring(reason or "")
  if r == "" or r == "bad_target" then
    return "err_bad_target"
  end
  return "orders_target_" .. r
end

local function notify_status(key)
  if type(on_orders_status) == "function" then
    pcall(on_orders_status, key)
  end
end

local function clear_legion_directive_if_needed(legion_id)
  if legion_id ~= nil and state_ref ~= nil and type(state_ref.set_legion_directive) == "function" then
    pcall(state_ref.set_legion_directive, legion_id, { mode = "none" })
  end
end

-- 在军团指令上记录目标选取状态（如无可胜目标），供 UI 军团状态栏显示；传 nil 清除
local function set_legion_target_status(legion_id, status)
  if state_ref == nil or type(state_ref.get_legion) ~= "function"
    or type(state_ref.set_legion_directive) ~= "function" then
    return
  end
  local ok_l, legion = pcall(state_ref.get_legion, legion_id)
  if not ok_l or type(legion) ~= "table" or type(legion.directive) ~= "table" then
    return
  end
  local d = legion.directive
  if (d.target_status or nil) == (status or nil) then
    return
  end
  pcall(state_ref.set_legion_directive, legion_id, {
    mode = d.mode,
    province_key = d.province_key,
    target_kind = d.target_kind,
    target_id = d.target_id,
    target_char_cqi = d.target_char_cqi,
    chain_provinces = d.chain_provinces,
    target_status = status,
  })
end

local function has_pending_follow_changes(legion_id)
  if orders_ref == nil or type(orders_ref.has_pending_follow_changes) ~= "function" then
    return false
  end
  local ok, res = pcall(orders_ref.has_pending_follow_changes, legion_id)
  return ok and res == true
end

local function candidate_kind_rank(kind)
  if kind == "force" then
    return 1
  end
  return 2
end

local function candidate_before(a, b)
  -- 排序规则：本回合能攻击到的目标优先，同层再按欧式距离升序
  local ra = a.can_reach_now == true and 0 or 1
  local rb = b.can_reach_now == true and 0 or 1
  if ra ~= rb then
    return ra < rb
  end
  local da = a.dist_sq or BIG_DISTANCE
  local db = b.dist_sq or BIG_DISTANCE
  if da ~= db then
    return da < db
  end
  local ka = candidate_kind_rank(a.kind)
  local kb = candidate_kind_rank(b.kind)
  if ka ~= kb then
    return ka < kb
  end
  local sa = tostring(a.sort_id or "")
  local sb = tostring(b.sort_id or "")
  return sa < sb
end

local function collect_enemy_region_candidates(province_key, ax, ay, cache)
  local cache_key = nil
  if type(cache) == "table" then
    if cache.region_candidates == nil then
      cache.region_candidates = {}
    end
    cache_key = tostring(province_key) .. "|" .. tostring(ax) .. "," .. tostring(ay)
    if cache.region_candidates[cache_key] ~= nil then
      return cache.region_candidates[cache_key]
    end
  end
  local candidates = {}
  local player_key, player_faction = get_plan_player(cache)
  if player_faction == nil or type(province_key) ~= "string" or province_key == "" then
    if cache_key ~= nil then
      cache.region_candidates[cache_key] = candidates
    end
    return candidates
  end
  local war_list = get_plan_war_list(player_faction, cache)
  for_each_item(war_list, function(enemy_faction)
    local region_list = safe_call(enemy_faction, "region_list")
    for_each_item(region_list, function(region)
      if is_region_destroyed(region) then
        if safe_call(region, "province_name") == province_key then
          log("skip destroyed region=" .. tostring(safe_call(region, "name"))
            .. " prov=" .. tostring(province_key))
        end
        return
      end
      if safe_call(region, "province_name") ~= province_key then
        return
      end
      local owner = safe_call(region, "owning_faction")
      if owner == nil or safe_call(owner, "is_null_interface") == true then
        return
      end
      if safe_call(owner, "name") == player_key then
        return
      end
      local rkey = safe_call(region, "name")
      if type(rkey) ~= "string" or rkey == "" then
        return
      end
      local target = { kind = "region", id = rkey }
      local check = cached_inspect_target(target, cache)
      if not check.ok then
        return
      end
      local rx, ry = get_region_logical_pos(region)
      candidates[#candidates + 1] = {
        kind = "region",
        id = rkey,
        target = target,
        dist_sq = distance_or_big(ax, ay, rx, ry),
        sort_id = tostring(rkey),
        region = region,
      }
    end)
  end)
  if cache_key ~= nil then
    cache.region_candidates[cache_key] = candidates
  end
  return candidates
end

-- 单次规划内仅全量遍历一次所有敌方军队，后续按省份/可见性过滤复用
local function get_enemy_force_entries(player_key, player_faction, cache)
  if type(cache) == "table" and cache.force_entries ~= nil then
    return cache.force_entries
  end
  local entries = {}
  local war_list = get_plan_war_list(player_faction, cache)
  for_each_item(war_list, function(enemy_faction)
    local mf_list = safe_call(enemy_faction, "military_force_list")
    for_each_item(mf_list, function(mf)
      if safe_call(mf, "has_general") ~= true or safe_call(mf, "is_armed_citizenry") == true then
        return
      end
      local gen = safe_call(mf, "general_character")
      if gen == nil or safe_call(gen, "has_region") ~= true then
        return
      end
      local region = safe_call(gen, "region")
      if region == nil then
        return
      end
      local province_key = safe_call(region, "province_name")
      if type(province_key) ~= "string" or province_key == "" then
        return
      end
      entries[#entries + 1] = {
        mf = mf,
        gen = gen,
        province_key = province_key,
      }
    end)
  end)
  if type(cache) == "table" then
    cache.force_entries = entries
  end
  return entries
end

local function collect_enemy_force_candidates(province_key, ax, ay, opts, cache)
  local candidates = {}
  opts = type(opts) == "table" and opts or {}
  local player_key, player_faction = get_plan_player(cache)
  if player_faction == nil or type(province_key) ~= "string" or province_key == "" then
    return candidates
  end
  local visible_only = opts.visible_only ~= false
  local skip_in_settlement = opts.skip_in_settlement ~= false
  local entries = get_enemy_force_entries(player_key, player_faction, cache)
  for i = 1, #entries do
    local entry = entries[i]
    if entry.province_key == province_key then
      local gen = entry.gen
      -- 驻城军不作出兵 force 候选，交由对应敌城 region 目标处理
      if not skip_in_settlement or safe_call(gen, "in_settlement") ~= true then
        local visible = true
        if visible_only then
          if entry.visible == nil then
            local ok_vis, vis = pcall(function()
              return gen:is_visible_to_faction(player_key)
            end)
            entry.visible = ok_vis and vis == true
          end
          visible = entry.visible
        end
        if visible then
          if entry.mf_cqi == nil then
            entry.mf_cqi = to_int(safe_call(entry.mf, "command_queue_index")) or false
          end
          local mf_cqi = entry.mf_cqi or nil
          if mf_cqi ~= nil then
            if entry.char_cqi == nil then
              entry.char_cqi = char_cqi_of(gen) or false
            end
            local char_cqi = entry.char_cqi or nil
            if char_cqi ~= nil then
              local target = { kind = "force", id = mf_cqi, char_cqi = char_cqi }
              local check = cached_inspect_target(target, cache)
              if check.ok or (not visible_only and check.reason == "invisible") then
                if entry.pos_done ~= true then
                  entry.pos_x, entry.pos_y = logical_pos(gen)
                  entry.pos_done = true
                end
                candidates[#candidates + 1] = {
                  kind = "force",
                  id = mf_cqi,
                  char_cqi = char_cqi,
                  target = target,
                  dist_sq = distance_or_big(ax, ay, entry.pos_x, entry.pos_y),
                  sort_id = tostring(mf_cqi),
                  mf = entry.mf,
                  gen = gen,
                }
              end
            end
          end
        end
      end
    end
  end
  return candidates
end

local function collect_province_targets(province_key, ax, ay, kinds, opts)
  local candidates = {}
  opts = type(opts) == "table" and opts or {}
  local cache = opts.cache
  local want_force = kinds == nil
  local want_region = kinds == nil
  if kinds ~= nil then
    for i = 1, #kinds do
      if kinds[i] == "force" then
        want_force = true
      elseif kinds[i] == "region" then
        want_region = true
      end
    end
  end
  local visible_only = opts.visible_only ~= false
  local skip_in_settlement = opts.skip_in_settlement ~= false
  local legion_id = opts.legion_id
  local cache_key = nil
  if type(cache) == "table" then
    if cache.candidate_lists == nil then
      cache.candidate_lists = {}
    end
    cache_key = tostring(province_key) .. "|" .. tostring(ax) .. "," .. tostring(ay)
      .. "|" .. tostring(want_force) .. "|" .. tostring(want_region)
      .. "|" .. tostring(visible_only) .. "|" .. tostring(skip_in_settlement)
      .. "|" .. tostring(legion_id)
    if cache.candidate_lists[cache_key] ~= nil then
      return cache.candidate_lists[cache_key]
    end
  end
  if want_region then
    local regions = collect_enemy_region_candidates(province_key, ax, ay, cache)
    for i = 1, #regions do
      candidates[#candidates + 1] = regions[i]
    end
  end
  if want_force then
    local forces = collect_enemy_force_candidates(province_key, ax, ay, {
      visible_only = opts.visible_only,
      skip_in_settlement = opts.skip_in_settlement,
    }, cache)
    for i = 1, #forces do
      candidates[#candidates + 1] = forces[i]
    end
  end
  -- 本回合攻击可达性：能打到的目标排在前面，同层再按欧式距离
  if legion_id ~= nil and orders_ref ~= nil and type(orders_ref.can_reach_target_now) == "function" then
    for i = 1, #candidates do
      local cand = candidates[i]
      cand.can_reach_now = cached_can_reach_now(legion_id, cand.target, cache)
    end
  end
  table.sort(candidates, candidate_before)
  if cache_key ~= nil then
    cache.candidate_lists[cache_key] = candidates
  end
  return candidates
end

local function get_leader_logical_pos(leader)
  if leader == nil or leader.gen == nil then
    return nil, nil
  end
  return logical_pos(leader.gen)
end

local function find_province_defend_pos(province_key)
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return nil
  end
  local region_list = safe_call(player_faction, "region_list")
  if region_list == nil then
    return nil
  end
  local fallback = nil
  local capital = nil
  for_each_item(region_list, function(region)
    if safe_call(region, "province_name") ~= province_key then
      return
    end
    if is_region_destroyed(region) then
      return
    end
    local settlement = safe_call(region, "settlement")
    if settlement == nil then
      return
    end
    local x, y = entity_pos(settlement)
    if x == nil or y == nil then
      return
    end
    if fallback == nil then
      fallback = { x = x, y = y }
    end
    if capital == nil and safe_call(region, "is_province_capital") == true then
      capital = { x = x, y = y }
    end
  end)
  return capital or fallback
end

local function execute_plan(legion_id, plan)
  if type(plan) ~= "table" or plan.action == nil or orders_ref == nil then
    return false
  end
  if plan.action == "combat" then
    if type(orders_ref.execute_combat) ~= "function" then
      return false
    end
    local ok, res = pcall(orders_ref.execute_combat, legion_id, plan.target)
    return ok and res == true
  elseif plan.action == "defend" then
    if type(orders_ref.execute_defend) ~= "function" then
      return false
    end
    local ok, res = pcall(orders_ref.execute_defend, legion_id, plan.x, plan.y)
    return ok and res == true
  elseif plan.action == "follow" then
    if type(orders_ref.execute_follow) ~= "function" then
      return false
    end
    local ok, res = pcall(orders_ref.execute_follow, legion_id)
    return ok and res == true
  end
  return false
end

local function effective_win_ratio(prediction)
  local ratio = type(prediction) == "table" and tonumber(prediction.ratio) or 0
  local inacc = type(prediction) == "table" and tonumber(prediction.inaccuracy) or 0
  if ratio == nil then
    ratio = 0
  end
  if inacc == nil or inacc < 0 then
    inacc = 0
  end
  return ratio - PREDICTION_INACCURACY_WEIGHT * inacc
end

local function combat_style_threshold(legion)
  local style = type(legion) == "table" and legion.combat_style or DEFAULT_COMBAT_STYLE
  return COMBAT_STYLE_THRESHOLDS[style] or COMBAT_STYLE_THRESHOLDS[DEFAULT_COMBAT_STYLE]
end

local function evaluate_target_candidate(legion_id, cand, fallback_state, win_ratio_min, cache)
  local prediction = cached_prediction(legion_id, cand, cache)
  if prediction ~= nil then
    local effective = effective_win_ratio(prediction)
    cand.prediction = prediction
    cand.effective_ratio = effective
    log("target eval legion=" .. tostring(legion_id) .. " kind=" .. tostring(cand.kind)
      .. " id=" .. tostring(cand.id) .. " ratio=" .. tostring(prediction.ratio)
      .. " inacc=" .. tostring(prediction.inaccuracy) .. " effective=" .. tostring(effective)
      .. " min=" .. tostring(win_ratio_min))
    return effective >= win_ratio_min
  end
  if cand.kind == "region" then
    -- 原版城池/驻军预判不可用：暂无自定义守军估算，沿用可打
    log("target eval fallback legion=" .. tostring(legion_id) .. " region=" .. tostring(cand.id)
      .. " no prediction; attackable")
    return true
  end
  -- 敌军原版预判不可用：回退自定义全军团评分
  if fallback_state.legion_score == nil then
    fallback_state.legion_score = cached_legion_score(legion_id, cache)
  end
  local enemy_score = cached_force_score(cand, cache)
  log("target eval fallback legion=" .. tostring(legion_id) .. " force=" .. tostring(cand.id)
    .. " score=" .. tostring(fallback_state.legion_score) .. " vs " .. tostring(enemy_score))
  if enemy_score <= 0 then
    return true
  end
  return fallback_state.legion_score >= enemy_score * AUTO_SCORE_AVOID_RATIO
end

-- 规则：候选已按距离升序；敌军与敌城都要过“打得过”判定，取最近的可打目标
local function select_combat_target(legion_id, candidates, win_ratio_min, cache)
  local fallback_state = {}
  local saw_unwinnable = false
  if type(candidates) == "table" then
    for i = 1, #candidates do
      local cand = candidates[i]
      if type(cand) == "table" and (cand.kind == "force" or cand.kind == "region") then
        if evaluate_target_candidate(legion_id, cand, fallback_state, win_ratio_min, cache) then
          return cand, { all_too_strong = false }
        end
        saw_unwinnable = true
      end
    end
  end
  return nil, { all_too_strong = saw_unwinnable }
end

local function plan_garrison(legion_id, province_key)
  local legion = state_ref ~= nil and type(state_ref.get_legion) == "function" and state_ref.get_legion(legion_id) or nil
  if legion == nil then
    return { msg = "err_no_legion", notified = false }
  end
  local leader = legion.leader_mf_cqi ~= nil and get_force_runtime_info(legion.leader_mf_cqi) or nil
  if leader == nil then
    notify_status("orders_no_leader")
    return { msg = "err_no_leader", notified = true }
  end
  local lx, ly = get_leader_logical_pos(leader)
  local win_ratio_min = combat_style_threshold(legion)
  local cache = new_plan_cache()
  local candidates = collect_province_targets(province_key, lx, ly, { "force", "region" }, {
    visible_only = true,
    skip_in_settlement = true,
    legion_id = legion_id,
    cache = cache,
  })
  local chosen, choose_info = select_combat_target(legion_id, candidates, win_ratio_min, cache)
  if chosen ~= nil then
    set_legion_target_status(legion_id, nil)
    log("garrison legion=" .. tostring(legion_id) .. " prov=" .. tostring(province_key)
      .. " style=" .. tostring(legion.combat_style or DEFAULT_COMBAT_STYLE)
      .. " win_min=" .. tostring(win_ratio_min)
      .. " target=" .. tostring(chosen.kind) .. ":" .. tostring(chosen.id))
    return { action = "combat", target = chosen.target, msg = "ok_garrison_attack", notified = false }
  end
  local all_too_strong = type(choose_info) == "table" and choose_info.all_too_strong == true
  if all_too_strong then
    set_legion_target_status(legion_id, "no_winning_target")
    notify_status("orders_no_winning_target")
    log("garrison no winning target legion=" .. tostring(legion_id) .. " prov=" .. tostring(province_key))
  else
    set_legion_target_status(legion_id, nil)
  end
  if leader.province_key == province_key then
    if has_pending_follow_changes(legion_id) then
      return { action = "follow", msg = "ok_garrison_regroup", notified = all_too_strong }
    end
    if not all_too_strong then
      notify_status("orders_standby")
    end
    -- all_too_strong 时已提示 orders_no_winning_target，否则已提示 orders_standby
    return { msg = "ok_standby", notified = true }
  end
  local pos = find_province_defend_pos(province_key)
  if pos == nil then
    notify_status("orders_no_defend_target")
    return { msg = "ok_no_defend_target", notified = true }
  end
  return { action = "defend", x = pos.x, y = pos.y, msg = "ok_defend", notified = all_too_strong }
end

local function plan_conquer(legion_id, province_key)
  local legion = state_ref ~= nil and type(state_ref.get_legion) == "function" and state_ref.get_legion(legion_id) or nil
  if legion == nil or legion.leader_mf_cqi == nil then
    return { msg = "err_no_leader", notified = false }
  end
  local leader = get_force_runtime_info(legion.leader_mf_cqi)
  if leader == nil then
    return { msg = "err_no_leader", notified = false }
  end
  local lx, ly = get_leader_logical_pos(leader)
  local win_ratio_min = combat_style_threshold(legion)
  local cache = new_plan_cache()
  local directive = legion.directive or {}
  local chain = {}
  if type(directive.chain_provinces) == "table" then
    for i = 1, #directive.chain_provinces do
      local pk = directive.chain_provinces[i]
      if type(pk) == "string" and pk ~= "" then
        chain[#chain + 1] = pk
      end
    end
  end
  local chain_seen = {}
  for i = 1, #chain do
    chain_seen[chain[i]] = true
  end
  local current = province_key
  local visited = {}
  local notified = false

  local function finish_conquer_done(reason)
    log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
      .. " done reason=" .. tostring(reason))
    clear_legion_directive_if_needed(legion_id)
    notify_status("orders_conquer_done")
    notified = true
    if has_pending_follow_changes(legion_id) then
      return { action = "follow", msg = "ok_conquer_done_regroup", notified = true }
    end
    return { msg = "ok_conquer_done", notified = true }
  end

  for _ = 1, MAX_CONQUER_CHAIN_STEPS do
    if visited[current] then
      break
    end
    visited[current] = true

    local visible = collect_province_targets(current, lx, ly, { "force", "region" }, {
      visible_only = true,
      skip_in_settlement = true,
      legion_id = legion_id,
      cache = cache,
    })
    if #visible > 0 then
      local cand, choose_info = select_combat_target(legion_id, visible, win_ratio_min, cache)
      if cand ~= nil then
        set_legion_target_status(legion_id, nil)
        log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
          .. " style=" .. tostring(legion.combat_style or DEFAULT_COMBAT_STYLE)
          .. " win_min=" .. tostring(win_ratio_min)
          .. " target=" .. tostring(cand.kind) .. ":" .. tostring(cand.id)
          .. " leader_pos=" .. tostring(lx) .. "," .. tostring(ly))
        return { action = "combat", target = cand.target, msg = "ok_conquer", notified = notified }
      end
      if type(choose_info) == "table" and choose_info.all_too_strong == true then
        set_legion_target_status(legion_id, "no_winning_target")
        notify_status("orders_no_winning_target")
        notified = true
        log("conquer no winning target legion=" .. tostring(legion_id) .. " prov=" .. tostring(current))
        if has_pending_follow_changes(legion_id) then
          return { action = "follow", msg = "ok_conquer_hold", notified = true }
        end
        return { msg = "ok_conquer_hold", notified = true }
      end
    else
      set_legion_target_status(legion_id, nil)
    end

    local hidden = collect_province_targets(current, lx, ly, { "force" }, {
      visible_only = false,
      skip_in_settlement = true,
      legion_id = legion_id,
      cache = cache,
    })
    if #hidden > 0 then
      log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
        .. " hidden_enemy=" .. tostring(hidden[1].id) .. "; hold")
      notify_status("orders_conquer_hold")
      notified = true
      if has_pending_follow_changes(legion_id) then
        return { action = "follow", msg = "ok_conquer_hold", notified = true }
      end
      return { msg = "ok_conquer_hold", notified = true }
    end

    local graph = ensure_province_graph()
    if graph == nil then
      return finish_conquer_done("no_graph")
    end
    local anchors = { current }
    for i = 1, #chain do
      anchors[#anchors + 1] = chain[i]
    end
    local candidate_provs = {}
    for i = 1, #anchors do
      local neighbors = graph.adj[anchors[i]]
      if neighbors ~= nil then
        for npk in pairs(neighbors) do
          candidate_provs[npk] = true
        end
      end
    end
    local best_pk = nil
    local best_dist = nil
    local saw_unwinnable_next = false
    for npk in pairs(candidate_provs) do
      if npk ~= current and not chain_seen[npk] and not visited[npk] then
        local next_cands = collect_province_targets(npk, lx, ly, { "force", "region" }, {
          visible_only = true,
          skip_in_settlement = true,
          legion_id = legion_id,
          cache = cache,
        })
        if #next_cands > 0 then
          local next_cand, next_info = select_combat_target(legion_id, next_cands, win_ratio_min, cache)
          if next_cand ~= nil then
            local d = next_cand.dist_sq or BIG_DISTANCE
            if best_pk == nil or d < best_dist or (d == best_dist and tostring(npk) < tostring(best_pk)) then
              best_pk = npk
              best_dist = d
            end
          elseif type(next_info) == "table" and next_info.all_too_strong == true then
            saw_unwinnable_next = true
          end
        end
      end
    end
    if best_pk == nil then
      if saw_unwinnable_next then
        set_legion_target_status(legion_id, "no_winning_target")
        notify_status("orders_no_winning_target")
        notified = true
        log("conquer next province all too strong legion=" .. tostring(legion_id)
          .. " prov=" .. tostring(current))
        if has_pending_follow_changes(legion_id) then
          return { action = "follow", msg = "ok_conquer_hold", notified = true }
        end
        return { msg = "ok_conquer_hold", notified = true }
      end
      return finish_conquer_done("no_next_province")
    end
    if not chain_seen[current] then
      chain[#chain + 1] = current
      chain_seen[current] = true
    end
    log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
      .. " cleared -> next=" .. tostring(best_pk) .. " dist=" .. tostring(best_dist))
    if state_ref ~= nil and type(state_ref.set_legion_directive) == "function" then
      pcall(state_ref.set_legion_directive, legion_id, {
        mode = "conquer",
        province_key = best_pk,
        chain_provinces = chain,
      })
    end
    notify_status("orders_conquer_next")
    notified = true
    current = best_pk
  end

  return finish_conquer_done("step_limit")
end

-- ---------------- 军团逻辑管理 ----------------

function M.create_legion(name)
  local id = nil
  if state_ref ~= nil and type(state_ref.create_legion) == "function" then
    local ok, created = pcall(state_ref.create_legion, name, nil)
    if ok then
      id = created
    end
  end
  if id == nil then
    return false, nil
  end
  local display_name = name
  if state_ref ~= nil and type(state_ref.get_legion) == "function" then
    local legion = state_ref.get_legion(id)
    if type(legion) == "table" and type(legion.name) == "string" then
      display_name = legion.name
    end
  end
  return true, { id = id, name = display_name }
end

function M.rename_legion(legion_id, name)
  if state_ref == nil or type(state_ref.rename_legion) ~= "function" then
    return false
  end
  local ok, renamed = pcall(state_ref.rename_legion, legion_id, name)
  return ok and renamed == true
end

function M.cancel_legion_orders(legion_id)
  if orders_ref ~= nil and type(orders_ref.cancel_legion) == "function" then
    pcall(orders_ref.cancel_legion, legion_id)
  end
end

function M.cancel_queue()
  if orders_ref ~= nil and type(orders_ref.cancel_queue) == "function" then
    pcall(orders_ref.cancel_queue)
  end
end

function M.reconcile_state()
  if state_ref ~= nil and type(state_ref.reconcile_state) == "function" then
    local ok, changed = pcall(state_ref.reconcile_state)
    return ok and changed == true
  end
  return false
end

function M.is_busy()
  if orders_ref == nil or type(orders_ref.is_busy) ~= "function" then
    return false
  end
  local ok, busy = pcall(orders_ref.is_busy)
  return ok and busy == true
end

function M.delete_legion(legion_id)
  M.cancel_legion_orders(legion_id)
  if state_ref == nil or type(state_ref.delete_legion) ~= "function" then
    return false
  end
  local ok, deleted = pcall(state_ref.delete_legion, legion_id)
  return ok and deleted == true
end

function M.set_leader(legion_id, mf_cqi)
  M.cancel_legion_orders(legion_id)
  if state_ref == nil or type(state_ref.set_leader) ~= "function" then
    return false
  end
  local ok, done = pcall(state_ref.set_leader, legion_id, mf_cqi)
  return ok and done == true
end

function M.remove_member(legion_id, mf_cqi)
  M.cancel_legion_orders(legion_id)
  if state_ref == nil or type(state_ref.remove_member) ~= "function" then
    return false
  end
  local ok, done = pcall(state_ref.remove_member, legion_id, mf_cqi)
  return ok and done == true
end

function M.add_member(legion_id, mf_cqi)
  if state_ref == nil or type(state_ref.add_member) ~= "function" then
    return false
  end
  local ok, done = pcall(state_ref.add_member, legion_id, mf_cqi)
  return ok and done == true
end

function M.get_legion_anchor_mf(legion_id)
  if state_ref ~= nil and type(state_ref.get_legion) == "function" then
    local ok, legion = pcall(state_ref.get_legion, legion_id)
    if ok and type(legion) == "table" then
      if legion.leader_mf_cqi ~= nil then
        return legion.leader_mf_cqi
      end
      if type(legion.members) == "table" and legion.members[1] ~= nil then
        return legion.members[1]
      end
    end
  end
  return nil
end

function M.set_combat_style(legion_id, style)
  if state_ref == nil or type(state_ref.set_legion_combat_style) ~= "function" then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and type(state_ref.get_legion) == "function" and state_ref.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  local ok, res = pcall(state_ref.set_legion_combat_style, id, style)
  if ok and res == true then
    log("set_combat_style legion=" .. tostring(id) .. " style=" .. tostring(style))
    return true, "ok_style"
  end
  return false, "err_bad_style"
end

-- ---------------- 指令校验与写入（上层操作） ----------------

function M.set_idle_legion(legion_id)
  if state_ref == nil or type(state_ref.set_legion_directive) ~= "function" then
    return false
  end
  local ok, res = pcall(state_ref.set_legion_directive, legion_id, { mode = "none" })
  if ok and res == true then
    M.cancel_legion_orders(legion_id)
    return true
  end
  return false
end

function M.follow_legion(legion_id)
  if state_ref == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state_ref.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if orders_ref == nil or type(orders_ref.execute_follow) ~= "function" then
    return false, "status_no_orders"
  end
  M.cancel_legion_orders(id)
  local ok = state_ref.set_legion_directive(id, { mode = "none" })
  if not ok then
    return false, "err_set_directive"
  end
  local ok_exec, err = pcall(orders_ref.execute_follow, id)
  if not ok_exec then
    log("execute_follow failed: " .. tostring(err))
    return false, "status_order_failed"
  end
  return true, "ok_follow"
end

function M.garrison_legion(legion_id, province_key)
  if state_ref == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state_ref.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  if orders_ref == nil or type(orders_ref.execute_combat) ~= "function" then
    return false, "status_no_orders"
  end
  M.cancel_legion_orders(id)
  local ok = state_ref.set_legion_directive(id, { mode = "garrison", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  if type(orders_ref.prepare_legion) == "function" then
    pcall(orders_ref.prepare_legion, id)
  end
  log("execute_garrison legion=" .. tostring(id) .. " prov=" .. tostring(province_key))
  local plan = plan_garrison(id, province_key)
  local ok_exec, err = pcall(execute_plan, id, plan)
  if not ok_exec then
    log("execute_garrison failed: " .. tostring(err))
    return false, "status_order_failed"
  end
  log("execute_garrison task=" .. tostring(plan ~= nil and plan.action ~= nil)
    .. " msg=" .. tostring(plan ~= nil and plan.msg))
  return true, "ok_garrison"
end

function M.attack_legion(legion_id, target_id)
  if state_ref == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state_ref.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if orders_ref == nil or type(orders_ref.execute_attack) ~= "function" then
    return false, "status_no_orders"
  end
  local normalized = resolve_attack_target({ kind = "force", id = target_id })
  if type(normalized) ~= "table" then
    return false, "err_bad_target"
  end
  local check = inspect_target(normalized)
  if not check.ok then
    log("attack_legion target invalid legion=" .. tostring(id)
      .. " target=" .. tostring(normalized.id) .. " reason=" .. tostring(check.reason))
    return false, target_error_key(check.reason)
  end
  M.cancel_legion_orders(id)
  local ok = state_ref.set_legion_directive(id, {
    mode = "attack",
    target_kind = normalized.kind,
    target_id = normalized.id,
    target_char_cqi = normalized.char_cqi,
  })
  if not ok then
    return false, "err_set_directive"
  end
  local ok_exec, outcome, reason, should_clear = pcall(orders_ref.execute_attack, id, normalized)
  if not ok_exec then
    log("execute_attack failed: " .. tostring(outcome))
    return false, "status_order_failed"
  end
  if outcome == "started" then
    return true, "ok_attack"
  elseif outcome == "pending" then
    return true, "ok_attack_pending"
  elseif outcome == "target_cleared" then
    if should_clear and type(state_ref.set_legion_directive) == "function" then
      pcall(state_ref.set_legion_directive, id, { mode = "none" })
    end
    log("attack_legion execute cleared legion=" .. tostring(id)
      .. " reason=" .. tostring(reason))
    return false, target_error_key(reason)
  end
  return false, "err_no_legion"
end

function M.conquer_legion(legion_id, province_key)
  if state_ref == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state_ref.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  if orders_ref == nil or type(orders_ref.execute_combat) ~= "function" then
    return false, "status_no_orders"
  end
  M.cancel_legion_orders(id)
  local ok = state_ref.set_legion_directive(id, { mode = "conquer", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  if type(orders_ref.prepare_legion) == "function" then
    pcall(orders_ref.prepare_legion, id)
  end
  log("execute_conquer legion=" .. tostring(id) .. " prov=" .. tostring(province_key))
  local ok_plan, plan = pcall(plan_conquer, id, province_key)
  if not ok_plan then
    log("plan_conquer failed: " .. tostring(plan))
    return false, "status_order_failed"
  end
  local ok_exec, err = pcall(execute_plan, id, plan)
  if not ok_exec then
    log("execute_conquer failed: " .. tostring(err))
    return false, "status_order_failed"
  end
  local msg = type(plan) == "table" and plan.msg or nil
  log("execute_conquer task=" .. tostring(type(plan) == "table" and plan.action ~= nil)
    .. " msg=" .. tostring(msg))
  if msg == "err_no_leader" then
    return true, "ok_conquer_pending"
  end
  return true, msg or "ok_conquer"
end

-- ---------------- 指令目标查询（上层） ----------------

ensure_province_graph = function()
  if cached_prov_graph ~= nil then
    return cached_prov_graph
  end
  local cm = env.cm
  local model = cm ~= nil and safe_call(cm, "model") or nil
  local world = model ~= nil and safe_call(model, "world") or nil
  local rm = world ~= nil and safe_call(world, "region_manager") or nil
  local all_regions = rm ~= nil and safe_call(rm, "region_list") or nil
  if all_regions == nil then
    return nil
  end
  local adj = {}
  local centers = {}
  for_each_item(all_regions, function(region)
    local pk = safe_call(region, "province_name")
    if type(pk) == "string" and pk ~= "" then
      if adj[pk] == nil then
        adj[pk] = {}
      end
      local rx, ry = get_region_pos(region)
      if rx ~= nil and ry ~= nil then
        centers[#centers + 1] = { pk = pk, x = rx, y = ry }
      end
      local adj_list = safe_call(region, "adjacent_region_list")
      if adj_list ~= nil then
        for_each_item(adj_list, function(adj_reg)
          local apk = safe_call(adj_reg, "province_name")
          if type(apk) == "string" and apk ~= "" and apk ~= pk then
            adj[pk][apk] = true
          end
        end)
      end
    end
  end)
  cached_prov_graph = { adj = adj, centers = centers }
  return cached_prov_graph
end

local function get_nearby_provinces_map(anchor_mf_cqi, max_hops)
  local hops_limit = max_hops or NEARBY_PROVINCE_HOPS
  local anchor = anchor_mf_cqi ~= nil and get_anchor_info(anchor_mf_cqi) or nil
  if anchor == nil then
    return nil, nil, nil
  end
  local ax, ay = anchor.pos_x, anchor.pos_y
  local start_prov = anchor.province_key or ""

  local graph = ensure_province_graph()
  if graph == nil then
    if start_prov ~= "" then
      return { [start_prov] = 0 }, ax, ay
    end
    return nil, ax, ay
  end

  if start_prov == "" then
    local nearest_d = BIG_DISTANCE
    for i = 1, #graph.centers do
      local c = graph.centers[i]
      local d = dist_sq(ax, ay, c.x, c.y)
      if d < nearest_d then
        nearest_d = d
        start_prov = c.pk
      end
    end
  end
  if start_prov == "" then
    return nil, ax, ay
  end

  local hops = { [start_prov] = 0 }
  local frontier = { start_prov }
  for h = 1, hops_limit do
    local next_frontier = {}
    for fi = 1, #frontier do
      local neighbors = graph.adj[frontier[fi]]
      if neighbors ~= nil then
        for apk in pairs(neighbors) do
          if hops[apk] == nil then
            hops[apk] = h
            next_frontier[#next_frontier + 1] = apk
          end
        end
      end
    end
    if #next_frontier == 0 then
      break
    end
    frontier = next_frontier
  end

  return hops, ax, ay
end

function M.get_player_provinces(anchor_mf_cqi)
  local result = {}
  if anchor_mf_cqi == nil then
    return result
  end
  local player_key = get_player_key()
  local faction = get_faction(player_key)
  if faction == nil then
    return result
  end
  local hops = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
  if hops == nil then
    return result
  end
  local region_list = safe_call(faction, "region_list")
  local by_key = {}
  for_each_item(region_list, function(region)
    local key = safe_call(region, "province_name")
    if type(key) == "string" and key ~= "" then
      if hops ~= nil and hops[key] == nil then
        return
      end
      local entry = by_key[key]
      if entry == nil then
        entry = {
          province_key = key,
          province_name = localise("provinces_onscreen_" .. key, key),
          region_count = 0,
          hop = hops ~= nil and hops[key] or 0,
        }
        by_key[key] = entry
        result[#result + 1] = entry
      end
      entry.region_count = entry.region_count + 1
    end
  end)
  table.sort(result, function(a, b)
    if (a.hop or 0) ~= (b.hop or 0) then
      return (a.hop or 0) < (b.hop or 0)
    end
    if a.province_name == b.province_name then
      return a.province_key < b.province_key
    end
    return a.province_name < b.province_name
  end)
  return result
end

function M.get_nearby_enemy_forces(anchor_mf_cqi)
  local result = {}
  if anchor_mf_cqi == nil then
    return result
  end
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return result
  end
  local hops, ax, ay = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
  if hops == nil then
    return result
  end
  local war_list = safe_call(player_faction, "factions_at_war_with")
  for_each_item(war_list, function(enemy_faction)
    local faction_key = safe_call(enemy_faction, "name")
    if type(faction_key) ~= "string" then
      faction_key = ""
    end
    local faction_name = localise("factions_screen_name_" .. faction_key, faction_key)
    local mf_list = safe_call(enemy_faction, "military_force_list")
    for_each_item(mf_list, function(mf)
      if safe_call(mf, "has_general") ~= true or safe_call(mf, "is_armed_citizenry") == true then
        return
      end
      local gen = safe_call(mf, "general_character")
      if gen == nil then
        return
      end
      local ok_vis, visible = pcall(function()
        return gen:is_visible_to_faction(player_key)
      end)
      if not ok_vis or visible ~= true then
        return
      end
      local province_key = char_province_key(gen)
      if province_key == "" or hops[province_key] == nil then
        return
      end
      local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
      if mf_cqi == nil then
        return
      end
      local ex, ey = entity_pos(gen)
      local d = (ax ~= nil and ay ~= nil and ex ~= nil and ey ~= nil) and dist_sq(ax, ay, ex, ey) or BIG_DISTANCE
      local unit_count = tonumber(safe_call(safe_call(mf, "unit_list"), "num_items")) or 0
      result[#result + 1] = {
        kind = "force",
        id = mf_cqi,
        name = char_display_name(gen),
        faction_name = faction_name,
        province_key = province_key,
        province_name = province_key ~= "" and localise("provinces_onscreen_" .. province_key, province_key) or "",
        unit_count = unit_count,
        dist_sq = d,
      }
    end)
  end)
  table.sort(result, function(a, b)
    if (a.dist_sq or 0) ~= (b.dist_sq or 0) then
      return (a.dist_sq or 0) < (b.dist_sq or 0)
    end
    return tostring(a.name) < tostring(b.name)
  end)
  return result
end

function M.get_nearby_enemy_provinces(anchor_mf_cqi)
  local result = {}
  if anchor_mf_cqi == nil then
    return result
  end
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return result
  end
  local hops, ax, ay = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
  if hops == nil then
    return result
  end
  local war_list = safe_call(player_faction, "factions_at_war_with")
  local by_key = {}
  for_each_item(war_list, function(enemy_faction)
    local region_list = safe_call(enemy_faction, "region_list")
    for_each_item(region_list, function(region)
      if is_region_destroyed(region) then
        return
      end
      local owner = safe_call(region, "owning_faction")
      if owner == nil or safe_call(owner, "is_null_interface") == true then
        return
      end
      if safe_call(owner, "name") == player_key then
        return
      end
      local pk = safe_call(region, "province_name")
      if type(pk) ~= "string" or pk == "" then
        return
      end
      if hops ~= nil and hops[pk] == nil then
        return
      end
      local rx, ry = get_region_pos(region)
      local d = (rx ~= nil and ry ~= nil and ax ~= nil and ay ~= nil) and dist_sq(ax, ay, rx, ry) or BIG_DISTANCE
      local entry = by_key[pk]
      if entry == nil then
        entry = {
          province_key = pk,
          province_name = localise("provinces_onscreen_" .. pk, pk),
          enemy_region_count = 0,
          hop = hops ~= nil and hops[pk] or 0,
          min_dist_sq = d,
        }
        by_key[pk] = entry
        result[#result + 1] = entry
      end
      entry.enemy_region_count = entry.enemy_region_count + 1
      if d < entry.min_dist_sq then
        entry.min_dist_sq = d
      end
    end)
  end)
  table.sort(result, function(a, b)
    if (a.hop or 0) ~= (b.hop or 0) then
      return (a.hop or 0) < (b.hop or 0)
    end
    if (a.min_dist_sq or 0) ~= (b.min_dist_sq or 0) then
      return (a.min_dist_sq or 0) < (b.min_dist_sq or 0)
    end
    return tostring(a.province_name) < tostring(b.province_name)
  end)
  return result
end

-- ---------------- 回合/战后规划（上层策略触发） ----------------

function M.on_player_turn_start()
  if state_ref == nil or type(state_ref.get_all_legions) ~= "function" then
    return 0
  end
  if orders_ref ~= nil and type(orders_ref.begin_turn) == "function" then
    pcall(orders_ref.begin_turn)
  end
  local ok_legions, legions = pcall(state_ref.get_all_legions)
  if not ok_legions or type(legions) ~= "table" then
    log("legions failed on turn start")
    return 0
  end
  local actions = 0
  local function process_legion(legion)
    local directive = legion.directive or { mode = "none" }
    if (directive.mode == "garrison" or directive.mode == "conquer")
      and type(directive.province_key) == "string" and directive.province_key ~= "" then
      local plan
      if directive.mode == "garrison" then
        plan = plan_garrison(legion.id, directive.province_key)
      else
        plan = plan_conquer(legion.id, directive.province_key)
      end
      log("turn_start persistent legion=" .. tostring(legion.id) .. " mode=" .. tostring(directive.mode)
        .. " prov=" .. tostring(directive.province_key)
        .. " action=" .. tostring(type(plan) == "table" and plan.action)
        .. " msg=" .. tostring(type(plan) == "table" and plan.msg))
      local executed = execute_plan(legion.id, plan)
      if executed then
        actions = actions + 1
      else
        log("turn_start no action; clear stale primary legion=" .. tostring(legion.id)
          .. " mode=" .. tostring(directive.mode) .. " prov=" .. tostring(directive.province_key)
          .. " msg=" .. tostring(type(plan) == "table" and plan.msg))
        if orders_ref ~= nil and type(orders_ref.cancel_legion) == "function" then
          -- 本回合重搜目标后无动作：清掉队列里停留的上一回合 P1，指令仍保留在 state
          pcall(orders_ref.cancel_legion, legion.id)
        end
      end
    elseif directive.mode == "attack" then
      local target = normalize_target({
        kind = directive.target_kind,
        id = directive.target_id,
        char_cqi = directive.target_char_cqi,
      })
      local clear_reason = nil
      if target == nil then
        clear_reason = "cleared"
      else
        local check = inspect_target(target)
        if check.ok then
          if legion.leader_mf_cqi ~= nil and get_force_runtime_info(legion.leader_mf_cqi) ~= nil then
            if orders_ref ~= nil and type(orders_ref.execute_attack) == "function" then
              local ok_exec, outcome, reason, should_clear = pcall(orders_ref.execute_attack, legion.id, target)
              if ok_exec and (outcome == "started" or outcome == "pending") then
                actions = actions + 1
                log("turn_start continue one-shot attack legion=" .. tostring(legion.id)
                  .. " target=" .. tostring(target.kind) .. ":" .. tostring(target.id))
              elseif ok_exec and outcome == "target_cleared" then
                if should_clear then
                  clear_legion_directive_if_needed(legion.id)
                end
                log("turn_start attack target cleared legion=" .. tostring(legion.id)
                  .. " reason=" .. tostring(reason) .. " cleared=" .. tostring(should_clear))
              end
            end
          elseif orders_ref ~= nil and type(orders_ref.cancel_legion) == "function" then
            log("turn_start attack cancel stale primary legion=" .. tostring(legion.id) .. " leader_missing")
            pcall(orders_ref.cancel_legion, legion.id)
          end
        elseif check.clear then
          clear_reason = tostring(check.reason)
        else
          log("turn_start attack target unavailable legion=" .. tostring(legion.id)
            .. " reason=" .. tostring(check.reason))
          M.cancel_legion_orders(legion.id)
          notify_status("orders_target_" .. tostring(check.reason))
        end
      end
      if clear_reason ~= nil then
        M.cancel_legion_orders(legion.id)
        clear_legion_directive_if_needed(legion.id)
        notify_status("orders_target_" .. clear_reason)
        log("turn_start clear attack legion=" .. tostring(legion.id) .. " reason=" .. clear_reason)
      end
    else
      if has_pending_follow_changes(legion.id) and orders_ref ~= nil
        and type(orders_ref.execute_follow) == "function" then
        local ok_exec = pcall(orders_ref.execute_follow, legion.id)
        if ok_exec then
          actions = actions + 1
          log("turn_start follow legion=" .. tostring(legion.id))
        end
      end
    end
  end
  for i = 1, #legions do
    local legion = legions[i]
    local ok_legion, err_legion = pcall(process_legion, legion)
    if not ok_legion then
      local lid = type(legion) == "table" and legion.id or nil
      log("turn_start legion failed id=" .. tostring(lid) .. " err=" .. tostring(err_legion))
    end
  end
  log("turn_start actions=" .. tostring(actions) .. " legions=" .. tostring(#legions))
  return actions
end

function M.on_post_battle()
  if orders_ref == nil or type(orders_ref.take_post_battle_legion) ~= "function" then
    return false
  end
  local ok_take, legion_id = pcall(orders_ref.take_post_battle_legion)
  if not ok_take or legion_id == nil then
    return false
  end
  if forces_ref ~= nil and type(forces_ref.invalidate_cache) == "function" then
    pcall(forces_ref.invalidate_cache)
  end
  if state_ref ~= nil and type(state_ref.reconcile_state) == "function" then
    pcall(state_ref.reconcile_state)
  end
  local legion = state_ref ~= nil and type(state_ref.get_legion) == "function"
    and state_ref.get_legion(legion_id) or nil
  if legion == nil or legion.leader_mf_cqi == nil then
    return false
  end

  local directive = legion.directive or { mode = "none" }
  log("post_battle legion=" .. tostring(legion_id) .. " mode=" .. tostring(directive.mode)
    .. " prov=" .. tostring(directive.province_key))
  local plan_handled = false
  local follow_executed = false
  if directive.mode == "attack" then
    -- 攻击敌军打完仗后：自动转回默认态「跟随主帅」
    clear_legion_directive_if_needed(legion_id)
    log("post_battle attack cleared legion=" .. tostring(legion_id))
  elseif directive.mode == "conquer" and type(directive.province_key) == "string" and directive.province_key ~= "" then
    -- 攻占战后复用统一规划：可直接转下一省 / 遇隐匿敌军待命 / 全清结束
    plan_handled = true
    local ok_plan, plan = pcall(plan_conquer, legion_id, directive.province_key)
    if ok_plan then
      log("post_battle plan_conquer legion=" .. tostring(legion_id)
        .. " action=" .. tostring(type(plan) == "table" and plan.action)
        .. " msg=" .. tostring(type(plan) == "table" and plan.msg))
      local executed = execute_plan(legion_id, plan)
      if executed and type(plan) == "table" and plan.action == "follow" then
        follow_executed = true
      end
    else
      log("post_battle plan_conquer failed: " .. tostring(plan))
    end
  elseif directive.mode == "garrison" and type(directive.province_key) == "string" and directive.province_key ~= "" then
    -- 驻守战后也重新搜索本省目标，仅作用于接战军团
    plan_handled = true
    local ok_plan, plan = pcall(plan_garrison, legion_id, directive.province_key)
    if ok_plan then
      log("post_battle plan_garrison legion=" .. tostring(legion_id)
        .. " action=" .. tostring(type(plan) == "table" and plan.action)
        .. " msg=" .. tostring(type(plan) == "table" and plan.msg))
      local executed = execute_plan(legion_id, plan)
      if executed and type(plan) == "table" and plan.action == "follow" then
        follow_executed = true
      end
    else
      log("post_battle plan_garrison failed: " .. tostring(plan))
    end
  end

  -- 战后统一收队：让本回合仍有 AP 的副队向主帅新位置扇形靠拢
  if not plan_handled and has_pending_follow_changes(legion_id)
    and orders_ref ~= nil and type(orders_ref.execute_follow) == "function" then
    log("post_battle follow legion=" .. tostring(legion_id))
    local ok_follow = pcall(orders_ref.execute_follow, legion_id)
    if ok_follow then
      follow_executed = true
    end
  end
  if follow_executed then
    notify_status("orders_post_battle_follow")
  end
  return true
end

return M
