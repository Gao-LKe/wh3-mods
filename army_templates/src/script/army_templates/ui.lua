-- script/army_templates/ui.lua
-- 左上角 icon_list 双按钮注入、保存模板弹窗（含命名输入）与模板选择/管理弹窗

local M = {}

local core, find_uicomponent, UIComponent, out

function M.set_env(env)
    core = env.core
    find_uicomponent = env.find_uicomponent
    UIComponent = env.UIComponent
    out = env.out
end

local PANEL_TEMPLATE = "ui/campaign ui/army_templates_panel.twui.xml"
local LABEL_TEMPLATE = "ui/campaign ui/army_templates_label.twui.xml"
local INPUT_TEMPLATE = "ui/campaign ui/army_templates_input.twui.xml"
local LISTVIEW_TEMPLATE = "ui/campaign ui/army_templates_listview.twui.xml"
local BTN_ROUND_XS = "ui/templates/round_extra_small_button"
local BTN_TEXT = "ui/templates/square_medium_text_button"

local ICON_SAVE = "ui/skins/default/icon_save_char.png"
local ICON_APPLY = "ui/skins/default/icon_stance_encamp_recruitment.png"
local ICON_DELETE = "ui/skins/default/icon_cross_small.png"
local ICON_CLOSE = "ui/skins/default/icon_cross_small.png"

local BTN_SAVE_ID = "at_btn_save_template"
local BTN_OPEN_ID = "at_btn_open_templates"
local SIDE_BAR_ID = "wh3_recruit_side_bar"
local SIDE_BAR_ORDER = {
    "dont_recruit_manage_btn",
    BTN_SAVE_ID,
    BTN_OPEN_ID,
}
local SAVE_DLG_ID = "at_save_dialog"
local LIST_DLG_ID = "at_list_dialog"

local PAGE_SIZE = 6

local deps = {
    store = nil,
    reader = nil,
    get_current_army = nil,
    on_apply_template = nil,
    is_zh = function() return true end,
    debug_log = nil,
}

local list_page = 1
local current_save_comp = nil
local current_save_army = nil
local current_save_default_name = ""
local status_message = ""

local function log(msg)
    if deps.debug_log then
        deps.debug_log("[UI] " .. tostring(msg))
    elseif out then
        out("ArmyTemplates[UI]: " .. tostring(msg))
    end
end

local function safe_call(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

local function T(zh, en)
    if deps.is_zh and deps.is_zh() then
        return zh
    end
    return en
end

local function set_fixed_size(uic, w, h)
    if not uic then return end
    uic:SetCanResizeWidth(true)
    uic:SetCanResizeHeight(true)
    uic:Resize(w, h)
    uic:SetCanResizeWidth(false)
    uic:SetCanResizeHeight(false)
end

local function set_text_btn_label(btn, text)
    if not btn then return end
    local txt = find_uicomponent(btn, "button_txt")
    if txt then
        txt:SetStateText(text)
    else
        btn:SetStateText(text)
    end
end

local function destroy_by_id(parent, id)
    if not parent then return end
    local uic = find_uicomponent(parent, id)
    if uic then
        pcall(function() uic:Destroy() end)
    end
end

local function format_composition_summary(units_ordered, max_items)
    if not units_ordered or #units_ordered == 0 then
        return T("（无普通兵种）", "(No regular units)")
    end
    local parts = {}
    local limit = max_items or #units_ordered
    for i = 1, math.min(#units_ordered, limit) do
        local item = units_ordered[i]
        local name = deps.reader.get_unit_display_name(item.key)
        table.insert(parts, string.format("%s x%d", name, item.count))
    end
    if #units_ordered > limit then
        table.insert(parts, T(
            string.format("...等共 %d 种", #units_ordered),
            string.format("... (%d types)", #units_ordered)
        ))
    end
    return table.concat(parts, "\n")
end

-- ============================================================
-- 1. 招募面板顶栏右侧共享工具栏（挂 title_docker，原生右上角停靠）
-- ============================================================
local BTN_SIZE = 30
local BAR_H = 40
local BAR_OFFSET_X = -72
local BAR_OFFSET_Y = 8

local function get_recruitment_title_docker()
    local root = core and core:get_ui_root()
    if not root then return nil, nil end
    local up = find_uicomponent(root, "units_panel")
    if not up then return nil, nil end
    local mp = find_uicomponent(up, "main_units_panel") or up
    local ro = find_uicomponent(mp, "recruitment_docker", "recruitment_options")
    if not ro then return nil, nil end
    local td = find_uicomponent(ro, "title_docker")
    return ro, td
end

local function create_template_button(parent, id, icon_path, tooltip_text)
    local btn = find_uicomponent(parent, id)
    if not btn then
        local ok, created = pcall(function()
            return UIComponent(parent:CreateComponent(id, BTN_ROUND_XS))
        end)
        if ok and created then
            btn = created
            set_fixed_size(btn, BTN_SIZE, BTN_SIZE)
            btn:SetImagePath(icon_path, 0)
            btn:SetTooltipText(tooltip_text, true)
        end
    end
    return btn
end

local function relayout_shared_sidebar(bar)
    if not bar then return end
    local visible_btns = {}
    for _, bid in ipairs(SIDE_BAR_ORDER) do
        local b = find_uicomponent(bar, bid)
        if b and safe_call(function() return b:Visible() end) then
            table.insert(visible_btns, b)
        end
    end
    local n = #visible_btns
    if n == 0 then
        bar:SetVisible(false)
        return
    end
    local w = 8 + n * BTN_SIZE + (n - 1) * 8 + 8
    set_fixed_size(bar, w, BAR_H)
    for i, b in ipairs(visible_btns) do
        b:SetDockingPoint(1)
        b:SetDockOffset(8 + (i - 1) * (BTN_SIZE + 8), 5)
        pcall(function() b:PropagatePriority(145) end)
    end
    bar:SetVisible(true)
end

local function ensure_top_buttons(army_info)
    local ro, td = get_recruitment_title_docker()
    if not ro or not td then
        return nil, false
    end

    local save_tt = T(
        "保存军队模板||将当前军队的普通兵种构成（不含领主与英雄）保存为模板",
        "Save Army Template||Save this army's regular unit composition (excluding Lord & Heroes)"
    )
    local open_tt = T(
        "军队模板||选择已保存的军队模板并一键补齐招募",
        "Army Templates||Choose a saved template and recruit missing units"
    )

    -- 仅在常规招募栏实际可见时显示本 Mod 的两个按钮
    local ro_visible = safe_call(function() return ro:Visible() end) == true
    local lb = find_uicomponent(ro, "recruitment_listbox")
    local lb_visible = lb ~= nil and safe_call(function() return lb:Visible() end) == true
    local merc = find_uicomponent(ro, "mercenary_display")
    local is_merc_open = merc ~= nil and safe_call(function() return merc:Visible() end) == true
    local allied = find_uicomponent(ro, "allied_recuitment_display")
    local is_allied_open = allied ~= nil and safe_call(function() return allied:Visible() end) == true
    local allow_show = (army_info ~= nil) and ro_visible and lb_visible and (not is_merc_open) and (not is_allied_open)

    local bar = find_uicomponent(td, SIDE_BAR_ID)
    if not bar and allow_show then
        local ok, created = pcall(function()
            return UIComponent(td:CreateComponent(SIDE_BAR_ID, PANEL_TEMPLATE))
        end)
        if ok and created then
            bar = created
            bar:SetState("sidebar")
            set_fixed_size(bar, 84, BAR_H)
            bar:SetDockingPoint(3) -- Top Right
            bar:SetDockOffset(BAR_OFFSET_X, BAR_OFFSET_Y)
            pcall(function() bar:SetInteractive(false) end)
            bar:PropagatePriority(140)
        end
    end

    if bar then
        if allow_show then
            local btn_save = create_template_button(bar, BTN_SAVE_ID, ICON_SAVE, save_tt)
            local btn_open = create_template_button(bar, BTN_OPEN_ID, ICON_APPLY, open_tt)
            if btn_save then btn_save:SetVisible(true) end
            if btn_open then btn_open:SetVisible(true) end
        else
            local btn_save = find_uicomponent(bar, BTN_SAVE_ID)
            local btn_open = find_uicomponent(bar, BTN_OPEN_ID)
            if btn_save then btn_save:SetVisible(false) end
            if btn_open then btn_open:SetVisible(false) end
        end
        relayout_shared_sidebar(bar)
    end

    return bar, allow_show
end

function M.hide_top_buttons()
    local _, td = get_recruitment_title_docker()
    if not td then return end
    local bar = find_uicomponent(td, SIDE_BAR_ID)
    if not bar then return end
    local btn_save = find_uicomponent(bar, BTN_SAVE_ID)
    local btn_open = find_uicomponent(bar, BTN_OPEN_ID)
    if btn_save then btn_save:SetVisible(false) end
    if btn_open then btn_open:SetVisible(false) end
    relayout_shared_sidebar(bar)
end

function M.refresh_top_buttons(army_info)
    ensure_top_buttons(army_info)
    if army_info == nil then
        M.close_all_dialogs()
    end
end

function M.close_all_dialogs()
    local root = core and core:get_ui_root()
    if not root then return end
    destroy_by_id(root, SAVE_DLG_ID)
    destroy_by_id(root, LIST_DLG_ID)
end

function M.set_status(msg)
    status_message = tostring(msg or "")
    local root = core and core:get_ui_root()
    if not root then return end
    local dlg = find_uicomponent(root, LIST_DLG_ID)
    if dlg then
        local lbl = find_uicomponent(dlg, "at_list_status")
        if lbl then
            lbl:SetStateText(status_message)
        end
    end
end

-- ============================================================
-- 2. 保存模板弹窗（含原生文本输入框）
-- ============================================================
local function create_label(parent, id, state, x, y, w, h, text)
    local lbl = UIComponent(parent:CreateComponent(id, LABEL_TEMPLATE))
    lbl:SetState(state or "left")
    set_fixed_size(lbl, w, h)
    lbl:SetDockingPoint(1) -- Top Left
    lbl:SetDockOffset(x, y)
    lbl:SetStateText(text or "")
    return lbl
end

local function create_text_input(parent, id, x, y, w, h, default_text)
    local templates = {
        INPUT_TEMPLATE,
        "ui/common ui/text_box",
        "ui/common ui/text_input",
        "ui/templates/text_input",
    }
    for _, tpl in ipairs(templates) do
        local ok, input = pcall(function()
            return UIComponent(parent:CreateComponent(id, tpl))
        end)
        if ok and input then
            set_fixed_size(input, w, h)
            input:SetDockingPoint(1)
            input:SetDockOffset(x, y)
            pcall(function() input:SetStateText(default_text) end)
            pcall(function() input:SetInteractive(true) end)
            log("text_input created via: " .. tpl)
            return input
        end
    end
    log("text_input creation failed for all templates")
    return nil
end

function M.open_save_dialog()
    M.close_all_dialogs()

    local army = deps.get_current_army and deps.get_current_army()
    if not army then
        log("open_save_dialog: no army")
        return
    end

    local comp = deps.reader.read_army_composition(army.mf)
    current_save_army = army
    current_save_comp = comp

    local root = core and core:get_ui_root()
    if not root then return end

    local dlg_w, dlg_h = 420, 320
    local dlg = UIComponent(root:CreateComponent(SAVE_DLG_ID, PANEL_TEMPLATE))
    dlg:SetState("default")
    set_fixed_size(dlg, dlg_w, dlg_h)
    dlg:SetDockingPoint(5) -- Center
    dlg:SetDockOffset(0, -40)

    -- 标题
    create_label(dlg, "at_save_title", "center", 16, 12, dlg_w - 60, 28, T("保存军队模板", "Save Army Template"))

    -- 关闭按钮
    local btn_close = UIComponent(dlg:CreateComponent("at_save_close", BTN_ROUND_XS))
    set_fixed_size(btn_close, 26, 26)
    btn_close:SetImagePath(ICON_CLOSE, 0)
    btn_close:SetDockingPoint(3) -- Top Right
    btn_close:SetDockOffset(-10, 10)

    if comp.total == 0 then
        create_label(
            dlg, "at_save_empty", "left", 20, 64, dlg_w - 40, 80,
            T("当前军队除了领主/英雄外没有任何普通兵种，无法保存模板。",
              "This army has no regular units (only Lord/Heroes) to save.")
        )
        local btn_ok = UIComponent(dlg:CreateComponent("at_save_cancel", BTN_TEXT))
        set_fixed_size(btn_ok, 110, 32)
        btn_ok:SetDockingPoint(8) -- Bottom Center
        btn_ok:SetDockOffset(0, -16)
        set_text_btn_label(btn_ok, T("关闭", "Close"))
        dlg:PropagatePriority(150)
        btn_close:PropagatePriority(160)
        btn_ok:PropagatePriority(160)
        return
    end

    current_save_default_name = deps.store.next_default_name(army.culture, army.lord_name, deps.is_zh())

    create_label(dlg, "at_save_name_lbl", "muted", 20, 48, dlg_w - 40, 22, T("模板名称：", "Template Name:"))

    local input = create_text_input(dlg, "at_save_input", 20, 74, dlg_w - 40, 32, current_save_default_name)
    if not input then
        create_label(dlg, "at_save_input_fallback", "left", 20, 74, dlg_w - 40, 28, current_save_default_name)
    end

    create_label(
        dlg, "at_save_preview_lbl", "muted", 20, 114, dlg_w - 40, 22,
        T(string.format("包含普通兵种（共 %d 队，已排除领主与英雄）：", comp.total),
          string.format("Regular units (%d total, excluding Lord & Heroes):", comp.total))
    )

    local preview_text = format_composition_summary(comp.ordered, 6)
    create_label(dlg, "at_save_preview", "left", 20, 138, dlg_w - 40, 116, preview_text)

    -- 底部确定/取消按钮
    local btn_confirm = UIComponent(dlg:CreateComponent("at_save_confirm", BTN_TEXT))
    set_fixed_size(btn_confirm, 120, 34)
    btn_confirm:SetDockingPoint(7) -- Bottom Left
    btn_confirm:SetDockOffset(60, -16)
    set_text_btn_label(btn_confirm, T("确认保存", "Save"))

    local btn_cancel = UIComponent(dlg:CreateComponent("at_save_cancel", BTN_TEXT))
    set_fixed_size(btn_cancel, 120, 34)
    btn_cancel:SetDockingPoint(9) -- Bottom Right
    btn_cancel:SetDockOffset(-60, -16)
    set_text_btn_label(btn_cancel, T("取消", "Cancel"))

    -- 必须在所有子控件创建完成后再 PropagatePriority，且交互控件优先级高于底板
    dlg:PropagatePriority(150)
    btn_close:PropagatePriority(160)
    btn_confirm:PropagatePriority(160)
    btn_cancel:PropagatePriority(160)
    if input then
        input:PropagatePriority(160)
    end
end

local function handle_confirm_save()
    if not current_save_army or not current_save_comp or current_save_comp.total == 0 then
        M.close_all_dialogs()
        return
    end

    local root = core and core:get_ui_root()
    local dlg = root and find_uicomponent(root, SAVE_DLG_ID)
    local name = current_save_default_name
    if dlg then
        local input = find_uicomponent(dlg, "at_save_input")
        if input then
            local typed = safe_call(function() return input:GetStateText() end)
            if type(typed) == "string" then
                typed = typed:match("^%s*(.-)%s*$")
                if typed and typed ~= "" then
                    name = typed
                end
            end
        end
    end

    local saved = deps.store.add(current_save_army.culture, name, current_save_comp.ordered)
    M.close_all_dialogs()

    if saved then
        status_message = T(
            string.format("已保存模板「%s」（%d 队）", saved.name, saved.total),
            string.format("Saved template '%s' (%d units)", saved.name, saved.total)
        )
        list_page = 1
        M.open_list_dialog()
    end
end

-- ============================================================
-- 3. 选择模板弹窗（按种族过滤、兵种预览、一键应用、删除）
-- ============================================================
function M.open_list_dialog()
    M.close_all_dialogs()

    local army = deps.get_current_army and deps.get_current_army()
    if not army then return end

    local root = core and core:get_ui_root()
    if not root then return end

    local list = deps.store.list_by_culture(army.culture)
    local total_pages = math.max(1, math.ceil(#list / PAGE_SIZE))
    if list_page > total_pages then list_page = total_pages end
    if list_page < 1 then list_page = 1 end

    local dlg_w, dlg_h = 460, 390
    local dlg = UIComponent(root:CreateComponent(LIST_DLG_ID, PANEL_TEMPLATE))
    dlg:SetState("default")
    set_fixed_size(dlg, dlg_w, dlg_h)
    dlg:SetDockingPoint(5) -- Center
    dlg:SetDockOffset(0, -40)

    local interactive_btns = {}

    -- 标题
    create_label(
        dlg, "at_list_title", "center", 16, 12, dlg_w - 60, 28,
        T(string.format("军队模板（当前种族：%d 个）", #list),
          string.format("Army Templates (%d for this race)", #list))
    )

    -- 关闭按钮
    local btn_close = UIComponent(dlg:CreateComponent("at_list_close", BTN_ROUND_XS))
    set_fixed_size(btn_close, 26, 26)
    btn_close:SetImagePath(ICON_CLOSE, 0)
    btn_close:SetDockingPoint(3) -- Top Right
    btn_close:SetDockOffset(-10, 10)
    table.insert(interactive_btns, btn_close)

    if #list == 0 then
        create_label(
            dlg, "at_list_empty", "muted", 24, 90, dlg_w - 48, 80,
            T("当前种族还没有保存任何军队模板。\n请先选中一支编好队的军队，点击「保存模板」按钮。",
              "No templates saved for this race yet.\nSelect an army and click 'Save Army Template' first.")
        )
    else
        local lv = UIComponent(dlg:CreateComponent("at_listview", LISTVIEW_TEMPLATE))
        lv:SetDockingPoint(1) -- Top Left
        lv:SetDockOffset(16, 48)
        set_fixed_size(lv, dlg_w - 32, 290)

        local list_box = find_uicomponent(lv, "list_clip", "list_box")
        local row_parent = list_box or lv
        local row_w = dlg_w - 60

        for _, tpl in ipairs(list) do
            local row_id = "at_row_" .. tostring(tpl.id)
            local row = UIComponent(row_parent:CreateComponent(row_id, PANEL_TEMPLATE))
            row:SetState("row")
            set_fixed_size(row, row_w, 38)

            local detail_tt = tpl.name .. " (" .. tostring(tpl.total) .. T(" 队", " units") .. ")||"
                .. format_composition_summary(tpl.units, 20)

            local name_lbl = create_label(
                row, "at_row_lbl_" .. tostring(tpl.id), "left", 10, 5, row_w - 130, 28,
                string.format("%s  (%d%s)", tpl.name, tpl.total, T("队", ""))
            )
            pcall(function() name_lbl:SetInteractive(true) end)
            name_lbl:SetTooltipText(detail_tt, true)

            -- 应用按钮
            local btn_apply = UIComponent(row:CreateComponent("at_apply_" .. tostring(tpl.id), BTN_TEXT))
            set_fixed_size(btn_apply, 76, 28)
            btn_apply:SetDockingPoint(6) -- Center Right
            btn_apply:SetDockOffset(-40, 0)
            set_text_btn_label(btn_apply, T("招募", "Recruit"))
            btn_apply:SetTooltipText(
                T("应用此模板||自动补齐与当前军队的兵种差额（本地优先，全局兜底）",
                  "Apply Template||Recruit missing units (Local first, Global fallback)"),
                true
            )
            table.insert(interactive_btns, btn_apply)

            -- 删除按钮
            local btn_del = UIComponent(row:CreateComponent("at_del_" .. tostring(tpl.id), BTN_ROUND_XS))
            set_fixed_size(btn_del, 26, 26)
            btn_del:SetImagePath(ICON_DELETE, 0)
            btn_del:SetDockingPoint(6) -- Center Right
            btn_del:SetDockOffset(-6, 0)
            btn_del:SetTooltipText(T("删除此模板", "Delete Template"), true)
            table.insert(interactive_btns, btn_del)
        end

        if list_box then
            pcall(function() list_box:Layout() end)
        end
        pcall(function() lv:Layout() end)
    end

    -- 底部状态提示栏
    create_label(
        dlg, "at_list_status", "muted", 18, dlg_h - 36, dlg_w - 36, 26,
        status_message ~= "" and status_message or T("悬停模板名称可查看兵种明细", "Hover a template to view unit breakdown")
    )

    -- 必须在所有子控件创建完成后再 PropagatePriority，且所有按钮优先级高于底板
    dlg:PropagatePriority(150)
    for _, btn in ipairs(interactive_btns) do
        btn:PropagatePriority(160)
    end
end

-- ============================================================
-- 4. 独立点击处理（关闭 / 删除 / 招募 / 弹窗动作彻底隔离）
-- ============================================================
function M.handle_close(comp_id)
    log("handle_close: " .. tostring(comp_id))
    M.close_all_dialogs()
    return true
end

function M.handle_delete(comp_id)
    log("handle_delete: " .. tostring(comp_id))
    local del_id = type(comp_id) == "string" and comp_id:match("^at_del_(%d+)$")
    if del_id then
        local id_num = tonumber(del_id)
        if id_num and deps.store.remove(id_num) then
            status_message = T("已删除模板", "Template deleted")
            M.open_list_dialog()
        end
        return true
    end
    return false
end

function M.handle_apply(comp_id)
    log("handle_apply: " .. tostring(comp_id))
    local apply_id = type(comp_id) == "string" and comp_id:match("^at_apply_(%d+)$")
    if apply_id then
        local id_num = tonumber(apply_id)
        local tpl = id_num and deps.store.get_by_id(id_num)
        log(string.format("apply matched: id=%s tpl=%s has_cb=%s",
            tostring(id_num), tostring(tpl and tpl.name), tostring(deps.on_apply_template ~= nil)))
        if tpl and deps.on_apply_template then
            deps.on_apply_template(tpl)
        end
        return true
    end
    return false
end

function M.handle_dialog_action(comp_id)
    log("handle_dialog_action: " .. tostring(comp_id))
    local root = core and core:get_ui_root()
    if comp_id == BTN_SAVE_ID then
        if root and find_uicomponent(root, SAVE_DLG_ID) then
            M.close_all_dialogs()
        else
            M.open_save_dialog()
        end
        return true
    elseif comp_id == BTN_OPEN_ID then
        if root and find_uicomponent(root, LIST_DLG_ID) then
            M.close_all_dialogs()
        else
            status_message = ""
            M.open_list_dialog()
        end
        return true
    elseif comp_id == "at_save_confirm" then
        handle_confirm_save()
        return true
    end
    return false
end

function M.init(config)
    deps.store = config.store
    deps.reader = config.reader
    deps.get_current_army = config.get_current_army
    deps.on_apply_template = config.on_apply_template
    deps.is_zh = config.is_zh or deps.is_zh
    deps.debug_log = config.debug_log
end

return M
