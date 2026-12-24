-- 军团管理 业务层：原版交互（native_ops.lua）
-- 职责：原版招募/精英招募（查找原版按钮并轮询点击）、裁撤执行、角色选中。
-- 依赖注入：set_env(env)、init(state, forces, orders, templates)；不直接操作本 Mod 的 UI 控件或文案。

local M = {}

local env = {}
local state_ref = nil
local orders_ref = nil
local templates_ref = nil
local unpack_fn = unpack or table.unpack
local recruit_session_id = 0

local function log(msg)
  local out_fn = env.out
  if type(out_fn) == "function" then
    pcall(out_fn, "[legion_manager][native_ops] " .. tostring(msg))
  end
end

local function call_cb(fn, ...)
  if type(fn) == "function" then
    pcall(fn, ...)
  end
end

local function read_method(uic, method, fallback, ...)
  if uic == nil then
    return fallback
  end
  local args = { ... }
  local ok, val = pcall(function()
    return uic[method](uic, unpack_fn(args))
  end)
  if ok and val ~= nil then
    return val
  end
  return fallback
end

local function debug_enabled()
  return rawget(_G, "LEGION_MANAGER_DEBUG_LOG") == true
end

local function defer(fn)
  local cm = env.cm
  if cm ~= nil and type(cm.real_callback) == "function" then
    local ok = pcall(function()
      cm:real_callback(fn, 10)
    end)
    if ok then
      return true
    end
  end
  local core = env.core
  if core ~= nil and type(core.real_callback) == "function" then
    local ok = pcall(function()
      core:real_callback(fn, 10)
    end)
    if ok then
      return true
    end
  end
  fn()
  return false
end

function M.set_env(new_env)
  env = new_env or {}
end

function M.init(state_module, forces_module, orders_module, templates_module)
  state_ref = state_module
  orders_ref = orders_module
  templates_ref = templates_module
end

-- 取消正在进行的原版招募轮询链（发起新会话或其它动作时调用）
function M.cancel_recruit()
  recruit_session_id = recruit_session_id + 1
end

M.cancel = M.cancel_recruit

function M.select_force(char_cqi)
  char_cqi = tonumber(char_cqi) or 0
  if char_cqi <= 0 then
    return false
  end
  M.cancel_recruit()
  local common = env.common
  if common ~= nil and type(common.call_context_command) == "function" then
    local ok = pcall(function()
      common.call_context_command("CcoCampaignCharacter", char_cqi, "Select(false)")
    end)
    return ok
  end
  return false
end

function M.open_recruit(char_cqi, native_button_id, callbacks)
  callbacks = type(callbacks) == "table" and callbacks or {}
  local on_close = type(callbacks.on_close) == "function" and callbacks.on_close or function() end
  local on_status = type(callbacks.on_status) == "function" and callbacks.on_status or function() end
  local on_refresh = type(callbacks.on_refresh) == "function" and callbacks.on_refresh or function() end
  recruit_session_id = recruit_session_id + 1
  local my_session = recruit_session_id
  char_cqi = tonumber(char_cqi) or 0
  if char_cqi <= 0 then
    return
  end
  native_button_id = native_button_id or "button_recruitment"
  local function select_character()
    local common = env.common
    if common ~= nil and type(common.call_context_command) == "function" then
      pcall(function()
        common.call_context_command("CcoCampaignCharacter", char_cqi, "Select(false)")
      end)
      return true
    end
    return false
  end
  select_character()
  local function debug_trace(msg)
    if not debug_enabled() then
      return
    end
    local io_lib = env.io
    if io_lib ~= nil and type(io_lib.open) == "function" then
      pcall(function()
        local f = io_lib.open("legion_manager_debug.log", "a")
        if f ~= nil then
          f:write("[ui][recruit] " .. tostring(msg) .. "\n")
          f:close()
        end
      end)
    end
  end

  local function safe_comp_id(uic)
    local ok, id = pcall(function()
      return uic:Id()
    end)
    if ok and id ~= nil then
      return tostring(id)
    end
    return "?"
  end

  local function wrap_child(uic, addr)
    if env.UIComponent ~= nil then
      local ok, wrapped = pcall(function()
        return env.UIComponent(addr)
      end)
      if ok and wrapped ~= nil then
        return wrapped
      end
    end
    return addr
  end

  local function dump_army_buttons(root)
    if not debug_enabled() then
      return
    end
    if root == nil or env.find_uicomponent == nil then
      return
    end
    debug_trace("dump api UIComponent=" .. type(env.UIComponent) .. " find_uic=" .. type(env.find_uicomponent))
    local candidate_ids = {
      "button_nurgle_mercenaries", "button_recruitment", "mercenary_recruitment_button_container",
      "button_dechala_units", "button_renown", "button_detachments", "button_allied_recruitment",
      "button_blessed_spawn_pool", "button_imperial_supplies_pool", "button_contained_army_panel",
      "button_navy_panel", "button_army_panel", "button_setrapy", "button_raise_dead",
      "button_mercenaries", "button_great_maw", "button_deploy_camp", "button_summon_disciple_army",
      "button_flesh_lab_pool", "button_monster_pen_pool", "button_warbands_upgrade",
      "button_meat_transfer", "button_unit_banners", "button_purchase_unit_upgrades",
      "button_motherland", "button_twitch_unit_raffle", "button_devastation",
      "button_temple_of_ulric_army_rituals",
    }
    for i = 1, #candidate_ids do
      local id = candidate_ids[i]
      local ok_find, comp = pcall(function()
        return env.find_uicomponent(root, "hud_center_docker", "hud_center", id)
      end)
      if ok_find and comp ~= nil then
        local vis_tree = read_method(comp, "Visible", false, true) == true
        local vis_raw = read_method(comp, "Visible", nil)
        local st = read_method(comp, "CurrentState", "")
        if vis_tree or tostring(id):match("renown") or tostring(id):match("mercenar") then
          debug_trace("dump cand id=" .. tostring(id) .. " visible=" .. tostring(vis_tree)
            .. " raw=" .. tostring(vis_raw) .. " state=" .. tostring(st))
        end
      end
    end
    local group = nil
    local group_paths = {
      { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army" },
      { "hud_center", "small_bar", "button_group_army" },
      { "button_group_army" },
    }
    for pi = 1, #group_paths do
      local ok, found = pcall(function()
        return env.find_uicomponent(root, unpack_fn(group_paths[pi]))
      end)
      if ok and found ~= nil then
        group = found
        break
      end
    end
    if group ~= nil then
      local count = tonumber(read_method(group, "ChildCount", 0)) or 0
      debug_trace("dump group=found id=" .. safe_comp_id(group)
        .. " visible=" .. tostring(read_method(group, "Visible", false, true))
        .. " children=" .. tostring(count))
      for i = 0, count - 1 do
        local ok_f, addr = pcall(function()
          return group:Find(i)
        end)
        if ok_f and addr ~= nil then
          local child = wrap_child(group, addr)
          debug_trace("dump child[" .. tostring(i) .. "] addr_type=" .. type(addr)
            .. " comp_type=" .. type(child) .. " id=" .. safe_comp_id(child)
            .. " visible=" .. tostring(read_method(child, "Visible", false, true))
            .. " raw=" .. tostring(read_method(child, "Visible", nil))
            .. " state=" .. tostring(read_method(child, "CurrentState", "")))
        end
      end
    else
      debug_trace("dump group=not_found")
    end
    -- 兜底递归扫描 hud_campaign 下名字含 renown / mercenary 的组件，定位真正可见实例
    local ok_hud, hud = pcall(function()
      return env.find_uicomponent(root, "hud_campaign")
    end)
    if not ok_hud or hud == nil then
      return
    end
    local visited = 0
    local function walk(uic, depth)
      if uic == nil or depth > 8 or visited > 4000 then
        return
      end
      visited = visited + 1
      local cid = safe_comp_id(uic)
      local low = cid:lower()
      if low:match("renown") or low:match("mercenary") then
        debug_trace("dump tree id=" .. cid .. " depth=" .. tostring(depth)
          .. " visible=" .. tostring(read_method(uic, "Visible", false, true))
          .. " raw=" .. tostring(read_method(uic, "Visible", nil))
          .. " state=" .. tostring(read_method(uic, "CurrentState", "")))
      end
      local ok_c, cc = pcall(function()
        return uic:ChildCount()
      end)
      cc = ok_c and tonumber(cc) or 0
      for i = 0, cc - 1 do
        local ok_ch, addr = pcall(function()
          return uic:Find(i)
        end)
        if ok_ch and addr ~= nil then
          walk(wrap_child(uic, addr), depth + 1)
        end
      end
    end
    walk(hud, 0)
  end

  local max_attempts = 10
  local poll_interval = 0.15
  local SELECT_RETRY_EVERY = 3

  local function notify_failure(sel_failed, state_disabled)
    if sel_failed then
      call_cb(on_status, "status_recruit_select_failed")
    elseif state_disabled then
      if native_button_id == "button_renown" then
        call_cb(on_status, "status_no_elite_available")
      else
        call_cb(on_status, "status_recruit_disabled")
      end
    elseif native_button_id == "button_renown" then
      call_cb(on_status, "status_no_elite_available")
    else
      call_cb(on_status, "status_recruit_unavailable")
    end
    call_cb(on_refresh)
  end

  local function schedule_try(fn, delay)
    local function guarded_fn()
      if my_session ~= recruit_session_id then
        return
      end
      local ok, err = pcall(fn)
      if not ok then
        log("recruit callback error: " .. tostring(err))
        if my_session == recruit_session_id then
          notify_failure(false, false)
        end
      end
    end
    local cm = env.cm
    if cm ~= nil and type(cm.callback) == "function" then
      local ok = pcall(function()
        cm:callback(guarded_fn, delay)
      end)
      if ok then
        return
      end
    end
    defer(guarded_fn)
  end

  local function read_selected_cqi()
    local cuim = env.cuim
    if cuim == nil or type(cuim.get_char_selected_cqi) ~= "function" then
      return nil, false
    end
    local ok, val = pcall(function()
      return cuim:get_char_selected_cqi()
    end)
    if ok then
      return tonumber(val), true
    end
    return nil, false
  end

  -- 原版按钮入口：从 ui_root 查找并优先返回 Visible(true) 的实例。
  -- 精英招募实际可见按钮是 button_group_army → mercenary_recruitment_button_container
  -- 下动态生成的 button_mercenary_recruit_renown，旧 button_renown 保留为回退。
  local function find_native_button(root)
    if root == nil or env.find_uicomponent == nil then
      return nil, 0, nil
    end
    local candidate_ids = { native_button_id }
    if native_button_id == "button_renown" then
      candidate_ids = { "button_mercenary_recruit_renown", "button_renown" }
    end
    local paths = {
      { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army", "mercenary_recruitment_button_container", "%ID%" },
      { "hud_center_docker", "hud_center", "mercenary_recruitment_button_container", "%ID%" },
      { "hud_center_docker", "hud_center", "%ID%" },
      { "hud_campaign", "hud_center", "button_group_army", "%ID%" },
      { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army", "%ID%" },
      { "%ID%" },
    }
    local fallback_btn, fallback_path, fallback_id = nil, 0, nil
    for ci = 1, #candidate_ids do
      local target_id = candidate_ids[ci]
      for pi = 1, #paths do
        local template = paths[pi]
        local path = {}
        for i = 1, #template do
          path[i] = template[i] == "%ID%" and target_id or template[i]
        end
        local ok_find, found = pcall(function()
          return env.find_uicomponent(root, unpack_fn(path))
        end)
        if ok_find and found ~= nil then
          if read_method(found, "Visible", false, true) == true then
            return found, pi, target_id
          end
          if fallback_btn == nil then
            fallback_btn, fallback_path, fallback_id = found, pi, target_id
          end
        end
      end
    end
    return fallback_btn, fallback_path, fallback_id
  end

  local attempt = 0
  local dumped = false
  local last_select_attempt = 0
  local function try_click()
    if my_session ~= recruit_session_id then
      return
    end
    attempt = attempt + 1
    local core = env.core
    local root = nil
    if core ~= nil and type(core.get_ui_root) == "function" then
      local ok_root, root_val = pcall(function()
        return core:get_ui_root()
      end)
      if ok_root then
        root = root_val
      end
    end
    local btn, path_idx, resolved_id = find_native_button(root)
    local visible = false
    if btn ~= nil then
      visible = read_method(btn, "Visible", false, true) == true
    end
    local state = btn ~= nil and read_method(btn, "CurrentState", "") or ""
    local state_unavailable = state == "inactive" or state == "locked" or state == "disabled"
    local selected, has_sel_api = read_selected_cqi()
    local sel_match = true
    if has_sel_api then
      sel_match = selected == char_cqi
      if not sel_match and attempt < max_attempts
        and (attempt - last_select_attempt) >= SELECT_RETRY_EVERY then
        last_select_attempt = attempt
        select_character()
      end
    end
    local info = "char=" .. tostring(char_cqi) .. " button=" .. tostring(native_button_id)
      .. " resolved=" .. tostring(resolved_id)
      .. " attempt=" .. tostring(attempt) .. "/" .. tostring(max_attempts)
      .. " path=" .. tostring(path_idx)
      .. " selected=" .. tostring(selected)
      .. " found=" .. tostring(btn ~= nil) .. " visible=" .. tostring(visible)
      .. " state=" .. tostring(state)
    if not dumped and debug_enabled() and native_button_id == "button_renown" and (btn == nil or not visible) then
      dumped = true
      debug_trace("dump start found=" .. tostring(btn ~= nil)
        .. " id=" .. tostring(btn ~= nil and safe_comp_id(btn) or "-")
        .. " visible=" .. tostring(visible)
        .. " raw=" .. tostring(btn ~= nil and read_method(btn, "Visible", nil) or nil))
      dump_army_buttons(root)
    end
    if btn ~= nil and visible and sel_match and not state_unavailable then
      debug_trace(info .. " click")
      call_cb(on_close)
      if my_session ~= recruit_session_id then
        return
      end
      local ok_click, click_res = pcall(function()
        return btn:SimulateLClick()
      end)
      if ok_click and click_res ~= false then
        return
      end
      debug_trace(info .. " click_failed err=" .. tostring(click_res))
    end
    if attempt < max_attempts then
      debug_trace(info .. " retry")
      schedule_try(try_click, poll_interval)
      return
    end
    debug_trace(info .. " failed")
    notify_failure(has_sel_api and not sel_match, state_unavailable)
  end

  schedule_try(try_click, 0.1)
end


-- 整军裁撤：调用 state 数据层执行裁撤，并联动取消军团指令、按目标取消模板招募、清理业务状态
function M.disband_force(mf_cqi, char_cqi)
  local mf = tonumber(mf_cqi) or 0
  local char = tonumber(char_cqi) or 0
  if state_ref == nil or type(state_ref.disband_force) ~= "function" then
    return false, { err_key = "err_disband_failed" }
  end
  local ok_d, res_d, info_d = pcall(state_ref.disband_force, mf, char)
  if not ok_d then
    log("disband_force error: " .. tostring(res_d))
    return false, { err_key = "err_disband_failed" }
  end
  if res_d ~= true then
    local err_key = "err_disband_failed"
    if type(info_d) == "string" and info_d ~= "" then
      err_key = info_d
    end
    return false, { err_key = err_key }
  end
  M.cancel_recruit()
  local info = type(info_d) == "table" and info_d or {}
  if info.legion_id ~= nil and orders_ref ~= nil and type(orders_ref.cancel_legion) == "function" then
    pcall(orders_ref.cancel_legion, info.legion_id)
  end
  local template_cancelled = false
  if templates_ref ~= nil and type(templates_ref.cancel_for_force) == "function" then
    local ok_c, cancelled = pcall(templates_ref.cancel_for_force, info.mf_cqi or mf)
    template_cancelled = ok_c and cancelled == true
  end
  if type(state_ref.reconcile_state) == "function" then
    pcall(state_ref.reconcile_state)
  end
  local legion_name = nil
  if info.legion_id ~= nil and type(state_ref.get_legion) == "function" then
    local ok_l, legion = pcall(state_ref.get_legion, info.legion_id)
    if ok_l and type(legion) == "table" and type(legion.name) == "string" and legion.name ~= "" then
      legion_name = legion.name
    end
  end
  return true, {
    legion_id = info.legion_id,
    legion_name = legion_name,
    template_cancelled = template_cancelled,
  }
end

return M
