-- BuyLevel: 一键升级按钮 mod
-- 战役兵牌栏（units_panel）打开时，在底部按钮栏（button_group_army）加一个按钮
-- 未选中兵牌：升级整队；选中兵牌（可 Shift 范围多选）：升级选中的兵牌/角色

-- ---------------------------------------------------------------------------
-- MCT 配置读取（两个独立 multiplier）
-- ---------------------------------------------------------------------------
local function read_multiplier(opt_key, fallback)
    local mct = core:get_static_object("mod_configuration_tool")
    if not mct then return fallback end
    local settings = mct:get_mod_by_key("buyLevel")
    if not settings then return fallback end
    local opt = settings:get_option_by_key(opt_key)
    if not opt then return fallback end
    local n = tonumber(opt:get_finalized_setting())
    if type(n) ~= "number" or n ~= n then return fallback end
    n = math.floor(n * 10) / 10
    if n < 0.1 then n = 0.1 end
    if n > 100 then n = 100 end
    return n
end

local function get_army_multiplier()
    return read_multiplier("buyLevel_army_multiplier", 1)
end

local function get_lord_multiplier()
    return read_multiplier("buyLevel_lord_multiplier", 1)
end

local RANKS_PER_CLICK = 1

local TARGET_KIND_UNIT = 1
local TARGET_KIND_CHARACTER = 2

-- 整队缓存：页面出现和点击时都刷新，用 force cqi 绑定维护费与目标军队
local cached_army_force_cqi = 0
local cached_army_upkeep = 0

-- 粘性选中缓存：升级兵牌后引擎重绘会清空 UI 选中态，保留本次 card_cqi 列表方便连点；点其他任意处立即清空
local sticky_force_cqi = 0
local sticky_card_cqis = nil

local function clear_sticky_selection()
    sticky_force_cqi = 0
    sticky_card_cqis = nil
end

-- ---------------------------------------------------------------------------
-- 常量
-- ---------------------------------------------------------------------------
local BUTTON_ID  = "buyLevel_btn_lord"
local OLD_BUTTON_ID = "buyLevel_btn_army"
local TEMPLATE = "ui/templates/square_medium_button.twui.xml"
local language = common.get_context_value("LocLanguage")
local is_cn = (language == "CN" or language == "ZH")
local ICON = "ui/skins/default/buyLevel_btn_lord.png"

-- ---------------------------------------------------------------------------
-- 辅助
-- ---------------------------------------------------------------------------
local function find_parent()
    local subpanel = find_uicomponent(
        core:get_ui_root(),
        "hud_campaign",
        "hud_center_docker",
        "hud_center",
        "small_bar",
        "button_subpanel_parent",
        "button_subpanel"
    )
    if not subpanel then return nil end
    local army_group = find_uicomponent(subpanel, "button_group_army")
    if army_group then
        local ok_v, vis = pcall(function() return army_group:Visible() end)
        if ok_v and vis then return army_group end
    end
    local agent_group = find_uicomponent(subpanel, "button_group_agent")
    if agent_group then
        local ok_v, vis = pcall(function() return agent_group:Visible() end)
        if ok_v and vis then return agent_group end
    end
    return army_group
end

local function find_units_container()
    return find_uicomponent(core:get_ui_root(), "units_panel", "main_units_panel", "units")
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

local function refresh_army_cache(character)
    local military_force = get_character_military_force(character)
    if not military_force then
        cached_army_force_cqi = 0
        cached_army_upkeep = 0
        return nil
    end

    cached_army_force_cqi = military_force:command_queue_index() or 0
    cached_army_upkeep = military_force:upkeep() or 0
    return military_force
end

local function make_standalone_character_target(character)
    if not character or character:is_null_interface() then return nil end
    local rank = character:rank() or 0
    if rank <= 0 then return nil end
    local name = ""
    if character.get_forename and common and common.get_localised_string then
        local ok_f, fore = pcall(function() return character:get_forename() end)
        if ok_f and fore and fore ~= "" then
            local ok_l, loc = pcall(function() return common.get_localised_string(fore) end)
            if ok_l and loc and loc ~= "" then
                name = loc
            end
        end
    end
    if name == "" then
        name = is_cn and "英雄" or "Hero"
    end
    return {
        kind = TARGET_KIND_CHARACTER,
        cqi = character:cqi(),
        name = name,
        rank = rank,
        skipped = false,
    }
end

local function make_button(parent, id, image_path, tooltip_text)
    local btn = core:get_or_create_component(id, TEMPLATE, parent)
    if not btn then return nil end
    btn:SetVisible(true)
    btn:SetImagePath(image_path, 0)
    btn:SetTooltipText(tooltip_text, true)
    return btn
end

local function find_unit_in_force(military_force, cqi)
    local unit_list = military_force:unit_list()
    if not unit_list then return nil end
    for i = 0, unit_list:num_items() - 1 do
        local unit = unit_list:item_at(i)
        if unit and not unit:is_null_interface() and unit:command_queue_index() == cqi then
            return unit
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- 临时诊断日志：写入游戏根目录 buyLevel_debug.txt，用于排查多选失效
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- 兵牌选中状态：UIComponent 无 IsSelected 方法，用 CurrentState 的 selected 状态判断
-- ---------------------------------------------------------------------------
local function is_card_selected(card)
    local state = card:CurrentState() or ""
    return state:match("selected") ~= nil
end

local function get_unit_cco(card, cqi_str)
    if cco and cqi_str and cqi_str ~= "" then
        local ok, obj = pcall(function() return cco("CcoCampaignUnit", cqi_str) end)
        if ok and obj then return obj end
    end
    if card and card.GetContextObject then
        local ok, obj = pcall(function() return card:GetContextObject("CcoCampaignUnit") end)
        if ok and obj then return obj end
    end
    return nil
end

-- 读取一张兵牌的目标信息：角色卡（领主/英雄）或普通单位卡（0 维护费标记 skipped = true）
local function read_card_target(card)
    local ok_id, cqi_str = pcall(function() return card:GetContextObjectId("CcoCampaignUnit") end)
    local cqi = ok_id and (tonumber(cqi_str) or 0) or 0
    if cqi <= 0 then return nil end

    local unit_cco = get_unit_cco(card, cqi_str)
    if not unit_cco then return nil end

    local ok_name, raw_name = pcall(function() return unit_cco:Call("Name") end)
    local unit_name = (ok_name and raw_name and tostring(raw_name) ~= "") and tostring(raw_name) or tostring(card:Id() or "")

    local character_cqi = 0
    local ok_ctx, character_ctx = pcall(function() return unit_cco:Call("CharacterContext") end)
    if ok_ctx and character_ctx then
        local ok_cqi, value = pcall(function() return character_ctx:Call("CQI") end)
        if ok_cqi then
            character_cqi = tonumber(value) or 0
        end
    end

    if character_cqi > 0 then
        local character = cm:get_character_by_cqi(character_cqi)
        if character and not character:is_null_interface() then
            local rank = character:rank() or 0
            if rank > 0 then
                return {
                    kind = TARGET_KIND_CHARACTER,
                    cqi = character_cqi,
                    card_cqi = cqi,
                    name = unit_name,
                    rank = rank,
                    skipped = false,
                }
            end
        end
        return nil
    end

    local ok_up, raw_upkeep = pcall(function() return unit_cco:Call("UpkeepCost") end)
    local upkeep = ok_up and (tonumber(raw_upkeep) or 0) or 0
    -- 当前维护费被叠加减免压到 0 时，回退读取兵种基础维护费（仅天生 0 维护费单位跳过）
    if upkeep <= 0 then
        local ok_rec, rec = pcall(function() return unit_cco:Call("UnitRecordContext") end)
        if ok_rec and rec then
            local ok_bu, raw_base = pcall(function() return rec:Call("UpkeepCost") end)
            if ok_bu then
                upkeep = tonumber(raw_base) or 0
            end
        end
    end
    return {
        kind = TARGET_KIND_UNIT,
        cqi = cqi,
        card_cqi = cqi,
        name = unit_name,
        upkeep = upkeep,
        skipped = (upkeep <= 0),
    }
end

-- 扫描兵牌容器（递归兼容多层封装的兵牌 UI Mod），返回：
--   all_selected: 所有被选中的兵牌（含 0 维护费跳过项，用于 tooltip 全量展示与防止退化为整队）
--   upgradable:   实际可升级的目标列表（已过滤 0 维护费）
local function collect_selected_targets()
    local all_selected = {}
    local upgradable = {}
    local container = find_units_container()
    if not container then
        container = find_uicomponent(core:get_ui_root(), "units_panel")
    end
    if not container then return all_selected, upgradable end

    local cards = {}
    collect_cards_recursive(container, 0, cards)
    for _, card in ipairs(cards) do
        if is_card_selected(card) then
            local target = read_card_target(card)
            if target then
                table.insert(all_selected, target)
                if not target.skipped then
                    table.insert(upgradable, target)
                end
            end
        end
    end

    -- 若 UI 选中态刚被加经验重绘清空，但存在同军队的粘性选中缓存，则沿用该批目标方便连点
    if #all_selected == 0 and sticky_card_cqis and cached_army_force_cqi > 0 and sticky_force_cqi == cached_army_force_cqi then
        for _, card in ipairs(cards) do
            local ok_id, cqi_str = pcall(function() return card:GetContextObjectId("CcoCampaignUnit") end)
            local card_cqi = ok_id and (tonumber(cqi_str) or 0) or 0
            if card_cqi > 0 and sticky_card_cqis[card_cqi] then
                local target = read_card_target(card)
                if target then
                    table.insert(all_selected, target)
                    if not target.skipped then
                        table.insert(upgradable, target)
                    end
                end
            end
        end
        if #all_selected == 0 then
            clear_sticky_selection()
        end
    end

    return all_selected, upgradable
end

local function target_cost(target)
    if target.kind == TARGET_KIND_UNIT then
        return math.ceil(target.upkeep * get_army_multiplier())
    end
    local rank = target.rank or 0
    if rank <= 0 then return 0 end
    return math.ceil(rank * 100 * get_lord_multiplier())
end

local function cost_text(target)
    return tostring(target_cost(target))
end

-- ---------------------------------------------------------------------------
-- 按钮 tooltip：整队 / 单个选中 / 多个选中
-- ---------------------------------------------------------------------------
local function create_button()
    local parent = find_parent()
    if not parent then return end

    local cqi = common.get_context_value("SelectedOrContainedCharacter.CQI")
    local character = nil
    if cqi and cqi > 0 then
        character = cm:get_character_by_cqi(cqi)
    end
    local military_force = refresh_army_cache(character)

    local all_selected, upgradable = collect_selected_targets()
    -- 大地图独立英雄（无军队且无兵牌选中）直接作为单角色目标
    if #all_selected == 0 and not military_force and character then
        local standalone = make_standalone_character_target(character)
        if standalone then
            all_selected = { standalone }
            upgradable = { standalone }
        end
    end
    local tooltip
    if #all_selected == 1 then
        local target = all_selected[1]
        if target.skipped then
            tooltip = is_cn
                and "[升级] " .. target.name .. "（维护费为 0，已跳过）"
                or "[Upgrade] " .. target.name .. " (0 upkeep, skipped)"
        else
            tooltip = is_cn
                and "[升级] " .. target.name .. " 升 1 级 · 花费 " .. cost_text(target) .. " 金币"
                or "[Upgrade] " .. target.name .. " +1 rank · Cost: " .. cost_text(target) .. " gold"
        end
    elseif #all_selected > 1 then
        local total = 0
        for _, target in ipairs(upgradable) do
            total = total + target_cost(target)
        end
        local lines = {}
        if #upgradable == #all_selected then
            lines[1] = is_cn
                and "[升级] 已选 " .. tostring(#all_selected) .. " 个兵牌 · 共花费 " .. tostring(total) .. " 金币"
                or "[Upgrade] " .. tostring(#all_selected) .. " units selected · Cost: " .. tostring(total) .. " gold"
        else
            lines[1] = is_cn
                and "[升级] 已选 " .. tostring(#all_selected) .. " 个兵牌（可升 " .. tostring(#upgradable) .. " 个）· 共花费 " .. tostring(total) .. " 金币"
                or "[Upgrade] " .. tostring(#all_selected) .. " selected (" .. tostring(#upgradable) .. " upgradable) · Cost: " .. tostring(total) .. " gold"
        end
        local groups = {}
        local group_map = {}
        for _, target in ipairs(all_selected) do
            local key = target.name .. "|" .. (target.skipped and "1" or "0")
            local g = group_map[key]
            if not g then
                g = { name = target.name, skipped = target.skipped, count = 0, cost = 0 }
                group_map[key] = g
                table.insert(groups, g)
            end
            g.count = g.count + 1
            if not target.skipped then
                g.cost = g.cost + target_cost(target)
            end
        end
        for _, g in ipairs(groups) do
            local label = g.count > 1 and (g.name .. " x" .. tostring(g.count)) or g.name
            if g.skipped then
                table.insert(lines, is_cn
                    and "· " .. label .. "（0 维护费，跳过）"
                    or "- " .. label .. " (0 upkeep, skipped)")
            else
                table.insert(lines, is_cn
                    and "· " .. label .. "：" .. tostring(g.cost) .. " 金币"
                    or "- " .. label .. ": " .. tostring(g.cost) .. " gold")
            end
        end
        tooltip = table.concat(lines, "\n")
    else
        local cost = math.ceil(cached_army_upkeep * get_army_multiplier())
        tooltip = is_cn
            and "[升级] 整队升级 · 花费 " .. tostring(cost) .. " 金币"
            or "[Upgrade] Whole army · Cost: " .. tostring(cost) .. " gold"
    end

    -- 旧版遗留的兵种按钮（热加载场景）隐藏
    local old_btn = find_uicomponent(parent, OLD_BUTTON_ID)
    if old_btn then old_btn:SetVisible(false) end

    make_button(parent, BUTTON_ID, ICON, tooltip)
end

-- ---------------------------------------------------------------------------
-- 升级执行
-- ---------------------------------------------------------------------------
local function perform_army_upgrade(character, faction, faction_key)
    local military_force = refresh_army_cache(character)
    if not military_force then return false end

    local force_cqi = cached_army_force_cqi
    local army_upkeep = cached_army_upkeep
    if force_cqi <= 0 or army_upkeep <= 0 then return false end

    local commander = cm:get_character_by_mf_cqi(force_cqi)
    if not commander or commander:is_null_interface() then return false end

    local cost = math.ceil(army_upkeep * get_army_multiplier())
    if faction:treasury() < cost then return false end

    cm:treasury_mod(faction_key, -cost)
    cm:add_experience_to_units_commanded_by_character(cm:char_lookup_str(commander), RANKS_PER_CLICK)
    return true
end

local function perform_selected_upgrade(character, faction, faction_key)
    local military_force = refresh_army_cache(character)
    local all_selected, targets = collect_selected_targets()
    if #all_selected == 0 then
        if military_force then
            return perform_army_upgrade(character, faction, faction_key)
        end
        local standalone = make_standalone_character_target(character)
        if not standalone then return false end
        all_selected = { standalone }
        targets = { standalone }
    end
    if #targets == 0 then
        return false
    end

    local total_cost = 0
    for _, target in ipairs(targets) do
        local cost = target_cost(target)
        if cost <= 0 then return false end
        if target.kind == TARGET_KIND_UNIT then
            if not military_force then return false end
            target.unit = find_unit_in_force(military_force, target.cqi)
            if not target.unit then return false end
        end
        total_cost = total_cost + cost
    end

    if faction:treasury() < total_cost then return false end

    -- 记录本次选中的兵牌 CQI，升级后引擎重绘清空 UI 选中态时自动延续目标方便连点
    if cached_army_force_cqi > 0 and #all_selected > 0 then
        local map = {}
        local count = 0
        for _, t in ipairs(all_selected) do
            if t.card_cqi and t.card_cqi > 0 then
                map[t.card_cqi] = true
                count = count + 1
            end
        end
        if count > 0 then
            sticky_force_cqi = cached_army_force_cqi
            sticky_card_cqis = map
        end
    end

    cm:treasury_mod(faction_key, -total_cost)
    for _, target in ipairs(targets) do
        if target.kind == TARGET_KIND_UNIT then
            cm:add_experience_to_unit(target.unit, RANKS_PER_CLICK)
        else
            local target_character = cm:get_character_by_cqi(target.cqi)
            if target_character and not target_character:is_null_interface() then
                local rank = target.rank > 0 and target.rank or (target_character:rank() or 1)
                local cur_threshold = cm.character_xp_per_level[rank] or 0
                local next_threshold = cm.character_xp_per_level[rank + 1] or cur_threshold
                cm:add_agent_experience(cm:char_lookup_str(target_character), next_threshold - cur_threshold)
            end
        end
    end
    return true
end

local function perform_upgrade()
    local cqi = common.get_context_value("SelectedOrContainedCharacter.CQI")
    if not cqi or cqi <= 0 then return end

    local character = cm:get_character_by_cqi(cqi)
    if not character or character:is_null_interface() then return end

    local faction = character:faction()
    if not faction or faction:is_null_interface() then return end

    local faction_key = faction:name()
    if faction_key ~= cm:get_local_faction_name(true) then return end

    if perform_selected_upgrade(character, faction, faction_key) then
        cm:callback(create_button, 0.5)
    end
end

-- ---------------------------------------------------------------------------
-- 入口
-- ---------------------------------------------------------------------------
cm:add_first_tick_callback(function()
    -- 兵牌栏显示时重建按钮
    core:remove_listener("buyLevel_units_panel_open")
    core:add_listener(
        "buyLevel_units_panel_open",
        "PanelOpenedCampaign",
        function(context) return context.string == "units_panel" end,
        function() create_button() end,
        true
    )

    -- 兵牌栏关闭时清除粘性选中
    core:remove_listener("buyLevel_units_panel_close")
    core:add_listener(
        "buyLevel_units_panel_close",
        "PanelClosedCampaign",
        function(context) return context.string == "units_panel" end,
        function() clear_sticky_selection() end,
        true
    )

    -- 点击除升级按钮外的任意 UI：清除粘性选中并延迟刷新按钮（等待 Shift 范围多选状态更新）
    core:remove_listener("buyLevel_card_clicked")
    core:add_listener(
        "buyLevel_card_clicked",
        "ComponentLClickUp",
        function(context) return context.string ~= BUTTON_ID end,
        function()
            clear_sticky_selection()
            if cm and cm.real_callback then
                cm:real_callback(create_button, 50)
            else
                cm:callback(create_button, 0.05)
            end
        end,
        true
    )

    -- 选择变化（点旗帜 / 切换角色）时清除粘性选中并刷新
    core:remove_listener("buyLevel_char_selected")
    core:add_listener(
        "buyLevel_char_selected",
        "CharacterSelected",
        true,
        function()
            clear_sticky_selection()
            create_button()
        end,
        true
    )

    -- 按钮点击
    core:remove_listener("buyLevel_btn_click")
    core:add_listener(
        "buyLevel_btn_click",
        "ComponentLClickUp",
        function(context) return context.string == BUTTON_ID end,
        function() perform_upgrade() end,
        true
    )

    -- MCT 关闭时更新 tooltip
    core:remove_listener("buyLevel_mct_finalized")
    core:add_listener(
        "buyLevel_mct_finalized",
        "MctFinalized",
        true,
        function() create_button() end,
        true
    )
end)
