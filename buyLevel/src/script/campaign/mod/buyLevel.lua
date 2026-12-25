-- BuyLevel: 一键升级按钮 mod
-- 战役兵牌栏（units_panel）打开时，在底部按钮栏（button_group_army）加一个按钮
-- 仅升级选中的兵牌/角色（支持单选与 Shift 范围多选/全选）；大地图独立英雄可直接升级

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
local MAX_UNIT_RANK = 9

local TARGET_KIND_UNIT = 1
local TARGET_KIND_CHARACTER = 2

local SKIP_REASON_ZERO_UPKEEP = "zero_upkeep"
local SKIP_REASON_MAX_RANK = "max_rank"

-- 当前军队 CQI 缓存：页面出现和点击时都刷新，用于绑定粘性选中
local cached_army_force_cqi = 0

-- 粘性选中与选中恢复状态：升级兵牌后引擎重绘会清空 UI 选中态
local sticky_force_cqi = 0
local sticky_card_cqis = nil
local sticky_char_cqis = nil
local sticky_visual_highlighted = false
local restore_seq = 0
local suppress_char_selected_seq = 0
local is_suppressing_char_selected = false
local suppress_click_seq = 0
local suppress_click_card_cqi = 0
local suppress_click_card_id = nil

local function schedule_real(fn, delay_ms)
    if cm and cm.real_callback then
        cm:real_callback(fn, delay_ms)
    elseif cm and cm.callback then
        cm:callback(fn, delay_ms / 1000)
    end
end

-- 短时向上单调等级缓存：防止连点升级时 C++ 异步回读旧等级击穿满级防扣费（WH3_Pitfalls #3）
local cached_char_ranks = {}
local cached_unit_ranks = {}

local function clear_rank_caches()
    cached_char_ranks = {}
    cached_unit_ranks = {}
end

local function effective_char_rank(char_cqi, live_rank)
    local r = tonumber(live_rank) or 0
    local cached = (char_cqi and char_cqi > 0) and cached_char_ranks[char_cqi] or 0
    if cached > r then return cached end
    return r
end

local function effective_unit_rank(unit_cqi, live_rank)
    local r = tonumber(live_rank) or 0
    local cached = (unit_cqi and unit_cqi > 0) and cached_unit_ranks[unit_cqi] or 0
    if cached > r then return cached end
    return r
end

local function record_upgraded_char_rank(char_cqi, base_rank)
    if not char_cqi or char_cqi <= 0 then return end
    local next_r = (tonumber(base_rank) or 0) + RANKS_PER_CLICK
    if next_r > (cached_char_ranks[char_cqi] or 0) then
        cached_char_ranks[char_cqi] = next_r
    end
end

local function record_upgraded_unit_rank(unit_cqi, base_rank)
    if not unit_cqi or unit_cqi <= 0 then return end
    local next_r = math.min(MAX_UNIT_RANK, (tonumber(base_rank) or 0) + RANKS_PER_CLICK)
    if next_r > (cached_unit_ranks[unit_cqi] or 0) then
        cached_unit_ranks[unit_cqi] = next_r
    end
end

local function suppress_char_selected(duration_ms)
    suppress_char_selected_seq = suppress_char_selected_seq + 1
    local seq = suppress_char_selected_seq
    is_suppressing_char_selected = true
    schedule_real(function()
        if seq == suppress_char_selected_seq then
            is_suppressing_char_selected = false
        end
    end, duration_ms)
end

local function reset_char_selected_suppression()
    suppress_char_selected_seq = suppress_char_selected_seq + 1
    is_suppressing_char_selected = false
end

local function suppress_click_for_card(card_cqi, card_id, duration_ms)
    suppress_click_seq = suppress_click_seq + 1
    local seq = suppress_click_seq
    suppress_click_card_cqi = card_cqi or 0
    suppress_click_card_id = card_id
    schedule_real(function()
        if seq == suppress_click_seq then
            suppress_click_card_cqi = 0
            suppress_click_card_id = nil
        end
    end, duration_ms)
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
        return nil
    end

    cached_army_force_cqi = military_force:command_queue_index() or 0
    return military_force
end

local function is_character_max_rank(rank)
    if not rank or rank <= 0 then return true end
    if cm and cm.character_xp_per_level then
        local cur_threshold = cm.character_xp_per_level[rank]
        local next_threshold = cm.character_xp_per_level[rank + 1]
        if not next_threshold or (cur_threshold and next_threshold <= cur_threshold) then
            return true
        end
        return false
    end
    return rank >= 50
end

local function make_standalone_character_target(character)
    if not character or character:is_null_interface() then return nil end
    local char_cqi = character:cqi()
    local rank = effective_char_rank(char_cqi, character:rank() or 0)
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
    local max_rank = is_character_max_rank(rank)
    return {
        kind = TARGET_KIND_CHARACTER,
        cqi = character:cqi(),
        name = name,
        rank = rank,
        skipped = max_rank,
        skip_reason = max_rank and SKIP_REASON_MAX_RANK or nil,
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

local function get_all_cards()
    local cards = {}
    local container = find_units_container()
    if not container then
        container = find_uicomponent(core:get_ui_root(), "units_panel")
    end
    if container then
        collect_cards_recursive(container, 0, cards)
    end
    return cards
end

local function get_card_cqi(card)
    if not card then return 0, "" end
    local ok_id, cqi_str = pcall(function() return card:GetContextObjectId("CcoCampaignUnit") end)
    local cqi = ok_id and (tonumber(cqi_str) or 0) or 0
    return cqi, (ok_id and cqi_str or "")
end

local function find_clicked_card_cqi(context)
    if not context then return 0 end
    local ok_comp, raw = pcall(function() return context.component end)
    if not ok_comp or not raw then return 0 end
    local ok_uic, cur = pcall(function() return UIComponent(raw) end)
    if not ok_uic or not cur then return 0 end
    for _ = 1, 8 do
        if not cur then break end
        local ok_id, id = pcall(function() return cur:Id() end)
        if ok_id and is_unit_card_id(id) then
            local cqi = get_card_cqi(cur)
            return cqi
        end
        local ok_p, parent = pcall(function() return UIComponent(cur:Parent()) end)
        if not ok_p or not parent then break end
        cur = parent
    end
    return 0
end

-- ---------------------------------------------------------------------------
-- 兵牌选中状态：UIComponent 无 IsSelected 方法，用 CurrentState 的 selected 状态判断
-- ---------------------------------------------------------------------------
local function is_card_selected(card)
    local state = card:CurrentState() or ""
    return state:match("selected") ~= nil
end

-- ---------------------------------------------------------------------------
-- 下层：选中恢复原语（单选走原生 SimulateLClick，多选走粘性缓存 + 视觉高亮）
-- ---------------------------------------------------------------------------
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

local function get_card_char_cqi(card)
    local cqi, cqi_str = get_card_cqi(card)
    if cqi <= 0 then return 0 end
    local unit_cco = get_unit_cco(card, cqi_str)
    if not unit_cco then return 0 end
    local ok_ctx, character_ctx = pcall(function() return unit_cco:Call("CharacterContext") end)
    if ok_ctx and character_ctx then
        local ok_cqi, value = pcall(function() return character_ctx:Call("CQI") end)
        if ok_cqi then
            return tonumber(value) or 0
        end
    end
    return 0
end

local function card_matches_sticky(card)
    if not sticky_card_cqis and not sticky_char_cqis then return false end
    local card_cqi = get_card_cqi(card)
    if card_cqi > 0 and sticky_card_cqis and sticky_card_cqis[card_cqi] then
        return true
    end
    if sticky_char_cqis then
        local char_cqi = get_card_char_cqi(card)
        if char_cqi > 0 and sticky_char_cqis[char_cqi] then
            return true
        end
    end
    return false
end

local function is_suppressed_restore_click(context)
    if suppress_click_card_cqi <= 0 and not suppress_click_card_id then
        return false
    end
    if suppress_click_card_id and context and context.string == suppress_click_card_id then
        return true
    end
    local clicked_cqi = find_clicked_card_cqi(context)
    if clicked_cqi > 0 and clicked_cqi == suppress_click_card_cqi then
        return true
    end
    return false
end

local function clear_sticky_selection(keep_card_cqi)
    restore_seq = restore_seq + 1
    if sticky_visual_highlighted and (sticky_card_cqis or sticky_char_cqis) then
        local cards = get_all_cards()
        for _, card in ipairs(cards) do
            local card_cqi = get_card_cqi(card)
            if card_matches_sticky(card) and card_cqi ~= keep_card_cqi then
                pcall(function() card:SetState("active") end)
            end
        end
    end
    sticky_force_cqi = 0
    sticky_card_cqis = nil
    sticky_char_cqis = nil
    sticky_visual_highlighted = false
end

local function save_sticky_selection(force_cqi, sel_items)
    if force_cqi <= 0 or not sel_items or #sel_items == 0 then return end
    local card_map = {}
    local char_map = {}
    local card_count = 0
    local char_count = 0
    for _, item in ipairs(sel_items) do
        if item.card_cqi and item.card_cqi > 0 then
            card_map[item.card_cqi] = true
            card_count = card_count + 1
        end
        if item.char_cqi and item.char_cqi > 0 then
            char_map[item.char_cqi] = true
            char_count = char_count + 1
        end
    end
    if card_count > 0 or char_count > 0 then
        sticky_force_cqi = force_cqi
        sticky_card_cqis = card_count > 0 and card_map or nil
        sticky_char_cqis = char_count > 0 and char_map or nil
    end
end

local function extract_selection_items(targets)
    local items = {}
    for _, t in ipairs(targets) do
        local card_cqi = (t.card_cqi and t.card_cqi > 0) and t.card_cqi or 0
        local char_cqi = (t.kind == TARGET_KIND_CHARACTER and t.cqi and t.cqi > 0) and t.cqi or 0
        if card_cqi > 0 or char_cqi > 0 then
            table.insert(items, { card_cqi = card_cqi, char_cqi = char_cqi })
        end
    end
    return items
end

local function find_card_for_item(cards, item)
    if item.card_cqi and item.card_cqi > 0 then
        for _, card in ipairs(cards) do
            if get_card_cqi(card) == item.card_cqi then
                return card
            end
        end
    end
    -- 主帅/英雄在解锁坐骑或重算单位时 card_cqi 可能变化，按永久不变的 character_cqi 回退匹配
    if item.char_cqi and item.char_cqi > 0 then
        for _, card in ipairs(cards) do
            if get_card_char_cqi(card) == item.char_cqi then
                return card
            end
        end
    end
    return nil
end

local function restore_single_card_selection(force_cqi, item, on_done)
    save_sticky_selection(force_cqi, { item })
    sticky_visual_highlighted = false
    restore_seq = restore_seq + 1
    local seq = restore_seq

    local function try_restore(run_done)
        if seq ~= restore_seq or cached_army_force_cqi ~= force_cqi then return end
        local cards = get_all_cards()
        local card = find_card_for_item(cards, item)
        if card and not is_card_selected(card) then
            local live_cqi = get_card_cqi(card)
            local ok_id, live_id = pcall(function() return card:Id() end)
            suppress_char_selected(250)
            suppress_click_for_card(live_cqi, ok_id and live_id or nil, 150)
            pcall(function() card:SimulateLClick() end)
        end
        if run_done and on_done then on_done() end
    end

    -- 多点巡检：覆盖首次升级加载经验徽章/重绘晚于 100ms 的情况；已选中时自动跳过不重复点击
    schedule_real(function() try_restore(true) end, 100)
    schedule_real(function() try_restore(true) end, 250)
    schedule_real(function() try_restore(false) end, 450)
end

local function restore_multi_card_selection(force_cqi, sel_items, on_done)
    save_sticky_selection(force_cqi, sel_items)
    sticky_visual_highlighted = true
    restore_seq = restore_seq + 1
    local seq = restore_seq

    local function apply_visual_highlight()
        if seq ~= restore_seq or (not sticky_card_cqis and not sticky_char_cqis) or cached_army_force_cqi ~= force_cqi then return end
        local cards = get_all_cards()
        for _, card in ipairs(cards) do
            if card_matches_sticky(card) and not is_card_selected(card) then
                pcall(function() card:SetState("selected") end)
            end
        end
    end

    schedule_real(function()
        apply_visual_highlight()
        if on_done then on_done() end
    end, 100)
    schedule_real(apply_visual_highlight, 250)
    -- 兜底引擎稍慢的重绘，确保多选高亮稳定保留
    schedule_real(apply_visual_highlight, 450)
end

local function restore_selection(force_cqi, sel_items, on_done)
    if force_cqi <= 0 or not sel_items or #sel_items == 0 then
        if on_done then on_done() end
        return
    end
    if #sel_items == 1 then
        restore_single_card_selection(force_cqi, sel_items[1], on_done)
    else
        restore_multi_card_selection(force_cqi, sel_items, on_done)
    end
end

local function get_unit_rank(military_force, unit_cqi, unit_cco)
    if military_force then
        local unit = find_unit_in_force(military_force, unit_cqi)
        if unit and unit.experience_level then
            local ok, r = pcall(function() return unit:experience_level() end)
            if ok and r then return effective_unit_rank(unit_cqi, tonumber(r) or 0) end
        end
    end
    if unit_cco then
        local ok, r = pcall(function() return unit_cco:Call("ExperienceLevel") end)
        if ok and r then return effective_unit_rank(unit_cqi, tonumber(r) or 0) end
    end
    return effective_unit_rank(unit_cqi, 0)
end

-- 读取一张兵牌的目标信息：角色卡（领主/英雄）或普通单位卡（满级或 0 维护费标记 skipped = true）
local function read_card_target(card, military_force)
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
            local rank = effective_char_rank(character_cqi, character:rank() or 0)
            if rank > 0 then
                local max_rank = is_character_max_rank(rank)
                return {
                    kind = TARGET_KIND_CHARACTER,
                    cqi = character_cqi,
                    card_cqi = cqi,
                    name = unit_name,
                    rank = rank,
                    skipped = max_rank,
                    skip_reason = max_rank and SKIP_REASON_MAX_RANK or nil,
                }
            end
        end
        return nil
    end

    local rank = get_unit_rank(military_force, cqi, unit_cco)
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
    local skip_reason = nil
    if rank >= MAX_UNIT_RANK then
        skip_reason = SKIP_REASON_MAX_RANK
    elseif upkeep <= 0 then
        skip_reason = SKIP_REASON_ZERO_UPKEEP
    end
    return {
        kind = TARGET_KIND_UNIT,
        cqi = cqi,
        card_cqi = cqi,
        name = unit_name,
        rank = rank,
        upkeep = upkeep,
        skipped = (skip_reason ~= nil),
        skip_reason = skip_reason,
    }
end

-- 扫描兵牌容器（递归兼容多层封装的兵牌 UI Mod），返回：
--   all_selected: 所有被选中的兵牌（含满级/0 维护费跳过项，用于 tooltip 全量展示）
--   upgradable:   实际可升级的目标列表（已过滤满级与 0 维护费）
local function collect_selected_targets(military_force)
    local all_selected = {}
    local upgradable = {}
    local cards = get_all_cards()
    if #cards == 0 then return all_selected, upgradable end

    for _, card in ipairs(cards) do
        if is_card_selected(card) then
            local target = read_card_target(card, military_force)
            if target then
                table.insert(all_selected, target)
                if not target.skipped then
                    table.insert(upgradable, target)
                end
            end
        end
    end

    -- 若 UI 选中态刚被加经验重绘清空，但存在同军队的粘性选中缓存，则沿用该批目标方便连点
    if #all_selected == 0 and (sticky_card_cqis or sticky_char_cqis) and cached_army_force_cqi > 0 and sticky_force_cqi == cached_army_force_cqi then
        for _, card in ipairs(cards) do
            if card_matches_sticky(card) then
                local target = read_card_target(card, military_force)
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

local function skip_reason_text(reason, compact)
    if reason == SKIP_REASON_MAX_RANK then
        if is_cn then
            return compact and "已满级，跳过" or "已满级，已跳过"
        end
        return "max rank, skipped"
    end
    if is_cn then
        return compact and "0 维护费，跳过" or "维护费为 0，已跳过"
    end
    return "0 upkeep, skipped"
end

-- ---------------------------------------------------------------------------
-- 按钮 tooltip：未选中 / 单个选中 / 多个选中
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

    local all_selected, upgradable = collect_selected_targets(military_force)
    -- 大地图独立英雄（无军队且无兵牌选中）直接作为单角色目标
    if #all_selected == 0 and not military_force and character then
        local standalone = make_standalone_character_target(character)
        if standalone then
            all_selected = { standalone }
            upgradable = standalone.skipped and {} or { standalone }
        end
    end
    local tooltip
    if #all_selected == 1 then
        local target = all_selected[1]
        if target.skipped then
            tooltip = is_cn
                and "[升级] " .. target.name .. "（" .. skip_reason_text(target.skip_reason, false) .. "）"
                or "[Upgrade] " .. target.name .. " (" .. skip_reason_text(target.skip_reason, false) .. ")"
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
            local key = target.name .. "|" .. (target.skip_reason or "")
            local g = group_map[key]
            if not g then
                g = { name = target.name, skipped = target.skipped, skip_reason = target.skip_reason, count = 0, cost = 0 }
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
                    and "· " .. label .. "（" .. skip_reason_text(g.skip_reason, true) .. "）"
                    or "- " .. label .. " (" .. skip_reason_text(g.skip_reason, true) .. ")")
            else
                table.insert(lines, is_cn
                    and "· " .. label .. "：" .. tostring(g.cost) .. " 金币"
                    or "- " .. label .. ": " .. tostring(g.cost) .. " gold")
            end
        end
        tooltip = table.concat(lines, "\n")
    else
        tooltip = is_cn
            and "[升级] 请先选中要升级的兵牌或角色（支持 Shift 多选/全选）"
            or "[Upgrade] Select units or characters to upgrade (Shift for multi-select)"
    end

    -- 旧版遗留的兵种按钮（热加载场景）隐藏
    local old_btn = find_uicomponent(parent, OLD_BUTTON_ID)
    if old_btn then old_btn:SetVisible(false) end

    make_button(parent, BUTTON_ID, ICON, tooltip)
end

-- ---------------------------------------------------------------------------
-- 下层：具体升级执行原语（不关心选中模式，只负责校验解析、扣款与加经验）
-- ---------------------------------------------------------------------------
local function apply_unit_upgrade(unit, ranks, target)
    cm:add_experience_to_unit(unit, ranks)
    if target then
        record_upgraded_unit_rank(target.cqi, target.rank or 0)
    end
end

local function apply_character_upgrade(target)
    local target_character = cm:get_character_by_cqi(target.cqi)
    if not target_character or target_character:is_null_interface() then return end
    local rank = effective_char_rank(target.cqi, target.rank > 0 and target.rank or (target_character:rank() or 1))
    local cur_threshold = cm.character_xp_per_level[rank] or 0
    local next_threshold = cm.character_xp_per_level[rank + 1] or cur_threshold
    cm:add_agent_experience(cm:char_lookup_str(target_character), next_threshold - cur_threshold)
    record_upgraded_char_rank(target.cqi, rank)
end

local function prepare_upgrade_targets(military_force, targets)
    if not targets or #targets == 0 then return nil end
    local total_cost = 0
    for _, target in ipairs(targets) do
        if target.skipped then return nil end
        local cost = target_cost(target)
        if cost <= 0 then return nil end
        if target.kind == TARGET_KIND_UNIT then
            if not military_force then return nil end
            target.unit = find_unit_in_force(military_force, target.cqi)
            if not target.unit then return nil end
            local live_rank = target.rank or 0
            if target.unit.experience_level then
                local ok_r, r = pcall(function() return target.unit:experience_level() end)
                if ok_r and r then live_rank = tonumber(r) or live_rank end
            end
            local eff_rank = effective_unit_rank(target.cqi, live_rank)
            target.rank = eff_rank
            if eff_rank >= MAX_UNIT_RANK then return nil end
        else
            local ch = cm:get_character_by_cqi(target.cqi)
            if not ch or ch:is_null_interface() then return nil end
            local eff_rank = effective_char_rank(target.cqi, ch:rank() or target.rank or 0)
            target.rank = eff_rank
            if is_character_max_rank(eff_rank) then return nil end
        end
        total_cost = total_cost + cost
    end
    return total_cost
end

local function apply_targets_upgrade(faction_key, total_cost, targets)
    cm:treasury_mod(faction_key, -total_cost)
    for _, target in ipairs(targets) do
        if target.kind == TARGET_KIND_UNIT then
            apply_unit_upgrade(target.unit, RANKS_PER_CLICK, target)
        else
            apply_character_upgrade(target)
        end
    end
end

-- ---------------------------------------------------------------------------
-- 上层：单选 / 多选升级编排（调用下层执行并触发对应选中恢复）
-- ---------------------------------------------------------------------------
local function upgrade_single_selection(military_force, faction, faction_key, all_selected, targets)
    local total_cost = prepare_upgrade_targets(military_force, targets)
    if not total_cost or faction:treasury() < total_cost then return false end

    local sel_items = extract_selection_items(all_selected)
    -- 角色升级可能同步/异步触发引擎 CharacterSelected，升级前先开启保护锁并保存粘性选中
    if cached_army_force_cqi > 0 and #sel_items > 0 then
        suppress_char_selected(350)
        save_sticky_selection(cached_army_force_cqi, sel_items)
    end

    apply_targets_upgrade(faction_key, total_cost, targets)

    restore_selection(cached_army_force_cqi, sel_items, create_button)
    cm:callback(create_button, 0.5)
    return true
end

local function upgrade_multi_selection(military_force, faction, faction_key, all_selected, targets)
    local total_cost = prepare_upgrade_targets(military_force, targets)
    if not total_cost or faction:treasury() < total_cost then return false end

    local sel_items = extract_selection_items(all_selected)
    if cached_army_force_cqi > 0 and #sel_items > 0 then
        suppress_char_selected(350)
        save_sticky_selection(cached_army_force_cqi, sel_items)
    end

    apply_targets_upgrade(faction_key, total_cost, targets)

    restore_selection(cached_army_force_cqi, sel_items, create_button)
    cm:callback(create_button, 0.5)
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

    local military_force = refresh_army_cache(character)
    local all_selected, targets = collect_selected_targets(military_force)

    if #all_selected == 0 then
        if military_force then return end
        local standalone = make_standalone_character_target(character)
        if not standalone or standalone.skipped then return end
        upgrade_single_selection(nil, faction, faction_key, { standalone }, { standalone })
    elseif #all_selected == 1 then
        upgrade_single_selection(military_force, faction, faction_key, all_selected, targets)
    else
        upgrade_multi_selection(military_force, faction, faction_key, all_selected, targets)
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

    -- 兵牌栏关闭时清除粘性选中与短时等级缓存
    core:remove_listener("buyLevel_units_panel_close")
    core:add_listener(
        "buyLevel_units_panel_close",
        "PanelClosedCampaign",
        function(context) return context.string == "units_panel" end,
        function()
            clear_sticky_selection()
            clear_rank_caches()
        end,
        true
    )

    -- 点击除升级按钮外的任意 UI：清除粘性选中并延迟刷新按钮（等待 Shift 范围多选状态更新）
    -- 实证：首次升级领主 1->2 级时引擎/UI 会在保护期内自动连发 tab_details 等 tab_* 合成点击，保护期内仅忽略此类 tab_* 点击
    core:remove_listener("buyLevel_card_clicked")
    core:add_listener(
        "buyLevel_card_clicked",
        "ComponentLClickUp",
        function(context)
            local s = context and context.string or ""
            if s == BUTTON_ID then return false end
            if is_suppressed_restore_click(context) then return false end
            if is_suppressing_char_selected and type(s) == "string" and s:sub(1, 4) == "tab_" then
                return false
            end
            return true
        end,
        function(context)
            local keep_cqi = find_clicked_card_cqi(context)
            clear_sticky_selection(keep_cqi)
            schedule_real(create_button, 50)
        end,
        true
    )

    -- 选择变化（点旗帜 / 切换角色）时清除粘性选中并刷新；
    -- 保护窗口内仅抑制同一军队触发的 CharacterSelected，主动切换到另一支军队/独立英雄时立即放行
    core:remove_listener("buyLevel_char_selected")
    core:add_listener(
        "buyLevel_char_selected",
        "CharacterSelected",
        function(context)
            if not is_suppressing_char_selected then return true end
            local new_force_cqi = nil
            if context and context.character then
                local ok_ch, ch = pcall(function() return context:character() end)
                if ok_ch and ch and not ch:is_null_interface() then
                    local mf = get_character_military_force(ch)
                    new_force_cqi = mf and (mf:command_queue_index() or 0) or 0
                end
            end
            if new_force_cqi == nil then
                local cqi = common.get_context_value("SelectedOrContainedCharacter.CQI")
                if cqi and cqi > 0 then
                    local ch = cm:get_character_by_cqi(cqi)
                    if ch and not ch:is_null_interface() then
                        local mf = get_character_military_force(ch)
                        new_force_cqi = mf and (mf:command_queue_index() or 0) or 0
                    end
                end
            end
            if new_force_cqi ~= nil and new_force_cqi ~= cached_army_force_cqi then
                return true
            end
            return false
        end,
        function()
            reset_char_selected_suppression()
            clear_sticky_selection()
            clear_rank_caches()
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
