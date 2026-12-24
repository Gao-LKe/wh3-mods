-- 军团管理 Mod 入口脚本（script/campaign/mod/legion_manager.lua）
-- 职责：存档桥接（SavingGame/LoadingGame）、first_tick 注入环境与初始化、
-- 常驻监听仅 1 个（FactionTurnStart 且玩家派系）。

-- 全局调试日志开关（legion_manager_debug.log / legion_manager_orders.log）
LEGION_MANAGER_DEBUG_LOG = false

local state = nil
local orders = nil
local ui = nil
local templates = nil
local native_ops = nil
local legion_ops = nil
local forces = nil
local pending_loaded_json = nil
local preserve_loaded_raw = nil

local SAVE_KEY = "legion_manager_json"

local function log(msg)
  if type(out) == "function" then
    pcall(out, "[legion_manager] " .. tostring(msg))
  end
end

-- 关键事件日志：受调试开关控制（LEGION_MANAGER_DEBUG_LOG）
local function event_log(msg)
  if rawget(_G, "LEGION_MANAGER_DEBUG_LOG") ~= true then
    return
  end
  local io_lib = io
  if type(io_lib) == "table" and type(io_lib.open) == "function" then
    pcall(function()
      local f = io_lib.open("legion_manager_events.log", "a")
      if f ~= nil then
        f:write("[entry] " .. tostring(msg) .. "\n")
        f:close()
      end
    end)
  end
end

-- 多路径安全加载子模块（兼容 WH3 各运行环境与测试）
local function load_module(candidates, file_path)
  if type(require) == "function" then
    for i = 1, #candidates do
      local ok, mod = pcall(require, candidates[i])
      if ok and type(mod) == "table" then
        return mod
      end
    end
  end
  if file_path ~= nil then
    local ok_file, chunk = pcall(loadfile, file_path)
    if ok_file and type(chunk) == "function" then
      local ok_run, mod = pcall(chunk)
      if ok_run and type(mod) == "table" then
        return mod
      end
    end
  end
  return nil
end

local function get_local_faction_key()
  local ok, key = pcall(function()
    return cm:get_local_faction_name(true)
  end)
  if ok and type(key) == "string" then
    return key
  end
  return ""
end

local function on_orders_status(message)
  log("orders: " .. tostring(message))
  if ui ~= nil and type(ui.on_orders_status) == "function" then
    pcall(ui.on_orders_status, message)
  end
end

-- 玩家回合开始时触发持续指令（由上层 legion_ops 选取目标/规划，下层 orders 执行）；延迟 0.5s 让引擎状态先落定。
local function run_orders_turn_start()
  if legion_ops == nil or type(legion_ops.on_player_turn_start) ~= "function" then
    return
  end
  local cm_ref = cm
  if cm_ref ~= nil and type(cm_ref.callback) == "function" then
    local ok_sched = pcall(function()
      cm_ref:callback(function()
        if legion_ops ~= nil and type(legion_ops.on_player_turn_start) == "function" then
          local ok_run, err_run = pcall(legion_ops.on_player_turn_start)
          if not ok_run then
            log("legion_ops.on_player_turn_start failed: " .. tostring(err_run))
          end
        end
      end, 0.5)
    end)
    if ok_sched then
      return
    end
  end
  local ok_run, err_run = pcall(legion_ops.on_player_turn_start)
  if not ok_run then
    log("legion_ops.on_player_turn_start failed: " .. tostring(err_run))
  end
end

-- 存档回调必须在模块加载阶段注册（LoadingGame 早于 first tick 触发）
cm:add_saving_game_callback(function(context)
  local json_str = ""
  if state ~= nil then
    -- 上次读档解析失败且尚未产生新数据：原样写回旧 JSON，避免用空状态覆盖原存档
    if preserve_loaded_raw ~= nil
      and (type(state.is_empty) ~= "function" or state.is_empty()) then
      json_str = preserve_loaded_raw
      event_log("save preserved raw json len=" .. tostring(#json_str))
    else
      preserve_loaded_raw = nil
      -- 落盘前先剔除已消灭/解散军队，避免失效编组写入存档
      if type(state.reconcile_state) == "function" then
        local ok_rec, rec_err = pcall(state.reconcile_state)
        if not ok_rec then
          log("pre-save reconcile failed: " .. tostring(rec_err))
        end
      end
      local ok, result = pcall(state.serialize)
      if ok and type(result) == "string" then
        json_str = result
      else
        log("serialize failed: " .. tostring(result))
      end
      local legion_count = "?"
      if type(state.get_all_legions) == "function" then
        local ok_c, list = pcall(state.get_all_legions)
        if ok_c and type(list) == "table" then
          legion_count = tostring(#list)
        end
      end
      event_log("save legions=" .. legion_count .. " json_len=" .. tostring(#json_str))
    end
  end
  cm:save_named_value(SAVE_KEY, json_str, context)
end)

cm:add_loading_game_callback(function(context)
  local raw = cm:load_named_value(SAVE_KEY, "", context)
  if type(raw) == "string" then
    pending_loaded_json = raw
  else
    pending_loaded_json = nil
  end
end)

cm:add_first_tick_callback(function()
  state = load_module({
    "script.legion_manager.state",
    "script/legion_manager/state",
    "legion_manager.state",
  }, "script/legion_manager/state.lua")
  if state == nil then
    log("state module load failed")
    return
  end

  local env = {
    cm = cm,
    core = core,
    common = common,
    cuim = cuim,
    cco = cco,
    find_uicomponent = find_uicomponent,
    UIComponent = UIComponent,
    out = out,
    io = io,
    debug = debug,
  }
  state.set_env(env)

  forces = load_module({
    "script.legion_manager.forces",
    "script/legion_manager/forces",
    "legion_manager.forces",
  }, "script/legion_manager/forces.lua")
  if forces ~= nil then
    env.forces = forces
    if type(forces.set_env) == "function" then
      local ok_fenv, fenv_err = pcall(forces.set_env, env)
      if not ok_fenv then
        log("forces.set_env failed: " .. tostring(fenv_err))
      end
    end
    if type(forces.reset) == "function" then
      pcall(forces.reset)
    end
  else
    log("forces module load failed")
  end

  ui = load_module({
    "script.legion_manager.ui",
    "script/legion_manager/ui",
    "legion_manager.ui",
  }, "script/legion_manager/ui.lua")
  if ui ~= nil and type(ui.set_env) == "function" then
    local ok_env, env_err = pcall(ui.set_env, env)
    if not ok_env then
      log("ui.set_env failed: " .. tostring(env_err))
    end
  else
    ui = nil
  end

  orders = load_module({
    "script.legion_manager.orders",
    "script/legion_manager/orders",
    "legion_manager.orders",
  }, "script/legion_manager/orders.lua")
  if orders ~= nil and type(orders.set_env) == "function" then
    local ok_env, env_err = pcall(orders.set_env, env)
    if not ok_env then
      log("orders.set_env failed: " .. tostring(env_err))
    end
  end

  templates = load_module({
    "script.legion_manager.template_ops",
    "script/legion_manager/template_ops",
    "legion_manager.template_ops",
  }, "script/legion_manager/template_ops.lua")
  if templates ~= nil and type(templates.set_env) == "function" then
    local ok_env, env_err = pcall(templates.set_env, env)
    if not ok_env then
      log("template_ops.set_env failed: " .. tostring(env_err))
    end
  end
  if templates ~= nil and type(templates.init) == "function" then
    local ok_tinit, tinit_err = pcall(templates.init, state, forces)
    if not ok_tinit then
      log("template_ops.init failed: " .. tostring(tinit_err))
    end
  end
  if templates ~= nil then
    env.template_ops = templates
  end

  native_ops = load_module({
    "script.legion_manager.native_ops",
    "script/legion_manager/native_ops",
    "legion_manager.native_ops",
  }, "script/legion_manager/native_ops.lua")
  if native_ops ~= nil and type(native_ops.set_env) == "function" then
    local ok_env, env_err = pcall(native_ops.set_env, env)
    if not ok_env then
      log("native_ops.set_env failed: " .. tostring(env_err))
    end
  end
  if native_ops ~= nil and type(native_ops.init) == "function" then
    local ok_ninit, ninit_err = pcall(native_ops.init, state, forces, orders, templates)
    if not ok_ninit then
      log("native_ops.init failed: " .. tostring(ninit_err))
    end
  end
  if native_ops ~= nil then
    env.native_ops = native_ops
  end

  legion_ops = load_module({
    "script.legion_manager.legion_ops",
    "script/legion_manager/legion_ops",
    "legion_manager.legion_ops",
  }, "script/legion_manager/legion_ops.lua")
  if legion_ops ~= nil and type(legion_ops.set_env) == "function" then
    local ok_env, env_err = pcall(legion_ops.set_env, env)
    if not ok_env then
      log("legion_ops.set_env failed: " .. tostring(env_err))
    end
  end
  if legion_ops ~= nil and type(legion_ops.init) == "function" then
    local ok_linit, linit_err = pcall(legion_ops.init, state, orders, forces, on_orders_status)
    if not ok_linit then
      log("legion_ops.init failed: " .. tostring(linit_err))
    end
  end
  if legion_ops ~= nil then
    env.legion_ops = legion_ops
  end

  local initialized = false
  if type(pending_loaded_json) == "string" and pending_loaded_json ~= "" then
    local ok_des, res_des = pcall(state.deserialize, pending_loaded_json)
    initialized = ok_des and res_des == true
    if not initialized then
      preserve_loaded_raw = pending_loaded_json
      log("deserialize failed; preserving raw save data (len=" .. tostring(#pending_loaded_json) .. ") and starting empty state")
    end
  else
    log("no saved legion_manager_json; starting empty state")
  end
  if not initialized then
    state.reset(get_local_faction_key())
    event_log("first_tick reset empty state")
  end
  pending_loaded_json = nil

  if type(state.reconcile_state) == "function" then
    local ok_rec, rec_err = pcall(state.reconcile_state)
    if not ok_rec then
      log("first tick reconcile_state failed: " .. tostring(rec_err))
    end
  end

  if orders ~= nil and type(orders.init) == "function" then
    local function handle_post_battle()
      if legion_ops ~= nil and type(legion_ops.on_post_battle) == "function" then
        local ok_pb, pb_err = pcall(legion_ops.on_post_battle)
        if not ok_pb then
          log("legion_ops.on_post_battle failed: " .. tostring(pb_err))
        end
      end
    end
    local ok_orders_init, orders_init_err = pcall(orders.init, state, on_orders_status, handle_post_battle)
    if not ok_orders_init then
      log("orders.init failed: " .. tostring(orders_init_err))
    end
  end

  if ui ~= nil and type(ui.init) == "function" then
    local ok_init, init_err = pcall(ui.init, state, orders, templates, forces, native_ops, legion_ops)
    if not ok_init then
      log("ui.init failed: " .. tostring(init_err))
    end
  end

  -- 手动战斗结束重载回战役地图时：消费战后标记，恢复默认跟随主帅
  if legion_ops ~= nil and type(legion_ops.on_post_battle) == "function"
    and type(state.get_post_battle_legion) == "function"
    and state.get_post_battle_legion() ~= nil then
    local scheduled = false
    if cm ~= nil and type(cm.callback) == "function" then
      local ok_cb = pcall(function()
        cm:callback(function()
          if legion_ops ~= nil and type(legion_ops.on_post_battle) == "function" then
            pcall(legion_ops.on_post_battle)
          end
        end, 0.6)
      end)
      scheduled = ok_cb
    end
    if not scheduled then
      pcall(legion_ops.on_post_battle)
    end
  end

  core:add_listener(
    "legion_manager_faction_turn_start",
    "FactionTurnStart",
    function(context)
      local ok, is_human = pcall(function()
        return context:faction():is_human()
      end)
      return ok and is_human == true
    end,
    function(context)
      if state == nil then
        return
      end
      if forces ~= nil and type(forces.invalidate_cache) == "function" then
        pcall(forces.invalidate_cache)
      end
      if type(state.reconcile_state) == "function" then
        local ok, err = pcall(state.reconcile_state)
        if not ok then
          log("reconcile_state failed: " .. tostring(err))
        end
      end
      run_orders_turn_start()
      if ui ~= nil and type(ui.refresh_from_engine) == "function" then
        pcall(ui.refresh_from_engine)
      end
    end,
    true
  )

  _G.LEGION_MANAGER = { state = state, orders = orders, ui = ui, templates = templates, template_ops = templates, native_ops = native_ops, legion_ops = legion_ops, forces = forces }
end)
