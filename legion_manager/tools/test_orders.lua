-- 军团管理 指令引擎离线单元测试（纯 Lua，配合 tools/run_lua.py 运行）
-- 覆盖：单队跟随、军团驻守（待命/回防/可见敌军出击/隐匿敌军不透视）、
-- 军团集结攻击串行顺序与副队补跟、单队攻击（军队/城池）与目标失效清理、
-- PendingBattle / DilemmaIssuedEvent 熔断与临时监听卸载、UI 目标查询接口。
-- 返回失败用例数（0 表示全部通过）。

local this = debug.getinfo(1, "S").source
if this:sub(1, 1) == "@" then
  this = this:sub(2)
end
local root = this:match("^(.*)[/\\]tools[/\\][^/\\]+$") or "."
root = root:gsub("\\", "/")

package.path = root .. "/src/?.lua;" .. package.path

local state = require("script/legion_manager/state")
local orders = require("script/legion_manager/orders")

local passed = 0
local failed = 0

local function check(name, cond, detail)
  if cond then
    passed = passed + 1
  else
    failed = failed + 1
    print("[FAIL] " .. name .. (detail ~= nil and (" :: " .. tostring(detail)) or ""))
  end
end

local function eq(name, actual, expected)
  if actual == expected then
    check(name, true)
  else
    check(name, false, "expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
  end
end

local function section(title)
  print("== " .. title .. " ==")
end

local function contains_status(w, key)
  for i = 1, #w.statuses do
    if w.statuses[i] == key then
      return true
    end
  end
  return false
end

local function count_listeners(w)
  local n = 0
  for _ in pairs(w.listeners) do
    n = n + 1
  end
  return n
end

local function has_listener_prefix(w, prefix)
  for key in pairs(w.listeners) do
    if key:sub(1, #prefix) == prefix then
      return true
    end
  end
  return false
end

local function count_map(w, map)
  local n = 0
  for _ in pairs(map) do
    n = n + 1
  end
  return n
end

-- =====================================================================
-- Mock WH3 世界
-- =====================================================================

local World = {}

local function new_world()
  local w = {}
  w.now = 0
  w.timers = {}
  w.timer_seq = 0
  w.listeners = {}
  w.factions = {}
  w.regions = {}
  w.region_defs = {}
  w.region_objs = {}
  w.forces = {}
  w.force_defs = {}
  w.force_objs = {}
  w.char_defs = {}
  w.char_objs = {}
  w.faction_objs = {}
  w.moves = {}
  w.attacks = {}
  w.region_attacks = {}
  w.enables = {}
  w.movement_monitors = {}
  w.halt_monitors = {}
  w.moving = {}
  w.loc = {}
  w.cco_names = {}
  w.statuses = {}
  w.player_key = "player"
  w.cm = {}
  w.core = {}
  w.common = {}
  return w
end

function World.get_faction(self, key)
  if key == nil then
    return nil
  end
  local cached = self.faction_objs[key]
  if cached ~= nil then
    return cached
  end
  local def = self.factions[key]
  if def == nil then
    return nil
  end
  local w = self
  local o = {}
  function o:name()
    return def.key
  end
  function o:is_human()
    return def.human == true
  end
  function o:is_null_interface()
    return false
  end
  function o:at_war_with(other)
    if other == nil then
      return false
    end
    local ok, other_key = pcall(function()
      return other:name()
    end)
    if not ok or other_key == nil then
      return false
    end
    return def.at_war[other_key] == true
  end
  function o:factions_at_war_with()
    local arr = {}
    for other_key in pairs(def.at_war) do
      local obj = w:get_faction(other_key)
      if obj ~= nil then
        arr[#arr + 1] = obj
      end
    end
    table.sort(arr, function(a, b)
      return a:name() < b:name()
    end)
    return w:make_list(arr)
  end
  function o:region_list()
    local arr = {}
    for i = 1, #w.regions do
      local r = w.regions[i]
      if r.owner == def.key then
        arr[#arr + 1] = w:get_region(r.key)
      end
    end
    return w:make_list(arr)
  end
  function o:military_force_list()
    local arr = {}
    for i = 1, #w.forces do
      local f = w.forces[i]
      if f.faction == def.key then
        arr[#arr + 1] = w:get_force(f.cqi)
      end
    end
    table.sort(arr, function(a, b)
      return a:command_queue_index() < b:command_queue_index()
    end)
    return w:make_list(arr)
  end
  self.faction_objs[key] = o
  return o
end

function World.get_region(self, key)
  if key == nil then
    return nil
  end
  local cached = self.region_objs[key]
  if cached ~= nil then
    return cached
  end
  local def = self.region_defs[key]
  if def == nil then
    return nil
  end
  local w = self
  local o = {}
  function o:name()
    return def.key
  end
  function o:province_name()
    return def.province
  end
  function o:owning_faction()
    if def.owner == nil then
      return nil
    end
    return w:get_faction(def.owner)
  end
  function o:is_abandoned()
    return def.abandoned == true
  end
  function o:is_province_capital()
    return def.capital == true
  end
  function o:is_visible_to_faction(key)
    return w:region_visible(def, key)
  end
  function o:settlement()
    return {
      logical_position_x = function()
        return def.x or 0
      end,
      logical_position_y = function()
        return def.y or 0
      end,
      display_position_x = function()
        return def.x or 0
      end,
      display_position_y = function()
        return def.y or 0
      end,
      is_visible_to_faction = function(_, key)
        return w:region_visible(def, key)
      end,
    }
  end
  self.region_objs[key] = o
  return o
end

function World.get_force(self, cqi)
  local cached = self.force_objs[cqi]
  if cached ~= nil then
    return cached
  end
  local def = self.force_defs[cqi]
  if def == nil then
    return nil
  end
  local w = self
  local o = {}
  function o:command_queue_index()
    return def.cqi
  end
  function o:cqi()
    return def.cqi
  end
  function o:has_general()
    return def.general ~= nil
  end
  function o:is_armed_citizenry()
    return def.citizenry == true
  end
  function o:faction()
    return w:get_faction(def.faction)
  end
  function o:general_character()
    if def.general == nil then
      return nil
    end
    return w:get_char(def.general)
  end
  function o:unit_list()
    return w:make_list(def.units or {})
  end
  function o:strength()
    return def.strength or 0
  end
  function o:upkeep()
    return def.upkeep or 0
  end
  self.force_objs[cqi] = o
  return o
end

function World.get_char(self, cqi_or_def)
  local def = nil
  if type(cqi_or_def) == "table" then
    def = cqi_or_def
  else
    def = self.char_defs[cqi_or_def]
  end
  if def == nil then
    return nil
  end
  local cached = self.char_objs[def.cqi]
  if cached ~= nil then
    return cached
  end
  local w = self
  local o = {}
  function o:cqi()
    return def.cqi
  end
  function o:command_queue_index()
    return def.cqi
  end
  function o:has_region()
    return def.region_key ~= nil
  end
  function o:region()
    if def.region_key == nil then
      return nil
    end
    return w:get_region(def.region_key)
  end
  function o:is_visible_to_faction(key)
    return w:char_visible(def, key)
  end
  function o:action_points_remaining_percent()
    return def.ap or 0
  end
  function o:logical_position_x()
    return def.x or 0
  end
  function o:logical_position_y()
    return def.y or 0
  end
  function o:display_position_x()
    return def.x or 0
  end
  function o:display_position_y()
    return def.y or 0
  end
  function o:get_forename()
    return def.forename or ("fore" .. tostring(def.cqi))
  end
  function o:get_surname()
    return def.surname or ("sur" .. tostring(def.cqi))
  end
  function o:is_wounded()
    return def.wounded == true
  end
  self.char_objs[def.cqi] = o
  return o
end

function World.make_list(self, items)
  local list = { items = items }
  function list:num_items()
    return #items
  end
  function list:item_at(index)
    return items[index + 1]
  end
  function list:item(index)
    return items[index + 1]
  end
  return list
end

function World.region_visible(self, def, key)
  if def.visible_to ~= nil then
    return def.visible_to == key
  end
  if def.visible ~= nil then
    return def.visible == true
  end
  return true
end

function World.char_visible(self, def, key)
  if def.visible_to ~= nil then
    return def.visible_to == key
  end
  if def.visible ~= nil then
    return def.visible == true
  end
  return true
end

function World.add_faction(self, key, opts)
  opts = opts or {}
  local def = {
    key = key,
    human = opts.human == true,
    at_war = {},
  }
  self.factions[key] = def
  self.faction_objs[key] = nil
  return def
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
  if def.units == nil then
    def.units = {}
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
    if self.forces[i].cqi == cqi then
      table.remove(self.forces, i)
    end
  end
end

function World.set_char_pos(self, cqi, x, y)
  local def = self.char_defs[cqi]
  if def ~= nil then
    def.x = x
    def.y = y
  end
end

function World.province_name_of(self, region_key)
  local r = self.region_defs[region_key]
  if r == nil then
    return ""
  end
  return self.loc["provinces_onscreen_" .. r.province] or r.province
end

function World.force_details(self)
  local list = {}
  local set = {}
  for i = 1, #self.forces do
    local def = self.forces[i]
    if def.faction == self.player_key and def.general ~= nil and def.citizenry ~= true then
      local g = def.general
      list[#list + 1] = {
        mf_cqi = def.cqi,
        char_cqi = g.cqi,
        leader_name = self.cco_names[tostring(g.cqi)] or "",
        portrait_path = "",
        unit_count = #(def.units or {}),
        unit_capacity = 20,
        strength = def.strength or 0,
        upkeep = def.upkeep or 0,
        ap_percent = g.ap or 0,
        province_key = g.region_key or "",
        province_name = g.region_key ~= nil and self:province_name_of(g.region_key) or "",
        pos_x = g.x or 0,
        pos_y = g.y or 0,
        display_x = g.x or 0,
        display_y = g.y or 0,
        stance = "",
      }
      set[def.cqi] = true
    end
  end
  return list, set
end

-- ---------------- 时钟 ----------------

function World.add_timer(self, fn, ms, name)
  self.timer_seq = self.timer_seq + 1
  self.timers[#self.timers + 1] = {
    id = self.timer_seq,
    due = self.now + (ms or 0),
    fn = fn,
    name = name,
  }
end

function World.advance(self, ms)
  local target = self.now + (ms or 0)
  while true do
    local picked = nil
    for i = 1, #self.timers do
      local t = self.timers[i]
      if t.due <= target then
        if picked == nil or t.due < picked.due or (t.due == picked.due and t.id < picked.id) then
          picked = t
        end
      end
    end
    if picked == nil then
      break
    end
    for i = #self.timers, 1, -1 do
      if self.timers[i] == picked then
        table.remove(self.timers, i)
        break
      end
    end
    if picked.due > self.now then
      self.now = picked.due
    end
    pcall(picked.fn)
  end
  if target > self.now then
    self.now = target
  end
end

-- ---------------- cm ----------------

function World.init_cm(self)
  local w = self
  function w.cm:get_local_faction_name(flag)
    return w.player_key
  end
  function w.cm:get_faction(key)
    return w:get_faction(key)
  end
  function w.cm:get_region(key)
    return w:get_region(key)
  end
  function w.cm:get_military_force_by_cqi(cqi)
    local n = tonumber(cqi)
    if n == nil then
      return nil
    end
    return w:get_force(n)
  end
  function w.cm:get_character_by_cqi(cqi)
    local n = tonumber(cqi)
    if n == nil then
      return nil
    end
    return w:get_char(n)
  end
  function w.cm:char_lookup_str(value)
    local n = tonumber(value)
    if n == nil then
      return nil
    end
    return "character_cqi:" .. tostring(n)
  end
  function w.cm:enable_movement_for_character(char_str)
    w.enables[#w.enables + 1] = char_str
  end
  function w.cm:move_to(char_str, x, y)
    local cqi = nil
    if type(char_str) == "string" then
      cqi = tonumber(char_str:match("^character_cqi:(%-?%d+)$"))
    end
    w.moves[#w.moves + 1] = { char_str = char_str, cqi = cqi, x = x, y = y }
    if cqi ~= nil then
      local def = w.char_defs[cqi]
      if def ~= nil then
        def.x = x
        def.y = y
      end
      w.moving[cqi] = true
    end
  end
  function w.cm:attack(attacker, defender, siege, ignore)
    w.attacks[#w.attacks + 1] = {
      attacker = attacker,
      defender = defender,
      siege = siege,
      ignore = ignore,
    }
  end
  function w.cm:attack_region(attacker, region_key, siege)
    w.region_attacks[#w.region_attacks + 1] = {
      attacker = attacker,
      region = region_key,
      siege = siege,
    }
  end
  function w.cm:notify_on_character_movement(process, cqi, callback)
    w.movement_monitors[process] = { cqi = cqi, callback = callback }
  end
  function w.cm:stop_notify_on_character_movement(process)
    w.movement_monitors[process] = nil
  end
  function w.cm:notify_on_character_halt(cqi, callback, must_move_first)
    local arr = w.halt_monitors[cqi]
    if arr == nil then
      arr = {}
      w.halt_monitors[cqi] = arr
    end
    arr[#arr + 1] = callback
  end
  function w.cm:stop_notify_on_character_halt(cqi)
    w.halt_monitors[cqi] = nil
  end
  function w.cm:is_character_moving(cqi, moving_cb, not_moving_cb)
    if w.moving[cqi] then
      if moving_cb ~= nil then
        moving_cb()
      end
    else
      if not_moving_cb ~= nil then
        not_moving_cb()
      end
    end
  end
  function w.cm:real_callback(fn, ms, name)
    w:add_timer(fn, ms, name)
  end
  function w.cm:callback(fn, seconds, name)
    w:add_timer(fn, (seconds or 0) * 1000, name)
  end
  function w.cm:remove_real_callback(name)
    for i = #w.timers, 1, -1 do
      if w.timers[i].name == name then
        table.remove(w.timers, i)
      end
    end
  end
  function w.cm:remove_callback(name)
    w.cm:remove_real_callback(name)
  end
end

function World.fire_movement(self, cqi)
  local keys = {}
  for process, mon in pairs(self.movement_monitors) do
    if mon.cqi == cqi then
      keys[#keys + 1] = process
    end
  end
  table.sort(keys)
  for i = 1, #keys do
    local mon = self.movement_monitors[keys[i]]
    self.movement_monitors[keys[i]] = nil
    if mon ~= nil and type(mon.callback) == "function" then
      pcall(mon.callback)
    end
  end
  self.moving[cqi] = true
end

function World.fire_halt(self, cqi)
  self.moving[cqi] = false
  local arr = self.halt_monitors[cqi]
  self.halt_monitors[cqi] = nil
  if arr ~= nil then
    for i = 1, #arr do
      pcall(arr[i])
    end
  end
end

-- ---------------- core / common / cco ----------------

function World.init_core(self)
  local w = self
  function w.core:add_listener(key, event, condition, callback, persistent)
    w.listeners[key] = {
      event = event,
      condition = condition,
      callback = callback,
      persistent = persistent,
    }
  end
  function w.core:remove_listener(key)
    w.listeners[key] = nil
  end
end

function World.trigger_event(self, event, context)
  local keys = {}
  for key, listener in pairs(self.listeners) do
    if listener.event == event then
      keys[#keys + 1] = key
    end
  end
  table.sort(keys)
  for i = 1, #keys do
    local listener = self.listeners[keys[i]]
    if listener ~= nil then
      local ok, pass = pcall(listener.condition, context)
      if ok and pass then
        pcall(listener.callback, context)
      end
    end
  end
end

function World.init_common(self)
  local w = self
  self.common.get_localised_string = function(key)
    return w.loc[key]
  end
end

function World.cco(self, kind, id)
  local w = self
  return {
    Call = function(_, expression)
      if expression == "Name" then
        return w.cco_names[tostring(id)]
      end
      return ""
    end,
  }
end

local function create_world()
  local w = new_world()
  setmetatable(w, { __index = World })
  w:init_cm()
  w:init_core()
  w:init_common()
  return w
end

-- ---------------- 绑定 orders/state ----------------

local function bind(w)
  if orders.is_busy() then
    orders.cancel_queue()
  end
  w.statuses = {}
  state.set_env({
    cm = w.cm,
    common = w.common,
    cco = function(kind, id)
      return w:cco(kind, id)
    end,
    out = function() end,
  })
  state.set_force_provider(function()
    return w:force_details()
  end)
  orders.set_env({
    cm = w.cm,
    core = w.core,
    common = w.common,
    cco = function(kind, id)
      return w:cco(kind, id)
    end,
    out = function() end,
  })
  orders.init(state, function(status)
    w.statuses[#w.statuses + 1] = status
  end)
  state.reset("player")
end

local function make_legion(leader_mf, member_mfs)
  local id = state.create_legion("测试军团", leader_mf)
  for i = 1, #member_mfs do
    state.add_member(id, member_mfs[i])
  end
  return id
end

-- 标准场景：玩家军团 501 + 502 + 503，敌方 900
local function standard_world()
  local w = create_world()
  w:add_faction("player", { human = true })
  w:add_faction("enemy", {})
  w:set_at_war("player", "enemy")

  w:add_region("r_home", { province = "p_home", owner = "player", capital = true, x = 10, y = 10 })
  w:add_region("r_home2", { province = "p_home", owner = "player", x = 40, y = 40 })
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
  w.loc["regions_onscreen_r_home"] = "Home Town"
  w.loc["regions_onscreen_r_enemy"] = "Enemy Town"
  w.loc["factions_screen_name_enemy"] = "Enemy Faction"
  w.cco_names["1900"] = "Enemy Lord"
  return w
end

local function add_enemy_force(w, opts)
  opts = opts or {}
  local ch = opts.char or w.char_defs[1900]
  if opts.visible ~= nil then
    ch.visible = opts.visible
  end
  w:add_force({
    cqi = opts.cqi or 900,
    faction = "enemy",
    general = ch,
    units = opts.units or { {}, {}, {}, {} },
  })
end

-- =====================================================================
-- 1. 单队跟随
-- =====================================================================
section("order_follow_unit")

do
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  eq("legion created", type(lid), "number")

  local ok, msg = orders.order_follow_unit(502)
  eq("follow ok", ok, true)
  eq("follow msg", msg, "ok_follow")
  eq("follow directive", state.get_effective_directive(502).mode, "follow")
  eq("follow immediate moves", #w.moves, 1)
  eq("follow move char uses lookup", w.moves[1].char_str, "character_cqi:2002")
  eq("follow move target x", w.moves[1].x, 10)
  eq("follow move target y", w.moves[1].y, 10)
  eq("orders busy after dispatch", orders.is_busy(), true)
  eq("temporary guards mounted", count_listeners(w), 2)
  check("orders_started status", contains_status(w, "orders_started"))

  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("follow queue finished", orders.is_busy(), false)
  eq("follow listeners unloaded", count_listeners(w), 0)
  eq("follow movement monitors cleaned", count_map(w, w.movement_monitors), 0)
  eq("follow halt monitors cleaned", count_map(w, w.halt_monitors), 0)
  check("orders_done status", contains_status(w, "orders_done"))

  -- 回合开始自动再跟
  w:set_char_pos(1001, 30, 40)
  w:set_char_pos(2002, 10, 10)
  local actions = orders.on_player_turn_start()
  eq("turn start follow actions", actions, 1)
  eq("turn start move count", #w.moves, 2)
  eq("turn start move x", w.moves[2].x, 30)
  eq("turn start move y", w.moves[2].y, 40)
  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("turn start queue finished", orders.is_busy(), false)

  -- 无行动力时不立即移动，但指令保留
  w.char_defs[2002].ap = 0
  w:set_char_pos(1001, 50, 50)
  local ok2, msg2 = orders.order_follow_unit(502)
  eq("follow with no AP ok", ok2, true)
  eq("follow with no AP msg", msg2, "ok_follow")
  eq("follow with no AP no move", #w.moves, 2)
  eq("follow with no AP keeps directive", state.get_effective_directive(502).mode, "follow")
  w.char_defs[2002].ap = 100
end

do
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  local ok = orders.is_busy()
  eq("idle initial", ok, false)
  eq("cancel idle queue", orders.cancel_queue(), false)
  eq("leader cannot follow", select(2, orders.order_follow_unit(501)), "err_is_leader")
  eq("outsider cannot follow", select(2, orders.order_follow_unit(999)), "err_not_in_legion")
end

-- =====================================================================
-- 2. 军团驻守
-- =====================================================================
section("order_garrison_legion")

do
  -- 省内无敌人：原地待命
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("garrison standby ok", ok, true)
  eq("garrison standby msg", msg, "ok_garrison")
  eq("garrison directive mode", state.get_legion(lid).directive.mode, "garrison")
  eq("garrison directive province", state.get_legion(lid).directive.province_key, "p_home")
  eq("garrison standby no moves", #w.moves, 0)
  eq("garrison standby not busy", orders.is_busy(), false)
  check("garrison standby status", contains_status(w, "orders_standby"))
end

do
  -- 主帅在省外：先回防省首府，成员随后跟进
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  w.char_defs[1001].region_key = "r_away"
  w:set_char_pos(1001, 60, 60)

  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("garrison defend ok", ok, true)
  eq("garrison defend move count", #w.moves, 1)
  eq("garrison defend leader first", w.moves[1].cqi, 1001)
  eq("garrison defend target x", w.moves[1].x, 10)
  eq("garrison defend target y", w.moves[1].y, 10)

  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("garrison defend member follows", #w.moves, 2)
  eq("garrison defend member cqi", w.moves[2].cqi, 2002)
  eq("garrison defend member x", w.moves[2].x, 10)
  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("garrison defend done", orders.is_busy(), false)
end

do
  -- 省内有可见敌军：副队先集结，主帅再进攻
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  local lid = make_legion(501, { 502 })
  local ok, msg = orders.order_garrison_legion(lid, "p_home")
  eq("garrison attack ok", ok, true)
  eq("garrison attack msg", msg, "ok_garrison")
  eq("garrison attack first move is member", w.moves[1].cqi, 2002)
  eq("garrison attack first move x", w.moves[1].x, 10)

  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("garrison attack dispatched", #w.attacks, 1)
  eq("garrison attack attacker", w.attacks[1].attacker, "character_cqi:1001")
  eq("garrison attack defender", w.attacks[1].defender, "character_cqi:1900")
  eq("garrison attack keeps directive", state.get_legion(lid).directive.mode, "garrison")

  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("garrison attack done", orders.is_busy(), false)
end

do
  -- 隐匿伏击敌军不可见：不出击
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  add_enemy_force(w, { visible = false })
  orders.order_garrison_legion(lid, "p_home")
  eq("invisible enemy no attack", #w.attacks, 0)
  eq("invisible enemy no move", #w.moves, 0)
  eq("invisible enemy standby", orders.is_busy(), false)
  check("invisible enemy standby status", contains_status(w, "orders_standby"))
end

do
  -- 主帅在省外且敌军不可见：回防而不出击
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  add_enemy_force(w, { visible = false })
  w.char_defs[1001].region_key = "r_away"
  w:set_char_pos(1001, 60, 60)
  orders.order_garrison_legion(lid, "p_home")
  eq("invisible enemy defend no attack", #w.attacks, 0)
  eq("invisible enemy defend leader move", #w.moves, 1)
  eq("invisible enemy defend leader cqi", w.moves[1].cqi, 1001)
end

-- =====================================================================
-- 3. 军团集结攻击（rally_then_attack）
-- =====================================================================
section("rally_then_attack")

do
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  local lid = make_legion(501, { 502, 503 })

  local ok, msg = orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("legion attack ok", ok, true)
  eq("legion attack msg", msg, "ok_attack")
  eq("legion attack directive", state.get_legion(lid).directive.mode, "attack")
  eq("legion attack directive kind", state.get_legion(lid).directive.target_kind, "force")
  eq("legion attack directive id", state.get_legion(lid).directive.target_id, 900)

  -- 串行：先副队 1
  eq("rally first escort", #w.moves, 1)
  eq("rally first escort cqi", w.moves[1].cqi, 2002)
  eq("rally first escort x", w.moves[1].x, 10)
  eq("rally no attack yet", #w.attacks, 0)

  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("rally second escort", #w.moves, 2)
  eq("rally second escort cqi", w.moves[2].cqi, 2003)
  eq("rally still no attack", #w.attacks, 0)

  w:fire_movement(2003)
  w:fire_halt(2003)
  w:advance(200)
  eq("rally leader attacks last", #w.attacks, 1)
  eq("rally attacker", w.attacks[1].attacker, "character_cqi:1001")
  eq("rally defender", w.attacks[1].defender, "character_cqi:1900")

  -- 主帅停步且位置变化 -> 副队补跟一次（串行：先 1 后 2）
  w:set_char_pos(1001, 14, 14)
  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("rally follow-up first member", #w.moves, 3)
  eq("rally follow-up member1", w.moves[3].cqi, 2002)
  eq("rally follow-up member1 x", w.moves[3].x, 14)

  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("rally follow-up second member", #w.moves, 4)
  eq("rally follow-up member2", w.moves[4].cqi, 2003)
  eq("rally follow-up member2 y", w.moves[4].y, 14)

  w:fire_movement(2003)
  w:fire_halt(2003)
  w:advance(200)
  eq("rally queue done", orders.is_busy(), false)
end

do
  -- 主帅停在原地且未接敌：不再补跟
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_attack_legion(lid, { kind = "region", id = "r_enemy" })
  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("region attack dispatched", #w.region_attacks, 1)
  eq("region attack attacker", w.region_attacks[1].attacker, "character_cqi:1001")
  eq("region attack region", w.region_attacks[1].region, "r_enemy")
  eq("region attack siege flag", w.region_attacks[1].siege, false)
  eq("region attack no move attack", #w.attacks, 0)

  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("region attack no follow-up", #w.moves, 1)
  eq("region attack done", orders.is_busy(), false)
end

-- =====================================================================
-- 4. 单队攻击与目标失效清理
-- =====================================================================
section("order_attack_unit")

do
  local w = standard_world()
  bind(w)
  add_enemy_force(w)

  local ok, msg = orders.order_attack_unit(501, { kind = "force", id = 900 })
  eq("unit attack force ok", ok, true)
  eq("unit attack force msg", msg, "ok_attack")
  eq("unit attack force directive", state.get_effective_directive(501).mode, "attack")
  eq("unit attack force dispatched", #w.attacks, 1)
  eq("unit attack force attacker", w.attacks[1].attacker, "character_cqi:1001")
  eq("unit attack force defender", w.attacks[1].defender, "character_cqi:1900")
  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("unit attack force done", orders.is_busy(), false)

  ok, msg = orders.order_attack_unit(501, { kind = "region", id = "r_enemy" })
  eq("unit attack region ok", ok, true)
  eq("unit attack region msg", msg, "ok_attack")
  eq("unit attack region dispatched", #w.region_attacks, 1)
  eq("unit attack region attacker", w.region_attacks[1].attacker, "character_cqi:1001")
  eq("unit attack region key", w.region_attacks[1].region, "r_enemy")
  eq("unit attack region no army attack", #w.attacks, 1)
  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("unit attack region done", orders.is_busy(), false)
end

do
  -- 目标已灭：自动清除指令，不派发攻击
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  w:remove_force(900)

  local ok = orders.order_attack_unit(501, { kind = "force", id = 900 })
  eq("dead target order still writes directive", ok, true)
  eq("dead target clears directive", state.get_effective_directive(501).mode, "none")
  eq("dead target no attack", #w.attacks, 0)
  check("dead target status", contains_status(w, "orders_target_gone"))
  w:advance(50)
  eq("dead target queue done", orders.is_busy(), false)
end

do
  -- 目标城池已归玩家：自动清除
  local w = standard_world()
  bind(w)
  local ok = orders.order_attack_unit(501, { kind = "region", id = "r_home" })
  eq("friendly region order writes directive", ok, true)
  eq("friendly region clears directive", state.get_effective_directive(501).mode, "none")
  eq("friendly region no attack", #w.region_attacks, 0)
  check("friendly region status", contains_status(w, "orders_target_friendly"))
  w:advance(50)
end

do
  -- 目标派系未开战：自动清除
  local w = standard_world()
  w:add_faction("neutral", {})
  w:add_char({ cqi = 1950, x = 16, y = 16, ap = 100, region_key = "r_enemy", forename = "NeutralLord" })
  w:add_force({ cqi = 950, faction = "neutral", general = w.char_defs[1950], units = { {} } })
  bind(w)

  local ok = orders.order_attack_unit(501, { kind = "force", id = 950 })
  eq("peace target order writes directive", ok, true)
  eq("peace target clears directive", state.get_effective_directive(501).mode, "none")
  eq("peace target no attack", #w.attacks, 0)
  check("peace target status", contains_status(w, "orders_target_peace"))
  w:advance(50)
end

-- =====================================================================
-- 5. 熔断事件与临时监听卸载
-- =====================================================================
section("queue circuit breakers")

do
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  local lid = make_legion(501, { 502, 503 })
  orders.order_attack_legion(lid, { kind = "force", id = 900 })
  eq("battle guard mounted", count_listeners(w), 2)
  check("guard keys present", has_listener_prefix(w, "legion_manager_orders_guard_"))

  w:trigger_event("PendingBattle", {})
  eq("pending battle clears queue", orders.is_busy(), false)
  check("pending battle status", contains_status(w, "orders_interrupted_battle"))
  eq("pending battle unloads guards", count_listeners(w), 0)
  eq("pending battle stops halt monitor", count_map(w, w.halt_monitors), 0)
  eq("pending battle stops movement monitor", count_map(w, w.movement_monitors), 0)

  w:advance(5000)
  eq("pending battle no further moves", #w.moves, 1)
  eq("pending battle no further attacks", #w.attacks, 0)
end

do
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  orders.order_follow_unit(502)
  w:trigger_event("DilemmaIssuedEvent", {})
  eq("dilemma clears queue", orders.is_busy(), false)
  check("dilemma status", contains_status(w, "orders_interrupted_dilemma"))
  eq("dilemma unloads guards", count_listeners(w), 0)
  w:advance(5000)
  eq("dilemma no further moves", #w.moves, 1)
end

do
  -- 8 秒兜底：漏发 halt 且角色已静止时继续下一条
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  local lid = make_legion(501, { 502, 503 })
  orders.rally_then_attack(lid, { kind = "force", id = 900 })
  eq("timeout first move", #w.moves, 1)
  w.moving[2002] = false
  w:advance(8000)
  w:advance(200)
  eq("timeout advances to next step", #w.moves, 2)
  eq("timeout next cqi", w.moves[2].cqi, 2003)
end

-- =====================================================================
-- 6. 玩家回合开始：持续指令
-- =====================================================================
section("on_player_turn_start directives")

do
  -- 军团 attack 指令：回合开始自动集结进攻
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  local lid = make_legion(501, { 502 })
  state.set_legion_directive(lid, { mode = "attack", target_kind = "force", target_id = 900 })
  local actions = orders.on_player_turn_start()
  eq("turn start legion attack actions", actions, 1)
  eq("turn start legion attack first escort", #w.moves, 1)
  eq("turn start legion attack escort cqi", w.moves[1].cqi, 2002)
  w:fire_movement(2002)
  w:fire_halt(2002)
  w:advance(200)
  eq("turn start legion attack dispatched", #w.attacks, 1)
  eq("turn start legion attack defender", w.attacks[1].defender, "character_cqi:1900")
  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("turn start legion attack done", orders.is_busy(), false)
end

do
  -- 军团 attack 目标失效：清除指令且不出兵
  local w = standard_world()
  bind(w)
  local lid = make_legion(501, { 502 })
  state.set_legion_directive(lid, { mode = "attack", target_kind = "force", target_id = 999 })
  local actions = orders.on_player_turn_start()
  eq("turn start invalid legion attack actions", actions, 0)
  eq("turn start invalid legion attack cleared", state.get_legion(lid).directive.mode, "none")
  eq("turn start invalid legion attack no moves", #w.moves, 0)
  check("turn start invalid legion status", contains_status(w, "orders_target_cleared"))
end

do
  -- 单队独立 attack 指令：回合开始立即进攻
  local w = standard_world()
  bind(w)
  add_enemy_force(w)
  state.set_force_directive(501, { mode = "attack", target_kind = "force", target_id = 900 })
  local actions = orders.on_player_turn_start()
  eq("turn start force attack actions", actions, 1)
  eq("turn start force attack dispatched", #w.attacks, 1)
  eq("turn start force attack attacker", w.attacks[1].attacker, "character_cqi:1001")
  eq("turn start force attack defender", w.attacks[1].defender, "character_cqi:1900")
  w:fire_movement(1001)
  w:fire_halt(1001)
  w:advance(200)
  eq("turn start force attack done", orders.is_busy(), false)
end

do
  -- 单队独立 attack 目标失效：清除
  local w = standard_world()
  bind(w)
  state.set_force_directive(501, { mode = "attack", target_kind = "force", target_id = 999 })
  local actions = orders.on_player_turn_start()
  eq("turn start invalid force attack actions", actions, 0)
  eq("turn start invalid force attack cleared", state.get_effective_directive(501).mode, "none")
  eq("turn start invalid force attack no moves", #w.moves, 0)
end

-- =====================================================================
-- 7. UI 目标查询
-- =====================================================================
section("UI target queries")

do
  local w = create_world()
  w:add_faction("player", { human = true })
  w:add_faction("enemy", {})
  w:set_at_war("player", "enemy")

  w:add_region("r_a1", { province = "p_alpha", owner = "player", capital = true, x = 1, y = 1 })
  w:add_region("r_a2", { province = "p_alpha", owner = "player", x = 2, y = 2 })
  w:add_region("r_b1", { province = "p_beta", owner = "player", capital = true, x = 3, y = 3 })
  w:add_region("r_e1", { province = "p_alpha", owner = "enemy", capital = true, x = 4, y = 4 })
  w:add_region("r_e2", { province = "p_beta", owner = "enemy", x = 5, y = 5, visible = false })

  w:add_char({ cqi = 1001, x = 1, y = 1, ap = 100, region_key = "r_a1" })
  w:add_char({ cqi = 1900, x = 4, y = 4, ap = 100, region_key = "r_e1", forename = "EnemyLord" })
  w:add_char({ cqi = 1902, x = 5, y = 5, ap = 100, region_key = "r_e2", forename = "HiddenLord", visible = false })
  w:add_force({ cqi = 501, faction = "player", general = w.char_defs[1001], units = { {} } })
  w:add_force({ cqi = 900, faction = "enemy", general = w.char_defs[1900], units = { {}, {}, {}, {} } })
  w:add_force({ cqi = 902, faction = "enemy", general = w.char_defs[1902], units = { {} } })

  w.loc["provinces_onscreen_p_alpha"] = "Alpha Province"
  w.loc["provinces_onscreen_p_beta"] = "Beta Province"
  w.loc["regions_onscreen_r_e1"] = "Enemy Town"
  w.loc["regions_onscreen_r_e2"] = "Hidden Town"
  w.loc["factions_screen_name_enemy"] = "Enemy Faction"
  w.cco_names["1900"] = "Enemy Lord"
  bind(w)

  local provinces = orders.get_player_provinces()
  eq("provinces count", #provinces, 2)
  eq("provinces sorted first", provinces[1].province_name, "Alpha Province")
  eq("provinces sorted second", provinces[2].province_name, "Beta Province")
  eq("alpha region count", provinces[1].region_count, 2)
  eq("beta region count", provinces[2].region_count, 1)
  eq("alpha key", provinces[1].province_key, "p_alpha")

  local targets = orders.get_visible_enemy_targets()
  local force_target = nil
  local region_target = nil
  for i = 1, #targets do
    if targets[i].kind == "force" and targets[i].id == 900 then
      force_target = targets[i]
    elseif targets[i].kind == "region" and targets[i].id == "r_e1" then
      region_target = targets[i]
    end
  end
  check("visible force target present", force_target ~= nil)
  check("visible region target present", region_target ~= nil)
  if force_target ~= nil then
    eq("force target name", force_target.name, "Enemy Lord")
    eq("force target faction", force_target.faction_name, "Enemy Faction")
    eq("force target province", force_target.province_name, "Alpha Province")
    eq("force target unit count", force_target.unit_count, 4)
  end
  if region_target ~= nil then
    eq("region target name", region_target.name, "Enemy Town")
    eq("region target faction", region_target.faction_name, "Enemy Faction")
    eq("region target province", region_target.province_name, "Alpha Province")
  end

  local hidden_found = false
  for i = 1, #targets do
    if targets[i].kind == "force" and targets[i].id == 902 then
      hidden_found = true
    end
    if targets[i].kind == "region" and targets[i].id == "r_e2" then
      hidden_found = true
    end
  end
  check("invisible targets filtered", hidden_found == false)
end

-- =====================================================================

print(string.format("orders tests: %d passed, %d failed", passed, failed))
return failed
