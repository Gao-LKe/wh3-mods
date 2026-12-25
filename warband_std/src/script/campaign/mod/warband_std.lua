-- 战帮升级标准化（Warband Std）—— 独立 Lua 实现
-- 进战役后通过 CCO 扫描游戏当前加载的全部兵种（含其他 Mod），内存建表；
-- 自建按钮与面板，不依赖原版战帮升级 DB/UI。
-- 规则：五类兵种（步兵/射手/骑兵/骑射/炮兵）+ 怪兽；精英 RoR 与怪兽默认屏蔽，可由右上角按钮展开；
--       同派系同类别内按 tier 升级，不分支，最多跨 2 阶：
--       跨 1 阶需 6 级（升级后扣 3 级），跨 2 阶需 9 级（升级后扣 5 级）；
--       费用 = (目标组均价 - 原始组均价) * 0.1 * (6 + (10 - 原始阶级))，负数按 0。

local DEBUG = false
local DEBUG_FILE = "warband_std_debug.txt"

local BUTTON_ID = "warband_std_btn"
local BUTTON_TEMPLATE = "ui/templates/square_medium_button.twui.xml"
local BUTTON_ICON = "ui/skins/default/warband_std_btn.png"

local PANEL_TEMPLATE = "ui/campaign ui/warband_std_panel.twui.xml"
local LABEL_TEMPLATE = "ui/campaign ui/warband_std_label.twui.xml"
local BTN_ROUND_XS = "ui/templates/round_extra_small_button"
local BTN_TEXT = "ui/templates/square_medium_text_button"
local ICON_CLOSE = "ui/skins/default/icon_cross_small.png"
local ICON_HELP = "ui/skins/default/icon_question_mark.png"
local ICON_GROUP_ON = "ui/skins/default/warband_std_group_on.png"
local ICON_GROUP_OFF = "ui/skins/default/warband_std_group_off.png"
local ICON_ELITE_ON = "ui/skins/default/warband_std_elite_on.png"
local ICON_ELITE_OFF = "ui/skins/default/warband_std_elite_off.png"
local ICON_MONSTER_ON = "ui/skins/default/warband_std_monster_on.png"
local ICON_MONSTER_OFF = "ui/skins/default/warband_std_monster_off.png"
local ARROW_ICON = "ui/skins/default/warband_std_arrow.png"
local LOCK_ICON = "ui/skins/default/warband_std_lock.png"
local LINE_ICON = "ui/skins/default/warband_std_line_h.png"
local LINE_BLUE = "ui/skins/default/warband_std_line_blue.png"
local LINE_GRAY = "ui/skins/default/warband_std_line_gray.png"
local ARROW_UP_BLUE = "ui/skins/default/warband_std_arrow_up_blue.png"
local ARROW_UP_GRAY = "ui/skins/default/warband_std_arrow_up_gray.png"

local PANEL_ID = "wstd_panel"
local CARD_PREFIX = "wstd_card_"
local TAB_PREFIX = "wstd_tab_"
local BTN_UPGRADE_ID = "wstd_upgrade"
local BTN_PREV_ID = "wstd_prev"
local BTN_NEXT_ID = "wstd_next"
local BTN_CLOSE_ID = "wstd_close"
local BTN_GROUP_ID = "wstd_toggle_group"
local BTN_ELITE_ID = "wstd_toggle_elite"
local BTN_MONSTER_ID = "wstd_toggle_monster"
local STATUS_ID = "wstd_status"
local SAVE_KEY = "warband_std_ignore_groups"
local SAVE_KEY_ELITE = "warband_std_show_elite"
local SAVE_KEY_MONSTER = "warband_std_show_monster"
local UPGRADE_TRIGGER_PREFIX = "warband_std_upgrade|"
local pending_ignore_groups = nil
local pending_show_elite = nil
local pending_show_monster = nil
local PAGE_LBL_ID = "wstd_page_lbl"
local GRID_COLS = 5
local GRID_ROWS = 2
local PAGE_SIZE = GRID_COLS * GRID_ROWS

-- 兵种类别：五类常规兵种 + 怪兽
local CLASS_DEFS = {
    infantry = { zh = "步兵", en = "Infantry" },
    missile_infantry = { zh = "射手", en = "Missile Infantry" },
    cavalry_chariots = { zh = "骑兵", en = "Cavalry" },
    missile_cavalry_chariots = { zh = "骑射", en = "Missile Cavalry" },
    artillery_war_machines = { zh = "炮兵", en = "Artillery" },
    monsters = { zh = "怪兽", en = "Monsters" },
}
local CLASS_ORDER = {
    "infantry", "missile_infantry", "cavalry_chariots",
    "missile_cavalry_chariots", "artillery_war_machines", "monsters",
}
local PARENT_REMAP = {
    flying_war_machine = "artillery_war_machines",
    monster_beasts = "monsters",
    missile_monster_beasts = "monsters",
}
local CLASS_ICONS = {
    infantry = "ui/skins/default/warband_std_icon_inf.png",
    missile_infantry = "ui/skins/default/warband_std_icon_mis.png",
    cavalry_chariots = "ui/skins/default/warband_std_icon_cav.png",
    missile_cavalry_chariots = "ui/skins/default/warband_std_icon_mcav.png",
    artillery_war_machines = "ui/skins/default/warband_std_icon_art.png",
    monsters = "ui/skins/default/warband_std_icon_mon.png",
}

-- 跨阶规则：diff -> { required_rank, subtracted_rank }
local TIER_STEP = {
    [0] = { required_rank = 0, subtracted_rank = 0 },
    [1] = { required_rank = 6, subtracted_rank = 3 },
    [2] = { required_rank = 9, subtracted_rank = 5 },
}

-- 运行时状态
local catalog = {
    ready = false,
    units = {},       -- key -> { key, name, tier, cost, class }
    groups = {},      -- class -> tier -> { units = {...}, avg_cost = n }
    class_cards = {}, -- class -> sorted card list cache
    total_scanned = 0,
}
local ui_cache = {
    built = false,
    mode_sig = nil,   -- ignore_groups .. show_elite .. "|" .. tostring(catalog.total_scanned)
    active_class = nil,
    layers = {},      -- class -> { uics = {}, ids = {}, hint_uic = nil, cards = {}, edges = {}, content_w = n, overflow_w = n }
    left_ids = {},    -- 左侧区动态节点 ID，轻量重建
    tree_x = 346,
    tree_top = 58,
    tree_w = 1042,
    tree_h = 790,
}
local cached_is_zh = nil
local panel_state = {
    open = false,
    source = nil,     -- { key, name, rank, cqi, force_cqi, faction_key }
    options = {},
    active_class = "infantry",
    page = 1,
    selected_key = nil,
    scroll_x = 0,
    reset_scroll = true,
    render_id = 0,
    refresh_seq = 0,
    status = "",
    source_err = "",
    ignore_groups = false, -- true = 不区分细分小组，同大类内可任意互转
    show_elite = false,    -- true = 展开显示精英（RoR），默认屏蔽
    show_monster = false,  -- true = 展开显示怪兽类兵种，默认屏蔽
}
local cached_force_cqi = 0
local create_button

-- 兵种条目是否因“屏蔽精英 / 屏蔽怪兽”开关而隐藏
local function is_entry_hidden(entry)
    if not entry then return true end
    if entry.is_elite and panel_state.show_elite ~= true then return true end
    if entry.class == "monsters" and panel_state.show_monster ~= true then return true end
    return false
end

-- ---------------------------------------------------------------------------
-- 基础辅助
-- ---------------------------------------------------------------------------
local function log(msg)
    if not DEBUG then return end
    local line = "[WB+] " .. tostring(msg)
    pcall(function() out(line) end)
    pcall(function()
        local f = io.open(DEBUG_FILE, "a")
        if f then
            f:write(line, "\n")
            f:close()
        end
    end)
end

-- 性能时间点日志（独立于 DEBUG，默认关闭；全局开关 WARBAND_STD_PERF_LOG，置 true 即开启、无需改代码重打包）
-- 开启后输出到游戏根目录 warband_std_perf.txt，同时 out() 到 lua_mod_log
local PERF_FILE = "warband_std_perf.txt"
if rawget(_G, "WARBAND_STD_PERF_LOG") == nil then
    rawset(_G, "WARBAND_STD_PERF_LOG", false)
end
local perf_seq = 0
local perf_file_ready = false
local function perf_now()
    if os and type(os.clock) == "function" then
        local ok, v = pcall(os.clock)
        if ok and type(v) == "number" then return v end
    end
    return 0
end
local perf_t0 = perf_now()
local function perf_ms(t0)
    return (perf_now() - t0) * 1000
end
local function perf_log(label, dur_ms, extra)
    if rawget(_G, "WARBAND_STD_PERF_LOG") ~= true then return end
    if not perf_file_ready then
        -- 本次会话首次写日志时重建同名文件，不跨会话追加
        perf_file_ready = true
        local ok, f = pcall(io.open, PERF_FILE, "w")
        if ok and f then pcall(function() f:close() end) end
    end
    perf_seq = perf_seq + 1
    local head = string.format("[WB+][perf] #%d t=%.3fs", perf_seq, perf_now() - perf_t0)
    if dur_ms ~= nil then
        head = head .. string.format(" dur=%.1fms", dur_ms)
    end
    local line = head .. " " .. tostring(label)
    if extra ~= nil and tostring(extra) ~= "" then
        line = line .. " " .. tostring(extra)
    end
    pcall(function() out(line) end)
    pcall(function()
        local f = io.open(PERF_FILE, "a")
        if f then
            f:write(line, "\n")
            f:close()
        end
    end)
end

local function safe(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

local function is_zh()
    if cached_is_zh == nil then
        local lang = safe(function() return common.get_context_value("LocLanguage") end) or ""
        cached_is_zh = (lang == "CN" or lang == "ZH" or lang == "ZH_CN" or tostring(lang):match("^ZH") ~= nil)
    end
    return cached_is_zh
end

local function T(zh, en)
    if is_zh() then return zh end
    return en
end

local function set_fixed_size(uic, w, h)
    if not uic then return end
    pcall(function() uic:SetCanResizeWidth(true); uic:SetCanResizeHeight(true) end)
    pcall(function() uic:Resize(w, h) end)
    pcall(function() uic:SetCanResizeWidth(false); uic:SetCanResizeHeight(false) end)
end

local function set_text_btn_label(btn, text)
    if not btn then return end
    local txt = find_uicomponent(btn, "button_txt")
    if txt then
        pcall(function() txt:SetStateText(text) end)
    else
        pcall(function() btn:SetStateText(text) end)
    end
end

local function destroy_by_id(parent, id)
    if not parent then return end
    local uic = find_uicomponent(parent, id)
    if uic then
        pcall(function() uic:Destroy() end)
    end
end

-- CCO 对象方法调用辅助
local function ccall(obj, name)
    if not obj then return nil end
    local ok, v = pcall(function() return obj:Call(name) end)
    if ok then return v end
    return nil
end

local function as_string(v, fallback)
    if v == nil then return fallback end
    if type(v) == "string" then return v end
    local s = safe(function() return v:ToString() end)
    if type(s) == "string" then return s end
    return tostring(v)
end

local function has_ror_token(key)
    for tok in tostring(key):gmatch("[^_]+") do
        if tok == "ror" then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- 兵种目录：进战役后扫描全部 main unit records
-- ---------------------------------------------------------------------------
local function find_local_faction()
    local name = safe(function() return cm:get_local_faction_name(true) end)
    if not name then return nil, nil end
    local faction = safe(function() return cm:get_faction(name) end)
    return faction, name
end

-- 取全部 main unit records（原版部队与法术浏览器的数据源：CcoCampaignRoot 数据库记录表）
local function get_all_main_unit_records()
    local root = safe(function() return cco("CcoCampaignRoot", "") end)
    if not root then return nil, "no_root" end

    local db_list = safe(function()
        return root:Call("DatabaseRecords(\"CcoMainUnitRecord\")")
    end)
    if db_list and #db_list > 0 then
        return db_list, "DatabaseRecords"
    end

    local def = safe(function()
        return root:Call("DefaultDatabaseRecord(\"CcoMainUnitRecord\")")
    end)
    if def then
        local rec_list = safe(function() return def:Call("RecordList") end)
        if rec_list and #rec_list > 0 then
            return rec_list, "DefaultDatabaseRecord.RecordList"
        end
    end
    return nil, "empty"
end

-- CCO 上下文表达式取值（与原版 UI 相同的 CCO 表达式引擎）
local function ctx_value(context_type, context_id, expr)
    local ok, v = pcall(function()
        return common.get_context_value(context_type, context_id, expr)
    end)
    if ok then return v end
    return nil
end

local function get_player_culture_key()
    -- 联机下必须传 force=true，否则原生 get_local_faction() 会报 script_error 并返回 false
    local faction = safe(function() return cm:get_local_faction(true) end)
    if not faction or faction:is_null_interface() then return nil end
    local cqi = tonumber(safe(function() return faction:command_queue_index() end))
    if not cqi then return nil end
    local key = ctx_value("CcoCampaignFaction", cqi, "CultureContext.Key")
    if key == nil or key == "" then
        key = ctx_value("CcoCampaignFaction", cqi, "SubcultureContext.Culture.Key")
    end
    if key == nil or key == "" then return nil end
    return tostring(key)
end

-- 复刻原版部队与法术浏览器：CcoCultureRecord.GroupedUnitList(true)
-- 返回 { [unit_key] = true } 以及调试日志行
local function get_culture_unit_keys(culture_key)
    local keys = {}
    local log_lines = {}
    for _, call_expr in ipairs({ "GroupedUnitList(true)", "GroupedUnitList()" }) do
        local gc = tonumber(ctx_value("CcoCultureRecord", culture_key, call_expr .. ".Size"))
        if gc == nil then
            gc = tonumber(ctx_value("CcoCultureRecord", culture_key, call_expr .. ".Size()"))
        end
        log_lines[#log_lines + 1] = string.format("  %s.Size=%s", call_expr, tostring(gc))
        if gc and gc > 0 then
            for gi = 0, gc - 1 do
                local gpre = call_expr .. ".At(" .. tostring(gi) .. ")"
                local cat_key = ctx_value("CcoCultureRecord", culture_key, gpre .. ".CategoryObject.Key")
                local n = tonumber(ctx_value("CcoCultureRecord", culture_key, gpre .. ".GroupedList.Size"))
                if n == nil then
                    n = tonumber(ctx_value("CcoCultureRecord", culture_key, gpre .. ".GroupedList.Size()"))
                end
                n = n or 0
                log_lines[#log_lines + 1] = string.format("    group[%d] cat=%s units=%d", gi, tostring(cat_key), n)
                for ui = 0, n - 1 do
                    local upre = gpre .. ".GroupedList.At(" .. tostring(ui) .. ")"
                    local uk = ctx_value("CcoCultureRecord", culture_key, upre .. ".UnitContext.Key")
                    if uk == nil or uk == "" then
                        uk = ctx_value("CcoCultureRecord", culture_key, upre .. ".UnitContext().Key")
                    end
                    if uk == nil or uk == "" then
                        uk = ctx_value("CcoCultureRecord", culture_key, upre .. ".UnitContext.UnitRecordContext.Key")
                    end
                    if uk == nil or uk == "" then
                        uk = ctx_value("CcoCultureRecord", culture_key, upre .. ".Key")
                    end
                    if uk ~= nil and tostring(uk) ~= "" then
                        keys[tostring(uk)] = true
                    end
                end
            end
            local count = 0
            for _ in pairs(keys) do count = count + 1 end
            if count > 0 then
                return keys, log_lines, call_expr
            end
        end
    end
    return keys, log_lines, nil
end

-- BEGIN NATIVE GROUPS (generated by tools/gen_native_groups.py from db/ui_unit_groupings_tables)
local NATIVE_UNIT_GROUPS = {
    ["artillery_cannon"] = { group = "artillery", parent = "artillery_war_machines", name = "攻城炮兵" },
    ["artillery_field_gun"] = { group = "artillery", parent = "artillery_war_machines", name = "野战大炮" },
    ["artillery_mortar"] = { group = "artillery", parent = "artillery_war_machines", name = "攻城炮兵" },
    ["att_cav_mel"] = { group = "cavalry", parent = "cavalry_chariots", name = "att_cav_mel" },
    ["catapult"] = { group = "artillery", parent = "artillery_war_machines", name = "catapult" },
    ["cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "Cavalry" },
    ["cavalry_axe"] = { group = "cavalry", parent = "cavalry_chariots", name = "骑兵" },
    ["cavalry_disc"] = { group = "cavalry", parent = "cavalry_chariots", name = "Flying Cavalry" },
    ["cavalry_flying"] = { group = "cavalry", parent = "cavalry_chariots", name = "飞行骑兵" },
    ["cavalry_flying_rare"] = { group = "cavalry", parent = "cavalry_chariots", name = "飞行骑兵" },
    ["cavalry_griffon_halberd"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["cavalry_skeleton"] = { group = "cavalry", parent = "cavalry_chariots", name = "Cavalry" },
    ["cavalry_spear_skeleton"] = { group = "cavalry", parent = "cavalry_chariots", name = "cavalry_spear_skeleton" },
    ["cavalry_spider"] = { group = "cavalry", parent = "cavalry_chariots", name = "骑兵" },
    ["cavalry_wolf"] = { group = "cavalry", parent = "cavalry_chariots", name = "cavalry_wolf" },
    ["chaos_forsaken"] = { group = "inf_medium", parent = "infantry", name = "Melee Infantry" },
    ["chaos_juggernaut_axe"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物冲击骑兵" },
    ["chaos_juggernaut_lance"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物冲击骑兵" },
    ["chaos_juggernaut_sword"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["chariot"] = { group = "chariot", parent = "cavalry_chariots", name = "战车" },
    ["chd_blunderbuss_axe"] = { group = "shooter", parent = "missile_infantry", name = "近射程远程步兵" },
    ["chd_blunderbuss_great_weapons"] = { group = "hybrid", parent = "missile_infantry", name = "混合武器远程步兵" },
    ["chd_bull_centaurs_axe"] = { group = "cavalry", parent = "cavalry_chariots", name = "Monstrous Beasts" },
    ["chd_bull_centaurs_dual_axes"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物野兽军" },
    ["chd_bull_centaurs_great_weapons"] = { group = "cavalry", parent = "cavalry_chariots", name = "Monstrous Beasts" },
    ["chd_cavalry_wolf_spear_bow"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "chd_cavalry_wolf_spear_bow" },
    ["chd_deathshrieker"] = { group = "artillery", parent = "artillery_war_machines", name = "Rocket Launcher" },
    ["chd_dreadquake"] = { group = "artillery", parent = "artillery_war_machines", name = "攻城炮兵" },
    ["chd_fireglaive"] = { group = "hybrid", parent = "missile_infantry", name = "Hybrid Missile Infantry" },
    ["chd_iron_daemon"] = { group = "war_machine", parent = "artillery_war_machines", name = "战争机器" },
    ["chd_skullcracker"] = { group = "war_machine", parent = "artillery_war_machines", name = "战争机器" },
    ["dwf_gyrocopter"] = { group = "war_machine", parent = "flying_war_machine", name = "dwf_gyrocopter" },
    ["dwf_irondrakes"] = { group = "shooter", parent = "missile_infantry", name = "喷火步兵" },
    ["dwf_irondrakes_torpedo"] = { group = "shooter", parent = "missile_infantry", name = "dwf_irondrakes_torpedo" },
    ["dwf_thunderbarge"] = { group = "war_machine", parent = "flying_war_machine", name = "飞行战争机器" },
    ["emp_marienburg_land_ship"] = { group = "war_machine", parent = "artillery_war_machines", name = "战争机器" },
    ["emp_rocket_battery"] = { group = "artillery", parent = "artillery_war_machines", name = "emp_rocket_battery" },
    ["emp_steam_tank"] = { group = "war_machine", parent = "artillery_war_machines", name = "War Machine" },
    ["field_gun_flame"] = { group = "artillery", parent = "artillery_war_machines", name = "野战大炮" },
    ["flying_monstrous_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "飞行怪物骑兵" },
    ["goblin_hewer"] = { group = "artillery", parent = "artillery_war_machines", name = "特殊炮兵" },
    ["grn_doomdiver"] = { group = "artillery", parent = "artillery_war_machines", name = "grn_doomdiver" },
    ["infantry_axe"] = { group = "inf_medium", parent = "infantry", name = "持斧步兵" },
    ["infantry_axe_dual"] = { group = "inf_medium", parent = "infantry", name = "双斧步兵" },
    ["infantry_axe_great"] = { group = "inf_medium", parent = "infantry", name = "Great Axe Infantry" },
    ["infantry_axe_great_grn"] = { group = "inf_medium", parent = "infantry", name = "巨斧步兵" },
    ["infantry_axe_great_labourers"] = { group = "inf_medium", parent = "infantry", name = "Great Axe Infantry" },
    ["infantry_axe_grn"] = { group = "inf_medium", parent = "infantry", name = "斧盾步兵" },
    ["infantry_axe_magical"] = { group = "inf_medium", parent = "infantry", name = "Magical Axe Infantry" },
    ["infantry_axe_throwing"] = { group = "shooter", parent = "missile_infantry", name = "infantry_axe_throwing" },
    ["infantry_dual_sword_goblin"] = { group = "inf_short", parent = "infantry", name = "潜行步兵" },
    ["infantry_hammer_great"] = { group = "inf_medium", parent = "infantry", name = "infantry_hammer_great" },
    ["infantry_pickaxe"] = { group = "inf_medium", parent = "infantry", name = "Pickaxe Infantry" },
    ["infantry_spear"] = { group = "inf_long", parent = "infantry", name = "infantry_spear" },
    ["infantry_spear_halberd"] = { group = "inf_long", parent = "infantry", name = "Halberd Infantry" },
    ["infantry_sword"] = { group = "inf_medium", parent = "infantry", name = "infantry_sword" },
    ["infantry_sword_dual"] = { group = "inf_medium", parent = "infantry", name = "Sword Infantry" },
    ["infantry_sword_goblin"] = { group = "inf_medium", parent = "infantry", name = "持剑步兵" },
    ["infantry_sword_great"] = { group = "inf_medium", parent = "infantry", name = "巨剑步兵" },
    ["infantry_sword_grn"] = { group = "inf_medium", parent = "infantry", name = "持剑步兵" },
    ["magic_chariot"] = { group = "chariot", parent = "artillery_war_machines", name = "magic_chariot" },
    ["missile_cavalry_axe"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "Missile Cavalry" },
    ["missile_cavalry_bow"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_bow_skeleton"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_bow_spider"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_bow_wolf"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_grenade_launcher"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_javelin"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_pistol"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["missile_cavalry_rifle"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "Missile Cavalry" },
    ["missile_chariot"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "missile_chariot" },
    ["missile_chariot_field_gun"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "野战炮马车" },
    ["missile_chariot_mortar"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "missile_chariot_mortar" },
    ["missile_chariot_rifle"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "远程战车" },
    ["missile_infantry_bow"] = { group = "shooter", parent = "missile_infantry", name = "missile_infantry_bow" },
    ["missile_infantry_bow_grn"] = { group = "shooter", parent = "missile_infantry", name = "Missile Infantry" },
    ["missile_infantry_crossbow"] = { group = "shooter", parent = "missile_infantry", name = "missile_infantry_crossbow" },
    ["missile_infantry_grudge_raker"] = { group = "shooter", parent = "missile_infantry", name = "近射程远程步兵" },
    ["missile_infantry_pistol"] = { group = "shooter", parent = "missile_infantry", name = "近射程步兵" },
    ["missile_infantry_rifle"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["missile_infantry_sniper"] = { group = "shooter", parent = "missile_infantry", name = "missile_infantry_sniper" },
    ["monstrous_chariot"] = { group = "chariot", parent = "cavalry_chariots", name = "Monstrous Chariot" },
    ["monstrous_infantry_hammer_ogr"] = { group = "inf_medium", parent = "infantry", name = "怪物步兵" },
    ["monstrous_shock_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物冲击骑兵" },
    ["monstrous_shock_cavalry_stags"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物冲击骑兵" },
    ["nur_plague_ogres"] = { group = "inf_medium", parent = "infantry", name = "怪物步兵" },
    ["nur_rot_knights"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["ogr_golgfags_maneaters"] = { group = "inf_medium", parent = "infantry", name = "ogr_golgfags_maneaters" },
    ["shock_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "shock_cavalry" },
    ["shock_cavalry_boar"] = { group = "cavalry", parent = "cavalry_chariots", name = "Shock Cavalry" },
    ["vmp_cavalry_scythe"] = { group = "cavalry", parent = "cavalry_chariots", name = "vmp_cavalry_scythe" },
    ["vmp_crypt_ghouls"] = { group = "inf_medium", parent = "infantry", name = "棍棒步兵" },
    ["vmp_infantry_scythe"] = { group = "inf_long", parent = "infantry", name = "死神镰刀步兵" },
    ["wh2_dlc09_tmb_casket_of_souls"] = { group = "artillery", parent = "artillery_war_machines", name = "魔法炮兵" },
    ["wh2_dlc09_tmb_necroserpent_halberd"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh2_dlc09_tmb_necroserpent_halberd" },
    ["wh2_dlc09_tmb_necroserpent_spear"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["wh2_dlc10_def_whip_infantry"] = { group = "other", parent = "infantry", name = "Whip Infantry" },
    ["wh2_dlc10_flying_missile_cavalry"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "远程骑兵" },
    ["wh2_dlc10_magic_melee_cav"] = { group = "cavalry", parent = "cavalry_chariots", name = "魔法骑兵" },
    ["wh2_dlc11_cst_close_quarters_missile_infantry"] = { group = "shooter", parent = "missile_infantry", name = "近射程远程步兵" },
    ["wh2_dlc11_cst_explosives_infantry"] = { group = "shooter", parent = "missile_infantry", name = "炸药步兵" },
    ["wh2_dlc11_cst_missile_pistol"] = { group = "shooter", parent = "missile_infantry", name = "手枪远程步兵" },
    ["wh2_dlc11_cst_syreens"] = { group = "inf_short", parent = "infantry", name = "wh2_dlc11_cst_syreens" },
    ["wh2_dlc14_skv_infantry_guandao"] = { group = "inf_long", parent = "infantry", name = "关刀步兵" },
    ["wh2_dlc14_skv_weapon_team_death_globe_mortar"] = { group = "shooter", parent = "missile_infantry", name = "武器小组" },
    ["wh2_dlc14_skv_weapon_team_gun"] = { group = "shooter", parent = "missile_infantry", name = "武器小组" },
    ["wh2_dlc14_skv_weapon_team_poisoned_wind_mortar"] = { group = "shooter", parent = "missile_infantry", name = "wh2_dlc14_skv_weapon_team_poisoned_wind_mortar" },
    ["wh2_dlc14_skv_weapon_team_warp_grinder"] = { group = "other", parent = "infantry", name = "武器小组" },
    ["wh2_dlc14_skv_weapon_team_warpfire"] = { group = "shooter", parent = "missile_infantry", name = "喷火步兵" },
    ["wh2_dlc15_hef_close_quarters_missile_infantry"] = { group = "hybrid", parent = "missile_infantry", name = "远程步兵" },
    ["wh2_dlc15_hef_mistwalkers_hybrid"] = { group = "hybrid", parent = "missile_infantry", name = "迷雾行者混合武器步兵" },
    ["wh2_dlc15_hef_mistwalkers_sword"] = { group = "inf_medium", parent = "infantry", name = "迷雾行者持剑步兵" },
    ["wh2_dlc15_snotling_pump_wagon"] = { group = "war_machine", parent = "artillery_war_machines", name = "战争机器" },
    ["wh2_dlc15_snotling_pump_wagon_flappa"] = { group = "war_machine", parent = "artillery_war_machines", name = "战争机器" },
    ["wh2_dlc15_snotling_pump_wagon_roller"] = { group = "war_machine", parent = "artillery_war_machines", name = "战争机器" },
    ["wh2_dlc17_chameleon_stalkers"] = { group = "other", parent = "infantry", name = "冲击步兵" },
    ["wh2_dlc17_lzd_horned_ones"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh2_dlc17_lzd_horned_ones" },
    ["wh2_dlc17_lzd_ripperdactyl_riders"] = { group = "cavalry", parent = "cavalry_chariots", name = "Flying Cavalry" },
    ["wh2_main_cold_one"] = { group = "cavalry", parent = "cavalry_chariots", name = "冷蜥骑兵" },
    ["wh2_main_cold_one_spear"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh2_main_cold_one_spear" },
    ["wh2_main_def_infantry_dual_daggers"] = { group = "inf_short", parent = "infantry", name = "双持匕首步兵" },
    ["wh2_main_def_missile_infantry_bow_shades"] = { group = "shooter", parent = "missile_infantry", name = "Missile Infantry" },
    ["wh2_main_def_missile_infantry_bow_shades_dual_weapons"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["wh2_main_def_missile_infantry_bow_shades_great_weapons"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["wh2_main_def_missile_infantry_handbow"] = { group = "shooter", parent = "missile_infantry", name = "wh2_main_def_missile_infantry_handbow" },
    ["wh2_main_hef_missile_infantry_bow_spear"] = { group = "shooter", parent = "missile_infantry", name = "远程持矛步兵" },
    ["wh2_main_infantry_dual_swords"] = { group = "inf_medium", parent = "infantry", name = "双手剑步兵" },
    ["wh2_main_lzd_infantry_cudgel"] = { group = "inf_medium", parent = "infantry", name = "棍棒步兵" },
    ["wh2_main_lzd_infantry_halberd"] = { group = "inf_long", parent = "infantry", name = "Halberd Infantry" },
    ["wh2_main_lzd_infantry_mace"] = { group = "inf_medium", parent = "infantry", name = "wh2_main_lzd_infantry_mace" },
    ["wh2_main_lzd_missile_infantry_blowpipe"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["wh2_main_missile_infantry_javelin"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["wh2_main_missile_infantry_sling"] = { group = "shooter", parent = "missile_infantry", name = "wh2_main_missile_infantry_sling" },
    ["wh2_main_skv_doomwheel"] = { group = "war_machine", parent = "artillery_war_machines", name = "战车" },
    ["wh2_main_skv_infantry_censer"] = { group = "other", parent = "infantry", name = "连枷步兵" },
    ["wh2_main_skv_infantry_halberd"] = { group = "inf_long", parent = "infantry", name = "持戟步兵" },
    ["wh2_main_skv_infantry_sword_death_runners"] = { group = "inf_medium", parent = "infantry", name = "双手剑步兵" },
    ["wh2_main_skv_infantry_sword_stormvermin"] = { group = "inf_medium", parent = "infantry", name = "wh2_main_skv_infantry_sword_stormvermin" },
    ["wh2_main_skv_missile_infantry_globe"] = { group = "shooter", parent = "missile_infantry", name = "Missile Infantry" },
    ["wh2_main_skv_missile_infantry_globe_death"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["wh2_main_skv_missile_infantry_throwing_star"] = { group = "shooter", parent = "missile_infantry", name = "Missile Infantry" },
    ["wh3_bear_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh3_bear_cavalry" },
    ["wh3_cp1_inf_guandao"] = { group = "inf_long", parent = "infantry", name = "关刀步兵" },
    ["wh3_cp1_inf_throwing_disc"] = { group = "shooter", parent = "missile_infantry", name = "环刃步兵" },
    ["wh3_dlc24_tze_changebringers"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "wh3_dlc24_tze_changebringers" },
    ["wh3_dlc24_veh_zhangu_war_drum"] = { group = "chariot", parent = "artillery_war_machines", name = "Support Chariot" },
    ["wh3_dlc26_grn_art_bolt_throwa"] = { group = "artillery", parent = "artillery_war_machines", name = "Field Artillery" },
    ["wh3_dlc26_grn_cavalry_boar_spear"] = { group = "cavalry", parent = "cavalry_chariots", name = "冲击骑兵" },
    ["wh3_dlc26_grn_cavalry_boar_sword"] = { group = "cavalry", parent = "cavalry_chariots", name = "Cavalry" },
    ["wh3_dlc26_grn_infantry_club"] = { group = "inf_medium", parent = "infantry", name = "wh3_dlc26_grn_infantry_club" },
    ["wh3_dlc26_grn_infantry_club_dual"] = { group = "inf_medium", parent = "infantry", name = "Dual Club Infantry" },
    ["wh3_dlc26_grn_infantry_dual_swords"] = { group = "inf_medium", parent = "infantry", name = "双手剑步兵" },
    ["wh3_dlc26_inf_dual_kataras"] = { group = "inf_short", parent = "infantry", name = "wh3_dlc26_inf_dual_kataras" },
    ["wh3_dlc26_kho_infantry_skullreapers"] = { group = "inf_short", parent = "infantry", name = "wh3_dlc26_kho_infantry_skullreapers" },
    ["wh3_dlc26_kho_infantry_wrathmongers"] = { group = "other", parent = "infantry", name = "Hammer Flail Infantry" },
    ["wh3_dlc26_ogr_cavalry_mournfang_club"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh3_dlc26_ogr_cavalry_mournfang_club" },
    ["wh3_dlc26_ogr_cavalry_mournfang_great_weapon"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["wh3_dlc26_ogr_cavalry_rhinox_club"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh3_dlc26_ogr_cavalry_rhinox_club" },
    ["wh3_dlc26_ogr_cavalry_rhinox_great_weapon"] = { group = "cavalry", parent = "cavalry_chariots", name = "Monstrous Cavalry" },
    ["wh3_dlc26_ogr_eshin_maneater_ror"] = { group = "inf_medium", parent = "infantry", name = "wh3_dlc26_ogr_eshin_maneater_ror" },
    ["wh3_dlc27_hef_skycutter_bolt"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "飞行远程战车" },
    ["wh3_dlc27_hef_skycutter_bows"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "wh3_dlc27_hef_skycutter_bows" },
    ["wh3_dlc27_hef_skycutter_ror"] = { group = "chariot", parent = "cavalry_chariots", name = "Flying Chariot" },
    ["wh3_dlc27_pleasureseekers"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh3_dlc27_pleasureseekers" },
    ["wh3_dlc27_sla_devotees_crossbows"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
    ["wh3_dlc29_chs_flayerkin"] = { group = "inf_medium", parent = "infantry", name = "wh3_dlc29_chs_flayerkin" },
    ["wh3_dlc29_skv_cauldron_of_a_thousand_poxes"] = { group = "war_machine", parent = "artillery_war_machines", name = "Support War Machine" },
    ["wh3_dlc29_vmp_lahmian_handmaidens_death"] = { group = "inf_medium", parent = "infantry", name = "持剑步兵" },
    ["wh3_dlc29_vmp_lahmian_handmaidens_shadow"] = { group = "inf_short", parent = "infantry", name = "wh3_dlc29_vmp_lahmian_handmaidens_shadow" },
    ["wh3_dlc29_vmp_spirit_host"] = { group = "inf_short", parent = "infantry", name = "匕首步兵" },
    ["wh3_main_cth_balloon"] = { group = "war_machine", parent = "flying_war_machine", name = "Flying War Machine" },
    ["wh3_main_flying_shock_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "Flying Cavalry" },
    ["wh3_main_ksl_bow_axe_infantry"] = { group = "hybrid", parent = "missile_infantry", name = "wh3_main_ksl_bow_axe_infantry" },
    ["wh3_main_ksl_bow_dual_swords_infantry"] = { group = "hybrid", parent = "missile_infantry", name = "Bow & Dual Sword Infantry" },
    ["wh3_main_ksl_bow_glaive_infantry"] = { group = "hybrid", parent = "missile_infantry", name = "弓箭长刀步兵" },
    ["wh3_main_ksl_pistol_axe_infantry"] = { group = "other", parent = "infantry", name = "手枪战斧步兵" },
    ["wh3_main_ksl_pistol_great_weapon_infantry"] = { group = "other", parent = "infantry", name = "wh3_main_ksl_pistol_great_weapon_infantry" },
    ["wh3_main_ksl_sled_rifle"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "远程战车" },
    ["wh3_main_ksl_streltsi"] = { group = "hybrid", parent = "missile_infantry", name = "Gun-Greataxe Infantry" },
    ["wh3_main_nur_nurglings"] = { group = "other", parent = "infantry", name = "蜂群" },
    ["wh3_main_nur_plaguebearers"] = { group = "inf_medium", parent = "infantry", name = "持剑步兵" },
    ["wh3_main_nur_plaguebearers_missile"] = { group = "other", parent = "infantry", name = "wh3_main_nur_plaguebearers_missile" },
    ["wh3_main_ogr_monstrous"] = { group = "inf_medium", parent = "infantry", name = "怪物步兵" },
    ["wh3_main_ogr_monstrous_cannon"] = { group = "shooter", parent = "missile_infantry", name = "怪物火炮步兵" },
    ["wh3_main_ogr_monstrous_dual_weapons"] = { group = "inf_medium", parent = "infantry", name = "怪物步兵" },
    ["wh3_main_ogr_monstrous_great_weapons"] = { group = "inf_medium", parent = "infantry", name = "wh3_main_ogr_monstrous_great_weapons" },
    ["wh3_main_ogr_monstrous_ironfist"] = { group = "inf_medium", parent = "infantry", name = "怪物步兵" },
    ["wh3_main_ogr_monstrous_pistol"] = { group = "shooter", parent = "missile_infantry", name = "怪物远程步兵" },
    ["wh3_main_ogr_mournfang_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["wh3_main_ogr_rhinox_cavalry"] = { group = "cavalry", parent = "cavalry_chariots", name = "怪物骑兵" },
    ["wh3_main_ogr_throwing_dagger_infantry"] = { group = "shooter", parent = "missile_infantry", name = "Missile Infantry" },
    ["wh3_main_sla_daemonettes"] = { group = "inf_short", parent = "infantry", name = "Melee Infantry" },
    ["wh3_main_sla_exalted_seeker_chariot"] = { group = "chariot", parent = "cavalry_chariots", name = "战车" },
    ["wh3_main_sla_seeker_chariot"] = { group = "chariot", parent = "cavalry_chariots", name = "Chariots" },
    ["wh3_main_sla_steed_daemonette"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh3_main_sla_steed_daemonette" },
    ["wh3_main_sla_steed_spear"] = { group = "cavalry", parent = "cavalry_chariots", name = "Spear Cavalry" },
    ["wh3_main_sla_steed_whip"] = { group = "cavalry", parent = "cavalry_chariots", name = "近战骑兵" },
    ["wh3_main_tze_blue_horror"] = { group = "inf_medium", parent = "infantry", name = "Melee Infantry" },
    ["wh3_main_tze_burning_chariot"] = { group = "missile_chariot", parent = "missile_cavalry_chariots", name = "飞行远程战车" },
    ["wh3_main_tze_pink_horror"] = { group = "shooter", parent = "missile_infantry", name = "Missile Infantry" },
    ["wh_dlc03_bst_centigor"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh_dlc03_bst_centigor" },
    ["wh_dlc03_bst_centigor_great_weapon"] = { group = "cavalry", parent = "cavalry_chariots", name = "Bestial Cavalry Great Weapons" },
    ["wh_dlc03_bst_centigor_missile"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "野兽远程骑兵" },
    ["wh_dlc04_emp_flagelllents"] = { group = "inf_medium", parent = "infantry", name = "Mace Infantry" },
    ["wh_dlc05_wef_dryad"] = { group = "other", parent = "infantry", name = "生物步兵" },
    ["wh_dlc05_wef_glaive_infantry"] = { group = "inf_long", parent = "infantry", name = "阔剑步兵" },
    ["wh_dlc05_wef_hawk_riders"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "飞行远程骑兵" },
    ["wh_dlc05_wef_sisters_thorn"] = { group = "missile_cavalry", parent = "missile_cavalry_chariots", name = "魔法骑兵" },
    ["wh_dlc05_wef_wild_riders"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh_dlc05_wef_wild_riders" },
    ["wh_dlc06_bolt_thrower"] = { group = "artillery", parent = "artillery_war_machines", name = "野战炮兵" },
    ["wh_dlc06_grn_nasty_skulker"] = { group = "inf_short", parent = "infantry", name = "wh_dlc06_grn_nasty_skulker" },
    ["wh_dlc06_grn_squig_sword"] = { group = "cavalry", parent = "cavalry_chariots", name = "wh_dlc06_grn_squig_sword" },
    ["wh_dlc07_brt_grail_relique"] = { group = "other", parent = "infantry", name = "Support Infantry" },
    ["wh_dlc08_nor_hunters_javelin"] = { group = "shooter", parent = "missile_infantry", name = "远程步兵" },
}
local NATIVE_CATEGORY_GROUPS = {
    ["artillery_cannon"] = "artillery",
    ["artillery_field_gun"] = "artillery",
    ["artillery_mortar"] = "artillery",
    ["catapult"] = "artillery",
    ["cavalry"] = "cavalry",
    ["cavalry_flying"] = "cavalry",
    ["cavalry_griffon_halberd"] = "cavalry",
    ["cavalry_spider"] = "cavalry",
    ["cavalry_wolf"] = "cavalry",
    ["dwf_gyrocopter"] = "war_machine",
    ["dwf_irondrakes"] = "shooter",
    ["dwf_irondrakes_torpedo"] = "shooter",
    ["dwf_thunderbarge"] = "war_machine",
    ["emp_marienburg_land_ship"] = "war_machine",
    ["emp_rocket_battery"] = "artillery",
    ["emp_steam_tank"] = "war_machine",
    ["flame_cannon"] = "artillery",
    ["grn_doomdiver"] = "artillery",
    ["infantry_axe"] = "inf_medium",
    ["infantry_axe_dual"] = "inf_medium",
    ["infantry_axe_great"] = "inf_medium",
    ["infantry_axe_great_grn"] = "inf_medium",
    ["infantry_cudgel"] = "inf_medium",
    ["infantry_hammer_great"] = "inf_medium",
    ["infantry_pickaxe"] = "inf_medium",
    ["infantry_spear"] = "inf_long",
    ["infantry_spear_halberd"] = "inf_long",
    ["infantry_sword"] = "inf_medium",
    ["infantry_sword_grn"] = "inf_medium",
    ["magic_chariot"] = "chariot",
    ["missile_cavalry_bow"] = "missile_cavalry",
    ["missile_cavalry_bow_spider"] = "missile_cavalry",
    ["missile_cavalry_bow_wolf"] = "missile_cavalry",
    ["missile_cavalry_grenade_launcher"] = "missile_cavalry",
    ["missile_cavalry_javelin"] = "missile_cavalry",
    ["missile_cavalry_pistol"] = "missile_cavalry",
    ["missile_cavalry_rifle"] = "missile_cavalry",
    ["missile_chariot"] = "missile_chariot",
    ["missile_chariot_field_gun"] = "missile_chariot",
    ["missile_chariot_mortar"] = "missile_chariot",
    ["missile_chariot_rifle"] = "missile_chariot",
    ["missile_infantry_bow"] = "shooter",
    ["missile_infantry_bow_dwf"] = "shooter",
    ["missile_infantry_bow_grn"] = "shooter",
    ["missile_infantry_grudge_raker"] = "shooter",
    ["missile_infantry_pistol"] = "shooter",
    ["missile_infantry_rifle"] = "shooter",
    ["shock_cavalry"] = "cavalry",
    ["shock_cavalry_boar"] = "cavalry",
    ["sword_cavalry"] = "cavalry",
    ["tze_monster_flamers_changebringers"] = "missile_cavalry",
    ["vmp_cavalry_scythe"] = "cavalry",
    ["vmp_infantry_scythe"] = "inf_long",
    ["wh2_dlc09_tmb_casket_of_souls"] = "artillery",
    ["wh2_dlc09_tmb_cavalry_bow"] = "missile_cavalry",
    ["wh2_dlc09_tmb_cavalry_spear"] = "cavalry",
    ["wh2_dlc09_tmb_cavalry_sword"] = "cavalry",
    ["wh2_dlc09_tmb_dual_sword"] = "inf_medium",
    ["wh2_dlc09_tmb_necroserpent_halberd"] = "cavalry",
    ["wh2_dlc09_tmb_necroserpent_spear"] = "cavalry",
    ["wh2_dlc09_tmb_whip_infantry"] = "other",
    ["wh2_dlc10_magic_cav"] = "cavalry",
    ["wh2_dlc11_cst_close_quarters_missile_infantry"] = "shooter",
    ["wh2_dlc11_cst_explosives_infantry"] = "shooter",
    ["wh2_dlc11_cst_missile_pistol"] = "shooter",
    ["wh2_dlc11_cst_specialist_missile_infantry"] = "shooter",
    ["wh2_dlc11_cst_syreens"] = "inf_short",
    ["wh2_dlc14_skv_infantry_guandao"] = "inf_long",
    ["wh2_dlc14_skv_missile_infantry_death_globe_mortar"] = "shooter",
    ["wh2_dlc14_skv_missile_infantry_poisoned_wind_mortar"] = "shooter",
    ["wh2_dlc14_skv_warp_grinder"] = "other",
    ["wh2_dlc15_griffon_knights"] = "cavalry",
    ["wh2_dlc15_lion_chariot"] = "chariot",
    ["wh2_dlc15_snotling_pump_wagons"] = "war_machine",
    ["wh2_dlc15_snotling_pump_wagons_flappas"] = "war_machine",
    ["wh2_dlc15_snotling_pump_wagons_spiky_rolla"] = "war_machine",
    ["wh2_dlc17_chameleon_stalkers"] = "other",
    ["wh2_dlc17_lzd_horned_ones"] = "cavalry",
    ["wh2_dlc17_lzd_ripperdactyl_riders"] = "cavalry",
    ["wh2_main_cold_one"] = "cavalry",
    ["wh2_main_cold_one_spear"] = "cavalry",
    ["wh2_main_def_infantry_dual_daggers"] = "inf_short",
    ["wh2_main_def_missile_infantry_bow_shades"] = "shooter",
    ["wh2_main_def_missile_infantry_bow_shades_great_weapons"] = "shooter",
    ["wh2_main_def_missile_infantry_handbow"] = "shooter",
    ["wh2_main_infantry_dual_swords"] = "inf_medium",
    ["wh2_main_lzd_infantry_halberd"] = "inf_long",
    ["wh2_main_lzd_infantry_mace"] = "inf_medium",
    ["wh2_main_lzd_missile_infantry_blowpipe"] = "shooter",
    ["wh2_main_missile_infantry_javelin"] = "shooter",
    ["wh2_main_missile_infantry_sling"] = "shooter",
    ["wh2_main_skv_infantry_censer"] = "other",
    ["wh2_main_skv_infantry_halberd"] = "inf_long",
    ["wh2_main_skv_infantry_sword_stormvermin"] = "inf_medium",
    ["wh2_main_skv_missile_infantry_globe"] = "shooter",
    ["wh2_main_skv_missile_infantry_globe_death"] = "shooter",
    ["wh2_main_skv_missile_infantry_throwing_star"] = "shooter",
    ["wh3_bear_cavalry"] = "cavalry",
    ["wh3_cp1_inf_guandao"] = "inf_long",
    ["wh3_cp1_inf_throwing_disc"] = "shooter",
    ["wh3_cth_balloon"] = "war_machine",
    ["wh3_dlc20_chs_forsaken"] = "inf_medium",
    ["wh3_dlc20_kho_bloodcrushers"] = "cavalry",
    ["wh3_dlc20_kho_skullcrushers_axe"] = "cavalry",
    ["wh3_dlc20_kho_skullcrushers_lance"] = "cavalry",
    ["wh3_dlc20_tze_doom_knights"] = "cavalry",
    ["wh3_dlc23_chd_blunderbuss_axe"] = "shooter",
    ["wh3_dlc23_chd_blunderbuss_great_weapons"] = "hybrid",
    ["wh3_dlc23_chd_bull_centaurs_axe"] = "cavalry",
    ["wh3_dlc23_chd_bull_centaurs_dual_axes"] = "cavalry",
    ["wh3_dlc23_chd_bull_centaurs_great_weapons"] = "cavalry",
    ["wh3_dlc23_chd_cavalry_wolf_spear_bow"] = "missile_cavalry",
    ["wh3_dlc23_chd_deathshrieker"] = "artillery",
    ["wh3_dlc23_chd_dreadquake"] = "artillery",
    ["wh3_dlc23_chd_fireglaive"] = "hybrid",
    ["wh3_dlc23_chd_hobgoblins_dual_sword"] = "inf_short",
    ["wh3_dlc23_chd_hobgoblins_sword"] = "inf_medium",
    ["wh3_dlc23_chd_iron_daemon"] = "war_machine",
    ["wh3_dlc23_chd_skullcracker"] = "war_machine",
    ["wh3_dlc23_infantry_axe_magical"] = "inf_medium",
    ["wh3_dlc24_veh_zhangu_war_drum"] = "chariot",
    ["wh3_dlc25_nur_cav_rot_knights"] = "cavalry",
    ["wh3_dlc25_nur_inf_plague_ogres"] = "inf_medium",
    ["wh3_dlc26_grn_art_bolt_throwa"] = "artillery",
    ["wh3_dlc26_grn_cavalry_boar_spear"] = "cavalry",
    ["wh3_dlc26_grn_cavalry_boar_sword"] = "cavalry",
    ["wh3_dlc26_grn_inf_black_orcs_shields"] = "inf_medium",
    ["wh3_dlc26_grn_infantry_club"] = "inf_medium",
    ["wh3_dlc26_grn_infantry_club_dual"] = "inf_medium",
    ["wh3_dlc26_grn_infantry_dual_swords"] = "inf_medium",
    ["wh3_dlc26_inf_dual_kataras"] = "inf_short",
    ["wh3_dlc26_kho_infantry_skullreapers"] = "inf_short",
    ["wh3_dlc26_kho_infantry_wrathmongers"] = "other",
    ["wh3_dlc26_ogr_cavalry_mournfang_club"] = "cavalry",
    ["wh3_dlc26_ogr_cavalry_mournfang_great_weapon"] = "cavalry",
    ["wh3_dlc26_ogr_cavalry_rhinox_club"] = "cavalry",
    ["wh3_dlc26_ogr_cavalry_rhinox_great_weapon"] = "cavalry",
    ["wh3_dlc26_ogr_inf_eshin_maneater_ror"] = "inf_medium",
    ["wh3_dlc26_ogr_inf_golgfags_maneaters"] = "inf_medium",
    ["wh3_dlc27_hef_sky_cutter"] = "missile_chariot",
    ["wh3_dlc27_sla_inf_devotees_of_slaanesh_crossbows"] = "shooter",
    ["wh3_dlc27_sla_pleasureseekers"] = "cavalry",
    ["wh3_dlc29_chs_flayerkin"] = "inf_medium",
    ["wh3_dlc29_skv_cauldron_of_a_thousand_poxes"] = "war_machine",
    ["wh3_dlc29_vmp_lahmian_handmaidens_death"] = "inf_medium",
    ["wh3_dlc29_vmp_lahmian_handmaidens_shadow"] = "inf_short",
    ["wh3_dlc29_vmp_spirit_host"] = "inf_short",
    ["wh3_ksl_bow_axe_infantry"] = "hybrid",
    ["wh3_ksl_bow_dual_swords_infantry"] = "hybrid",
    ["wh3_ksl_bow_glaive_infantry"] = "hybrid",
    ["wh3_ksl_pistol_axe_infantry"] = "other",
    ["wh3_ksl_pistol_great_weapon_infantry"] = "other",
    ["wh3_ksl_streltsi"] = "hybrid",
    ["wh3_main_ksl_sled_rifle"] = "missile_chariot",
    ["wh3_main_sla_exalted_seeker_chariot"] = "chariot",
    ["wh3_main_sla_seeker_chariot"] = "chariot",
    ["wh3_main_sla_steed_daemonette"] = "cavalry",
    ["wh3_main_sla_steed_spear"] = "cavalry",
    ["wh3_main_sla_steed_whip"] = "cavalry",
    ["wh3_main_tze_burning_chariot"] = "missile_chariot",
    ["wh3_main_tze_horror"] = "shooter",
    ["wh3_main_tze_horror_melee"] = "inf_medium",
    ["wh3_nur_nurglings"] = "other",
    ["wh3_nur_plaguebearers"] = "inf_medium",
    ["wh3_nur_plaguebearers_deaths_head"] = "other",
    ["wh3_ogr_gnoblar_throwing_knives"] = "shooter",
    ["wh3_ogr_monstrous"] = "inf_medium",
    ["wh3_ogr_monstrous_cannon"] = "shooter",
    ["wh3_ogr_monstrous_cavalry"] = "cavalry",
    ["wh3_ogr_monstrous_cavalry_great_weapons"] = "cavalry",
    ["wh3_ogr_monstrous_dual_weapons"] = "inf_medium",
    ["wh3_ogr_monstrous_great_weapons"] = "inf_medium",
    ["wh3_ogr_monstrous_ironfist"] = "inf_medium",
    ["wh3_ogr_monstrous_pistol"] = "shooter",
    ["wh3_sla_daemonettes"] = "inf_short",
    ["wh_dlc03_bst_centigor"] = "cavalry",
    ["wh_dlc03_bst_centigor_great_weapon"] = "cavalry",
    ["wh_dlc03_bst_centigor_missile"] = "missile_cavalry",
    ["wh_dlc04_flagellant"] = "inf_medium",
    ["wh_dlc05_wef_dryad"] = "other",
    ["wh_dlc05_wef_hawk_riders"] = "missile_cavalry",
    ["wh_dlc05_wef_sisters_thorn"] = "missile_cavalry",
    ["wh_dlc05_wef_wild_riders"] = "cavalry",
    ["wh_dlc06_dwf_bolt_thrower"] = "artillery",
    ["wh_dlc06_grn_nasty_skulker"] = "inf_short",
    ["wh_dlc06_grn_squig_cavalry"] = "cavalry",
    ["wh_dlc07_brt_grail_relique"] = "other",
}

local function classify_fine_group(cat_key, cat_name)
    local key = tostring(cat_key or "")
    local rec = NATIVE_UNIT_GROUPS[key]
    if rec and rec.group and rec.group ~= "" then
        return rec.group
    end
    local g = NATIVE_CATEGORY_GROUPS[key]
    if g then
        return g
    end
    -- 未出现在预定义分组表里的类型（含 Mod 新增 key）统一归入「其他」
    return "other"
end
-- END NATIVE GROUPS







local function cco_list_to_array(list_obj)
    if not list_obj then return nil end
    if type(list_obj) == "table" then
        return list_obj
    end
    local out = {}
    local sz = tonumber(ccall(list_obj, "Size"))
    if not sz then sz = tonumber(ccall(list_obj, "Size()")) end
    if not sz or sz <= 0 then return out end
    for i = 0, sz - 1 do
        local item = ccall(list_obj, "At(" .. tostring(i) .. ")")
        if item then out[#out + 1] = item end
    end
    return out
end

-- 优先从 CcoCampaignFaction / PlayersFaction 直接取现成 CcoCultureRecord 对象（原版 spell_browser 实证），
-- 避免 cco("CcoCultureRecord", key) 不支持按字符串构造而静默回退到慢路径
local function get_player_culture_cco(culture_key)
    if not cco then return nil, "no_cco_global" end
    local faction = safe(function() return cm:get_local_faction(true) end)
    if not faction or faction:is_null_interface() then
        faction = find_local_faction()
    end
    local notes = {}
    if faction and not faction:is_null_interface() then
        local cqi = tonumber(safe(function() return faction:command_queue_index() end))
        if cqi and cqi > 0 then
            local fac_cco = safe(function() return cco("CcoCampaignFaction", tostring(cqi)) end)
            if fac_cco then
                local cult = ccall(fac_cco, "CultureContext")
                if cult then return cult, "fac.CultureContext" end
                cult = ccall(fac_cco, "SubcultureContext.Culture")
                if cult then return cult, "fac.SubcultureContext.Culture" end
                local sub = ccall(fac_cco, "SubcultureContext")
                if sub then
                    cult = ccall(sub, "Culture")
                    if cult then return cult, "fac.SubcultureContext().Culture" end
                end
                notes[#notes + 1] = "fac_cco=ok,paths=nil"
            else
                notes[#notes + 1] = "fac_cco=nil"
            end
        else
            notes[#notes + 1] = "faction_cqi=nil"
        end
    else
        notes[#notes + 1] = "local_faction=nil"
    end
    local root = safe(function() return cco("CcoCampaignRoot", "") end)
    if root then
        local cult = ccall(root, "PlayersFaction.SubcultureContext.Culture")
        if cult then return cult, "root.PlayersFaction.SubcultureContext.Culture" end
        notes[#notes + 1] = "root_path=nil"
    else
        notes[#notes + 1] = "root=nil"
    end
    if culture_key and culture_key ~= "" then
        local cult = safe(function() return cco("CcoCultureRecord", tostring(culture_key)) end)
        if cult then return cult, "cco.CcoCultureRecord" end
        notes[#notes + 1] = "record_cco=nil"
    end
    return nil, table.concat(notes, ",")
end

-- 诊断用：简要描述 CCO 返回值（表结构/键类型/样例/标量值），仅进入 perf 日志
local function val_brief(v)
    if v == nil then return "nil" end
    local t = type(v)
    if t == "table" then
        local ok_len, len = pcall(function() return #v end)
        local cnt = 0
        local sample = {}
        for k, val in pairs(v) do
            cnt = cnt + 1
            if #sample < 3 then
                local vs = (type(val) == "string" or type(val) == "number") and ("=" .. tostring(val)) or ""
                sample[#sample + 1] = tostring(k) .. ":" .. type(val) .. vs
            end
        end
        return "table(#=" .. tostring(ok_len and len or "?") .. ",pairs=" .. tostring(cnt)
            .. ",sample={" .. table.concat(sample, "|") .. "})"
    elseif t == "string" then
        return "str=" .. v
    elseif t == "number" or t == "boolean" then
        return tostring(v)
    end
    return t
end

-- 极速路径：CcoCultureRecord.UnitList 直接返回 Lua 表（CcoUnitsCustomBattlePermissionRecord 列表），
-- 逐条通过记录对象 Call("UnitContext.Key") 取兵种 key；记录级 Call 开销远低于逐条重算 GroupedUnitList
local function collect_culture_keys_fast(culture_key)
    if not cco or not culture_key or culture_key == "" then return nil, nil, "no_cco_or_key" end
    local culture_cco, how = get_player_culture_cco(culture_key)
    if not culture_cco then return nil, nil, "culture_cco=nil(" .. tostring(how) .. ")" end
    local raw = ccall(culture_cco, "UnitList")
    if type(raw) ~= "table" then
        return nil, nil, "via=" .. tostring(how) .. "; unit_list=" .. val_brief(raw)
    end
    local keys = {}
    local total = 0
    local missing = 0
    local first_key = nil
    local len = #raw
    for i = 1, len do
        local perm = raw[i]
        local k = ccall(perm, "UnitContext.Key")
        if k == nil or k == "" then
            k = ccall(perm, "UnitContext.UnitRecordContext.Key")
        end
        if k ~= nil and tostring(k) ~= "" then
            local ks = tostring(k)
            if not keys[ks] then
                keys[ks] = true
                total = total + 1
            end
            if first_key == nil then first_key = ks end
        else
            missing = missing + 1
        end
    end
    local summary = string.format("via=%s; unit_list_len=%d keys=%d missing=%d first=%s",
        tostring(how), len, total, missing, tostring(first_key))
    if total > 0 and missing == 0 then
        return keys, "fast_unit_list", summary
    end
    return nil, nil, summary
end

local function build_catalog()
    if catalog.ready then return true end
    if not (cm and cm:is_game_running()) then return false end

    local t0 = perf_now()
    local t_key = perf_now()
    local culture_key = get_player_culture_key()
    perf_log("catalog.player_culture", perf_ms(t_key), "culture=" .. tostring(culture_key))
    log(string.format("build_catalog start culture=%s", tostring(culture_key)))
    if not culture_key then
        log("build_catalog: no player culture key")
        return false
    end

    local t_fast = perf_now()
    local fast_keys, fast_source, fast_diag = collect_culture_keys_fast(culture_key)
    local fast_key_count = 0
    if fast_keys then
        for _ in pairs(fast_keys) do fast_key_count = fast_key_count + 1 end
    end
    perf_log("catalog.scan_fast", perf_ms(t_fast),
        "source=" .. tostring(fast_source) .. " keys=" .. tostring(fast_key_count)
        .. " diag=" .. tostring(fast_diag))
    local allowed = nil
    local list, source = nil, nil
    if fast_keys and fast_key_count > 0 then
        allowed = fast_keys
        local t_records = perf_now()
        list, source = get_all_main_unit_records()
        perf_log("catalog.main_records", perf_ms(t_records),
            "source=" .. tostring(source) .. " size=" .. tostring(list and #list or 0))
        log(string.format("main unit records source=%s size=%s", tostring(source), tostring(list and #list or 0)))
        log(string.format("build_catalog fast CCO keys=%d", fast_key_count))
        if not list then
            log("build_catalog: no main unit record list")
            return false
        end
    else
        local culture_logs, culture_expr
        local t_allowed = perf_now()
        allowed, culture_logs, culture_expr = get_culture_unit_keys(culture_key)
        for _, line in ipairs(culture_logs) do log(line) end
        local allowed_count = 0
        for _ in pairs(allowed) do allowed_count = allowed_count + 1 end
        perf_log("catalog.culture_whitelist", perf_ms(t_allowed),
            "expr=" .. tostring(culture_expr) .. " units=" .. tostring(allowed_count))
        log(string.format("culture roster expr=%s units=%d", tostring(culture_expr), allowed_count))
        if allowed_count == 0 then
            log("build_catalog: culture roster is empty")
            return false
        end

        local t_records = perf_now()
        list, source = get_all_main_unit_records()
        perf_log("catalog.main_records", perf_ms(t_records),
            "source=" .. tostring(source) .. " size=" .. tostring(list and #list or 0))
        log(string.format("main unit records source=%s size=%s", tostring(source), tostring(list and #list or 0)))
        if not list then
            log("build_catalog: no main unit record list")
            return false
        end
    end

    local t_loop = perf_now()
    local stats = {
        scanned = 0, kept = 0, skipped_class = 0, skipped_naval = 0,
        skipped_tier = 0, skipped_culture = 0, missing_key = 0, elite = 0,
    }
    catalog.class_cards = {}
    local probe_logged = 0
    for i = 1, #list do
        local item = list[i]
        local rec = item
        local key = as_string(ccall(rec, "Key"), nil)
        local group_parent = nil
        stats.scanned = stats.scanned + 1
        if not key or key == "" then
            stats.missing_key = stats.missing_key + 1
        elseif allowed and not allowed[key] then
            -- 按文化白名单过滤（快速路径 / 回退路径都产出 allowed），直接跳过 95%+ 无关记录
            stats.skipped_culture = stats.skipped_culture + 1
        elseif ccall(rec, "IsNaval") == true then
            stats.skipped_naval = stats.skipped_naval + 1
        else
            local is_elite = has_ror_token(key) or ccall(rec, "IsRenown") == true
            local tier = tonumber(ccall(rec, "Tier")) or 0
            if tier < 1 or tier > 5 then
                stats.skipped_tier = stats.skipped_tier + 1
            else
                local parent = (group_parent and group_parent ~= "") and group_parent or ccall(rec, "UiUnitGroupContext.ParentGroup.Key")
                if parent == nil or parent == "" then
                    local ug = ccall(rec, "UiUnitGroupContext")
                    local pg = ug and ccall(ug, "ParentGroup")
                    parent = pg and ccall(pg, "Key")
                end
                parent = as_string(parent, "")
                local class = PARENT_REMAP[parent] or parent
                if not CLASS_DEFS[class] then
                    stats.skipped_class = stats.skipped_class + 1
                else
                    local cost_raw = ccall(rec, "BaseCost")
                    if cost_raw == nil then cost_raw = ccall(rec, "RecruitmentCost") end
                    if cost_raw == nil then cost_raw = ccall(rec, "Cost") end
                    local cost = tonumber(cost_raw) or 0
                    local name = as_string(ccall(rec, "Name"), key)
                    local cat_key = as_string(ccall(rec, "UiUnitGroupContext.Key"), nil)
                    if cat_key == nil or cat_key == "" then
                        local ug = ccall(rec, "UiUnitGroupContext")
                        cat_key = ug and as_string(ccall(ug, "Key"), nil) or nil
                    end
                    if cat_key == nil or cat_key == "" then
                        cat_key = as_string(ctx_value("CcoMainUnitRecord", key, "ClassName"), nil)
                    end
                    local cat_name = as_string(ccall(rec, "CategoryName"), nil)
                    if cat_name == nil or cat_name == "" then
                        cat_name = as_string(ctx_value("CcoMainUnitRecord", key, "CategoryName"), nil)
                    end
                    cat_key = cat_key or ""
                    cat_name = cat_name or cat_key
                    local fine_group = classify_fine_group(cat_key, cat_name)
                    if class == "monsters" then
                        fine_group = (parent == "missile_monster_beasts") and "missile_monster_beasts" or "monster_beasts"
                    end
                    local icon = as_string(ccall(rec, "IconPath"), nil)
                    if icon == nil or icon == "" then
                        icon = "ui/units/icons/" .. key .. ".png"
                    end
                    if probe_logged < 3 then
                        probe_logged = probe_logged + 1
                        log(string.format("  kept[%d] key=%s tier=%s cost=%s parent=%s catKey=%s catName=%s icon=%s",
                            probe_logged, tostring(key), tostring(tier), tostring(cost),
                            tostring(parent), tostring(cat_key), tostring(cat_name), tostring(icon)))
                    end
                    local entry = {
                        key = key, name = name, tier = tier, cost = cost, class = class, icon = icon,
                        cat_key = cat_key, cat_name = cat_name, fine_group = fine_group,
                        is_elite = is_elite,
                    }
                    catalog.units[key] = entry
                    local by_class = catalog.groups[class]
                    if not by_class then by_class = {}; catalog.groups[class] = by_class end
                    local grp = by_class[tier]
                    if not grp then grp = { units = {}, avg_cost = 0 }; by_class[tier] = grp end
                    table.insert(grp.units, entry)
                    stats.kept = stats.kept + 1
                    if is_elite then stats.elite = stats.elite + 1 end
                end
            end
        end
    end
    perf_log("catalog.filter_loop", perf_ms(t_loop),
        string.format("scanned=%d kept=%d", stats.scanned, stats.kept))
    -- 计算各组均价
    local t_avg = perf_now()
    for cls, by_tier in pairs(catalog.groups) do
        for tier, grp in pairs(by_tier) do
            local sum = 0
            for _, u in ipairs(grp.units) do sum = sum + (u.cost or 0) end
            grp.avg_cost = (#grp.units > 0) and (sum / #grp.units) or 0
        end
    end
    perf_log("catalog.avg_cost", perf_ms(t_avg))
    catalog.ready = stats.kept > 0
    catalog.total_scanned = stats.scanned
    local t1 = perf_now()
    log(string.format(
        "build_catalog done %.2fs culture=%s source=%s scanned=%d kept=%d culture_skip=%d missing_key=%d class_skip=%d naval=%d elite=%d tier=%d ready=%s",
        (t1 - t0), tostring(culture_key), tostring(source), stats.scanned, stats.kept, stats.skipped_culture,
        stats.missing_key, stats.skipped_class, stats.skipped_naval, stats.elite,
        stats.skipped_tier, tostring(catalog.ready)))
    perf_log("catalog.done", perf_ms(t0),
        "culture=" .. tostring(culture_key) .. " source=" .. tostring(source)
        .. " scanned=" .. tostring(stats.scanned) .. " kept=" .. tostring(stats.kept)
        .. " ready=" .. tostring(catalog.ready))
    for _, cls in ipairs(CLASS_ORDER) do
        local by_tier = catalog.groups[cls] or {}
        local parts = {}
        for tier = 1, 5 do
            local g = by_tier[tier]
            if g then
                table.insert(parts, string.format("T%d:n=%d/avg%.0f", tier, #g.units, g.avg_cost))
            end
        end
        log("  " .. cls .. " -> " .. table.concat(parts, " "))
    end
    if stats.kept > 0 then
        local sample = {}
        for k, _ in pairs(catalog.units) do
            table.insert(sample, k)
            if #sample >= 3 then break end
        end
        log("  sample units: " .. table.concat(sample, ", "))
    end
    return catalog.ready
end

local function ensure_catalog()
    if catalog.ready then return true end
    return build_catalog()
end

-- ---------------------------------------------------------------------------
-- 兵牌选择读取
-- ---------------------------------------------------------------------------
local function find_units_container()
    return find_uicomponent(core:get_ui_root(), "units_panel", "main_units_panel", "units")
end

local function is_unit_card_id(id)
    if type(id) ~= "string" then return false end
    return id:sub(1, 8) == "LandUnit" or id:sub(1, 9) == "AgentUnit"
end

local function collect_cards_recursive(uic, depth, out)
    if not uic or depth > 12 then return end
    local id = uic:Id() or ""
    if is_unit_card_id(id) then
        table.insert(out, uic)
        return
    end
    local count = uic:ChildCount() or 0
    for i = 0, count - 1 do
        local child = UIComponent(uic:Find(i))
        if child then
            collect_cards_recursive(child, depth + 1, out)
        end
    end
end

local function is_card_selected(card)
    local state = card:CurrentState() or ""
    return state:match("selected") ~= nil
end

local function get_character_military_force(character)
    if not character or character:is_null_interface() then return nil end
    if character:has_military_force() then
        local mf = character:military_force()
        if mf and not mf:is_null_interface() then return mf end
    end
    if character.is_embedded_in_military_force and character:is_embedded_in_military_force() then
        local mf = character:embedded_in_military_force()
        if mf and not mf:is_null_interface() then return mf end
    end
    return nil
end

local function find_unit_in_force(military_force, cqi)
    if not military_force or military_force:is_null_interface() then return nil end
    local ul = safe(function() return military_force:unit_list() end)
    if not ul then return nil end
    for i = 0, ul:num_items() - 1 do
        local u = ul:item_at(i)
        if u and not u:is_null_interface() and u:command_queue_index() == cqi then
            return u
        end
    end
    return nil
end

local function get_selected_char_force()
    local cqi = tonumber(safe(function() return common.get_context_value("SelectedOrContainedCharacter.CQI") end))
    if not cqi or cqi <= 0 then return nil, nil end
    local character = safe(function() return cm:get_character_by_cqi(cqi) end)
    if not character or character:is_null_interface() then return nil, nil end
    local mf = get_character_military_force(character)
    return character, mf
end

-- 返回选中兵牌信息列表（只处理普通兵种；角色/英雄标记 is_character）
local function read_selected_cards()
    local t0 = perf_now()
    local result = {}
    local container = find_units_container() or find_uicomponent(core:get_ui_root(), "units_panel")
    if not container then
        perf_log("read_selected_cards", perf_ms(t0), "no_container")
        return result
    end
    local cards = {}
    collect_cards_recursive(container, 0, cards)
    local _, mf = get_selected_char_force()
    local faction, faction_key = find_local_faction()
    local selected_count = 0
    for _, card in ipairs(cards) do
        if is_card_selected(card) then
            selected_count = selected_count + 1
            local ok_id, cqi_str = pcall(function() return card:GetContextObjectId("CcoCampaignUnit") end)
            local cqi = ok_id and (tonumber(cqi_str) or 0) or 0
            if cqi > 0 then
                local unit_cco = safe(function() return cco("CcoCampaignUnit", tostring(cqi)) end)
                local rec = unit_cco and safe(function() return unit_cco:Call("UnitRecordContext") end)
                local key = rec and safe(function() return rec:Call("Key") end) or nil
                local name = rec and safe(function() return rec:Call("Name") end) or tostring(cqi)
                local char_cqi = 0
                local ch_ctx = unit_cco and safe(function() return unit_cco:Call("CharacterContext") end)
                if ch_ctx then
                    char_cqi = tonumber(safe(function() return ch_ctx:Call("CQI") end)) or 0
                end
                local unit = find_unit_in_force(mf, cqi)
                local rank = 0
                if unit then
                    rank = tonumber(safe(function() return unit:experience_level() end)) or 0
                elseif unit_cco then
                    rank = tonumber(safe(function() return unit_cco:Call("ExperienceLevel") end)) or 0
                end
                table.insert(result, {
                    cqi = cqi,
                    key = key and tostring(key) or "",
                    name = tostring(name),
                    rank = rank,
                    is_character = char_cqi > 0,
                    unit = unit,
                    force_cqi = mf and safe(function() return mf:command_queue_index() end) or 0,
                    faction_key = faction_key,
                })
            end
        end
    end
    perf_log("read_selected_cards", perf_ms(t0),
        "cards=" .. tostring(#cards) .. " selected_cards=" .. tostring(selected_count) .. " result=" .. tostring(#result))
    return result
end

-- ---------------------------------------------------------------------------
-- 费用与升级规则
-- ---------------------------------------------------------------------------
local function calc_cost(source_cost, target_cost, source_tier)
    local raw = (target_cost - source_cost) * 0.1 * (6 + (10 - source_tier))
    if raw <= 0 then return 0 end
    return math.floor(raw + 0.5)
end

local function build_options(source)
    local t0 = perf_now()
    local opts = {}
    local entry = catalog.units[source.key]
    if not entry then
        perf_log("build_options", perf_ms(t0), "not_in_catalog key=" .. tostring(source.key))
        return opts, "not_in_catalog", nil
    end
    local ignore_groups = panel_state.ignore_groups == true
    local by_tier = catalog.groups[entry.class] or {}
    for diff = 0, 2 do
        local tgt_tier = entry.tier + diff
        local tgt_grp = by_tier[tgt_tier]
        if tgt_grp and #tgt_grp.units > 0 then
            local rule = TIER_STEP[diff]
            for _, tu in ipairs(tgt_grp.units) do
                if tu.key ~= source.key and not is_entry_hidden(tu)
                    and (ignore_groups or tu.fine_group == entry.fine_group) then
                    local cost = calc_cost(entry.cost or 0, tu.cost or 0, entry.tier)
                    opts[#opts + 1] = {
                        target = tu,
                        diff = diff,
                        target_tier = tgt_tier,
                        required_rank = rule.required_rank,
                        subtracted_rank = rule.subtracted_rank,
                        cost = cost,
                    }
                end
            end
        end
    end
    table.sort(opts, function(a, b)
        if a.diff ~= b.diff then return a.diff < b.diff end
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.target.key < b.target.key
    end)
    for i, o in ipairs(opts) do
        o.index = i
    end
    perf_log("build_options", perf_ms(t0),
        "key=" .. tostring(source.key) .. " options=" .. tostring(#opts) .. " ignore_groups=" .. tostring(ignore_groups))
    return opts, nil, entry
end

-- ---------------------------------------------------------------------------
-- 面板 UI
-- ---------------------------------------------------------------------------
local function create_label(parent, id, state, x, y, w, h, text)
    local lbl = UIComponent(parent:CreateComponent(id, LABEL_TEMPLATE))
    if not lbl then return nil end
    pcall(function() lbl:SetState(state or "left") end)
    set_fixed_size(lbl, w, h)
    pcall(function() lbl:SetDockingPoint(1); lbl:SetDockOffset(x, y) end)
    pcall(function() lbl:SetStateText(text or "") end)
    return lbl
end

local function create_image(parent, id, x, y, w, h, path, state)
    local img = UIComponent(parent:CreateComponent(id, PANEL_TEMPLATE))
    if not img then return nil end
    pcall(function() img:SetState(state or "icon") end)
    set_fixed_size(img, w, h)
    pcall(function()
        img:SetDockingPoint(1) -- Top Left
        img:SetDockOffset(x, y)
    end)
    if path then pcall(function() img:SetImagePath(path, 0) end) end
    return img
end

local function reset_ui_cache()
    ui_cache.built = false
    ui_cache.mode_sig = nil
    ui_cache.active_class = nil
    ui_cache.layers = {}
    ui_cache.left_ids = {}
end

local function set_layer_visible(layer, vis)
    if not layer then return end
    for _, uic in ipairs(layer.uics or {}) do
        pcall(function() uic:SetVisible(vis) end)
    end
    if layer.hint_uic then
        pcall(function() layer.hint_uic:SetVisible(vis) end)
    end
end

local function destroy_all_tree_layers(dlg, tree_parent)
    for _, layer in pairs(ui_cache.layers) do
        for _, tid in ipairs(layer.ids or {}) do
            destroy_by_id(tree_parent, tid)
        end
        if layer.hint_id then
            destroy_by_id(dlg, layer.hint_id)
        end
    end
    ui_cache.layers = {}
    ui_cache.active_class = nil
end

local function close_panel()
    local t0 = perf_now()
    local root = core:get_ui_root()
    local dlg = root and find_uicomponent(root, PANEL_ID)
    if dlg then
        -- 隐藏面板与滚动容器，复用 UI 树同时避免隐藏态拦截滚轮
        local ts = find_uicomponent(dlg, "wstd_tree_scroll")
        if ts then pcall(function() ts:SetVisible(false) end) end
        pcall(function() dlg:SetVisible(false) end)
    else
        reset_ui_cache()
    end
    panel_state.open = false
    panel_state.source = nil
    panel_state.options = {}
    panel_state.active_class = "infantry"
    panel_state.page = 1
    panel_state.selected_key = nil
    panel_state.scroll_x = 0
    panel_state.reset_scroll = true
    panel_state.status = ""
    panel_state.source_err = ""
    perf_log("close_panel", perf_ms(t0), "dlg=" .. tostring(dlg ~= nil))
end

local function refresh_panel_status(msg)
    panel_state.status = msg or ""
    local root = core:get_ui_root()
    local dlg = root and find_uicomponent(root, PANEL_ID)
    if not dlg then return end
    local lbl = find_uicomponent(dlg, STATUS_ID)
    if lbl then pcall(function() lbl:SetStateText(panel_state.status) end) end
end

local function get_class_cards(cls)
    local show_elite = panel_state.show_elite == true
    local show_monster = panel_state.show_monster == true
    local cache_key = cls .. "|" .. (show_elite and "1" or "0") .. (show_monster and "1" or "0")
    if catalog.class_cards[cache_key] then
        return catalog.class_cards[cache_key]
    end
    local list = {}
    local by_tier = catalog.groups[cls] or {}
    for tier = 1, 5 do
        local grp = by_tier[tier]
        if grp then
            for _, u in ipairs(grp.units) do
                if not is_entry_hidden(u) then
                    list[#list + 1] = u
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if (a.cost or 0) ~= (b.cost or 0) then return (a.cost or 0) < (b.cost or 0) end
        return a.key < b.key
    end)
    catalog.class_cards[cache_key] = list
    return list
end

local function find_option_index_by_key(key)
    for i, o in ipairs(panel_state.options) do
        if o.target.key == key then return i end
    end
    return nil
end

local function page_of_unit_in_class(cls, key)
    local cards = get_class_cards(cls)
    for i, item in ipairs(cards) do
        if item.key == key then
            return math.max(1, math.ceil(i / PAGE_SIZE))
        end
    end
    return 1
end

local GROUP_LABELS = {
    inf_long = { zh = "长兵器", en = "Long Weapons" },
    inf_medium = { zh = "中等兵器", en = "Medium Weapons" },
    inf_short = { zh = "短兵器", en = "Short Weapons" },
    other = { zh = "其他", en = "Other" },
    shooter = { zh = "普通射手", en = "Missile Infantry" },
    hybrid = { zh = "混合武器", en = "Hybrid Weapons" },
    cavalry = { zh = "骑兵", en = "Cavalry" },
    chariot = { zh = "战车", en = "Chariots" },
    missile_cavalry = { zh = "骑射", en = "Missile Cavalry" },
    missile_chariot = { zh = "远程战车", en = "Missile Chariots" },
    artillery = { zh = "炮兵", en = "Artillery" },
    war_machine = { zh = "战争机器", en = "War Machines" },
    monster_beasts = { zh = "怪兽", en = "Monsters" },
    missile_monster_beasts = { zh = "远程怪兽", en = "Missile Monsters" },
}
local GROUP_ORDER = {
    infantry = { "inf_long", "inf_medium", "inf_short", "other" },
    missile_infantry = { "shooter", "hybrid" },
    cavalry_chariots = { "cavalry", "chariot" },
    missile_cavalry_chariots = { "missile_cavalry", "missile_chariot" },
    artillery_war_machines = { "artillery", "war_machine", "chariot" },
    monsters = { "monster_beasts", "missile_monster_beasts" },
}

local function fine_group_label(g)
    local d = GROUP_LABELS[g]
    if d then return T(d.zh, d.en) end
    local text = tostring(g or "")
    return (text:gsub("^fine:", ""))
end

local function ensure_panel_shell(root)
    local dlg = find_uicomponent(root, PANEL_ID)
    if ui_cache.built and dlg then
        pcall(function() dlg:SetVisible(true) end)
        local ts = find_uicomponent(dlg, "wstd_tree_scroll")
        if ts then pcall(function() ts:SetVisible(true) end) end
        return dlg
    end

    local t_build = perf_now()
    destroy_by_id(root, PANEL_ID)
    reset_ui_cache()

    local dlg_w, dlg_h = 1500, 900
    dlg = UIComponent(root:CreateComponent(PANEL_ID, PANEL_TEMPLATE))
    if not dlg then
        perf_log("panel_shell.build", perf_ms(t_build), "failed")
        return nil
    end
    pcall(function() dlg:SetState("default") end)
    set_fixed_size(dlg, dlg_w, dlg_h)
    pcall(function()
        dlg:SetDockingPoint(5) -- Center
        dlg:SetDockOffset(0, -30)
    end)

    local static_interactive = {}
    local rule_tip = T(
        "战帮升级标准化规则：\n• 同大类同小分组内可转换\n• 同阶转换：无等级要求，不扣级\n• 跨 1 阶升级：需 6 级，升级后扣 3 级\n• 跨 2 阶升级：需 9 级，升级后扣 5 级\n• 右上角按钮可展开/屏蔽精英与怪兽兵种（默认屏蔽）\n• 悬停任意兵牌查看详情，点击彩色红框兵牌在左侧确认升级",
        "Warband Standardization Rules:\n• Convert within same class & fine group\n• Same tier: no rank required, 0 rank cost\n• +1 tier: requires rank 6 (-3 ranks)\n• +2 tiers: requires rank 9 (-5 ranks)\n• Top-right buttons show/hide elite and monster units (hidden by default)\n• Hover any card for details; click highlighted cards to upgrade on the left"
    )
    local btn_help = UIComponent(dlg:CreateComponent("wstd_btn_help", BTN_ROUND_XS))
    if btn_help then
        set_fixed_size(btn_help, 28, 28)
        pcall(function()
            btn_help:SetImagePath(ICON_HELP, 0)
            btn_help:SetDockingPoint(3) -- Top Right
            btn_help:SetDockOffset(-46, 12)
            btn_help:SetTooltipText(rule_tip, true)
        end)
    end

    local btn_group = UIComponent(dlg:CreateComponent(BTN_GROUP_ID, BTN_ROUND_XS))
    if btn_group then
        set_fixed_size(btn_group, 28, 28)
        pcall(function()
            btn_group:SetDockingPoint(3) -- Top Right
            btn_group:SetDockOffset(-80, 12)
        end)
        table.insert(static_interactive, btn_group)
    end

    local btn_elite = UIComponent(dlg:CreateComponent(BTN_ELITE_ID, BTN_ROUND_XS))
    if btn_elite then
        set_fixed_size(btn_elite, 28, 28)
        pcall(function()
            btn_elite:SetDockingPoint(3) -- Top Right
            btn_elite:SetDockOffset(-114, 12)
        end)
        table.insert(static_interactive, btn_elite)
    end

    local btn_monster = UIComponent(dlg:CreateComponent(BTN_MONSTER_ID, BTN_ROUND_XS))
    if btn_monster then
        set_fixed_size(btn_monster, 28, 28)
        pcall(function()
            btn_monster:SetDockingPoint(3) -- Top Right
            btn_monster:SetDockOffset(-148, 12)
        end)
        table.insert(static_interactive, btn_monster)
    end

    local btn_close = UIComponent(dlg:CreateComponent(BTN_CLOSE_ID, BTN_ROUND_XS))
    if btn_close then
        set_fixed_size(btn_close, 28, 28)
        pcall(function()
            btn_close:SetImagePath(ICON_CLOSE, 0)
            btn_close:SetDockingPoint(3) -- Top Right
            btn_close:SetDockOffset(-12, 12)
        end)
        table.insert(static_interactive, btn_close)
    end

    -- 右侧：6 个圆形大类按钮（常驻外壳，切换时仅更新 SetState；怪兽大类随怪兽开关显隐）
    for i, cls in ipairs(CLASS_ORDER) do
        local def = CLASS_DEFS[cls]
        local tab = UIComponent(dlg:CreateComponent(TAB_PREFIX .. cls, PANEL_TEMPLATE))
        if tab then
            set_fixed_size(tab, 72, 72)
            pcall(function()
                tab:SetDockingPoint(1)
                tab:SetDockOffset(1412, 66 + (i - 1) * 82)
                tab:SetTooltipText(T(def.zh, def.en), true)
                if cls == "monsters" then
                    tab:SetVisible(panel_state.show_monster == true)
                end
            end)
            local tab_icon = CLASS_ICONS[cls]
            if tab_icon then
                create_image(tab, "wstd_tab_ic_" .. cls, 15, 15, 42, 42, tab_icon)
            end
            table.insert(static_interactive, tab)
        end
    end

    -- 主区滚动容器（常驻外壳）
    local tree_x, tree_top = ui_cache.tree_x, ui_cache.tree_top
    local tree_w, tree_h = ui_cache.tree_w, ui_cache.tree_h
    local tree_scroll = UIComponent(dlg:CreateComponent("wstd_tree_scroll", "ui/campaign ui/warband_std_tree_scroll.twui.xml"))
    if tree_scroll then
        set_fixed_size(tree_scroll, tree_w, tree_h + 34)
        pcall(function()
            tree_scroll:SetDockingPoint(1)
            tree_scroll:SetDockOffset(tree_x, tree_top)
        end)
        local tree_clip_widget = find_uicomponent(tree_scroll, "list_clip")
        if tree_clip_widget then
            set_fixed_size(tree_clip_widget, tree_w, tree_h)
        end
    end

    create_label(dlg, STATUS_ID, "muted", 34, 878, dlg_w - 68, 20, "")

    pcall(function() dlg:PropagatePriority(150) end)
    for _, b in ipairs(static_interactive) do
        pcall(function() b:PropagatePriority(160) end)
    end

    ui_cache.built = true
    perf_log("panel_shell.build", perf_ms(t_build), "ok")
    return dlg
end

local function compute_card_visual_state(item_key, source_key, has_source, same_class, selected_key, opt_by_key, src_rank)
    local is_source = (source_key == item_key)
    local opt = (not is_source and has_source and same_class) and opt_by_key[item_key] or nil
    local selected = (not is_source) and (selected_key == item_key)
    local locked = false
    if not is_source and has_source then
        if not same_class then
            locked = true
        elseif opt then
            locked = (src_rank or 0) < (opt.required_rank or 0)
        else
            locked = true
        end
    end
    local state = is_source and "source"
        or (selected and "card_sel" or (locked and "card_locked" or "card"))
    local icon_state = locked and "icon_gray" or "icon"
    return state, icon_state
end

local function apply_tree_scroll_pos(tree_scroll, tree_list_box, scroll_x)
    if not tree_scroll then return end
    local sx = math.max(0, tonumber(scroll_x) or 0)
    local hs = find_uicomponent(tree_scroll, "hslider")
    if hs then pcall(function() hs:SetProperty("Value", sx) end) end
    if not tree_list_box then return end
    local clip = find_uicomponent(tree_scroll, "list_clip")
    if not clip then return end
    local ok_p, cx, cy = pcall(function() return clip:Position() end)
    if ok_p and cx and cy then
        pcall(function() tree_list_box:MoveTo(cx - sx, cy) end)
    end
end

local function render_panel()
    local root = core:get_ui_root()
    if not panel_state.open then
        local existing = root and find_uicomponent(root, PANEL_ID)
        if existing then pcall(function() existing:SetVisible(false) end) end
        return
    end

    local reset_scroll = panel_state.reset_scroll == true
    panel_state.reset_scroll = false
    panel_state.render_id = (panel_state.render_id or 0) + 1
    local t_render = perf_now()

    local t_shell = perf_now()
    local dlg = ensure_panel_shell(root)
    if not dlg then
        perf_log("render.shell", perf_ms(t_shell), "failed")
        panel_state.open = false
        return
    end
    perf_log("render.shell", perf_ms(t_shell), "built=" .. tostring(ui_cache.built))

    local ignore_groups = panel_state.ignore_groups == true
    local show_elite = panel_state.show_elite == true
    local show_monster = panel_state.show_monster == true
    local src = panel_state.source
    local entry = src and catalog.units[src.key] or nil
    local source_valid = (src ~= nil and entry ~= nil and not is_entry_hidden(entry))
    local source_count = (src and src.units and #src.units) or 1
    local active_class = panel_state.active_class or "infantry"
    if not CLASS_DEFS[active_class] or (active_class == "monsters" and not show_monster) then
        active_class = "infantry"
        panel_state.active_class = active_class
    end

    -- 刷新外壳动态状态（分组开关、大类高亮、底部状态栏）
    local btn_group = find_uicomponent(dlg, BTN_GROUP_ID)
    if btn_group then
        pcall(function()
            btn_group:SetImagePath(ignore_groups and ICON_GROUP_OFF or ICON_GROUP_ON, 0)
            btn_group:SetTooltipText(ignore_groups and T(
                "当前：不区分小组（点击恢复区分小组）",
                "Current: groups ignored (click to separate groups)") or T(
                "当前：区分小组（点击后不再区分小组，同大类内可任意互转）",
                "Current: groups separated (click to allow any conversion within the class)"), true)
        end)
    end
    local btn_elite = find_uicomponent(dlg, BTN_ELITE_ID)
    if btn_elite then
        pcall(function()
            btn_elite:SetImagePath(show_elite and ICON_ELITE_ON or ICON_ELITE_OFF, 0)
            btn_elite:SetTooltipText(show_elite and T(
                "当前：显示精英（点击屏蔽精英兵种）",
                "Current: elites shown (click to hide elite units)") or T(
                "当前：屏蔽精英（点击展开精英兵种）",
                "Current: elites hidden (click to show elite units)"), true)
        end)
    end
    local btn_monster = find_uicomponent(dlg, BTN_MONSTER_ID)
    if btn_monster then
        pcall(function()
            btn_monster:SetImagePath(show_monster and ICON_MONSTER_ON or ICON_MONSTER_OFF, 0)
            btn_monster:SetTooltipText(show_monster and T(
                "当前：显示怪兽（点击屏蔽怪兽兵种）",
                "Current: monsters shown (click to hide monster units)") or T(
                "当前：屏蔽怪兽（点击展开怪兽兵种）",
                "Current: monsters hidden (click to show monster units)"), true)
        end)
    end
    for _, cls in ipairs(CLASS_ORDER) do
        local tab = find_uicomponent(dlg, TAB_PREFIX .. cls)
        if tab then
            local tab_vis = (cls ~= "monsters") or show_monster
            pcall(function()
                tab:SetVisible(tab_vis)
                tab:SetState(cls == active_class and "tab_sel" or "tab")
            end)
        end
    end
    local status_lbl = find_uicomponent(dlg, STATUS_ID)
    if status_lbl then
        pcall(function() status_lbl:SetStateText(panel_state.status or "") end)
    end

    local opt_by_key = {}
    for _, o in ipairs(panel_state.options or {}) do
        if o.target and o.target.key then
            opt_by_key[o.target.key] = o
        end
    end

    -- 左侧区：控件很少，每次轻量清空并重建，确保零残留；动态创建的非按钮控件统一设 priority=150 避免被底板遮挡
    for _, lid in ipairs(ui_cache.left_ids) do
        destroy_by_id(dlg, lid)
    end
    ui_cache.left_ids = {}
    local function track_left(id, uic, prio)
        ui_cache.left_ids[#ui_cache.left_ids + 1] = id
        if uic then
            pcall(function() uic:PropagatePriority(prio or 150) end)
        end
    end

    local t_left = perf_now()
    local faction = find_local_faction()
    local treasury = 0
    if faction and not faction:is_null_interface() then
        treasury = tonumber(safe(function() return faction:treasury() end)) or 0
    end

    local left_x, left_w = 34, 286
    if source_valid then
        local sc_w, sc_h = 82, 148
        local sc = UIComponent(dlg:CreateComponent("wstd_source_card", PANEL_TEMPLATE))
        if sc then
            pcall(function() sc:SetState("source") end)
            set_fixed_size(sc, sc_w, sc_h)
            pcall(function()
                sc:SetDockingPoint(1)
                sc:SetDockOffset(left_x + math.floor((left_w - sc_w) / 2), 84)
            end)
            create_image(sc, "wstd_src_icon", 2, 2, sc_w - 4, sc_h - 4,
                entry.icon or ("ui/units/icons/" .. tostring(src.key) .. ".png"))
            track_left("wstd_source_card", sc, 150)
        end

        local plaque = UIComponent(dlg:CreateComponent("wstd_plaque", PANEL_TEMPLATE))
        if plaque then
            pcall(function() plaque:SetState("plaque") end)
            set_fixed_size(plaque, left_w, 38)
            pcall(function()
                plaque:SetDockingPoint(1)
                plaque:SetDockOffset(left_x, 248)
            end)
            track_left("wstd_plaque", plaque, 150)
        end

        local lbl_src_name = create_label(dlg, "wstd_src_name", "center", left_x + 8, 252, left_w - 16, 30, src.name)
        track_left("wstd_src_name", lbl_src_name, 150)
        local lbl_src_hint = create_label(dlg, "wstd_src_hint", "center", left_x, 294, left_w, 24,
            T("选择一项升级", "Choose an upgrade"))
        track_left("wstd_src_hint", lbl_src_hint, 150)
    end

    local sel_key = panel_state.selected_key
    local sel_item = nil
    if sel_key then
        sel_item = catalog.units[sel_key]
        if not sel_item then panel_state.selected_key = nil end
    end
    local sel_opt = (sel_item and source_valid and entry.class == active_class) and opt_by_key[sel_key] or nil

    if sel_item then
        local box_y, box_h = 338, 232
        local bar = UIComponent(dlg:CreateComponent("wstd_bar", PANEL_TEMPLATE))
        if bar then
            pcall(function() bar:SetState("bar") end)
            set_fixed_size(bar, left_w, box_h)
            pcall(function()
                bar:SetDockingPoint(1)
                bar:SetDockOffset(left_x, box_y)
            end)
            track_left("wstd_bar", bar, 150)
        end
        local sel_icon = create_image(dlg, "wstd_sel_icon", left_x + 14, box_y + 14, 46, 86,
            sel_item.icon or ("ui/units/icons/" .. tostring(sel_item.key) .. ".png"))
        track_left("wstd_sel_icon", sel_icon, 150)
        local sel_l1 = create_label(dlg, "wstd_sel_l1", "left", left_x + 70, box_y + 18, left_w - 82, 26, sel_item.name)
        track_left("wstd_sel_l1", sel_l1, 150)
        local sel_sub = create_label(dlg, "wstd_sel_sub", "muted", left_x + 70, box_y + 46, left_w - 82, 22,
            T(string.format("阶级 %d ｜ %s", sel_item.tier, fine_group_label(sel_item.fine_group)),
              string.format("Tier %d | %s", sel_item.tier, fine_group_label(sel_item.fine_group))))
        track_left("wstd_sel_sub", sel_sub, 150)

        if sel_opt then
            local so = sel_opt
            if so.diff ~= 0 then
                local rank_line = T(string.format("需 %d 级 ｜ 升级后 %d 级",
                    so.required_rank, math.max(0, src.rank - so.subtracted_rank)),
                    string.format("Needs %d | After: %d",
                    so.required_rank, math.max(0, src.rank - so.subtracted_rank)))
                local sel_l2 = create_label(dlg, "wstd_sel_l2", "muted", left_x + 14, box_y + 112, left_w - 28, 22, rank_line)
                track_left("wstd_sel_l2", sel_l2, 150)
            end

            local can_rank = src.rank >= so.required_rank
            local total_cost = (so.cost or 0) * source_count
            local can_gold = treasury >= total_cost
            local cost_state, cost_text
            if not can_rank then
                cost_state = "left_bad"
                cost_text = T(string.format("费用：%d 金币（等级不足）", total_cost),
                    string.format("Cost: %d gold (low rank)", total_cost))
            elseif not can_gold then
                cost_state = "left_bad"
                cost_text = T(string.format("费用：%d 金币（现有 %d）", total_cost, treasury),
                    string.format("Cost: %d gold (have %d)", total_cost, treasury))
            else
                cost_state = "left_cost"
                cost_text = T(string.format("所需金币：%d", total_cost), string.format("Cost: %d gold", total_cost))
            end
            local sel_l3 = create_label(dlg, "wstd_sel_l3", cost_state, left_x + 14, box_y + 138, left_w - 28, 24, cost_text)
            track_left("wstd_sel_l3", sel_l3, 150)

            local btn = UIComponent(dlg:CreateComponent(BTN_UPGRADE_ID, BTN_TEXT))
            if btn then
                set_fixed_size(btn, 152, 38)
                pcall(function()
                    btn:SetDockingPoint(1)
                    btn:SetDockOffset(left_x + math.floor((left_w - 152) / 2), box_y + 178)
                end)
                set_text_btn_label(btn, T("确认升级", "Upgrade"))
                track_left(BTN_UPGRADE_ID, btn, 160)
            end
        elseif source_valid and entry.class ~= active_class then
            local sel_l2 = create_label(dlg, "wstd_sel_l2", "left_bad", left_x + 14, box_y + 118, left_w - 28, 24,
                T("不可跨大类转换", "Cannot convert across classes"))
            track_left("wstd_sel_l2", sel_l2, 150)
        else
            local sel_l2 = create_label(dlg, "wstd_sel_l2", "muted", left_x + 14, box_y + 114, left_w - 28, 22,
                T("当前为浏览模式", "Browsing mode"))
            track_left("wstd_sel_l2", sel_l2, 150)
            local sel_l3 = create_label(dlg, "wstd_sel_l3", "left_cost", left_x + 14, box_y + 140, left_w - 28, 24,
                T(string.format("征募价格：%d 金币", sel_item.cost or 0),
                  string.format("Recruit cost: %d gold", sel_item.cost or 0)))
            track_left("wstd_sel_l3", sel_l3, 150)
        end
    end
    perf_log("render.left", perf_ms(t_left),
        "source=" .. tostring(source_valid) .. " selected=" .. tostring(sel_item ~= nil) .. " left_ids=" .. tostring(#(ui_cache.left_ids or {})))

    -- 主区升级树：按 5 大类独立缓存层（每类懒建一次常驻，跨大类切换 0 次 CreateComponent）；
    -- 仅在切换分组开关（ignore_groups）或目录重建时清空重建各层
    local tree_x, tree_top = ui_cache.tree_x, ui_cache.tree_top
    local tree_w, tree_h = ui_cache.tree_w, ui_cache.tree_h
    local tree_bottom = tree_top + tree_h
    local tree_scroll = find_uicomponent(dlg, "wstd_tree_scroll")
    local tree_list_box = tree_scroll and find_uicomponent(tree_scroll, "list_box") or nil
    local tree_parent = tree_list_box or tree_scroll or dlg
    local tree_local = (tree_list_box ~= nil)

    local source_key = (source_valid and entry.class == active_class) and src.key or nil
    local has_source = source_valid and true or false
    local same_class = source_valid and (entry.class == active_class) or false
    local src_rank = src and src.rank or 0

    local mode_sig = (ignore_groups and "1" or "0") .. (show_elite and "1" or "0")
        .. (show_monster and "1" or "0") .. "|" .. tostring(catalog.total_scanned or 0)
    if ui_cache.mode_sig ~= mode_sig then
        local t_destroy = perf_now()
        destroy_all_tree_layers(dlg, tree_parent)
        perf_log("render.destroy_layers", perf_ms(t_destroy), "mode_sig=" .. tostring(mode_sig))
        ui_cache.mode_sig = mode_sig
    end

    local prev_class = ui_cache.active_class
    local class_changed = (prev_class ~= active_class)
    if class_changed and prev_class and ui_cache.layers[prev_class] then
        set_layer_visible(ui_cache.layers[prev_class], false)
    end
    ui_cache.active_class = active_class

    local function sync_scroll_for_layer(layer, force_layout)
        local overflow_w = layer.overflow_w or 0
        local content_w = layer.content_w or tree_w
        local scroll_x = reset_scroll and 0 or math.max(0, math.min(panel_state.scroll_x or 0, overflow_w))
        panel_state.scroll_x = scroll_x
        if force_layout then
            if tree_list_box then
                pcall(function()
                    tree_list_box:SetCanResizeWidth(true)
                    tree_list_box:Resize(content_w, tree_h)
                    tree_list_box:SetCanResizeWidth(false)
                end)
            end
            if tree_scroll then
                local hs = find_uicomponent(tree_scroll, "hslider")
                if hs then
                    if overflow_w > 0 then
                        pcall(function() hs:SetVisible(true) end)
                        pcall(function() hs:SetProperty("maxValue", overflow_w) end)
                        pcall(function() hs:SetProperty("minValue", 0) end)
                        pcall(function() hs:SetProperty("stepSize", 60) end)
                        pcall(function() hs:SetProperty("Value", scroll_x) end)
                    else
                        pcall(function() hs:SetProperty("maxValue", 0) end)
                        pcall(function() hs:SetProperty("Value", 0) end)
                        pcall(function() hs:SetVisible(false) end)
                    end
                end
                pcall(function()
                    tree_scroll:SetCanResizeWidth(true)
                    tree_scroll:Resize(tree_w - 1, tree_h + 34)
                    tree_scroll:Resize(tree_w, tree_h + 34)
                    tree_scroll:Layout()
                end)
                apply_tree_scroll_pos(tree_scroll, tree_list_box, overflow_w > 0 and scroll_x or 0)
            end
        elseif reset_scroll and tree_scroll then
            apply_tree_scroll_pos(tree_scroll, tree_list_box, 0)
        end
    end

    local t_tree = perf_now()
    local cached_layer = ui_cache.layers[active_class]
    if cached_layer then
        -- 缓存命中（同大类或跨大类切回）：零 CreateComponent，仅显示本层并原地 diff 更新状态
        if class_changed then
            set_layer_visible(cached_layer, true)
        end
        for _, edge in ipairs(cached_layer.edges) do
            local is_src_group = (source_key ~= nil) and (ignore_groups or entry.fine_group == edge.group)
            local active_edge = is_src_group and (edge.t_low >= entry.tier) and (edge.t_high <= entry.tier + 2)
            if edge.active ~= active_edge then
                edge.active = active_edge
                local ltex = active_edge and LINE_BLUE or LINE_GRAY
                local atex = active_edge and ARROW_UP_BLUE or ARROW_UP_GRAY
                for _, seg in ipairs(edge.segs) do
                    if seg.uic then
                        pcall(function() seg.uic:SetImagePath(seg.is_arrow and atex or ltex, 0) end)
                    end
                end
            end
        end
        for key, c in pairs(cached_layer.cards) do
            local state, icon_state = compute_card_visual_state(
                key, source_key, has_source, same_class, panel_state.selected_key, opt_by_key, src_rank)
            if c.state ~= state then
                c.state = state
                if c.uic then pcall(function() c.uic:SetState(state) end) end
            end
            if c.icon_state ~= icon_state then
                c.icon_state = icon_state
                if c.icon_uic then pcall(function() c.icon_uic:SetState(icon_state) end) end
            end
        end
        sync_scroll_for_layer(cached_layer, class_changed)
        perf_log("render.tree_diff", perf_ms(t_tree),
            "class=" .. tostring(active_class) .. " class_changed=" .. tostring(class_changed))
        perf_log("render.total", perf_ms(t_render), "mode=hit class=" .. tostring(active_class))
        return
    end

    -- 首次打开该大类：懒构建本大类缓存层（之后切走再切回 0 次 CreateComponent）
    local t_layout = perf_now()
    local layer = {
        uics = {},
        ids = {},
        hint_id = nil,
        hint_uic = nil,
        cards = {},
        edges = {},
        content_w = tree_w,
        overflow_w = 0,
    }
    ui_cache.layers[active_class] = layer

    local cards = get_class_cards(active_class)
    local by_group = {}
    for _, item in ipairs(cards) do
        local g = ignore_groups and "__all" or (item.fine_group or "other")
        if not by_group[g] then by_group[g] = {} end
        table.insert(by_group[g], item)
    end
    local group_list, seen_g = {}, {}
    for _, g in ipairs(GROUP_ORDER[active_class] or {}) do
        if by_group[g] then
            table.insert(group_list, g)
            seen_g[g] = true
        end
    end
    local extras = {}
    for g, _ in pairs(by_group) do
        if not seen_g[g] then extras[#extras + 1] = g end
    end
    table.sort(extras)
    for _, g in ipairs(extras) do group_list[#group_list + 1] = g end

    local clusters = {}
    for gi, g in ipairs(group_list) do
        local cells = {}
        local g_max = 1
        for _, item in ipairs(by_group[g]) do
            local tier = tonumber(item.tier) or 1
            if tier < 1 then tier = 1 elseif tier > 5 then tier = 5 end
            cells[tier] = cells[tier] or {}
            table.insert(cells[tier], item)
        end
        for tier = 1, 5 do
            local cell = cells[tier]
            if cell then
                table.sort(cell, function(a, b)
                    if (a.cost or 0) ~= (b.cost or 0) then return (a.cost or 0) < (b.cost or 0) end
                    return a.key < b.key
                end)
                if #cell > g_max then g_max = #cell end
            end
        end
        clusters[gi] = { group = g, cells = cells, max_cols = g_max }
    end
    perf_log("render.tree_layout", perf_ms(t_layout),
        "class=" .. tostring(active_class) .. " cards=" .. tostring(#cards) .. " clusters=" .. tostring(#clusters))

    if #cards == 0 then
        local hint_id = "wstd_hint_" .. active_class
        local hint = create_label(dlg, hint_id, "center", tree_x, 420, tree_w, 60,
            T("该大类暂无可展示的兵牌。", "No cards available for this class."))
        if hint then
            pcall(function() hint:PropagatePriority(150) end)
            layer.hint_id = hint_id
            layer.hint_uic = hint
        end
        sync_scroll_for_layer(layer, true)
        perf_log("render.total", perf_ms(t_render), "mode=empty class=" .. tostring(active_class))
        return
    end

    local cluster_gap = 28
    local card_gap = 6
    local card_w = 58
    local row_h = math.floor((tree_bottom - tree_top) / 5)
    local card_h = math.min(row_h - 34, math.floor(card_w * 2.02))
    if card_h < 68 then card_h = 68 end

    local total_draw_w = math.max(0, #clusters - 1) * cluster_gap
    for _, cl in ipairs(clusters) do
        cl.width = cl.max_cols * card_w + math.max(0, cl.max_cols - 1) * card_gap
        total_draw_w = total_draw_w + cl.width
    end
    local overflow_w = math.max(0, total_draw_w - tree_w)
    local content_w = math.max(tree_w, total_draw_w)
    layer.overflow_w = overflow_w
    layer.content_w = content_w

    local cur_x = (overflow_w > 0) and tree_x
        or (tree_x + math.max(0, math.floor((tree_w - total_draw_w) / 2)))
    for _, cl in ipairs(clusters) do
        cl.x = cur_x
        cur_x = cur_x + cl.width + cluster_gap
    end

    local line_seq = 0
    local line_prefix = "wstd_ln_" .. active_class .. "_"
    local function add_tree_image(id, ax, ay, w, h, path, state)
        local lx = tree_local and (ax - tree_x) or ax
        local ly = tree_local and (ay - tree_top) or ay
        local uic = create_image(tree_parent, id, lx, ly, w, h, path, state)
        if uic then
            pcall(function() uic:PropagatePriority(150) end)
            layer.ids[#layer.ids + 1] = id
            layer.uics[#layer.uics + 1] = uic
        end
        return uic
    end

    local function tier_y(tier)
        local row_idx = 5 - tier
        return tree_top + row_idx * row_h + math.floor((row_h - card_h) / 2)
    end

    -- 先画树状连线（记录到 layer.edges 供原地高亮更新）
    local t_edges = perf_now()
    for _, cl in ipairs(clusters) do
        local is_src_group = (source_key ~= nil and (ignore_groups or entry.fine_group == cl.group))
        local present = {}
        local centers = {}
        for tier = 1, 5 do
            local cell = cl.cells[tier]
            if cell and #cell > 0 then
                present[#present + 1] = tier
                local n = #cell
                local cw = n * card_w + (n - 1) * card_gap
                local sx = cl.x + math.floor((cl.width - cw) / 2)
                local arr = {}
                for j = 1, n do
                    arr[j] = sx + (j - 1) * (card_w + card_gap) + math.floor(card_w / 2)
                end
                centers[tier] = arr
            end
        end

        for pi = 1, #present - 1 do
            local t_low = present[pi]
            local t_high = present[pi + 1]
            local c_low = centers[t_low]
            local c_high = centers[t_high]
            local y_low_top = tier_y(t_low)
            local y_high_bot = tier_y(t_high) + card_h
            local mid_y = math.floor((y_low_top + y_high_bot) / 2)

            local active_edge = is_src_group and (t_low >= entry.tier) and (t_high <= entry.tier + 2)
            local ltex = active_edge and LINE_BLUE or LINE_GRAY
            local atex = active_edge and ARROW_UP_BLUE or ARROW_UP_GRAY
            local thick = active_edge and 3 or 2
            local edge_rec = { group = cl.group, t_low = t_low, t_high = t_high, active = active_edge, segs = {} }

            local function draw_edge_seg(x, y, w, h, tex, is_arrow)
                if w <= 0 or h <= 0 then return end
                line_seq = line_seq + 1
                local uic = add_tree_image(line_prefix .. tostring(line_seq), x, y, w, h, tex)
                if uic then
                    edge_rec.segs[#edge_rec.segs + 1] = { uic = uic, is_arrow = is_arrow == true }
                end
            end

            for _, cx in ipairs(c_low) do
                draw_edge_seg(cx - 1, mid_y, thick, math.max(2, y_low_top - mid_y), ltex, false)
            end
            local min_x = math.min(c_low[1], c_high[1])
            local max_x = math.max(c_low[#c_low], c_high[#c_high])
            if max_x > min_x then
                draw_edge_seg(min_x, mid_y, max_x - min_x + thick, thick, ltex, false)
            end
            for _, cx in ipairs(c_high) do
                local stem_h = math.max(2, mid_y - y_high_bot)
                draw_edge_seg(cx - 1, y_high_bot + 6, thick, math.max(1, stem_h - 6), ltex, false)
                draw_edge_seg(cx - 5, y_high_bot + 1, 12, 10, atex, true)
            end
            layer.edges[#layer.edges + 1] = edge_rec
        end
    end
    perf_log("render.tree_edges", perf_ms(t_edges),
        "class=" .. tostring(active_class) .. " edges=" .. tostring(#layer.edges) .. " images=" .. tostring(line_seq))

    -- 再画兵牌（记录到 layer.cards 供原地状态更新）
    local t_cards = perf_now()
    local new_cards = {}
    for _, cl in ipairs(clusters) do
        for tier = 1, 5 do
            local cell = cl.cells[tier]
            if cell and #cell > 0 then
                local n = #cell
                local cw = n * card_w + (n - 1) * card_gap
                local sx = cl.x + math.floor((cl.width - cw) / 2)
                local cy = tier_y(tier)
                for j, item in ipairs(cell) do
                    local gx = sx + (j - 1) * (card_w + card_gap)
                    local state, icon_state = compute_card_visual_state(
                        item.key, source_key, has_source, same_class, panel_state.selected_key, opt_by_key, src_rank)
                    local cid = CARD_PREFIX .. item.key
                    local card = UIComponent(tree_parent:CreateComponent(cid, PANEL_TEMPLATE))
                    if card then
                        layer.ids[#layer.ids + 1] = cid
                        layer.uics[#layer.uics + 1] = card
                        pcall(function() card:SetState(state) end)
                        set_fixed_size(card, card_w, card_h)
                        local lx = tree_local and (gx - tree_x) or gx
                        local ly = tree_local and (cy - tree_top) or cy
                        pcall(function()
                            card:SetDockingPoint(1)
                            card:SetDockOffset(lx, ly)
                        end)

                        local icon_uic = create_image(card, "wstd_ic_" .. item.key, 2, 2, card_w - 4, card_h - 4,
                            item.icon or ("ui/units/icons/" .. tostring(item.key) .. ".png"),
                            icon_state)

                        pcall(function()
                            card:SetTooltipText(T(
                                string.format("%s | %s", item.name, fine_group_label(item.fine_group)),
                                string.format("%s | %s", item.name, fine_group_label(item.fine_group))), true)
                        end)
                        layer.cards[item.key] = {
                            uic = card,
                            icon_uic = icon_uic,
                            state = state,
                            icon_state = icon_state,
                        }
                        new_cards[#new_cards + 1] = card
                    end
                end
            end
        end
    end

    perf_log("render.tree_cards", perf_ms(t_cards),
        "class=" .. tostring(active_class) .. " cards=" .. tostring(#new_cards))
    sync_scroll_for_layer(layer, true)

    for _, card in ipairs(new_cards) do
        pcall(function() card:PropagatePriority(160) end)
    end
    perf_log("render.total", perf_ms(t_render),
        "mode=build class=" .. tostring(active_class) .. " cards=" .. tostring(#new_cards)
        .. " edges=" .. tostring(#layer.edges))
end

-- 将兵牌栏选中项归一为源兵种组：多个兵牌必须是相同普通兵种
local function make_source_group(selected)
    if not selected or #selected == 0 then return nil, "" end
    local first = selected[1]
    local key = tostring(first.key or "")
    local min_rank = nil
    local units = {}
    for _, s in ipairs(selected) do
        if s.is_character then
            return nil, T("领主与英雄不参与战帮升级，请选择普通兵种。",
                "Lords and heroes cannot be upgraded. Select a regular unit.")
        end
        if tostring(s.key or "") ~= key then
            return nil, T("请只选中相同兵种。", "Select identical units only.")
        end
        local r = tonumber(s.rank) or 0
        if min_rank == nil or r < min_rank then min_rank = r end
        units[#units + 1] = { cqi = s.cqi, rank = r, force_cqi = s.force_cqi }
    end
    if not catalog.units[key] then
        return nil, T("该兵种不在当前派系的战帮升级范围内（可能为英雄/怪兽或无法招募）。",
            "This unit is not eligible for warband upgrades in your faction.")
    end
    if catalog.units[key].is_elite and panel_state.show_elite ~= true then
        return nil, T("该兵种为精英兵种，当前已屏蔽；点击面板右上角精英按钮展开。",
            "This is an elite unit and is currently hidden. Click the elite button in the top-right to show elites.")
    end
    if catalog.units[key].class == "monsters" and panel_state.show_monster ~= true then
        return nil, T("该兵种为怪兽，当前已屏蔽；点击面板右上角怪兽按钮展开。",
            "This is a monster unit and is currently hidden. Click the monster button in the top-right to show monsters.")
    end
    local src = {}
    for k, v in pairs(first) do src[k] = v end
    src.units = units
    src.unit_count = #units
    src.rank = min_rank or 0
    return src, ""
end

local function source_signature(src)
    if not src then return "" end
    local parts = {
        tostring(src.key),
        tostring(src.rank),
        tostring(src.unit_count or 1),
    }
    if type(src.units) == "table" then
        for _, u in ipairs(src.units) do
            parts[#parts + 1] = tostring(u.cqi) .. "@" .. tostring(u.force_cqi)
        end
    end
    return table.concat(parts, "|")
end

local function open_panel()
    local t_open = perf_now()
    panel_state.source_err = ""
    local t_cat = perf_now()
    local catalog_ok = ensure_catalog()
    perf_log("open_panel.ensure_catalog", perf_ms(t_cat), "ok=" .. tostring(catalog_ok))
    if not catalog_ok then
        log("open_panel: catalog not ready")
        panel_state.open = true
        panel_state.source = nil
        panel_state.options = {}
        panel_state.active_class = "infantry"
        panel_state.page = 1
        panel_state.selected_key = nil
        panel_state.status = T("兵种目录加载失败，请查看日志 warband_std_debug.txt。",
            "Failed to load unit catalog. See warband_std_debug.txt.")
        local t_render = perf_now()
        render_panel()
        perf_log("open_panel.render", perf_ms(t_render), "catalog_failed")
        perf_log("open_panel.total", perf_ms(t_open), "catalog_failed")
        return
    end
    local t_sel = perf_now()
    local selected = read_selected_cards()
    perf_log("open_panel.read_selected", perf_ms(t_sel), "selected=" .. tostring(#selected))
    panel_state.open = true
    panel_state.active_class = "infantry"
    panel_state.page = 1
    panel_state.selected_key = nil
    panel_state.scroll_x = 0
    panel_state.reset_scroll = true
    panel_state.status = ""
    panel_state.source_err = ""
    local t_prep = perf_now()
    if #selected == 0 then
        panel_state.source = nil
        panel_state.options = {}
    else
        local src, err = make_source_group(selected)
        if not src then
            panel_state.source = nil
            panel_state.options = {}
            panel_state.source_err = err or ""
            panel_state.status = err or ""
        else
            panel_state.source = src
            panel_state.options = build_options(src) or {}
            local entry = catalog.units[src.key]
            if entry then
                panel_state.active_class = entry.class
                panel_state.page = page_of_unit_in_class(entry.class, src.key)
            end
        end
    end
    perf_log("open_panel.prepare_source", perf_ms(t_prep),
        "has_source=" .. tostring(panel_state.source ~= nil) .. " options=" .. tostring(#(panel_state.options or {})))
    local t_render = perf_now()
    render_panel()
    perf_log("open_panel.render", perf_ms(t_render), "class=" .. tostring(panel_state.active_class))
    perf_log("open_panel.total", perf_ms(t_open),
        "source=" .. tostring(panel_state.source and panel_state.source.key or "")
        .. " options=" .. tostring(#(panel_state.options or {})))
end

-- ---------------------------------------------------------------------------
-- 升级执行
-- ---------------------------------------------------------------------------
-- 换兵动作在联机下必须由所有机器在同一时序执行：
-- 发起机器只做本地校验并广播 UITrigger，各机在 UITrigger 监听里按 payload 执行同一套换兵流程。
-- 返回单位列表；输入非预期类型或提取失败返回 nil（与合法空列表区分）。
local function list_to_units(list)
    if list == nil then return nil end
    local t = type(list)
    local units_out = {}
    local ok = true
    if t == "table" then
        for _, u in ipairs(list) do units_out[#units_out + 1] = u end
    elseif t == "userdata" then
        ok = pcall(function()
            local n = list:num_items()
            for i = 0, n - 1 do
                units_out[#units_out + 1] = list:item_at(i)
            end
        end)
    else
        return nil
    end
    if not ok then return nil end
    return units_out
end

local function apply_rank_and_hp(new_unit, p)
    if p.desired_rank and p.desired_rank > 0 then
        pcall(function() cm:add_experience_to_unit(new_unit, p.desired_rank) end)
    end
    if p.hp_ratio and p.hp_ratio < 100 then
        pcall(function()
            cm:set_unit_hp_to_unary_of_maximum(new_unit, math.max(0.01, p.hp_ratio / 100))
        end)
    end
end

local function parse_upgrade_payload(trigger)
    local rest = tostring(trigger or ""):sub(#UPGRADE_TRIGGER_PREFIX + 1)
    local target_key, cost_str, units_str = rest:match("^([^|]*)|([^|]*)|(.*)$")
    if not target_key or target_key == "" then return nil end
    local per_unit_cost = math.max(0, tonumber(cost_str) or 0)
    local max_rank = TIER_STEP[2].required_rank
    local units = {}
    for token in (units_str or ""):gmatch("[^;]+") do
        local cqi_s, force_s, rank_s, hp_s = token:match("^(%d+),(%d+),(%d+),(%d+)$")
        if not cqi_s then return nil end
        local desired_rank = tonumber(rank_s) or 0
        if desired_rank < 0 then
            desired_rank = 0
        elseif desired_rank > max_rank then
            desired_rank = max_rank
        end
        local hp_ratio = tonumber(hp_s) or 100
        if hp_ratio < 1 then
            hp_ratio = 1
        elseif hp_ratio > 100 then
            hp_ratio = 100
        end
        units[#units + 1] = {
            cqi = tonumber(cqi_s),
            force_cqi = tonumber(force_s) or 0,
            desired_rank = desired_rank,
            hp_ratio = hp_ratio,
        }
    end
    if #units == 0 then return nil end
    return target_key, per_unit_cost, units
end

local function execute_upgrade_broadcast(trigger, faction_cqi)
    local t_broadcast = perf_now()
    local target_key, per_unit_cost, units = parse_upgrade_payload(trigger)
    if not target_key then
        log("upgrade broadcast: bad payload " .. tostring(trigger))
        return
    end
    if not tonumber(faction_cqi) or tonumber(faction_cqi) <= 0 then
        local lf0 = safe(function() return cm:get_local_faction(true) end)
        faction_cqi = lf0 and safe(function() return lf0:command_queue_index() end) or faction_cqi
    end
    local faction = safe(function() return cm:model():faction_for_command_queue_index(faction_cqi) end)
    if not faction or faction:is_null_interface() then
        log("upgrade broadcast: faction not found cqi=" .. tostring(faction_cqi))
        return
    end
    local faction_key = safe(function() return faction:name() end)
    if not faction_key or faction_key == "" then return end

    -- 只有发起玩家本机负责面板收尾与文案
    local local_is_actor = false
    local lf = safe(function() return cm:get_local_faction(true) end)
    local lf_cqi = lf and safe(function() return lf:command_queue_index() end) or nil
    if lf_cqi ~= nil and tonumber(lf_cqi) == tonumber(faction_cqi) then
        local_is_actor = true
    end
    perf_log("upgrade.start", nil,
        "target=" .. tostring(target_key) .. " units=" .. tostring(#units)
        .. " cost=" .. tostring(per_unit_cost * #units) .. " actor=" .. tostring(local_is_actor))

    local total_cost = per_unit_cost * #units
    if total_cost > 0 then
        local ok_pay = pcall(function() cm:treasury_mod(faction_key, -total_cost) end)
        if not ok_pay then
            log("upgrade broadcast: treasury_mod failed cost=" .. tostring(total_cost))
            return
        end
    end

    local converted = 0
    local last_fail_reason = nil
    local next_index = 1
    local process_next

    local function refund_cost()
        if per_unit_cost > 0 then
            pcall(function() cm:treasury_mod(faction_key, per_unit_cost) end)
        end
    end

    local function finish_upgrade()
        perf_log("upgrade.finish", perf_ms(t_broadcast),
            "converted=" .. tostring(converted) .. "/" .. tostring(#units) .. " reason=" .. tostring(last_fail_reason))
        if not local_is_actor then return end
        if converted == 0 then
            local detail = last_fail_reason and (" (" .. tostring(last_fail_reason) .. ")") or ""
            log("perform_upgrade failed: no unit converted target=" .. tostring(target_key) .. detail)
            refresh_panel_status(T("升级失败" .. detail, "Upgrade failed" .. detail))
            return
        end
        local target_name = target_key
        local entry = catalog.units[target_key]
        if entry and entry.name then target_name = entry.name end
        local done_msg = T(
            string.format("已升级为 %s（费用 %d 金币）", target_name, per_unit_cost * converted),
            string.format("Upgraded to %s (cost %d gold)", target_name, per_unit_cost * converted))
        close_panel()
        if cm.real_callback then
            cm:real_callback(create_button, 300)
        else
            cm:callback(create_button, 0.3)
        end
        log(done_msg)
    end

    local function get_force(p)
        local mf = (p.force_cqi and p.force_cqi > 0)
            and safe(function() return cm:get_military_force_by_cqi(p.force_cqi) end) or nil
        if not mf or mf:is_null_interface() then return nil end
        local owner_key = safe(function() return mf:faction():name() end)
        if tostring(owner_key or "") ~= tostring(faction_key) then
            log(string.format("upgrade broadcast: force faction mismatch force_cqi=%s owner=%s expected=%s",
                tostring(p.force_cqi), tostring(owner_key), tostring(faction_key)))
            return nil
        end
        return mf
    end

    process_next = function()
        local p = units[next_index]
        if not p then
            finish_upgrade()
            return
        end
        next_index = next_index + 1
        local t_unit = perf_now()
        local mf = get_force(p)
        local unit = mf and find_unit_in_force(mf, p.cqi) or nil
        if not unit then
            last_fail_reason = "source_missing"
            refund_cost()
            log("perform_upgrade source missing cqi=" .. tostring(p.cqi))
            perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " fail=source_missing")
            process_next()
            return
        end
        local char_lookup = safe(function() return cm:char_lookup_str(mf:general_character()) end)
        if not char_lookup or char_lookup == "" then
            last_fail_reason = "no_char_lookup"
            refund_cost()
            log("perform_upgrade no char_lookup cqi=" .. tostring(p.cqi))
            perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " fail=no_char_lookup")
            process_next()
            return
        end
        -- 先授予新单位：军队满员时 grant 返回空列表（或 nil），再走"先解散腾位 + 延迟补授"
        -- 接口：grant_unit_to_character(4参) 返回新增单位列表 → add_experience_to_unit 正向补到目标等级
        -- → common.call_context_command("CcoCampaignUnit", cqi, "Disband") 精确解散原单位。
        local granted = safe(function()
            return cm:grant_unit_to_character(char_lookup, target_key, true, 1)
        end)
        local given = list_to_units(granted)
        local function rollback_given(list)
            for _, u in ipairs(list) do
                local ncqi = tonumber(safe(function() return u:command_queue_index() end))
                if ncqi and ncqi > 0 then
                    pcall(function()
                        common.call_context_command("CcoCampaignUnit", tostring(ncqi), "Disband")
                    end)
                end
            end
        end
        if not given then
            -- 某些环境下满编时 grant_unit_to_character 可能返回 nil，视为空列表走先解散腾位流程；仅明确非法类型（number/boolean/string）中止
            if granted == nil then
                given = {}
            else
                last_fail_reason = "grant_invalid:" .. type(granted)
                refund_cost()
                log("perform_upgrade grant result invalid cqi=" .. tostring(p.cqi) .. " type=" .. type(granted))
                perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " fail=grant_invalid")
                process_next()
                return
            end
        end
        if #given > 0 then
            for _, u in ipairs(given) do apply_rank_and_hp(u, p) end
            -- 注意：call_context_command("Disband") 走异步命令队列，同帧内 unit_list() 尚未移除原单位，严禁同步复核
            local ok_disband = pcall(function()
                common.call_context_command("CcoCampaignUnit", tostring(p.cqi), "Disband")
            end)
            if not ok_disband then
                last_fail_reason = "disband_error"
                rollback_given(given)
                refund_cost()
                log("perform_upgrade disband call errored cqi=" .. tostring(p.cqi))
                perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " fail=disband_error")
                process_next()
                return
            end
            converted = converted + 1
            perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " mode=direct")
            log(string.format("perform_upgrade cqi=%d -> %s rank->%d",
                p.cqi, tostring(target_key), p.desired_rank))
            process_next()
            return
        end
        -- grant 返回空列表：WH3 脚本层无公开军队上限接口，由引擎 grant 自身作为满编权威判定（天然兼容 20/40/60 编 Mod），
        -- 直接走"先解散原单位腾位 + 0.5s 延迟补授"；若补授仍失败再退款
        local ok_disband_full = pcall(function()
            common.call_context_command("CcoCampaignUnit", tostring(p.cqi), "Disband")
        end)
        if not ok_disband_full then
            last_fail_reason = "disband_full_error"
            refund_cost()
            log("perform_upgrade disband call errored (full fallback) cqi=" .. tostring(p.cqi))
            perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " fail=disband_full_error")
            process_next()
            return
        end
        perf_log("upgrade.unit", perf_ms(t_unit), "cqi=" .. tostring(p.cqi) .. " mode=full_fallback")
        local t_retry_sched = perf_now()
        cm:callback(function()
            perf_log("upgrade.retry.enter", perf_ms(t_retry_sched), "cqi=" .. tostring(p.cqi))
            local t_retry = perf_now()
            local mf2 = get_force(p)
            if not mf2 then
                last_fail_reason = "retry_missing_force"
                refund_cost()
                log("perform_upgrade retry missing force cqi=" .. tostring(p.cqi))
                perf_log("upgrade.retry", perf_ms(t_retry), "cqi=" .. tostring(p.cqi) .. " fail=missing_force")
                process_next()
                return
            end
            local lookup2 = safe(function() return cm:char_lookup_str(mf2:general_character()) end)
            local granted2 = lookup2 and safe(function()
                return cm:grant_unit_to_character(lookup2, target_key, true, 1)
            end) or nil
            local given2 = list_to_units(granted2)
            if given2 and #given2 > 0 then
                for _, u in ipairs(given2) do apply_rank_and_hp(u, p) end
                converted = converted + 1
                log(string.format("perform_upgrade retry ok cqi=%d -> %s rank->%d",
                    p.cqi, tostring(target_key), p.desired_rank))
                perf_log("upgrade.retry", perf_ms(t_retry), "cqi=" .. tostring(p.cqi) .. " ok=true")
            else
                last_fail_reason = "retry_grant_failed:" .. type(granted2)
                refund_cost()
                log("perform_upgrade retry failed cqi=" .. tostring(p.cqi))
                perf_log("upgrade.retry", perf_ms(t_retry), "cqi=" .. tostring(p.cqi) .. " fail=grant_failed")
            end
            process_next()
        end, 0.5)
    end

    process_next()
end

local function perform_upgrade(opt_index)
    local t0 = perf_now()
    local src = panel_state.source
    local opt = panel_state.options[tonumber(opt_index) or 0]
    if not src or not opt then return end
    if src.is_character then
        refresh_panel_status(T("领主与英雄不参与战帮升级。", "Characters cannot be upgraded."))
        return
    end
    local faction, faction_key = find_local_faction()
    if not faction or faction:is_null_interface() then
        refresh_panel_status(T("找不到当前派系。", "Local faction not found."))
        return
    end
    local units = src.units
    if not units or #units == 0 then
        units = { { cqi = src.cqi, rank = src.rank, force_cqi = src.force_cqi } }
    end
    local target_key = opt.target.key
    local total_cost = (opt.cost or 0) * #units

    -- 原子前置校验（本地）：任意一个单位不满足，整批不执行
    local t_validate = perf_now()
    local payload_units = {}
    for _, uinfo in ipairs(units) do
        local mf = (uinfo.force_cqi and uinfo.force_cqi > 0)
            and safe(function() return cm:get_military_force_by_cqi(uinfo.force_cqi) end) or nil
        if not mf or mf:is_null_interface() then
            local _, ch_mf = get_selected_char_force()
            mf = ch_mf
        end
        local unit = mf and find_unit_in_force(mf, uinfo.cqi) or nil
        if not unit then
            refresh_panel_status(T("源兵种已不存在，请重新选择。", "Source unit no longer exists."))
            return
        end
        if src.key and src.key ~= "" then
            local unit_key = safe(function() return unit:unit_key() end)
            if tostring(unit_key or "") ~= tostring(src.key) then
                refresh_panel_status(T("源兵种已变更，请重新选择。", "Source unit has changed. Please select again."))
                return
            end
        end
        local cur_rank = tonumber(safe(function() return unit:experience_level() end)) or 0
        if cur_rank < opt.required_rank then
            refresh_panel_status(T(
                string.format("等级不足：需要 %d 级，当前 %d 级。", opt.required_rank, cur_rank),
                string.format("Rank too low: need %d, have %d.", opt.required_rank, cur_rank)))
            return
        end
        local force_cqi = tonumber(safe(function() return mf:command_queue_index() end)) or 0
        if force_cqi <= 0 then
            refresh_panel_status(T("找不到源兵种所在军队。", "Source military force not found."))
            return
        end
        local hp_ratio = tonumber(safe(function() return unit:percentage_proportion_of_full_strength() end)) or 100
        local hp_pct = math.floor(math.max(1, math.min(100, hp_ratio)) + 0.5)
        payload_units[#payload_units + 1] = string.format("%d,%d,%d,%d",
            uinfo.cqi, force_cqi, math.max(0, cur_rank - opt.subtracted_rank), hp_pct)
    end
    perf_log("perform_upgrade.validate", perf_ms(t_validate),
        "units=" .. tostring(#payload_units) .. " target=" .. tostring(target_key))
    local treasury = tonumber(safe(function() return faction:treasury() end)) or 0
    if treasury < total_cost then
        refresh_panel_status(T(
            string.format("金币不足：需要 %d，当前 %d。", total_cost, treasury),
            string.format("Not enough gold: need %d, have %d.", total_cost, treasury)))
        return
    end
    local faction_cqi = tonumber(safe(function() return faction:command_queue_index() end)) or 0
    if faction_cqi <= 0 then
        refresh_panel_status(T("找不到当前派系。", "Local faction not found."))
        return
    end

    -- 联机同步：不在本机直接改模型，广播 UITrigger，由所有机器执行同一份换兵流程
    local trigger = UPGRADE_TRIGGER_PREFIX .. tostring(target_key) .. "|"
        .. tostring(opt.cost or 0) .. "|" .. table.concat(payload_units, ";")
    local ok = pcall(function()
        CampaignUI.TriggerCampaignScriptEvent(faction_cqi, trigger)
    end)
    perf_log("perform_upgrade.broadcast", perf_ms(t0),
        "ok=" .. tostring(ok) .. " units=" .. tostring(#payload_units) .. " target=" .. tostring(target_key))
    if not ok then
        refresh_panel_status(T("发送升级请求失败。", "Failed to send upgrade request."))
        return
    end
    log("perform_upgrade broadcast faction_cqi=" .. tostring(faction_cqi) .. " trigger=" .. trigger)
end

-- ---------------------------------------------------------------------------
-- 兵牌栏按钮
-- ---------------------------------------------------------------------------
local function find_parent()
    local subpanel = find_uicomponent(
        core:get_ui_root(),
        "hud_campaign", "hud_center_docker", "hud_center",
        "small_bar", "button_subpanel_parent", "button_subpanel"
    )
    if not subpanel then return nil end
    local army_group = find_uicomponent(subpanel, "button_group_army")
    if army_group then
        local vis = safe(function() return army_group:Visible() end)
        if vis then return army_group end
    end
    local agent_group = find_uicomponent(subpanel, "button_group_agent")
    if agent_group then
        local vis = safe(function() return agent_group:Visible() end)
        if vis then return agent_group end
    end
    return army_group
end

create_button = function()
    local t0 = perf_now()
    local parent = find_parent()
    if not parent then
        perf_log("create_button", perf_ms(t0), "no_parent")
        return
    end
    local btn = core:get_or_create_component(BUTTON_ID, BUTTON_TEMPLATE, parent)
    if not btn then
        perf_log("create_button", perf_ms(t0), "no_btn")
        return
    end
    btn:SetVisible(true)
    pcall(function() btn:SetImagePath(BUTTON_ICON, 0) end)
    pcall(function() btn:SetTooltipText("", true) end)
    perf_log("create_button", perf_ms(t0), "ok")
end

local function refresh_button_soon()
    if cm.real_callback then
        cm:real_callback(create_button, 50)
    else
        cm:callback(create_button, 0.05)
    end
end

-- ---------------------------------------------------------------------------
-- 点击分发
-- ---------------------------------------------------------------------------
local function refresh_source_from_selection(selected)
    local t0 = perf_now()
    local cur = panel_state.source
    local new_src, new_err = nil, ""
    if selected and #selected > 0 then
        new_src, new_err = make_source_group(selected)
    end
    local changed_source = (source_signature(new_src) ~= source_signature(cur))
        or (new_err ~= (panel_state.source_err or ""))
    if not changed_source then
        perf_log("refresh_source", perf_ms(t0), "unchanged")
        return
    end
    panel_state.source_err = new_err
    panel_state.source = new_src
    panel_state.selected_key = nil
    panel_state.scroll_x = 0
    panel_state.reset_scroll = true
    panel_state.status = new_err
    if new_src then
        panel_state.options = build_options(new_src) or {}
        local entry = catalog.units[new_src.key]
        if entry then
            panel_state.active_class = entry.class
        end
    else
        panel_state.options = {}
    end
    render_panel()
    perf_log("refresh_source", perf_ms(t0),
        "source=" .. tostring(new_src and new_src.key or "") .. " options=" .. tostring(#(panel_state.options or {})))
end

local function schedule_source_refresh()
    if not panel_state.open then
        perf_log("source_refresh.skip", nil, "panel_closed")
        return
    end
    if not ensure_catalog() then return end
    panel_state.refresh_seq = (panel_state.refresh_seq or 0) + 1
    local seq = panel_state.refresh_seq
    perf_log("source_refresh.schedule", nil, "seq=" .. tostring(seq))
    local function cb()
        if not panel_state.open or panel_state.refresh_seq ~= seq then
            perf_log("source_refresh.skip", nil, "seq=" .. tostring(seq))
            return
        end
        local t0 = perf_now()
        refresh_source_from_selection(read_selected_cards())
        perf_log("source_refresh.cb", perf_ms(t0), "seq=" .. tostring(seq))
    end
    if cm.real_callback then
        cm:real_callback(cb, 70)
        cm:real_callback(cb, 200)
    else
        cm:callback(cb, 0.07)
        cm:callback(cb, 0.2)
    end
end

local function handle_click(comp_id)
    if type(comp_id) ~= "string" then return end
    if comp_id == BUTTON_ID then
        if panel_state.open then
            close_panel()
        else
            open_panel()
        end
        return
    end
    if comp_id == BTN_CLOSE_ID then
        close_panel()
        return
    end
    if comp_id == BTN_GROUP_ID then
        panel_state.ignore_groups = not panel_state.ignore_groups
        panel_state.selected_key = nil
        panel_state.status = ""
        panel_state.scroll_x = 0
        panel_state.reset_scroll = true
        if panel_state.source then
            panel_state.options = build_options(panel_state.source) or {}
        end
        render_panel()
        return
    end
    if comp_id == BTN_ELITE_ID or comp_id == BTN_MONSTER_ID then
        if comp_id == BTN_ELITE_ID then
            panel_state.show_elite = not panel_state.show_elite
        else
            panel_state.show_monster = not panel_state.show_monster
        end
        if panel_state.active_class == "monsters" and not panel_state.show_monster then
            panel_state.active_class = "infantry"
        end
        panel_state.selected_key = nil
        panel_state.status = ""
        panel_state.scroll_x = 0
        panel_state.reset_scroll = true
        local src = panel_state.source
        local entry = src and catalog.units[src.key] or nil
        if entry and is_entry_hidden(entry) then
            panel_state.source = nil
            panel_state.options = {}
            panel_state.source_err = ""
        elseif src then
            panel_state.options = build_options(src) or {}
        end
        render_panel()
        return
    end
    local cls = comp_id:match("^" .. TAB_PREFIX .. "(.+)$")
    if cls then
        if CLASS_DEFS[cls] then
            panel_state.active_class = cls
            panel_state.selected_key = nil
            panel_state.scroll_x = 0
            panel_state.reset_scroll = true
            panel_state.status = ""
            local src = panel_state.source
            local entry = src and catalog.units[src.key] or nil
            if entry and entry.class == cls then
                panel_state.page = page_of_unit_in_class(cls, src.key)
            else
                panel_state.page = 1
            end
            render_panel()
        end
        return
    end
    if comp_id == BTN_PREV_ID then
        panel_state.page = math.max(1, (panel_state.page or 1) - 1)
        render_panel()
        return
    end
    if comp_id == BTN_NEXT_ID then
        panel_state.page = (panel_state.page or 1) + 1
        render_panel()
        return
    end
    local key = comp_id:match("^" .. CARD_PREFIX .. "(.+)$")
    if key then
        local src = panel_state.source
        local entry = src and catalog.units[src.key] or nil
        if src and src.key == key then
            panel_state.selected_key = nil
            panel_state.status = ""
        elseif src and entry then
            local item = catalog.units[key]
            if entry.class == panel_state.active_class and find_option_index_by_key(key) then
                panel_state.selected_key = key
                panel_state.status = ""
            else
                panel_state.selected_key = nil
                if entry.class ~= panel_state.active_class then
                    panel_state.status = T("不可跨大类转换。", "Cannot convert across classes.")
                elseif panel_state.ignore_groups then
                    panel_state.status = T(
                        "该兵牌不可转换（阶级超出 +0~+2 范围）。",
                        "This card cannot be converted (tier out of +0..+2 range).")
                else
                    panel_state.status = T(
                        "该兵牌不可转换（不在同一细分小组或阶级超出 +0~+2 范围）。",
                        "This card cannot be converted (different fine group or tier out of +0..+2 range).")
                end
            end
        else
            panel_state.selected_key = key
            panel_state.status = ""
        end
        render_panel()
        return
    end
    if comp_id == BTN_UPGRADE_ID then
        local oi = panel_state.selected_key and find_option_index_by_key(panel_state.selected_key)
        if oi then
            perform_upgrade(oi)
        end
        return
    end
    -- 其他点击：面板打开时尝试同步源兵种选择（点击兵牌栏卡片后自动更新源兵种）
    if panel_state.open then
        schedule_source_refresh()
    end
    refresh_button_soon()
end

-- ---------------------------------------------------------------------------
-- 入口
-- ---------------------------------------------------------------------------
-- 「不区分小组」/「显示精英」/「显示怪兽」开关随存档保存
cm:add_saving_game_callback(function(context)
    cm:save_named_value(SAVE_KEY, panel_state.ignore_groups and "1" or "0", context)
    cm:save_named_value(SAVE_KEY_ELITE, panel_state.show_elite and "1" or "0", context)
    cm:save_named_value(SAVE_KEY_MONSTER, panel_state.show_monster and "1" or "0", context)
end)

cm:add_loading_game_callback(function(context)
    local raw = cm:load_named_value(SAVE_KEY, "", context)
    pending_ignore_groups = (raw == "1")
    local raw_elite = cm:load_named_value(SAVE_KEY_ELITE, "", context)
    pending_show_elite = (raw_elite == "1")
    local raw_monster = cm:load_named_value(SAVE_KEY_MONSTER, "", context)
    pending_show_monster = (raw_monster == "1")
end)

cm:add_first_tick_callback(function()
    if not core:is_campaign() then return end
    if pending_ignore_groups ~= nil then
        panel_state.ignore_groups = pending_ignore_groups
        pending_ignore_groups = nil
    end
    if pending_show_elite ~= nil then
        panel_state.show_elite = pending_show_elite
        pending_show_elite = nil
    end
    if pending_show_monster ~= nil then
        panel_state.show_monster = pending_show_monster
        pending_show_monster = nil
    end
    log("first tick: campaign active, listeners registered (catalog waits for button click)")
    core:add_listener(
        "warband_std_components_click",
        "ComponentLClickUp",
        true,
        function(context)
            local id = safe(function() return context.string end)
            local t0 = perf_now()
            handle_click(id)
            local relevant = id == BUTTON_ID or id == BTN_CLOSE_ID or id == BTN_GROUP_ID
                or id == BTN_ELITE_ID or id == BTN_MONSTER_ID or panel_state.open
                or (type(id) == "string" and (id:sub(1, #CARD_PREFIX) == CARD_PREFIX
                    or id:sub(1, #TAB_PREFIX) == TAB_PREFIX))
            if relevant then
                perf_log("click", perf_ms(t0), "id=" .. tostring(id) .. " open=" .. tostring(panel_state.open))
            end
        end,
        true
    )
    core:add_listener(
        "warband_std_units_panel_open",
        "PanelOpenedCampaign",
        function(context) return context.string == "units_panel" end,
        function()
            create_button()
        end,
        true
    )
    core:add_listener(
        "warband_std_units_panel_close",
        "PanelClosedCampaign",
        function(context) return context.string == "units_panel" end,
        function()
            close_panel()
        end,
        true
    )
    core:add_listener(
        "warband_std_char_selected",
        "CharacterSelected",
        true,
        function()
            create_button()
        end,
        true
    )
    -- 联机同步：所有机器监听升级广播事件并执行同一套换兵流程
    core:add_listener(
        "warband_std_uitrigger",
        "UITrigger",
        function(context)
            local trig = safe(function() return context:trigger() end) or ""
            return string.sub(trig, 1, #UPGRADE_TRIGGER_PREFIX) == UPGRADE_TRIGGER_PREFIX
        end,
        function(context)
            execute_upgrade_broadcast(context:trigger(), context:faction_cqi())
        end,
        true
    )
end)
