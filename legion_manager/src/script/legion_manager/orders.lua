-- 军团管理 指令执行引擎（纯军团指令：默认跟随 / 驻守行省 / 攻击敌军 / 攻占行省）
-- 职责：
--   1. 两级调度器：顶层按军团隔离的 Task 状态机队列 + 底层单飞 Step 执行器（400ms 起动探针 + 8s 移动兜底）；
--   2. 战术协同：远距向心推进、接敌区 R=3 扇形分位铺桩（遇阻自动换侧翼点）、5 格支援圈过半判定、主帅压轴主攻（无 AP 按战力轮换）与敌逃直追；
--   3. 战后收队：PendingBattle 记录接战军团，覆盖自动战斗（一次性 BattleCompleted）与手动战斗（first_tick 恢复），战后默认跟随主帅；
--   4. 1 跳行省静态邻接图缓存与 UI 目标查询。
-- WH3 硬约束：不使用 string.find；不使用 math.huge；事件回调不按 table 判定 context；cco 直接判 ~= nil。

local M = {}

-- 调试日志开关：关键节点同时写 legion_manager_orders.log 便于实机排查
local DEBUG_LOG = false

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
local LEADER_MOVE_LISTENER = "legion_manager_orders_leader_move"
local LEADER_STANCE_LISTENER = "legion_manager_orders_leader_stance"
local STANCE_DEFAULT = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT"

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
local RETREAT_DETECT_SQ = 2 * 2
local MAX_CHASE_ROUNDS = 3
local MAX_SPOT_TRIES = 2
local NEARBY_PROVINCE_HOPS = 1

-- 朝向目标点的有界圆扩展搜索参数（限制半径、方向数与查询总数，保证有限且开销可控）
local MOVE_SEARCH_RADIUS_CAP = 36
local MOVE_SEARCH_QUERY_BUDGET = 360
local MOVE_LINE_FALLBACK_CAP = 48
-- 以 A→B 方位为基准的 9 个方向（0° 优先，随后 ±22.5°、±45°、±67.5°、±90°）
local MOVE_SEARCH_DIRS = {
  { c = 1.00000, s = 0.00000 },
  { c = 0.92388, s = 0.38268 },
  { c = 0.92388, s = -0.38268 },
  { c = 0.70711, s = 0.70711 },
  { c = 0.70711, s = -0.70711 },
  { c = 0.38268, s = 0.92388 },
  { c = 0.38268, s = -0.92388 },
  { c = 0.00000, s = 1.00000 },
  { c = 0.00000, s = -1.00000 },
}

-- 指令分为持久性指令（每回合自动重新评估执行）与单次指令（仅下达当次执行）
local PERSISTENT_DIRECTIVE_MODES = { garrison = true, conquer = true }
local ONE_SHOT_DIRECTIVE_MODES = { attack = true }

-- 基础指令类型：上层指令（跟随/驻守/攻占/合击等）只能通过这两种底层步骤操纵军队
local STEP_KIND_MOVE = "move"
local STEP_KIND_ATTACK = "attack"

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

local function debug_enabled()
  local g = rawget(_G, "LEGION_MANAGER_DEBUG_LOG")
  if g ~= nil then
    return g == true
  end
  return DEBUG_LOG == true
end

local function file_log(msg)
  if not debug_enabled() then
    return
  end
  local io_lib = env.io
  if type(io_lib) == "table" and type(io_lib.open) == "function" then
    pcall(function()
      local f = io_lib.open("legion_manager_orders.log", "a")
      if f ~= nil then
        f:write("[orders] " .. tostring(msg) .. "\n")
        f:close()
      end
    end)
  end
end

local function log(msg)
  file_log(msg)
  if type(env.out) == "function" then
    pcall(env.out, "[legion_manager][orders] " .. tostring(msg))
  end
end

-- 常规流程追踪仅写调试日志文件，不污染引擎 out 错误日志
local function trace(msg)
  file_log(msg)
end

local status_seq = 0

local function notify_status(key)
  status_seq = status_seq + 1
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

-- 玩家手动操作标记：本回合跳过对该将领的模组操纵
local manual_controlled = {}
local scripted_move_guard = {}

local function current_turn_number()
  local cm = env.cm
  if cm == nil then
    return 0
  end
  local model = safe_call(cm, "model")
  local n = model ~= nil and tonumber(safe_call(model, "turn_number")) or nil
  return n or 0
end

local function is_manual_controlled(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return false
  end
  local marked = manual_controlled[mf]
  if marked == nil then
    return false
  end
  if marked == current_turn_number() then
    return true
  end
  manual_controlled[mf] = nil
  return false
end

local function mark_manual_controlled(mf_cqi)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return
  end
  manual_controlled[mf] = current_turn_number()
end

-- 玩家通过模组面板显式下达军团指令时，清除该军团本回合的手动操作跳过标记
local function clear_manual_controlled_for_legion(legion)
  if type(legion) ~= "table" then
    return
  end
  local leader = to_int(legion.leader_mf_cqi)
  if leader ~= nil then
    manual_controlled[leader] = nil
  end
  local members = legion.members or {}
  for i = 1, #members do
    local mf = to_int(members[i])
    if mf ~= nil then
      manual_controlled[mf] = nil
    end
  end
end

local function clear_scripted_guard(mf_cqi, token, delay_ms)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return
  end
  local function do_clear()
    if token ~= nil then
      if scripted_move_guard[mf] == token then
        scripted_move_guard[mf] = nil
      end
    else
      scripted_move_guard[mf] = nil
    end
  end
  if delay_ms ~= nil and delay_ms > 0 then
    local cm = env.cm
    if cm ~= nil and type(cm.real_callback) == "function" then
      local ok = pcall(function()
        cm:real_callback(do_clear, delay_ms)
      end)
      if ok then
        return
      end
    end
  end
  do_clear()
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

-- 仅使用 logical 坐标（选敌距离口径，禁止回退 display/position 坐标）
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

-- 城池选敌坐标：只读 settlement 的 logical 坐标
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

-- 选敌距离：任一坐标缺失一律按 BIG_DISTANCE 排在最后（不把 nil 当 0 参与计算）
local function distance_or_big(ax, ay, bx, by)
  if ax == nil or ay == nil or bx == nil or by == nil then
    return BIG_DISTANCE
  end
  return dist_sq(ax, ay, bx, by)
end

-- ---------------- 军队/目标实时读取 ----------------

local function get_force_stance(mf, gen)
  local stance = safe_call(mf, "active_stance")
  if type(stance) ~= "string" or stance == "" then
    stance = safe_call(gen, "active_stance")
  end
  if type(stance) ~= "string" or stance == "" then
    stance = safe_call(gen, "stance")
  end
  if type(stance) ~= "string" or stance == "" then
    return STANCE_DEFAULT
  end
  return stance
end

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
    stance = get_force_stance(mf, gen),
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
    return { kind = "force", id = id, char_cqi = to_int(target.char_cqi) }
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
  local expected_char = to_int(target.char_cqi)
  if expected_char ~= nil and info.char_cqi ~= expected_char then
    return { ok = false, reason = "changed", clear = true }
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

-- 从 (sx,sy) 朝 (tx,ty) 方向按指定步长生成递进靠近点（用于超出行动力时先移动靠近）
local function build_step_candidates(sx, sy, tx, ty, steps)
  local out = {}
  local dx, dy = (tx or 0) - (sx or 0), (ty or 0) - (sy or 0)
  local d = math.sqrt(dx * dx + dy * dy)
  if d <= 0.001 then
    return out
  end
  local ux, uy = dx / d, dy / d
  local max_step = d - SUPPORT_RING_RADIUS
  if max_step < 1 then
    max_step = d
  end
  local from_key = pos_key(sx, sy)
  local seen = {}
  for i = 1, #steps do
    local step = steps[i]
    if step > max_step then
      step = max_step
    end
    local px = math.floor(sx + ux * step + 0.5)
    local py = math.floor(sy + uy * step + 0.5)
    local k = tostring(px) .. ":" .. tostring(py)
    if k ~= from_key and not seen[k] then
      seen[k] = true
      out[#out + 1] = { x = px, y = py, key = k }
    end
  end
  return out
end

-- 角色能否在默认姿态下移动到指定坐标（原版 character 接口）
local function can_char_reach_position(info, x, y)
  if info == nil or info.gen == nil or info.ap <= 0 then
    return false
  end
  local stance = (type(info.stance) == "string" and info.stance ~= "") and info.stance or STANCE_DEFAULT
  local ok, can = pcall(function()
    return info.gen:can_reach_position_in_stance(x, y, stance)
  end)
  if ok and type(can) == "boolean" then
    return can
  end
  return nil
end

-- 沿锚点 (tx,ty) 到角色连线的反方向，从 min_r 向外搜索角色本回合可达的最近点（最多 6 个回退候选，半径有上限）
local function build_nearest_reachable_candidates(info, tx, ty, min_r)
  local out = {}
  if info == nil or tx == nil or ty == nil then
    return out
  end
  local sx, sy = info.pos_x or 0, info.pos_y or 0
  local dx, dy = sx - tx, sy - ty
  local d = math.sqrt(dx * dx + dy * dy)
  if d <= 0.001 then
    return out
  end
  local ux, uy = dx / d, dy / d
  local seen = {}
  local start_r = min_r ~= nil and min_r or 3
  if start_r < 1 then
    start_r = 1
  end
  local max_r = math.floor(d)
  if max_r > MOVE_LINE_FALLBACK_CAP then
    max_r = MOVE_LINE_FALLBACK_CAP
  end
  for r = start_r, max_r do
    local px = math.floor(tx + ux * r + 0.5)
    local py = math.floor(ty + uy * r + 0.5)
    local k = tostring(px) .. ":" .. tostring(py)
    if not seen[k] and not (px == math.floor(sx + 0.5) and py == math.floor(sy + 0.5)) then
      seen[k] = true
      local can = can_char_reach_position(info, px, py)
      if can ~= false then
        out[#out + 1] = { x = px, y = py, key = k }
        if #out >= 6 then
          break
        end
      end
    end
  end
  if #out == 0 then
    out = build_step_candidates(sx, sy, tx, ty, { 10, 6, 3 })
  end
  return out
end

-- 有界圆扩展：以目标点 A=(ax,ay) 为圆心从 min_r 起逐圈扩大，在 A→B 方位及两侧共 9 个方向采样，
-- 找到第一圈中本回合行动力可达的采样点（同圈多个可达点取离 B 最近者，即朝向 B 的交点）。
-- 半径上限 MOVE_SEARCH_RADIUS_CAP，所有调用共享查询预算 budget.left（初始 MOVE_SEARCH_QUERY_BUDGET），
-- 可达性接口不可用（返回 nil）或预算耗尽立即返回 nil，由上层兜底处理。
local function find_circle_expand_point(info, ax, ay, min_r, budget)
  if info == nil or info.gen == nil or info.ap <= 0 or ax == nil or ay == nil then
    return nil
  end
  if budget ~= nil and (budget.left or 0) <= 0 then
    return nil
  end
  local bx, by = info.pos_x or 0, info.pos_y or 0
  local dx, dy = bx - ax, by - ay
  local d = math.sqrt(dx * dx + dy * dy)
  if d <= 0.001 then
    return nil
  end
  local ux, uy = dx / d, dy / d
  local start_r = min_r ~= nil and min_r or 1
  if start_r < 1 then
    start_r = 1
  end
  local max_r = math.floor(d)
  if max_r > MOVE_SEARCH_RADIUS_CAP then
    max_r = MOVE_SEARCH_RADIUS_CAP
  end
  if max_r < start_r then
    return nil
  end
  local bx_i, by_i = math.floor(bx + 0.5), math.floor(by + 0.5)
  local seen = {}
  for r = start_r, max_r do
    local best = nil
    local best_dsq = nil
    for i = 1, #MOVE_SEARCH_DIRS do
      if budget ~= nil then
        if (budget.left or 0) <= 0 then
          return nil
        end
        budget.left = budget.left - 1
      end
      local dir = MOVE_SEARCH_DIRS[i]
      local rx = ux * dir.c - uy * dir.s
      local ry = ux * dir.s + uy * dir.c
      local px = math.floor(ax + rx * r + 0.5)
      local py = math.floor(ay + ry * r + 0.5)
      local k = tostring(px) .. ":" .. tostring(py)
      if not seen[k] and not (px == bx_i and py == by_i) then
        seen[k] = true
        local can = can_char_reach_position(info, px, py)
        if can == nil then
          -- 可达性接口不可用：不做采样，交由上层兜底
          return nil
        end
        if can == true then
          local dsq = (px - bx) * (px - bx) + (py - by) * (py - by)
          if best == nil or dsq < best_dsq then
            best = { x = px, y = py, key = k }
            best_dsq = dsq
          end
          if i == 1 then
            -- 朝向 B 的采样点已是同圈离 B 最近点
            return best
          end
        end
      end
    end
    if best ~= nil then
      return best
    end
  end
  return nil
end

-- 统一的「向锚点移动」候选点规划（上层跟随/防守/扇形铺开/靠近共用）：
-- 1) 锚点可直接到达 -> 直达锚点（环位场景优先所有可直接到达的环位）；
-- 2) 不可直达 -> 对目标做有界圆扩展，取可达前沿点（本回合走到行动力尽头，下回合重算）；
-- 3) 兜底链：沿直线采样最近可达点 -> 锚点/环位本身交给引擎路径规划（引擎拒绝时由上层换候选）。
-- 所有搜索半径与查询次数均有上限，不会无界扩大。
local function build_reachable_move_candidates(info, tx, ty, ref_x, ref_y, ring_radius, slot_idx, occupied, max_ring_cands)
  local out = {}
  if info == nil or tx == nil or ty == nil then
    return out
  end
  local seen = {}
  local function append(x, y)
    if x == nil or y == nil then
      return
    end
    local k = tostring(x) .. ":" .. tostring(y)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = { x = x, y = y, key = k }
    end
  end
  local budget = { left = MOVE_SEARCH_QUERY_BUDGET }

  if ring_radius ~= nil and ring_radius > 0 then
    local ring = build_ring_candidates(
      tx, ty, ref_x, ref_y,
      ring_radius, slot_idx, occupied, max_ring_cands or MAX_SPOT_TRIES
    )
    -- 1) 可直接到达的环点优先
    local direct_any = false
    for i = 1, #ring do
      local pt = ring[i]
      if can_char_reach_position(info, pt.x, pt.y) == true then
        append(pt.x, pt.y)
        direct_any = true
      end
    end
    -- 2) 环点均不可直达：对每个环点做有界圆扩展找可达前沿交点
    if not direct_any then
      for i = 1, #ring do
        if budget.left <= 0 then
          break
        end
        local expand = find_circle_expand_point(info, ring[i].x, ring[i].y, 1, budget)
        if expand ~= nil then
          append(expand.x, expand.y)
        end
      end
    end
    -- 3) 兜底：直线最近可达点 + 环点本身交给引擎路径规划
    local fallback = build_nearest_reachable_candidates(info, tx, ty, ring_radius)
    for i = 1, #fallback do
      append(fallback[i].x, fallback[i].y)
    end
    if not direct_any then
      for i = 1, #ring do
        append(ring[i].x, ring[i].y)
      end
    end
    return out
  end

  -- 单点目标 A：直达 -> 有界圆扩展 -> 直线回退 -> 引擎直投
  local direct = can_char_reach_position(info, tx, ty)
  if direct == true then
    append(tx, ty)
    local fallback = build_nearest_reachable_candidates(info, tx, ty, 3)
    for i = 1, #fallback do
      append(fallback[i].x, fallback[i].y)
    end
    return out
  end
  if direct == false then
    local expand = find_circle_expand_point(info, tx, ty, 1, budget)
    if expand ~= nil then
      append(expand.x, expand.y)
    end
    local fallback = build_nearest_reachable_candidates(info, tx, ty, 3)
    for i = 1, #fallback do
      append(fallback[i].x, fallback[i].y)
    end
    append(tx, ty)
    return out
  end
  -- 可达性接口不可用：不做采样，直接交给引擎
  append(tx, ty)
  return out
end

-- ---------------- 两级调度器：底层 Step Runner + 顶层 Task Queue ----------------

local dispatch_next
local finish_step
local cancel_queue_internal
local arm_post_battle_listener
local disarm_post_battle_listener
local ensure_province_graph

local function new_step(attrs)
  step_seq = step_seq + 1
  attrs.token = step_seq
  attrs._finished = false
  attrs._moved = false
  return attrs
end

-- ---------------- 基础指令层（原子指令）：移动到目标 / 攻击目标 ----------------
-- 上层指令只负责决策"谁、去哪里/打谁、下一步怎么选"（Task 状态机），
-- 具体调用 cm:move_to / cm:attack / cm:attack_region 全部收口在这里。

local function new_move_step(mf_cqi, tx, ty, extras)
  local attrs = {
    kind = STEP_KIND_MOVE,
    mf_cqi = mf_cqi,
    tx = tx,
    ty = ty,
  }
  if type(extras) == "table" then
    for k, v in pairs(extras) do
      if k ~= "kind" and k ~= "mf_cqi" and k ~= "tx" and k ~= "ty" then
        attrs[k] = v
      end
    end
  end
  return new_step(attrs)
end

local function new_attack_step(mf_cqi, target, extras)
  local attrs = {
    kind = STEP_KIND_ATTACK,
    mf_cqi = mf_cqi,
    target = target,
  }
  if type(extras) == "table" then
    for k, v in pairs(extras) do
      if k ~= "kind" and k ~= "mf_cqi" and k ~= "target" then
        attrs[k] = v
      end
    end
  end
  return new_step(attrs)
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
  if reason ~= "halt" then
    log("step finished kind=" .. tostring(step.kind) .. " mf=" .. tostring(step.mf_cqi)
      .. " reason=" .. tostring(reason))
  end
  if step.mf_cqi ~= nil and (step.kind == STEP_KIND_MOVE or step.kind == STEP_KIND_ATTACK) then
    if reason == "halt" or reason == "timeout" then
      clear_scripted_guard(step.mf_cqi, step.token, 600)
    else
      clear_scripted_guard(step.mf_cqi, step.token, 0)
    end
  end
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
        log("start probe force missing mf=" .. tostring(step.mf_cqi))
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
              log("start probe blocked mf=" .. tostring(step.mf_cqi)
                .. " kind=" .. tostring(step.kind)
                .. " dest=" .. tostring(step.tx) .. "," .. tostring(step.ty))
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
      log("start probe blocked(no moving api) mf=" .. tostring(step.mf_cqi)
        .. " kind=" .. tostring(step.kind)
        .. " dest=" .. tostring(step.tx) .. "," .. tostring(step.ty))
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

local function execute_move_step(step, actor)
  if dist_sq(actor.pos_x, actor.pos_y, step.tx, step.ty) <= SAME_POS_EPS then
    finish_step(step, "skipped")
    return
  end
  local cm = env.cm
  if cm == nil then
    finish_step(step, "error")
    return
  end
  log("issue move mf=" .. tostring(step.mf_cqi) .. " from=" .. tostring(actor.pos_x) .. "," .. tostring(actor.pos_y)
    .. " to=" .. tostring(step.tx) .. "," .. tostring(step.ty) .. " ap=" .. tostring(actor.ap))
  scripted_move_guard[step.mf_cqi] = step.token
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
end

local function execute_attack_step(step, actor)
  local inspected = inspect_target(step.target)
  if not inspected.ok then
    if inspected.clear and step.clear_legion_id ~= nil then
      clear_legion_directive_if_needed(step.clear_legion_id)
    end
    notify_status("orders_target_" .. tostring(inspected.reason))
    finish_step(step, inspected.reason or "invalid")
    return
  end
  local target = step.target
  if target == nil or (target.kind ~= "force" and target.kind ~= "region") then
    log("attack invalid target kind mf=" .. tostring(step.mf_cqi))
    finish_step(step, "invalid")
    return
  end
  local cm = env.cm
  if cm == nil then
    finish_step(step, "error")
    return
  end
  log("issue attack mf=" .. tostring(step.mf_cqi) .. " kind=" .. tostring(target.kind)
    .. " target=" .. tostring(target.id))
  scripted_move_guard[step.mf_cqi] = step.token
  pcall(function()
    cm:enable_movement_for_character(actor.char_str)
  end)
  local ok, err
  if target.kind == "force" then
    ok, err = pcall(function()
      cm:attack(actor.char_str, inspected.char_str, false, false)
    end)
  else
    ok, err = pcall(function()
      cm:attack_region(actor.char_str, target.id, false)
    end)
  end
  if not ok then
    log("attack failed: " .. tostring(err))
    finish_step(step, "error")
    return
  end
  wait_for_halt(step)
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

  if step.kind == STEP_KIND_MOVE then
    execute_move_step(step, actor)
    return
  end
  if step.kind == STEP_KIND_ATTACK then
    execute_attack_step(step, actor)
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
      local finished_task = current_task
      current_task = nil
      if finished_task ~= nil and type(finished_task.on_finish) == "function" then
        local ok_fin, err_fin = pcall(finished_task.on_finish, finished_task)
        if not ok_fin then
          log("task on_finish error: " .. tostring(err_fin))
        end
      end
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
    if step.mf_cqi ~= nil then
      clear_scripted_guard(step.mf_cqi, step.token, 0)
    end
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
      if step.mf_cqi ~= nil then
        clear_scripted_guard(step.mf_cqi, step.token, 0)
      end
      cleanup_step(step)
    end
    if busy then
      schedule_advance(SKIP_DELAY_MS)
    end
  end
  return cancelled
end

-- ---------------- 跟随姿态同步（上层辅助：副队镜像主帅姿态） ----------------

local function can_activate_stance_for(info, stance)
  if stance == STANCE_DEFAULT then
    return true
  end
  if info == nil or info.mf == nil then
    return false
  end
  local ok, res = pcall(function()
    return info.mf:can_activate_stance(stance)
  end)
  if not ok or res == nil then
    -- API 不可用时不拦截，仍尝试强制切换姿态
    return true
  end
  return res == true
end

local function apply_force_stance(info, stance, reason)
  if info == nil or type(stance) ~= "string" or stance == "" then
    return false
  end
  if info.stance == stance then
    return false
  end
  if not can_activate_stance_for(info, stance) then
    trace("stance skip mf=" .. tostring(info.mf_cqi) .. " cur=" .. tostring(info.stance)
      .. " want=" .. tostring(stance) .. " reason=" .. tostring(reason) .. " can_activate=false")
    return false
  end
  local cm = env.cm
  local char_str = char_str_of(info.char_cqi)
  if cm == nil or char_str == nil then
    return false
  end
  local ok, err = pcall(function()
    cm:force_character_force_into_stance(char_str, stance)
  end)
  if not ok then
    log("force stance failed mf=" .. tostring(info.mf_cqi) .. " stance=" .. tostring(stance)
      .. ": " .. tostring(err))
    return false
  end
  info.stance = stance
  trace("stance force mf=" .. tostring(info.mf_cqi) .. " reason=" .. tostring(reason)
    .. " stance=" .. tostring(stance))
  return true
end

-- 让军团内副队镜像主帅当前姿态（强行军/扎营/劫掠/伏击等；默认姿态也会同步回去）
-- synced 用于单次跟随任务内去重：同一目标姿态只尝试一次
local function sync_legion_follow_stance(legion, leader, synced, reason)
  if legion == nil or leader == nil then
    return 0
  end
  local target = leader.stance
  if type(target) ~= "string" or target == "" then
    return 0
  end
  local members = collect_legion_members(legion)
  local changed = 0
  for i = 1, #members do
    local m = members[i]
    if m.mf_cqi ~= leader.mf_cqi and not is_manual_controlled(m.mf_cqi) then
      local already_tried = synced ~= nil and synced[m.mf_cqi] == target
      if not already_tried then
        if synced ~= nil then
          synced[m.mf_cqi] = target
        end
        if m.stance ~= target then
          if apply_force_stance(m, target, reason) then
            changed = changed + 1
          end
        end
      end
    end
  end
  return changed
end

-- ---------------- 上层指令层：Task 状态机工厂（跟随 / 回防 / 合击等） ----------------
-- 阶段：上层指令只产出 new_move_step / new_attack_step 基础指令步骤，不直接操作引擎。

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
    stance_synced = {},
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
    -- 副队镜像主帅姿态（强行军/扎营/劫掠等），在移动前同步
    sync_legion_follow_stance(legion, leader, self.stance_synced, "follow")

    if self.active_mf ~= nil and is_manual_controlled(self.active_mf) then
      self.done_mf[self.active_mf] = true
      self.active_mf = nil
      self.active_cands = nil
      self.cand_idx = 0
    end

    -- 当前副队上一候选点被阻挡且仍有备选点：立即切换侧翼备选格
    if self.active_mf ~= nil and self.active_cands ~= nil and self.cand_idx < #self.active_cands then
      local actor = get_actor_info(self.active_mf)
      if actor ~= nil and dist_sq(actor.pos_x, actor.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ then
        self.cand_idx = self.cand_idx + 1
        local pt = self.active_cands[self.cand_idx]
        return new_move_step(self.active_mf, pt.x, pt.y, { legion_id = self.legion_id })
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
          if m.ap > 0 and not is_manual_controlled(m.mf_cqi)
            and dist_sq(m.pos_x, m.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ then
            local cands = build_reachable_move_candidates(
              m,
              leader.pos_x, leader.pos_y,
              m.pos_x, m.pos_y,
              FOLLOW_RING_RADIUS, slot_idx, occupied, MAX_SPOT_TRIES
            )
            if #cands > 0 then
              self.active_mf = m.mf_cqi
              self.active_cands = cands
              self.cand_idx = 1
              occupied[cands[1].key] = true
              return new_move_step(m.mf_cqi, cands[1].x, cands[1].y, { legion_id = self.legion_id })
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
    if m.mf_cqi ~= legion.leader_mf_cqi and m.ap > 0 and not is_manual_controlled(m.mf_cqi) then
      if dist_sq(m.pos_x, m.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ then
        return true
      end
    end
  end
  return false
end

local function has_pending_follow_stance(legion)
  if legion == nil or legion.leader_mf_cqi == nil then
    return false
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil then
    return false
  end
  local target = leader.stance
  if type(target) ~= "string" or target == "" then
    return false
  end
  local members = collect_legion_members(legion)
  for i = 1, #members do
    local m = members[i]
    if m.mf_cqi ~= leader.mf_cqi and not is_manual_controlled(m.mf_cqi) and m.stance ~= target then
      return true
    end
  end
  return false
end

local function has_pending_follow_changes(legion_id)
  if has_pending_follow_moves(legion_id) then
    return true
  end
  local legion = state ~= nil and state.get_legion(legion_id) or nil
  return has_pending_follow_stance(legion)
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
      if leader ~= nil and leader.ap > 0 and not is_manual_controlled(leader.mf_cqi)
        and dist_sq(leader.pos_x, leader.pos_y, dest_x, dest_y) > SAME_POS_EPS then
        local cands = build_reachable_move_candidates(leader, dest_x, dest_y, nil, nil, 0, 0, nil, 1)
        local dest = cands[1]
        if dest ~= nil then
          return new_move_step(leader.mf_cqi, dest.x, dest.y, { legion_id = self.legion_id })
        end
      end
    end
    return self.follow_sub:next_step()
  end

  return task
end

-- 任务 3：军团作战合击状态机（向心推进 + 扇形铺桩 + 主帅压轴主攻 + 敌逃直追）
-- 底层可到达性判定：使用原版 model 接口判断主帅本回合能否攻击到目标
local function can_reach_target(leader, target)
  if leader == nil or leader.ap <= 0 or leader.gen == nil or target == nil then
    return false
  end
  local cm = env.cm
  local model = cm ~= nil and safe_call(cm, "model") or nil
  if model == nil then
    return false
  end
  if target.kind == "force" then
    local target_info = get_force_info(target.id)
    if target_info == nil or target_info.gen == nil then
      return false
    end
    local ok, can = pcall(function()
      return model:character_can_reach_character(leader.gen, target_info.gen)
    end)
    if ok and type(can) == "boolean" then
      return can
    end
    return false
  elseif target.kind == "region" then
    local region = get_region(target.id)
    local settlement = region ~= nil and safe_call(region, "settlement") or nil
    if settlement == nil then
      return false
    end
    local ok, can = pcall(function()
      return model:character_can_reach_settlement(leader.gen, settlement)
    end)
    if ok and type(can) == "boolean" then
      return can
    end
    return false
  end
  return false
end

local function resolve_approach_goal(leader, tx, ty)
  if tx == nil or ty == nil then
    return tx, ty
  end
  local cm = env.cm
  local faction_key = leader ~= nil and leader.faction_key or get_player_key()
  if cm ~= nil and type(faction_key) == "string" and faction_key ~= "" then
    local ok, vx, vy = pcall(function()
      return cm:find_valid_spawn_location_for_character_from_position(faction_key, tx, ty, true)
    end)
    if ok and type(vx) == "number" and type(vy) == "number" and vx > 0 and vy > 0 then
      return vx, vy
    end
  end
  return tx, ty
end

local function create_combat_task(legion_id, target, opts)
  opts = type(opts) == "table" and opts or {}
  local task = {
    kind = "combat",
    legion_id = legion_id,
    target = target,
    clear_legion_id = opts.clear_legion_id,
    clear_on_finish = opts.clear_on_finish == true,
    phase = "init",
    chase_round = 1,
    anchor_tx = nil,
    anchor_ty = nil,
    positioned = {},
    tried_attackers = {},
    follow_sub = nil,
    active_mf = nil,
    active_cands = nil,
    cand_idx = 0,
    attacked_in_round = false,
    -- 未进入攻击范围时：主帅先靠近，副队自动跟随
    approach_leader_moved = false,
    approach_cands = nil,
    approach_idx = 0,
    approach_direct_issued = false,
    approach_fallback = false,
    active_kind = nil,
    attack_dispatched = false,
  }

  if task.clear_on_finish then
    function task:on_finish()
      if not self.attack_dispatched then
        trace("combat one-shot unfinished (approach/staging only) legion=" .. tostring(self.legion_id) .. "; keep directive")
        return
      end
      local current = state ~= nil and state.get_legion(self.legion_id) or nil
      local directive = current ~= nil and current.directive or nil
      if directive ~= nil and directive.mode == "attack" then
        clear_legion_directive_if_needed(self.clear_legion_id or self.legion_id)
        notify_status("orders_attack_done")
        trace("combat task finished one-shot legion=" .. tostring(self.legion_id) .. "; directive cleared")
      end
    end
  end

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
    if self.phase == "approach" then
      if self.active_kind == "approach_leader" then
        if not self.approach_fallback and reason == "blocked" then
          trace("approach engine path blocked; fallback to reachable candidates legion=" .. tostring(self.legion_id))
          self.approach_fallback = true
          self.approach_cands = nil
          self.approach_idx = 0
          self.active_kind = nil
          return
        end
        if reason == "blocked" and self.approach_cands ~= nil and self.approach_idx < #self.approach_cands then
          trace("approach leader move blocked; try next candidate idx=" .. tostring(self.approach_idx + 1))
          return
        end
        if reason == "blocked" then
          trace("approach leader all candidates blocked legion=" .. tostring(self.legion_id))
        end
        self.active_kind = nil
        self.approach_leader_moved = true
        self.approach_cands = nil
        self.approach_idx = 0
        self.follow_sub = create_follow_task(self.legion_id)
        return
      end
      if self.follow_sub ~= nil then
        self.follow_sub:on_step_done(step, reason)
      end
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
      if reason == "blocked" then
        -- 底层兜底：攻击指令被引擎忽略（未到达/地形受阻）时回到「主帅靠近」流程
        trace("stage_engage attack blocked; fallback to approach legion=" .. tostring(self.legion_id)
          .. " attacker=" .. tostring(step.mf_cqi))
        self.attack_dispatched = false
        self.phase = "approach"
        self.approach_leader_moved = false
        self.approach_cands = nil
        self.approach_idx = 0
        self.approach_direct_issued = false
        self.approach_fallback = false
        self.follow_sub = nil
        self.active_kind = nil
        self.positioned = {}
        self.tried_attackers = {}
        self.active_mf = nil
        self.active_cands = nil
        self.cand_idx = 0
        self.attacked_in_round = false
        return
      end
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
        trace("combat target invalid reason=" .. tostring(check.reason) .. " legion=" .. tostring(self.legion_id))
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
      if is_manual_controlled(leader.mf_cqi) then
        trace("combat skip: leader manually controlled this turn mf=" .. tostring(leader.mf_cqi)
          .. " legion=" .. tostring(self.legion_id))
        return nil
      end
      local members = collect_legion_members(legion)
      local total = #members
      if total == 0 then
        return nil
      end

      local tx, ty = get_target_position(self.target)

      -- 单人军团或无坐标目标：主帅直接发起进攻（仍需在攻击范围内）
      if tx == nil or ty == nil then
        if self.tried_attackers[leader.mf_cqi] or leader.ap <= 0 then
          return nil
        end
        self.phase = "stage_engage"
        self.tried_attackers[leader.mf_cqi] = true
        self.attack_dispatched = true
        return new_attack_step(leader.mf_cqi, self.target, {
          legion_id = self.legion_id,
          clear_legion_id = self.clear_legion_id,
        })
      end

      -- 初始路由：底层判定主帅是否能攻击到目标
      if self.phase == "init" then
        local can_reach = can_reach_target(leader, self.target)
        if not can_reach then
          self.phase = "approach"
          self.approach_leader_moved = false
          self.approach_cands = nil
          self.approach_idx = 0
          self.approach_direct_issued = false
          self.approach_fallback = false
          self.follow_sub = nil
          trace("init target unreachable -> approach legion=" .. tostring(self.legion_id)
            .. " leader=" .. tostring(leader.mf_cqi) .. " total=" .. tostring(total))
        elseif total == 1 then
          self.phase = "direct"
          trace("init reachable single -> direct attack legion=" .. tostring(self.legion_id))
        else
          reset_round_positioning(self, tx, ty)
          self.phase = "stage_position"
          trace("init reachable multi -> fan staging legion=" .. tostring(self.legion_id)
            .. " total=" .. tostring(total) .. " leader=" .. tostring(leader.pos_x) .. "," .. tostring(leader.pos_y)
            .. " target=" .. tostring(tx) .. "," .. tostring(ty))
        end
      end

      -- 单人军团已在攻击范围：主帅直接发起进攻
      if self.phase == "direct" then
        if self.tried_attackers[leader.mf_cqi] or leader.ap <= 0 then
          trace("direct attack skip mf=" .. tostring(leader.mf_cqi) .. " legion=" .. tostring(self.legion_id))
          return nil
        end
        self.tried_attackers[leader.mf_cqi] = true
        self.attack_dispatched = true
        trace("direct attack legion=" .. tostring(self.legion_id) .. " kind=" .. tostring(self.target.kind)
          .. " id=" .. tostring(self.target.id) .. " mf=" .. tostring(leader.mf_cqi))
        return new_attack_step(leader.mf_cqi, self.target, {
          legion_id = self.legion_id,
          clear_legion_id = self.clear_legion_id,
        })
      end

      -- 分支 A：无法攻击到目标 -> 先移动主帅靠近，副队自动跟随
      if self.phase == "approach" then
        if not self.approach_leader_moved then
          if leader.ap > 0 then
            if not self.approach_fallback then
              if not self.approach_direct_issued then
                self.approach_direct_issued = true
                local gx, gy = resolve_approach_goal(leader, tx, ty)
                self.active_kind = "approach_leader"
                trace("approach engine path leader mf=" .. tostring(leader.mf_cqi)
                  .. " goal=" .. tostring(gx) .. "," .. tostring(gy)
                  .. " target=" .. tostring(tx) .. "," .. tostring(ty))
                return new_move_step(leader.mf_cqi, gx, gy, { legion_id = self.legion_id })
              end
            else
              if self.approach_cands == nil then
                self.approach_cands = build_reachable_move_candidates(
                  leader, tx, ty, leader.pos_x, leader.pos_y,
                  SUPPORT_RING_RADIUS, 0, nil, MAX_SPOT_TRIES + 1
                )
                self.approach_idx = 1
              else
                self.approach_idx = self.approach_idx + 1
              end
              local dest = self.approach_cands[self.approach_idx]
              if dest ~= nil then
                self.active_kind = "approach_leader"
                trace("approach fallback move leader mf=" .. tostring(leader.mf_cqi)
                  .. " to=" .. tostring(dest.x) .. "," .. tostring(dest.y)
                  .. " target=" .. tostring(tx) .. "," .. tostring(ty)
                  .. " idx=" .. tostring(self.approach_idx))
                return new_move_step(leader.mf_cqi, dest.x, dest.y, { legion_id = self.legion_id })
              end
              trace("approach leader candidates exhausted legion=" .. tostring(self.legion_id))
            end
          end
          self.active_kind = nil
          self.approach_leader_moved = true
          self.approach_cands = nil
          self.approach_idx = 0
          self.follow_sub = create_follow_task(self.legion_id)
        end
        local s = self.follow_sub ~= nil and self.follow_sub:next_step() or nil
        if s ~= nil then
          return s
        end
        trace("approach turn finished legion=" .. tostring(self.legion_id))
        return nil
      end

      -- 分支 B1：在攻击范围内 -> 副队围绕目标 R=3 扇形铺桩，主帅推进至正面阵前点
      if self.phase == "stage_position" then
        if total == 1 then
          self.phase = "stage_engage"
        else
          if self.active_mf ~= nil and is_manual_controlled(self.active_mf) then
            self.positioned[self.active_mf] = true
            self.active_mf = nil
            self.active_cands = nil
            self.cand_idx = 0
          end
          if self.active_mf ~= nil and self.active_cands ~= nil then
            if self.cand_idx < #self.active_cands then
              self.cand_idx = self.cand_idx + 1
              local pt = self.active_cands[self.cand_idx]
              return new_move_step(self.active_mf, pt.x, pt.y, { legion_id = self.legion_id })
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
                if m.ap > 0 and not is_manual_controlled(m.mf_cqi) then
                  local cands = build_reachable_move_candidates(
                    m, tx, ty,
                    leader.pos_x, leader.pos_y,
                    SUPPORT_RING_RADIUS, escort_slot, occupied, 5
                  )
                  if #cands > 0 then
                    self.active_mf = m.mf_cqi
                    self.active_cands = cands
                    self.cand_idx = 1
                    occupied[cands[1].key] = true
                    trace("fan stage escort mf=" .. tostring(m.mf_cqi)
                      .. " to=" .. tostring(cands[1].x) .. "," .. tostring(cands[1].y)
                      .. " slot=" .. tostring(escort_slot) .. " cands=" .. tostring(#cands))
                    return new_move_step(m.mf_cqi, cands[1].x, cands[1].y, { legion_id = self.legion_id })
                  end
                end
                self.positioned[m.mf_cqi] = true
              end
            end
          end

          -- 主帅不参与扇形铺桩，留在原地等待所有副队到位后最后一个执行合击
          self.phase = "stage_engage"
        end
      end

      -- 分支 B2：副队铺桩顺序完成后主帅最后发起合击（不要求副队全部进入支援圈）+ 敌逃直追
      if self.phase == "stage_engage" then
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
          if self.tried_attackers[leader.mf_cqi] or leader.ap <= 0 then
            if not self.attacked_in_round then
              notify_status("orders_waiting_allies")
            end
            trace("stage_engage leader cannot attack yet mf=" .. tostring(leader.mf_cqi)
              .. " ap=" .. tostring(leader.ap) .. " legion=" .. tostring(self.legion_id))
            return nil
          end

          self.tried_attackers[leader.mf_cqi] = true
          self.attack_dispatched = true
          trace("stage_engage leader final attack legion=" .. tostring(self.legion_id) .. " mf=" .. tostring(leader.mf_cqi)
            .. " kind=" .. tostring(self.target.kind) .. " id=" .. tostring(self.target.id))
          return new_attack_step(leader.mf_cqi, self.target, {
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

-- ---------------- 上层指令层：驻守 / 攻占行省规划（组合基础 Task） ----------------

-- 统一目标选择器：同一行省内已开战敌城 + 已开战敌军，按距主帅 logical 坐标由近到远
local MAX_CONQUER_CHAIN_STEPS = 8

local function candidate_kind_rank(kind)
  if kind == "force" then
    return 1
  end
  return 2
end

local function candidate_before(a, b)
  local da = a.dist_sq or BIG_DISTANCE
  local db = b.dist_sq or BIG_DISTANCE
  if da ~= db then
    return da < db
  end
  local ra = candidate_kind_rank(a.kind)
  local rb = candidate_kind_rank(b.kind)
  if ra ~= rb then
    return ra < rb
  end
  local sa = tostring(a.sort_id or "")
  local sb = tostring(b.sort_id or "")
  return sa < sb
end

local function collect_enemy_region_candidates(province_key, ax, ay)
  local candidates = {}
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil or type(province_key) ~= "string" or province_key == "" then
    return candidates
  end
  local war_list = safe_call(player_faction, "factions_at_war_with")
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
      local target = { kind = "region", id = rkey }
      local check = inspect_target(target)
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
  return candidates
end

local function collect_enemy_force_candidates(province_key, ax, ay, opts)
  local candidates = {}
  opts = type(opts) == "table" and opts or {}
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil or type(province_key) ~= "string" or province_key == "" then
    return candidates
  end
  local visible_only = opts.visible_only ~= false
  local skip_in_settlement = opts.skip_in_settlement ~= false
  local war_list = safe_call(player_faction, "factions_at_war_with")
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
      if region == nil or safe_call(region, "province_name") ~= province_key then
        return
      end
      -- 驻城军不作出兵 force 候选，交由对应敌城 region 目标处理
      if skip_in_settlement and safe_call(gen, "in_settlement") == true then
        return
      end
      if visible_only then
        local ok_vis, visible = pcall(function()
          return gen:is_visible_to_faction(player_key)
        end)
        if not ok_vis or visible ~= true then
          return
        end
      end
      local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
      if mf_cqi == nil then
        return
      end
      local char_cqi = char_cqi_of(gen)
      if char_cqi == nil then
        return
      end
      local target = { kind = "force", id = mf_cqi, char_cqi = char_cqi }
      local check = inspect_target(target)
      if not check.ok then
        -- 非可见扫描（仅用于探测隐匿敌军）允许 inspect 的 invisible 判定
        if visible_only or check.reason ~= "invisible" then
          return
        end
      end
      local gx, gy = logical_pos(gen)
      candidates[#candidates + 1] = {
        kind = "force",
        id = mf_cqi,
        char_cqi = char_cqi,
        target = target,
        dist_sq = distance_or_big(ax, ay, gx, gy),
        sort_id = tostring(mf_cqi),
        mf = mf,
        gen = gen,
      }
    end)
  end)
  return candidates
end

local function collect_province_targets(province_key, ax, ay, kinds, opts)
  local candidates = {}
  opts = type(opts) == "table" and opts or {}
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
  if want_region then
    local regions = collect_enemy_region_candidates(province_key, ax, ay)
    for i = 1, #regions do
      candidates[#candidates + 1] = regions[i]
    end
  end
  if want_force then
    local forces = collect_enemy_force_candidates(province_key, ax, ay, {
      visible_only = opts.visible_only,
      skip_in_settlement = opts.skip_in_settlement,
    })
    for i = 1, #forces do
      candidates[#candidates + 1] = forces[i]
    end
  end
  table.sort(candidates, candidate_before)
  return candidates
end

-- 兼容薄包装：仅返回最近敌军 / 最近敌城键
local function find_province_enemy(province_key, lx, ly)
  local candidates = collect_province_targets(province_key, lx, ly, { "force" }, {
    visible_only = true,
    skip_in_settlement = true,
  })
  return candidates[1]
end

local function find_nearest_enemy_region_in_province(province_key, ax, ay)
  local candidates = collect_province_targets(province_key, ax, ay, { "region" }, {})
  local first = candidates[1]
  return first ~= nil and first.id or nil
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

  local lx, ly = get_leader_logical_pos(leader)
  local candidates = collect_province_targets(province_key, lx, ly, { "force", "region" }, {
    visible_only = true,
    skip_in_settlement = true,
  })
  local nearest = candidates[1]
  if nearest ~= nil then
    if nearest.kind == "force" then
      local legion_score = score_legion(legion)
      local enemy_score = score_force_info({ mf = nearest.mf, gen = nearest.gen })
      log("garrison legion=" .. tostring(legion_id) .. " prov=" .. tostring(province_key)
        .. " enemy=" .. tostring(nearest.id) .. " score=" .. tostring(legion_score)
        .. " vs " .. tostring(enemy_score))
      if enemy_score > 0 and legion_score < enemy_score * AUTO_SCORE_AVOID_RATIO then
        notify_status("orders_garrison_avoid")
        log("garrison avoid enemy=" .. tostring(nearest.id))
      else
        return create_combat_task(legion_id, nearest.target, {}), "ok_garrison_attack"
      end
    else
      log("garrison legion=" .. tostring(legion_id) .. " prov=" .. tostring(province_key)
        .. " target_region=" .. tostring(nearest.id))
      return create_combat_task(legion_id, { kind = "region", id = nearest.id }, {}), "ok_garrison_attack"
    end
  end

  if leader.province_key == province_key then
    if has_pending_follow_changes(legion_id) then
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
  local lx, ly = get_leader_logical_pos(leader)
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

  local function finish_conquer_done(reason)
    log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
      .. " done reason=" .. tostring(reason))
    clear_legion_directive_if_needed(legion_id)
    notify_status("orders_conquer_done")
    if has_pending_follow_changes(legion_id) then
      return create_follow_task(legion_id), "ok_conquer_done_regroup"
    end
    return nil, "ok_conquer_done"
  end

  for _ = 1, MAX_CONQUER_CHAIN_STEPS do
    if visited[current] then
      break
    end
    visited[current] = true

    local visible = collect_province_targets(current, lx, ly, { "force", "region" }, {
      visible_only = true,
      skip_in_settlement = true,
    })
    if #visible > 0 then
      local cand = visible[1]
      log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
        .. " target=" .. tostring(cand.kind) .. ":" .. tostring(cand.id)
        .. " leader_pos=" .. tostring(lx) .. "," .. tostring(ly))
      return create_combat_task(legion_id, cand.target, {}), "ok_conquer"
    end

    local hidden = collect_province_targets(current, lx, ly, { "force" }, {
      visible_only = false,
      skip_in_settlement = true,
    })
    if #hidden > 0 then
      log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
        .. " hidden_enemy=" .. tostring(hidden[1].id) .. "; hold")
      notify_status("orders_conquer_hold")
      if has_pending_follow_changes(legion_id) then
        return create_follow_task(legion_id), "ok_conquer_hold"
      end
      return nil, "ok_conquer_hold"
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
    for npk in pairs(candidate_provs) do
      if npk ~= current and not chain_seen[npk] and not visited[npk] then
        local next_cands = collect_province_targets(npk, lx, ly, { "force", "region" }, {
          visible_only = true,
          skip_in_settlement = true,
        })
        if #next_cands > 0 then
          local d = next_cands[1].dist_sq or BIG_DISTANCE
          if best_pk == nil or d < best_dist or (d == best_dist and tostring(npk) < tostring(best_pk)) then
            best_pk = npk
            best_dist = d
          end
        end
      end
    end
    if best_pk == nil then
      return finish_conquer_done("no_next_province")
    end
    if not chain_seen[current] then
      chain[#chain + 1] = current
      chain_seen[current] = true
    end
    log("conquer legion=" .. tostring(legion_id) .. " prov=" .. tostring(current)
      .. " cleared -> next=" .. tostring(best_pk) .. " dist=" .. tostring(best_dist))
    state.set_legion_directive(legion_id, {
      mode = "conquer",
      province_key = best_pk,
      chain_provinces = chain,
    })
    notify_status("orders_conquer_next")
    current = best_pk
  end

  return finish_conquer_done("step_limit")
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
  clear_manual_controlled_for_legion(legion)
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, { mode = "none" })
  if not ok then
    return false, "err_set_directive"
  end
  if has_pending_follow_changes(id) then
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
  local legion = id ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  clear_manual_controlled_for_legion(legion)
  M.cancel_legion(id)
  log("order_garrison legion=" .. tostring(id) .. " prov=" .. tostring(province_key))
  local ok = state.set_legion_directive(id, { mode = "garrison", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  local task = plan_garrison_task(id, province_key)
  log("order_garrison task=" .. tostring(task ~= nil))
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
  clear_manual_controlled_for_legion(legion)
  if normalized.kind == "force" and normalized.char_cqi == nil then
    local pre = get_force_info(normalized.id)
    if pre ~= nil then
      normalized.char_cqi = pre.char_cqi
    end
  end
  log("order_attack legion=" .. tostring(id) .. " kind=" .. tostring(normalized.kind)
    .. " id=" .. tostring(normalized.id) .. " char=" .. tostring(normalized.char_cqi))
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, {
    mode = "attack",
    target_kind = normalized.kind,
    target_id = normalized.id,
    target_char_cqi = normalized.char_cqi,
  })
  if not ok then
    return false, "err_set_directive"
  end
  local check = inspect_target(normalized)
  if not check.ok then
    log("order_attack target invalid reason=" .. tostring(check.reason))
    if check.clear then
      clear_legion_directive_if_needed(id)
    end
    notify_status("orders_target_" .. tostring(check.reason))
    return true, "ok_attack_cleared"
  end
  if legion.leader_mf_cqi == nil or get_force_info(legion.leader_mf_cqi) == nil then
    log("order_attack pending no leader")
    return true, "ok_attack_pending"
  end
  submit_task(create_combat_task(id, normalized, { clear_legion_id = id, clear_on_finish = true }))
  start_scheduler()
  return true, "ok_attack"
end

function M.order_conquer_legion(legion_id, province_key)
  if state == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  local legion = id ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  clear_manual_controlled_for_legion(legion)
  log("order_conquer legion=" .. tostring(id) .. " prov=" .. tostring(province_key))
  M.cancel_legion(id)
  local ok = state.set_legion_directive(id, { mode = "conquer", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  local task, msg = plan_conquer_task(id, province_key)
  log("order_conquer task=" .. tostring(task ~= nil) .. " msg=" .. tostring(msg))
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
  if type(state.invalidate_force_cache) == "function" then
    pcall(state.invalidate_force_cache)
  end
  if type(state.reconcile) == "function" then
    pcall(state.reconcile)
  end
  local legion = state.get_legion(legion_id)
  if legion == nil or legion.leader_mf_cqi == nil then
    return false
  end

  local directive = legion.directive or { mode = "none" }
  local plan_handled = false
  local plan_notified = false
  if directive.mode == "attack" then
    -- 攻击敌军打完仗后：自动转回默认态「跟随主帅」
    clear_legion_directive_if_needed(legion_id)
  elseif directive.mode == "conquer" and type(directive.province_key) == "string" and directive.province_key ~= "" then
    -- 攻占战后复用统一规划：可直接转下一省 / 遇隐匿敌军待命 / 全清结束
    plan_handled = true
    local seq_before = status_seq
    local plan_task = plan_conquer_task(legion_id, directive.province_key)
    if plan_task ~= nil then
      submit_task(plan_task)
      start_scheduler()
    end
    -- 规划期间若已发出 orders_conquer_next/done/hold，不再用 orders_post_battle_follow 覆盖
    plan_notified = status_seq > seq_before
  end

  -- 战后统一收队：让本回合仍有 AP 的副队向主帅新位置扇形靠拢
  -- 攻占分支已由 plan_conquer_task 决定返回 follow/combat 任务，不再重复提交
  if not plan_handled and has_pending_follow_changes(legion_id) then
    submit_task(create_follow_task(legion_id))
    start_scheduler()
  end
  if not plan_notified then
    notify_status("orders_post_battle_follow")
  end
  return true
end

-- ---------------- 玩家回合开始：全军团持续指令 ----------------

function M.on_player_turn_start()
  if state == nil or type(state.get_ui_snapshot) ~= "function" then
    return 0
  end
  manual_controlled = {}
  scripted_move_guard = {}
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

    if PERSISTENT_DIRECTIVE_MODES[directive.mode] and type(directive.province_key) == "string" and directive.province_key ~= "" then
      -- 持久性指令：每回合重新评估并续派任务
      local task
      if directive.mode == "garrison" then
        task = plan_garrison_task(legion.id, directive.province_key)
      else
        task = plan_conquer_task(legion.id, directive.province_key)
      end
      trace("turn_start persistent legion=" .. tostring(legion.id) .. " mode=" .. tostring(directive.mode)
        .. " prov=" .. tostring(directive.province_key) .. " planned=" .. tostring(task ~= nil))
      if task ~= nil then
        submit_task(task)
        actions = actions + 1
      end
    elseif ONE_SHOT_DIRECTIVE_MODES[directive.mode] then
      -- 单次指令：仅在尚未成功发起攻击（如仍在远距接近/本回合无 AP）时跨回合继续；攻击被接受后由任务 on_finish 自动清除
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
          if legion.leader_mf_cqi ~= nil and get_force_info(legion.leader_mf_cqi) ~= nil then
            submit_task(create_combat_task(legion.id, target, { clear_legion_id = legion.id, clear_on_finish = true }))
            actions = actions + 1
            trace("turn_start continue one-shot attack legion=" .. tostring(legion.id)
              .. " target=" .. tostring(target.kind) .. ":" .. tostring(target.id))
          end
        elseif check.clear then
          clear_reason = tostring(check.reason)
        else
          notify_status("orders_target_" .. tostring(check.reason))
        end
      end
      if clear_reason ~= nil then
        clear_legion_directive_if_needed(legion.id)
        notify_status("orders_target_" .. clear_reason)
        trace("turn_start clear attack legion=" .. tostring(legion.id) .. " reason=" .. clear_reason)
      end
    else
      -- 默认态（none）：副队每回合自动跟随靠拢主帅并同步姿态
      if has_pending_follow_changes(legion.id) then
        submit_task(create_follow_task(legion.id))
        actions = actions + 1
      end
    end
  end

  trace("turn_start actions=" .. tostring(actions) .. " legions=" .. tostring(#legions))
  start_scheduler()
  return actions
end

-- ---------------- 1 跳行省静态邻接图缓存与 UI 目标查询 ----------------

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
  local hops = nil
  if anchor_mf_cqi ~= nil then
    hops = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
    if hops == nil then
      -- 指定锚点但无法解析（无主帅/无行省/图不可用）时返回空表，避免退化为全图目标
      return result
    end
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
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return result
  end
  local hops, ax, ay = get_nearby_provinces_map(anchor_mf_cqi, NEARBY_PROVINCE_HOPS)
  if anchor_mf_cqi ~= nil and hops == nil then
    -- 指定锚点但无法解析时返回空表，避免退化为全图目标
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
  if anchor_mf_cqi ~= nil and hops == nil then
    -- 指定锚点但无法解析时返回空表，避免退化为全图目标
    return result
  end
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

-- ---------------- 手动移动主帅后副队自动跟随 ----------------

local function legion_task_kinds(legion_id)
  local current_kind = nil
  if current_task ~= nil and current_task.legion_id == legion_id then
    current_kind = current_task.kind
  end
  local queued = {}
  for i = 1, #task_queue do
    if task_queue[i].legion_id == legion_id then
      queued[#queued + 1] = task_queue[i].kind
    end
  end
  return current_kind, queued
end

local function cancel_follow_tasks_for_legion(legion_id)
  local changed = false
  if current_task ~= nil and current_task.legion_id == legion_id and current_task.kind == "follow" then
    current_task = nil
    if in_flight ~= nil then
      local step = in_flight
      in_flight = nil
      step._finished = true
      cleanup_step(step)
    end
    changed = true
    if busy then
      schedule_advance(SKIP_DELAY_MS)
    end
  end
  for i = #task_queue, 1, -1 do
    if task_queue[i].legion_id == legion_id and task_queue[i].kind == "follow" then
      table.remove(task_queue, i)
      changed = true
    end
  end
  return changed
end

local function on_leader_finished_moving(context)
  if state == nil or context == nil then
    return
  end
  local ok_char, char = pcall(function()
    return context:character()
  end)
  if not ok_char or char == nil then
    return
  end
  local mf = safe_call(char, "military_force")
  if mf == nil then
    return
  end
  local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
  if mf_cqi == nil then
    return
  end
  if scripted_move_guard[mf_cqi] ~= nil then
    if in_flight ~= nil and in_flight.mf_cqi == mf_cqi and scripted_move_guard[mf_cqi] == in_flight.token then
      trace("ignore finished moving for in-flight scripted mf=" .. tostring(mf_cqi))
      return
    end
    scripted_move_guard[mf_cqi] = nil
    trace("character finished moving is scripted mf=" .. tostring(mf_cqi))
    return
  end
  local ok_id, lid = pcall(function()
    return state.get_legion_by_mf(mf_cqi)
  end)
  if not ok_id or lid == nil then
    return
  end
  local info = get_force_info(mf_cqi)
  if info == nil or info.faction_key ~= get_player_key() then
    return
  end
  local ok_leg, legion = pcall(function()
    return state.get_legion(lid)
  end)
  if not ok_leg or legion == nil then
    return
  end
  -- 玩家手动操作（非脚本移动）：本回合跳过模组对该将领的操纵
  mark_manual_controlled(mf_cqi)
  local current_kind, queued_kinds = legion_task_kinds(legion.id)
  local has_non_follow = current_kind ~= nil and current_kind ~= "follow"
  if not has_non_follow then
    for i = 1, #queued_kinds do
      if queued_kinds[i] ~= "follow" then
        has_non_follow = true
        break
      end
    end
  end

  if mf_cqi ~= legion.leader_mf_cqi then
    trace("manual character mf=" .. tostring(mf_cqi) .. " marked skip this turn legion=" .. tostring(legion.id))
    if not has_non_follow and (current_kind == "follow" or #queued_kinds > 0) then
      cancel_follow_tasks_for_legion(legion.id)
      if has_pending_follow_changes(legion.id) then
        submit_task(create_follow_task(legion.id))
        start_scheduler()
      end
    end
    return
  end

  -- 主帅手动移动：若正在执行作战/回防等任务则取消本回合模组操纵（指令保留），随后让副队跟随新位置
  if has_non_follow then
    trace("manual leader move cancels non-follow task legion=" .. tostring(legion.id))
    M.cancel_legion(legion.id)
  elseif current_kind == "follow" or #queued_kinds > 0 then
    cancel_follow_tasks_for_legion(legion.id)
  end
  if not has_pending_follow_changes(legion.id) then
    trace("leader move event no escort follow needed legion=" .. tostring(legion.id))
    return
  end
  trace("leader move event -> escort follow legion=" .. tostring(legion.id) .. " leader_mf=" .. tostring(mf_cqi))
  submit_task(create_follow_task(legion.id))
  start_scheduler()
end

local function on_leader_adopts_stance(context)
  if state == nil or context == nil then
    return
  end
  local ok_mf, mf = pcall(function()
    return context:military_force()
  end)
  if not ok_mf or mf == nil then
    return
  end
  local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
  if mf_cqi == nil then
    return
  end
  if scripted_move_guard[mf_cqi] then
    return
  end
  local ok_id, lid = pcall(function()
    return state.get_legion_by_mf(mf_cqi)
  end)
  if not ok_id or lid == nil then
    return
  end
  local ok_leg, legion = pcall(function()
    return state.get_legion(lid)
  end)
  if not ok_leg or legion == nil or legion.leader_mf_cqi ~= mf_cqi then
    return
  end
  local info = get_force_info(mf_cqi)
  if info == nil or info.faction_key ~= get_player_key() then
    return
  end
  local changed = sync_legion_follow_stance(legion, info, nil, "leader_event")
  trace("stance leader event legion=" .. tostring(lid) .. " stance=" .. tostring(info.stance)
    .. " changed=" .. tostring(changed))
  if state ~= nil and type(state.notify_state_changed) == "function" then
    pcall(state.notify_state_changed)
  end
end

local function arm_stance_listener()
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  pcall(function()
    core:remove_listener(LEADER_STANCE_LISTENER)
  end)
  pcall(function()
    core:add_listener(
      LEADER_STANCE_LISTENER,
      "ForceAdoptsStance",
      function(context)
        return context ~= nil
      end,
      function(context)
        local ok, err = pcall(on_leader_adopts_stance, context)
        if not ok then
          log("stance listener error: " .. tostring(err))
        end
      end,
      true
    )
  end)
end

local function arm_leader_move_listener()
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  pcall(function()
    core:remove_listener(LEADER_MOVE_LISTENER)
  end)
  pcall(function()
    core:add_listener(
      LEADER_MOVE_LISTENER,
      "CharacterFinishedMovingEvent",
      function(context)
        return context ~= nil
      end,
      function(context)
        local ok, err = pcall(on_leader_finished_moving, context)
        if not ok then
          log("leader move listener error: " .. tostring(err))
        end
      end,
      true
    )
  end)
end

-- ---------------- 生命周期 ----------------

function M.set_env(new_env)
  env = new_env or {}
  cached_prov_graph = nil
  unit_tier_cache = {}
  manual_controlled = {}
  scripted_move_guard = {}
end

function M.init(state_module, on_status_cb)
  cancel_queue_internal()
  disarm_post_battle_listener()
  cached_prov_graph = nil
  unit_tier_cache = {}
  manual_controlled = {}
  scripted_move_guard = {}
  arm_leader_move_listener()
  arm_stance_listener()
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
