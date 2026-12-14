-- script/campaign/mod/army_templates.lua
-- 《军队模板》主入口：初始化跨存档存储、监听选中军队与 UI 事件

local LOG_PREFIX = "ArmyTemplates: "

local function log(msg)
    if out then
        out(LOG_PREFIX .. tostring(msg))
    end
end

local function load_module(name)
    local candidates = {
        "script.army_templates." .. name,
        "script/army_templates/" .. name,
        "army_templates." .. name,
        "army_templates/" .. name,
    }
    local errors = {}
    for _, path in ipairs(candidates) do
        local ok, mod = pcall(require, path)
        if ok and type(mod) == "table" then
            return true, mod
        end
        table.insert(errors, path .. " => " .. tostring(mod))
    end
    local lf_path = "script/army_templates/" .. name .. ".lua"
    if loadfile then
        local fn, lerr = loadfile(lf_path)
        if fn then
            local ok, mod = pcall(fn)
            if ok and type(mod) == "table" then
                return true, mod
            end
            table.insert(errors, "loadfile_exec => " .. tostring(mod))
        else
            table.insert(errors, "loadfile => " .. tostring(lerr))
        end
    end
    log("FAILED to load module '" .. name .. "': " .. table.concat(errors, " | "))
    return false, nil
end

local ok_store, store = load_module("store")
local ok_reader, reader = load_module("army_reader")
local ok_ui, ui = load_module("ui")
local ok_rec, recruiter = load_module("recruiter")

if not (ok_store and ok_reader and ok_ui and ok_rec) then
    log("模块加载失败: store=" .. tostring(ok_store) .. " reader=" .. tostring(ok_reader)
        .. " ui=" .. tostring(ok_ui) .. " recruiter=" .. tostring(ok_rec))
    return
end

local selected_char_cqi = nil
local is_zh_flag = true

local function detect_language()
    is_zh_flag = false
    if common and common.get_context_value then
        local ok, lang = pcall(function()
            return common.get_context_value("LocLanguage")
        end)
        if ok and lang then
            local upper = string.upper(tostring(lang))
            if upper == "CN" or upper == "ZH" or upper == "ZH_CN" or upper == "ZH-CN" or upper == "CHINESE" then
                is_zh_flag = true
            end
        end
    end
end

local function get_current_army()
    if selected_char_cqi then
        local info = reader.get_player_army_by_cqi(selected_char_cqi)
        if info then return info end
    end
    return reader.get_player_army_from_ui()
end

local function refresh_ui_now()
    ui.refresh_top_buttons(get_current_army())
end

local show_seq = 0

local function refresh_ui_with_settle()
    show_seq = show_seq + 1
    local my_seq = show_seq
    if not cm then
        refresh_ui_now()
        return
    end
    -- 等原版动画与各类宽屏/招募 UI Mod 在 0.25s 内把窗口定死后，一次性读取最终位置并绘制（绘制后不再移动）
    cm:callback(function()
        if my_seq ~= show_seq then return end
        ui.refresh_top_buttons(get_current_army())
    end, 0.25)
end

local function setup()
    local env = {
        cm = cm,
        core = core,
        cco = cco,
        common = common,
        effect = effect,
        find_uicomponent = find_uicomponent,
        UIComponent = UIComponent,
        out = out,
        debug_log = log,
    }
    reader.set_env(env)
    ui.set_env(env)
    recruiter.set_env(env)

    detect_language()
    store.load()

    ui.init({
        store = store,
        reader = reader,
        get_current_army = get_current_army,
        is_zh = function() return is_zh_flag end,
        on_apply_template = function(tpl)
            local ok_apply, err_apply = pcall(function()
                local army = get_current_army()
                recruiter.apply_template({
                    army = army,
                    tpl = tpl,
                    reader = reader,
                    is_zh = is_zh_flag,
                    on_status = function(msg)
                        ui.set_status(msg)
                    end,
                })
            end)
            if not ok_apply then
                log("on_apply_template ERROR: " .. tostring(err_apply))
                ui.set_status("Error: " .. tostring(err_apply))
            end
        end,
    })

    core:add_listener(
        "ArmyTemplates_CharacterSelected",
        "CharacterSelected",
        true,
        function(context)
            local ch = context:character()
            if ch and not ch:is_null_interface() then
                selected_char_cqi = ch:cqi()
            else
                selected_char_cqi = nil
            end
            recruiter.cancel()
            refresh_ui_with_settle()
        end,
        true
    )

    core:add_listener(
        "ArmyTemplates_CharacterDeselected",
        "CharacterDeselected",
        true,
        function()
            selected_char_cqi = nil
            show_seq = show_seq + 1
            recruiter.cancel()
            ui.hide_top_buttons()
            ui.close_all_dialogs()
        end,
        true
    )

    core:add_listener(
        "ArmyTemplates_PanelOpened",
        "PanelOpenedCampaign",
        function(context)
            local name = context.string
            return name == "units_panel" or name == "units_recruitment" or name == "mercenary_recruitment"
        end,
        function(context)
            if context.string == "mercenary_recruitment" then
                show_seq = show_seq + 1
                ui.hide_top_buttons()
            else
                refresh_ui_with_settle()
            end
        end,
        true
    )

    core:add_listener(
        "ArmyTemplates_RecruitBtnClick",
        "ComponentLClickUp",
        function(context)
            local id = context.string
            return id == "button_recruitment"
                or id == "button_hire_renown"
                or id == "button_allied_recruitment"
                or id == "button_mercenaries"
                or id == "button_raise_dead"
        end,
        function(context)
            if context.string == "button_recruitment" then
                refresh_ui_with_settle()
            else
                show_seq = show_seq + 1
                ui.hide_top_buttons()
            end
        end,
        true
    )

    core:add_listener(
        "ArmyTemplates_PanelClosed",
        "PanelClosedCampaign",
        function(context)
            local name = context.string
            return name == "units_panel" or name == "units_recruitment" or name == "mercenary_recruitment"
        end,
        function(context)
            show_seq = show_seq + 1
            recruiter.cancel()
            ui.hide_top_buttons()
            if context.string == "units_panel" then
                ui.close_all_dialogs()
            end
        end,
        true
    )

    -- 1. 独立关闭监听（与删除/招募彻底隔离，绝不被阻断）
    core:add_listener(
        "ArmyTemplates_CloseClick",
        "ComponentLClickUp",
        function(context)
            local id = context.string
            return id == "at_save_close" or id == "at_save_cancel" or id == "at_list_close"
        end,
        function(context)
            pcall(function()
                recruiter.cancel()
                ui.handle_close(context.string)
            end)
        end,
        true
    )

    -- 2. 独立删除监听
    core:add_listener(
        "ArmyTemplates_DeleteClick",
        "ComponentLClickUp",
        function(context)
            return type(context.string) == "string" and context.string:sub(1, 7) == "at_del_"
        end,
        function(context)
            local ok_d, err_d = pcall(function()
                ui.handle_delete(context.string)
            end)
            if not ok_d then
                log("handle_delete ERROR: " .. tostring(err_d))
            end
        end,
        true
    )

    -- 3. 独立招募监听
    core:add_listener(
        "ArmyTemplates_ApplyClick",
        "ComponentLClickUp",
        function(context)
            return type(context.string) == "string" and context.string:sub(1, 9) == "at_apply_"
        end,
        function(context)
            local ok_a, err_a = pcall(function()
                ui.handle_apply(context.string)
            end)
            if not ok_a then
                log("handle_apply ERROR: " .. tostring(err_a))
            end
        end,
        true
    )

    -- 4. 弹窗开关与保存确认监听
    core:add_listener(
        "ArmyTemplates_DialogClick",
        "ComponentLClickUp",
        function(context)
            local id = context.string
            return id == "at_btn_save_template" or id == "at_btn_open_templates" or id == "at_save_confirm"
        end,
        function(context)
            local ok_c, err_c = pcall(function()
                ui.handle_dialog_action(context.string)
            end)
            if not ok_c then
                log("handle_dialog_action ERROR (" .. tostring(context.string) .. "): " .. tostring(err_c))
            end
        end,
        true
    )

    log("初始化完成 (zh=" .. tostring(is_zh_flag) .. ")")
end

cm:add_first_tick_callback(function()
    setup()
end)
