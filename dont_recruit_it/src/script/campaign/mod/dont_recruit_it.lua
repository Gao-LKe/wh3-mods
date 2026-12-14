-- dont_recruit_it.lua
-- 《我不想招募它》 - 招募栏兵种隐藏管理 Mod (MVP: 本地招募 + 全局招募)
-- 机制：
--   1. 在 recruitment_options -> title_docker -> button_holder 注入“管理隐藏”切换按钮（不覆写原版 twui.xml）
--   2. 正常模式：将隐藏列表中的 recruitment_item 设为不可见并触发布局重排
--   3. 管理模式：显示全部卡片并覆盖透明交互遮罩（拦截点击防止误招募），点击卡片遮罩即时切换隐藏/显示
--   4. 跨存档持久化：读写游戏根目录 dont_recruit_it_hidden.txt（辅以存档内备份）

local LOG_PREFIX = "DontRecruitIt: "
local CONFIG_FILE = "dont_recruit_it_hidden.txt"

local MANAGE_BTN_ID = "dont_recruit_manage_btn"
local SIDE_BAR_ID = "wh3_recruit_side_bar"
local SIDE_BAR_TEMPLATE = "ui/campaign ui/dont_recruit_side_bar.twui.xml"
local EYE_ICON_PATH = "ui/dont_recruit_it/icon_eye.png"
local SIDE_BAR_H = 40
local SIDE_BAR_BTN_SIZE = 30
local SIDE_BAR_OFFSET_X = -72
local SIDE_BAR_OFFSET_Y = 8
local SIDE_BAR_ORDER = {
    MANAGE_BTN_ID,
    "at_btn_save_template",
    "at_btn_open_templates",
}
local OVERLAY_PREFIX = "dont_recruit_ov_"
local OVERLAY_TEMPLATE = "ui/campaign ui/dont_recruit_card_overlay.twui.xml"

-- ============================================================
-- 状态变量
-- ============================================================
local hidden_units = {}       -- { [unit_key] = true }
local manage_mode = false
local hidden_by_us = {}       -- { [card_identity] = true } 仅记录本 Mod 隐藏的卡片，避免干扰其他筛选 Mod
local overlay_registry = {}   -- { [overlay_id] = { overlay = uic, card = uic, unit_key = string } }
local overlay_seq = 0
local is_zh = false
local current_panel_hidden_count = 0

local function log(msg)
    out(LOG_PREFIX .. tostring(msg))
end

-- ============================================================
-- 语言与文案
-- ============================================================
local function detect_language()
    is_zh = false
    if common and common.get_context_value then
        local ok, lang = pcall(function()
            return common.get_context_value("LocLanguage")
        end)
        if ok and lang then
            local upper = string.upper(tostring(lang))
            if upper == "CN" or upper == "ZH" or upper == "ZH_CN" or upper == "ZH-CN" or upper == "CHINESE" then
                is_zh = true
            end
        end
    end
end

local function count_hidden_units()
    local n = 0
    for _ in pairs(hidden_units) do
        n = n + 1
    end
    return n
end

local function get_manage_btn_tooltip()
    return ""
end

local function get_overlay_tooltip(unit_key, unit_name)
    if type(unit_name) == "string" and unit_name ~= "" then
        return unit_name
    end
    return tostring(unit_key or "")
end

-- ============================================================
-- 跨存档持久化（游戏根目录纯文本文件，零存档触碰）
-- ============================================================
local function load_hidden_from_file()
    if not io or not io.open then
        log("io.open 不可用，跳过文件读取")
        return false
    end
    local ok, loaded = pcall(function()
        local f = io.open(CONFIG_FILE, "r")
        if not f then return nil end
        local result = {}
        local first_line = true
        for line in f:lines() do
            if first_line then
                -- 剥离可能的 UTF-8 BOM（兼容 Windows 记事本手动编辑）
                line = line:gsub("^\239\187\191", "")
                first_line = false
            end
            local trimmed = line:match("^%s*(.-)%s*$")
            if trimmed and trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
                result[trimmed] = true
            end
        end
        f:close()
        return result
    end)
    if ok and loaded then
        hidden_units = loaded
        log("已从文件加载隐藏列表: " .. CONFIG_FILE .. " (" .. count_hidden_units() .. " 项)")
        return true
    end
    return false
end

local function save_hidden_to_file()
    if not io or not io.open then
        log("io.open 不可用，无法写入跨存档文件")
        return false
    end
    local ok, err = pcall(function()
        local keys = {}
        for k, v in pairs(hidden_units) do
            if v then table.insert(keys, k) end
        end
        table.sort(keys)
        local f = assert(io.open(CONFIG_FILE, "w"))
        f:write("# DontRecruitIt hidden unit keys (one unit_key per line)\n")
        for _, k in ipairs(keys) do
            f:write(k .. "\n")
        end
        f:close()
    end)
    if not ok then
        log("写入配置文件失败: " .. tostring(err))
        return false
    end
    return true
end

-- ============================================================
-- UI 定位与卡片识别（MVP：本地招募 + 全局招募）
-- ============================================================
local function get_recruitment_options()
    local units_panel = find_uicomponent(core:get_ui_root(), "units_panel")
    if not units_panel then return nil end
    local main_units_panel = find_uicomponent(units_panel, "main_units_panel")
    local search_root = main_units_panel or units_panel
    return find_uicomponent(search_root, "recruitment_docker", "recruitment_options")
end

local function get_recruitment_listbox()
    local recruitment_options = get_recruitment_options()
    if not recruitment_options then return nil, nil end
    local listbox = find_uicomponent(recruitment_options, "recruitment_listbox")
    return listbox, recruitment_options
end

local function get_component_identity(uic)
    if not uic then return nil end
    if uic.Address then
        local ok, addr = pcall(function() return uic:Address() end)
        if ok and addr then return tostring(addr) end
    end
    return tostring(uic)
end

local ctx_to_key_cache = {}

local function get_card_unit_key(card)
    if not card or not card.GetContextObjectId then return nil end
    local ok, ctx_id = pcall(function()
        return card:GetContextObjectId("CcoMainUnitRecord")
    end)
    if not ok or not ctx_id or ctx_id == "" then
        return nil
    end

    local cached = ctx_to_key_cache[ctx_id]
    if cached ~= nil then
        return cached
    end

    -- 优先通过 CCO 读取标准 Key，若不可用则直接回退 ctx_id
    local resolved = tostring(ctx_id)
    local ok_key, key = pcall(function()
        local rec = cco("CcoMainUnitRecord", ctx_id)
        if rec then return rec:Call("Key") end
        return nil
    end)
    if ok_key and type(key) == "string" and key ~= "" and not key:match("^cco %(") then
        resolved = key
    end
    ctx_to_key_cache[ctx_id] = resolved
    return resolved
end

local function get_card_unit_name(card, unit_key)
    if card and card.GetContextObjectId then
        local ok_id, ctx_id = pcall(function()
            return card:GetContextObjectId("CcoMainUnitRecord")
        end)
        if ok_id and ctx_id and ctx_id ~= "" then
            local ok_name, name = pcall(function()
                local rec = cco("CcoMainUnitRecord", ctx_id)
                if rec then return rec:Call("Name") end
                return nil
            end)
            if ok_name and type(name) == "string" and name ~= "" and not name:match("^cco %(") then
                return name
            end
        end
    end

    if common and common.get_localised_string and unit_key and unit_key ~= "" then
        local ok_loc, loc_name = pcall(function()
            return common.get_localised_string("land_units_onscreen_name_" .. tostring(unit_key))
        end)
        if ok_loc and type(loc_name) == "string" and loc_name ~= "" then
            return loc_name
        end
    end

    return tostring(unit_key or "")
end

local function is_recruitment_card(uic)
    if not uic then return false end
    local id = uic:Id() or ""
    if id == "recruitment_item" then return true end
    return get_card_unit_key(uic) ~= nil
end

local function is_uic_visible(uic)
    if not uic or not uic.Visible then return false end
    local ok, vis = pcall(function() return uic:Visible() end)
    return ok and vis == true
end

-- 精确白名单：判断当前 mercenary_display 是否为精英部队（Regiments of Renown）
local function get_renown_header_texts()
    local allowed = {
        ["精英部队"] = true,
        ["Regiments of Renown"] = true,
    }
    if common and common.get_localised_string then
        local keys = {
            "ui_text_replacements_localised_text_regiments_of_renown_header",
            "uied_component_texts_localised_string_tx_recruitment_options_Renown_Text_29002b",
        }
        for _, k in ipairs(keys) do
            local ok, val = pcall(function() return common.get_localised_string(k) end)
            if ok and type(val) == "string" and val ~= "" then
                allowed[val] = true
            end
        end
    end
    return allowed
end

-- 严格白名单：仅返回当前处于可见状态的目标招募区：
--   1. 正常招募（recruitment_listbox 可见）
--   2. 精英招募（mercenary_display 可见，且标题 state 为 "Renown"，
--      或 state 为 "Available Mercenaries" 且标题文本精确匹配原版精英部队本地化标题）
local function get_active_managed_roots(recruitment_options)
    local roots = {}
    if not recruitment_options then return roots end

    local normal_box = find_uicomponent(recruitment_options, "recruitment_listbox")
    if is_uic_visible(normal_box) then
        table.insert(roots, normal_box)
    end

    local merc_display = find_uicomponent(recruitment_options, "mercenary_display")
    if is_uic_visible(merc_display) then
        local tx_title = find_uicomponent(recruitment_options, "title_docker", "title_plaque", "tx_recruitment_options")
        if tx_title and tx_title.CurrentState then
            local ok_st, state_name = pcall(function() return tx_title:CurrentState() end)
            if ok_st and state_name == "Renown" then
                table.insert(roots, merc_display)
            elseif ok_st and state_name == "Available Mercenaries" and tx_title.GetStateText then
                local ok_txt, title_text = pcall(function() return tx_title:GetStateText() end)
                if ok_txt and type(title_text) == "string" and title_text ~= "" then
                    local allowed_titles = get_renown_header_texts()
                    if allowed_titles[title_text] then
                        table.insert(roots, merc_display)
                    end
                end
            end
        end
    end

    return roots
end

local SKIP_SUBTREE_IDS = {
    hslider = true,
    vslider = true,
    title_docker = true,
    buttons_holder = true,
    button_holder = true,
    header = true,
}

local function collect_recruitment_cards(managed_roots)
    local cards = {}
    local card_list_boxes = {}
    if not managed_roots or #managed_roots == 0 then
        return cards, card_list_boxes
    end

    local function search(uic, depth, parent_uic, grand_parent_uic, parent_is_list)
        if not uic or depth > 24 then return end
        local id = uic:Id() or ""

        if SKIP_SUBTREE_IDS[id]
            or id:sub(1, #OVERLAY_PREFIX) == OVERLAY_PREFIX
            or id:sub(1, 3) == "dy_"
            or id:sub(1, 3) == "tx_"
            or id:sub(1, 5) == "icon_"
            or id:sub(1, 7) == "button_" then
            return
        end

        -- 仅对 recruitment_item / *unit_card* 或列表直接子项做卡片检测，避免对非卡片容器调 GetContextObjectId
        local is_card = (id == "recruitment_item")
            or (id:match("unit_card") ~= nil)
            or (parent_is_list and is_recruitment_card(uic))
        if is_card then
            local box_key = parent_uic and get_component_identity(parent_uic) or nil
            table.insert(cards, { card = uic, box_key = box_key })
            if parent_uic and box_key and not card_list_boxes[box_key] then
                local list_clip = grand_parent_uic
                local listview = nil
                if list_clip and list_clip.Parent then
                    local ok_p, lv_addr = pcall(function() return list_clip:Parent() end)
                    if ok_p and lv_addr then
                        listview = UIComponent(lv_addr)
                    end
                end
                card_list_boxes[box_key] = {
                    list_box = parent_uic,
                    list_clip = list_clip,
                    listview = listview,
                }
            end
            return
        end

        if depth > 0 and not is_uic_visible(uic) then
            return
        end

        local child_count = uic:ChildCount() or 0
        local is_list = (id == "list_box") or (id:match("list$") ~= nil)
        for i = 0, child_count - 1 do
            local child = UIComponent(uic:Find(i))
            if child then search(child, depth + 1, uic, parent_uic, is_list) end
        end
    end

    for _, root in ipairs(managed_roots) do
        search(root, 0, nil, nil, false)
    end
    return cards, card_list_boxes
end

-- 仅重排实际发生卡片显隐变动的 list_box 及其 listview（不做整板外层 Layout）
local function layout_single_box(info, include_parent)
    local lb = info and info.list_box
    if not lb then return end
    pcall(function()
        lb:SetCanResizeWidth(true)
        lb:Layout()
    end)

    -- 若内容收缩后滚动位置越界或一屏已足够显示，复位 list_box 避免停留在右侧空白区
    local clip = info.list_clip
    if clip then
        local ok_pos, lb_x, lb_y = pcall(function() return lb:Position() end)
        local ok_bnd, lb_w, _ = pcall(function() return lb:Bounds() end)
        local ok_clp, clip_x, _ = pcall(function() return clip:Position() end)
        local ok_clb, clip_w, _ = pcall(function() return clip:Bounds() end)
        if ok_pos and ok_bnd and ok_clp and ok_clb and lb_x and lb_w and clip_x and clip_w then
            if lb_w <= clip_w then
                if math.abs(lb_x - clip_x) > 1 then
                    pcall(function() lb:MoveTo(clip_x, lb_y) end)
                end
            else
                local min_x = clip_x + clip_w - lb_w
                if lb_x < min_x then
                    pcall(function() lb:MoveTo(min_x, lb_y) end)
                end
            end
        end
    end

    if info.listview then
        if include_parent then
            -- listview 自身宽高未变时 C++ 不会重算 hslider 最大滚动范围；1px 抖动强制触发 OnResized 同步滚动条上限
            local ok_lv, lvw, lvh = pcall(function() return info.listview:Bounds() end)
            if ok_lv and lvw and lvh and lvw > 10 and lvh > 10 then
                pcall(function()
                    info.listview:SetCanResizeWidth(true)
                    info.listview:Resize(lvw - 1, lvh)
                    info.listview:Resize(lvw, lvh)
                end)
            end
        end
        pcall(function() info.listview:Layout() end)
    end
end

local function fit_dirty_list_boxes(card_list_boxes, dirty_boxes, expand_refresh)
    local touched = {}
    for box_key in pairs(dirty_boxes or {}) do
        local info = card_list_boxes and card_list_boxes[box_key]
        if info and info.list_box then
            layout_single_box(info, expand_refresh)
            table.insert(touched, info)
        end
    end
    -- 管理模式把隐藏卡片重新展开时，下一帧补一次 list_box + listview 重排，确保 hslider 更新完整滚动范围
    if expand_refresh and #touched > 0 and cm and cm.real_callback then
        cm:real_callback(function()
            for _, info in ipairs(touched) do
                layout_single_box(info, true)
            end
        end, 10)
    end
end

-- ============================================================
-- 卡片遮罩管理（管理模式下拦截左键，防止误招募）
-- ============================================================
local function clear_all_overlays()
    for _, entry in pairs(overlay_registry) do
        if entry.overlay then
            pcall(function() entry.overlay:Destroy() end)
        end
    end
    overlay_registry = {}
end

local function style_overlay(overlay, unit_key, unit_name)
    local is_hidden = hidden_units[unit_key] == true
    local target_state = is_hidden and "hidden" or "visible"
    pcall(function() overlay:SetState(target_state) end)
    pcall(function() overlay:SetTooltipText(get_overlay_tooltip(unit_key, unit_name), true) end)
end

local function fit_overlay_to_card(overlay, card)
    local ok, w, h = pcall(function() return card:Bounds() end)
    if ok and w and h and w > 0 and h > 0 then
        pcall(function() overlay:SetCanResizeWidth(true) end)
        pcall(function() overlay:SetCanResizeHeight(true) end)
        pcall(function() overlay:Resize(w, h) end)
        pcall(function() overlay:SetDockingPoint(5) end) -- Center
        pcall(function() overlay:SetDockOffset(0, 0) end)
    end
    pcall(function() overlay:SetVisible(true) end)
    pcall(function() overlay:SetInteractive(true) end)
end

local function attach_overlay_to_card(card, unit_key)
    -- 清理该卡片上可能残留的旧遮罩
    local child_count = card:ChildCount() or 0
    for i = child_count - 1, 0, -1 do
        local child = UIComponent(card:Find(i))
        if child then
            local cid = child:Id() or ""
            if cid:sub(1, #OVERLAY_PREFIX) == OVERLAY_PREFIX then
                pcall(function() child:Destroy() end)
            end
        end
    end

    overlay_seq = overlay_seq + 1
    local ov_id = OVERLAY_PREFIX .. tostring(overlay_seq)
    local ok, ov_addr = pcall(function()
        return card:CreateComponent(ov_id, OVERLAY_TEMPLATE)
    end)
    if not ok or not ov_addr then
        log("创建卡片遮罩失败: " .. tostring(unit_key))
        return
    end

    local overlay = UIComponent(ov_addr)
    if not overlay then return end

    local unit_name = get_card_unit_name(card, unit_key)
    fit_overlay_to_card(overlay, card)
    style_overlay(overlay, unit_key, unit_name)
    overlay_registry[ov_id] = {
        overlay = overlay,
        card = card,
        unit_key = unit_key,
        unit_name = unit_name,
    }
end

-- ============================================================
-- 共享顶栏右侧工具栏（挂 title_docker，原生右上角停靠）
-- ============================================================
local function set_bar_fixed_size(uic, w, h)
    if not uic then return end
    pcall(function()
        uic:SetCanResizeWidth(true)
        uic:SetCanResizeHeight(true)
        uic:Resize(w, h)
        uic:SetCanResizeWidth(false)
        uic:SetCanResizeHeight(false)
    end)
end

local function get_title_docker(recruitment_options)
    local ro = recruitment_options or get_recruitment_options()
    if not ro then return nil end
    return find_uicomponent(ro, "title_docker")
end

local function relayout_shared_sidebar(bar)
    if not bar then return end
    local visible_btns = {}
    for _, bid in ipairs(SIDE_BAR_ORDER) do
        local b = find_uicomponent(bar, bid)
        if b and is_uic_visible(b) then
            table.insert(visible_btns, b)
        end
    end
    local n = #visible_btns
    if n == 0 then
        pcall(function() bar:SetVisible(false) end)
        return
    end
    local w = 8 + n * SIDE_BAR_BTN_SIZE + (n - 1) * 8 + 8
    set_bar_fixed_size(bar, w, SIDE_BAR_H)
    for i, b in ipairs(visible_btns) do
        pcall(function()
            b:SetDockingPoint(1)
            b:SetDockOffset(8 + (i - 1) * (SIDE_BAR_BTN_SIZE + 8), 5)
            b:PropagatePriority(145)
        end)
    end
    pcall(function() bar:SetVisible(true) end)
end

local function get_or_create_shared_sidebar(recruitment_options, allow_create)
    local td = get_title_docker(recruitment_options)
    if not td then return nil end
    local bar = find_uicomponent(td, SIDE_BAR_ID)
    if not bar and allow_create then
        local ok, addr = pcall(function()
            return td:CreateComponent(SIDE_BAR_ID, SIDE_BAR_TEMPLATE)
        end)
        if ok and addr then
            bar = UIComponent(addr)
            if bar then
                pcall(function() bar:SetState("sidebar") end)
                set_bar_fixed_size(bar, 46, SIDE_BAR_H)
                pcall(function()
                    bar:SetDockingPoint(3) -- Top Right
                    bar:SetDockOffset(SIDE_BAR_OFFSET_X, SIDE_BAR_OFFSET_Y)
                    bar:SetInteractive(false)
                    bar:PropagatePriority(140)
                end)
            end
        end
    end
    return bar
end

local ensure_manage_button

local function update_manage_button_visual(show_button)
    local td = get_title_docker()
    if not td then return end
    local bar = find_uicomponent(td, SIDE_BAR_ID)
    if not bar then return end
    local btn = find_uicomponent(bar, MANAGE_BTN_ID)
    if not btn then return end

    if show_button ~= nil then
        pcall(function() btn:SetVisible(show_button) end)
    end
    pcall(function()
        btn:SetTooltipText(get_manage_btn_tooltip(), true)
    end)
    pcall(function()
        if manage_mode then
            btn:SetState("selected")
        else
            btn:SetState("active")
        end
    end)
    relayout_shared_sidebar(bar)
end

local function hide_manage_button()
    local td = get_title_docker()
    if not td then return end
    local bar = find_uicomponent(td, SIDE_BAR_ID)
    if not bar then return end
    local btn = find_uicomponent(bar, MANAGE_BTN_ID)
    if btn then
        pcall(function() btn:SetVisible(false) end)
    end
    relayout_shared_sidebar(bar)
end

local apply_seq = 0
local cards_seq = 0

local function apply_cards_only()
    local recruitment_options = get_recruitment_options()
    if not recruitment_options or not is_uic_visible(recruitment_options) then
        return false
    end

    local managed_roots = get_active_managed_roots(recruitment_options)
    if #managed_roots == 0 then
        return false
    end

    local cards, card_list_boxes = collect_recruitment_cards(managed_roots)
    local hidden_here_keys = {}
    local dirty_boxes = {}
    local has_dirty = false

    if manage_mode then
        clear_all_overlays()
        for _, entry in ipairs(cards) do
            local card = entry.card
            local unit_key = get_card_unit_key(card)
            if unit_key then
                if hidden_units[unit_key] then
                    hidden_here_keys[unit_key] = true
                end
                local cid = get_component_identity(card)
                if hidden_units[unit_key] or (cid and hidden_by_us[cid]) then
                    if not is_uic_visible(card) then
                        pcall(function() card:SetVisible(true) end)
                        if entry.box_key then dirty_boxes[entry.box_key] = true end
                        has_dirty = true
                    end
                end
                local ok_vis, vis = pcall(function() return card:Visible() end)
                if not ok_vis or vis then
                    attach_overlay_to_card(card, unit_key)
                end
            end
        end
    else
        clear_all_overlays()
        for _, entry in ipairs(cards) do
            local card = entry.card
            local unit_key = get_card_unit_key(card)
            if unit_key then
                local cid = get_component_identity(card)
                if hidden_units[unit_key] then
                    hidden_here_keys[unit_key] = true
                    if is_uic_visible(card) then
                        pcall(function() card:SetVisible(false) end)
                        if entry.box_key then dirty_boxes[entry.box_key] = true end
                        has_dirty = true
                    end
                    if cid then hidden_by_us[cid] = true end
                elseif cid and hidden_by_us[cid] then
                    if not is_uic_visible(card) then
                        pcall(function() card:SetVisible(true) end)
                        if entry.box_key then dirty_boxes[entry.box_key] = true end
                        has_dirty = true
                    end
                    hidden_by_us[cid] = nil
                end
            end
        end
    end

    if has_dirty then
        fit_dirty_list_boxes(card_list_boxes, dirty_boxes, manage_mode)
    end

    local cur_count = 0
    for _ in pairs(hidden_here_keys) do cur_count = cur_count + 1 end
    current_panel_hidden_count = cur_count
    return true
end

local function apply_state()
    local recruitment_options = get_recruitment_options()
    if not recruitment_options or not is_uic_visible(recruitment_options) then
        if manage_mode then
            manage_mode = false
        end
        clear_all_overlays()
        hide_manage_button()
        return
    end

    local managed_roots = get_active_managed_roots(recruitment_options)
    if #managed_roots == 0 then
        -- 盟友招募、拉死、雇佣兵等非管辖招募池：隐藏管理按钮并清理遮罩
        if manage_mode then
            manage_mode = false
        end
        clear_all_overlays()
        hide_manage_button()
        return
    end

    apply_cards_only()
    ensure_manage_button()
    update_manage_button_visual(true)
end

local function schedule_cards_fast()
    cards_seq = cards_seq + 1
    local my_seq = cards_seq
    -- 0ms 当前帧立刻隐藏已有卡片
    apply_cards_only()
    -- 10ms 极短异步兜底（覆盖 PanelOpenedCampaign 当帧卡片尚未挂载完的情况）
    if cm and cm.real_callback then
        cm:real_callback(function()
            if my_seq ~= cards_seq then return end
            apply_cards_only()
        end, 10)
    elseif cm and cm.callback then
        cm:callback(function()
            if my_seq ~= cards_seq then return end
            apply_cards_only()
        end, 0.05)
    end
end

local function schedule_apply(delays)
    apply_seq = apply_seq + 1
    local my_seq = apply_seq
    local list = delays or { 0.25 }
    if cm and cm.callback then
        for _, d in ipairs(list) do
            cm:callback(function()
                if my_seq ~= apply_seq then return end
                apply_state()
            end, d)
        end
    else
        apply_state()
    end
end

-- ============================================================
-- 注入“管理隐藏（眼睛）”按钮到共享右侧工具栏 wh3_recruit_side_bar
-- ============================================================
ensure_manage_button = function()
    local recruitment_options = get_recruitment_options()
    if not recruitment_options then return nil end

    local bar = get_or_create_shared_sidebar(recruitment_options, true)
    if not bar then
        log("未找到或无法创建共享右侧工具栏")
        return nil
    end

    local btn = find_uicomponent(bar, MANAGE_BTN_ID)
    if not btn then
        local ok, addr = pcall(function()
            return bar:CreateComponent(MANAGE_BTN_ID, "ui/templates/round_extra_small_button_toggle.twui.xml")
        end)
        if not ok or not addr then
            ok, addr = pcall(function()
                return bar:CreateComponent(MANAGE_BTN_ID, "ui/templates/square_medium_button_toggle.twui.xml")
            end)
        end
        if ok and addr then
            btn = UIComponent(addr)
        end
    end

    if not btn then
        log("创建管理按钮失败")
        return nil
    end

    set_bar_fixed_size(btn, SIDE_BAR_BTN_SIZE, SIDE_BAR_BTN_SIZE)
    pcall(function()
        btn:SetImagePath(EYE_ICON_PATH, 0, false)
    end)
    pcall(function() btn:SetVisible(true) end)

    update_manage_button_visual(true)
    return btn
end

-- ============================================================
-- 交互事件处理
-- ============================================================
local function on_manage_button_clicked()
    manage_mode = not manage_mode
    log("切换管理模式 -> " .. tostring(manage_mode))
    apply_state()
end

local function on_overlay_clicked(ov_id)
    local entry = overlay_registry[ov_id]
    if not entry or not entry.unit_key then return end

    local key = entry.unit_key
    if hidden_units[key] then
        hidden_units[key] = nil
        log("取消隐藏: " .. key)
    else
        hidden_units[key] = true
        log("标记隐藏: " .. key)
    end

    save_hidden_to_file()

    -- 同步刷新本地与全局招募中所有同 unit_key 的遮罩外观，并重算当前栏隐藏数
    local hidden_here_keys = {}
    for _, item in pairs(overlay_registry) do
        if item.unit_key == key and item.overlay then
            style_overlay(item.overlay, key, item.unit_name)
        end
        if item.unit_key and hidden_units[item.unit_key] then
            hidden_here_keys[item.unit_key] = true
        end
    end
    local cur_count = 0
    for _ in pairs(hidden_here_keys) do cur_count = cur_count + 1 end
    current_panel_hidden_count = cur_count
    update_manage_button_visual()
end

local function on_units_panel_opened()
    manage_mode = false
    hidden_by_us = {}
    overlay_registry = {}
    detect_language()
    -- 拆拍：兵牌 0ms + 10ms 立即隐藏防闪现；右侧眼睛按钮继续等 0.25s 待窗口定型后与 army_templates 同拍绘制
    schedule_cards_fast()
    schedule_apply({ 0.25 })
end

local function on_units_panel_closed()
    apply_seq = apply_seq + 1
    cards_seq = cards_seq + 1
    clear_all_overlays()
    hide_manage_button()
    manage_mode = false
    hidden_by_us = {}
    overlay_registry = {}
end

-- ============================================================
-- 模块入口
-- ============================================================
cm:add_first_tick_callback(function()
    detect_language()
    load_hidden_from_file()

    core:add_listener(
        "dont_recruit_it_panel_opened",
        "PanelOpenedCampaign",
        function(context)
            return context.string == "units_panel"
                or context.string == "units_recruitment"
                or context.string == "mercenary_recruitment"
        end,
        function() on_units_panel_opened() end,
        true
    )

    core:add_listener(
        "dont_recruit_it_panel_closed",
        "PanelClosedCampaign",
        function(context)
            return context.string == "units_panel"
                or context.string == "units_recruitment"
                or context.string == "mercenary_recruitment"
        end,
        function() on_units_panel_closed() end,
        true
    )

    core:add_listener(
        "dont_recruit_it_char_deselected",
        "CharacterDeselected",
        true,
        function() on_units_panel_closed() end,
        true
    )

    -- 精确白名单：仅监听切换招募视图的按钮，不泛匹配 recruitment_item 等兵牌
    local RECRUIT_TAB_BUTTONS = {
        button_recruitment = true,
        button_mercenaries = true,
        button_allied_recruitment = true,
        button_raise_dead = true,
        button_hire_renown = true,
        button_hire_merc = true,
        button_hire_mercenary = true,
        button_hire_blessed = true,
        button_hire_imperial = true,
        button_hire_flesh_lab = true,
        button_hire_monster_pen = true,
        button_renown = true,
    }

    core:add_listener(
        "dont_recruit_it_click",
        "ComponentLClickUp",
        function(context)
            local id = context.string or ""
            return id == MANAGE_BTN_ID
                or id:sub(1, #OVERLAY_PREFIX) == OVERLAY_PREFIX
                or id:sub(1, 14) == "button_filter_"
                or RECRUIT_TAB_BUTTONS[id] == true
        end,
        function(context)
            local id = context.string or ""
            if id == MANAGE_BTN_ID then
                on_manage_button_clicked()
            elseif id:sub(1, #OVERLAY_PREFIX) == OVERLAY_PREFIX then
                on_overlay_clicked(id)
            elseif id:sub(1, 14) == "button_filter_" then
                -- 兼容其他筛选 Mod（如 Better Recruitment UI）：对方筛选后极速补应用一次隐藏规则
                if not manage_mode then
                    schedule_cards_fast()
                end
            else
                -- 切换招募池：button_recruitment 交由 PanelOpenedCampaign 统一处理避免双跑；
                -- 其余切池按钮（如常规招募直接切精英招募）立刻快扫藏兵牌 + 0.25s 刷新工具栏
                if get_recruitment_options() then
                    if manage_mode then
                        manage_mode = false
                        clear_all_overlays()
                    end
                    if id ~= "button_recruitment" then
                        schedule_cards_fast()
                    end
                    schedule_apply({ 0.25 })
                else
                    on_units_panel_closed()
                end
            end
        end,
        true
    )

    core:add_listener(
        "dont_recruit_it_char_selected",
        "CharacterSelected",
        true,
        function()
            hide_manage_button()
            if get_recruitment_options() then
                schedule_cards_fast()
                schedule_apply({ 0.25 })
            end
        end,
        true
    )

    core:add_listener(
        "dont_recruit_it_recruited",
        "RecruitmentItemIssuedByPlayer",
        true,
        function()
            if get_recruitment_options() and not manage_mode then
                schedule_cards_fast()
            end
        end,
        true
    )

    log("模块初始化完成，当前已隐藏 " .. count_hidden_units() .. " 个兵种")
end)
