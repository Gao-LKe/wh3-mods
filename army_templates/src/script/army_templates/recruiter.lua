-- script/army_templates/recruiter.lua
-- 鲁棒一键招募引擎：不可招募拦截、自动打开招募栏、差额计算、本地优先/全局兜底异步下单

local M = {}

local cm, core, cco, find_uicomponent, UIComponent, out, debug_log

function M.set_env(env)
    cm = env.cm
    core = env.core
    cco = env.cco
    find_uicomponent = env.find_uicomponent
    UIComponent = env.UIComponent
    out = env.out
    debug_log = env.debug_log
end

local STEP_DELAY_MS = 100
local OPEN_DELAY_MS = 200

local active_session_id = 0

local function log(msg)
    if debug_log then
        debug_log("[Recruiter] " .. tostring(msg))
    elseif out then
        out("ArmyTemplates[Recruiter]: " .. tostring(msg))
    end
end

local function defer(fn, delay_ms)
    local ms = delay_ms or 0
    if core and core.get_tm then
        local ok = pcall(function()
            core:get_tm():real_callback(fn, ms)
        end)
        if ok then return end
    end
    if cm and cm.callback then
        pcall(function()
            cm:callback(fn, math.max(0.05, ms / 1000))
        end)
    end
end

local function safe_call(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

local function get_recruitment_button()
    local root = core and core:get_ui_root()
    if not root then return nil end
    local btn = find_uicomponent(
        root, "hud_campaign", "hud_center_docker", "hud_center",
        "small_bar", "button_subpanel_parent", "button_subpanel",
        "button_group_army", "button_recruitment"
    )
    if btn then return btn end
    return find_uicomponent(root, "button_recruitment")
end

local function get_recruitment_options()
    local root = core and core:get_ui_root()
    if not root then return nil end
    local units_panel = find_uicomponent(root, "units_panel")
    if not units_panel then return nil end
    local main_panel = find_uicomponent(units_panel, "main_units_panel") or units_panel
    return find_uicomponent(main_panel, "recruitment_docker", "recruitment_options")
end

local function is_recruitment_panel_open()
    local ro = get_recruitment_options()
    if not ro or not safe_call(function() return ro:Visible() end) then
        return false
    end
    local lb = find_uicomponent(ro, "recruitment_listbox")
    return lb ~= nil and safe_call(function() return lb:Visible() end) == true
end

local function get_card_unit_key(card)
    if not card or not card.GetContextObjectId then return nil end
    local ctx_id = safe_call(function() return card:GetContextObjectId("CcoMainUnitRecord") end)
    if not ctx_id or ctx_id == "" then return nil end
    if cco then
        local key = safe_call(function()
            local rec = cco("CcoMainUnitRecord", ctx_id)
            if rec then return rec:Call("Key") end
            return nil
        end)
        if type(key) == "string" and key ~= "" and not key:match("^cco %(") then
            return key
        end
    end
    return tostring(ctx_id)
end

local function is_card_recruitable(card)
    if not card or not safe_call(function() return card:Visible() end) then
        return false
    end
    local state = safe_call(function() return card:CurrentState() end) or ""
    if state == "inactive" or state == "locked" or state == "disabled" then
        return false
    end
    local locked_icon = find_uicomponent(card, "icon_locked")
    if locked_icon and safe_call(function() return locked_icon:Visible() end) then
        return false
    end
    return true
end

-- 在 recruitment_listbox 下收集指定 unit_key 的可点击卡片（本地优先，全局其次）
-- 仅对真正的兵牌卡片（recruitment_item 或 list_box 下的兵牌）调用 GetContextObjectId，绝不对容器/滑块节点调用
local SKIP_SUBTREES = {
    hslider = true,
    vslider = true,
    header = true,
    title_docker = true,
    title_plaque = true,
    footer = true,
    frame = true,
    better_recruit_filter_bar = true,
}

local function find_cards_for_unit(target_key)
    local ro = get_recruitment_options()
    if not ro or not safe_call(function() return ro:Visible() end) then
        return {}
    end
    local listbox = find_uicomponent(ro, "recruitment_listbox")
    if not listbox or not safe_call(function() return listbox:Visible() end) then
        return {}
    end

    local found = {}

    local function scan(node, in_global, parent_id, depth)
        if not node or depth > 24 then return end
        if not safe_call(function() return node:Visible() end) then
            return
        end
        local raw_id = safe_call(function() return node:Id() end) or ""
        local nid = raw_id:lower()

        if SKIP_SUBTREES[nid] or nid:sub(1, 16) == "dont_recruit_ov_" then
            return
        end

        -- 避免使用 str:find（防止被其他 Mod 污染），统一使用 str:match
        local is_glob = in_global or (nid:match("global") ~= nil)

        local is_card_candidate = (nid == "recruitment_item")
            or (nid:match("_recruitable") ~= nil)
            or (parent_id == "list_box" and nid ~= "list_clip" and nid ~= "list_box"
                and nid:match("pool") == nil and nid:match("list") == nil
                and nid:match("slider") == nil and nid:match("header") == nil)

        if is_card_candidate then
            local uk = get_card_unit_key(node)
            if uk then
                if uk == target_key and is_card_recruitable(node) then
                    local ok_p, _, y = pcall(function() return node:Position() end)
                    table.insert(found, {
                        card = node,
                        is_global = is_glob,
                        y = (ok_p and tonumber(y)) or 0,
                    })
                end
                return
            end
        end

        local count = safe_call(function() return node:ChildCount() end) or 0
        for i = 0, count - 1 do
            local addr = node:Find(i)
            local child = addr and UIComponent(addr)
            if child then
                scan(child, is_glob, nid, depth + 1)
            end
        end
    end

    scan(listbox, false, "recruitment_options", 0)

    table.sort(found, function(a, b)
        if a.is_global ~= b.is_global then
            return not a.is_global
        end
        return a.y < b.y
    end)

    return found
end

function M.cancel()
    active_session_id = active_session_id + 1
end

-- 入口：对当前军队应用模板
-- opts = { army, tpl, reader, is_zh, on_status }
function M.apply_template(opts)
    local army = opts.army
    local tpl = opts.tpl
    local reader = opts.reader
    local is_zh = opts.is_zh
    local on_status = opts.on_status or function() end

    local function T(zh, en)
        return is_zh and zh or en
    end

    log("apply_template entered")
    if not army or not army.mf or army.mf:is_null_interface() then
        log("apply_template aborted: invalid army")
        on_status(T("未选中有效的己方野战军队", "No valid player field army selected"))
        return
    end

    -- 1. 计算差额（使用纯安全的 mf:unit_list()，不碰 units_panel->units）
    local effective = reader.read_effective_counts(army.mf)
    local todo_queue = {}
    for _, item in ipairs(tpl.units) do
        local have = effective.counts[item.key] or 0
        local need = item.count - have
        for _ = 1, need do
            table.insert(todo_queue, item.key)
        end
    end

    log(string.format("apply_template '%s': existing=%d todo=%d",
        tostring(tpl.name), effective.existing_total, #todo_queue))

    if #todo_queue == 0 then
        on_status(T("当前军队已满足该模板，无需补招", "Army already matches template"))
        return
    end

    -- 2. 检查当前是否可招募（鲁棒拦截敌方领土、海上、不可招募姿态等）
    local panel_open = is_recruitment_panel_open()
    if not panel_open then
        local btn = get_recruitment_button()
        if not btn or not safe_call(function() return btn:Visible() end) then
            on_status(T("当前军队无法打开招募栏（可能位于不可招募状态）", "Cannot open recruitment panel for this army"))
            return
        end
        local state = safe_call(function() return btn:CurrentState() end) or ""
        if state == "inactive" or state == "locked" or state == "disabled" then
            on_status(T("当前不可招募（可能位于敌方领土、海上或处于不可招募姿态）",
                        "Cannot recruit right now (enemy territory, at sea, or invalid stance)"))
            return
        end
    end

    -- 开启新会话（自动取消之前的未完成任务）
    active_session_id = active_session_id + 1
    local my_session = active_session_id

    local recruited_count = 0
    local skipped_count = 0
    local failed_keys = {} -- { [unit_key] = true } 已确认本轮点不动的兵种跳过重复尝试
    local idx = 1

    local function finish()
        if my_session ~= active_session_id then return end
        if recruited_count > 0 and skipped_count == 0 then
            on_status(T(
                string.format("完成：已加入招募队列 %d 队", recruited_count),
                string.format("Done: queued %d unit(s)", recruited_count)
            ))
        elseif recruited_count > 0 and skipped_count > 0 then
            on_status(T(
                string.format("已加入队列 %d 队，尚缺 %d 队（槽位/资金/建筑不足或已满编）", recruited_count, skipped_count),
                string.format("Queued %d, %d missing (slots/funds/buildings/cap)", recruited_count, skipped_count)
            ))
        else
            on_status(T(
                "未能招募任何兵种（可能资金/槽位/建筑不足，或当前区域无对应兵种）",
                "Could not recruit any units (insufficient funds/slots/buildings)"
            ))
        end
        log(string.format("Template '%s' done: recruited=%d skipped=%d", tpl.name, recruited_count, skipped_count))
    end

    local function step(try_global_only)
        if my_session ~= active_session_id then return end

        if idx > #todo_queue then
            finish()
            return
        end

        if not is_recruitment_panel_open() then
            on_status(T("招募栏已关闭，已停止自动招募", "Recruitment panel closed; stopped"))
            return
        end

        local uk = todo_queue[idx]
        if failed_keys[uk] then
            skipped_count = skipped_count + 1
            idx = idx + 1
            step(false)
            return
        end

        local candidates = find_cards_for_unit(uk)
        local chosen = nil
        local has_global_fallback = false
        for _, entry in ipairs(candidates) do
            if try_global_only then
                if entry.is_global then
                    chosen = entry
                    break
                end
            else
                if not chosen then
                    chosen = entry
                elseif entry.is_global then
                    has_global_fallback = true
                end
            end
        end

        if not chosen then
            log(string.format("step[%d/%d] uk=%s NO recruitable card found (candidates=%d)",
                idx, #todo_queue, uk, #candidates))
            failed_keys[uk] = true
            skipped_count = skipped_count + 1
            idx = idx + 1
            step(false)
            return
        end

        local before_treasury = safe_call(function() return army.faction:treasury() end) or 0
        local clicked = safe_call(function()
            chosen.card:SimulateLClick()
            return true
        end)

        log(string.format("step[%d/%d] uk=%s global=%s clicked=%s before_gold=%d",
            idx, #todo_queue, uk, tostring(chosen.is_global), tostring(clicked), before_treasury))

        if not clicked then
            if not try_global_only and not chosen.is_global and has_global_fallback then
                step(true)
            else
                failed_keys[uk] = true
                skipped_count = skipped_count + 1
                idx = idx + 1
                step(false)
            end
            return
        end

        defer(function()
            if my_session ~= active_session_id then return end
            local after_treasury = safe_call(function() return army.faction:treasury() end) or before_treasury
            local progressed = (after_treasury < before_treasury)
            log(string.format("  after_gold=%d progressed=%s", after_treasury, tostring(progressed)))
            if progressed then
                recruited_count = recruited_count + 1
                idx = idx + 1
                step(false)
            else
                -- 点击后未扣费：若刚才试的是本地卡且存在全局卡，则回退尝试全局招募
                if not try_global_only and not chosen.is_global and has_global_fallback then
                    step(true)
                else
                    failed_keys[uk] = true
                    skipped_count = skipped_count + 1
                    idx = idx + 1
                    step(false)
                end
            end
        end, STEP_DELAY_MS)
    end

    on_status(T(
        string.format("正在按模板补招（共需 %d 队）...", #todo_queue),
        string.format("Recruiting from template (%d needed)...", #todo_queue)
    ))

    -- 用 real_callback(..., 10)（>0ms）确保真正异步跳出当前 ComponentLClickUp 同步栈
    if panel_open then
        defer(function()
            local ok_s, err_s = pcall(function() step(false) end)
            if not ok_s then
                log("step ERROR: " .. tostring(err_s))
                on_status("Error: " .. tostring(err_s))
            end
        end, 10)
    else
        defer(function()
            if my_session ~= active_session_id then return end
            local btn = get_recruitment_button()
            safe_call(function() btn:SimulateLClick() end)
            defer(function()
                if my_session ~= active_session_id then return end
                if not is_recruitment_panel_open() then
                    on_status(T("无法打开招募栏（当前可能处于不可招募状态）", "Failed to open recruitment panel"))
                    return
                end
                local ok_s, err_s = pcall(function() step(false) end)
                if not ok_s then
                    log("step ERROR: " .. tostring(err_s))
                    on_status("Error: " .. tostring(err_s))
                end
            end, OPEN_DELAY_MS)
        end, 10)
    end
end

return M
