-- 军团管理 阶段一 离线单元测试（纯 Lua，可配合 tools/run_lua.py 运行）
-- 覆盖：json 编解码、玩家军队引擎读取（mock）、编组 CRUD/互斥/指令、
-- reconcile 与渲染快照、JSON 存档往返与容错、入口脚本回调/监听桥接。
-- 返回失败用例数（0 表示全部通过）。

local this = debug.getinfo(1, "S").source
if this:sub(1, 1) == "@" then
  this = this:sub(2)
end
local root = this:match("^(.*)[/\\]tools[/\\][^/\\]+$") or "."
root = root:gsub("\\", "/")

package.path = root .. "/src/?.lua;" .. package.path

local json = require("script/legion_manager/json")
local state = require("script/legion_manager/state")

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

local function deep_copy(v)
  if type(v) ~= "table" then
    return v
  end
  local out = {}
  for k, val in pairs(v) do
    out[k] = deep_copy(val)
  end
  return out
end

-- =====================================================================
-- 1. JSON 编解码
-- =====================================================================
section("json.lua")

eq("encode integer", json.encode(42), "42")
eq("encode negative", json.encode(-3), "-3")
eq("encode float", json.encode(1.5), "1.5")
eq("encode true", json.encode(true), "true")
eq("encode false", json.encode(false), "false")
eq("encode nil -> null", json.encode(nil), "null")
eq("encode empty table", json.encode({}), "{}")
eq("encode array", json.encode({ 10, 20, 30 }), "[10,20,30]")
eq("encode nested", json.encode({ a = { 1, 2 }, b = { c = true } }), '{"a":[1,2],"b":{"c":true}}')

do
  local s = "你好，世界！UTF-8 中文"
  local decoded = json.decode(json.encode(s))
  eq("UTF-8 Chinese roundtrip", decoded, s)
end

do
  local s = 'a"b\\c\nd\re\tf\b\f'
  local enc = json.encode(s)
  local decoded = json.decode(enc)
  eq("escape chars roundtrip", decoded, s)
  check("escape contains escaped slash", enc:match('\\\\') ~= nil, enc)
  check("escape contains escaped newline", enc:match("\\n") ~= nil, enc)
end

do
  local enc = json.encode("\1")
  check("control char encoded as \\u0001", enc:match("\\u0001") ~= nil, enc)
  eq("control char decode", json.decode(enc), "\1")
end

eq("unicode escape decode", json.decode('"\\u4e2d\\u6587"'), "中文")
eq("surrogate pair decode", json.decode('"\\ud83d\\ude00"'), "\240\159\152\128")
eq("escaped slash decode", json.decode('"a\\/b"'), "a/b")
eq("whitespace tolerant", json.decode('  { "a" : [ 1 , 2 ] , "b" : true }  ').b, true)

do
  local orig = {
    list = { 1, 2, { 3, 4 } },
    map = { x = "中文", y = true, z = 1.25 },
    str = 'q"w\\e\n',
  }
  local decoded = json.decode(json.encode(orig))
  eq("nested roundtrip canonical", json.encode(decoded), json.encode(orig))
end

do
  local v = json.decode(json.encode({ [1] = "a", [true] = true, foo = 1 }))
  eq("numeric key becomes string", v["1"], "a")
  eq("boolean key becomes string", v["true"], true)
  eq("string key preserved", v.foo, 1)
end

do
  local v = json.decode('{"a":null,"b":2}')
  eq("null field omitted", v.a, nil)
  eq("field after null", v.b, 2)
  local nv, nerr = json.decode("null")
  eq("decode null value", nv, nil)
  eq("decode null no error", nerr, nil)
end

do
  local empty_obj = json.decode("{}")
  check("decode empty object", type(empty_obj) == "table" and next(empty_obj) == nil)
  local empty_arr = json.decode("[]")
  check("decode empty array", type(empty_arr) == "table" and next(empty_arr) == nil)
end

do
  local bad_cases = {
    "{",
    "[1,]",
    '"abc',
    "123abc",
    '{"a":}',
    "",
    "{a:1}",
    '"\\u12"',
    '"\\q"',
  }
  for i = 1, #bad_cases do
    local v, err = json.decode(bad_cases[i])
    check("invalid json case " .. i .. " returns nil,err", v == nil and err ~= nil, bad_cases[i])
  end
  local v, err = json.decode(123)
  check("non-string input returns nil,err", v == nil and err ~= nil)
end

-- =====================================================================
-- 2. 玩家活跃军队读取（mock 引擎对象）
-- =====================================================================
section("state engine force provider")

local function make_world(opts)
  opts = opts or {}
  local w = {}
  w.forces = {}
  w.loc_strings = opts.loc_strings or {}
  w.cco_names = opts.cco_names or {}
  w.cco_portraits = opts.cco_portraits or {}
  w.cco_force_hp = opts.cco_force_hp or {}
  w.named_values = opts.named_values or {}
  w.local_faction_key = opts.faction_key or "empire"
  w.saving_cbs = {}
  w.loading_cbs = {}
  w.first_tick_cbs = {}
  w.listeners = {}
  w.save_calls = {}
  w.load_calls = {}
  w.out_msgs = {}

  w.cm = {}
  function w.cm:add_saving_game_callback(fn)
    w.saving_cbs[#w.saving_cbs + 1] = fn
  end
  function w.cm:add_loading_game_callback(fn)
    w.loading_cbs[#w.loading_cbs + 1] = fn
  end
  function w.cm:add_first_tick_callback(fn)
    w.first_tick_cbs[#w.first_tick_cbs + 1] = fn
  end
  function w.cm:save_named_value(key, value, context)
    w.named_values[key] = value
    w.save_calls[#w.save_calls + 1] = { key = key, value = value, context = context }
  end
  function w.cm:load_named_value(key, default, context)
    w.load_calls[#w.load_calls + 1] = { key = key, default = default, context = context }
    local v = w.named_values[key]
    if v == nil then
      return default
    end
    return v
  end
  function w.cm:get_local_faction_name(flag)
    return w.local_faction_key
  end
  function w.cm:get_faction(key)
    if key ~= w.local_faction_key then
      return nil
    end
    local faction = {}
    function faction:military_force_list()
      local list = {}
      function list:num_items()
        return #w.forces
      end
      if opts.item_at then
        function list:item_at(i)
          return w.forces[i + 1]
        end
      end
      if not opts.omit_item then
        function list:item(i)
          if opts.item_returns_nil then
            return nil
          end
          return w.forces[i + 1]
        end
      end
      return list
    end
    return faction
  end

  w.core = {}
  function w.core:add_listener(name, event, condition, callback, persistent)
    w.listeners[#w.listeners + 1] = {
      name = name,
      event = event,
      condition = condition,
      callback = callback,
      persistent = persistent,
    }
    return "listener_" .. tostring(#w.listeners)
  end

  w.common = {}
  w.common.get_localised_string = function(key)
    return w.loc_strings[key] or key
  end

  w.cco = function(class, cqi)
    local obj = {}
    function obj:Call(method)
      if method == "Name" then
        return w.cco_names[cqi]
      end
      if method == "PortraitPath" then
        return w.cco_portraits[cqi]
      end
      if method == "AverageHealthPercentage" or method == "HealthPercent" then
        return w.cco_force_hp[tostring(cqi)]
      end
      return nil
    end
    return obj
  end

  w.env = {
    cm = w.cm,
    core = w.core,
    common = w.common,
    cco = w.cco,
    find_uicomponent = function()
      return nil
    end,
    UIComponent = function() end,
    out = function(msg)
      w.out_msgs[#w.out_msgs + 1] = tostring(msg)
    end,
  }
  return w
end

local function add_fake_force(w, spec)
  local mf = {}
  local armed = spec.armed or false
  local has_gen = spec.has_general ~= false
  function mf:has_general()
    return has_gen
  end
  function mf:is_armed_citizenry()
    return armed
  end
  function mf:command_queue_index()
    return spec.mf_cqi
  end
  function mf:unit_list()
    local ul = {}
    function ul:num_items()
      return spec.unit_count or 0
    end
    return ul
  end
  if spec.unit_capacity ~= nil then
    function mf:unit_capacity()
      return spec.unit_capacity
    end
  end
  function mf:strength()
    return spec.strength or 0
  end
  function mf:upkeep()
    return spec.upkeep or 0
  end
  function mf:stance()
    return spec.stance or "default"
  end
  if spec.active_stance ~= nil then
    function mf:active_stance()
      return spec.active_stance
    end
  end

  local gen = {}
  function gen:command_queue_index()
    return spec.char_cqi or 0
  end
  if not spec.no_cqi then
    function gen:cqi()
      return spec.char_cqi or 0
    end
  end
  function gen:action_points_remaining_percent()
    return spec.ap_percent or 0
  end
  function gen:has_region()
    return spec.has_region ~= false
  end
  local region = {}
  function region:province_name()
    return spec.province_key or "reikland"
  end
  function gen:region()
    return region
  end
  function gen:get_forename()
    return spec.forename or "names_fore"
  end
  function gen:get_surname()
    return spec.surname or "names_sur"
  end
  function gen:position_x()
    return spec.pos_x or 1
  end
  function gen:position_y()
    return spec.pos_y or 2
  end
  if spec.logical_x ~= nil then
    function gen:logical_position_x()
      return spec.logical_x
    end
  end
  if spec.logical_y ~= nil then
    function gen:logical_position_y()
      return spec.logical_y
    end
  end
  function gen:display_position_x()
    return spec.display_x or 3
  end
  function gen:display_position_y()
    return spec.display_y or 4
  end
  function mf:general_character()
    return gen
  end
  mf._spec = spec
  w.forces[#w.forces + 1] = mf
  return mf
end

do
  local w = make_world({
    loc_strings = {
      ["provinces_onscreen_reikland"] = "瑞克领",
      names_fore = "弗朗茨",
      names_sur = "皇帝",
    },
    cco_names = { ["1010"] = "卡尔·弗兰兹" },
    cco_portraits = { ["1010"] = "ui/portraits/units/wh3_main_emp_empire/emp_karl_franz_0.png" },
    cco_force_hp = { ["10"] = 0.8 },
  })
  local mf10 = add_fake_force(w, {
    mf_cqi = 10,
    char_cqi = 1010,
    unit_count = 5,
    unit_capacity = 24,
    strength = 700,
    upkeep = 300,
    ap_percent = 75,
    province_key = "reikland",
    pos_x = 1.5,
    pos_y = 2.5,
    display_x = 10.5,
    display_y = 20.5,
    stance = "march",
  })
  add_fake_force(w, { mf_cqi = 11, char_cqi = 1011, armed = true })
  add_fake_force(w, { mf_cqi = 12, char_cqi = 1012, has_general = false })
  add_fake_force(w, { mf_cqi = 13, char_cqi = 1013 })

  state.set_env(w.env)
  state.set_force_provider(nil)
  state.reset("empire")
  local list, set = state.get_player_active_forces()
  eq("engine filter count", #list, 2)
  local f = list[1]
  eq("mf_cqi", f.mf_cqi, 10)
  eq("char_cqi", f.char_cqi, 1010)
  eq("leader_name from cco", f.leader_name, "卡尔·弗兰兹")
  eq("portrait_path from cco", f.portrait_path, "ui/portraits/units/wh3_main_emp_empire/emp_karl_franz_0.png")
  eq("unit_count", f.unit_count, 5)
  eq("unit_capacity from engine", f.unit_capacity, 24)
  eq("strength", f.strength, 700)
  eq("upkeep", f.upkeep, 300)
  eq("ap_percent", f.ap_percent, 75)
  eq("hp_percent", f.hp_percent, 80)
  eq("province_key", f.province_key, "reikland")
  eq("province_name localised", f.province_name, "瑞克领")
  eq("pos_x", f.pos_x, 1.5)
  eq("pos_y", f.pos_y, 2.5)
  eq("display_x", f.display_x, 10.5)
  eq("display_y", f.display_y, 20.5)
  eq("stance", f.stance, "march")
  eq("capacity fallback 20", list[2].unit_capacity, 20)
  eq("portrait missing empty", list[2].portrait_path, "")
  eq("set_by_cqi contains active", set[10], true)
  eq("set_by_cqi excludes armed", set[11], nil)
  eq("set_by_cqi excludes no-general", set[12], nil)

  -- 轻量数值实时读取；昂贵 CCO 属性命中缓存（unit_count 不变）
  mf10._spec.strength = 1111
  mf10._spec.upkeep = 999
  mf10._spec.ap_percent = 10
  w.cco_force_hp["10"] = 0.5
  w.cco_names = {}
  local cached_list = state.get_player_active_forces()
  eq("live unit_count", cached_list[1].unit_count, 5)
  eq("live strength", cached_list[1].strength, 1111)
  eq("live upkeep", cached_list[1].upkeep, 999)
  eq("live ap_percent", cached_list[1].ap_percent, 10)
  eq("cache hp_percent stale", cached_list[1].hp_percent, 80)
  eq("cache leader_name stale", cached_list[1].leader_name, "卡尔·弗兰兹")
  eq("cache portrait_path stale", cached_list[1].portrait_path, "ui/portraits/units/wh3_main_emp_empire/emp_karl_franz_0.png")
  -- unit_count 变化：unit_count 实时更新并自动刷新 hp_percent，leader_name/portrait 继续复用
  mf10._spec.unit_count = 9
  local refreshed_list = state.get_player_active_forces()
  eq("unit_count change live", refreshed_list[1].unit_count, 9)
  eq("unit_count change hp_percent refresh", refreshed_list[1].hp_percent, 50)
  eq("unit_count change leader_name reused", refreshed_list[1].leader_name, "卡尔·弗兰兹")
  eq("unit_count change portrait_path reused", refreshed_list[1].portrait_path, "ui/portraits/units/wh3_main_emp_empire/emp_karl_franz_0.png")
  -- 失效后重新扫描并读取新值
  state.invalidate_force_cache()
  local list2 = state.get_player_active_forces()
  eq("cache invalidated unit_count", list2[1].unit_count, 9)
  eq("cache invalidated strength", list2[1].strength, 1111)
  eq("cache invalidated upkeep", list2[1].upkeep, 999)
  eq("cache invalidated ap_percent", list2[1].ap_percent, 10)
  eq("cache invalidated hp_percent", list2[1].hp_percent, 50)
  eq("leader_name fallback forename+surname", list2[1].leader_name, "弗朗茨 皇帝")
end

do -- item_at 优先 + active_stance / logical_position 优先
  local w = make_world({
    item_at = true,
    omit_item = true,
    loc_strings = { ["provinces_onscreen_reikland"] = "瑞克领" },
  })
  add_fake_force(w, {
    mf_cqi = 21,
    char_cqi = 2021,
    unit_count = 3,
    strength = 400,
    upkeep = 120,
    ap_percent = 50,
    province_key = "reikland",
    pos_x = 1.5,
    pos_y = 2.5,
    logical_x = 7.5,
    logical_y = 8.5,
    display_x = 10.5,
    display_y = 20.5,
    active_stance = "encamp",
    stance = "march",
  })
  add_fake_force(w, {
    mf_cqi = 22,
    char_cqi = 2022,
    unit_count = 1,
    strength = 100,
    upkeep = 30,
    ap_percent = 100,
    pos_x = 4,
    pos_y = 5,
    stance = "march",
  })
  state.set_env(w.env)
  state.set_force_provider(nil)
  state.reset("empire")
  local list, set = state.get_player_active_forces()
  eq("item_at iteration count", #list, 2)
  local f1 = list[1]
  eq("item_at first force mf", f1.mf_cqi, 21)
  eq("active_stance preferred over stance", f1.stance, "encamp")
  eq("logical_position_x preferred over position_x", f1.pos_x, 7.5)
  eq("logical_position_y preferred over position_y", f1.pos_y, 8.5)
  eq("display_x still display_position_x", f1.display_x, 10.5)
  eq("display_y still display_position_y", f1.display_y, 20.5)
  eq("set_by_cqi has item_at force", set[21], true)
  local f2 = list[2]
  eq("stance fallback when no active_stance", f2.stance, "march")
  eq("position_x fallback when no logical", f2.pos_x, 4)
  eq("position_y fallback when no logical", f2.pos_y, 5)
end

do -- item_at 存在时优先于 item（即使 item 返回数据也不应被覆盖）
  local w = make_world({ item_at = true })
  add_fake_force(w, { mf_cqi = 31, char_cqi = 3031, unit_count = 2 })
  state.set_env(w.env)
  state.set_force_provider(nil)
  state.reset("empire")
  local list = state.get_player_active_forces()
  eq("item_at and item both present count", #list, 1)
  eq("item_at and item both present mf", list[1].mf_cqi, 31)
end

-- =====================================================================
-- 3. 编组 CRUD、指令、快照与 reconcile
-- =====================================================================
section("state mutations & queries")

local live_forces = {}

local function set_live(list)
  live_forces = {}
  for i = 1, #list do
    local spec = list[i]
    local f = deep_copy(spec)
    live_forces[#live_forces + 1] = f
  end
  return function()
    local out = {}
    local set = {}
    for i = 1, #live_forces do
      out[i] = deep_copy(live_forces[i])
      set[out[i].mf_cqi] = true
    end
    return out, set
  end
end

local function mk_force(mf, name, units, strength, upkeep)
  return {
    mf_cqi = mf,
    char_cqi = mf + 1000,
    leader_name = name,
    portrait_path = "ui/portraits/test_" .. tostring(mf) .. ".png",
    unit_count = units,
    unit_capacity = 20,
    strength = strength,
    upkeep = upkeep,
    ap_percent = 50,
    province_key = "prov",
    province_name = "行省",
    pos_x = 1,
    pos_y = 2,
    display_x = 3,
    display_y = 4,
    stance = "default",
  }
end

state.set_env({})
state.set_force_provider(set_live({ mk_force(1042, "卡皇", 10, 1000, 400) }))
state.reset("empire")

local change_count = 0
state.set_on_change(function()
  change_count = change_count + 1
end)

do -- reset 基线
  eq("reset legions empty", #state.get_all_legions(), 0)
  eq("reset by_mf nil", state.get_legion_by_mf(1042), nil)
  eq("reset effective directive none", state.get_effective_directive(1042).mode, "none")
end

do -- create_legion
  local id1 = state.create_legion(nil, nil)
  eq("create default id", id1, 1)
  eq("create default name", state.get_legion(1).name, "军团 #1")
  eq("create default empty leader", state.get_legion(1).leader_mf_cqi, nil)
  local id2 = state.create_legion("瑞克领第一军团", nil)
  eq("create explicit id", id2, 2)
  eq("create explicit name", state.get_legion(2).name, "瑞克领第一军团")
  local id3 = state.create_legion("", nil)
  eq("create empty-name default", state.get_legion(3).name, "军团 #3")
  local id4 = state.create_legion("初始军团", 1042)
  eq("create initial leader id", id4, 4)
  eq("create initial leader", state.get_legion(4).leader_mf_cqi, 1042)
  eq("create initial members count", #state.get_legion(4).members, 1)
  eq("create initial by_mf", state.get_legion_by_mf(1042), 4)
  eq("create returns copied members", state.get_legion(4).members[1], 1042)
  check("on_change fired", change_count == 4, change_count)
end

do -- add/remove 与跨团互斥
  eq("add_member moves from old legion", state.add_member(1, 1042), true)
  eq("target gets leader", state.get_legion(1).leader_mf_cqi, 1042)
  eq("target members count", #state.get_legion(1).members, 1)
  eq("old legion emptied", #state.get_legion(4).members, 0)
  eq("old legion leader cleared", state.get_legion(4).leader_mf_cqi, nil)
  eq("index moved", state.get_legion_by_mf(1042), 1)

  eq("add second member", state.add_member(1, 1088), true)
  eq("leader unchanged", state.get_legion(1).leader_mf_cqi, 1042)
  eq("members order", state.get_legion(1).members[2], 1088)

  eq("add to other legion moves atomically", state.add_member(2, 1088), true)
  eq("legion2 auto leader", state.get_legion(2).leader_mf_cqi, 1088)
  eq("legion1 member removed", #state.get_legion(1).members, 1)
  eq("legion1 leader intact", state.get_legion(1).leader_mf_cqi, 1042)
  eq("index for 1088", state.get_legion_by_mf(1088), 2)

  eq("duplicate add returns false", state.add_member(2, 1088), false)
  eq("add to missing legion false", state.add_member(99, 1042), false)

  eq("move leader out promotes next", state.add_member(2, 1042), true)
  eq("legion2 keeps leader 1088", state.get_legion(2).leader_mf_cqi, 1088)
  eq("legion2 members order", state.get_legion(2).members[1], 1088)
  eq("legion1 emptied by leader move", #state.get_legion(1).members, 0)
  eq("legion1 leader nil", state.get_legion(1).leader_mf_cqi, nil)

  eq("remove leader promotes next", state.remove_member(2, 1088), true)
  eq("promoted leader 1042", state.get_legion(2).leader_mf_cqi, 1042)
  eq("remaining members 1", #state.get_legion(2).members, 1)
  eq("removed index nil", state.get_legion_by_mf(1088), nil)
  eq("remove missing member false", state.remove_member(2, 9999), false)
  eq("remove from missing legion false", state.remove_member(99, 1042), false)
end

do -- set_leader、副队默认跟随与 set_legion_directive
  state.reset("empire")
  state.set_force_provider(set_live({ mk_force(2001, "A", 1, 1, 1) }))
  local lid = state.create_legion("指令团", 2001)
  state.add_member(lid, 2002)
  state.add_member(lid, 2003)

  eq("non-member effective directive none", state.get_effective_directive(7000).mode, "none")
  eq("leader default effective directive none", state.get_effective_directive(2001).mode, "none")
  eq("member default effective directive follow", state.get_effective_directive(2002).mode, "follow")
  eq("member2 default effective directive follow", state.get_effective_directive(2003).mode, "follow")
  eq("set_force_directive removed", state.set_force_directive, nil)

  local fetched = state.get_effective_directive(2002)
  fetched.mode = "attack"
  fetched.target_id = 12345
  eq("effective directive returns copy", state.get_effective_directive(2002).mode, "follow")

  eq("set_leader non-member false", state.set_leader(lid, 5555), false)
  eq("set_leader ok", state.set_leader(lid, 2002), true)
  eq("set_leader reorders members[1]", state.get_legion(lid).members[1], 2002)
  eq("set_leader member count intact", #state.get_legion(lid).members, 3)
  eq("new leader effective becomes none", state.get_effective_directive(2002).mode, "none")
  eq("old leader demoted becomes follow", state.get_effective_directive(2001).mode, "follow")
  eq("old leader remains member", state.get_legion(lid).members[2], 2001)

  eq("set_legion_directive ok", state.set_legion_directive(lid, { mode = "garrison", province_key = "reikland" }), true)
  local leg = state.get_legion(lid)
  eq("legion directive mode", leg.directive.mode, "garrison")
  eq("legion directive province", leg.directive.province_key, "reikland")
  eq("leader inherits garrison", state.get_effective_directive(2002).mode, "garrison")
  eq("member inherits garrison", state.get_effective_directive(2001).mode, "garrison")

  eq("set_legion_directive conquer", state.set_legion_directive(lid, { mode = "conquer", province_key = "stirland" }), true)
  eq("member inherits conquer", state.get_effective_directive(2001).mode, "conquer")
  eq("member inherits conquer province", state.get_effective_directive(2001).province_key, "stirland")

  eq("clear legion directive back to default", state.set_legion_directive(lid, { mode = "none" }), true)
  eq("leader returns to none", state.get_effective_directive(2002).mode, "none")
  eq("member returns to default follow", state.get_effective_directive(2001).mode, "follow")
  eq("legion directive nonexistent false", state.set_legion_directive(999, { mode = "none" }), false)

  -- post_battle_legion_id 生命周期
  eq("post_battle initial nil", state.get_post_battle_legion(), nil)
  eq("post_battle invalid legion false", state.set_post_battle_legion(999), false)
  eq("post_battle valid legion true", state.set_post_battle_legion(lid), true)
  eq("post_battle get id", state.get_post_battle_legion(), lid)
  eq("post_battle consume returns id", state.consume_post_battle_legion(), lid)
  eq("post_battle nil after consume", state.get_post_battle_legion(), nil)
end

do -- rename / delete
  state.reset("empire")
  local lid = state.create_legion("旧名", 3001)
  state.add_member(lid, 3002)
  state.set_post_battle_legion(lid)
  eq("rename ok", state.rename_legion(lid, "新名"), true)
  eq("rename applied", state.get_legion(lid).name, "新名")
  eq("rename empty false", state.rename_legion(lid, ""), false)
  eq("rename missing false", state.rename_legion(999, "x"), false)

  eq("member follow before delete", state.get_effective_directive(3002).mode, "follow")
  eq("delete ok", state.delete_legion(lid), true)
  eq("delete removes legion", state.get_legion(lid), nil)
  eq("delete clears post_battle_legion_id", state.get_post_battle_legion(), nil)
  eq("delete releases members", state.get_legion_by_mf(3001), nil)
  eq("delete releases member2", state.get_legion_by_mf(3002), nil)
  eq("delete resets effective directive to none", state.get_effective_directive(3002).mode, "none")
  eq("delete missing false", state.delete_legion(lid), false)
  eq("delete updates order", #state.get_all_legions(), 0)
end

do -- reconcile 与 snapshot
  state.reset("empire")
  local all_specs = {
    mk_force(501, "主将甲", 10, 1000, 300),
    mk_force(502, "副将乙", 5, 600, 150),
    mk_force(503, "副将丙", 4, 400, 100),
    mk_force(999, "临时将", 2, 100, 50),
    mk_force(504, "散将丁", 3, 200, 80),
  }
  local function filter_live(removed)
    local cur = {}
    for i = 1, #all_specs do
      if not removed[all_specs[i].mf_cqi] then
        cur[#cur + 1] = all_specs[i]
      end
    end
    state.set_force_provider(set_live(cur))
  end
  filter_live({})
  local lidA = state.create_legion("甲团", 501)
  state.add_member(lidA, 502)
  state.add_member(lidA, 503)
  local lidB = state.create_legion("乙团", 999)
  state.set_post_battle_legion(lidB)

  -- 先设定：军团攻击指令（目标为不存在/将死亡军队）
  state.set_legion_directive(lidA, { mode = "attack", target_kind = "force", target_id = 8888 })

  filter_live({ [501] = true, [999] = true, [504] = true })

  local changed, snap = state.reconcile()
  eq("reconcile returns changed=true", changed, true)
  local la = state.get_legion(lidA)
  local lb = state.get_legion(lidB)
  eq("dead leader removed", la.members[1], 502)
  eq("dead member removed", #la.members, 2)
  eq("new leader promoted", la.leader_mf_cqi, 502)
  eq("new leader inherits legion attack", state.get_effective_directive(502).mode, "attack")
  eq("dead leader directive none", state.get_effective_directive(501).mode, "none")
  eq("dead non-member directive none", state.get_effective_directive(504).mode, "none")
  eq("dead-target legion directive preserved kind", la.directive.target_kind, "force")
  eq("dead-target legion directive preserved id", la.directive.target_id, 8888)
  eq("member2 inherits legion attack", state.get_effective_directive(503).mode, "attack")
  eq("empty legion leader nil", lb.leader_mf_cqi, nil)
  eq("empty legion members empty", #lb.members, 0)
  eq("empty legion post_battle cleared by reconcile", state.get_post_battle_legion(), nil)

  eq("snapshot legions count", #snap.legions, 2)
  local sla = snap.legions[1]
  eq("snapshot legion id order", sla.id, lidA)
  eq("snapshot legion name", sla.name, "甲团")
  eq("snapshot leader name", sla.leader_name, "副将乙")
  eq("snapshot force_count", sla.force_count, 2)
  eq("snapshot total_unit_count", sla.total_unit_count, 9)
  eq("snapshot total_strength", sla.total_strength, 1000)
  eq("snapshot total_upkeep", sla.total_upkeep, 250)
  eq("snapshot members[1] mf", sla.members[1].mf_cqi, 502)
  eq("snapshot member portrait path", sla.members[1].portrait_path, "ui/portraits/test_502.png")
  eq("snapshot member unit capacity", sla.members[1].unit_capacity, 20)
  eq("snapshot member effective directive attack (legion)", sla.members[1].effective_directive.mode, "attack")
  eq("snapshot member2 effective directive attack (legion)", sla.members[2].effective_directive.mode, "attack")
  eq("snapshot member2 effective target", sla.members[2].effective_directive.target_id, 8888)
  eq("snapshot empty legion leader nil", snap.legions[2].leader, nil)
  eq("snapshot empty legion force_count", snap.legions[2].force_count, 0)
  eq("snapshot unassigned count", #snap.unassigned, 0)

  -- 幂等
  local changed2 = state.reconcile()
  eq("reconcile idempotent changed=false", changed2, false)

  -- 加入一个散列活跃军队
  filter_live({ [501] = true, [999] = true })
  local changed3, snap3 = state.reconcile()
  eq("reconcile new unassigned force store unchanged", changed3, false)
  eq("unassigned count 1", #snap3.unassigned, 1)
  eq("unassigned mf", snap3.unassigned[1].mf_cqi, 504)
  eq("unassigned effective directive none", snap3.unassigned[1].effective_directive.mode, "none")
  eq("unassigned legion_id nil", snap3.unassigned[1].legion_id, nil)

  -- 不重不漏：活跃军队 = 军团成员 + 散列
  local seen = {}
  local total = 0
  for i = 1, #snap3.legions do
    for j = 1, #snap3.legions[i].members do
      local m = snap3.legions[i].members[j].mf_cqi
      check("no duplicate force " .. m, seen[m] == nil)
      seen[m] = true
      total = total + 1
    end
  end
  for i = 1, #snap3.unassigned do
    local m = snap3.unassigned[i].mf_cqi
    check("no duplicate unassigned " .. m, seen[m] == nil)
    seen[m] = true
    total = total + 1
  end
  eq("all active forces accounted once", total, 3)
  check("snapshot has 502", seen[502] == true)
  check("snapshot has 503", seen[503] == true)
  check("snapshot has 504", seen[504] == true)

  -- get_ui_snapshot 只读实时
  local ui_snap = state.get_ui_snapshot()
  eq("get_ui_snapshot legions", #ui_snap.legions, 2)
  eq("get_ui_snapshot unassigned", #ui_snap.unassigned, 1)
  eq("get_ui_snapshot does not mutate store", #state.get_legion(lidA).members, 2)
end

-- =====================================================================
-- 4. 序列化 / 反序列化 往返与容错
-- =====================================================================
section("state serialize/deserialize")

do
  state.reset("empire")
  state.set_force_provider(set_live({
    mk_force(501, "主将", 10, 1000, 300),
    mk_force(502, "副将", 5, 600, 150),
    mk_force(503, "散将", 4, 400, 100),
  }))
  local lid1 = state.create_legion("瑞克领第一军团", 501)
  state.add_member(lid1, 502)
  state.set_legion_directive(lid1, { mode = "garrison", province_key = "reikland" })
  local lid2 = state.create_legion("第二军团", nil)
  state.set_legion_directive(lid2, { mode = "attack", target_kind = "region", target_id = 42 })
  state.set_post_battle_legion(lid1)

  local saved = state.serialize()
  check("serialize is string", type(saved) == "string")
  check("serialize contains chinese name", saved:match('"瑞克领第一军团"') ~= nil)
  check("serialize contains faction_key", saved:match('"faction_key":"empire"') ~= nil)
  check("serialize omits force_directives", saved:match("force_directives") == nil)

  state.reset("other")
  eq("state cleared before load", #state.get_all_legions(), 0)

  local ok = state.deserialize(saved)
  eq("deserialize returns true", ok, true)
  local all = state.get_all_legions()
  eq("restored legion order count", #all, 2)
  eq("restored legion1 id", all[1].id, 1)
  eq("restored legion1 chinese name", all[1].name, "瑞克领第一军团")
  eq("restored legion2 id", all[2].id, 2)
  eq("restored legion2 name", all[2].name, "第二军团")
  eq("restored leader", all[1].leader_mf_cqi, 501)
  eq("restored members count", #all[1].members, 2)
  eq("restored members int", all[1].members[2], 502)
  eq("restored directive mode", all[1].directive.mode, "garrison")
  eq("restored directive province", all[1].directive.province_key, "reikland")
  eq("restored attack target id int", all[2].directive.target_id, 42)
  eq("restored index by_mf 501 int key", state.get_legion_by_mf(501), 1)
  eq("restored index by_mf 502 int key", state.get_legion_by_mf(502), 1)
  eq("restored member inherits garrison", state.get_effective_directive(502).mode, "garrison")
  eq("restored unassigned none", state.get_effective_directive(503).mode, "none")
  eq("restored post_battle_legion_id", state.get_post_battle_legion(), 1)
  eq("restored faction key", state.get_ui_snapshot().faction_key, "empire")
  eq("roundtrip serialize stable", state.serialize(), saved)

  local next_id = state.create_legion("继续编号", nil)
  eq("next_legion_id restored", next_id, 3)
end

do -- 损坏与非法输入安全回退
  local bad_inputs = {
    "",
    "{bad json",
    "123",
    "[]",
    "null",
    '"string"',
  }
  for i = 1, #bad_inputs do
    state.reset("empire")
    state.create_legion("存在感", 1)
    local ok = state.deserialize(bad_inputs[i])
    eq("deserialize bad input " .. i .. " false", ok, false)
    eq("deserialize bad input " .. i .. " empty", #state.get_all_legions(), 0)
    eq("deserialize bad input " .. i .. " faction cleared", state.get_ui_snapshot().faction_key, "")
  end
  local ok_non_string = state.deserialize({})
  eq("deserialize table input false", ok_non_string, false)
end

do -- 脏数据清洗
  local dirty = [[
  {
    "version": "x",
    "faction_key": 123,
    "next_legion_id": 1,
    "legion_order": ["5", "bad", "999"],
    "legions": {
      "5": {
        "id": 5,
        "name": 123,
        "leader_mf_cqi": 999,
        "members": {"1": "12", "2": 12, "3": "bad"},
        "directive": {"mode": "bogus"}
      }
    },
    "force_directives": {
      "12": {"mode": "follow"},
      "bad": {"mode": "attack"}
    }
  }
  ]]
  state.reset("x")
  local ok = state.deserialize(dirty)
  eq("dirty deserialize true", ok, true)
  local l = state.get_legion(5)
  check("dirty legion exists", l ~= nil)
  eq("dirty name default", l.name, "军团 #5")
  eq("dirty members deduped/valid", #l.members, 1)
  eq("dirty member int", l.members[1], 12)
  eq("dirty leader fallback to member", l.leader_mf_cqi, 12)
  eq("dirty directive mode fallback", l.directive.mode, "none")
  eq("dirty order keeps valid only", #state.get_all_legions(), 1)
  eq("dirty follow rejected for leader", state.get_effective_directive(12).mode, "none")
  local next_id = state.create_legion(nil, nil)
  eq("dirty next id >= max+1", next_id, 6)
end

-- =====================================================================
-- 4b. 军队模板存储（随存档 JSON）
-- =====================================================================
section("state templates")

do
  state.reset("empire")
  eq("templates initially empty", #state.list_templates("empire"), 0)
  eq("invalid template empty culture rejected", state.save_template("", "x", { { key = "a", count = 1 } }), nil)
  eq("invalid template empty name rejected", state.save_template("empire", "  ", { { key = "a", count = 1 } }), nil)
  eq("invalid template empty units rejected", state.save_template("empire", "x", {}), nil)

  local tpl = state.save_template("empire", " 步兵模板 ", {
    { key = "sword", count = 4 },
    { key = "archer", count = 2 },
    { key = "bad", count = 0 },
  })
  check("template saved", tpl ~= nil)
  eq("template id 1", tpl ~= nil and tpl.id, 1)
  eq("template name trimmed", tpl ~= nil and tpl.name, "步兵模板")
  eq("template total", tpl ~= nil and tpl.total, 6)
  eq("template units filtered", tpl ~= nil and #tpl.units, 2)
  eq("template list count", #state.list_templates("empire"), 1)
  eq("template list culture filter", #state.list_templates("bretonnia"), 0)

  local tpl_same = state.save_template("empire", "步兵模板", { { key = "sword", count = 5 } })
  eq("template same name overwrite same id", tpl_same ~= nil and tpl_same.id, 1)
  eq("template same name overwrite total", tpl_same ~= nil and tpl_same.total, 5)
  eq("template overwrite count still 1", #state.list_templates("empire"), 1)

  local tpl_other = state.save_template("bretonnia", "步兵模板", { { key = "knight", count = 3 } })
  eq("template different culture new id", tpl_other ~= nil and tpl_other.id, 2)
  eq("template other culture list", #state.list_templates("bretonnia"), 1)

  local saved = state.serialize()
  state.reset("other")
  eq("template cleared on reset", #state.list_templates("empire"), 0)
  eq("template deserialize ok", state.deserialize(saved), true)
  local restored = state.list_templates("empire")
  eq("template restored count", #restored, 1)
  eq("template restored id", restored[1] ~= nil and restored[1].id, 1)
  eq("template restored name", restored[1] ~= nil and restored[1].name, "步兵模板")
  eq("template restored units", restored[1] ~= nil and restored[1].units[1].key, "sword")
  eq("template restored total", restored[1] ~= nil and restored[1].total, 5)
  eq("template next id after deserialize", state.save_template("empire", "新模板", { { key = "x", count = 1 } }).id, 3)
  eq("template remove missing false", state.remove_template(999), false)
  eq("template remove ok", state.remove_template(2), true)
  eq("template remove bretonnia", #state.list_templates("bretonnia"), 0)
  check("template serialize omits removed", state.serialize():match("knight") == nil)
end

-- =====================================================================
-- 5. 入口脚本 legion_manager.lua（沙盒 mock）
-- =====================================================================
section("entry script legion_manager.lua")

local function make_sandbox_env(w)
  local e = {}
  for k, v in pairs(w.env) do
    e[k] = v
  end
  e._G = e
  setmetatable(e, { __index = _G })
  return e
end

local function load_sandbox(path, env)
  if setfenv ~= nil then
    local fn, err = loadfile(path)
    if not fn then
      error(err)
    end
    setfenv(fn, env)
    return fn
  end
  local fn, err = loadfile(path, "t", env)
  if not fn then
    error(err)
  end
  return fn
end

local function make_fake_ui()
  local ui = {
    state_changed_calls = 0,
    last_snapshot = nil,
    env = nil,
    env_set = false,
    init_called = false,
    init_state = nil,
  }
  function ui.set_env(e)
    ui.env = e
    ui.env_set = true
  end
  function ui.init(state_module)
    ui.init_called = true
    ui.init_state = state_module
  end
  function ui.on_state_changed(snapshot)
    ui.state_changed_calls = ui.state_changed_calls + 1
    ui.last_snapshot = snapshot
  end
  return ui
end

local entry_path = root .. "/src/script/campaign/mod/legion_manager.lua"
local saved_payload = nil

do -- 首次启动：无存档，初始化空状态 + 单监听注册
  package.loaded["script/legion_manager/state"] = nil
  package.loaded["script.legion_manager.state"] = nil
  package.loaded["script/legion_manager/ui"] = nil
  package.loaded["script.legion_manager.ui"] = nil
  local fake_ui = make_fake_ui()
  package.preload["script/legion_manager/ui"] = function()
    return fake_ui
  end
  package.preload["script.legion_manager.ui"] = function()
    return fake_ui
  end

  local w = make_world({ cco_names = { ["1101"] = "卡尔·弗兰兹" } })
  add_fake_force(w, { mf_cqi = 1001, char_cqi = 1101, unit_count = 5, strength = 700, upkeep = 300, ap_percent = 75 })
  local env = make_sandbox_env(w)
  local chunk = load_sandbox(entry_path, env)
  local ok, err = pcall(chunk)
  check("entry top-level loads", ok, err)

  eq("saving callback registered at load", #w.saving_cbs, 1)
  eq("loading callback registered at load", #w.loading_cbs, 1)
  eq("first tick callback registered", #w.first_tick_cbs, 1)
  eq("no listener registered before first tick", #w.listeners, 0)
  eq("loading callback not fired yet", #w.load_calls, 0)

  local load_ctx = { tag = "load" }
  w.loading_cbs[1](load_ctx)
  eq("loading callback loads key", w.load_calls[1].key, "legion_manager_json")
  eq("loading callback default is empty string", w.load_calls[1].default, "")
  eq("loading callback passes context", w.load_calls[1].context, load_ctx)

  local ok_tick, tick_err = pcall(w.first_tick_cbs[1])
  check("first tick runs", ok_tick, tick_err)

  local lm = env.LEGION_MANAGER
  check("_G.LEGION_MANAGER exposed", type(lm) == "table" and type(lm.state) == "table" and lm.ui == fake_ui)
  check("ui.set_env called", fake_ui.env_set == true)
  check("ui.init called", fake_ui.init_called == true)
  check("ui.init received state module", fake_ui.init_state == lm.state)
  check("ui notified after init reconcile", fake_ui.state_changed_calls >= 1)
  eq("initial state faction key", lm.state.get_ui_snapshot().faction_key, "empire")
  eq("initial snapshot unassigned 1", #fake_ui.last_snapshot.unassigned, 1)
  eq("initial snapshot leader name", fake_ui.last_snapshot.unassigned[1].leader_name, "卡尔·弗兰兹")
  eq("initial state legions empty", #lm.state.get_all_legions(), 0)

  eq("permanent listener count is 3", #w.listeners, 3)
  local lis = nil
  local stance_lis = nil
  for i = 1, #w.listeners do
    if w.listeners[i].event == "FactionTurnStart" then
      lis = w.listeners[i]
    elseif w.listeners[i].event == "ForceAdoptsStance" then
      stance_lis = w.listeners[i]
    end
  end
  check("stance listener present", stance_lis ~= nil)
  check("faction turn listener present", lis ~= nil)
  eq("listener event FactionTurnStart", lis.event, "FactionTurnStart")
  eq("listener persistent true", lis.persistent, true)
  eq("listener name", lis.name, "legion_manager_faction_turn_start")
  local ctx_human = {
    faction = function()
      return {
        is_human = function()
          return true
        end,
      }
    end,
  }
  local ctx_ai = {
    faction = function()
      return {
        is_human = function()
          return false
        end,
      }
    end,
  }
  eq("condition accepts human faction", lis.condition(ctx_human), true)
  eq("condition rejects ai faction", lis.condition(ctx_ai), false)

  -- 编组触发 on_change -> UI 刷新
  local before_calls = fake_ui.state_changed_calls
  local lid = lm.state.create_legion("测试军团", 1001)
  eq("entry on_change notifies ui", fake_ui.state_changed_calls, before_calls + 1)
  eq("ui last snapshot legion name", fake_ui.last_snapshot.legions[1].name, "测试军团")
  eq("ui last snapshot force_count", fake_ui.last_snapshot.legions[1].force_count, 1)
  eq("ui last snapshot leader_name", fake_ui.last_snapshot.legions[1].leader_name, "卡尔·弗兰兹")

  -- 存档回调写出 JSON
  local save_ctx = { tag = "save" }
  w.saving_cbs[1](save_ctx)
  eq("save callback key", w.save_calls[1].key, "legion_manager_json")
  eq("save callback passes context", w.save_calls[1].context, save_ctx)
  local payload = w.save_calls[1].value
  check("save callback value string", type(payload) == "string" and #payload > 0)
  check("saved payload contains legion name", payload:match('"测试军团"') ~= nil, payload)
  check("saved payload contains faction", payload:match('"faction_key":"empire"') ~= nil, payload)
  saved_payload = payload
end

do -- 读档启动 + 玩家回合开始监听触发 reconcile/UI 刷新
  package.loaded["script/legion_manager/state"] = nil
  package.loaded["script.legion_manager.state"] = nil
  package.loaded["script/legion_manager/ui"] = nil
  package.loaded["script.legion_manager.ui"] = nil
  local fake_ui = make_fake_ui()
  package.preload["script/legion_manager/ui"] = function()
    return fake_ui
  end
  package.preload["script.legion_manager.ui"] = function()
    return fake_ui
  end

  local w = make_world({
    cco_names = { ["1101"] = "卡尔·弗兰兹" },
    named_values = { legion_manager_json = saved_payload },
  })
  add_fake_force(w, { mf_cqi = 1001, char_cqi = 1101, unit_count = 5, strength = 700, upkeep = 300, ap_percent = 75 })
  local env = make_sandbox_env(w)
  local chunk = load_sandbox(entry_path, env)
  check("entry2 top-level loads", pcall(chunk))

  w.loading_cbs[1]({ tag = "load2" })
  w.first_tick_cbs[1]()

  local lm = env.LEGION_MANAGER
  local state2 = lm.state
  eq("deserialized legion restored", #state2.get_all_legions(), 1)
  eq("deserialized legion name", state2.get_legion(1).name, "测试军团")
  eq("deserialized index restored", state2.get_legion_by_mf(1001), 1)
  eq("deserialized snapshot name", fake_ui.last_snapshot.legions[1].name, "测试军团")
  eq("entry2 listener count stays 3", #w.listeners, 3)
  local faction_lis2 = nil
  for i = 1, #w.listeners do
    if w.listeners[i].event == "FactionTurnStart" then
      faction_lis2 = w.listeners[i]
    end
  end
  check("entry2 faction listener present", faction_lis2 ~= nil)

  -- 队伍被消灭后触发 FactionTurnStart
  table.remove(w.forces, 1)
  local calls_before = fake_ui.state_changed_calls
  faction_lis2.callback({})
  eq("turn start notifies ui", fake_ui.state_changed_calls, calls_before + 1)
  eq("turn start reconciles dead member", #state2.get_legion(1).members, 0)
  eq("turn start clears leader", state2.get_legion(1).leader_mf_cqi, nil)
  eq("turn start clears index", state2.get_legion_by_mf(1001), nil)
  eq("turn start snapshot updated", fake_ui.last_snapshot.legions[1].force_count, 0)
  check("no entry errors logged", #w.out_msgs == 0, table.concat(w.out_msgs, "; "))
end

-- =====================================================================
-- 6. directive.chain_provinces 扩展
-- =====================================================================
section("state directive chain_provinces")

do
  state.reset("empire")
  state.set_force_provider(set_live({
    mk_force(601, "主将", 10, 1000, 300),
    mk_force(602, "副将", 5, 600, 150),
  }))
  local lid = state.create_legion("攻占军团", 601)
  state.add_member(lid, 602)
  eq("chain set ok", state.set_legion_directive(lid, {
    mode = "conquer",
    province_key = "p_a",
    chain_provinces = { "p_b", "p_c", "p_b", "", "p_a", 123 },
  }), true)
  local d = state.get_legion(lid).directive
  eq("chain normalized count", #d.chain_provinces, 2)
  eq("chain normalized first", d.chain_provinces[1], "p_b")
  eq("chain normalized second", d.chain_provinces[2], "p_c")
  eq("chain effective member inherits", #state.get_effective_directive(602).chain_provinces, 2)

  -- 返回副本：修改不影响 store
  d.chain_provinces[1] = "hacked"
  eq("chain get_legion returns copy", state.get_legion(lid).directive.chain_provinces[1], "p_b")
  state.get_effective_directive(602).chain_provinces[1] = "hacked2"
  eq("chain effective returns copy", state.get_effective_directive(602).chain_provinces[1], "p_b")

  -- 非 conquer 指令丢弃 chain
  state.set_legion_directive(lid, { mode = "garrison", province_key = "p_a", chain_provinces = { "p_b" } })
  eq("garrison drops chain", #state.get_legion(lid).directive.chain_provinces, 0)

  -- 上限 64
  local many = {}
  for i = 1, 70 do many[i] = "prov_" .. tostring(i) end
  state.set_legion_directive(lid, { mode = "conquer", province_key = "p_a", chain_provinces = many })
  eq("chain capped at 64", #state.get_legion(lid).directive.chain_provinces, 64)

  -- 序列化往返
  state.set_legion_directive(lid, { mode = "conquer", province_key = "p_a", chain_provinces = { "p_b", "p_c" } })
  local saved = state.serialize()
  state.reset("other")
  eq("chain deserialize ok", state.deserialize(saved), true)
  local rd = state.get_legion(lid).directive
  eq("chain restored mode", rd.mode, "conquer")
  eq("chain restored count", #rd.chain_provinces, 2)
  eq("chain restored first", rd.chain_provinces[1], "p_b")
  eq("chain restored second", rd.chain_provinces[2], "p_c")

  -- 旧存档无 chain 字段 -> 空表
  local old_json = [[{"version":1,"faction_key":"empire","next_legion_id":2,"legion_order":[1],"legions":{"1":{"id":1,"name":"旧军团","leader_mf_cqi":601,"members":{"1":601},"directive":{"mode":"conquer","province_key":"p_a"}}},"templates":[],"next_template_id":1}]]
  eq("old json deserialize ok", state.deserialize(old_json), true)
  eq("old json chain empty", #state.get_legion(1).directive.chain_provinces, 0)
end

-- =====================================================================
-- 7. 军队模板绑定
-- =====================================================================
section("state template bindings")

do
  state.reset("empire")
  local t1 = state.save_template("empire", "模板甲", { { key = "sword", count = 4 } })
  local t2 = state.save_template("empire", "模板乙", { { key = "archer", count = 2 } })
  check("bindings initially empty", #state.list_template_bindings() == 0)
  eq("bind invalid mf rejected", state.bind_template(0, t1.id), nil)
  eq("bind invalid template rejected", state.bind_template(501, 999), nil)

  local b = state.bind_template(501, t1.id)
  check("bind returns binding", b ~= nil)
  eq("bind mf", b ~= nil and b.mf_cqi, 501)
  eq("bind template id", b ~= nil and b.template_id, t1.id)
  eq("get binding template id", state.get_template_binding(501).template_id, t1.id)
  state.bind_template(502, t2.id)
  state.bind_template(501, t2.id)
  eq("rebind overwrites", state.get_template_binding(501).template_id, t2.id)
  local list = state.list_template_bindings()
  eq("bindings sorted count", #list, 2)
  eq("bindings sorted first mf", list[1].mf_cqi, 501)
  eq("bindings sorted second mf", list[2].mf_cqi, 502)

  local saved = state.serialize()
  state.reset("other")
  eq("bindings deserialize ok", state.deserialize(saved), true)
  eq("bindings restored count", #state.list_template_bindings(), 2)
  eq("bindings restored 501", state.get_template_binding(501).template_id, t2.id)
  eq("bindings restored 502", state.get_template_binding(502).template_id, t2.id)

  -- 删除模板级联解绑
  eq("remove template ok", state.remove_template(t2.id), true)
  eq("binding cleared after template removal", state.get_template_binding(501), nil)
  eq("all bindings cleared", #state.list_template_bindings(), 0)

  -- 脏数据：引用不存在模板或非法 mf 的绑定被丢弃
  local dirty_bindings = [[
  {"version":1,"faction_key":"empire","next_legion_id":1,"legion_order":[],"legions":{},
   "templates":[{"id":1,"culture":"empire","name":"模板甲","units":[{"key":"sword","count":4}],"total":4}],
   "next_template_id":2,
   "template_bindings":[{"mf_cqi":501,"template_id":1},{"mf_cqi":501,"template_id":9},{"mf_cqi":"bad","template_id":1},{"mf_cqi":503,"template_id":9}]}
  ]]
  eq("dirty bindings deserialize ok", state.deserialize(dirty_bindings), true)
  eq("dirty bindings kept valid only", #state.list_template_bindings(), 1)
  eq("dirty bindings kept mf", state.list_template_bindings()[1].mf_cqi, 501)
  eq("dirty bindings kept template", state.list_template_bindings()[1].template_id, 1)

  -- reconcile 清理已消灭军队的绑定
  state.set_force_provider(set_live({ mk_force(501, "存活", 1, 1, 1) }))
  state.set_env({})
  state.set_force_provider(set_live({ mk_force(501, "存活", 1, 1, 1) }))
  local changed = state.reconcile()
  eq("reconcile keeps alive binding", state.get_template_binding(501) ~= nil, true)
  state.set_force_provider(set_live({}))
  state.reconcile()
  eq("reconcile removes dead force binding", state.get_template_binding(501), nil)
  eq("reconcile binding cleanup changed", changed, false)
  eq("unbind missing false", state.unbind_template(501), false)
end

-- =====================================================================
-- 8. 裁撤军队 disband_force
-- =====================================================================
section("state disband_force")

local function new_disband_world(opts)
  opts = opts or {}
  local w = make_world()
  w.kill_calls = {}
  w.kill_result = opts.kill_result
  w.battle_active = opts.battle_active
  w.processing_battle = opts.processing_battle
  w.player_turn = opts.player_turn
  add_fake_force(w, { mf_cqi = 701, char_cqi = 1701, unit_count = 4, strength = 500, upkeep = 200, ap_percent = 100 })
  add_fake_force(w, { mf_cqi = 702, char_cqi = 1702, unit_count = 2, strength = 200, upkeep = 100, ap_percent = 100 })
  function w.cm:get_military_force_by_cqi(cqi)
    for i = 1, #w.forces do
      if w.forces[i]._spec.mf_cqi == cqi then
        return w.forces[i]
      end
    end
    return nil
  end
  function w.cm:kill_character(cqi, destroy, silent)
    w.kill_calls[#w.kill_calls + 1] = { cqi = cqi, destroy = destroy, silent = silent }
    if w.kill_result == false then
      return false
    end
    return true
  end
  function w.cm:is_pending_battle_active()
    return w.battle_active == true, false
  end
  function w.cm:is_processing_battle()
    return w.processing_battle == true
  end
  function w.cm:is_local_players_turn()
    return w.player_turn ~= false
  end
  state.set_env(w.env)
  state.set_force_provider(nil)
  state.reset("empire")
  return w
end

do
  local w = new_disband_world()
  local tpl = state.save_template("empire", "步兵模板", { { key = "sword", count = 4 } })
  local lid = state.create_legion("测试军团", 701)
  state.add_member(lid, 702)
  state.bind_template(701, tpl.id)
  state.set_post_battle_legion(lid)

  local ok, info = state.disband_force(701, 1701)
  eq("disband ok", ok, true)
  check("disband info table", type(info) == "table")
  eq("disband kill cqi", w.kill_calls[1] and w.kill_calls[1].cqi, 1701)
  eq("disband kill destroy true", w.kill_calls[1] and w.kill_calls[1].destroy, true)
  eq("disband kill silent true", w.kill_calls[1] and w.kill_calls[1].silent, true)
  eq("disband was_leader", info ~= nil and info.was_leader, true)
  eq("disband new leader promoted", info ~= nil and info.new_leader_mf_cqi, 702)
  eq("disband removed member", #state.get_legion(lid).members, 1)
  eq("disband index removed", state.get_legion_by_mf(701), nil)
  eq("disband binding cleared", state.get_template_binding(701), nil)
  eq("disband pending hides force", #state.get_ui_snapshot().legions[1].members, 1)
  local seen_701 = false
  for i = 1, #state.get_ui_snapshot().legions[1].members do
    if state.get_ui_snapshot().legions[1].members[i].mf_cqi == 701 then seen_701 = true end
  end
  eq("disband pending force not in snapshot", seen_701, false)

  -- 引擎同步移除后清理 pending 标记
  table.remove(w.forces, 1)
  local list = state.get_player_active_forces()
  eq("disband active list after engine removal", #list, 1)
  eq("disband active remaining mf", list[1].mf_cqi, 702)
end

do
  -- 最后一名成员被裁撤：清空军团指令与战后标记
  local w = new_disband_world()
  local lid = state.create_legion("单军军团", 701)
  state.set_legion_directive(lid, { mode = "garrison", province_key = "reikland" })
  state.set_post_battle_legion(lid)
  local ok, info = state.disband_force(701, 1701)
  eq("disband last ok", ok, true)
  eq("disband last empty members", #state.get_legion(lid).members, 0)
  eq("disband last leader nil", state.get_legion(lid).leader_mf_cqi, nil)
  eq("disband last directive cleared", state.get_legion(lid).directive.mode, "none")
  eq("disband last post battle cleared", state.get_post_battle_legion(), nil)
  eq("disband last info", info ~= nil and info.was_leader, true)

  -- pending 过滤有上限，不会永久隐藏
  local shown = false
  for i = 1, 25 do
    local l2 = state.get_player_active_forces()
    for j = 1, #l2 do
      if l2[j].mf_cqi == 701 then shown = true end
    end
  end
  eq("disband pending expires after checks", shown, true)
end

do
  -- 失败场景：战斗守卫 / 非玩家回合 / 找不到军队 / kill 失败
  local w = new_disband_world({ battle_active = true })
  local lid = state.create_legion("军团", 701)
  local ok, err = state.disband_force(701, 1701)
  eq("disband battle active rejected", ok, false)
  eq("disband battle active err", err, "err_disband_battle")
  eq("disband battle active no kill", #w.kill_calls, 0)

  w.battle_active = false
  w.processing_battle = true
  ok, err = state.disband_force(701, 1701)
  eq("disband processing battle rejected", ok, false)
  eq("disband processing battle err", err, "err_disband_battle")

  w.processing_battle = false
  w.player_turn = false
  ok, err = state.disband_force(701, 1701)
  eq("disband non player turn rejected", ok, false)
  eq("disband non player turn err", err, "err_not_player_turn")

  w.player_turn = true
  ok, err = state.disband_force(999, 0)
  eq("disband unknown force rejected", ok, false)
  eq("disband unknown force err", err, "err_no_force")

  w.kill_result = false
  ok, err = state.disband_force(701, 1701)
  eq("disband kill failed rejected", ok, false)
  eq("disband kill failed err", err, "err_disband_failed")
  eq("disband kill failed keeps member", #state.get_legion(lid).members, 1)

  state.set_env({})
  ok, err = state.disband_force(701, 1701)
  eq("disband no engine err", ok, false)
  eq("disband no engine err key", err, "err_no_engine")
end

print(string.format("SUMMARY: %d passed, %d failed", passed, failed))
return failed
