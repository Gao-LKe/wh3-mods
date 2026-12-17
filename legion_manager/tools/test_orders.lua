-- 军团管理 指令引擎离线单元测试（纯 Lua，配合 tools/run_lua.py 运行）
-- 覆盖 8 组纯军团指令与新算法用例；返回失败用例数（0 全部通过）。

local this = debug.getinfo(1, "S").source
if this:sub(1, 1) == "@" then
  this = this:sub(2)
end
local root = this:match("^(.*)[/\\]tools[/\\][^/\\]+$") or "."
root = root:gsub("\\", "/")
package.path = root .. "/src/?.lua;" .. package.path

local state = require("script/legion_manager/state")
local orders = require("script/legion_manager/orders")

local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then
    passed = passed + 1
  else
    failed = failed + 1
    print("[FAIL] " .. name .. (detail ~= nil and (" :: " .. tostring(detail)) or ""))
  end
end
local function eq(name, actual, expected)
  check(name, actual == expected, "expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
end
local function section(title)
  print("== " .. title .. " ==")
end
local function contains_status(w, key)
  for i = 1, #w.statuses do
    if w.statuses[i] == key then return true end
  end
  return false
end
local function count_listeners(w)
  local n = 0
  for key in pairs(w.listeners) do
    if key ~= "legion_manager_orders_leader_move" and key ~= "legion_manager_orders_leader_stance" then n = n + 1 end
  end
  return n
end
local function count_map(m)
  local n = 0
  for _ in pairs(m) do n = n + 1 end
  return n
end
local function has_listener(w, key)
  return w.listeners[key] ~= nil
end
local function pos_key(x, y)
  return tostring(math.floor((x or 0) + 0.5)) .. ":" .. tostring(math.floor((y or 0) + 0.5))
end

-- =====================================================================
-- Mock WH3 世界
-- =====================================================================
local World = {}
local function new_world()
  return {
    now = 0, timers = {}, timer_seq = 0, listeners = {},
    factions = {}, regions = {}, region_defs = {}, region_objs = {},
    forces = {}, force_defs = {}, force_objs = {},
    char_defs = {}, char_objs = {}, faction_objs = {},
    moves = {}, attacks = {}, region_attacks = {}, enables = {}, stance_calls = {},
    blocked_stances = {},
    movement_monitors = {}, halt_monitors = {}, moving = {},
    blocked = {}, blocked_hits = {}, cco_names = {}, unit_tiers = {}, statuses = {}, reach_range_sq = 40 * 40, turn_number = 1,
    player_key = "player", loc = {}, cm = {}, core = {}, common = {},
  }
end

function World.get_faction(self, key)
  if key == nil then return nil end
  local cached = self.faction_objs[key]
  if cached ~= nil then return cached end
  local def = self.factions[key]
  if def == nil then return nil end
  local w = self
  local o = {}
  function o:name() return def.key end
  function o:is_human() return def.human == true end
  function o:is_null_interface() return false end
  function o:at_war_with(other)
    if other == nil then return false end
    local ok, other_key = pcall(function() return other:name() end)
    if not ok or other_key == nil then return false end
    return def.at_war[other_key] == true
  end
  function o:factions_at_war_with()
    local arr = {}
    for other_key in pairs(def.at_war) do
      local obj = w:get_faction(other_key)
      if obj ~= nil then arr[#arr + 1] = obj end
    end
    table.sort(arr, function(a, b) return a:name() < b:name() end)
    return w:make_list(arr)
  end
  function o:region_list()
    local arr = {}
    for i = 1, #w.regions do
      local r = w.regions[i]
      if r.owner == def.key then arr[#arr + 1] = w:get_region(r.key) end
    end
    return w:make_list(arr)
  end
  function o:military_force_list()
    local arr = {}
    for i = 1, #w.forces do
      local f = w.forces[i]
      if f.faction == def.key then arr[#arr + 1] = w:get_force(f.cqi) end
    end
    table.sort(arr, function(a, b) return a:command_queue_index() < b:command_queue_index() end)
    return w:make_list(arr)
  end
  self.faction_objs[key] = o
  return o
end

function World.get_region(self, key)
  if key == nil then return nil end
  local cached = self.region_objs[key]
  if cached ~= nil then return cached end
  local def = self.region_defs[key]
  if def == nil then return nil end
  local w = self
  local o = {}
  function o:name() return def.key end
  function o:province_name() return def.province end
  function o:owning_faction()
    if def.owner == nil then return nil end
    return w:get_faction(def.owner)
  end
  function o:is_abandoned() return def.abandoned == true end
  function o:is_province_capital() return def.capital == true end
  function o:is_visible_to_faction(key) return w:region_visible(def, key) end
  function o:settlement()
    return {
      logical_position_x = function()
        if def.no_logical == true then return nil end
        if def.logical_x ~= nil then return def.logical_x end
        return def.x or 0
      end,
      logical_position_y = function()
        if def.no_logical == true then return nil end
        if def.logical_y ~= nil then return def.logical_y end
        return def.y or 0
      end,
      display_position_x = function() return def.x or 0 end,
      display_position_y = function() return def.y or 0 end,
      is_visible_to_faction = function(_, key) return w:region_visible(def, key) end,
    }
  end
  function o:adjacent_region_list()
    local arr = {}
    local adj = def.adjacent or {}
    for i = 1, #adj do
      local r = w:get_region(adj[i])
      if r ~= nil then arr[#arr + 1] = r end
    end
    return w:make_list(arr)
  end
  self.region_objs[key] = o
  return o
end

function World.get_force(self, cqi)
  local cached = self.force_objs[cqi]
  if cached ~= nil then return cached end
  local def = self.force_defs[cqi]
  if def == nil then return nil end
  local w = self
  local o = {}
  function o:command_queue_index() return def.cqi end
  function o:cqi() return def.cqi end
  function o:has_general() return def.general ~= nil end
  function o:is_armed_citizenry() return def.citizenry == true end
  function o:faction() return w:get_faction(def.faction) end
  function o:general_character()
    if def.general == nil then return nil end
    return w:get_char(def.general)
  end
  function o:unit_list() return w:make_list(def.units or {}) end
  function o:character_list()
    local arr = {}
    if def.general ~= nil then arr[#arr + 1] = w:get_char(def.general) end
    local heroes = def.heroes or {}
    for i = 1, #heroes do
      local hero = w:get_char(heroes[i])
      if hero ~= nil then arr[#arr + 1] = hero end
    end
    return w:make_list(arr)
  end
  function o:strength() return def.strength or 0 end
  function o:upkeep() return def.upkeep or 0 end
  function o:active_stance() return def.stance or "MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT" end
  function o:can_activate_stance(stance)
    if w.blocked_stances[stance] then return false end
    return true
  end
  self.force_objs[cqi] = o
  return o
end

function World.get_char(self, cqi_or_def)
  local def = type(cqi_or_def) == "table" and cqi_or_def or self.char_defs[cqi_or_def]
  if def == nil then return nil end
  local cached = self.char_objs[def.cqi]
  if cached ~= nil then return cached end
  local w = self
  local o = {}
  function o:cqi() return def.cqi end
  function o:command_queue_index() return def.cqi end
  function o:has_region() return def.region_key ~= nil end
  function o:region()
    if def.region_key == nil then return nil end
    return w:get_region(def.region_key)
  end
  function o:is_visible_to_faction(key) return w:char_visible(def, key) end
  function o:action_points_remaining_percent() return def.ap or 0 end
  function o:logical_position_x()
    if def.no_logical == true then return nil end
    if def.logical_x ~= nil then return def.logical_x end
    return def.x or 0
  end
  function o:logical_position_y()
    if def.no_logical == true then return nil end
    if def.logical_y ~= nil then return def.logical_y end
    return def.y or 0
  end
  function o:display_position_x() return def.x or 0 end
  function o:display_position_y() return def.y or 0 end
  function o:in_settlement() return def.in_settlement == true end
  function o:get_forename() return def.forename or ("fore" .. tostring(def.cqi)) end
  function o:get_surname() return def.surname or ("sur" .. tostring(def.cqi)) end
  function o:is_wounded() return def.wounded == true end
  function o:rank() return def.rank or 1 end
  function o:military_force()
    if def.force_cqi == nil then return nil end
    return w:get_force(def.force_cqi)
  end
  function o:can_reach_position_in_stance(x, y, stance)
    if w.reach_fn ~= nil then
      return w.reach_fn(def, x, y, stance)
    end
    local px, py = def.x or 0, def.y or 0
    local dx, dy = px - (x or 0), py - (y or 0)
    return dx * dx + dy * dy <= (w.reach_range_sq or (40 * 40))
  end
  self.char_objs[def.cqi] = o
  return o
end

function World.make_list(self, items)
  local list = { items = items }
  function list:num_items() return #items end
  function list:item_at(index) return items[index + 1] end
  function list:item(index) return items[index + 1] end
  return list
end

function World.region_visible(self, def, key)
  if def.visible_to ~= nil then return def.visible_to == key end
  if def.visible ~= nil then return def.visible == true end
  return true
end

function World.char_visible(self, def, key)
  if def.visible_to ~= nil then return def.visible_to == key end
  if def.visible ~= nil then return def.visible == true end
  return true
end

function World.add_faction(self, key, opts)
  opts = opts or {}
  self.factions[key] = { key = key, human = opts.human == true, at_war = {} }
  self.faction_objs[key] = nil
end

function World.set_at_war(self, a, b)
  self.factions[a].at_war[b] = true
  self.factions[b].at_war[a] = true
end

function World.add_region(self, key, def)
  def.key = key
  self.regions[#self.regions + 1] = def
  self.region_defs[key] = def
  self.region_objs[key] = nil
  return def
end

function World.add_char(self, def)
  self.char_defs[def.cqi] = def
  self.char_objs[def.cqi] = nil
  return def
end

function World.add_force(self, def)
  if def.units == nil then def.units = {} end
  if type(def.general) == "table" then
    def.general.force_cqi = def.cqi
  end
  self.forces[#self.forces + 1] = def
  self.force_defs[def.cqi] = def
  self.force_objs[def.cqi] = nil
  return def
end

function World.remove_force(self, cqi)
  self.force_defs[cqi] = nil
  self.force_objs[cqi] = nil
  for i = #self.forces, 1, -1 do
    if self.forces[i].cqi == cqi then table.remove(self.forces, i) end
  end
end

function World.set_char_pos(self, cqi, x, y)
  local def = self.char_defs[cqi]
  if def ~= nil then def.x, def.y = x, y end
end

function World.set_blocked(self, x, y)
  self.blocked[pos_key(x, y)] = true
end

function World.add_timer(self, fn, ms, name)
  self.timer_seq = self.timer_seq + 1
  self.timers[#self.timers + 1] = { id = self.timer_seq, due = self.now + (ms or 0), fn = fn, name = name }
end

function World.advance(self, ms)
  local target = self.now + (ms or 0)
  while true do
    local picked = nil
    for i = 1, #self.timers do
      local t = self.timers[i]
      if t.due <= target and (picked == nil or t.due < picked.due or (t.due == picked.due and t.id < picked.id)) then
        picked = t
      end
    end
    if picked == nil then break end
    for i = #self.timers, 1, -1 do
      if self.timers[i] == picked then table.remove(self.timers, i) break end
    end
    if picked.due > self.now then self.now = picked.due end
    pcall(picked.fn)
  end
  if target > self.now then self.now = target end
end

function World.init_cm(self)
  local w = self
  function w.cm:get_local_faction_name() return w.player_key end
  function w.cm:get_faction(key) return w:get_faction(key) end
  function w.cm:get_region(key) return w:get_region(key) end
  function w.cm:get_military_force_by_cqi(cqi)
    local n = tonumber(cqi)
    if n == nil then return nil end
    return w:get_force(n)
  end
  function w.cm:char_lookup_str(value)
    local n = tonumber(value)
    if n == nil then return nil end
    return "character_cqi:" .. tostring(n)
  end
  function w.cm:enable_movement_for_character(char_str)
    w.enables[#w.enables + 1] = char_str
  end
  function w.cm:move_to(char_str, x, y)
    local cqi = type(char_str) == "string" and tonumber(char_str:match("^character_cqi:(%-?%d+)$")) or nil
    local rx, ry = x, y
    if cqi ~= nil then
      local cdef = w.char_defs[cqi]
      if cdef ~= nil then
        local ox, oy = cdef.x or 0, cdef.y or 0
        local dx, dy = (x or 0) - ox, (y or 0) - oy
        local dist = math.sqrt(dx * dx + dy * dy)
        local maxd = math.sqrt(w.reach_range_sq or (40 * 40))
        if dist > maxd + 0.001 then
          local limit = maxd - 0.0001
          rx = ox + dx / dist * limit
          ry = oy + dy / dist * limit
        end
      end
    end
    w.moves[#w.moves + 1] = { char_str = char_str, cqi = cqi, x = rx, y = ry, req_x = x, req_y = y }
    if cqi ~= nil and w.blocked[pos_key(x, y)] then
      w.blocked_hits[#w.blocked_hits + 1] = { cqi = cqi, x = x, y = y }
      w.moving[cqi] = false
      return
    end
    if cqi ~= nil then
      local def = w.char_defs[cqi]
      if def ~= nil then def.x, def.y = rx, ry end
      w.moving[cqi] = true
    end
  end
  function w.cm:attack(attacker, defender, siege, ignore)
    w.attacks[#w.attacks + 1] = { attacker = attacker, defender = defender, siege = siege, ignore = ignore }
  end
  function w.cm:attack_region(attacker, region_key, siege)
    w.region_attacks[#w.region_attacks + 1] = { attacker = attacker, region = region_key, siege = siege }
  end
  function w.cm:force_character_force_into_stance(char_str, stance)
    local cqi = type(char_str) == "string" and tonumber(char_str:match("^character_cqi:(%-?%d+)$")) or nil
    w.stance_calls[#w.stance_calls + 1] = { char_str = char_str, cqi = cqi, stance = stance }
    if cqi ~= nil then
      local cdef = w.char_defs[cqi]
      if cdef ~= nil and cdef.force_cqi ~= nil then
        local fdef = w.force_defs[cdef.force_cqi]
        if fdef ~= nil then
          fdef.stance = stance
        end
      end
    end
  end
  function w.cm:notify_on_character_movement(process, cqi, callback)
    w.movement_monitors[process] = { cqi = cqi, callback = callback }
  end
  function w.cm:stop_notify_on_character_movement(process)
    w.movement_monitors[process] = nil
  end
  function w.cm:notify_on_character_halt(cqi, callback)
    local arr = w.halt_monitors[cqi]
    if arr == nil then arr = {} w.halt_monitors[cqi] = arr end
    arr[#arr + 1] = callback
  end
  function w.cm:stop_notify_on_character_halt(cqi)
    w.halt_monitors[cqi] = nil
  end
  function w.cm:is_character_moving(cqi, moving_cb, not_moving_cb)
    if w.moving[cqi] then
      if moving_cb ~= nil then moving_cb() end
    elseif not_moving_cb ~= nil then
      not_moving_cb()
    end
  end
  function w.cm:real_callback(fn, ms, name) w:add_timer(fn, ms, name) end
  function w.cm:callback(fn, seconds, name) w:add_timer(fn, (seconds or 0) * 1000, name) end
  function w.cm:remove_real_callback(name)
    for i = #w.timers, 1, -1 do
      if w.timers[i].name == name then table.remove(w.timers, i) end
    end
  end
  function w.cm:remove_callback(name) w.cm:remove_real_callback(name) end

  local rm = {}
  function rm:region_list()
    local arr = {}
    for i = 1, #w.regions do arr[#arr + 1] = w:get_region(w.regions[i].key) end
    return w:make_list(arr)
  end
  local world = {}
  function world:region_manager() return rm end
  local model = {}
  function model:world() return world end
  function model:turn_number() return w.turn_number or 1 end
  function model:character_can_reach_character(src, tgt)
    local sx, sy = src:logical_position_x(), src:logical_position_y()
    local tx, ty = tgt:logical_position_x(), tgt:logical_position_y()
    local dx, dy = (sx or 0) - (tx or 0), (sy or 0) - (ty or 0)
    return dx * dx + dy * dy <= (w.reach_range_sq or (40 * 40))
  end
  function model:character_can_reach_settlement(src, settlement)
    local sx, sy = src:logical_position_x(), src:logical_position_y()
    local tx = settlement:logical_position_x()
    local ty = settlement:logical_position_y()
    local dx, dy = (sx or 0) - (tx or 0), (sy or 0) - (ty or 0)
    return dx * dx + dy * dy <= (w.reach_range_sq or (40 * 40))
  end
  function w.cm:model() return model end
end

function World.fire_halt(self, cqi)
  self.moving[cqi] = false
  local arr = self.halt_monitors[cqi]
  self.halt_monitors[cqi] = nil
  if arr ~= nil then
    for i = 1, #arr do pcall(arr[i]) end
  end
end

function World.init_core(self)
  local w = self
  function w.core:add_listener(key, event, condition, callback, persistent)
    w.listeners[key] = { event = event, condition = condition, callback = callback, persistent = persistent }
  end
  function w.core:remove_listener(key) w.listeners[key] = nil end
end

function World.trigger_event(self, event, context)
  local keys = {}
  for key, listener in pairs(self.listeners) do
    if listener.event == event then keys[#keys + 1] = key end
  end
  table.sort(keys)
  for i = 1, #keys do
    local listener = self.listeners[keys[i]]
    if listener ~= nil then
      local ok, pass = pcall(listener.condition, context)
      if ok and pass then pcall(listener.callback, context) end
    end
  end
end

function World.force_details(self)
  local list, set = {}, {}
  for i = 1, #self.forces do
    local def = self.forces[i]
    if def.faction == self.player_key and def.general ~= nil and def.citizenry ~= true then
      local g = def.general
      list[#list + 1] = {
        mf_cqi = def.cqi, char_cqi = g.cqi,
        leader_name = self.cco_names[tostring(g.cqi)] or "",
        portrait_path = "", unit_count = #(def.units or {}), unit_capacity = 20,
        strength = def.strength or 0, upkeep = def.upkeep or 0, ap_percent = g.ap or 0,
        province_key = g.region_key or "", province_name = "",
        pos_x = g.x or 0, pos_y = g.y or 0, display_x = g.x or 0, display_y = g.y or 0, stance = def.stance or "",
      }
      set[def.cqi] = true
    end
  end
  return list, set
end

local function create_world()
  local w = new_world()
  setmetatable(w, { __index = World })
  w:init_cm()
  w:init_core()
  w.common.get_localised_string = function(key) return w.loc[key] end
  w.common.get_context_value = function(kind, key, field)
    if kind == "CcoMainUnitRecord" and field == "Tier" then
      return w.unit_tiers[tostring(key)]
    end
    return nil
  end
  return w
end

local function bind(w)
  if orders.is_busy() then orders.cancel_queue() end
  w.statuses = {}
  state.set_env({ cm = w.cm, common = w.common, cco = function(k, i) return { Call = function() return w.cco_names[tostring(i)] or "" end } end, out = function() end })
  state.set_force_provider(function() return w:force_details() end)
  orders.set_env({ cm = w.cm, core = w.core, common = w.common, cco = function(k, i) return { Call = function() return w.cco_names[tostring(i)] or "" end } end, out = function() end })
  orders.init(state, function(status) w.statuses[#w.statuses + 1] = status end)
  state.reset("player")
end

local function make_legion(leader_mf, member_mfs)
  local id = state.create_legion("测试军团", leader_mf)
  for i = 1, #member_mfs do state.add_member(id, member_mfs[i]) end
  return id
end

-- 标准世界：玩家 501/502/503，敌方 900；行省 p_home / p_away
local function standard_world()
  local w = create_world()
  w:add_faction("player", { human = true })
  w:add_faction("enemy", {})
  w:set_at_war("player", "enemy")
  w:add_region("r_home", { province = "p_home", owner = "player", capital = true, x = 10, y = 10, adjacent = { "r_enemy" } })
  w:add_region("r_away", { province = "p_away", owner = "player", capital = true, x = 60, y = 60 })
  w:add_region("r_enemy", { province = "p_home", owner = "enemy", capital = true, x = 15, y = 15 })
  w:add_char({ cqi = 1001, x = 10, y = 10, ap = 100, region_key = "r_home", forename = "Leader" })
  w:add_char({ cqi = 2002, x = 20, y = 20, ap = 100, region_key = "r_home", forename = "Member1" })
  w:add_char({ cqi = 2003, x = 30, y = 30, ap = 100, region_key = "r_home", forename = "Member2" })
  w:add_char({ cqi = 1900, x = 15, y = 15, ap = 100, region_key = "r_enemy", forename = "EnemyLord" })
  w:add_force({ cqi = 501, faction = "player", general = w.char_defs[1001], units = { {}, {}, {} } })
  w:add_force({ cqi = 502, faction = "player", general = w.char_defs[2002], units = { {}, {} } })
  w:add_force({ cqi = 503, faction = "player", general = w.char_defs[2003], units = { {} } })
  w.loc["provinces_onscreen_p_home"] = "Home Province"
  w.loc["provinces_onscreen_p_away"] = "Away Province"
  w.loc["factions_screen_name_enemy"] = "Enemy Faction"
  w.cco_names["1900"] = "Enemy Lord"
  return w
end

local function make_unit(w, key, tier, exp)
  w.unit_tiers[key] = tier or 1
  return {
    unit_key = function() return key end,
    experience_level = function() return exp or 0 end,
    unit_class = function() return "inf" end,
    unit_category = function() return "infantry" end,
  }
end

local function add_enemy_force(w, opts)
  opts = opts or {}
  local ch = opts.char or w.char_defs[1900]
  if opts.visible ~= nil then ch.visible = opts.visible end
  if opts.x ~= nil then ch.x = opts.x end
  if opts.y ~= nil then ch.y = opts.y end
  if opts.region_key ~= nil then ch.region_key = opts.region_key end
  if opts.in_settlement ~= nil then ch.in_settlement = opts.in_settlement end
  w:add_force({ cqi = opts.cqi or 900, faction = opts.faction or "enemy", general = ch, units = opts.units or { {}, {}, {}, {} }, strength = opts.strength })
  return w.force_defs[opts.cqi or 900]
end

local function dist_sq(ax, ay, bx, by)
  local dx, dy = (ax or 0) - (bx or 0), (ay or 0) - (by or 0)
  return dx * dx + dy * dy
end

local function finish_halts(w, advance_ms)
  w:fire_halt(1001)
  w:advance(advance_ms or 200)
end

-- =====================================================================
-- 1. 默认跟随主帅 order_follow_legion
-- =====================================================================
section("1. order_follow_legion")

do
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  w:set_char_pos(2003, 10, 35)
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  eq("default leader directive none", state.get_effective_directive(501).mode, "none")
  eq("default escort directive follow", state.get_effective_directive(502).mode, "follow")

  local ok, msg = orders.order_follow_legion(lid)
  eq("follow ok", ok, true)
  eq("follow msg", msg, "ok_follow")
  eq("follow first move escort", w.moves[1] and w.moves[1].cqi, 2002)
  eq("follow first move uses lookup", w.moves[1].char_str, "character_cqi:2002")
  check("escort1 lands in R2 ring", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= 9 and dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) >= 1)
  w:fire_halt(2002)
  w:advance(200)
  eq("follow second move escort", w.moves[2] and w.moves[2].cqi, 2003)
  check("escort2 lands in R2 ring", dist_sq(w.moves[2].x, w.moves[2].y, 10, 10) <= 9)
  check("escort landing spots distinct", pos_key(w.moves[1].x, w.moves[1].y) ~= pos_key(w.moves[2].x, w.moves[2].y))
  w:fire_halt(2003)
  w:advance(200)
  eq("follow queue done", orders.is_busy(), false)
end

do
  -- 3 格内免移动
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 12, 12)
  bind(w)
  local lid = make_legion(501, { 502 })
  local ok, msg = orders.order_follow_legion(lid)
  eq("within 3 cells ok", ok, true)
  eq("within 3 cells msg", msg, "ok_follow")
  eq("within 3 cells no move", #w.moves, 0)
  eq("within 3 cells not busy", orders.is_busy(), false)
end

do
  -- 回合开始默认态 none 自动让散落副队靠拢
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 35)
  bind(w)
  local lid = make_legion(501, { 502 })
  local actions = orders.on_player_turn_start()
  eq("turn start follow actions", actions, 1)
  eq("turn start follow move count", #w.moves, 1)
  eq("turn start follow move escort", w.moves[1].cqi, 2002)
  check("turn start follow lands near leader", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= 9)
  w:fire_halt(2002)
  w:advance(200)
  eq("turn start follow done", orders.is_busy(), false)
end

do
  -- 无 AP 时不移动，指令保留
  local w = standard_world()
  w.char_defs[2002].ap = 0
  bind(w)
  local lid = make_legion(501, { 502 })
  local ok, msg = orders.order_follow_legion(lid)
  eq("no AP ok", ok, true)
  eq("no AP msg", msg, "ok_follow")
  eq("no AP no move", #w.moves, 0)
  eq("no AP effective follow", state.get_effective_directive(502).mode, "follow")
  eq("no AP not busy", orders.is_busy(), false)
end

do
  -- 跟随同样走底层「向目标移动」：环点本回合不可达时，有界圆扩展取可达前沿点
  local w = standard_world()
  w.reach_range_sq = 16 * 16
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_follow_legion(lid)
  eq("follow ap-limited escort moves", w.moves[1] and w.moves[1].cqi, 2002)
  check("follow ap-limited requested point reachable", dist_sq(w.moves[1].req_x, w.moves[1].req_y, 35, 10) <= w.reach_range_sq)
  check("follow ap-limited requested closer to leader", dist_sq(w.moves[1].req_x, w.moves[1].req_y, 10, 10) < dist_sq(35, 10, 10, 10))
  check("follow ap-limited target reachable", dist_sq(w.moves[1].x, w.moves[1].y, 35, 10) <= w.reach_range_sq)
  check("follow ap-limited closer to leader", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) < dist_sq(35, 10, 10, 10))
  orders.cancel_queue()
end

-- =====================================================================
-- 1a. 有界圆扩展 Move 算法与障碍/兜底
-- =====================================================================
section("1a. bounded circle-expand move & obstacle fallbacks")

do
  -- 障碍带挡住朝目标直线方向：圆扩展沿偏角找到可达前沿点
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 30, 10)
  w.reach_fn = function(def, x, y)
    local dx, dy = (def.x or 0) - x, (def.y or 0) - y
    if dx * dx + dy * dy > 10 * 10 then return false end
    -- 横向障碍带 y∈[7,13] 挡住所有直线朝向 B 的采样点
    if y >= 7 and y <= 13 then return false end
    return true
  end
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_follow_legion(lid)
  eq("obstacle detour move issued", w.moves[1] and w.moves[1].cqi, 2002)
  local rx, ry = w.moves[1].req_x, w.moves[1].req_y
  eq("obstacle detour point reachable", w.reach_fn(w.char_defs[2002], rx, ry), true)
  check("obstacle detour leaves blocked band", ry <= 6 or ry >= 14, ry)
  check("obstacle detour closer to leader", dist_sq(rx, ry, 10, 10) < dist_sq(30, 10, 10, 10))
  orders.cancel_queue()
end

do
  -- 圆扩展沿路径绕开障碍：竖向障碍墙侧面可达
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  w.reach_fn = function(def, x, y)
    local dx, dy = (def.x or 0) - x, (def.y or 0) - y
    if dx * dx + dy * dy > 16 * 16 then return false end
    -- 竖墙 x∈[18,20], y∈[4,16] 挡住直线方向
    if x >= 18 and x <= 20 and y >= 4 and y <= 16 then return false end
    return true
  end
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_follow_legion(lid)
  eq("wall detour move issued", w.moves[1] and w.moves[1].cqi, 2002)
  local rx, ry = w.moves[1].req_x, w.moves[1].req_y
  eq("wall detour point reachable", w.reach_fn(w.char_defs[2002], rx, ry), true)
  check("wall detour avoids wall", not (rx >= 18 and rx <= 20 and ry >= 4 and ry <= 16), rx .. "," .. ry)
  orders.cancel_queue()
end

do
  -- 彻底不可达：圆扩展受预算/半径上限约束，最终走直线步进兜底
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  w.reach_fn = function() return false end
  bind(w)
  local lid = make_legion(501, { 502 })
  local reach_calls = 0
  local ch = w:get_char(2002)
  local orig_reach = ch.can_reach_position_in_stance
  function ch:can_reach_position_in_stance(x, y, stance)
    reach_calls = reach_calls + 1
    return orig_reach(self, x, y, stance)
  end
  orders.order_follow_legion(lid)
  eq("unreachable fallback move issued", w.moves[1] and w.moves[1].cqi, 2002)
  check("unreachable query count bounded", reach_calls <= 420, reach_calls)
  check("unreachable fallback point closer to leader",
    dist_sq(w.moves[1].req_x, w.moves[1].req_y, 10, 10) < dist_sq(35, 10, 10, 10))
  orders.cancel_queue()
end

do
  -- 兜底候选被引擎拒绝(blocked)后继续尝试下一个兜底候选
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  w.reach_fn = function() return false end
  w:set_blocked(25, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_follow_legion(lid)
  eq("fallback first candidate issued", w.moves[1] and w.moves[1].req_x, 25)
  w:advance(450)
  eq("fallback second candidate after blocked", w.moves[2] and w.moves[2].req_x, 29)
  orders.cancel_queue()
end

do
  -- 可达性接口不可用(nil)：不做圆扩展采样，直接走兜底且查询次数有界
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  local reach_calls = 0
  local ch = w:get_char(2002)
  function ch:can_reach_position_in_stance(x, y, stance)
    reach_calls = reach_calls + 1
    error("reach api unavailable")
  end
  orders.order_follow_legion(lid)
  check("api missing fallback move issued", w.moves[1] ~= nil and w.moves[1].cqi == 2002)
  check("api missing query count bounded", reach_calls <= 32, reach_calls)
  orders.cancel_queue()
end

do
  -- 单点目标（回防省会）路径：不可直达时圆扩展取可达前沿点
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:set_char_pos(1001, 60, 60)
  w.char_defs[1001].region_key = "r_away"
  w.reach_range_sq = 20 * 20
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("defend point move issued", w.moves[1] and w.moves[1].cqi, 1001)
  local rx, ry = w.moves[1].req_x, w.moves[1].req_y
  check("defend point reachable", dist_sq(rx, ry, 60, 60) <= w.reach_range_sq)
  check("defend point closer to capital", dist_sq(rx, ry, 10, 10) < dist_sq(60, 60, 10, 10))
  orders.cancel_queue()
end

-- =====================================================================
-- 1b. 跟随主帅同步姿态（强行军/扎营/劫掠等）
-- =====================================================================
section("1b. follow stance sync")

do
  local RAID = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_LAND_RAID"
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 12, 12)
  w:set_char_pos(2003, 13, 10)
  w.force_defs[501].stance = RAID
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  local ok, msg = orders.order_follow_legion(lid)
  eq("stance follow ok", ok, true)
  eq("stance follow msg", msg, "ok_follow")
  eq("stance follow escort1 synced", w.force_defs[502].stance, RAID)
  eq("stance follow escort2 synced", w.force_defs[503].stance, RAID)
  eq("stance follow no moves", #w.moves, 0)
  eq("stance follow not busy", orders.is_busy(), false)
end

do
  local MARCH = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_MARCH"
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 12, 12)
  w.force_defs[501].stance = MARCH
  bind(w)
  local lid = make_legion(501, { 502 })
  local actions = orders.on_player_turn_start()
  eq("turn start stance actions", actions, 1)
  eq("turn start stance escort synced", w.force_defs[502].stance, MARCH)
end

do
  local CAMP = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_SET_CAMP"
  local DEFAULT = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT"
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  local ctx = { military_force = function() return w:get_force(501) end }
  w.force_defs[501].stance = CAMP
  w:trigger_event("ForceAdoptsStance", ctx)
  eq("stance event escort1 camp", w.force_defs[502].stance, CAMP)
  eq("stance event escort2 camp", w.force_defs[503].stance, CAMP)
  eq("stance event calls", #w.stance_calls, 2)
  w.force_defs[501].stance = DEFAULT
  w:trigger_event("ForceAdoptsStance", ctx)
  eq("stance event back default escort1", w.force_defs[502].stance, DEFAULT)
  eq("stance event back default escort2", w.force_defs[503].stance, DEFAULT)
  state.set_legion_directive(lid, { mode = "attack", target_kind = "force", target_id = 900 })
  local notified = 0
  state.set_on_change(function() notified = notified + 1 end)
  notified = 0
  w.force_defs[501].stance = CAMP
  w:trigger_event("ForceAdoptsStance", ctx)
  eq("stance event non-follow directive still syncs", w.force_defs[502].stance, CAMP)
  check("stance event notifies state change for UI", notified >= 1, notified)
  state.set_on_change(nil)
end

do
  local RAID = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_LAND_RAID"
  local w = standard_world()
  w.blocked_stances[RAID] = true
  w.force_defs[501].stance = RAID
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_follow_legion(lid)
  eq("stance skip when not activatable", #w.stance_calls, 0)
  eq("stance skip keeps default", w.force_defs[502].stance, nil)
end

-- =====================================================================
-- 2. 400ms 起动探针 Fast-Fail 与 8000ms 兜底
-- =====================================================================
section("2. start probe fast-fail & timeout fallback")

do
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  -- 推进方向 (1,0)，副队 slot1 候选依次为 (12,11) 与 (12,9)，封堵首选格
  w:set_blocked(12, 11)
  orders.order_follow_legion(lid)
  eq("blocked first move issued", #w.moves, 1)
  eq("blocked first target x", w.moves[1].x, 12)
  eq("blocked first target y", w.moves[1].y, 11)
  eq("blocked char not moved", w.char_defs[2002].x, 35)
  w:advance(450)
  eq("probe fast-fail switches candidate", #w.moves, 2)
  check("blocked hit recorded", #w.blocked_hits >= 1)
  eq("second candidate escort", w.moves[2].cqi, 2002)
  eq("second candidate x", w.moves[2].x, 12)
  eq("second candidate y", w.moves[2].y, 9)
  w:fire_halt(2002)
  w:advance(200)
  eq("blocked candidate queue done", orders.is_busy(), false)
  eq("blocked no timeout wait", w.now < 1000, true)
end

do
  -- 漏发 halt 的 8000ms 超时兜底
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  w:set_char_pos(2003, 10, 35)
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  orders.order_follow_legion(lid)
  eq("timeout first move", #w.moves, 1)
  w:advance(450)
  eq("timeout probe sees moving and keeps waiting", #w.moves, 1)
  check("still busy before timeout", orders.is_busy())
  w.moving[2002] = false
  w:advance(8000)
  w:advance(200)
  eq("timeout advances to next step", #w.moves, 2)
  eq("timeout next escort", w.moves[2].cqi, 2003)
  orders.cancel_queue()
end

-- =====================================================================
-- 3. 军团驻守 order_garrison_legion
-- =====================================================================
section("3. order_garrison_legion")

do
  -- 省内无敌城且全员已在主帅身边 -> standby
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:set_char_pos(2002, 11, 11)
  bind(w)
  local lid = make_legion(501, { 502 })
  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("garrison standby ok", ok, true)
  eq("garrison standby msg", msg, "ok_garrison")
  eq("garrison directive mode", state.get_legion(lid).directive.mode, "garrison")
  eq("garrison standby no moves", #w.moves, 0)
  eq("garrison standby not busy", orders.is_busy(), false)
  check("garrison standby status", contains_status(w, "orders_standby"))
end

do
  -- 主帅在省内但副队较远 -> 自动收拢副队
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 25, 25)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_garrison_legion(lid, "p_home")
  eq("garrison regroup move escort", w.moves[1] and w.moves[1].cqi, 2002)
  check("garrison regroup near leader", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= 9)
  w:fire_halt(2002)
  w:advance(200)
  eq("garrison regroup done", orders.is_busy(), false)
end

do
  -- 主帅在省外 -> 回防省会，副队围绕主帅新位置跟进
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w.reach_range_sq = 100 * 100
  w.char_defs[1001].region_key = "r_away"
  w.char_defs[1001].x, w.char_defs[1001].y = 60, 60
  w:set_char_pos(2002, 20, 20)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_garrison_legion(lid, "p_home")
  eq("defend leader moves first", w.moves[1] and w.moves[1].cqi, 1001)
  eq("defend leader target x", w.moves[1].x, 10)
  eq("defend leader target y", w.moves[1].y, 10)
  w:fire_halt(1001)
  w:advance(200)
  eq("defend escort follows", w.moves[2] and w.moves[2].cqi, 2002)
  check("defend escort near new leader pos", dist_sq(w.moves[2].x, w.moves[2].y, 10, 10) <= 9)
  w:fire_halt(2002)
  w:advance(200)
  eq("defend done", orders.is_busy(), false)
end

do
  -- 省内有可见敌军 -> 出击
  local w = standard_world()
  add_enemy_force(w, { visible = true })
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("garrison attack ok", ok, true)
  eq("garrison attack msg", msg, "ok_garrison")
  eq("garrison attack dispatched", #w.attacks, 1)
  eq("garrison attack attacker", w.attacks[1] and w.attacks[1].attacker, "character_cqi:1001")
  eq("garrison attack defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1900")
  eq("garrison keeps directive", state.get_legion(lid).directive.mode, "garrison")
  w:fire_halt(1001)
  w:advance(200)
  eq("garrison attack done", orders.is_busy(), false)
end

do
  -- 隐匿敌军不透视不出击
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  add_enemy_force(w, { visible = false })
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("invisible garrison no attack", #w.attacks, 0)
  eq("invisible garrison no move", #w.moves, 0)
  eq("invisible garrison standby", orders.is_busy(), false)
  check("invisible garrison standby status", contains_status(w, "orders_standby"))
end

-- =====================================================================
-- 3b. 驻守自动分避战
-- =====================================================================
section("3b. garrison auto-score avoidance")

do
  -- 弱军团(3 个 T1 兵 + 1 级领主=5.15) vs 强敌军(4 个 T2 兵 + 1 级领主=8.15)：5.15 < 8.15*0.65=5.2975 -> 避战
  local w = standard_world()
  local enemy_units = {}
  for i = 1, 4 do enemy_units[i] = make_unit(w, "e_t2", 2, 0) end
  add_enemy_force(w, { units = enemy_units })
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("avoid weak no attack", #w.attacks, 0)
  eq("avoid weak no move", #w.moves, 0)
  eq("avoid weak directive kept", state.get_legion(lid).directive.mode, "garrison")
  eq("avoid weak not busy", orders.is_busy(), false)
  check("avoid weak status", contains_status(w, "orders_garrison_avoid"))
end

do
  -- 同配置加入副队 502(2 个 T1 兵=4.15) 后总分 9.3 >= 5.2975 -> 正常出击
  local w = standard_world()
  local enemy_units = {}
  for i = 1, 4 do enemy_units[i] = make_unit(w, "e_t2", 2, 0) end
  add_enemy_force(w, { units = enemy_units })
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_garrison_legion(lid, "p_home")
  eq("strong enough not avoided", contains_status(w, "orders_garrison_avoid"), false)
  eq("strong enough dispatches task", (#w.attacks > 0) or (#w.moves > 0) or orders.is_busy(), true)
  orders.cancel_queue()
end

do
  -- 兵种经验等级：敌军 4 个 T1 兵经验 9 级 -> 4*1.54+2.15=8.31，5.15 < 5.4015 -> 避战
  local w = standard_world()
  local enemy_units = {}
  for i = 1, 4 do enemy_units[i] = make_unit(w, "e_vet", 1, 9) end
  add_enemy_force(w, { units = enemy_units })
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("vet enemy avoid attack", #w.attacks, 0)
  check("vet enemy avoid status", contains_status(w, "orders_garrison_avoid"))
end

do
  -- 领主等级：敌军领主 30 级 -> 4+(2+4.5)=10.5，5.15 < 6.825 -> 避战
  local w = standard_world()
  w.char_defs[1900].rank = 30
  add_enemy_force(w, {})
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("high lord avoid attack", #w.attacks, 0)
  check("high lord avoid status", contains_status(w, "orders_garrison_avoid"))
end

do
  -- 英雄等级：同配置 1 级英雄 4+2.15+1.1=7.25(阈值 4.7125) -> 出击；20 级英雄 4+2.15+3=9.15(阈值 5.9475) -> 避战
  local w = standard_world()
  local hero_def = w:add_char({ cqi = 1950, rank = 1 })
  local enemy_def = add_enemy_force(w, {})
  enemy_def.heroes = { hero_def }
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("low hero engages", #w.attacks >= 1, true)
  orders.cancel_queue()

  local w2 = standard_world()
  local hero_def2 = w2:add_char({ cqi = 1950, rank = 20 })
  local enemy_def2 = add_enemy_force(w2, {})
  enemy_def2.heroes = { hero_def2 }
  bind(w2)
  local lid2 = make_legion(501, {})
  orders.order_garrison_legion(lid2, "p_home")
  eq("high hero avoids attack", #w2.attacks, 0)
  check("high hero avoid status", contains_status(w2, "orders_garrison_avoid"))
end

do
  -- 避战且主帅在省内但副队较远 -> 继续常规驻守(收拢副队)，不迎击
  local w = standard_world()
  local enemy_units = {}
  for i = 1, 4 do enemy_units[i] = make_unit(w, "e_t4", 4, 0) end
  add_enemy_force(w, { units = enemy_units })
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 25, 25)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_garrison_legion(lid, "p_home")
  eq("avoid regroup no attack", #w.attacks, 0)
  eq("avoid regroup moves escort", w.moves[1] and w.moves[1].cqi, 2002)
  check("avoid regroup near leader", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= 9)
  check("avoid regroup status", contains_status(w, "orders_garrison_avoid"))
end

do
  -- 避战且主帅在省外 -> 继续常规驻守(回防省会)，不迎击
  local w = standard_world()
  w.reach_range_sq = 100 * 100
  local enemy_units = {}
  for i = 1, 4 do enemy_units[i] = make_unit(w, "e_t2", 2, 0) end
  add_enemy_force(w, { units = enemy_units })
  w.char_defs[1001].region_key = "r_away"
  w.char_defs[1001].x, w.char_defs[1001].y = 60, 60
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("avoid defend no attack", #w.attacks, 0)
  eq("avoid defend leader moves", w.moves[1] and w.moves[1].cqi, 1001)
  eq("avoid defend target x", w.moves[1] and w.moves[1].x, 10)
  eq("avoid defend target y", w.moves[1] and w.moves[1].y, 10)
  check("avoid defend status", contains_status(w, "orders_garrison_avoid"))
end

-- =====================================================================
-- 4. 军团合击 order_attack_legion
-- =====================================================================
section("4. order_attack_legion")

do
  -- 单人军团：直接一步发起 attack / attack_region，无需待机点
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("single attack ok", ok, true)
  eq("single attack msg", msg, "ok_attack")
  eq("single attack no move_to", #w.moves, 0)
  eq("single attack dispatched", #w.attacks, 1)
  eq("single attack attacker", w.attacks[1] and w.attacks[1].attacker, "character_cqi:1001")
  eq("single attack defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1900")
  w:fire_halt(1001)
  w:advance(200)
  eq("single attack done", orders.is_busy(), false)

  ok, msg = orders.order_attack_legion(lid, { kind = "region", id = "r_enemy" })
  eq("single region attack ok", ok, true)
  eq("single region attack no move_to", #w.moves, 0)
  eq("single region attack dispatched", #w.region_attacks, 1)
  eq("single region attack attacker", w.region_attacks[1] and w.region_attacks[1].attacker, "character_cqi:1001")
  eq("single region attack region", w.region_attacks[1] and w.region_attacks[1].region, "r_enemy")
  eq("single region attack no army attack", #w.attacks, 1)
  w:fire_halt(1001)
  w:advance(200)
  eq("single region attack done", orders.is_busy(), false)
end

do
  -- 多人军团在攻击范围内：副队先 R=3 扇形铺开，主帅不参与铺桩、最后执行合击
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 14, 14)
  w:set_char_pos(2003, 18, 18)
  w:set_char_pos(1900, 20, 20)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("fan stage escort positions first", w.moves[1] and w.moves[1].cqi, 2002)
  check("fan stage escort on R3 ring", dist_sq(w.moves[1].x, w.moves[1].y, 20, 20) <= 16 and dist_sq(w.moves[1].x, w.moves[1].y, 20, 20) >= 4)
  eq("fan stage leader does not move to stage", #w.moves, 1)
  eq("fan stage no attack before escorts ready", #w.attacks, 0)
  w:fire_halt(2002)
  w:advance(200)
  eq("fan stage second escort positions next", w.moves[2] and w.moves[2].cqi, 2003)
  eq("fan stage no attack until all escorts positioned", #w.attacks, 0)
  w:fire_halt(2003)
  w:advance(200)
  eq("fan stage leader attacks last", #w.attacks, 1)
  eq("fan stage attacker", w.attacks[1] and w.attacks[1].attacker, "character_cqi:1001")
  eq("fan stage defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1900")
  orders.cancel_queue()
end

do
  -- 副队本回合到不了目标周围时：先朝目标方向分段靠近，随后主帅仍按顺序最后发起合击
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 30, 30)
  w:set_char_pos(1900, 15, 15)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("far escort approaches first", w.moves[1] and w.moves[1].cqi, 2002)
  check("far escort moves toward target", dist_sq(w.moves[1].x, w.moves[1].y, 15, 15) < dist_sq(30, 30, 15, 15))
  check("far escort reaches nearest allowed point", dist_sq(w.moves[1].x, w.moves[1].y, 15, 15) <= 36)
  eq("far escort no attack yet", #w.attacks, 0)
  w:fire_halt(2002)
  w:advance(200)
  eq("far escort then leader attacks last", #w.attacks, 1)
  eq("far escort attacker leader", w.attacks[1] and w.attacks[1].attacker, "character_cqi:1001")
  eq("far escort no waiting status", contains_status(w, "orders_waiting_allies"), false)
  orders.cancel_queue()
end

do
  -- 多人远距攻击不到：主帅先 move_to 靠近，副队自动跟随，本回合不发动攻击
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 12, 10)
  w:set_char_pos(2003, 14, 10)
  w:set_char_pos(1900, 60, 60)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("approach no attack while unreachable", #w.attacks, 0)
  eq("approach leader moves first", w.moves[1] and w.moves[1].cqi, 1001)
  check("approach leader moves toward target", dist_sq(w.moves[1].x, w.moves[1].y, 60, 60) < dist_sq(10, 10, 60, 60))
  check("approach leader stays within AP range", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= w.reach_range_sq)
  w:fire_halt(1001)
  w:advance(200)
  eq("approach escort follows leader", w.moves[2] and w.moves[2].cqi, 2002)
  check("approach escort near leader", dist_sq(w.moves[2].x, w.moves[2].y, w.char_defs[1001].x, w.char_defs[1001].y) <= 9)
  eq("approach one-shot kept for next turn", state.get_legion(lid).directive.mode, "attack")
  local actions = orders.on_player_turn_start()
  eq("approach next turn plans action", actions, 1)
  orders.cancel_queue()
end

do
  -- 单人远距攻击不到：先移动主帅靠近，下回合可达后攻击并清除单次指令
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(1900, 60, 10)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("far attack no attack while unreachable", #w.attacks, 0)
  eq("far attack approach leader move", w.moves[1] and w.moves[1].cqi, 1001)
  check("far attack approach moves toward target", dist_sq(w.moves[1].x, w.moves[1].y, 60, 10) < dist_sq(10, 10, 60, 10))
  check("far attack approach within AP range", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= w.reach_range_sq)
  w:fire_halt(1001)
  w:advance(200)
  eq("far attack turn done", orders.is_busy(), false)
  eq("far attack directive kept", state.get_legion(lid).directive.mode, "attack")
  local actions = orders.on_player_turn_start()
  eq("far attack next turn actions", actions, 1)
  eq("far attack dispatched after approach", #w.attacks, 1)
  eq("far attack attacker", w.attacks[1] and w.attacks[1].attacker, "character_cqi:1001")
  w:fire_halt(1001)
  w:advance(200)
  eq("far attack task done", orders.is_busy(), false)
  eq("far attack one-shot cleared", state.get_legion(lid).directive.mode, "none")
end

do
  -- 主帅无 AP：不攻击，其余将领自动跟随主帅
  local w = standard_world()
  w.char_defs[1001].ap = 0
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 25, 25)
  w:set_char_pos(1900, 14, 14)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("leader no AP no attack", #w.attacks, 0)
  eq("leader no AP escort follows", w.moves[1] and w.moves[1].cqi, 2002)
  check("leader no AP escort near leader", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= 9)
  eq("leader no AP one-shot unfinished directive kept", state.get_legion(lid).directive.mode, "attack")
  orders.cancel_queue()
end

do
  -- 目标失效（已灭/友方/停战）自动清除指令回 none
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  w:remove_force(900)
  local ok, msg = orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("invalid dead target ok", ok, true)
  eq("invalid dead target msg", msg, "ok_attack_cleared")
  eq("invalid dead target clears directive", state.get_legion(lid).directive.mode, "none")
  eq("invalid dead target no attack", #w.attacks, 0)
  check("invalid dead target status", contains_status(w, "orders_target_gone"))

  ok, msg = orders.order_attack_legion(lid, { kind = "region", id = "r_home" })
  eq("friendly region clears directive", state.get_legion(lid).directive.mode, "none")
  check("friendly region status", contains_status(w, "orders_target_friendly"))

  w:add_faction("neutral", {})
  w:add_char({ cqi = 1950, x = 16, y = 16, ap = 100, region_key = "r_enemy", forename = "NeutralLord" })
  w:add_force({ cqi = 950, faction = "neutral", general = w.char_defs[1950], units = { {} } })
  ok, msg = orders.order_attack_legion(lid, { kind = "force", id = 950 })
  eq("peace target clears directive", state.get_legion(lid).directive.mode, "none")
  check("peace target status", contains_status(w, "orders_target_peace"))
  w:advance(50)
end

-- =====================================================================
-- 5. 攻占行省 order_conquer_legion
-- =====================================================================
section("5. order_conquer_legion")

do
  local w = standard_world()
  w:add_region("r_enemy2", { province = "p_home", owner = "enemy", x = 40, y = 40 })
  w.char_defs[1001].x, w.char_defs[1001].y = 10, 10
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_conquer_legion(lid, "p_home")
  eq("conquer ok", ok, true)
  eq("conquer msg", msg, "ok_conquer")
  eq("conquer directive mode", state.get_legion(lid).directive.mode, "conquer")
  eq("conquer directive province", state.get_legion(lid).directive.province_key, "p_home")
  eq("conquer nearest region attacked", #w.region_attacks, 1)
  eq("conquer nearest region key", w.region_attacks[1] and w.region_attacks[1].region, "r_enemy")
  eq("conquer attacker", w.region_attacks[1] and w.region_attacks[1].attacker, "character_cqi:1001")
  w:fire_halt(1001)
  w:advance(200)
  eq("conquer attack done", orders.is_busy(), false)

  -- 省内敌城全占后自动清除并触发 orders_conquer_done
  w.region_defs["r_enemy"].owner = "player"
  w.region_defs["r_enemy2"].owner = "player"
  local actions = orders.on_player_turn_start()
  eq("conquer done actions", actions, 0)
  eq("conquer done clears directive", state.get_legion(lid).directive.mode, "none")
  eq("conquer done no new attack", #w.region_attacks, 1)
  check("conquer done status", contains_status(w, "orders_conquer_done"))
end

do
  -- 主帅本回合被手动移动后再下达攻占行省：清除手动跳过标记，立即进攻
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, {})
  w:set_char_pos(1001, 12, 10)
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1001) end,
  })
  local ok, msg = orders.order_conquer_legion(lid, "p_home")
  eq("manual conquer ok", ok, true)
  eq("manual conquer msg", msg, "ok_conquer")
  eq("manual conquer attacks region", #w.region_attacks, 1)
  w:fire_halt(1001)
  w:advance(200)
end

-- =====================================================================
-- 5b. 持久性指令 vs 单次指令 & 远距移动修复
-- =====================================================================
section("5b. persistent vs one-shot & far movement")

do
  -- 单次指令：攻击敌军任务结束后自动清除指令，下一回合不再重复执行
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("one-shot dispatched", #w.attacks, 1)
  eq("one-shot directive active during task", state.get_legion(lid).directive.mode, "attack")
  w:fire_halt(1001)
  w:advance(200)
  eq("one-shot task done", orders.is_busy(), false)
  eq("one-shot directive cleared", state.get_legion(lid).directive.mode, "none")
  check("one-shot done status", contains_status(w, "orders_attack_done"))
  local actions = orders.on_player_turn_start()
  eq("one-shot next turn no actions", actions, 0)
  eq("one-shot next turn no repeat attack", #w.attacks, 1)
end

do
  -- 单次指令未完成（上回合无 AP / 仍在接近）时下回合继续执行，直到攻击被引擎接受后清除
  local w = standard_world()
  w.char_defs[1001].ap = 0
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  state.set_legion_directive(lid, { mode = "attack", target_kind = "force", target_id = 900 })
  local actions = orders.on_player_turn_start()
  eq("unfinished attack next turn actions", actions, 1)
  eq("unfinished attack no ap no attack", #w.attacks, 0)
  eq("unfinished attack directive kept", state.get_legion(lid).directive.mode, "attack")
  w.char_defs[1001].ap = 100
  local actions2 = orders.on_player_turn_start()
  eq("unfinished attack resumes actions", actions2, 1)
  eq("unfinished attack now attacks", #w.attacks, 1)
  w:fire_halt(1001)
  w:advance(200)
  eq("unfinished attack finished clears", state.get_legion(lid).directive.mode, "none")
  check("unfinished attack done status", contains_status(w, "orders_attack_done"))
end

do
  -- 持久性指令：攻占行省每回合重新生效（首回合无 AP 不移动，下回合自动续攻）
  local w = standard_world()
  w.char_defs[1001].ap = 0
  bind(w)
  local lid = make_legion(501, {})
  orders.order_conquer_legion(lid, "p_home")
  eq("conquer no ap directive kept", state.get_legion(lid).directive.mode, "conquer")
  eq("conquer no ap no attack", #w.region_attacks, 0)
  eq("conquer no ap not busy", orders.is_busy(), false)
  w.char_defs[1001].ap = 100
  local actions = orders.on_player_turn_start()
  eq("conquer next turn actions", actions, 1)
  eq("conquer next turn attacks region", #w.region_attacks, 1)
  eq("conquer next turn attacker", w.region_attacks[1] and w.region_attacks[1].attacker, "character_cqi:1001")
  orders.cancel_queue()
end

do
  -- 持久性指令：驻守行省每回合重新评估，敌军出现后自动迎击
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("garrison no enemy standby", #w.attacks, 0)
  add_enemy_force(w, { visible = true })
  local actions = orders.on_player_turn_start()
  eq("garrison next turn actions", actions, 1)
  eq("garrison next turn attacks", #w.attacks, 1)
  eq("garrison next turn attacker", w.attacks[1] and w.attacks[1].attacker, "character_cqi:1001")
  orders.cancel_queue()
end

do
  -- 单人军团远距攻占：先移动主帅靠近，下回合可达后 attack_region
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_far", { province = "p_home", owner = "enemy", x = 60, y = 10 })
  bind(w)
  local lid = make_legion(501, {})
  orders.order_conquer_legion(lid, "p_home")
  eq("far conquer no attack while unreachable", #w.region_attacks, 0)
  eq("far conquer approach leader move", w.moves[1] and w.moves[1].cqi, 1001)
  check("far conquer approach moves toward target", dist_sq(w.moves[1].x, w.moves[1].y, 60, 10) < dist_sq(10, 10, 60, 10))
  check("far conquer approach within AP range", dist_sq(w.moves[1].x, w.moves[1].y, 10, 10) <= w.reach_range_sq)
  w:fire_halt(1001)
  w:advance(200)
  eq("far conquer turn done", orders.is_busy(), false)
  eq("far conquer directive still persistent", state.get_legion(lid).directive.mode, "conquer")
  local actions = orders.on_player_turn_start()
  eq("far conquer next turn actions", actions, 1)
  eq("far conquer attacks region after approach", #w.region_attacks, 1)
  eq("far conquer attacker", w.region_attacks[1] and w.region_attacks[1].attacker, "character_cqi:1001")
  orders.cancel_queue()
end

do
  -- 引擎路径目标被阻挡时，回退到可达候选点并尝试侧翼点，不原地放弃
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_far", { province = "p_home", owner = "enemy", x = 60, y = 10 })
  w:set_blocked(60, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_conquer_legion(lid, "p_home")
  eq("blocked approach first move requests goal", w.moves[1] and w.moves[1].req_x, 60)
  eq("blocked approach first move goal y", w.moves[1] and w.moves[1].req_y, 10)
  w:advance(450)
  check("blocked approach retries next candidate", #w.moves >= 2)
  check("blocked approach second candidate differs", w.moves[2] ~= nil and (w.moves[2].req_x ~= 60 or w.moves[2].req_y ~= 10))
  eq("blocked approach still leader moves", w.moves[2] and w.moves[2].cqi, 1001)
  orders.cancel_queue()
end

do
  -- 驻守发现远距敌军：先主帅靠近，下回合可达后攻击
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_far", { province = "p_home", owner = "enemy", x = 60, y = 10 })
  w.char_defs[1900].region_key = "r_far"
  w.char_defs[1900].x, w.char_defs[1900].y = 60, 10
  add_enemy_force(w, { visible = true })
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("garrison far enemy no attack while unreachable", #w.attacks, 0)
  eq("garrison far enemy approach leader move", w.moves[1] and w.moves[1].cqi, 1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("garrison far enemy turn done", orders.is_busy(), false)
  local actions = orders.on_player_turn_start()
  eq("garrison far enemy next turn actions", actions, 1)
  eq("garrison far enemy attacks after approach", #w.attacks, 1)
  orders.cancel_queue()
end

-- =====================================================================
-- 5c. 攻击目标鲁棒性：目标被消灭 / 更换领主 -> 清除指令主帅待命
-- =====================================================================
section("5c. attack target robustness")

do
  -- 目标敌军被其他势力消灭：任务结束后清除指令，主帅原地待命
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("dead enemy attack issued", #w.attacks, 1)
  w:remove_force(900)
  w:fire_halt(1001)
  w:advance(200)
  eq("dead enemy task done", orders.is_busy(), false)
  eq("dead enemy directive cleared", state.get_legion(lid).directive.mode, "none")
  check("dead enemy standby status", contains_status(w, "orders_target_gone"))
  eq("dead enemy leader standby no move", #w.moves, 0)
end

do
  -- 目标敌军中途更换领主：判定 changed，清除指令，主帅原地待命
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("lord changed attack issued", #w.attacks, 1)
  w:add_char({ cqi = 1901, x = 15, y = 15, ap = 100, region_key = "r_enemy", forename = "NewLord" })
  w.force_defs[900].general = w.char_defs[1901]
  w:fire_halt(1001)
  w:advance(200)
  eq("lord changed task done", orders.is_busy(), false)
  eq("lord changed directive cleared", state.get_legion(lid).directive.mode, "none")
  check("lord changed standby status", contains_status(w, "orders_target_changed"))
  eq("lord changed leader standby no move", #w.moves, 0)
end

do
  -- 目标领主 CQI 随指令持久化；下回合发现已换领主同样清除并待命
  local w = standard_world()
  w.char_defs[1001].ap = 0
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("lord persisted directive active", state.get_legion(lid).directive.mode, "attack")
  eq("lord persisted target char", state.get_legion(lid).directive.target_char_cqi, 1900)
  local saved = state.serialize()
  state.reset("player")
  eq("lord persisted deserialize ok", state.deserialize(saved), true)
  eq("lord persisted target char restored", state.get_legion(lid).directive.target_char_cqi, 1900)
  w.char_defs[1001].ap = 100
  w:add_char({ cqi = 1901, x = 15, y = 15, ap = 100, region_key = "r_enemy", forename = "NewLord" })
  w.force_defs[900].general = w.char_defs[1901]
  local actions = orders.on_player_turn_start()
  eq("lord persisted next turn no actions", actions, 0)
  eq("lord persisted next turn cleared", state.get_legion(lid).directive.mode, "none")
  eq("lord persisted next turn no attack", #w.attacks, 0)
  check("lord persisted next turn changed status", contains_status(w, "orders_target_changed"))
end

-- =====================================================================
-- 6. 打完仗后默认跟随主帅
-- =====================================================================
section("6. post-battle default follow")

do
  -- 自动战斗路径：PendingBattle -> BattleCompleted -> 600ms 后消费标记、收队
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 30, 30)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("postbattle auto first move issued", #w.moves, 1)
  eq("postbattle auto guards mounted", count_listeners(w), 2)

  w:trigger_event("PendingBattle", {})
  eq("postbattle auto queue cleared", orders.is_busy(), false)
  eq("postbattle auto guards unloaded", has_listener(w, "legion_manager_orders_guard_battle"), false)
  eq("postbattle auto marker set", state.get_post_battle_legion(), lid)
  eq("postbattle auto one-shot listener mounted", count_listeners(w), 1)
  check("postbattle auto listener key", has_listener(w, "legion_manager_orders_post_battle"))
  eq("postbattle auto directive still attack", state.get_legion(lid).directive.mode, "attack")

  w:trigger_event("BattleCompleted", {})
  eq("postbattle auto listener removed on battle done", count_listeners(w), 0)
  w:advance(600)
  eq("postbattle auto marker consumed", state.get_post_battle_legion(), nil)
  eq("postbattle auto directive back to none", state.get_legion(lid).directive.mode, "none")
  eq("postbattle auto follow move appended", #w.moves, 2)
  eq("postbattle auto follow cqi", w.moves[2] and w.moves[2].cqi, 2002)
  check("postbattle auto follow lands near leader", dist_sq(w.moves[2].x, w.moves[2].y, 10, 10) <= 9)
  check("postbattle auto follow status", contains_status(w, "orders_post_battle_follow"))
  orders.cancel_queue()
end

do
  -- 手动战斗重载路径：serialize -> reset/deserialize -> init -> on_post_battle
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 30, 30)
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  w:trigger_event("PendingBattle", {})
  eq("postbattle reload marker set", state.get_post_battle_legion(), lid)
  local saved = state.serialize()
  check("postbattle reload json non-empty", type(saved) == "string" and #saved > 0)

  state.reset("player")
  local restored = state.deserialize(saved)
  eq("postbattle reload deserialize ok", restored, true)
  eq("postbattle reload marker persisted", state.get_post_battle_legion(), lid)
  orders.init(state, function(status) w.statuses[#w.statuses + 1] = status end)
  eq("postbattle reload listener disarmed on init", count_listeners(w), 0)
  local ok = orders.on_post_battle()
  eq("postbattle reload on_post_battle ok", ok, true)
  eq("postbattle reload marker consumed", state.get_post_battle_legion(), nil)
  eq("postbattle reload directive none", state.get_legion(lid).directive.mode, "none")
  eq("postbattle reload follow move issued", #w.moves, 2)
  eq("postbattle reload follow cqi", w.moves[2] and w.moves[2].cqi, 2002)
  check("postbattle reload follow near leader", dist_sq(w.moves[2].x, w.moves[2].y, 10, 10) <= 9)
  orders.cancel_queue()
end

-- =====================================================================
-- 6b. 手动移动主帅后副队跟随（同回合多次移动均生效）
-- =====================================================================
section("6b. manual leader move follow")

do
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  local function fire_leader_moved(cqi)
    w:trigger_event("CharacterFinishedMovingEvent", {
      character = function() return w:get_char(cqi) end,
    })
  end
  -- 第一次手动移动主帅
  w:set_char_pos(1001, 20, 20)
  fire_leader_moved(1001)
  eq("manual move1 follow issued", #w.moves, 1)
  eq("manual move1 escort", w.moves[1] and w.moves[1].cqi, 2002)
  check("manual move1 near new leader pos", dist_sq(w.moves[1].x, w.moves[1].y, 20, 20) <= 9)
  w:fire_halt(2002)
  w:advance(200)
  eq("manual move1 done", orders.is_busy(), false)
  -- 同一回合第二次手动移动主帅
  w:set_char_pos(1001, 30, 30)
  fire_leader_moved(1001)
  eq("manual move2 follow issued again", #w.moves, 2)
  eq("manual move2 escort", w.moves[2] and w.moves[2].cqi, 2002)
  check("manual move2 near second leader pos", dist_sq(w.moves[2].x, w.moves[2].y, 30, 30) <= 9)
  eq("manual move2 directive still none", state.get_legion(lid).directive.mode, "none")
  orders.cancel_queue()
end

do
  -- 连续快速手动移动：旧 follow 任务被新位置覆盖，最终朝最新位置跟随
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  local function fire_leader_moved(cqi)
    w:trigger_event("CharacterFinishedMovingEvent", {
      character = function() return w:get_char(cqi) end,
    })
  end
  w:set_char_pos(1001, 20, 20)
  fire_leader_moved(1001)
  w:set_char_pos(1001, 30, 30)
  fire_leader_moved(1001)
  w:advance(50)
  local last = w.moves[#w.moves]
  check("rapid manual moves follow latest", last ~= nil and last.cqi == 2002 and dist_sq(last.x, last.y, 30, 30) <= 9)
  orders.cancel_queue()
end

-- =====================================================================
-- 6c. 玩家手动操作将领后本回合跳过模组操纵
-- =====================================================================
section("6c. manual control skip")

do
  -- 主帅被手动移动后再显式下达攻击指令：清除手动跳过标记，立即执行
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  w:set_char_pos(1001, 20, 20)
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1001) end,
  })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("explicit order overrides manual skip", #w.attacks, 1)
  eq("explicit order directive attack", state.get_legion(lid).directive.mode, "attack")
  w:fire_halt(1001)
  w:advance(200)
end

do
  -- 副队被手动移动后，跟随任务不再操纵该副队，只移动其他副队
  local w = standard_world()
  w:set_char_pos(1001, 25, 25)
  w:set_char_pos(2002, 20, 20)
  w:set_char_pos(2003, 10, 40)
  bind(w)
  local lid = make_legion(501, { 502, 503 })
  w:set_char_pos(2002, 20, 20)
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(2002) end,
  })
  -- 手动移动主帅触发副队跟随
  w:set_char_pos(1001, 25, 25)
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1001) end,
  })
  eq("manual escort skipped in follow", #w.moves, 1)
  eq("manual escort other escort follows", w.moves[1] and w.moves[1].cqi, 2003)
  orders.cancel_queue()
end

do
  -- 脚本自身移动触发的事件不应被误判为手动操作
  local w = standard_world()
  add_enemy_force(w)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("scripted move attack issued", #w.attacks, 1)
  -- 模拟事件在脚本攻击步在途时触发
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1001) end,
  })
  w:fire_halt(1001)
  w:advance(200)
  eq("scripted event not marked manual", state.get_legion(lid).directive.mode, "none")
end

-- =====================================================================
-- 7. 多军团任务隔离与 cancel_legion
-- =====================================================================
section("7. multi-legion isolation & cancel_legion")

do
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 35, 10)
  w:set_char_pos(2003, 30, 30)
  w:add_char({ cqi = 2004, x = 60, y = 60, ap = 100, region_key = "r_home", forename = "Member4" })
  w:add_force({ cqi = 504, faction = "player", general = w.char_defs[2004], units = { {} } })
  bind(w)
  local lid1 = make_legion(501, { 502 })
  local lid2 = make_legion(503, { 504 })
  local actions = orders.on_player_turn_start()
  eq("multi legion turn start actions", actions, 2)
  eq("multi legion first move", w.moves[1] and w.moves[1].cqi, 2002)

  local cancel_ok = orders.cancel_legion(lid1)
  eq("cancel_legion returns true", cancel_ok, true)
  eq("cancel_legion unknown false", orders.cancel_legion(999), false)
  w:advance(50)
  eq("multi legion second moves after cancel", #w.moves, 2)
  eq("multi legion second move is legion2", w.moves[2] and w.moves[2].cqi, 2004)
  check("multi legion second requested reachable", dist_sq(w.moves[2].req_x, w.moves[2].req_y, 60, 60) <= (w.reach_range_sq or (40 * 40)))
  check("multi legion second move closer to leader2", dist_sq(w.moves[2].req_x, w.moves[2].req_y, 30, 30) < dist_sq(60, 60, 30, 30))
  w:fire_halt(2004)
  w:advance(200)
  eq("multi legion second completes", orders.is_busy(), false)
  eq("multi legion canceled legion no extra moves", #w.moves, 2)
end

-- =====================================================================
-- 8. 1 跳行省静态邻接图缓存与 UI 查询
-- =====================================================================
section("8. 1-hop province graph & UI queries")

do
  local w = create_world()
  w:add_faction("player", { human = true })
  w:add_faction("enemy", {})
  w:set_at_war("player", "enemy")
  w:add_region("r_home", { province = "p_home", owner = "player", capital = true, x = 10, y = 10, adjacent = { "r_near" } })
  w:add_region("r_near", { province = "p_near", owner = "player", capital = true, x = 20, y = 10, adjacent = { "r_home", "r_far" } })
  w:add_region("r_far", { province = "p_far", owner = "player", capital = true, x = 30, y = 10, adjacent = { "r_near" } })
  w:add_region("r_enemy_near", { province = "p_near", owner = "enemy", x = 25, y = 10, adjacent = { "r_near" } })
  w:add_region("r_enemy_far", { province = "p_far", owner = "enemy", x = 35, y = 10, adjacent = { "r_far" } })

  w:add_char({ cqi = 1001, x = 10, y = 10, ap = 100, region_key = "r_home", forename = "Leader" })
  w:add_char({ cqi = 1099, x = 11, y = 11, ap = 100, forename = "SeaLord" })
  w:add_char({ cqi = 1900, x = 24, y = 10, ap = 100, region_key = "r_enemy_near", forename = "NearEnemy" })
  w:add_char({ cqi = 1901, x = 34, y = 10, ap = 100, region_key = "r_enemy_far", forename = "FarEnemy" })
  w:add_char({ cqi = 1902, x = 26, y = 10, ap = 100, region_key = "r_enemy_near", forename = "HiddenEnemy", visible = false })
  w:add_force({ cqi = 501, faction = "player", general = w.char_defs[1001], units = { {} } })
  w:add_force({ cqi = 599, faction = "player", general = w.char_defs[1099], units = { {} } })
  w:add_force({ cqi = 900, faction = "enemy", general = w.char_defs[1900], units = { {}, {}, {}, {} } })
  w:add_force({ cqi = 901, faction = "enemy", general = w.char_defs[1901], units = { {} } })
  w:add_force({ cqi = 902, faction = "enemy", general = w.char_defs[1902], units = { {} } })
  w.loc["provinces_onscreen_p_home"] = "Home Province"
  w.loc["provinces_onscreen_p_near"] = "Near Province"
  w.loc["provinces_onscreen_p_far"] = "Far Province"
  w.loc["factions_screen_name_enemy"] = "Enemy Faction"
  w.cco_names["1900"] = "Near Enemy"
  bind(w)

  local provinces = orders.get_player_provinces(501)
  eq("ui provinces 0-1 hop count", #provinces, 2)
  eq("ui provinces home first", provinces[1] and provinces[1].province_key, "p_home")
  eq("ui provinces home hop", provinces[1] and provinces[1].hop, 0)
  eq("ui provinces near second", provinces[2] and provinces[2].province_key, "p_near")
  eq("ui provinces near hop", provinces[2] and provinces[2].hop, 1)
  local far_found = false
  for i = 1, #provinces do
    if provinces[i].province_key == "p_far" then far_found = true end
  end
  eq("ui provinces filters 2-hop", far_found, false)

  local forces = orders.get_nearby_enemy_forces(501)
  eq("ui enemy forces 0-1 hop count", #forces, 1)
  eq("ui enemy forces near id", forces[1] and forces[1].id, 900)
  eq("ui enemy forces province", forces[1] and forces[1].province_key, "p_near")
  eq("ui enemy forces name", forces[1] and forces[1].name, "Near Enemy")
  local force_extra = false
  for i = 1, #forces do
    if forces[i].id == 901 or forces[i].id == 902 then force_extra = true end
  end
  eq("ui enemy forces filters far & invisible", force_extra, false)

  local enemy_provs = orders.get_nearby_enemy_provinces(501)
  eq("ui enemy provinces 0-1 hop count", #enemy_provs, 1)
  eq("ui enemy provinces near key", enemy_provs[1] and enemy_provs[1].province_key, "p_near")
  eq("ui enemy provinces near hop", enemy_provs[1] and enemy_provs[1].hop, 1)
  eq("ui enemy provinces near region count", enemy_provs[1] and enemy_provs[1].enemy_region_count, 1)

  -- 海上无 region 角色按最近城池坐标回退起始行省
  local sea_provs = orders.get_player_provinces(599)
  eq("ui sea fallback provinces count", #sea_provs, 2)
  eq("ui sea fallback home hop", sea_provs[1] and sea_provs[1].province_key, "p_home")
  eq("ui sea fallback home hop value", sea_provs[1] and sea_provs[1].hop, 0)
  eq("ui sea fallback near included", sea_provs[2] and sea_provs[2].province_key, "p_near")
  local sea_forces = orders.get_nearby_enemy_forces(599)
  eq("ui sea fallback enemy forces count", #sea_forces, 1)
  eq("ui sea fallback enemy force id", sea_forces[1] and sea_forces[1].id, 900)

  -- 邻接图缓存：改拓扑后未 init 仍复用旧图，init 重置后重新建图
  w.region_defs["r_home"].adjacent = { "r_near", "r_far" }
  local cached = orders.get_nearby_enemy_provinces(501)
  eq("ui graph cache keeps old topology", #cached, 1)
  orders.init(state, function(status) w.statuses[#w.statuses + 1] = status end)
  local rebuilt = orders.get_nearby_enemy_provinces(501)
  eq("ui graph cache reset rebuilds topology", #rebuilt, 2)
end

-- =====================================================================

-- =====================================================================
-- 9. 回归：令牌化守卫 / 常驻监听 O(1) 过滤 / 可达性使用当前姿态
-- =====================================================================
section("9. scripted guard token, listener prefilter & stance reachability")

do
  -- 第 1 步 halt 后 600ms 延迟清理不应误清第 2 步（同一主帅）的守卫令牌
  local w = standard_world()
  add_enemy_force(w)
  w.char_defs[2002].ap = 0
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("guard race step1 attack issued", #w.attacks, 1)
  w:fire_halt(1001)
  -- 目标后撤触发敌逃直追，150ms 后同一主帅派发第 2 步攻击
  w:set_char_pos(1900, 25, 15)
  w:advance(150)
  eq("guard race step2 attack issued", #w.attacks, 2)
  check("guard race busy after step2", orders.is_busy())
  w.moving[1001] = true
  -- 推进跨过第 1 步 600ms 延迟清理定时器
  w:advance(450)
  eq("guard race busy after old timer", orders.is_busy(), true)
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1001) end,
  })
  w:advance(20)
  eq("guard race scripted event not manual", orders.is_busy(), true)
  eq("guard race directive kept", state.get_legion(lid).directive.mode, "attack")
  -- 第 2 步 token 仍保留，再次事件仍识别为脚本移动
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1001) end,
  })
  w:advance(20)
  eq("guard race guard token retained", orders.is_busy(), true)
  orders.cancel_queue()
end

do
  -- AI 派系 / 未入团军队事件在 get_legion_by_mf 处短路，不查询 military force 详情
  local w = standard_world()
  w:add_char({ cqi = 1099, x = 40, y = 40, ap = 100, forename = "Solo" })
  w:add_force({ cqi = 599, faction = "player", general = w.char_defs[1099], units = { {} } })
  add_enemy_force(w)
  bind(w)
  local queries = {}
  local orig_lookup = w.cm.get_military_force_by_cqi
  function w.cm:get_military_force_by_cqi(cqi)
    queries[#queries + 1] = cqi
    return orig_lookup(self, cqi)
  end
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1900) end,
  })
  eq("event prefilter ai faction skips force lookup", #queries, 0)
  w:trigger_event("CharacterFinishedMovingEvent", {
    character = function() return w:get_char(1099) end,
  })
  eq("event prefilter unlegioned player skips force lookup", #queries, 0)
end

do
  -- 副队处于强行军姿态时，can_reach_position_in_stance 收到强行军姿态参数
  local MARCH = "MILITARY_FORCE_ACTIVE_STANCE_TYPE_MARCH"
  local w = standard_world()
  w.force_defs[501].stance = MARCH
  w.force_defs[503].stance = MARCH
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2003, 30, 30)
  local seen_stances = {}
  local ch = w:get_char(2003)
  local orig_reach = ch.can_reach_position_in_stance
  function ch:can_reach_position_in_stance(x, y, stance)
    seen_stances[#seen_stances + 1] = stance
    return orig_reach(self, x, y, stance)
  end
  bind(w)
  local lid = make_legion(501, { 503 })
  orders.order_follow_legion(lid)
  check("stance reach calls recorded", #seen_stances > 0, #seen_stances)
  local all_march = true
  for i = 1, #seen_stances do
    if seen_stances[i] ~= MARCH then
      all_march = false
    end
  end
  eq("stance reach uses active march stance", all_march, true)
  orders.cancel_queue()
end

-- =====================================================================
-- 10. 统一选敌 / 驻守攻城 / 攻占跨省链式推进
-- =====================================================================
section("10. unified targeting, garrison city attack & conquer chaining")

local function chain_world()
  local w = create_world()
  w:add_faction("player", { human = true })
  w:add_faction("enemy", {})
  w:set_at_war("player", "enemy")
  w:add_region("r_p1", { province = "p1", owner = "player", capital = true, x = 10, y = 10, adjacent = { "r_p2_home", "r_p3_home" } })
  w:add_region("r_p2_home", { province = "p2", owner = "player", capital = true, x = 30, y = 10, adjacent = { "r_p1" } })
  w:add_region("r_p3_home", { province = "p3", owner = "player", capital = true, x = 60, y = 10, adjacent = { "r_p1" } })
  w:add_char({ cqi = 1001, x = 10, y = 10, ap = 100, region_key = "r_p1", forename = "Leader" })
  w:add_force({ cqi = 501, faction = "player", general = w.char_defs[1001], units = { {} } })
  return w
end

do
  -- 混合敌城与敌军：按距主帅 logical 距离由近到远选择（近敌军优先）
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_e_far", { province = "p_home", owner = "enemy", x = 30, y = 10 })
  add_enemy_force(w, { visible = true, x = 12, y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("mix nearest force ok", ok, true)
  eq("mix nearest force msg", msg, "ok_garrison")
  eq("mix nearest force attacks force", #w.attacks, 1)
  eq("mix nearest force defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1900")
  eq("mix nearest force no region attack", #w.region_attacks, 0)
  orders.cancel_queue()
end

do
  -- 混合敌城与敌军：近敌城优先
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_e_near", { province = "p_home", owner = "enemy", x = 12, y = 10 })
  add_enemy_force(w, { visible = true, x = 30, y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("mix nearest region attacks region", #w.region_attacks, 1)
  eq("mix nearest region key", w.region_attacks[1] and w.region_attacks[1].region, "r_e_near")
  eq("mix nearest region no force attack", #w.attacks, 0)
  orders.cancel_queue()
end

do
  -- 同距 tie-break：force 先于 region
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_tie", { province = "p_home", owner = "enemy", x = 10, y = 20 })
  add_enemy_force(w, { visible = true, x = 20, y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("tie force before region attacks force", #w.attacks, 1)
  eq("tie force before region defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1900")
  eq("tie force before region no region attack", #w.region_attacks, 0)
  orders.cancel_queue()
end

do
  -- 同距同 kind：按 sort_id 字典序升序（region key）
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_b", { province = "p_home", owner = "enemy", x = 20, y = 20 })
  w:add_region("r_a", { province = "p_home", owner = "enemy", x = 20, y = 20 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("tie region sort_id attacks", #w.region_attacks, 1)
  eq("tie region sort_id key", w.region_attacks[1] and w.region_attacks[1].region, "r_a")
  orders.cancel_queue()
end

do
  -- 同距同 kind：force 按 tostring(mf_cqi) 字典序升序（"10" < "9"）
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_char({ cqi = 1950, x = 10, y = 20, ap = 100, region_key = "r_enemy", forename = "E50" })
  w:add_char({ cqi = 1951, x = 20, y = 10, ap = 100, region_key = "r_enemy", forename = "E51" })
  w:add_force({ cqi = 10, faction = "enemy", general = w.char_defs[1951], units = { {}, {}, {}, {} } })
  w:add_force({ cqi = 9, faction = "enemy", general = w.char_defs[1950], units = { {}, {}, {}, {} } })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("tie force sort_id attacks", #w.attacks, 1)
  eq("tie force sort_id defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1951")
  orders.cancel_queue()
end

do
  -- 缺失 logical 坐标按 BIG_DISTANCE 排最后（不回退 display 坐标，不把 nil 当 0）
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  add_enemy_force(w, { visible = true, x = 11, y = 10 })
  w.char_defs[1900].no_logical = true
  w:add_region("r_valid", { province = "p_home", owner = "enemy", x = 30, y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("missing logical sorted last picks region", #w.region_attacks, 1)
  eq("missing logical sorted last region key", w.region_attacks[1] and w.region_attacks[1].region, "r_valid")
  eq("missing logical sorted last no force attack", #w.attacks, 0)
  orders.cancel_queue()
end

do
  -- 距离只用 logical 坐标：display 近 logical 远的目标不优先
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_disp_near", { province = "p_home", owner = "enemy", x = 11, y = 10, logical_x = 50, logical_y = 10 })
  w:add_region("r_log_near", { province = "p_home", owner = "enemy", x = 60, y = 60, logical_x = 15, logical_y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("logical coord preference attacks near logical", #w.region_attacks, 1)
  eq("logical coord preference key", w.region_attacks[1] and w.region_attacks[1].region, "r_log_near")
  orders.cancel_queue()
end

do
  -- 驻城军跳过：in_settlement 的敌军不作为 force 候选，改由敌城 region 目标处理
  local w = standard_world()
  add_enemy_force(w, { visible = true, x = 12, y = 10, in_settlement = true })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("settlement force skipped attacks city", #w.region_attacks, 1)
  eq("settlement force skipped city key", w.region_attacks[1] and w.region_attacks[1].region, "r_enemy")
  eq("settlement force skipped no force attack", #w.attacks, 0)
  orders.cancel_queue()
end

do
  -- 坏目标预检跳过：最近目标 inspect 失败时选择次近有效目标
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_bad", { province = "p_home", owner = "enemy", x = 11, y = 10 })
  w:add_region("r_good", { province = "p_home", owner = "enemy", x = 20, y = 10 })
  local orig_get_region = w.cm.get_region
  function w.cm:get_region(key)
    if key == "r_bad" then
      return nil
    end
    return orig_get_region(self, key)
  end
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("bad target skipped attacks next", #w.region_attacks, 1)
  eq("bad target skipped next key", w.region_attacks[1] and w.region_attacks[1].region, "r_good")
  orders.cancel_queue()
end

do
  -- 统一选择器产出的 force 目标携带 char_cqi：中途换帅被检测为 changed
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  add_enemy_force(w, { visible = true, x = 15, y = 15 })
  w:add_char({ cqi = 1901, x = 15, y = 15, ap = 100, region_key = "r_enemy", forename = "SwapLord" })
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 30, 30)
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_garrison_legion(lid, "p_home")
  eq("char_cqi target staging escort moves", w.moves[1] and w.moves[1].cqi, 2002)
  w.force_defs[900].general = w.char_defs[1901]
  w:fire_halt(2002)
  w:advance(200)
  check("char_cqi target swap detected", contains_status(w, "orders_target_changed"))
  eq("char_cqi target swap keeps garrison directive", state.get_legion(lid).directive.mode, "garrison")
  orders.cancel_queue()
end

do
  -- 驻守最近为敌城时直接攻城（即使同省有更远敌军）
  local w = standard_world()
  add_enemy_force(w, { visible = true, x = 30, y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  eq("garrison nearest city attacks region", #w.region_attacks, 1)
  eq("garrison nearest city region key", w.region_attacks[1] and w.region_attacks[1].region, "r_enemy")
  eq("garrison nearest city no force attack", #w.attacks, 0)
  eq("garrison nearest city directive kept", state.get_legion(lid).directive.mode, "garrison")
  orders.cancel_queue()
end

do
  -- 驻守弱于最近敌军时避战，不攻击（也不改打同省敌城）
  local w = standard_world()
  local enemy_units = {}
  for i = 1, 4 do enemy_units[i] = make_unit(w, "e_t2", 2, 0) end
  add_enemy_force(w, { visible = true, x = 12, y = 10, units = enemy_units })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_garrison_legion(lid, "p_home")
  check("garrison avoid near force status", contains_status(w, "orders_garrison_avoid"))
  eq("garrison avoid near force no attack", #w.attacks, 0)
  eq("garrison avoid near force no region attack", #w.region_attacks, 0)
  eq("garrison avoid near force directive kept", state.get_legion(lid).directive.mode, "garrison")
  orders.cancel_queue()
end

do
  -- 驻守不跨省且不清指令
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_e_p2", { province = "p2", owner = "enemy", x = 30, y = 10 })
  w.region_defs["r_home"].adjacent = { "r_enemy", "r_e_p2" }
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("garrison stay ok", ok, true)
  eq("garrison stay msg", msg, "ok_garrison")
  check("garrison stay standby", contains_status(w, "orders_standby"))
  eq("garrison stay directive mode", state.get_legion(lid).directive.mode, "garrison")
  eq("garrison stay directive province", state.get_legion(lid).directive.province_key, "p_home")
  eq("garrison stay no attack", #w.region_attacks + #w.attacks, 0)
  local actions = orders.on_player_turn_start()
  eq("garrison stay next turn actions", actions, 0)
  eq("garrison stay next directive mode", state.get_legion(lid).directive.mode, "garrison")
  eq("garrison stay next no attack", #w.region_attacks + #w.attacks, 0)
end

do
  -- 攻占最近为敌军时先打敌军再打城
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  w:add_region("r_e_city", { province = "p_home", owner = "enemy", x = 30, y = 10 })
  add_enemy_force(w, { visible = true, x = 12, y = 10 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_conquer_legion(lid, "p_home")
  eq("conquer nearest force ok", ok, true)
  eq("conquer nearest force msg", msg, "ok_conquer")
  eq("conquer nearest force attacks force", #w.attacks, 1)
  eq("conquer nearest force defender", w.attacks[1] and w.attacks[1].defender, "character_cqi:1900")
  eq("conquer nearest force no region attack", #w.region_attacks, 0)
  eq("conquer nearest force directive mode", state.get_legion(lid).directive.mode, "conquer")
  eq("conquer nearest force directive province", state.get_legion(lid).directive.province_key, "p_home")
  orders.cancel_queue()
end

do
  -- 攻占清省条件：仍有敌城时不结束
  local w = standard_world()
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_conquer_legion(lid, "p_home")
  eq("conquer city remains attacks city", #w.region_attacks, 1)
  eq("conquer city remains directive kept", state.get_legion(lid).directive.mode, "conquer")
  eq("conquer city remains not done", contains_status(w, "orders_conquer_done"), false)
  orders.cancel_queue()
end

do
  -- 攻占清省条件：仍有可见敌军时不结束，下回合继续打
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  add_enemy_force(w, { visible = true, x = 15, y = 15 })
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  orders.order_conquer_legion(lid, "p_home")
  eq("conquer visible force attacks force", #w.attacks, 1)
  eq("conquer visible force not done", contains_status(w, "orders_conquer_done"), false)
  w:fire_halt(1001)
  w:advance(200)
  eq("conquer visible force kept after task", state.get_legion(lid).directive.mode, "conquer")
  local actions = orders.on_player_turn_start()
  eq("conquer visible force next turn actions", actions, 1)
  eq("conquer visible force next turn attacks again", #w.attacks, 2)
  eq("conquer visible force next turn not done", contains_status(w, "orders_conquer_done"), false)
  orders.cancel_queue()
end

do
  -- 仅剩不可见敌军：orders_conquer_hold 原地待命，不转省不清指令
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  add_enemy_force(w, { visible = false, x = 15, y = 15 })
  w:add_region("r_e_p2", { province = "p2", owner = "enemy", x = 30, y = 10 })
  w.region_defs["r_home"].adjacent = { "r_enemy", "r_e_p2" }
  w:set_char_pos(1001, 10, 10)
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_conquer_legion(lid, "p_home")
  eq("conquer hold ok", ok, true)
  eq("conquer hold msg", msg, "ok_conquer_hold")
  check("conquer hold status", contains_status(w, "orders_conquer_hold"))
  eq("conquer hold directive mode", state.get_legion(lid).directive.mode, "conquer")
  eq("conquer hold directive province", state.get_legion(lid).directive.province_key, "p_home")
  eq("conquer hold chain empty", #state.get_legion(lid).directive.chain_provinces, 0)
  eq("conquer hold no move", #w.moves, 0)
  eq("conquer hold no attack", #w.attacks + #w.region_attacks, 0)
  eq("conquer hold not busy", orders.is_busy(), false)
  orders.cancel_queue()
end

do
  -- 仅剩不可见敌军且有副队待收拢：返回 follow 收拢且保持 hold
  local w = standard_world()
  w.region_defs["r_enemy"].owner = "player"
  add_enemy_force(w, { visible = false, x = 15, y = 15 })
  w:set_char_pos(1001, 10, 10)
  w:set_char_pos(2002, 30, 30)
  bind(w)
  local lid = make_legion(501, { 502 })
  local ok, msg = orders.order_conquer_legion(lid, "p_home")
  eq("conquer hold regroup ok", ok, true)
  eq("conquer hold regroup msg", msg, "ok_conquer_hold")
  check("conquer hold regroup status", contains_status(w, "orders_conquer_hold"))
  eq("conquer hold regroup moves escort", w.moves[1] and w.moves[1].cqi, 2002)
  eq("conquer hold regroup directive province", state.get_legion(lid).directive.province_key, "p_home")
  orders.cancel_queue()
end

do
  -- 跨省链式推进：多相邻省选最近，更新 province_key + chain_provinces，orders_conquer_next
  local w = chain_world()
  w:add_region("r_e_p2", { province = "p2", owner = "enemy", x = 20, y = 10 })
  w:add_region("r_e_p3", { province = "p3", owner = "enemy", x = 55, y = 10 })
  bind(w)
  local lid = make_legion(501, {})
  local ok, msg = orders.order_conquer_legion(lid, "p1")
  eq("chain next ok", ok, true)
  eq("chain next msg", msg, "ok_conquer")
  check("chain next status", contains_status(w, "orders_conquer_next"))
  local d = state.get_legion(lid).directive
  eq("chain next directive mode", d.mode, "conquer")
  eq("chain next directive province", d.province_key, "p2")
  eq("chain next chain len", #d.chain_provinces, 1)
  eq("chain next chain[1]", d.chain_provinces[1], "p1")
  eq("chain next attacks new province", #w.region_attacks, 1)
  eq("chain next region key", w.region_attacks[1] and w.region_attacks[1].region, "r_e_p2")
  orders.cancel_queue()
end

do
  -- 下一省同距 tie-break：省名 key 升序
  local w = chain_world()
  w:add_region("r_e_p2", { province = "p2", owner = "enemy", x = 20, y = 10 })
  w:add_region("r_e_p3", { province = "p3", owner = "enemy", x = 20, y = 10 })
  bind(w)
  local lid = make_legion(501, {})
  orders.order_conquer_legion(lid, "p1")
  local d = state.get_legion(lid).directive
  eq("chain tie province key", d.province_key, "p2")
  eq("chain tie attacks r_e_p2", w.region_attacks[1] and w.region_attacks[1].region, "r_e_p2")
  orders.cancel_queue()
end

do
  -- 星型分叉：当前 p2 已清，经 chain 锚点 p1 邻接继续找 p3
  local w = chain_world()
  w:add_region("r_e_p3", { province = "p3", owner = "enemy", x = 25, y = 30 })
  bind(w)
  local lid = make_legion(501, {})
  state.set_legion_directive(lid, { mode = "conquer", province_key = "p2", chain_provinces = { "p1" } })
  local actions = orders.on_player_turn_start()
  eq("star branch actions", actions, 1)
  check("star branch status next", contains_status(w, "orders_conquer_next"))
  local d = state.get_legion(lid).directive
  eq("star branch directive province", d.province_key, "p3")
  eq("star branch chain len", #d.chain_provinces, 2)
  eq("star branch chain[1]", d.chain_provinces[1], "p1")
  eq("star branch chain[2]", d.chain_provinces[2], "p2")
  eq("star branch attacks p3 target", w.region_attacks[1] and w.region_attacks[1].region, "r_e_p3")
  orders.cancel_queue()
end

do
  -- 全部清完：orders_conquer_done 并清除指令
  local w = chain_world()
  bind(w)
  local lid = make_legion(501, {})
  state.set_legion_directive(lid, { mode = "conquer", province_key = "p1", chain_provinces = {} })
  local actions = orders.on_player_turn_start()
  eq("conquer all done actions", actions, 0)
  eq("conquer all done clears directive", state.get_legion(lid).directive.mode, "none")
  check("conquer all done status", contains_status(w, "orders_conquer_done"))
  eq("conquer all done no attacks", #w.attacks + #w.region_attacks, 0)
end

do
  -- on_post_battle conquer：可转下一省，且不额外发 post_battle_follow
  local w = chain_world()
  w:add_region("r_e_p2", { province = "p2", owner = "enemy", x = 20, y = 10 })
  bind(w)
  local lid = make_legion(501, {})
  state.set_legion_directive(lid, { mode = "conquer", province_key = "p1", chain_provinces = {} })
  eq("post battle conquer next marker", state.set_post_battle_legion(lid), true)
  local ok = orders.on_post_battle()
  eq("post battle conquer next ok", ok, true)
  check("post battle conquer next status", contains_status(w, "orders_conquer_next"))
  eq("post battle conquer next no follow status", contains_status(w, "orders_post_battle_follow"), false)
  local d = state.get_legion(lid).directive
  eq("post battle conquer next directive province", d.province_key, "p2")
  eq("post battle conquer next chain[1]", d.chain_provinces[1], "p1")
  eq("post battle conquer next attacks", w.region_attacks[1] and w.region_attacks[1].region, "r_e_p2")
  orders.cancel_queue()
end

do
  -- on_post_battle conquer：无后续省时清除指令并提示 done，不发 post_battle_follow
  local w = chain_world()
  bind(w)
  local lid = make_legion(501, {})
  state.set_legion_directive(lid, { mode = "conquer", province_key = "p1", chain_provinces = {} })
  eq("post battle conquer done marker", state.set_post_battle_legion(lid), true)
  local ok = orders.on_post_battle()
  eq("post battle conquer done ok", ok, true)
  check("post battle conquer done status", contains_status(w, "orders_conquer_done"))
  eq("post battle conquer done no follow status", contains_status(w, "orders_post_battle_follow"), false)
  eq("post battle conquer done clears directive", state.get_legion(lid).directive.mode, "none")
  eq("post battle conquer done not busy", orders.is_busy(), false)
end

do
  -- 空锚点 UI 查询：锚点无法解析时返回空表而非全图目标
  local w = chain_world()
  bind(w)
  eq("empty anchor player provinces", #orders.get_player_provinces(9999), 0)
  eq("empty anchor enemy forces", #orders.get_nearby_enemy_forces(9999), 0)
  eq("empty anchor enemy provinces", #orders.get_nearby_enemy_provinces(9999), 0)

  local w2 = create_world()
  w2:add_faction("player", { human = true })
  w2:add_faction("enemy", {})
  w2:set_at_war("player", "enemy")
  w2:add_char({ cqi = 1001, x = 10, y = 10, ap = 100, forename = "NoRegion" })
  w2:add_force({ cqi = 501, faction = "player", general = w2.char_defs[1001], units = { {} } })
  bind(w2)
  eq("no province anchor player provinces", #orders.get_player_provinces(501), 0)
  eq("no province anchor enemy forces", #orders.get_nearby_enemy_forces(501), 0)
  eq("no province anchor enemy provinces", #orders.get_nearby_enemy_provinces(501), 0)
end

print(string.format("orders tests: %d passed, %d failed", passed, failed))
return failed
