-- 军团管理 指令执行引擎（纯军团指令：默认跟随 / 驻守行省 / 攻击敌军 / 攻占行省）
-- 职责：
--   1. 两级调度器：顶层按军团隔离的 Task 状态机队列 + 底层单飞 Step 执行器（400ms 起动探针 + 8s 移动兜底）；
--   2. 战术协同：远距向心推进、接敌区 R=3 扇形分位铺桩（遇阻自动换侧翼点）、5 格支援圈过半判定、主帅压轴主攻（无 AP 按战力轮换）与敌逃直追；
--   3. 战后收队：PendingBattle 记录接战军团，覆盖自动战斗（一次性 BattleCompleted）与手动战斗（first_tick 恢复），战后规划通过注入回调交给上层 legion_ops；
--   4. 仅暴露执行类接口：execute_follow / execute_combat / execute_defend / execute_attack / prepare_legion / begin_turn / cancel_* / is_busy / inspect_target / has_pending_follow_changes / take_post_battle_legion；
--      目标选取、每回合规划、指令校验、写入 state 与目标查询由上层 legion_ops.lua 负责。
-- WH3 硬约束：不使用 string.find；不使用 math.huge；事件回调不按 table 判定 context；cco 直接判 ~= nil。

local M = {}

-- 调试日志开关：关键节点同时写 legion_manager_orders.log 便于实机排查
local DEBUG_LOG = false

local env = {}
local state = nil
local on_status = nil
local on_post_battle_handler = nil

-- 每军团执行通道（deque：队首 P1 指令任务，队尾 P0 常驻后台跟随任务）
local lanes = {}
local primary_active = false
local step_seq = 0

-- 运行期临时监听（守卫/战后一次性监听）；M.init 另常驻 LEADER_MOVE / LEADER_STANCE 两个监听
local guards = {}
local post_battle_armed = false

-- 静态行省邻接图缓存（由上层 legion_ops 维护）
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
-- 脚本移动保护：halt 后角色仍在记录停止点距离平方 <= 1（1 格内）才认作同一移动的滞后结束事件
local SCRIPTED_END_POS_EPS = 1.0
local FOLLOW_RING_RADIUS = 2
local FOLLOW_STOP_SQ = 3 * 3
local SUPPORT_RING_RADIUS = 3
local ENGAGE_RADIUS_SQ = 5 * 5
local RETREAT_DETECT_SQ = 2 * 2
local MAX_CHASE_ROUNDS = 3
local MAX_SPOT_TRIES = 2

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
-- next_step 返回第二值 WAIT_TURN 表示本回合无法行动（无 AP/手动控制等），任务保留在队列等待下回合
local WAIT_TURN = "wait"

-- 敌军目标失效原因：出现这些 reason 时说明目标已不可攻击
local TARGET_FAILED_REASONS = {
  gone = true,
  changed = true,
  friendly = true,
  peace = true,
  invisible = true,
  cleared = true,
  bad_target = true,
  invalid = true,
}

-- 自动分估算（下层只读能力）：兵种阶位权重 / 兵种经验加成 / 领主与英雄等级分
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

-- 玩家手动操作标记：本回合跳过对该将领的模组操纵
local manual_controlled = {}
-- 脚本移动保护：mf_cqi -> { token = step.token, end_x = 停止点x, end_y = 停止点y }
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

local function set_scripted_move_guard(mf_cqi, token)
  local mf = to_int(mf_cqi)
  if mf == nil or token == nil then
    return
  end
  scripted_move_guard[mf] = { token = token }
end

local function clear_scripted_guard(mf_cqi, token, delay_ms)
  local mf = to_int(mf_cqi)
  if mf == nil then
    return
  end
  local function do_clear()
    if token ~= nil then
      local guard = scripted_move_guard[mf]
      if guard ~= nil and guard.token == token then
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

-- 记录脚本移动结束时的停止点：用于识别 finish_step 之后滞后的 CharacterFinishedMovingEvent
local function record_scripted_move_end(step)
  if step == nil then
    return
  end
  local mf = to_int(step.mf_cqi)
  if mf == nil or step.token == nil then
    return
  end
  local guard = scripted_move_guard[mf]
  if guard == nil or guard.token ~= step.token then
    return
  end
  local info = get_force_info(mf)
  if info ~= nil and info.has_pos then
    guard.end_x = info.pos_x
    guard.end_y = info.pos_y
  end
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
  if safe_call(region, "is_null_interface") == true then
    return { ok = false, reason = "gone", clear = true }
  end
  if safe_call(region, "is_abandoned") == true then
    return { ok = false, reason = "gone", clear = true }
  end
  local settlement = safe_call(region, "settlement")
  if settlement == nil or safe_call(settlement, "is_null_interface") == true then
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

-- ---------------- 自动分估算（下层只读能力，供上层选目标/避战决策） ----------------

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

-- 地理/寻路上是否有可能到达（不受本回合行动力限制，原版 model 接口）
local function can_ever_reach_position(info, x, y)
  if info == nil or info.gen == nil or x == nil or y == nil then
    return nil
  end
  local cm = env.cm
  local model = cm ~= nil and safe_call(cm, "model") or nil
  if model == nil then
    return nil
  end
  local ok, can = pcall(function()
    return model:character_can_ever_reach_position(info.gen, x, y)
  end)
  if ok and type(can) == "boolean" then
    return can
  end
  return nil
end

-- 移动可达性分类：
--   "now"   本回合行动力可直接到达；
--   "later" 地理可达但本回合行动力不足（直接 move_to 交引擎沿真实路径推进，走到行动力尽头）；
--   "never" 地理不可达；
--   nil     AP 为 0 或接口不可用，交由调用方兜底。
local function classify_position(info, x, y)
  if info == nil or info.gen == nil or x == nil or y == nil or info.ap <= 0 then
    return nil
  end
  local now = can_char_reach_position(info, x, y)
  if now == true then
    return "now"
  end
  local ever = can_ever_reach_position(info, x, y)
  if ever == true then
    return "later"
  end
  if ever == false then
    return "never"
  end
  return nil
end

-- 沿锚点 (tx,ty) 到角色连线的反方向，从 min_r 向外搜索角色可达（本回合或地理可达）的最近点（最多 6 个回退候选，半径有上限）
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
      local cls = classify_position(info, px, py)
      if cls ~= "never" then
        out[#out + 1] = { x = px, y = py, key = k }
        if #out >= 6 then
          break
        end
      end
    end
  end
  if #out == 0 then
    local steps = build_step_candidates(sx, sy, tx, ty, { 10, 6, 3 })
    for i = 1, #steps do
      if classify_position(info, steps[i].x, steps[i].y) ~= "never" then
        out[#out + 1] = steps[i]
      end
    end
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
        local cls = classify_position(info, px, py)
        if cls == nil then
          -- 可达性接口不可用：不做采样，交由上层兜底
          return nil
        end
        if cls ~= "never" then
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

-- 统一的「向锚点移动」候选点规划（跟随/防守/扇形铺开/靠近共用）：
-- 1) 地理可达但本回合 AP 不足（"later"）-> 直接返回目标点，由 cm:move_to 交给引擎沿真实路径推进，本回合走到行动力尽头；
-- 2) 本回合可直接到达（"now"）-> 直达目标（环位场景优先所有本回合可直达的环点）；
-- 3) 地理不可达（"never"）-> 以目标为圆心有界圆扩展找周边可站立的可达点，再走直线回退；
-- 4) 可达性接口不可用（nil）-> 保持旧兜底，把目标点交给引擎路径规划。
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
    local now_pts = {}
    local later_pts = {}
    local unknown_count = 0
    for i = 1, #ring do
      local pt = ring[i]
      local cls = classify_position(info, pt.x, pt.y)
      if cls == "now" then
        now_pts[#now_pts + 1] = pt
      elseif cls == "later" then
        later_pts[#later_pts + 1] = pt
      elseif cls == nil then
        unknown_count = unknown_count + 1
      end
    end
    -- 1) 本回合可直接到达的环点优先
    for i = 1, #now_pts do
      append(now_pts[i].x, now_pts[i].y)
    end
    -- 2) 没有本回合直达环点时，可达但 AP 不足的环点直接交引擎按真实路径推进
    if #now_pts == 0 then
      for i = 1, #later_pts do
        append(later_pts[i].x, later_pts[i].y)
      end
    end
    -- 3) 环点全部地理不可达（或接口不可用）：有界圆扩展 + 直线回退兜底
    if #now_pts == 0 and #later_pts == 0 then
      if unknown_count == 0 then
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
      local fallback = build_nearest_reachable_candidates(info, tx, ty, ring_radius)
      for i = 1, #fallback do
        append(fallback[i].x, fallback[i].y)
      end
      if unknown_count > 0 then
        for i = 1, #ring do
          append(ring[i].x, ring[i].y)
        end
      end
    end
    return out
  end

  -- 单点目标 A
  local cls = classify_position(info, tx, ty)
  if cls == "now" then
    append(tx, ty)
    local fallback = build_nearest_reachable_candidates(info, tx, ty, 3)
    for i = 1, #fallback do
      append(fallback[i].x, fallback[i].y)
    end
    return out
  end
  if cls == "later" then
    -- 地理可达但本回合行动力不足：直接交给引擎寻路
    append(tx, ty)
    return out
  end
  if cls == "never" then
    local expand = find_circle_expand_point(info, tx, ty, 1, budget)
    if expand ~= nil then
      append(expand.x, expand.y)
    end
    local fallback = build_nearest_reachable_candidates(info, tx, ty, 3)
    for i = 1, #fallback do
      append(fallback[i].x, fallback[i].y)
    end
    return out
  end
  -- 可达性接口不可用：不做采样，直接交给引擎
  append(tx, ty)
  return out
end

-- ---------------- 每军团执行通道：deque（队首 P1 / 队尾 P0）+ 并发 Step Runner ----------------

local create_follow_task
local dispatch_lane
local schedule_lane
local refresh_primary_state
local request_follow
local ensure_lane
local abort_lane_step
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

schedule_lane = function(legion_id, delay)
  local cm = env.cm
  local function advance()
    dispatch_lane(legion_id)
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
  if not primary_active then
    return
  end
  trace("guard triggered event=" .. tostring(def.event) .. " battle=" .. tostring(def.is_battle == true))
  if not def.is_battle then
    cancel_queue_internal(def.status)
    return
  end
  -- 战后熔断只作用于接战军团：优先在途 combat 任务所在 lane，其次任一在途 lane，最后任意含 P1 的 lane
  local engaged_legion_id = nil
  for lid, lane in pairs(lanes) do
    local step = lane.in_flight
    if step ~= nil and step._task ~= nil and step._task.kind == "combat" then
      engaged_legion_id = lid
      break
    end
  end
  if engaged_legion_id == nil then
    for lid, lane in pairs(lanes) do
      local step = lane.in_flight
      -- 仅接受真正 P1 任务的在途 step；P0 跟随在途不算接战军团
      if step ~= nil and step._task ~= nil and step._task ~= lane.follow_task then
        engaged_legion_id = lid
        break
      end
    end
  end
  if engaged_legion_id == nil then
    for lid, lane in pairs(lanes) do
      for i = 1, #lane.tasks do
        if lane.tasks[i] ~= lane.follow_task then
          engaged_legion_id = lid
          break
        end
      end
      if engaged_legion_id ~= nil then
        break
      end
    end
  end
  if engaged_legion_id == nil then
    trace("guard battle no engaged legion; fallback cancel all")
    cancel_queue_internal(def.status)
    return
  end
  local lane = lanes[engaged_legion_id]
  local removed = 0
  local aborted = false
  if lane ~= nil then
    for i = #lane.tasks, 1, -1 do
      if lane.tasks[i] ~= lane.follow_task then
        table.remove(lane.tasks, i)
        removed = removed + 1
      end
    end
    aborted = abort_lane_step(lane)
    lane.follow_idle = true
    if type(lane.follow_task.reset) == "function" then
      lane.follow_task:reset()
    end
  end
  trace("guard battle scoped legion=" .. tostring(engaged_legion_id)
    .. " removed_p1=" .. tostring(removed) .. " aborted_step=" .. tostring(aborted))
  refresh_primary_state(false)
  notify_status(def.status)
  if state ~= nil and type(state.set_post_battle_legion) == "function" then
    pcall(state.set_post_battle_legion, engaged_legion_id)
  end
  arm_post_battle_listener()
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

local function run_post_battle_handler()
  if type(on_post_battle_handler) ~= "function" then
    return
  end
  local ok, err = pcall(on_post_battle_handler)
  if not ok then
    log("post battle handler failed: " .. tostring(err))
  end
end

arm_post_battle_listener = function()
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  disarm_post_battle_listener()
  local ok, listener = pcall(function()
    return core:add_listener(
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
              run_post_battle_handler()
            end, 0.5, POST_BATTLE_CB_NAME)
          end)
          if ok_cb then
            return
          end
        end
        run_post_battle_handler()
      end,
      false
    )
  end)
  if ok and listener ~= nil and listener ~= false then
    post_battle_armed = true
  else
    log("arm post battle listener failed: " .. tostring(listener))
  end
end

local function lane_has_task(lane, task)
  if lane == nil or task == nil then
    return false
  end
  for i = 1, #lane.tasks do
    if lane.tasks[i] == task then
      return true
    end
  end
  return false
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
      record_scripted_move_end(step)
      clear_scripted_guard(step.mf_cqi, step.token, 600)
    else
      clear_scripted_guard(step.mf_cqi, step.token, 0)
    end
  end
  cleanup_step(step)
  local lane = step.legion_id ~= nil and lanes[step.legion_id] or nil
  if lane ~= nil and lane.in_flight == step then
    lane.in_flight = nil
  end
  local owner_task = step._task
  if lane ~= nil and owner_task ~= nil and lane_has_task(lane, owner_task)
    and type(owner_task.on_step_done) == "function" then
    local ok, err = pcall(owner_task.on_step_done, owner_task, step, reason)
    if not ok then
      log("task on_step_done failed: " .. tostring(err))
    end
  end
  if lane ~= nil then
    local delay = SKIP_DELAY_MS
    if reason == "halt" or reason == "timeout" then
      delay = NEXT_STEP_DELAY_MS
    end
    schedule_lane(step.legion_id, delay)
  end
end

local function arm_timeout(step)
  if step == nil or step._finished then
    return false
  end
  local cm = env.cm
  if cm == nil or type(cm.real_callback) ~= "function" then
    finish_step(step, "timeout")
    return false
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
    return false
  end
  return not step._finished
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
  if step == nil or step._finished then
    return
  end
  local cm = env.cm
  if cm == nil or step.char_cqi == nil then
    finish_step(step, "timeout")
    return
  end
  step._process = MOVE_PROCESS_PREFIX .. step.token
  arm_start_probe(step)
  -- arm_timeout 可能在缺少 real_callback / 回调失败时同步结束 step，结束则不再注册新监听
  if not arm_timeout(step) or step._finished then
    return
  end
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
  set_scripted_move_guard(step.mf_cqi, step.token)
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
  set_scripted_move_guard(step.mf_cqi, step.token)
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

-- ---------------- 每军团执行通道实现 ----------------

local function remove_lane_primary_tasks(lane)
  if lane == nil then
    return false
  end
  local removed = false
  for i = #lane.tasks, 1, -1 do
    if lane.tasks[i] ~= lane.follow_task then
      table.remove(lane.tasks, i)
      removed = true
    end
  end
  return removed
end

local function has_primary_tasks()
  for _, lane in pairs(lanes) do
    for i = 1, #lane.tasks do
      if lane.tasks[i] ~= lane.follow_task then
        return true
      end
    end
    local step = lane.in_flight
    if step ~= nil and step._task ~= nil and step._task ~= lane.follow_task then
      return true
    end
  end
  return false
end

refresh_primary_state = function(notify)
  local active = has_primary_tasks()
  if active and not primary_active then
    primary_active = true
    disarm_post_battle_listener()
    add_guard_listeners()
    notify_status("orders_started")
  elseif not active and primary_active then
    primary_active = false
    remove_guard_listeners()
    if notify ~= false then
      notify_status("orders_done")
    end
  end
  return active
end

abort_lane_step = function(lane)
  if lane == nil or lane.in_flight == nil then
    return false
  end
  local step = lane.in_flight
  lane.in_flight = nil
  step._finished = true
  if step.mf_cqi ~= nil then
    clear_scripted_guard(step.mf_cqi, step.token, 0)
  end
  cleanup_step(step)
  return true
end

ensure_lane = function(legion_id)
  local id = to_int(legion_id)
  if id == nil then
    return nil
  end
  local lane = lanes[id]
  if lane == nil then
    local follow = create_follow_task(id)
    lane = {
      legion_id = id,
      tasks = { follow }, -- deque：队尾常驻 P0 跟随，P1 指令插入队首
      follow_task = follow,
      follow_idle = true,
      in_flight = nil,
    }
    lanes[id] = lane
  end
  return lane
end

request_follow = function(legion_id)
  local lane = ensure_lane(legion_id)
  if lane == nil then
    return
  end
  local aborted_follow_step = false
  if lane.in_flight ~= nil and lane.in_flight._task == lane.follow_task then
    abort_lane_step(lane)
    aborted_follow_step = true
  end
  if type(lane.follow_task.reset) == "function" then
    lane.follow_task:reset()
  end
  lane.follow_idle = false
  trace("request_follow legion=" .. tostring(legion_id)
    .. " aborted_follow_step=" .. tostring(aborted_follow_step)
    .. " pending_primary=" .. tostring(#lane.tasks > 1))
  dispatch_lane(lane.legion_id)
end

-- 主帅被玩家手动移动：队列内所有非跟随任务转为等待，保留任务与指令直至下回合
local function wait_primary_for_manual_leader(legion_id)
  local id = to_int(legion_id)
  local lane = id ~= nil and lanes[id] or nil
  if lane == nil then
    trace("manual leader wait legion=" .. tostring(legion_id) .. " no lane")
    return false
  end
  local aborted_step = false
  if lane.in_flight ~= nil then
    aborted_step = abort_lane_step(lane)
  end
  local changed = false
  local waiting_tasks = 0
  for i = 1, #lane.tasks do
    local task = lane.tasks[i]
    if task ~= lane.follow_task then
      task.waiting = true
      changed = true
      waiting_tasks = waiting_tasks + 1
    end
  end
  if type(lane.follow_task.reset) == "function" then
    lane.follow_task:reset()
  end
  lane.follow_idle = true
  trace("manual leader wait legion=" .. tostring(legion_id)
    .. " aborted_step=" .. tostring(aborted_step)
    .. " waiting_p1=" .. tostring(waiting_tasks))
  return changed
end

local function remove_lane_task(lane, task)
  if lane == nil or task == nil then
    return nil
  end
  for i = 1, #lane.tasks do
    if lane.tasks[i] == task then
      return table.remove(lane.tasks, i)
    end
  end
  return nil
end

local function submit_primary_task(task)
  if task == nil then
    return
  end
  local lane = ensure_lane(task.legion_id)
  if lane == nil then
    return
  end
  -- 指令互斥：移除该军团旧 P1 任务（保留队尾 P0）
  local had_old_primary = remove_lane_primary_tasks(lane)
  if lane.in_flight ~= nil then
    local owner = lane.in_flight._task
    if had_old_primary or owner ~= lane.follow_task then
      abort_lane_step(lane)
      if owner == lane.follow_task then
        lane.follow_idle = true
        if type(lane.follow_task.reset) == "function" then
          lane.follow_task:reset()
        end
      end
    elseif owner == lane.follow_task then
      -- 主任务抢占在途后台跟随
      abort_lane_step(lane)
      lane.follow_idle = true
      if type(lane.follow_task.reset) == "function" then
        lane.follow_task:reset()
      end
    end
  end
  task.waiting = false
  table.insert(lane.tasks, 1, task) -- push_front P1
  refresh_primary_state(true)
  dispatch_lane(lane.legion_id)
end

local function submit_task(task)
  if task == nil then
    return
  end
  if task.kind == "follow" then
    request_follow(task.legion_id)
  else
    submit_primary_task(task)
  end
end

dispatch_lane = function(legion_id)
  local id = to_int(legion_id)
  local lane = id ~= nil and lanes[id] or nil
  if lane == nil or lane.in_flight ~= nil then
    return
  end
  while true do
    -- 队首 P1 正常优先；若 P1 处于 waiting，则跳过去调度队尾 P0 跟随
    local head = nil
    for i = 1, #lane.tasks do
      local task = lane.tasks[i]
      if task == lane.follow_task then
        if not lane.follow_idle then
          head = task
        end
        break
      end
      if not task.waiting then
        head = task
        break
      end
    end
    if head == nil then
      return
    end
    local ok_next, step, flag = pcall(head.next_step, head)
    if not ok_next then
      log("task next_step error: " .. tostring(step))
      if head == lane.follow_task then
        lane.follow_idle = true
        return
      end
      remove_lane_task(lane, head)
      refresh_primary_state(true)
    elseif step ~= nil then
      step._task = head
      if step.legion_id == nil then
        step.legion_id = lane.legion_id
      end
      lane.in_flight = step
      local ok_run, err_run = pcall(run_step, step)
      if not ok_run then
        log("run step failed: " .. tostring(err_run))
        finish_step(step, "error")
      end
      return
    elseif flag == WAIT_TURN then
      if head == lane.follow_task then
        lane.follow_idle = true
        return
      end
      head.waiting = true
      trace("task wait legion=" .. tostring(legion_id) .. " kind=" .. tostring(head.kind)
        .. " waiting_p1=" .. tostring(head ~= lane.follow_task))
      -- P1 本轮无法行动：保留任务，让队尾 P0 跟随有机会收拢副队
      if type(lane.follow_task.reset) == "function" then
        lane.follow_task:reset()
      end
      lane.follow_idle = false
    else
      if head == lane.follow_task then
        lane.follow_idle = true
        return
      end
      local finished_task = remove_lane_task(lane, head)
      trace("task done legion=" .. tostring(legion_id) .. " kind=" .. tostring(head.kind))
      if type(finished_task.on_finish) == "function" then
        local ok_fin, err_fin = pcall(finished_task.on_finish, finished_task)
        if not ok_fin then
          log("task on_finish error: " .. tostring(err_fin))
        end
      end
      refresh_primary_state(true)
      -- P1 完成，回落队尾 P0 跟随
      if type(lane.follow_task.reset) == "function" then
        lane.follow_task:reset()
      end
      lane.follow_idle = false
    end
  end
end

cancel_queue_internal = function(status_key)
  local was_active = primary_active
  for _, lane in pairs(lanes) do
    remove_lane_primary_tasks(lane)
    abort_lane_step(lane)
    lane.follow_idle = true
    if type(lane.follow_task.reset) == "function" then
      lane.follow_task:reset()
    end
  end
  remove_guard_listeners()
  primary_active = false
  if was_active then
    notify_status(status_key or "orders_cancelled")
  end
  return was_active
end

-- 精准取消单个军团的 P1 任务与在途 step，不连坐其他军团；队尾 P0 跟随保留
function M.cancel_legion(legion_id)
  local lid = to_int(legion_id)
  if lid == nil then
    return false
  end
  local lane = lanes[lid]
  if lane == nil then
    return false
  end
  local cancelled = remove_lane_primary_tasks(lane)
  if abort_lane_step(lane) then
    cancelled = true
  end
  lane.follow_idle = true
  if type(lane.follow_task.reset) == "function" then
    lane.follow_task:reset()
  end
  if cancelled then
    refresh_primary_state(true)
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
create_follow_task = function(legion_id)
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

  function task:reset()
    self.done_mf = {}
    self.tries = {}
    self.active_mf = nil
    self.active_cands = nil
    self.cand_idx = 0
    self.stance_synced = {}
    self.blocked_this_turn = false
  end

  function task:reset_for_turn()
    self:reset()
  end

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
    self.blocked_this_turn = false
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
          local far = dist_sq(m.pos_x, m.pos_y, leader.pos_x, leader.pos_y) > FOLLOW_STOP_SQ
          if far and m.ap > 0 and not is_manual_controlled(m.mf_cqi) then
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
            self.blocked_this_turn = true
          elseif far then
            -- 无 AP 或玩家手动操作：本回合跳过该成员，保留到下一回合
            self.blocked_this_turn = true
          else
            self.done_mf[m.mf_cqi] = true
          end
        end
      end
    end
    if self.blocked_this_turn then
      return nil, WAIT_TURN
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
    leader_move_tried = false,
    follow_sub = create_follow_task(legion_id),
  }

  function task:reset_for_turn()
    self.leader_moved = false
    self.leader_move_tried = false
    if self.follow_sub ~= nil then
      self.follow_sub:reset_for_turn()
    end
  end

  function task:on_step_done(step, reason)
    local legion = state ~= nil and state.get_legion(self.legion_id) or nil
    local leader_mf = legion ~= nil and legion.leader_mf_cqi or nil
    if leader_mf ~= nil and step.mf_cqi == leader_mf then
      -- 主帅本回合移动 step 已结束（无论 halt/timeout/blocked 等）：本回合不再重发
      self.leader_move_tried = true
      return
    end
    if self.follow_sub ~= nil then
      self.follow_sub:on_step_done(step, reason)
    end
  end

  function task:next_step()
    local legion = state ~= nil and state.get_legion(self.legion_id) or nil
    if legion == nil or legion.leader_mf_cqi == nil then
      return nil
    end
    if self.follow_sub == nil then
      self.follow_sub = create_follow_task(self.legion_id)
    end
    if not self.leader_moved then
      local leader = get_force_info(legion.leader_mf_cqi)
      if leader == nil then
        return nil
      end
      if is_manual_controlled(leader.mf_cqi) then
        return nil, WAIT_TURN
      end
      if dist_sq(leader.pos_x, leader.pos_y, dest_x, dest_y) > SAME_POS_EPS then
        if not self.leader_move_tried then
          if leader.ap > 0 then
            local cands = build_reachable_move_candidates(leader, dest_x, dest_y, nil, nil, 0, 0, nil, 1)
            local dest = cands[1]
            if dest ~= nil then
              return new_move_step(leader.mf_cqi, dest.x, dest.y, { legion_id = self.legion_id })
            end
          end
          return nil, WAIT_TURN
        end
        -- 主帅移动本回合已尝试但未到达：不再重发 move step，继续驱动副队跟随后等待下回合
        if self.follow_sub ~= nil then
          local s = self.follow_sub:next_step()
          if s ~= nil then
            return s
          end
        end
        return nil, WAIT_TURN
      end
      self.leader_moved = true
    end
    local s, flag = self.follow_sub:next_step()
    if s ~= nil then
      return s
    end
    if flag == WAIT_TURN then
      return nil, WAIT_TURN
    end
    return nil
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

-- 只读能力：主帅本回合能否攻击到目标（供上层目标选取排序使用）
function M.can_reach_target_now(legion_id, target)
  local id = to_int(legion_id)
  local legion = id ~= nil and state ~= nil and state.get_legion(id) or nil
  if legion == nil or legion.leader_mf_cqi == nil then
    return false
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil or leader.ap <= 0 then
    return false
  end
  local normalized = normalize_target(target)
  if normalized == nil then
    return false
  end
  return can_reach_target(leader, normalized) == true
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
    no_coord_attack_tried = false,
    follow_sub = nil,
    active_mf = nil,
    active_cands = nil,
    cand_idx = 0,
    attacked_in_round = false,
    -- 未进入攻击范围时：主帅先靠近，副队自动跟随
    approach_leader_moved = false,
    active_kind = nil,
    attack_accepted = false,
    aborted = false,
    target_lost_reason = nil,
  }

  if task.clear_on_finish then
    function task:on_finish()
      if self.aborted then
        trace("combat one-shot aborted reason=" .. tostring(self.target_lost_reason)
          .. " legion=" .. tostring(self.legion_id) .. "; directive already handled")
        return
      end
      if not self.attack_accepted then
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

  local function fallback_to_approach(self)
    trace("combat attack blocked; fallback to approach legion=" .. tostring(self.legion_id))
    self.attack_accepted = false
    self.phase = "approach"
    self.approach_leader_moved = false
    self.follow_sub = nil
    self.active_kind = nil
    self.positioned = {}
    self.tried_attackers = {}
    self.active_mf = nil
    self.active_cands = nil
    self.cand_idx = 0
    self.attacked_in_round = false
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

  function task:reset_for_turn()
    self.phase = "init"
    self.chase_round = 1
    self.anchor_tx = nil
    self.anchor_ty = nil
    self.positioned = {}
    self.tried_attackers = {}
    self.no_coord_attack_tried = false
    self.follow_sub = nil
    self.active_mf = nil
    self.active_cands = nil
    self.cand_idx = 0
    self.attacked_in_round = false
    self.approach_leader_moved = false
    self.active_kind = nil
    self.attack_accepted = false
    self.aborted = false
    self.target_lost_reason = nil
  end

  function task:on_step_done(step, reason)
    if step.kind == STEP_KIND_ATTACK then
      local r = tostring(reason or "")
      if r == "blocked" then
        fallback_to_approach(self)
        return
      end
      if TARGET_FAILED_REASONS[r] then
        self.aborted = true
        self.target_lost_reason = r
        trace("combat attack step target failed reason=" .. r
          .. " legion=" .. tostring(self.legion_id) .. " mf=" .. tostring(step.mf_cqi))
        return
      end
      if r == "halt" or r == "timeout" then
        self.attack_accepted = true
        self.attacked_in_round = true
        trace("combat attack step accepted reason=" .. r
          .. " legion=" .. tostring(self.legion_id) .. " mf=" .. tostring(step.mf_cqi)
          .. " phase=" .. tostring(self.phase))
        return
      end
      -- error / skipped / unknown：本次攻击未成功发出，保留指令等待下回合重试/重规划
      self.aborted = true
      self.target_lost_reason = r
      trace("combat attack step failed reason=" .. r
        .. " legion=" .. tostring(self.legion_id) .. " mf=" .. tostring(step.mf_cqi))
      return
    end
    if self.phase == "approach" then
      if self.active_kind == "approach_leader" then
        if reason == "blocked" then
          trace("approach leader move blocked legion=" .. tostring(self.legion_id))
        end
        self.active_kind = nil
        self.approach_leader_moved = true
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
  end

  function task:next_step()
    while true do
      if self.aborted then
        return nil
      end
      local legion = state ~= nil and state.get_legion(self.legion_id) or nil
      if legion == nil or legion.leader_mf_cqi == nil then
        return nil
      end
      local check = inspect_target(self.target)
      if not check.ok then
        self.aborted = true
        self.target_lost_reason = tostring(check.reason)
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
        return nil, WAIT_TURN
      end
      local members = collect_legion_members(legion)
      local total = #members
      if total == 0 then
        return nil
      end

      local tx, ty = get_target_position(self.target)

      -- 单人军团或无坐标目标：主帅直接发起进攻（仍需在攻击范围内）
      if tx == nil or ty == nil then
        if self.no_coord_attack_tried or self.tried_attackers[leader.mf_cqi] or leader.ap <= 0 then
          if self.attacked_in_round or self.attack_accepted then
            return nil
          end
          return nil, WAIT_TURN
        end
        self.phase = "stage_engage"
        self.tried_attackers[leader.mf_cqi] = true
        self.no_coord_attack_tried = true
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
          if self.attacked_in_round or self.attack_accepted then
            return nil
          end
          return nil, WAIT_TURN
        end
        self.tried_attackers[leader.mf_cqi] = true
        trace("direct attack legion=" .. tostring(self.legion_id) .. " kind=" .. tostring(self.target.kind)
          .. " id=" .. tostring(self.target.id) .. " mf=" .. tostring(leader.mf_cqi))
        return new_attack_step(leader.mf_cqi, self.target, {
          legion_id = self.legion_id,
          clear_legion_id = self.clear_legion_id,
        })
      end

      -- 分支 A：无法攻击到目标 -> 主帅直接向落点发 move_to，由引擎沿真实路径推进（AP 耗尽停下，下回合重算）；本回合随后副队跟随
      if self.phase == "approach" then
        if not self.approach_leader_moved then
          if leader.ap > 0 and not is_manual_controlled(leader.mf_cqi) then
            local gx, gy = resolve_approach_goal(leader, tx, ty)
            local goal_cls = classify_position(leader, gx, gy)
            local dest_x, dest_y = nil, nil
            if goal_cls == "now" or goal_cls == "later" or goal_cls == nil then
              dest_x, dest_y = gx, gy
            else
              -- 落点地理不可达：以目标为圆心找周边可站立的可达点
              local expand = find_circle_expand_point(leader, tx, ty, 1, { left = MOVE_SEARCH_QUERY_BUDGET })
              if expand ~= nil then
                dest_x, dest_y = expand.x, expand.y
              end
            end
            if dest_x ~= nil then
              self.active_kind = "approach_leader"
              trace("approach move leader mf=" .. tostring(leader.mf_cqi)
                .. " goal_cls=" .. tostring(goal_cls)
                .. " dest=" .. tostring(dest_x) .. "," .. tostring(dest_y)
                .. " target=" .. tostring(tx) .. "," .. tostring(ty))
              return new_move_step(leader.mf_cqi, dest_x, dest_y, { legion_id = self.legion_id })
            end
            trace("approach no reachable point legion=" .. tostring(self.legion_id)
              .. " goal=" .. tostring(gx) .. "," .. tostring(gy))
          end
          self.active_kind = nil
          self.approach_leader_moved = true
          self.follow_sub = create_follow_task(self.legion_id)
        end
        local s = self.follow_sub ~= nil and self.follow_sub:next_step() or nil
        if s ~= nil then
          return s
        end
        trace("approach turn finished legion=" .. tostring(self.legion_id))
        return nil, WAIT_TURN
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
            if self.attacked_in_round or self.attack_accepted then
              return nil
            end
            notify_status("orders_waiting_allies")
            trace("stage_engage leader cannot attack yet mf=" .. tostring(leader.mf_cqi)
              .. " ap=" .. tostring(leader.ap) .. " legion=" .. tostring(self.legion_id))
            return nil, WAIT_TURN
          end

          self.tried_attackers[leader.mf_cqi] = true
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
  return true, "ok_rally"
end

-- ---------------- 执行引擎触发接口（目标选择/校验/写入由 legion_ops 负责） ----------------

function M.prepare_legion(legion_id)
  local id = to_int(legion_id)
  local legion = id ~= nil and state ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  clear_manual_controlled_for_legion(legion)
  M.cancel_legion(id)
  return true
end

function M.execute_follow(legion_id)
  local ok, err = M.prepare_legion(legion_id)
  if not ok then
    return false, err
  end
  local id = to_int(legion_id)
  if has_pending_follow_changes(id) then
    request_follow(id)
  end
  return true
end

-- 持久指令（驻守/攻占）的具体战斗目标执行：由上层选中后调用，不自动清除指令
function M.execute_combat(legion_id, target)
  local id = to_int(legion_id)
  local legion = id ~= nil and state ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return false, "err_no_legion"
  end
  local normalized = normalize_target(target)
  if normalized == nil then
    return false, "err_bad_target"
  end
  clear_manual_controlled_for_legion(legion)
  M.cancel_legion(id)
  log("execute_combat legion=" .. tostring(id) .. " kind=" .. tostring(normalized.kind)
    .. " id=" .. tostring(normalized.id))
  submit_task(create_combat_task(id, normalized, {}))
  return true
end

function M.execute_defend(legion_id, dest_x, dest_y)
  local ok, err = M.prepare_legion(legion_id)
  if not ok then
    return false, err
  end
  local id = to_int(legion_id)
  log("execute_defend legion=" .. tostring(id) .. " dest=" .. tostring(dest_x) .. "," .. tostring(dest_y))
  submit_task(create_defend_task(id, dest_x, dest_y))
  return true
end

-- 执行已写入 state 的单次攻击指令（攻击被接受后清除指令）：返回 started / pending / target_cleared / no_legion
function M.execute_attack(legion_id, normalized)
  local id = to_int(legion_id)
  local legion = id ~= nil and state ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return "no_legion"
  end
  if type(normalized) ~= "table" then
    return "target_cleared", "bad_target", true
  end
  clear_manual_controlled_for_legion(legion)
  M.cancel_legion(id)
  log("execute_attack legion=" .. tostring(id) .. " kind=" .. tostring(normalized.kind)
    .. " id=" .. tostring(normalized.id) .. " char=" .. tostring(normalized.char_cqi))
  local check = inspect_target(normalized)
  if not check.ok then
    log("execute_attack target invalid reason=" .. tostring(check.reason))
    notify_status("orders_target_" .. tostring(check.reason))
    return "target_cleared", check.reason, check.clear == true
  end
  if legion.leader_mf_cqi == nil or get_force_info(legion.leader_mf_cqi) == nil then
    log("execute_attack pending no leader")
    return "pending"
  end
  submit_task(create_combat_task(id, normalized, { clear_legion_id = id, clear_on_finish = true }))
  return "started"
end

-- ---------------- 回合/战后生命周期辅助（规划由上层 legion_ops 负责） ----------------

function M.begin_turn()
  manual_controlled = {}
  scripted_move_guard = {}
  disarm_post_battle_listener()
  if state ~= nil and type(state.consume_post_battle_legion) == "function" then
    pcall(state.consume_post_battle_legion)
  end
  -- 新回合唤醒队列内等待任务并重置回合性状态
  local lane_count = 0
  local waiting_count = 0
  for _, lane in pairs(lanes) do
    lane_count = lane_count + 1
    for i = 1, #lane.tasks do
      local task = lane.tasks[i]
      if task.waiting then
        waiting_count = waiting_count + 1
      end
      task.waiting = false
      if type(task.reset_for_turn) == "function" then
        pcall(task.reset_for_turn, task)
      elseif task == lane.follow_task and type(task.reset) == "function" then
        pcall(task.reset, task)
      end
    end
    if lane.follow_task ~= nil then
      lane.follow_idle = false
    end
  end
  trace("begin_turn lanes=" .. tostring(lane_count) .. " woke_waiting=" .. tostring(waiting_count))
end

function M.take_post_battle_legion()
  disarm_post_battle_listener()
  if state == nil or type(state.consume_post_battle_legion) ~= "function" then
    return nil
  end
  local lid = state.consume_post_battle_legion()
  trace("take_post_battle_legion legion=" .. tostring(lid))
  return lid
end

function M.inspect_target(target)
  return inspect_target(target)
end

function M.estimate_force_score(mf, gen)
  return score_force_info({ mf = mf, gen = gen })
end

function M.estimate_legion_score(legion_id)
  local id = to_int(legion_id)
  local legion = id ~= nil and state ~= nil and state.get_legion(id) or nil
  if legion == nil then
    return 0
  end
  return score_legion(legion)
end

-- 原版自动战斗预判（只读引擎能力）：
-- 返回 { available = true, ratio = 0..1, inaccuracy = 0..1或nil }；调用失败返回 nil。
-- ratio = CombatComparisonStrengthRelativeToForce（1 稳赢 / 0 必输），inaccuracy = AutoresolvePredictionInaccuracyPercent。
local function read_prediction_number(ctx, expr)
  if ctx == nil then
    return nil
  end
  local ok, v = pcall(function()
    return ctx:Call(expr)
  end)
  if ok then
    local n = tonumber(v)
    if n ~= nil then
      return n
    end
    trace("prediction non-number expr=" .. tostring(expr) .. " value=" .. tostring(v))
  else
    trace("prediction call failed expr=" .. tostring(expr) .. " err=" .. tostring(v))
  end
  return nil
end

local function quote_cco_string(s)
  local escaped = tostring(s):gsub("\\", "\\\\"):gsub("\"", "\\\"")
  return "\"" .. escaped .. "\""
end

local function force_target_expr(target_mf_cqi)
  local target_id = to_int(target_mf_cqi)
  if target_id == nil then
    return nil
  end
  return "CampaignRoot.MilitaryForceList.FirstContext(CQI == " .. tostring(target_id) .. ")"
end

-- 城池目标：SettlementContext.GarrisonForceContext 是驻军的 MilitaryForceContext，
-- 按 RegionRecordKey（与 Lua region:name() 一致）从 CampaignRoot.SettlementList 定位。
local function settlement_target_expr(region_key)
  if type(region_key) ~= "string" or region_key == "" then
    return nil
  end
  return "CampaignRoot.SettlementList.FirstContext(RegionRecordKey == "
    .. quote_cco_string(region_key) .. ").GarrisonForceContext"
end

local function get_combat_prediction_for_expr(attacker_mf_cqi, target_expr)
  local attacker_id = to_int(attacker_mf_cqi)
  local cco = env.cco
  if attacker_id == nil or cco == nil or type(target_expr) ~= "string" or target_expr == "" then
    return nil
  end
  local ratio = nil
  local inaccuracy = nil
  local ok_mf, mf_ctx = pcall(function()
    return cco("CcoCampaignMilitaryForce", tostring(attacker_id))
  end)
  if ok_mf and mf_ctx ~= nil then
    ratio = read_prediction_number(mf_ctx,
      "CombatComparisonStrengthRelativeToForce(" .. target_expr .. ")")
    inaccuracy = read_prediction_number(mf_ctx, "AutoresolvePredictionInaccuracyPercent")
  elseif not ok_mf then
    trace("prediction mf ctx failed attacker=" .. tostring(attacker_id) .. " err=" .. tostring(mf_ctx))
  end
  if ratio == nil then
    -- 备选路径：以领主角色 CCO 为根
    local info = get_force_info(attacker_id)
    local char_cqi = info ~= nil and info.char_cqi or nil
    if char_cqi ~= nil then
      local ok_ch, ch_ctx = pcall(function()
        return cco("CcoCampaignCharacter", tostring(char_cqi))
      end)
      if ok_ch and ch_ctx ~= nil then
        ratio = read_prediction_number(ch_ctx,
          "MilitaryForceContext.CombatComparisonStrengthRelativeToForce(" .. target_expr .. ")")
        if inaccuracy == nil then
          inaccuracy = read_prediction_number(ch_ctx,
            "MilitaryForceContext.AutoresolvePredictionInaccuracyPercent")
        end
      elseif not ok_ch then
        trace("prediction char ctx failed attacker=" .. tostring(attacker_id)
          .. " char_cqi=" .. tostring(char_cqi) .. " err=" .. tostring(ch_ctx))
      end
    end
  end
  if ratio == nil then
    trace("prediction failed attacker=" .. tostring(attacker_id) .. " target_expr=" .. tostring(target_expr))
    return nil
  end
  trace("prediction ok attacker=" .. tostring(attacker_id) .. " ratio=" .. tostring(ratio)
    .. " inaccuracy=" .. tostring(inaccuracy) .. " target_expr=" .. tostring(target_expr))
  return { available = true, ratio = ratio, inaccuracy = inaccuracy }
end

-- 单军预判（敌军目标）
function M.get_combat_prediction(attacker_mf_cqi, target_mf_cqi)
  local target_expr = force_target_expr(target_mf_cqi)
  if target_expr == nil then
    return nil
  end
  local ok, res = pcall(get_combat_prediction_for_expr, attacker_mf_cqi, target_expr)
  if ok then
    return res
  end
  return nil
end

-- 单军预判（城池/驻军目标）
function M.get_settlement_combat_prediction(attacker_mf_cqi, region_key)
  local target_expr = settlement_target_expr(region_key)
  if target_expr == nil then
    return nil
  end
  local ok, res = pcall(get_combat_prediction_for_expr, attacker_mf_cqi, target_expr)
  if ok then
    return res
  end
  return nil
end

-- 军团级预测：逐成员调原版单军预判，按相对战力 odds 相加后换算回 0..1 份额。
-- 目标选取时副队尚未围拢，原版单次调用通常只覆盖主帅当前增援范围，因此需逐成员合并。
local function aggregate_legion_prediction(legion_id, fetch_member_prediction)
  local id = to_int(legion_id)
  if id == nil or state == nil or type(state.get_legion) ~= "function" then
    return nil
  end
  local ok_legion, legion = pcall(state.get_legion, id)
  if not ok_legion or type(legion) ~= "table" then
    return nil
  end
  local members = collect_legion_members(legion)
  if #members == 0 then
    return nil
  end
  local total_odds = 0
  local count = 0
  local inaccuracy = nil
  for i = 1, #members do
    local member_mf = members[i].mf_cqi
    local pred = fetch_member_prediction(member_mf)
    if pred ~= nil and pred.available == true and type(pred.ratio) == "number" then
      local r = pred.ratio
      if r < 0.01 then
        r = 0.01
      elseif r > 0.99 then
        r = 0.99
      end
      total_odds = total_odds + (r / (1 - r))
      count = count + 1
      if type(pred.inaccuracy) == "number" then
        if inaccuracy == nil or pred.inaccuracy > inaccuracy then
          inaccuracy = pred.inaccuracy
        end
      end
    end
  end
  if count == 0 then
    trace("legion prediction failed legion=" .. tostring(id) .. " (no member predictions)")
    return nil
  end
  local ratio = total_odds / (1 + total_odds)
  trace("legion prediction ok legion=" .. tostring(id) .. " ratio=" .. tostring(ratio)
    .. " inaccuracy=" .. tostring(inaccuracy) .. " members=" .. tostring(count))
  return {
    available = true,
    ratio = ratio,
    inaccuracy = inaccuracy,
    member_count = count,
  }
end

function M.get_legion_combat_prediction(legion_id, target_mf_cqi)
  local target_id = to_int(target_mf_cqi)
  if target_id == nil then
    return nil
  end
  return aggregate_legion_prediction(legion_id, function(member_mf)
    return M.get_combat_prediction(member_mf, target_id)
  end)
end

function M.get_legion_settlement_prediction(legion_id, region_key)
  if type(region_key) ~= "string" or region_key == "" then
    return nil
  end
  return aggregate_legion_prediction(legion_id, function(member_mf)
    return M.get_settlement_combat_prediction(member_mf, region_key)
  end)
end

-- 统一入口：target = { kind = "force", id = mf_cqi } 或 { kind = "region", id = region_key }
function M.get_legion_target_prediction(legion_id, target)
  if type(target) ~= "table" then
    return nil
  end
  if target.kind == "force" then
    return M.get_legion_combat_prediction(legion_id, target.id)
  elseif target.kind == "region" then
    return M.get_legion_settlement_prediction(legion_id, target.id)
  end
  return nil
end

function M.has_pending_follow_changes(legion_id)
  return has_pending_follow_changes(to_int(legion_id))
end

-- ---------------- 玩家手动操作（主帅等待 / 副队跳过） ----------------

local function skip_manual_subordinate(legion_id, mf_cqi)
  local id = to_int(legion_id)
  local lane = id ~= nil and lanes[id] or nil
  if lane == nil then
    trace("manual sub skip legion=" .. tostring(legion_id) .. " mf=" .. tostring(mf_cqi) .. " no lane")
    return
  end
  local cleared_active = false
  local ft = lane.follow_task
  if ft ~= nil and ft.active_mf == mf_cqi then
    ft.done_mf[mf_cqi] = true
    ft.active_mf = nil
    ft.active_cands = nil
    ft.cand_idx = 0
    cleared_active = true
  end
  trace("manual sub skip legion=" .. tostring(legion_id) .. " mf=" .. tostring(mf_cqi)
    .. " cleared_active=" .. tostring(cleared_active))
  schedule_lane(lane.legion_id, SKIP_DELAY_MS)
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
  local guard = scripted_move_guard[mf_cqi]
  if guard ~= nil then
    local active_step = nil
    for _, lane in pairs(lanes) do
      local step = lane.in_flight
      if step ~= nil and step.mf_cqi == mf_cqi then
        active_step = step
        break
      end
    end
    if active_step ~= nil and guard.token == active_step.token then
      trace("ignore finished moving for in-flight scripted mf=" .. tostring(mf_cqi))
      return
    end
    -- halt/timeout 后 600ms 保护窗口内，角色仍在脚本移动停止点：是同一脚本移动的滞后结束事件
    if guard.end_x ~= nil and guard.end_y ~= nil then
      local cur = get_force_info(mf_cqi)
      if cur ~= nil and cur.has_pos
        and dist_sq(cur.pos_x, cur.pos_y, guard.end_x, guard.end_y) <= SCRIPTED_END_POS_EPS then
        trace("ignore finished moving for halted scripted mf=" .. tostring(mf_cqi))
        return
      end
    end
    -- 残留 guard 且角色已离开停止点（或停止点未知）：按玩家手动移动处理
    scripted_move_guard[mf_cqi] = nil
    trace("stale scripted guard cleared; treat finished moving as manual mf=" .. tostring(mf_cqi))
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
  -- 玩家手动操作（非脚本移动）：标记本回合手动控制
  mark_manual_controlled(mf_cqi)

  if mf_cqi ~= legion.leader_mf_cqi then
    trace("manual character mf=" .. tostring(mf_cqi) .. " marked skip this turn legion=" .. tostring(legion.id))
    skip_manual_subordinate(legion.id, mf_cqi)
    return
  end

  -- 主帅手动移动：除跟随主帅外的队列任务全部等待到下一回合，保留任务与指令
  trace("manual leader move waits non-follow tasks legion=" .. tostring(legion.id))
  local waited = wait_primary_for_manual_leader(legion.id)
  local pending_follow = has_pending_follow_changes(legion.id)
  trace("manual leader move legion=" .. tostring(legion.id) .. " waited=" .. tostring(waited)
    .. " pending_follow=" .. tostring(pending_follow) .. " leader_mf=" .. tostring(mf_cqi))
  if not pending_follow then
    trace("leader move event no escort follow needed legion=" .. tostring(legion.id))
    return
  end
  trace("leader move event -> escort follow legion=" .. tostring(legion.id) .. " leader_mf=" .. tostring(mf_cqi))
  request_follow(legion.id)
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
  lanes = {}
  primary_active = false
  unit_tier_cache = {}
  manual_controlled = {}
  scripted_move_guard = {}
end

function M.init(state_module, on_status_cb, post_battle_cb)
  cancel_queue_internal()
  disarm_post_battle_listener()
  lanes = {}
  primary_active = false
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
  if type(post_battle_cb) == "function" then
    on_post_battle_handler = post_battle_cb
  else
    on_post_battle_handler = nil
  end
end

function M.is_busy()
  return primary_active == true
end

function M.cancel_queue()
  disarm_post_battle_listener()
  return cancel_queue_internal("orders_cancelled")
end

return M
