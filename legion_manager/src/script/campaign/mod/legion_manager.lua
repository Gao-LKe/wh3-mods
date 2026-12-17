-- 军团管理 Mod 入口脚本（script/campaign/mod/legion_manager.lua）
-- 职责：存档桥接（SavingGame/LoadingGame）、first_tick 注入环境与初始化、
-- 常驻监听仅 1 个（FactionTurnStart 且玩家派系）。

-- 全局调试日志开关（legion_manager_debug.log / legion_manager_orders.log）
LEGION_MANAGER_DEBUG_LOG = false

local state = nil
local orders = nil
local ui = nil
local templates = nil
local pending_loaded_json = nil

local SAVE_KEY = "legion_manager_json"

local function log(msg)
  if type(out) == "function" then
    pcall(out, "[legion_manager] " .. tostring(msg))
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

local function notify_ui(snapshot)
  if ui ~= nil and type(ui.on_state_changed) == "function" then
    pcall(ui.on_state_changed, snapshot)
  end
end

local function on_orders_status(message)
  log("orders: " .. tostring(message))
  if ui ~= nil and type(ui.on_orders_status) == "function" then
    pcall(ui.on_orders_status, message)
  end
end

-- 玩家回合开始时触发持续指令（跟随/驻守扫敌）；延迟 0.5s 让引擎状态先落定。
local function run_orders_turn_start()
  if orders == nil or type(orders.on_player_turn_start) ~= "function" then
    return
  end
  local cm_ref = cm
  if cm_ref ~= nil and type(cm_ref.callback) == "function" then
    local ok_sched = pcall(function()
      cm_ref:callback(function()
        if orders ~= nil and type(orders.on_player_turn_start) == "function" then
          local ok_run, err_run = pcall(orders.on_player_turn_start)
          if not ok_run then
            log("orders.on_player_turn_start failed: " .. tostring(err_run))
          end
        end
      end, 0.5)
    end)
    if ok_sched then
      return
    end
  end
  local ok_run, err_run = pcall(orders.on_player_turn_start)
  if not ok_run then
    log("orders.on_player_turn_start failed: " .. tostring(err_run))
  end
end

-- 存档回调必须在模块加载阶段注册（LoadingGame 早于 first tick 触发）
cm:add_saving_game_callback(function(context)
  local json_str = ""
  if state ~= nil then
    -- 落盘前先剔除已消灭/解散军队，避免失效编组写入存档
    if type(state.reconcile) == "function" then
      local ok_rec, rec_err = pcall(state.reconcile)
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
    "script.legion_manager.templates",
    "script/legion_manager/templates",
    "legion_manager.templates",
  }, "script/legion_manager/templates.lua")
  if templates ~= nil and type(templates.set_env) == "function" then
    local ok_env, env_err = pcall(templates.set_env, env)
    if not ok_env then
      log("templates.set_env failed: " .. tostring(env_err))
    end
  end

  local initialized = false
  if type(pending_loaded_json) == "string" and pending_loaded_json ~= "" then
    initialized = state.deserialize(pending_loaded_json)
    if not initialized then
      log("deserialize failed; falling back to empty state")
    end
  end
  if not initialized then
    state.reset(get_local_faction_key())
  end
  pending_loaded_json = nil

  state.set_on_change(function()
    notify_ui(state.get_ui_snapshot())
  end)

  local _, snapshot = state.reconcile()
  notify_ui(snapshot)

  if orders ~= nil and type(orders.init) == "function" then
    local ok_orders_init, orders_init_err = pcall(orders.init, state, on_orders_status)
    if not ok_orders_init then
      log("orders.init failed: " .. tostring(orders_init_err))
    end
  end

  if ui ~= nil and type(ui.init) == "function" then
    local ok_init, init_err = pcall(ui.init, state, orders, templates)
    if not ok_init then
      log("ui.init failed: " .. tostring(init_err))
    end
  end

  -- 手动战斗结束重载回战役地图时：消费战后标记，恢复默认跟随主帅
  if orders ~= nil and type(orders.on_post_battle) == "function"
    and type(state.get_post_battle_legion) == "function"
    and state.get_post_battle_legion() ~= nil then
    local scheduled = false
    if cm ~= nil and type(cm.callback) == "function" then
      local ok_cb = pcall(function()
        cm:callback(function()
          if orders ~= nil and type(orders.on_post_battle) == "function" then
            pcall(orders.on_post_battle)
          end
        end, 0.6)
      end)
      scheduled = ok_cb
    end
    if not scheduled then
      pcall(orders.on_post_battle)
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
      if type(state.invalidate_force_cache) == "function" then
        pcall(state.invalidate_force_cache)
      end
      local ok, changed, snap = pcall(state.reconcile)
      if ok then
        notify_ui(snap)
      else
        log("reconcile failed: " .. tostring(changed))
      end
      run_orders_turn_start()
    end,
    true
  )

  _G.LEGION_MANAGER = { state = state, orders = orders, ui = ui, templates = templates }
end)
