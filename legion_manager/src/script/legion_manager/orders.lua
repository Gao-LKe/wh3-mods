-- 军团管理 指令执行引擎（纯军团指令：默认跟随 / 驻守行省 / 攻击敌军 / 攻占行省）
-- 职责：
--   1. 两级调度器：顶层按军团隔离的 Task 状态机队列 + 底层单飞 Step 执行器（400ms 起动探针 + 8s 移动兜底）；
--   2. 战术协同：远距向心推进、接敌区 R=3 扇形分位铺桩（遇阻自动换侧翼点）、5 格支援圈过半判定、主帅压轴主攻（无 AP 按战力轮换）与敌逃直追；
--   3. 战后收队：PendingBattle 记录接战军团，覆盖自动战斗（一次性 BattleCompleted）与手动战斗（first_tick 恢复），战后默认跟随主帅；
--   4. 1 跳行省静态邻接图缓存与 UI 目标查询。
-- WH3 硬约束：不使用 string.find；不使用 math.huge；事件回调不按 table 判定 context；cco 直接判 ~= nil。

local M = {}

local env = {}
local state = nil
local on_status = nil

-- 顶层 Task 队列（按军团隔离）与底层单飞 Step 状态
local task_queue = {}
local current_task = nil
local in_flight = nil
local busy = false
local step_seq = 0

-- 运行期临时监听与战后一次性监听（平时常驻监听数为 0）
local guards = {}
local post_battle_armed = false

-- 静态行省邻接图缓存（单局战役拓扑不变，init 时重置以兼容离线测试切换世界）
local cached_prov_graph = nil
-- 兵种阶位缓存（unit_key -> tier），set_env/init 时重置
local unit_tier_cache = {}

local MOVE_PROCESS_PREFIX = "legion_manager_orders_move_"
local PROBE_PREFIX = "legion_manager_orders_probe_"
local TIMEOUT_PREFIX = "legion_manager_orders_timeout_"
local POST_BATTLE_LISTENER = "legion_manager_orders_post_battle"
local POST_BATTLE_CB_NAME = "legion_manager_orders_post_battle_cb"

local GUARD_DEFS = {
  {
    key = "legion_manager_orders_guard_battle",
    event = "PendingBattle",
    status = "orders_interrupted_battle",
    is_battle = true,
  },
  {
    key = "legion_manager_orders_guard_dilemma",
    event = "DilemmaIssuedEvent",
    status = "orders_interrupted_dilemma",
    is_battle = false,
  },
}

-- 时序常量
local START_PROBE_MS = 400
local HALT_TIMEOUT_MS = 8000
local NEXT_STEP_DELAY_MS = 150
local SKIP_DELAY_MS = 10

-- 战役空间几何常量
local SAME_POS_EPS = 0.25
local BIG_DISTANCE = 1e12
local FOLLOW_RING_RADIUS = 2
local FOLLOW_STOP_SQ = 3 * 3
local SUPPORT_RING_RADIUS = 3
local ENGAGE_RADIUS_SQ = 5 * 5
local JUMP_OFF_DIST_SQ = 16 * 16
local COHESION_RADIUS_SQ = 10 * 10
local RETREAT_DETECT_SQ = 2 * 2
local MAX_CHASE_ROUNDS = 3
local MAX_SPOT_TRIES = 2
local NEARBY_PROVINCE_HOPS = 1

-- 驻守自动分估算：兵种阶位权重 / 兵种经验加成 / 领主与英雄等级分 / 避战阈值
local AUTO_SCORE_AVOID_RATIO = 0.65
local UNIT_TIER_WEIGHTS = { 1.0, 1.5, 2.2, 3.2, 4.5 }
local UNIT_RANK_BONUS = 0.06
local LORD_BASE_SCORE = 2.0
local LORD_RANK_BONUS = 0.15
local HERO_BASE_SCORE = 1.0
local HERO_RANK_BONUS = 0.10

-- 预计算扇形旋转单位向量 (cos, sin)：0°, +38°, -38°, +75°, -75°, +115°, -115°
local FAN_DIRS = {
  { c = 1.0000, s = 0.0000 },
  { c = 0.7880, s = 0.6157 },
  { c = 0.7880, s = -0.6157 },
  { c = 0.2588, s = 0.9659 },
  { c = 0.2588, s = -0.9659 },
  { c = -0.4226, s = 0.9063 },
  { c = -0.4226, s = -0.9063 },
}
-- 副队优先从侧翼交错排布，避免挤占主帅正面 0° 冲锋路线
local ESCORT_FAN_ORDER = { 2, 3, 4, 5, 6, 7, 1 }

-- ---------------- 基础工具 ----------------

local function log(msg)
  if type(env.out) == "function" then
    pcall(env.out, "[legion_manager][orders] " .. tostring(msg))
  end
end

local function notify_status(key)
  if type(on_status) == "function" then
    local ok, err = pcall(on_status, key)
    if not ok then
      log("status callback failed: " .. tostring(err))
    end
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

local function get_region(key)
  local cm = env.cm
  if cm == nil or type(key) ~= "string" or key == "" then
    return nil
  end
  local ok, region = pcall(function()
    return cm:get_region(key)
  end)
  if ok and region ~= nil and region ~= false then
    return region
  end
  return nil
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

local function char_str_of(char_cqi)
  local cm = env.cm
  if cm == nil or char_cqi == nil then
    return nil
  end
  local ok, s = pcall(function()
    return cm:char_lookup_str(char_cqi)
  end)
  if ok and type(s) == "string" and s ~= "" then
    return s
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

-- ---------------- 军队/目标实时读取 ----------------

local function get_force_info(mf_cqi)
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
  if safe_call(mf, "has_general") ~= true then
    return nil
  end
  if safe_call(mf, "is_armed_citizenry") == true then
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
  local px, py = entity_pos(gen)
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
    ap = tonumber(safe_call(gen, "action_points_remaining_percent")) or 0,
    strength = tonumber(safe_call(mf, "strength")) or 0,
  }
end

local function get_actor_info(mf_cqi)
  local info = get_force_info(mf_cqi)
  if info == nil then
    return nil, "err_no_force"
  end
  local player_key = get_player_key()
  if player_key == "" or info.faction_key ~= player_key then
    return nil, "err_not_player"
  end
  if info.char_cqi == nil then
    return nil, "err_no_character"
  end
  if info.ap <= 0 then
    return nil, "err_no_ap"
  end
  local char_str = char_str_of(info.char_cqi)
  if char_str == nil then
    return nil, "err_no_lookup"
  end
  info.char_str = char_str
  return info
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
    return { kind = "force", id = id }
  elseif target.kind == "region" then
    if type(target.id) ~= "string" or target.id == "" then
      return nil
    end
    return { kind = "region", id = target.id }
  end
  return nil
end

local function player_faction_at_war_with(other_faction)
  if other_faction == nil then
    return false
  end
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return false
  end
  local ok, at_war = pcall(function()
    return player_faction:at_war_with(other_faction)
  end)
  return ok and at_war == true
end

local function inspect_force_target(target)
  if target == nil or target.kind ~= "force" then
    return { ok = false, reason = "bad_target", clear = true }
  end
  local player_key = get_player_key()
  if player_key == "" then
    return { ok = false, reason = "no_player", clear = false }
  end
  local info = get_force_info(target.id)
  if info == nil then
    return { ok = false, reason = "gone", clear = true }
  end
  if info.faction_key == player_key then
    return { ok = false, reason = "friendly", clear = true }
  end
  local enemy_faction = safe_call(info.mf, "faction")
  if not player_faction_at_war_with(enemy_faction) then
    return { ok = false, reason = "peace", clear = true }
  end
  local visible = true
  local ok_vis, v = pcall(function()
    return info.gen:is_visible_to_faction(player_key)
  end)
  if ok_vis and type(v) == "boolean" then
    visible = v
  end
  if not visible then
    return { ok = false, reason = "invisible", clear = false }
  end
  local defender_str = char_str_of(info.char_cqi)
  if defender_str == nil then
    return { ok = false, reason = "gone", clear = true }
  end
  return { ok = true, info = info, char_str = defender_str }
end

local function inspect_region_target(target)
  if target == nil or target.kind ~= "region" then
    return { ok = false, reason = "bad_target", clear = true }
  end
  local region = get_region(target.id)
  if region == nil then
    return { ok = false, reason = "gone", clear = true }
  end
  if safe_call(region, "is_abandoned") == true then
    return { ok = false, reason = "gone", clear = true }
  end
  local owner = safe_call(region, "owning_faction")
  if owner == nil or safe_call(owner, "is_null_interface") == true then
    return { ok = false, reason = "gone", clear = true }
  end
  local player_key = get_player_key()
  local owner_key = safe_call(owner, "name")
  if owner_key == player_key then
    return { ok = false, reason = "friendly", clear = true }
  end
  if not player_faction_at_war_with(owner) then
    return { ok = false, reason = "peace", clear = true }
  end
  return { ok = true, region = region }
end

local function inspect_target(target)
  if target == nil then
    return { ok = false, reason = "bad_target", clear = true }
  end
  if target.kind == "region" then
    return inspect_region_target(target)
  end
  return inspect_force_target(target)
end

local function get_target_position(target)
  if target == nil then
    return nil, nil
  end
  if target.kind == "force" then
    local info = get_force_info(target.id)
    if info ~= nil and info.has_pos then
      return info.pos_x, info.pos_y
    end
    return nil, nil
  elseif target.kind == "region" then
    local region = get_region(target.id)
    if region ~= nil then
      return get_region_pos(region)
    end
  end
  return nil, nil
end

local function collect_legion_members(legion)
  local list = {}
  local seen = {}
  if legion == nil then
    return list
  end
  if legion.leader_mf_cqi ~= nil then
    local info = get_force_info(legion.leader_mf_cqi)
    if info ~= nil then
      list[#list + 1] = info
      seen[legion.leader_mf_cqi] = true
    end
  end
  local members = legion.members or {}
  for i = 1, #members do
    local mf = members[i]
    if not seen[mf] then
      local info = get_force_info(mf)
      if info ~= nil then
        list[#list + 1] = info
        seen[mf] = true
      end
    end
  end
  return list
end

-- ---------------- 自动分估算（驻守避战判定） ----------------

local function clamp_tier(value)
  local tier = to_int(value) or 1
  if tier < 1 then
    return 1
  end
  if tier > 5 then
    return 5
  end
  return tier
end

local function get_unit_tier(unit)
  local key = safe_call(unit, "unit_key")
  if type(key) ~= "string" or key == "" then
    return 1
  end
  local cached = unit_tier_cache[key]
  if cached ~= nil then
    return cached
  end
  local raw = nil
  local common = env.common
  if common ~= nil and type(common.get_context_value) == "function" then
    local ok, value = pcall(common.get_context_value, "CcoMainUnitRecord", key, "Tier")
    if ok then
      raw = value
    end
  end
  if tonumber(raw) == nil and env.cco ~= nil then
    local ok, rec = pcall(function()
      return env.cco("CcoMainUnitRecord", key)
    end)
    if ok and rec ~= nil then
      local ok_call, value = pcall(function()
        return rec:Call("Tier")
      end)
      if ok_call then
        raw = value
      end
    end
  end
  local tier = clamp_tier(raw)
  unit_tier_cache[key] = tier
  return tier
end

local function is_character_unit(unit)
  if unit == nil then
    return true
  end
  if safe_call(unit, "unit_class") == "com" then
    return true
  end
  local category = safe_call(unit, "unit_category")
  return category == "character" or category == "hero"
end

local function score_characters(mf, general)
  local total = 0
  local general_cqi = char_cqi_of(general)
  local lord_rank = tonumber(safe_call(general, "rank")) or 0
  if lord_rank < 0 then
    lord_rank = 0
  end
  total = LORD_BASE_SCORE + LORD_RANK_BONUS * lord_rank
  local seen = {}
  if general_cqi ~= nil then
    seen[general_cqi] = true
  end
  for_each_item(safe_call(mf, "character_list"), function(ch)
    if ch == nil or ch == general then
      return
    end
    local cqi = char_cqi_of(ch)
    if cqi ~= nil then
      if seen[cqi] then
        return
      end
      seen[cqi] = true
    end
    local rank = tonumber(safe_call(ch, "rank")) or 0
    if rank < 0 then
      rank = 0
    end
    total = total + HERO_BASE_SCORE + HERO_RANK_BONUS * rank
  end)
  return total
end

local function score_force_info(info)
  if info == nil or info.mf == nil then
    return 0
  end
  local total = 0
  if info.gen ~= nil then
    total = score_characters(info.mf, info.gen)
  end
  for_each_item(safe_call(info.mf, "unit_list"), function(unit)
    if is_character_unit(unit) then
      return
    end
    local tier = get_unit_tier(unit)
    local weight = UNIT_TIER_WEIGHTS[tier] or UNIT_TIER_WEIGHTS[1]
    local rank = tonumber(safe_call(unit, "experience_level")) or 0
    if rank < 0 then
      rank = 0
    end
    total = total + weight * (1 + UNIT_RANK_BONUS * rank)
  end)
  return total
end

local function score_legion(legion)
  local total = 0
  local members = collect_legion_members(legion)
  for i = 1, #members do
    total = total + score_force_info(members[i])
  end
  return total
end

-- ---------------- 扇形包抄选点几何 ----------------

local function pos_key(x, y)
  return tostring(math.floor((x or 0) + 0.5)) .. ":" .. tostring(math.floor((y or 0) + 0.5))
end

local function build_occupied_map(members, exclude_mf)
  local map = {}
  for i = 1, #members do
    local m = members[i]
    if m.mf_cqi ~= exclude_mf then
      map[pos_key(m.pos_x, m.pos_y)] = true
    end
  end
  return map
end

-- 围绕 (cx, cy) 在朝向 (ref_x, ref_y) 一侧生成最多 max_count 个半径 radius 的扇形候选点
-- slot_idx == 0 表示主帅正面位（优先 0°），slot_idx >= 1 表示第 slot_idx 支副队（交错分配左右两翼）
local function build_ring_candidates(cx, cy, ref_x, ref_y, radius, slot_idx, occupied, max_count)
  local limit = max_count or MAX_SPOT_TRIES
  local dx = (ref_x or cx) - cx
  local dy = (ref_y or cy) - cy
  local d = math.sqrt(dx * dx + dy * dy)
  local ux, uy
  if d > 0.001 then
    ux = dx / d
    uy = dy / d
  else
    ux = -1.0
    uy = 0.0
  end

  local center_k = pos_key(cx, cy)
  local order_indices = {}
  if slot_idx == nil or slot_idx <= 0 then
    order_indices = { 1, 2, 3, 4, 5 }
  else
    local n_esc = #ESCORT_FAN_ORDER
    local base = ((slot_idx - 1) % n_esc)
    for k = 0, n_esc - 1 do
      order_indices[#order_indices + 1] = ESCORT_FAN_ORDER[(base + k) % n_esc + 1]
    end
  end

  local free_pts = {}
  local busy_pts = {}
  local seen_pt = {}
  for i = 1, #order_indices do
    local dir = FAN_DIRS[order_indices[i]]
    local rx = ux * dir.c - uy * dir.s
    local ry = ux * dir.s + uy * dir.c
    local px = math.floor(cx + rx * radius + 0.5)
    local py = math.floor(cy + ry * radius + 0.5)
    if px < 0 then px = 0 end
    if py < 0 then py = 0 end
    local k = tostring(px) .. ":" .. tostring(py)
    if k ~= center_k and not seen_pt[k] then
      seen_pt[k] = true
      local pt = { x = px, y = py, key = k }
      if occupied ~= nil and occupied[k] then
        busy_pts[#busy_pts + 1] = pt
      else
        free_pts[#free_pts + 1] = pt
      end
    end
  end

  local out = {}
  for i = 1, #free_pts do
    if #out >= limit then break end
    out[#out + 1] = free_pts[i]
  end
  for i = 1, #busy_pts do
    if #out >= limit then break end
    out[#out + 1] = busy_pts[i]
  end
  return out
end

-- ---------------- 两级调度器：底层 Step Runner + 顶层 Task Queue ----------------

local dispatch_next
local finish_step
local cancel_queue_internal
local arm_post_battle_listener
local disarm_post_battle_listener

local function new_step(attrs)
  step_seq = step_seq + 1
  attrs.token = step_seq
  attrs._finished = false
  attrs._moved = false
  return attrs
end

local function cleanup_step(step)
  if step == nil then
    return
  end
  local cm = env.cm
  if cm ~= nil then
    if step._process ~= nil then
      pcall(function()
        cm:stop_notify_on_character_movement(step._process)
      end)
    end
    if step.char_cqi ~= nil then
      pcall(function()
        cm:stop_notify_on_character_halt(step.char_cqi)
      end)
    end
    if step._probe ~= nil then
      pcall(function()
        cm:remove_real_callback(step._probe)
      end)
    end
    if step._timeout ~= nil then
      pcall(function()
        cm:remove_real_callback(step._timeout)
      end)
    end
  end
  step._process = nil
  step._probe = nil
  step._timeout = nil
end

local function schedule_advance(delay)
  local cm = env.cm
  local function advance()
    if not busy then
      return
    end
    local ok, err = pcall(dispatch_next)
    if not ok then
      log("dispatch next failed: " .. tostring(err))
    end
  end
  if cm ~= nil and type(cm.real_callback) == "function" then
    local ok = pcall(function()
      cm:real_callback(advance, delay or SKIP_DELAY_MS)
    end)
    if not ok then
      advance()
    end
  else
    advance()
  end
end

local function on_guard_triggered(def)
  if not busy then
    return
  end
  local engaged_legion_id = nil
  if def.is_battle then
    if in_flight ~= nil and in_flight.legion_id ~= nil then
      engaged_legion_id = in_flight.legion_id
    elseif current_task ~= nil and current_task.legion_id ~= nil then
      engaged_legion_id = current_task.legion_id
    end
  end
  cancel_queue_internal(def.status)
  if def.is_battle and engaged_legion_id ~= nil then
    if state ~= nil and type(state.set_post_battle_legion) == "function" then
      pcall(state.set_post_battle_legion, engaged_legion_id)
    end
    arm_post_battle_listener()
  end
end

local function add_guard_listeners()
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  for i = 1, #GUARD_DEFS do
    local def = GUARD_DEFS[i]
    if guards[def.key] == nil then
      local ok = pcall(function()
        core:add_listener(
          def.key,
          def.event,
          function(context)
            return context ~= nil
          end,
          function(context)
            local ok_cb, err = pcall(on_guard_triggered, def)
            if not ok_cb then
              log("guard event failed: " .. tostring(err))
            end
          end,
          false
        )
      end)
      if ok then
        guards[def.key] = true
      end
    end
  end
end

local function remove_guard_listeners()
  local core = env.core
  for key in pairs(guards) do
    if core ~= nil and type(core.remove_listener) == "function" then
      pcall(function()
        core:remove_listener(key)
      end)
    end
  end
  guards = {}
end

disarm_post_battle_listener = function()
  if not post_battle_armed then
    return
  end
  post_battle_armed = false
  local core = env.core
  if core ~= nil and type(core.remove_listener) == "function" then
    pcall(function()
      core:remove_listener(POST_BATTLE_LISTENER)
    end)
  end
  local cm = env.cm
  if cm ~= nil and type(cm.remove_callback) == "function" then
    pcall(function()
      cm:remove_callback(POST_BATTLE_CB_NAME)
    end)
  end
end

arm_post_battle_listener = function()
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  disarm_post_battle_listener()
  local ok = pcall(function()
    core:add_listener(
      POST_BATTLE_LISTENER,
      "BattleCompleted",
      function(context)
        return context ~= nil
      end,
      function(context)
        disarm_post_battle_listener()
        local cm = env.cm
        if cm ~= nil and type(cm.callback) == "function" then
          local ok_cb = pcall(function()
            cm:callback(function()
              pcall(M.on_post_battle)
            end, 0.5, POST_BATTLE_CB_NAME)
          end)
          if ok_cb then
            return
          end
        end
        pcall(M.on_post_battle)
      end,
      false
    )
  end)
  if ok then
    post_battle_armed = true
  end
end

finish_step = function(step, reason)
  if step == nil or step._finished then
    return
  end
  step._finished = true
  cleanup_step(step)
  if in_flight == step then
    in_flight = nil
  end
  local owner_task = step._task
  if owner_task ~= nil and owner_task == current_task and type(owner_task.on_step_done) == "function" then
    local ok, err = pcall(owner_task.on_step_done, owner_task, step, reason)
    if not ok then
      log("task on_step_done failed: " .. tostring(err))
    end
  end
  if busy then
    local delay = SKIP_DELAY_MS
    if reason == "halt" or reason == "timeout" then
      delay = NEXT_STEP_DELAY_MS
    end
    schedule_advance(delay)
  end
end

local function arm_timeout(step)
  local cm = env.cm
  if cm == nil or type(cm.real_callback) ~= "function" then
    finish_step(step, "timeout")
    return
  end
  step._timeout = TIMEOUT_PREFIX .. step.token
  local ok = pcall(function()
    cm:real_callback(function()
      if step._finished then
        return
      end
      local checked = false
      if type(cm.is_character_moving) == "function" and step.char_cqi ~= nil then
        local ok_check = pcall(function()
          cm:is_character_moving(
            step.char_cqi,
            function()
              if not step._finished then
                arm_timeout(step)
              end
            end,
            function()
              finish_step(step, "timeout")
            end
          )
        end)
        if ok_check then
          checked = true
        end
      end
      if not checked then
        finish_step(step, "timeout")
      end
    end, HALT_TIMEOUT_MS, step._timeout)
  end)
  if not ok then
    finish_step(step, "timeout")
  end
end

-- 400ms 起动探针：若命令发出后既未触发移动事件、坐标与 AP 均未变化且引擎报告未在移动，立即判 blocked
local function arm_start_probe(step)
  local cm = env.cm
  if cm == nil or type(cm.real_callback) ~= "function" then
    return
  end
  step._probe = PROBE_PREFIX .. step.token
  pcall(function()
    cm:real_callback(function()
      step._probe = nil
      if step._finished or step._moved then
        return
      end
      local cur = get_force_info(step.mf_cqi)
      if cur == nil then
        finish_step(step, "blocked")
        return
      end
      if dist_sq(cur.pos_x, cur.pos_y, step.start_x, step.start_y) > 0.01 or cur.ap ~= step.start_ap then
        step._moved = true
        return
      end
      if type(cm.is_character_moving) == "function" and step.char_cqi ~= nil then
        local handled = false
        local ok_check = pcall(function()
          cm:is_character_moving(
            step.char_cqi,
            function()
              step._moved = true
            end,
            function()
              finish_step(step, "blocked")
            end
          )
        end)
        if ok_check then
          handled = true
        end
        if handled then
          return
        end
      end
      finish_step(step, "blocked")
    end, START_PROBE_MS, step._probe)
  end)
end

local function wait_for_halt(step)
  local cm = env.cm
  if cm == nil or step.char_cqi == nil then
    finish_step(step, "timeout")
    return
  end
  step._process = MOVE_PROCESS_PREFIX .. step.token
  arm_start_probe(step)
  arm_timeout(step)
  pcall(function()
    cm:notify_on_character_movement(step._process, step.char_cqi, function()
      step._moved = true
    end)
  end)
  local ok_halt = pcall(function()
    cm:notify_on_character_halt(step.char_cqi, function()
      finish_step(step, "halt")
    end, true)
  end)
  if not ok_halt then
    log("halt notify failed; rely on probe/timeout")
  end
end

local function clear_legion_directive_if_needed(legion_id)
  if legion_id ~= nil and state ~= nil and type(state.set_legion_directive) == "function" then
    pcall(state.set_legion_directive, legion_id, { mode = "none" })
  end
end

local function run_step(step)
  local actor, reason = get_actor_info(step.mf_cqi)
  if actor == nil then
    log("skip force " .. tostring(step.mf_cqi) .. ": " .. tostring(reason))
    finish_step(step, "skipped")
    return
  end
  step.char_cqi = actor.char_cqi
  step.start_x = actor.pos_x
  step.start_y = actor.pos_y
  step.start_ap = actor.ap
  local cm = env.cm

  if step.kind == "move" then
    if dist_sq(actor.pos_x, actor.pos_y, step.tx, step.ty) <= SAME_POS_EPS then
      finish_step(step, "skipped")
      return
    end
    pcall(function()
      cm:enable_movement_for_character(actor.char_str)
    end)
    local ok, err = pcall(function()
      cm:move_to(actor.char_str, step.tx, step.ty)
    end)
    if not ok then
      log("move_to failed: " .. tostring(err))
      finish_step(step, "error")
      return
    end
    wait_for_halt(step)
    return
  end

  if step.kind == "attack_force" then
    local inspected = inspect_force_target(step.target)
    if not inspected.ok then
      if inspected.clear and step.clear_legion_id ~= nil then
        clear_legion_directive_if_needed(step.clear_legion_id)
      end
      notify_status("orders_target_" .. tostring(inspected.reason))
      finish_step(step, inspected.reason or "invalid")
      return
    end
    pcall(function()
      cm:enable_movement_for_character(actor.char_str)
    end)
    local ok, err = pcall(function()
      cm:attack(actor.char_str, inspected.char_str, false, false)
    end)
    if not ok then
      log("attack failed: " .. tostring(err))
      finish_step(step, "error")
      return
    end
    wait_for_halt(step)
    return
  end

  if step.kind == "attack_region" then
    local inspected = inspect_region_target(step.target)
    if not inspected.ok then
      if inspected.clear and step.clear_legion_id ~= nil then
        clear_legion_directive_if_needed(step.clear_legion_id)
      end
      notify_status("orders_target_" .. tostring(inspected.reason))
      finish_step(step, inspected.reason or "invalid")
      return
    end
    pcall(function()
      cm:enable_movement_for_character(actor.char_str)
    end)
    local ok, err = pcall(function()
      cm:attack_region(actor.char_str, step.target.id, false)
    end)
    if not ok then
      log("attack_region failed: " .. tostring(err))
      finish_step(step, "error")
      return
    end
    wait_for_halt(step)
    return
  end

  finish_step(step, "unknown")
end

dispatch_next = function()
  if not busy then
    return
  end
  while busy do
    if current_task == nil then
      if #task_queue == 0 then
        remove_guard_listeners()
        busy = false
        notify_status("orders_done")
        return
      end
      current_task = table.remove(task_queue, 1)
    end
    local ok_next, step = pcall(current_task.next_step, current_task)
    if not ok_next then
      log("task next_step error: " .. tostring(step))
      current_task = nil
    elseif step == nil then
      current_task = nil
    else
      step._task = current_task
      in_flight = step
      local ok_run, err_run = pcall(run_step, step)
      if not ok_run then
        log("run step failed: " .. tostring(err_run))
        finish_step(step, "error")
      end
      return
    end
  end
end

local function submit_task(task)
  if task == nil then
    return
  end
  task_queue[#task_queue + 1] = task
end

local function start_scheduler()
  if busy or (current_task == nil and #task_queue == 0) then
    return
  end
  disarm_post_battle_listener()
  busy = true
  add_guard_listeners()
  notify_status("orders_started")
  local ok, err = pcall(dispatch_next)
  if not ok then
    log("start scheduler failed: " .. tostring(err))
    cancel_queue_internal("orders_cancelled")
  end
end

cancel_queue_internal = function(status_key)
  local was_busy = busy or in_flight ~= nil or current_task ~= nil or #task_queue > 0
  task_queue = {}
  current_task = nil
  if in_flight ~= nil then
    local step = in_flight
    in_flight = nil
    step._finished = true
    cleanup_step(step)
  end
  remove_guard_listeners()
  busy = false
  if was_busy then
    notify_status(status_key or "orders_cancelled")
  end
  return was_busy
end

-- 精准取消单个军团的排队与在途任务，不连坐其他军团
function M.cancel_legion(legion_id)
  local lid = to_int(legion_id)
  if lid == nil then
    return false
  end
  local cancelled = false
  for i = #task_queue, 1, -1 do
    if task_queue[i].legion_id == lid then
      table.remove(task_queue, i)
      cancelled = true
    end
  end
  if current_task ~= nil and current_task.legion_id == lid then
    cancelled = true
    current_task = nil
    if in_flight ~= nil then
      local step = in_flight
      in_flight = nil
      step._finished = true
      cleanup_step(step)
    end
    if busy then
      schedule_advance(SKIP_DELAY_MS)
    end
  end
  return cancelled
end

-- ---------------- 军团 Task 状态机工厂 ----------------

-- 任务 1：副队向主帅周围 R=2 扇形靠拢（3 格内不重复移动；blocked 自动尝试备选侧翼点）
local function create_follow_task(legion_id)
  local task = {
    kind = "follow",
    legion_id = legion_id,
    done_mf = {},
    tries = {},
    active_mf = nil,
    active_cands = nil,
    cand_idx = 0,
  }

  function task:on_step_done(step, reason)
    local mf = step.mf_cqi
    if reason == "blocked" and self.active_mf == mf and self.active_cands ~= nil and self.cand_idx < #self.active_cands then
      return
    end
    self.done_mf[mf] = true
    self.active_mf = nil
    self.active_cands = nil
    self.cand_idx = 0
  end

  function task:next_step()
    local legion = state ~= nil and state.get_legion(self.legion_id) or nil
    if legion == nil or legion.leader_mf_cqi == nil then
      return nil
    end
    local leader = get_force_info(legion.leader_mf_cqi)
    if leader == nil then
      return nil
    end

    -- 当前副队上一候选点被阻挡且仍有备选点：立即切换侧翼备选格
    if self.active_mf ~= nil and self.active_cands ~= nil and self.cand_idx < #self.active_cands then
      local actor = get_actor_info(self.active_mf)
      if actor ~= nil and dist_sq(actor.pos_x, actor.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ then
        self.cand_idx = self.cand_idx + 1
        local pt = self.active_cands[self.cand_idx]
        return new_step({
          kind = "move",
          mf_cqi = self.active_mf,
          tx = pt.x,
          ty = pt.y,
          legion_id = self.legion_id,
        })
      end
      self.done_mf[self.active_mf] = true
      self.active_mf = nil
      self.active_cands = nil
      self.cand_idx = 0
    end

    local members = collect_legion_members(legion)
    local occupied = build_occupied_map(members, nil)
    local slot_idx = 0
    for i = 1, #members do
      local m = members[i]
      if m.mf_cqi ~= legion.leader_mf_cqi then
        slot_idx = slot_idx + 1
        if not self.done_mf[m.mf_cqi] then
          if m.ap > 0 and dist_sq(m.pos_x, m.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ then
            local cands = build_ring_candidates(
              leader.pos_x, leader.pos_y,
              m.pos_x, m.pos_y,
              FOLLOW_RING_RADIUS, slot_idx, occupied, MAX_SPOT_TRIES
            )
            if #cands > 0 then
              self.active_mf = m.mf_cqi
              self.active_cands = cands
              self.cand_idx = 1
              occupied[cands[1].key] = true
              return new_step({
                kind = "move",
                mf_cqi = m.mf_cqi,
                tx = cands[1].x,
                ty = cands[1].y,
                legion_id = self.legion_id,
              })
            end
          end
          self.done_mf[m.mf_cqi] = true
        end
      end
    end
    return nil
  end

  return task
end

local function has_pending_follow_moves(legion_id)
  local legion = state ~= nil and state.get_legion(legion_id) or nil
  if legion == nil or legion.leader_mf_cqi == nil then
    return false
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil then
    return false
  end
  local members = collect_legion_members(legion)
  for i = 1, #members do
    local m = members[i]
    if m.mf_cqi ~= legion.leader_mf_cqi and m.ap > 0 then
      if dist_sq(m.pos_x, m.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ then
        return true
      end
    end
  end
  return false
end

-- 任务 2：回防目标省会（主帅移向城池坐标，副队围绕主帅最新坐标扇形跟进）
local function create_defend_task(legion_id, dest_x, dest_y)
  local task = {
    kind = "defend",
    legion_id = legion_id,
    leader_moved = false,
    follow_sub = create_follow_task(legion_id),
  }

  function task:on_step_done(step, reason)
    if not self.leader_moved then
      self.leader_moved = true
    else
      self.follow_sub:on_step_done(step, reason)
    end
  end

  function task:next_step()
    local legion = state ~= nil and state.get_legion(self.legion_id) or nil
    if legion == nil or legion.leader_mf_cqi == nil then
      return nil
    end
    if not self.leader_moved then
      self.leader_moved = true
      local leader = get_force_info(legion.leader_mf_cqi)
      if leader ~= nil and leader.ap > 0 and dist_sq(leader.pos_x, leader.pos_y, dest_x, dest_y) > SAME_POS_EPS then
        return new_step({
          kind = "move",
          mf_cqi = leader.mf_cqi,
          tx = dest_x,
          ty = dest_y,
          legion_id = self.legion_id,
        })
      end
    end
    return self.follow_sub:next_step()
  end

  return task
end

-- 任务 3：军团作战合击状态机（向心推进 + 扇形铺桩 + 主帅压轴主攻 + 敌逃直追）
local function create_combat_task(legion_id, target, opts)
  opts = type(opts) == "table" and opts or {}
  local task = {
    kind = "combat",
    legion_id = legion_id,
    target = target,
    clear_legion_id = opts.clear_legion_id,
    phase = "init",
    chase_round = 1,
    anchor_tx = nil,
    anchor_ty = nil,
    positioned = {},
    tried_attackers = {},
    regroup_done = false,
    leader_marched = false,
    follow_sub = nil,
    active_mf = nil,
    active_cands = nil,
    cand_idx = 0,
    attacked_in_round = false,
  }

  local function reset_round_positioning(self, tx, ty)
    self.anchor_tx = tx
    self.anchor_ty = ty
    self.positioned = {}
    self.tried_attackers = {}
    self.active_mf = nil
    self.active_cands = nil
    self.cand_idx = 0
    self.attacked_in_round = false
  end

  function task:on_step_done(step, reason)
    if self.phase == "march_regroup" or self.phase == "march_follow" then
      if self.follow_sub ~= nil then
        self.follow_sub:on_step_done(step, reason)
      end
      return
    end
    if self.phase == "march_leader" then
      self.leader_marched = true
      self.follow_sub = create_follow_task(self.legion_id)
      self.phase = "march_follow"
      return
    end
    if self.phase == "stage_position" then
      local mf = step.mf_cqi
      if reason == "blocked" and self.active_mf == mf and self.active_cands ~= nil and self.cand_idx < #self.active_cands then
        return
      end
      self.positioned[mf] = true
      self.active_mf = nil
      self.active_cands = nil
      self.cand_idx = 0
      return
    end
    if self.phase == "stage_engage" then
      self.attacked_in_round = true
      return
    end
  end

  function task:next_step()
    while true do
      local legion = state ~= nil and state.get_legion(self.legion_id) or nil
      if legion == nil or legion.leader_mf_cqi == nil then
        return nil
      end
      local check = inspect_target(self.target)
      if not check.ok then
        if check.clear and self.clear_legion_id ~= nil then
          clear_legion_directive_if_needed(self.clear_legion_id)
        end
        notify_status("orders_target_" .. tostring(check.reason))
        return nil
      end

      local leader = get_force_info(legion.leader_mf_cqi)
      if leader == nil then
        return nil
      end
      local members = collect_legion_members(legion)
      local total = #members
      if total == 0 then
        return nil
      end

      local tx, ty = get_target_position(self.target)

      -- 单人军团或无坐标目标：无需铺桩等待，主帅直接一步发起进攻
      if total == 1 or tx == nil or ty == nil then
        if self.tried_attackers[leader.mf_cqi] or leader.ap <= 0 then
          return nil
        end
        self.phase = "stage_engage"
        self.tried_attackers[leader.mf_cqi] = true
        return new_step({
          kind = self.target.kind == "region" and "attack_region" or "attack_force",
          mf_cqi = leader.mf_cqi,
          target = self.target,
          legion_id = self.legion_id,
          clear_legion_id = self.clear_legion_id,
        })
      end

      -- 初始路由：判断远距向心推进还是接敌跳板区
      if self.phase == "init" then
        if dist_sq(leader.pos_x, leader.pos_y, tx, ty) > JUMP_OFF_DIST_SQ then
          local cohesive = 0
          for i = 1, total do
            if dist_sq(members[i].pos_x, members[i].pos_y, leader.pos_x, leader.pos_y) <= COHESION_RADIUS_SQ then
              cohesive = cohesive + 1
            end
          end
          if cohesive >= math.ceil(total / 2) then
            self.phase = "march_leader"
          else
            self.follow_sub = create_follow_task(self.legion_id)
            self.phase = "march_regroup"
          end
        else
          reset_round_positioning(self, tx, ty)
          self.phase = "stage_position"
        end
      end

      -- 分支 A1：远距脱节 -> 先向主帅收拢
      if self.phase == "march_regroup" then
        local s = self.follow_sub ~= nil and self.follow_sub:next_step() or nil
        if s ~= nil then
          return s
        end
        local cohesive = 0
        for i = 1, total do
          if dist_sq(members[i].pos_x, members[i].pos_y, leader.pos_x, leader.pos_y) <= COHESION_RADIUS_SQ then
            cohesive = cohesive + 1
          end
        end
        if cohesive >= math.ceil(total / 2) and leader.ap > 0 then
          self.phase = "march_leader"
        else
          notify_status("orders_waiting_allies")
          return nil
        end
      end

      -- 分支 A2：远距凝聚过半 -> 主帅先向目标正面位推进
      if self.phase == "march_leader" then
        if not self.leader_marched and leader.ap > 0 then
          local cands = build_ring_candidates(tx, ty, leader.pos_x, leader.pos_y, SUPPORT_RING_RADIUS, 0, nil, 1)
          local dest = cands[1] or { x = tx, y = ty }
          return new_step({
            kind = "move",
            mf_cqi = leader.mf_cqi,
            tx = dest.x,
            ty = dest.y,
            legion_id = self.legion_id,
          })
        end
        self.leader_marched = true
        self.follow_sub = create_follow_task(self.legion_id)
        self.phase = "march_follow"
      end

      -- 分支 A3：副队向推进后的主帅新坐标扇形跟进
      if self.phase == "march_follow" then
        local s = self.follow_sub ~= nil and self.follow_sub:next_step() or nil
        if s ~= nil then
          return s
        end
        -- 若远距行军一鼓作气已踏入接敌支援圈则直接尝试接战，否则本回合推进结束
        if dist_sq(leader.pos_x, leader.pos_y, tx, ty) <= ENGAGE_RADIUS_SQ then
          reset_round_positioning(self, tx, ty)
          self.phase = "stage_engage"
        else
          return nil
        end
      end

      -- 分支 B1：接敌跳板区 -> 副队先围绕目标 R=3 扇形铺桩，主帅推进至正面 R=3 阵前点
      if self.phase == "stage_position" then
        -- 上一步被阻挡时优先尝试同角色下一侧翼候选格
        if self.active_mf ~= nil and self.active_cands ~= nil and self.cand_idx < #self.active_cands then
          local actor = get_actor_info(self.active_mf)
          if actor ~= nil and dist_sq(actor.pos_x, actor.pos_y, tx, ty) > ENGAGE_RADIUS_SQ then
            self.cand_idx = self.cand_idx + 1
            local pt = self.active_cands[self.cand_idx]
            return new_step({
              kind = "move",
              mf_cqi = self.active_mf,
              tx = pt.x,
              ty = pt.y,
              legion_id = self.legion_id,
            })
          end
          self.positioned[self.active_mf] = true
          self.active_mf = nil
          self.active_cands = nil
          self.cand_idx = 0
        end

        local occupied = build_occupied_map(members, nil)
        local escort_slot = 0
        for i = 1, total do
          local m = members[i]
          if m.mf_cqi ~= legion.leader_mf_cqi then
            escort_slot = escort_slot + 1
            if not self.positioned[m.mf_cqi] then
              if m.ap > 0 and dist_sq(m.pos_x, m.pos_y, tx, ty) > ENGAGE_RADIUS_SQ then
                local cands = build_ring_candidates(
                  tx, ty,
                  leader.pos_x, leader.pos_y,
                  SUPPORT_RING_RADIUS, escort_slot, occupied, MAX_SPOT_TRIES
                )
                if #cands > 0 then
                  self.active_mf = m.mf_cqi
                  self.active_cands = cands
                  self.cand_idx = 1
                  occupied[cands[1].key] = true
                  return new_step({
                    kind = "move",
                    mf_cqi = m.mf_cqi,
                    tx = cands[1].x,
                    ty = cands[1].y,
                    legion_id = self.legion_id,
                  })
                end
              end
              self.positioned[m.mf_cqi] = true
            end
          end
        end

        -- 副队全部铺完后：若主帅尚在 5 格支援圈外，主帅也推进到正面 R=3 阵前待机位
        if not self.positioned[leader.mf_cqi] then
          self.positioned[leader.mf_cqi] = true
          if leader.ap > 0 and dist_sq(leader.pos_x, leader.pos_y, tx, ty) > ENGAGE_RADIUS_SQ then
            local cands = build_ring_candidates(
              tx, ty,
              leader.pos_x, leader.pos_y,
              SUPPORT_RING_RADIUS, 0, occupied, MAX_SPOT_TRIES
            )
            if #cands > 0 then
              self.active_mf = leader.mf_cqi
              self.active_cands = cands
              self.cand_idx = 1
              self.positioned[leader.mf_cqi] = false
              return new_step({
                kind = "move",
                mf_cqi = leader.mf_cqi,
                tx = cands[1].x,
                ty = cands[1].y,
                legion_id = self.legion_id,
              })
            end
          end
        end

        self.phase = "stage_engage"
      end

      -- 分支 B2：支援到位判定 + 主帅压轴主攻（无 AP 按战力轮换）+ 敌逃直追
      if self.phase == "stage_engage" then
        -- 检测敌军是否战略撤退位移：不回退集结，原地进入下一轮扇形包抄追击
        if self.attacked_in_round and self.anchor_tx ~= nil and self.anchor_ty ~= nil
          and dist_sq(tx, ty, self.anchor_tx, self.anchor_ty) > RETREAT_DETECT_SQ then
          local any_ap = false
          for i = 1, total do
            if members[i].ap > 0 then
              any_ap = true
              break
            end
          end
          if self.chase_round < MAX_CHASE_ROUNDS and any_ap then
            self.chase_round = self.chase_round + 1
            reset_round_positioning(self, tx, ty)
            self.phase = "stage_position"
          else
            return nil
          end
        else
          local arrived = {}
          for i = 1, total do
            local m = members[i]
            if dist_sq(m.pos_x, m.pos_y, tx, ty) <= ENGAGE_RADIUS_SQ then
              arrived[#arrived + 1] = m
            end
          end
          if #arrived < math.ceil(total / 2) then
            notify_status("orders_waiting_allies")
            return nil
          end

          -- 挑选主攻手：第 1 顺位固定为主帅；主帅无 AP 或已尝试未接敌时，按战力 strength 降序轮换副队
          local attacker = nil
          for i = 1, #arrived do
            local cand = arrived[i]
            if cand.mf_cqi == legion.leader_mf_cqi and not self.tried_attackers[cand.mf_cqi] and cand.ap > 0 then
              attacker = cand
              break
            end
          end
          if attacker == nil then
            local best_strength = -1
            for i = 1, #arrived do
              local cand = arrived[i]
              if not self.tried_attackers[cand.mf_cqi] and cand.ap > 0 then
                if cand.strength > best_strength then
                  best_strength = cand.strength
                  attacker = cand
                end
              end
            end
          end
          if attacker == nil then
            if not self.attacked_in_round then
              notify_status("orders_waiting_allies")
            end
            return nil
          end

          self.tried_attackers[attacker.mf_cqi] = true
          return new_step({
            kind = self.target.kind == "region" and "attack_region" or "attack_force",
            mf_cqi = attacker.mf_cqi,
            target = self.target,
            legion_id = self.legion_id,
            clear_legion_id = self.clear_legion_id,
          })
        end
      end
    end
  end

  return task
end

-- 向后兼容入口：提交单个军团的协同合击任务并启动调度
function M.rally_then_attack(legion_id, target, opts)
  if state == nil then
    return false, "err_no_state"
  end
  local normalized = normalize_target(target)
  if normalized == nil then
    return false, "err_bad_target"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if legion.leader_mf_cqi == nil or get_force_info(legion.leader_mf_cqi) == nil then
    return false, "err_no_leader"
  end
  submit_task(create_combat_task(id, normalized, opts))
  start_scheduler()
  return true, "ok_rally"
end

-- ---------------- 驻守 / 攻占行省索敌辅助 ----------------

local function find_province_enemy(province_key, lx, ly)
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return nil
  end
  local war_list = safe_call(player_faction, "factions_at_war_with")
  if war_list == nil then
    return nil
  end
  local best = nil
  local best_dist = BIG_DISTANCE
  for_each_item(war_list, function(enemy_faction)
    local mf_list = safe_call(enemy_faction, "military_force_list")
    if mf_list ~= nil then
      for_each_item(mf_list, function(mf)
        if safe_call(mf, "has_general") ~= true or safe_call(mf, "is_armed_citizenry") == true then
          return
        end
        local gen = safe_call(mf, "general_character")
        if gen == nil or safe_call(gen, "has_region") ~= true then
          return
        end
        local region = safe_call(gen, "region")
        if region == nil or safe_call(region, "province_name") ~= province_key then
          return
        end
        local ok_vis, visible = pcall(function()
          return gen:is_visible_to_faction(player_key)
        end)
        if not ok_vis or visible ~= true then
          return
        end
        local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
        if mf_cqi == nil then
          return
        end
        local gx, gy = entity_pos(gen)
        local d = dist_sq(lx, ly, gx, gy)
        if d < best_dist then
          best_dist = d
          best = { mf_cqi = mf_cqi, char_cqi = char_cqi_of(gen), distance = d, mf = mf, gen = gen }
        end
      end)
    end
  end)
  return best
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
    if safe_call(region, "is_abandoned") == true then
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

local function find_nearest_enemy_region_in_province(province_key, ax, ay)
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil or type(province_key) ~= "string" or province_key == "" then
    return nil
  end
  local war_list = safe_call(player_faction, "factions_at_war_with")
  local best_key = nil
  local best_d = BIG_DISTANCE
  for_each_item(war_list, function(enemy_faction)
    local region_list = safe_call(enemy_faction, "region_list")
    for_each_item(region_list, function(region)
      if safe_call(region, "is_abandoned") == true then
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
      local rx, ry = get_region_pos(region)
      local d = (rx ~= nil and ry ~= nil and ax ~= nil and ay ~= nil) and dist_sq(ax, ay, rx, ry) or BIG_DISTANCE
      if best_key == nil or d < best_d then
        best_d = d
        best_key = rkey
      end
    end)
  end)
  return best_key
end

local function plan_garrison_task(legion_id, province_key)
  local legion = state ~= nil and state.get_legion(legion_id) or nil
  if legion == nil then
    return nil, "err_no_legion"
  end
  local leader = legion.leader_mf_cqi ~= nil and get_force_info(legion.leader_mf_cqi) or nil
  if leader == nil then
    notify_status("orders_no_leader")
    return nil, "err_no_leader"
  end

  local enemy = find_province_enemy(province_key, leader.pos_x, leader.pos_y)
  if enemy ~= nil then
    local legion_score = score_legion(legion)
    local enemy_score = score_force_info({ mf = enemy.mf, gen = enemy.gen })
    if enemy_score > 0 and legion_score < enemy_score * AUTO_SCORE_AVOID_RATIO then
      notify_status("orders_garrison_avoid")
    else
      return create_combat_task(legion_id, { kind = "force", id = enemy.mf_cqi }, {}), "ok_garrison_attack"
    end
  end

  if leader.province_key == province_key then
    if has_pending_follow_moves(legion_id) then
      return create_follow_task(legion_id), "ok_garrison_regroup"
    end
    notify_status("orders_standby")
    return nil, "ok_standby"
  end

  local pos = find_province_defend_pos(province_key)
  if pos == nil then
    notify_status("orders_no_defend_target")
    return nil, "ok_no_defend_target"
  end
  return create_defend_task(legion_id, pos.x, pos.y), "ok_defend"
end

local function plan_conquer_task(legion_id, province_key)
  local legion = state ~= nil and state.get_legion(legion_id) or nil
  if legion == nil or legion.leader_mf_cqi == nil then
    return nil, "err_no_leader"
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil then
    return nil, "err_no_leader"
  end
  local rkey = find_nearest_enemy_region_in_province(province_key, leader.pos_x, leader.pos_y)
  if rkey == nil then
    -- 目标行省已无已开战敌城：自动切回默认跟随主帅，并收拢副队
    clear_legion_directive_if_needed(legion_id)
    notify_status("orders_conquer_done")
    if has_pending_follow_moves(legion_id) then
      return create_follow_task(legion_id), "ok_conquer_done_regroup"
    end
    return nil, "ok_conquer_done"
  end
  return create_combat_task(legion_id, { kind = "region", id = rkey }, {}), "ok_conquer"
end

-- ---------------- 公开军团指令接口 ----------------

function M.order_follow_legion(legion_id)
  if state == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, { mode = "none" })
  if not ok then
    return false, "err_set_directive"
  end
  if has_pending_follow_moves(id) then
    submit_task(create_follow_task(id))
    start_scheduler()
  end
  return true, "ok_follow"
end

function M.order_garrison_legion(legion_id, province_key)
  if state == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  if id == nil or state.get_legion(id) == nil then
    return false, "err_no_legion"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, { mode = "garrison", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  local task = plan_garrison_task(id, province_key)
  if task ~= nil then
    submit_task(task)
    start_scheduler()
  end
  return true, "ok_garrison"
end

function M.order_attack_legion(legion_id, target)
  if state == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  local normalized = normalize_target(target)
  if normalized == nil then
    return false, "err_bad_target"
  end
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, {
    mode = "attack",
    target_kind = normalized.kind,
    target_id = normalized.id,
  })
  if not ok then
    return false, "err_set_directive"
  end
  local check = inspect_target(normalized)
  if not check.ok then
    if check.clear then
      clear_legion_directive_if_needed(id)
    end
    notify_status("orders_target_" .. tostring(check.reason))
    return true, "ok_attack_cleared"
  end
  if legion.leader_mf_cqi == nil or get_force_info(legion.leader_mf_cqi) == nil then
    return true, "ok_attack_pending"
  end
  submit_task(create_combat_task(id, normalized, { clear_legion_id = id }))
  start_scheduler()
  return true, "ok_attack"
end

function M.order_conquer_legion(legion_id, province_key)
  if state == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  if id == nil or state.get_legion(id) == nil then
    return false, "err_no_legion"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, { mode = "conquer", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  local task, msg = plan_conquer_task(id, province_key)
  if task ~= nil then
    submit_task(task)
    start_scheduler()
  end
  if msg == "err_no_leader" then
    return true, "ok_conquer_pending"
  end
  return true, msg or "ok_conquer"
end

-- ---------------- 战后恢复（打完仗后默认跟随主帅） ----------------

function M.on_post_battle()
  disarm_post_battle_listener()
  if state == nil or type(state.consume_post_battle_legion) ~= "function" then
    return false
  end
  local legion_id = state.consume_post_battle_legion()
  if legion_id == nil then
    return false
  end
  if type(state.reconcile) == "function" then
    pcall(state.reconcile)
  end
  local legion = state.get_legion(legion_id)
  if legion == nil or legion.leader_mf_cqi == nil then
    return false
  end

  local directive = legion.directive or { mode = "none" }
  if directive.mode == "attack" then
    -- 攻击敌军打完仗后：自动转回默认态「跟随主帅」
    clear_legion_directive_if_needed(legion_id)
  elseif directive.mode == "conquer" and type(directive.province_key) == "string" and directive.province_key ~= "" then
    local leader = get_force_info(legion.leader_mf_cqi)
    if leader ~= nil then
      local rkey = find_nearest_enemy_region_in_province(directive.province_key, leader.pos_x, leader.pos_y)
      if rkey == nil then
        clear_legion_directive_if_needed(legion_id)
        notify_status("orders_conquer_done")
      end
    end
  end

  -- 战后统一收队：让本回合仍有 AP 的副队向主帅新位置扇形靠拢
  if has_pending_follow_moves(legion_id) then
    submit_task(create_follow_task(legion_id))
    start_scheduler()
  end
  notify_status("orders_post_battle_follow")
  return true
end

-- ---------------- 玩家回合开始：全军团持续指令 ----------------

function M.on_player_turn_start()
  if state == nil or type(state.get_ui_snapshot) ~= "function" then
    return 0
  end
  disarm_post_battle_listener()
  if type(state.consume_post_battle_legion) == "function" then
    pcall(state.consume_post_battle_legion)
  end

  local ok_snap, snapshot = pcall(state.get_ui_snapshot)
  if not ok_snap or type(snapshot) ~= "table" then
    log("snapshot failed on turn start")
    return 0
  end

  local actions = 0
  local legions = snapshot.legions or {}
  for i = 1, #legions do
    local legion = legions[i]
    local directive = legion.directive or { mode = "none" }

    if directive.mode == "garrison" and type(directive.province_key) == "string" and directive.province_key ~= "" then
      local task = plan_garrison_task(legion.id, directive.province_key)
      if task ~= nil then
        submit_task(task)
        actions = actions + 1
      end
    elseif directive.mode == "conquer" and type(directive.province_key) == "string" and directive.province_key ~= "" then
      local task = plan_conquer_task(legion.id, directive.province_key)
      if task ~= nil then
        submit_task(task)
        actions = actions + 1
      end
    elseif directive.mode == "attack" then
      local target = normalize_target({ kind = directive.target_kind, id = directive.target_id })
      local cleared = false
      if target == nil then
        cleared = true
      else
        local check = inspect_target(target)
        if check.ok then
          if legion.leader_mf_cqi ~= nil and get_force_info(legion.leader_mf_cqi) ~= nil then
            submit_task(create_combat_task(legion.id, target, { clear_legion_id = legion.id }))
            actions = actions + 1
          end
        elseif check.clear then
          cleared = true
        else
          notify_status("orders_target_" .. tostring(check.reason))
        end
      end
      if cleared then
        clear_legion_directive_if_needed(legion.id)
        notify_status("orders_target_cleared")
        if has_pending_follow_moves(legion.id) then
          submit_task(create_follow_task(legion.id))
          actions = actions + 1
        end
      end
    else
      -- 默认态（none）：副队每回合自动跟随靠拢主帅
      if has_pending_follow_moves(legion.id) then
        submit_task(create_follow_task(legion.id))
        actions = actions + 1
      end
    end
  end

  start_scheduler()
  return actions
end

-- ---------------- 1 跳行省静态邻接图缓存与 UI 目标查询 ----------------

local function ensure_province_graph()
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
  local anchor = anchor_mf_cqi ~= nil and get_force_info(anchor_mf_cqi) or nil
  if anchor == nil then
    return nil, nil, nil
  end
  local ax, ay = anchor.pos_x, anchor.pos_y
  local start_prov = anchor.gen ~= nil and char_province_key(anchor.gen) or ""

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
  local player_key = get_player_key()
  local faction = get_faction(player_key)
  if faction == nil then
    return result
  end
  local hops = anchor_mf_cqi ~= nil and get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS) or nil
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
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return result
  end
  local hops, ax, ay = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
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
      if hops ~= nil and (province_key == "" or hops[province_key] == nil) then
        return
      end
      local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
      if mf_cqi == nil then
        return
      end
      local ex, ey = entity_pos(gen)
      local d = (ax ~= nil and ay ~= nil and ex ~= nil and ey ~= nil) and dist_sq(ax, ay, ex, ey) or 0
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
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return result
  end
  local hops, ax, ay = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
  local war_list = safe_call(player_faction, "factions_at_war_with")
  local by_key = {}
  for_each_item(war_list, function(enemy_faction)
    local region_list = safe_call(enemy_faction, "region_list")
    for_each_item(region_list, function(region)
      if safe_call(region, "is_abandoned") == true then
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

-- ---------------- 生命周期 ----------------

function M.set_env(new_env)
  env = new_env or {}
  cached_prov_graph = nil
  unit_tier_cache = {}
end

function M.init(state_module, on_status_cb)
  cancel_queue_internal()
  disarm_post_battle_listener()
  cached_prov_graph = nil
  unit_tier_cache = {}
  state = state_module
  if type(on_status_cb) == "function" then
    on_status = on_status_cb
  else
    on_status = nil
  end
end

function M.is_busy()
  return busy == true or in_flight ~= nil or current_task ~= nil or #task_queue > 0
end

function M.cancel_queue()
  disarm_post_battle_listener()
  return cancel_queue_internal("orders_cancelled")
end

return M
