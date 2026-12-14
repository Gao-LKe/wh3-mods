-- script/army_templates/army_reader.lua
-- 读取当前选中己方野战军队信息、普通兵种构成（排除领主与英雄）及招募队列统计

local M = {}

local cm, core, cco, common, effect, find_uicomponent, UIComponent

function M.set_env(env)
    cm = env.cm
    core = env.core
    cco = env.cco
    common = env.common
    effect = env.effect
    find_uicomponent = env.find_uicomponent
    UIComponent = env.UIComponent
end

local function safe_call(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

-- 判断单位是否为领主或英雄（三重保险，兼容原版与第三方 Mod 英雄）
local function is_character_unit(unit)
    if not unit then return true end

    local uclass = safe_call(function() return unit:unit_class() end)
    if uclass == "com" then
        return true
    end

    local ucat = safe_call(function() return unit:unit_category() end)
    if ucat == "character" or ucat == "hero" then
        return true
    end

    -- 通过 CcoCampaignUnit 的 CharacterContext 精准识别（领主与嵌入英雄均有 CharacterContext，普通兵种为空）
    local ucqi = safe_call(function() return unit:cqi() end)
    if ucqi and cco then
        local has_char_ctx = safe_call(function()
            local cu = cco("CcoCampaignUnit", tostring(ucqi))
            if not cu then return false end
            local ch = cu:Call("CharacterContext")
            return ch ~= nil and ch ~= false and tostring(ch) ~= ""
        end)
        if has_char_ctx then
            return true
        end
    end

    return false
end

-- 获取单位本地化显示名
function M.get_unit_display_name(unit_key)
    if not unit_key or unit_key == "" then return "" end
    if cco then
        local name = safe_call(function()
            local rec = cco("CcoMainUnitRecord", unit_key)
            if rec then return rec:Call("Name") end
            return nil
        end)
        if type(name) == "string" and name ~= "" and not name:match("^cco %(") then
            return name
        end
    end
    if effect and effect.get_localised_string then
        local loc = safe_call(function()
            return effect.get_localised_string("land_units_onscreen_name_" .. unit_key)
        end)
        if type(loc) == "string" and loc ~= "" then
            return loc
        end
    end
    return tostring(unit_key)
end

-- 获取当前选中的己方野战军队（非敌军、非驻军、非独行英雄）
function M.get_player_army_by_cqi(char_cqi)
    if not cm or not char_cqi then return nil end
    local character = safe_call(function() return cm:get_character_by_cqi(char_cqi) end)
    if not character or character:is_null_interface() then return nil end

    local faction = safe_call(function() return character:faction() end)
    if not faction or faction:is_null_interface() then return nil end
    if not safe_call(function() return faction:is_human() end) then return nil end

    if not safe_call(function() return character:has_military_force() end) then return nil end
    local mf = safe_call(function() return character:military_force() end)
    if not mf or mf:is_null_interface() then return nil end
    if safe_call(function() return mf:is_armed_citizenry() end) then return nil end

    local general = safe_call(function() return mf:general_character() end)
    local lord_name = ""
    if general and not general:is_null_interface() then
        local fn_str = safe_call(function() return common.get_localised_string(general:get_forename()) end) or ""
        local sn_str = safe_call(function() return common.get_localised_string(general:get_surname()) end) or ""
        if fn_str ~= "" and sn_str ~= "" then
            lord_name = fn_str .. " " .. sn_str
        else
            lord_name = (fn_str ~= "" and fn_str) or sn_str
        end
        lord_name = lord_name:match("^%s*(.-)%s*$") or ""
    end

    local culture = safe_call(function() return faction:culture() end) or ""
    local subculture = safe_call(function() return faction:subculture() end) or ""

    return {
        character = character,
        general = general,
        mf = mf,
        cqi = char_cqi,
        mf_cqi = safe_call(function() return mf:command_queue_index() end),
        faction = faction,
        culture = culture,
        subculture = subculture,
        lord_name = lord_name,
    }
end

-- 当 CharacterSelected 尚未触发（例如读档后默认已选中某支军队）时，从 units_panel 上下文回退获取当前军队
function M.get_player_army_from_ui()
    if not cm or not core then return nil end
    local root = core:get_ui_root()
    if not root then return nil end
    local up = find_uicomponent(root, "units_panel")
    if not up then return nil end
    local mp = find_uicomponent(up, "main_units_panel") or up

    local function try_ctx(uic)
        if not uic or not uic.GetContextObjectId then return nil end
        local ch_id = safe_call(function() return uic:GetContextObjectId("CcoCampaignCharacter") end)
        if ch_id and ch_id ~= "" then
            local cqi = tonumber(ch_id)
            if not cqi and cco then
                cqi = tonumber(safe_call(function()
                    local obj = cco("CcoCampaignCharacter", ch_id)
                    return obj and obj:Call("CQI")
                end))
            end
            if cqi then
                local info = M.get_player_army_by_cqi(cqi)
                if info then return info end
            end
        end
        local mf_id = safe_call(function() return uic:GetContextObjectId("CcoCampaignMilitaryForce") end)
        if mf_id and mf_id ~= "" and cco then
            local gen_cqi = tonumber(safe_call(function()
                local obj = cco("CcoCampaignMilitaryForce", mf_id)
                return obj and obj:Call("CommandingCharacterContext.CQI")
            end))
            if gen_cqi then
                local info = M.get_player_army_by_cqi(gen_cqi)
                if info then return info end
            end
        end
        return nil
    end

    return try_ctx(mp) or try_ctx(up)
end

-- 读取军队的普通兵种构成（排除领主与所有英雄）
function M.read_army_composition(mf)
    local counts = {}
    local ordered_keys = {}
    local total = 0

    if not mf or mf:is_null_interface() then
        return { counts = counts, ordered = {}, total = 0 }
    end

    local unit_list = safe_call(function() return mf:unit_list() end)
    if not unit_list then
        return { counts = counts, ordered = {}, total = 0 }
    end

    local num = safe_call(function() return unit_list:num_items() end) or 0
    for i = 0, num - 1 do
        local unit = safe_call(function() return unit_list:item_at(i) end)
        if unit and not unit:is_null_interface() and not is_character_unit(unit) then
            local uk = safe_call(function() return unit:unit_key() end)
            if type(uk) == "string" and uk ~= "" then
                if not counts[uk] then
                    counts[uk] = 0
                    table.insert(ordered_keys, uk)
                end
                counts[uk] = counts[uk] + 1
                total = total + 1
            end
        end
    end

    local ordered = {}
    for _, uk in ipairs(ordered_keys) do
        table.insert(ordered, { key = uk, count = counts[uk] })
    end

    return {
        counts = counts,
        ordered = ordered,
        total = total,
    }
end

-- 仅使用纯安全的 mf:unit_list() 读取已有兵种（不遍历 units_panel->units，避免与 30 队上限 Mod 的内存钩子冲突）
function M.read_effective_counts(mf)
    local comp = M.read_army_composition(mf)
    return {
        counts = comp.counts,
        existing_total = comp.total,
        queued_total = 0,
        total = comp.total,
    }
end

return M
