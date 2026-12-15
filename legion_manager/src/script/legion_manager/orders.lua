-- 军团管理 指令执行引擎（follow / garrison / attack / rally_then_attack）
-- 职责：单飞串行指令队列、移动与攻击派发、停步监控、遇战/抉择熔断，
-- 以及玩家回合开始时的持续指令执行与 UI 目标查询接口。
-- 环境由入口脚本 set_env(env) 注入；状态模块由 init(state_mod, on_status_cb) 注入。
-- WH3 硬约束：不使用字符串检索方法；不使用 math 的无穷大常量；
-- 事件回调不按 table 类型判定 context，统一 context ~= nil + pcall 包裹。

local M = {}

local env = {}
local state = nil
local on_status = nil

-- 单飞队列：同一时刻至多 1 条指令在途
local queue = {}
local in_flight = nil
local busy = false
local step_seq = 0

-- 队列运行期临时熔断监听（平时常驻监听数为 0）
local guards = {}

local MOVE_PROCESS_PREFIX = "legion_manager_orders_move_"
local TIMEOUT_PREFIX = "legion_manager_orders_timeout_"
local GUARD_DEFS = {
  {
    key = "legion_manager_orders_guard_battle",
    event = "PendingBattle",
    status = "orders_interrupted_battle",
  },
  {
    key = "legion_manager_orders_guard_dilemma",
    event = "DilemmaIssuedEvent",
    status = "orders_interrupted_dilemma",
  },
}

local HALT_TIMEOUT_MS = 8000
local NEXT_STEP_DELAY_MS = 150
local SKIP_DELAY_MS = 10
local SAME_POS_EPS = 0.25
local BIG_DISTANCE = 1e12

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
    if type(v) == "number" then
      return v
    end
  end
  return nil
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

-- mf_list / region_list / faction_list 统一优先 item_at(i)，兼容 mock 的 item(i)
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

-- 字符查找唯一入口：cm:char_lookup_str(char_cqi)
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
  local x = first_number(obj, { "logical_position_x", "display_position_x" })
  local y = first_number(obj, { "logical_position_y", "display_position_y" })
  return x, y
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

-- ---------------- 军队/角色实时读取 ----------------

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
    pos_x = px or 0,
    pos_y = py or 0,
    ap = tonumber(safe_call(gen, "action_points_remaining_percent")) or 0,
  }
end

-- 玩家派系、有领主、且本回合仍有行动力才允许执行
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

-- 返回 { ok, reason, clear, ... }；clear 表示该一次性攻击指令应被清除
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

local function region_visible(region, player_key)
  if region == nil or player_key == "" then
    return true
  end
  local ok, v = pcall(function()
    return region:is_visible_to_faction(player_key)
  end)
  if ok and type(v) == "boolean" then
    return v
  end
  local settlement = safe_call(region, "settlement")
  if settlement ~= nil then
    local ok_s, v_s = pcall(function()
      return settlement:is_visible_to_faction(player_key)
    end)
    if ok_s and type(v_s) == "boolean" then
      return v_s
    end
  end
  -- 引擎未暴露区域可见性接口时不过滤，交由上层展示
  return true
end

-- ---------------- 串行队列 ----------------

local function new_step(attrs)
  step_seq = step_seq + 1
  attrs.token = step_seq
  attrs._finished = false
  return attrs
end

local function enqueue(step)
  queue[#queue + 1] = step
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
    if step._timeout ~= nil then
      pcall(function()
        cm:remove_real_callback(step._timeout)
      end)
    end
  end
  step._process = nil
  step._timeout = nil
end

local dispatch_next
local finish_step
local cancel_queue_internal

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

local function guard_event(status)
  if busy then
    cancel_queue_internal(status)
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
            local ok_cb, err = pcall(guard_event, def.status)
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

finish_step = function(step, reason)
  if step == nil or step._finished then
    return
  end
  step._finished = true
  cleanup_step(step)
  if in_flight == step then
    in_flight = nil
  end
  if type(step.on_done) == "function" then
    local ok, err = pcall(step.on_done, step, reason)
    if not ok then
      log("step on_done failed: " .. tostring(err))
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
      -- 8 秒兜底：引擎漏发 halt 时收尾；若角色仍在移动则继续等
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

local function wait_for_halt(step)
  local cm = env.cm
  if cm == nil or step.char_cqi == nil then
    finish_step(step, "timeout")
    return
  end
  step._process = MOVE_PROCESS_PREFIX .. step.token
  arm_timeout(step)
  -- 移动监控（仅作状态跟踪；停止监控独立挂载）
  pcall(function()
    cm:notify_on_character_movement(step._process, step.char_cqi, function()
      -- 停步由 notify_on_character_halt 负责，这里无需动作
    end)
  end)
  -- must_move_first=true：先动后停才回调，避免命令尚未生效时误判
  local ok_halt = pcall(function()
    cm:notify_on_character_halt(step.char_cqi, function()
      finish_step(step, "halt")
    end, true)
  end)
  if not ok_halt then
    log("halt notify failed; rely on timeout")
  end
end

local function clear_directive(step)
  if state == nil then
    return
  end
  if step.clear_legion_id ~= nil and type(state.set_legion_directive) == "function" then
    pcall(state.set_legion_directive, step.clear_legion_id, { mode = "none" })
  elseif step.clear_force_mf ~= nil and type(state.set_force_directive) == "function" then
    pcall(state.set_force_directive, step.clear_force_mf, { mode = "none" })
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
  local cm = env.cm

  if step.kind == "move" then
    local dx = actor.pos_x - (step.tx or 0)
    local dy = actor.pos_y - (step.ty or 0)
    if dx * dx + dy * dy <= SAME_POS_EPS then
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
      if inspected.clear then
        clear_directive(step)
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
      if inspected.clear then
        clear_directive(step)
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
  if #queue == 0 then
    remove_guard_listeners()
    busy = false
    notify_status("orders_done")
    return
  end
  local step = table.remove(queue, 1)
  in_flight = step
  local ok, err = pcall(run_step, step)
  if not ok then
    log("run step failed: " .. tostring(err))
    finish_step(step, "error")
  end
end

local function start_queue()
  if busy or #queue == 0 then
    return
  end
  busy = true
  add_guard_listeners()
  notify_status("orders_started")
  local ok, err = pcall(dispatch_next)
  if not ok then
    log("start queue failed: " .. tostring(err))
    cancel_queue_internal("orders_cancelled")
  end
end

cancel_queue_internal = function(status_key)
  local was_busy = busy or in_flight ~= nil or #queue > 0
  queue = {}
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

-- ---------------- 军团集结 / 驻守 / 攻击 ----------------

local function queue_legion_moves(legion, tx, ty, leader_mf)
  for i = 1, #legion.members do
    local mf = legion.members[i]
    if mf ~= leader_mf then
      enqueue(new_step({
        kind = "move",
        mf_cqi = mf,
        tx = tx,
        ty = ty,
        legion_id = legion.id,
      }))
    end
  end
end

local RALLY_RADIUS_SQ = 10 * 10
local STAGING_STANDOFF = 4
local ENGAGE_RADIUS_SQ = 14 * 14
local RETREAT_DETECT_SQ = 3 * 3
local MAX_CHASE_ROUNDS = 3

local function get_target_position(target)
  if target == nil then
    return nil, nil
  end
  if target.kind == "force" then
    local info = get_force_info(target.id)
    if info ~= nil then
      return info.pos_x, info.pos_y
    end
    return nil, nil
  elseif target.kind == "region" then
    local cm = env.cm
    if cm == nil then
      return nil, nil
    end
    local ok_r, region = pcall(function()
      return cm:get_region(target.id)
    end)
    if not ok_r or region == nil then
      return nil, nil
    end
    local settlement = safe_call(region, "settlement")
    if settlement ~= nil then
      local sx = first_call(settlement, { "logical_position_x", "display_position_x" })
      local sy = first_call(settlement, { "logical_position_y", "display_position_y" })
      if type(sx) == "number" and type(sy) == "number" then
        return sx, sy
      end
    end
  end
  return nil, nil
end

local function compute_staging_point(lx, ly, tx, ty)
  local dx = tx - lx
  local dy = ty - ly
  local d = math.sqrt(dx * dx + dy * dy)
  if d <= STAGING_STANDOFF or d <= 0.001 then
    return lx, ly
  end
  local sx = math.floor(tx - (dx / d) * STAGING_STANDOFF + 0.5)
  local sy = math.floor(ty - (dy / d) * STAGING_STANDOFF + 0.5)
  if sx < 1 then sx = 1 end
  if sy < 1 then sy = 1 end
  return sx, sy
end

local function collect_legion_active_members(legion)
  local list = {}
  local seen = {}
  if legion.leader_mf_cqi ~= nil then
    local info = get_force_info(legion.leader_mf_cqi)
    if info ~= nil then
      list[#list + 1] = info
      seen[legion.leader_mf_cqi] = true
    end
  end
  for i = 1, #legion.members do
    local mf = legion.members[i]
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

-- 三阶段军团协同进攻：
-- 1. 先聚集到主帅周围；
-- 2. 一起走到目标周围待机点；
-- 3. 大部分军队到位后，由最后一只到位军队发起进攻；行动力不足则轮流换下一只；
--    若敌方撤退逃走，自动重复 1->2->3 流程继续追击。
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
  local leader_mf = legion.leader_mf_cqi
  if leader_mf == nil then
    return false, "err_no_leader"
  end
  local leader = get_force_info(leader_mf)
  if leader == nil then
    return false, "err_no_leader"
  end

  opts = type(opts) == "table" and opts or {}
  local chase_round = opts._chase_round or 1

  local run_stage3_engage
  local run_stage2_march

  run_stage3_engage = function(expected_tx, expected_ty, tried_map)
    if not M.is_busy() then
      return
    end
    local cur_legion = state.get_legion(id)
    if cur_legion == nil then
      return
    end
    local cur_tx, cur_ty = get_target_position(normalized)
    if cur_tx == nil or cur_ty == nil then
      return
    end

    -- 检测对方是否撤退逃走：坐标位移超过阈值则重新重复 1->2->3 追击
    if expected_tx ~= nil and expected_ty ~= nil
      and dist_sq(cur_tx, cur_ty, expected_tx, expected_ty) > RETREAT_DETECT_SQ
      and chase_round < MAX_CHASE_ROUNDS then
      local members_now = collect_legion_active_members(cur_legion)
      local any_ap = false
      for i = 1, #members_now do
        if members_now[i].ap > 0 then
          any_ap = true
          break
        end
      end
      if any_ap then
        local next_opts = {
          clear_legion_id = opts.clear_legion_id,
          clear_force_mf = opts.clear_force_mf,
          _chase_round = chase_round + 1,
        }
        M.rally_then_attack(id, normalized, next_opts)
      end
      return
    end

    local members_now = collect_legion_active_members(cur_legion)
    local total = #members_now
    if total == 0 then
      return
    end
    local majority = math.ceil(total / 2)
    local arrived = {}
    for i = 1, total do
      local m = members_now[i]
      if dist_sq(m.pos_x, m.pos_y, cur_tx, cur_ty) <= ENGAGE_RADIUS_SQ then
        arrived[#arrived + 1] = m
      end
    end
    if #arrived < majority then
      notify_status("orders_waiting_allies")
      return
    end

    -- 由最后一只到位军队发起进攻；行动力不够或未接敌则倒序轮流到下一只
    tried_map = tried_map or {}
    local attacker = nil
    for i = #arrived, 1, -1 do
      local cand = arrived[i]
      if not tried_map[cand.mf_cqi] and cand.ap > 0 then
        attacker = cand
        break
      end
    end
    if attacker == nil then
      notify_status("orders_waiting_allies")
      return
    end

    tried_map[attacker.mf_cqi] = true
    local atk_step = new_step({
      kind = normalized.kind == "region" and "attack_region" or "attack_force",
      mf_cqi = attacker.mf_cqi,
      target = normalized,
      legion_id = id,
      clear_legion_id = opts.clear_legion_id,
      clear_force_mf = opts.clear_force_mf,
    })
    atk_step.on_done = function(_, reason)
      if not M.is_busy() then
        return
      end
      -- 若触发战斗已被 PendingBattle 熔断；若未接敌（行动力不足或敌方逃走）继续轮换或追击
      if reason == "halt" or reason == "timeout" or reason == "skipped" then
        run_stage3_engage(cur_tx, cur_ty, tried_map)
      end
    end
    enqueue(atk_step)
  end

  run_stage2_march = function()
    if not M.is_busy() then
      return
    end
    local cur_legion = state.get_legion(id)
    if cur_legion == nil then
      return
    end
    local cur_leader = cur_legion.leader_mf_cqi ~= nil and get_force_info(cur_legion.leader_mf_cqi) or nil
    if cur_leader == nil then
      return
    end
    local tx, ty = get_target_position(normalized)
    if tx == nil or ty == nil then
      -- 无法取到目标坐标时直接交由主帅尝试进攻（兼容无坐标 mock）
      enqueue(new_step({
        kind = normalized.kind == "region" and "attack_region" or "attack_force",
        mf_cqi = cur_leader.mf_cqi,
        target = normalized,
        legion_id = id,
        clear_legion_id = opts.clear_legion_id,
        clear_force_mf = opts.clear_force_mf,
      }))
      return
    end

    local sx, sy = compute_staging_point(cur_leader.pos_x, cur_leader.pos_y, tx, ty)
    local members_now = collect_legion_active_members(cur_legion)
    local march_steps = {}
    for i = 1, #members_now do
      local m = members_now[i]
      if m.ap > 0 and dist_sq(m.pos_x, m.pos_y, tx, ty) > ENGAGE_RADIUS_SQ then
        march_steps[#march_steps + 1] = new_step({
          kind = "move",
          mf_cqi = m.mf_cqi,
          tx = sx,
          ty = sy,
          legion_id = id,
        })
      end
    end
    if #march_steps > 0 then
      march_steps[#march_steps].on_done = function()
        run_stage3_engage(tx, ty, {})
      end
      for i = 1, #march_steps do
        enqueue(march_steps[i])
      end
    else
      run_stage3_engage(tx, ty, {})
    end
  end

  -- 阶段 1：先聚集到主帅周围
  local members_init = collect_legion_active_members(legion)
  local rally_steps = {}
  local need_rally_count = 0
  for i = 1, #members_init do
    local m = members_init[i]
    if m.mf_cqi ~= leader_mf and dist_sq(m.pos_x, m.pos_y, leader.pos_x, leader.pos_y) > RALLY_RADIUS_SQ then
      need_rally_count = need_rally_count + 1
      if m.ap > 0 then
        rally_steps[#rally_steps + 1] = new_step({
          kind = "move",
          mf_cqi = m.mf_cqi,
          tx = leader.pos_x,
          ty = leader.pos_y,
          legion_id = id,
        })
      end
    end
  end

  if #rally_steps > 0 then
    rally_steps[#rally_steps].on_done = function()
      if not M.is_busy() then
        return
      end
      local cur_legion = state.get_legion(id)
      local cur_leader = cur_legion ~= nil and cur_legion.leader_mf_cqi ~= nil and get_force_info(cur_legion.leader_mf_cqi) or nil
      if cur_legion == nil or cur_leader == nil then
        return
      end
      local cur_members = collect_legion_active_members(cur_legion)
      local gathered = 0
      for i = 1, #cur_members do
        if dist_sq(cur_members[i].pos_x, cur_members[i].pos_y, cur_leader.pos_x, cur_leader.pos_y) <= RALLY_RADIUS_SQ then
          gathered = gathered + 1
        end
      end
      if gathered >= math.ceil(#cur_members / 2) then
        run_stage2_march()
      else
        notify_status("orders_waiting_allies")
      end
    end
    for i = 1, #rally_steps do
      enqueue(rally_steps[i])
    end
    start_queue()
  elseif need_rally_count > 0 then
    -- 有未聚集成员但均无行动力：本回合先等待
    notify_status("orders_waiting_allies")
  else
    -- 已经聚拢，直接启动阶段 2 + 3
    -- 置 busy 之前先让 run_stage2_march 入队再 start_queue
    local prev_busy = busy
    busy = true
    run_stage2_march()
    busy = prev_busy
    start_queue()
  end

  return true, "ok_rally"
end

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
        if safe_call(mf, "has_general") ~= true then
          return
        end
        if safe_call(mf, "is_armed_citizenry") == true then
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
        -- 不可见伏击敌军不参与自动出击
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
        local gx = first_number(gen, { "logical_position_x", "display_position_x" })
        local gy = first_number(gen, { "logical_position_y", "display_position_y" })
        local d = dist_sq(lx, ly, gx, gy)
        if d < best_dist then
          best_dist = d
          best = { mf_cqi = mf_cqi, char_cqi = char_cqi_of(gen), distance = d }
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

local function execute_garrison(legion_id, province_key)
  if state == nil then
    return false, "err_no_state"
  end
  local legion = state.get_legion(legion_id)
  if legion == nil then
    return false, "err_no_legion"
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil then
    notify_status("orders_no_leader")
    return false, "err_no_leader"
  end

  local enemy = find_province_enemy(province_key, leader.pos_x, leader.pos_y)
  if enemy ~= nil then
    -- 有可见敌军：先集结主帅，再全团进攻（驻守指令保留）
    M.rally_then_attack(legion_id, { kind = "force", id = enemy.mf_cqi }, {})
    return true, "ok_garrison_attack"
  end

  if leader.province_key == province_key then
    notify_status("orders_standby")
    return true, "ok_standby"
  end

  local pos = find_province_defend_pos(province_key)
  if pos == nil then
    notify_status("orders_no_defend_target")
    return true, "ok_no_defend_target"
  end

  -- 主帅先回防，成员随后跟进
  enqueue(new_step({
    kind = "move",
    mf_cqi = legion.leader_mf_cqi,
    tx = pos.x,
    ty = pos.y,
    legion_id = legion_id,
  }))
  for i = 1, #legion.members do
    local mf = legion.members[i]
    if mf ~= legion.leader_mf_cqi then
      enqueue(new_step({
        kind = "move",
        mf_cqi = mf,
        tx = pos.x,
        ty = pos.y,
        legion_id = legion_id,
      }))
    end
  end
  start_queue()
  return true, "ok_defend"
end

-- ---------------- 单队指令 ----------------

local function queue_follow_move(mf_cqi, legion)
  if legion == nil or legion.leader_mf_cqi == nil or legion.leader_mf_cqi == mf_cqi then
    return false
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil then
    return false
  end
  local actor = get_actor_info(mf_cqi)
  if actor == nil then
    return false
  end
  enqueue(new_step({
    kind = "move",
    mf_cqi = mf_cqi,
    tx = leader.pos_x,
    ty = leader.pos_y,
    legion_id = legion.id,
  }))
  return true
end

local function queue_single_attack(mf_cqi, target)
  if target == nil then
    if state ~= nil and type(state.set_force_directive) == "function" then
      pcall(state.set_force_directive, mf_cqi, { mode = "none" })
    end
    notify_status("orders_target_cleared")
    return false
  end
  local check = target.kind == "region" and inspect_region_target(target) or inspect_force_target(target)
  if check.ok then
    enqueue(new_step({
      kind = target.kind == "region" and "attack_region" or "attack_force",
      mf_cqi = mf_cqi,
      target = target,
      clear_force_mf = mf_cqi,
    }))
    return true
  end
  if check.clear then
    if state ~= nil and type(state.set_force_directive) == "function" then
      pcall(state.set_force_directive, mf_cqi, { mode = "none" })
    end
    notify_status("orders_target_cleared")
  else
    notify_status("orders_target_" .. tostring(check.reason))
  end
  return false
end

function M.order_follow_unit(mf_cqi)
  if state == nil then
    return false, "err_no_state"
  end
  local mf = to_int(mf_cqi)
  if mf == nil then
    return false, "err_bad_force"
  end
  local legion_id = state.get_legion_by_mf(mf)
  if legion_id == nil then
    return false, "err_not_in_legion"
  end
  local legion = state.get_legion(legion_id)
  if legion == nil then
    return false, "err_no_legion"
  end
  if legion.leader_mf_cqi == mf then
    return false, "err_is_leader"
  end
  local ok = state.set_force_directive(mf, { mode = "follow" })
  if not ok then
    return false, "err_set_directive"
  end
  -- 本回合仍有行动力则立即向主帅靠拢一次
  queue_follow_move(mf, legion)
  start_queue()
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
  local ok = state.set_legion_directive(id, { mode = "garrison", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  -- 下发瞬间立即扫一次省内敌军
  execute_garrison(id, province_key)
  return true, "ok_garrison"
end

function M.order_attack_legion(legion_id, target)
  if state == nil then
    return false, "err_no_state"
  end
  local id = to_int(legion_id)
  if id == nil or state.get_legion(id) == nil then
    return false, "err_no_legion"
  end
  local normalized = normalize_target(target)
  if normalized == nil then
    return false, "err_bad_target"
  end
  local ok = state.set_legion_directive(id, {
    mode = "attack",
    target_kind = normalized.kind,
    target_id = normalized.id,
  })
  if not ok then
    return false, "err_set_directive"
  end
  local rallied = M.rally_then_attack(id, normalized, { clear_legion_id = id })
  if not rallied then
    -- 主帅暂不可用也保留指令，待下回合开始重试
    return true, "ok_attack_pending"
  end
  return true, "ok_attack"
end

function M.order_attack_unit(mf_cqi, target)
  if state == nil then
    return false, "err_no_state"
  end
  local mf = to_int(mf_cqi)
  if mf == nil then
    return false, "err_bad_force"
  end
  local info = get_force_info(mf)
  if info == nil then
    return false, "err_no_force"
  end
  if info.faction_key ~= get_player_key() then
    return false, "err_not_player"
  end
  local normalized = normalize_target(target)
  if normalized == nil then
    return false, "err_bad_target"
  end
  local ok = state.set_force_directive(mf, {
    mode = "attack",
    target_kind = normalized.kind,
    target_id = normalized.id,
  })
  if not ok then
    return false, "err_set_directive"
  end
  local actor = get_actor_info(mf)
  if actor ~= nil then
    enqueue(new_step({
      kind = normalized.kind == "region" and "attack_region" or "attack_force",
      mf_cqi = mf,
      target = normalized,
      clear_force_mf = mf,
    }))
    start_queue()
  end
  return true, "ok_attack"
end

local NEARBY_PROVINCE_HOPS = 1

local function get_region_pos(region)
  if region == nil then
    return nil, nil
  end
  local settlement = safe_call(region, "settlement")
  if settlement ~= nil then
    local sx = first_call(settlement, { "logical_position_x", "display_position_x" })
    local sy = first_call(settlement, { "logical_position_y", "display_position_y" })
    if type(sx) == "number" and type(sy) == "number" then
      return sx, sy
    end
  end
  return nil, nil
end

-- 以 anchor_mf_cqi 所在行省为 0 跳，按 region:adjacent_region_list() 往外扩 max_hops 个行省
local function get_nearby_provinces_map(anchor_mf_cqi, max_hops)
  local hops_limit = max_hops or NEARBY_PROVINCE_HOPS
  local anchor = anchor_mf_cqi ~= nil and get_force_info(anchor_mf_cqi) or nil
  if anchor == nil then
    return nil, nil, nil
  end
  local ax, ay = anchor.pos_x, anchor.pos_y
  local start_prov = anchor.gen ~= nil and char_province_key(anchor.gen) or ""

  local cm = env.cm
  local model = cm ~= nil and safe_call(cm, "model") or nil
  local world = model ~= nil and safe_call(model, "world") or nil
  local rm = world ~= nil and safe_call(world, "region_manager") or nil
  local all_regions = rm ~= nil and safe_call(rm, "region_list") or nil
  if all_regions == nil then
    if start_prov ~= "" then
      return { [start_prov] = 0 }, ax, ay
    end
    return nil, ax, ay
  end

  local prov_regions = {}
  local nearest_prov = ""
  local nearest_d = BIG_DISTANCE
  for_each_item(all_regions, function(region)
    local pk = safe_call(region, "province_name")
    if type(pk) == "string" and pk ~= "" then
      local bucket = prov_regions[pk]
      if bucket == nil then
        bucket = {}
        prov_regions[pk] = bucket
      end
      bucket[#bucket + 1] = region
      if start_prov == "" then
        local rx, ry = get_region_pos(region)
        if rx ~= nil and ry ~= nil then
          local d = dist_sq(ax, ay, rx, ry)
          if d < nearest_d then
            nearest_d = d
            nearest_prov = pk
          end
        end
      end
    end
  end)

  if start_prov == "" then
    start_prov = nearest_prov
  end
  if start_prov == "" then
    return nil, ax, ay
  end

  local hops = { [start_prov] = 0 }
  local frontier = { start_prov }
  for h = 1, hops_limit do
    local next_frontier = {}
    for fi = 1, #frontier do
      local regs = prov_regions[frontier[fi]] or {}
      for ri = 1, #regs do
        local adj_list = safe_call(regs[ri], "adjacent_region_list")
        if adj_list ~= nil then
          for_each_item(adj_list, function(adj_reg)
            local apk = safe_call(adj_reg, "province_name")
            if type(apk) == "string" and apk ~= "" and hops[apk] == nil then
              hops[apk] = h
              next_frontier[#next_frontier + 1] = apk
            end
          end)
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
      local d = (rx ~= nil and ry ~= nil and ax ~= nil and ay ~= nil) and dist_sq(ax, ay, rx, ry) or 0
      if best_key == nil or d < best_d then
        best_d = d
        best_key = rkey
      end
    end)
  end)
  return best_key
end

local function execute_conquer_legion(legion_id, province_key)
  local legion = state ~= nil and state.get_legion(legion_id) or nil
  if legion == nil or legion.leader_mf_cqi == nil then
    return false, "err_no_leader"
  end
  local leader = get_force_info(legion.leader_mf_cqi)
  if leader == nil then
    return false, "err_no_leader"
  end
  local rkey = find_nearest_enemy_region_in_province(province_key, leader.pos_x, leader.pos_y)
  if rkey == nil then
    -- 行省内已无已开战敌城：攻占完成，清除指令原地待命
    pcall(state.set_legion_directive, legion_id, { mode = "none" })
    notify_status("orders_conquer_done")
    return true, "ok_conquer_done"
  end
  return M.rally_then_attack(legion_id, { kind = "region", id = rkey }, {})
end

local function execute_conquer_unit(mf_cqi, province_key)
  local info = get_force_info(mf_cqi)
  if info == nil then
    return false, "err_no_force"
  end
  local rkey = find_nearest_enemy_region_in_province(province_key, info.pos_x, info.pos_y)
  if rkey == nil then
    pcall(state.set_force_directive, mf_cqi, { mode = "none" })
    notify_status("orders_conquer_done")
    return true, "ok_conquer_done"
  end
  if info.ap > 0 then
    enqueue(new_step({
      kind = "attack_region",
      mf_cqi = mf_cqi,
      target = { kind = "region", id = rkey },
    }))
    start_queue()
  end
  return true, "ok_conquer"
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
  local ok = state.set_legion_directive(id, { mode = "conquer", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  return execute_conquer_legion(id, province_key)
end

function M.order_conquer_unit(mf_cqi, province_key)
  if state == nil then
    return false, "err_no_state"
  end
  local mf = to_int(mf_cqi)
  if mf == nil or get_force_info(mf) == nil then
    return false, "err_no_force"
  end
  if type(province_key) ~= "string" or province_key == "" then
    return false, "err_bad_province"
  end
  local ok = state.set_force_directive(mf, { mode = "conquer", province_key = province_key })
  if not ok then
    return false, "err_set_directive"
  end
  return execute_conquer_unit(mf, province_key)
end

-- ---------------- 玩家回合开始：持续指令执行 ----------------

function M.on_player_turn_start()
  if state == nil or type(state.get_ui_snapshot) ~= "function" then
    return 0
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
      local ok_g, msg_g = execute_garrison(legion.id, directive.province_key)
      if ok_g and msg_g ~= "ok_standby" and msg_g ~= "ok_no_defend_target" then
        actions = actions + 1
      end
    elseif directive.mode == "conquer" and type(directive.province_key) == "string" and directive.province_key ~= "" then
      local ok_c, msg_c = execute_conquer_legion(legion.id, directive.province_key)
      if ok_c and msg_c ~= "ok_conquer_done" then
        actions = actions + 1
      end
    elseif directive.mode == "attack" then
      local target = normalize_target({ kind = directive.target_kind, id = directive.target_id })
      local cleared = false
      if target == nil then
        cleared = true
      else
        local check = target.kind == "region" and inspect_region_target(target) or inspect_force_target(target)
        if check.ok then
          local rallied = M.rally_then_attack(legion.id, target, { clear_legion_id = legion.id })
          if rallied then
            actions = actions + 1
          end
        elseif check.clear then
          cleared = true
        else
          notify_status("orders_target_" .. tostring(check.reason))
        end
      end
      if cleared then
        pcall(state.set_legion_directive, legion.id, { mode = "none" })
        notify_status("orders_target_cleared")
      end
    end

    -- 单队独立指令覆盖军团指令：follow / attack
    local members = legion.members or {}
    for j = 1, #members do
      local member = members[j]
      local eff = member.effective_directive or { mode = "none" }
      if eff.mode == "follow" then
        if queue_follow_move(member.mf_cqi, legion) then
          actions = actions + 1
        end
      elseif eff.mode == "conquer" and type(eff.province_key) == "string" and eff.province_key ~= "" then
        local same_as_legion = directive.mode == "conquer" and directive.province_key == eff.province_key
        if not same_as_legion then
          local ok_c, msg_c = execute_conquer_unit(member.mf_cqi, eff.province_key)
          if ok_c and msg_c ~= "ok_conquer_done" then
            actions = actions + 1
          end
        end
      elseif eff.mode == "attack" then
        local same_as_legion = directive.mode == "attack"
          and directive.target_kind == eff.target_kind
          and tostring(directive.target_id) == tostring(eff.target_id)
        if not same_as_legion then
          local target = normalize_target({ kind = eff.target_kind, id = eff.target_id })
          if queue_single_attack(member.mf_cqi, target) then
            actions = actions + 1
          end
        end
      end
    end
  end

  local unassigned = snapshot.unassigned or {}
  for i = 1, #unassigned do
    local force = unassigned[i]
    local eff = force.effective_directive or { mode = "none" }
    if eff.mode == "conquer" and type(eff.province_key) == "string" and eff.province_key ~= "" then
      local ok_c, msg_c = execute_conquer_unit(force.mf_cqi, eff.province_key)
      if ok_c and msg_c ~= "ok_conquer_done" then
        actions = actions + 1
      end
    elseif eff.mode == "attack" then
      local target = normalize_target({ kind = eff.target_kind, id = eff.target_id })
      if queue_single_attack(force.mf_cqi, target) then
        actions = actions + 1
      end
    elseif eff.mode == "follow" then
      -- 散列军队无军团可跟，属非法状态，直接清除
      pcall(state.set_force_directive, force.mf_cqi, { mode = "none" })
    end
  end

  start_queue()
  return actions
end

-- ---------------- UI 目标查询 ----------------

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
      local ex = first_call(gen, { "logical_position_x", "display_position_x" }) or 0
      local ey = first_call(gen, { "logical_position_y", "display_position_y" }) or 0
      local d = (ax ~= nil and ay ~= nil) and dist_sq(ax, ay, ex, ey) or 0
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

function M.get_visible_enemy_targets()
  local result = {}
  local player_key = get_player_key()
  local player_faction = get_faction(player_key)
  if player_faction == nil then
    return result
  end
  local war_list = safe_call(player_faction, "factions_at_war_with")
  for_each_item(war_list, function(enemy_faction)
    local faction_key = safe_call(enemy_faction, "name")
    if type(faction_key) ~= "string" then
      faction_key = ""
    end
    local faction_name = localise("factions_screen_name_" .. faction_key, faction_key)

    -- 可见野战军
    local mf_list = safe_call(enemy_faction, "military_force_list")
    for_each_item(mf_list, function(mf)
      if safe_call(mf, "has_general") ~= true then
        return
      end
      if safe_call(mf, "is_armed_citizenry") == true then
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
      local mf_cqi = to_int(safe_call(mf, "command_queue_index"))
      if mf_cqi == nil then
        return
      end
      local unit_count = tonumber(safe_call(safe_call(mf, "unit_list"), "num_items")) or 0
      local province_key = char_province_key(gen)
      result[#result + 1] = {
        kind = "force",
        id = mf_cqi,
        name = char_display_name(gen),
        faction_name = faction_name,
        province_name = province_key ~= "" and localise("provinces_onscreen_" .. province_key, province_key) or "",
        unit_count = unit_count,
      }
    end)

    -- 敌方城池（过滤未探索战争迷雾；引擎无可见接口时不强过滤）
    local region_list = safe_call(enemy_faction, "region_list")
    for_each_item(region_list, function(region)
      if safe_call(region, "is_abandoned") == true then
        return
      end
      local owner = safe_call(region, "owning_faction")
      if owner == nil or safe_call(owner, "is_null_interface") == true then
        return
      end
      local owner_key = safe_call(owner, "name")
      if owner_key == player_key then
        return
      end
      if not region_visible(region, player_key) then
        return
      end
      local region_key = safe_call(region, "name")
      if type(region_key) ~= "string" or region_key == "" then
        return
      end
      local province_key = safe_call(region, "province_name")
      if type(province_key) ~= "string" then
        province_key = ""
      end
      result[#result + 1] = {
        kind = "region",
        id = region_key,
        name = localise("regions_onscreen_" .. region_key, region_key),
        faction_name = localise("factions_screen_name_" .. tostring(owner_key), tostring(owner_key)),
        province_name = province_key ~= "" and localise("provinces_onscreen_" .. province_key, province_key) or "",
      }
    end)
  end)
  return result
end

-- ---------------- 生命周期 ----------------

function M.set_env(new_env)
  env = new_env or {}
end

function M.init(state_module, on_status_cb)
  state = state_module
  if type(on_status_cb) == "function" then
    on_status = on_status_cb
  else
    on_status = nil
  end
end

function M.is_busy()
  return busy == true or in_flight ~= nil or #queue > 0
end

function M.cancel_queue()
  return cancel_queue_internal("orders_cancelled")
end

return M
