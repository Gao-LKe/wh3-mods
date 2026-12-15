-- 军团管理 UI 层
-- 职责：右下角轮盘入口按钮、上下分区折叠军团管理面板、全局单一浮层下拉菜单、
-- 中文输入子弹窗、镜头定位；通过唯一聚合点击监听（ComponentLClickUp）驱动。
-- 环境由入口脚本 set_env(env) 注入；严禁使用字符串查找函数，包含判断统一 sub / match。

local M = {}

local DEBUG_LOG = true

local env = {}
local state_ref = nil
local orders_ref = nil
local templates_ref = nil
local snapshot = { faction_key = "", legions = {}, unassigned = {} }

local is_zh = true
local panel_open = false
local expanded_legions = {}
local current_page = 1
local total_page_count = 1
local status_text = ""

local panel = nil
local widgets = nil
local entry = nil
local group = nil
local hud = nil
local menu_panel = nil
local menu_widgets = nil
local dialog_panel = nil
local dialog_widgets = nil
local menu_state = nil
local dialog_state = nil

local panel_clicks = {}
local menu_clicks = {}
local button_rects = {}

local render_scheduled = false
local listener_bound = false
local hotkey_bound = false
local lifecycle_bound = false

local PREFIX = "legion_mg_"
local TPL_DIR = "ui/legion_manager/"
local TPL_PANEL = TPL_DIR .. "panel.twui.xml"
local TPL_HEADER = TPL_DIR .. "header.twui.xml"
local TPL_LABEL = TPL_DIR .. "label.twui.xml"
local TPL_ROW = TPL_DIR .. "row.twui.xml"
local TPL_SUBROW = TPL_DIR .. "subrow.twui.xml"
local TPL_BUTTON = TPL_DIR .. "button.twui.xml"
local TPL_ACCENT = TPL_DIR .. "accent.twui.xml"
local TPL_INPUT = TPL_DIR .. "input.twui.xml"
local TPL_ICON = TPL_DIR .. "icon.twui.xml"
local TPL_PORTRAIT = TPL_DIR .. "portrait_frame.twui.xml"
local TPL_BADGE = TPL_DIR .. "badge_label.twui.xml"
local TPL_VALUE = TPL_DIR .. "value_label.twui.xml"
local TPL_BAR_BG = TPL_DIR .. "bar_bg.twui.xml"
local TPL_BAR_FILL_HP = TPL_DIR .. "bar_fill_hp.twui.xml"
local TPL_BAR_FILL_AP = TPL_DIR .. "bar_fill_ap.twui.xml"
local TPL_BAR_LABEL = TPL_DIR .. "bar_label.twui.xml"
local ENTRY_TEMPLATE = "ui/templates/round_hud_button_toggle.twui.xml"
local ENTRY_ICON = "ui/skins/default/legion_manager_wheel.png"

local ICON_BANNER = "ui/skins/default/legion_manager_wheel.png"
local ICON_ARMY = "ui/skins/default/icon_army.png"
local ICON_FORCES = "ui/skins/default/icon_forces.png"
local ICON_INCOME = "ui/skins/default/icon_income.png"
local ICON_MOVESPEED = "ui/skins/default/icon_movespeed.png"
local ICON_PROVINCES = "ui/skins/default/icon_provinces.png"
local ICON_LEADER_STAR = "ui/skins/default/icon_reputation_star_gold.png"
local ICON_LOCATE = "ui/skins/default/icon_pin.png"
local ICON_DROPDOWN = "ui/skins/default/legion_manager_dropdown.png"

local ID_ENTRY = PREFIX .. "entry"
local ID_NEW_BTN = PREFIX .. "new_btn"
local ID_STOP_BTN = PREFIX .. "stop_btn"
local ID_REFRESH_BTN = PREFIX .. "refresh_btn"
local ID_CLOSE_BTN = PREFIX .. "close_btn"
local ID_PREV_BTN = PREFIX .. "prev_btn"
local ID_NEXT_BTN = PREFIX .. "next_btn"
local ID_MENU_PANEL = PREFIX .. "menu_panel"
local ID_MENU_TITLE = PREFIX .. "menu_title"
local ID_MENU_CLOSE = PREFIX .. "menu_close"
local ID_MENU_PREV = PREFIX .. "menu_prev"
local ID_MENU_NEXT = PREFIX .. "menu_next"
local ID_DIALOG_PANEL = PREFIX .. "dialog_panel"
local ID_DIALOG_TITLE = PREFIX .. "dialog_title"
local ID_DIALOG_INPUT = PREFIX .. "dialog_input"
local ID_DIALOG_OK = PREFIX .. "dialog_ok"
local ID_DIALOG_CANCEL = PREFIX .. "dialog_cancel"

local MENU_PAGE_SIZE = 8

local ITEM_H_LEGION = 60
local ITEM_H_MEMBER = 116
local ITEM_H_UNASSIGNED = 82
local ITEM_H_SECTION = 28
local ITEM_H_DIVIDER = 12

local STR = {
  zh = {
    title = "军团管理",
    entry_tip = "军团管理（点击或按 F 打开/关闭）",
    new_btn = "+ 新建军团",
    new_tip = "新建军团",
    stop_btn = "停止",
    stop_tip = "停止当前指令队列",
    refresh_btn = "刷新",
    refresh_tip = "从引擎刷新军团与军队数据",
    close_btn = "×",
    close_tip = "关闭军团管理面板",
    section_legions = "军团列表 (%d)",
    section_unassigned = "散列军队 (%d)",
    lbl_forces = "%d 支军队",
    lbl_units = "%d 队",
    lbl_units_ratio = "%d/20",
    lbl_units_cap = "%d/%d 队",
    lbl_hp = "HP：%d%%",
    lbl_hp_short = "HP",
    lbl_ap_short = "行动力",
    lbl_move = "行动力 %d%%",
    lbl_leader_tag = " [主帅]",
    lbl_strength = "战力",
    lbl_upkeep = "维护",
    lbl_upkeep_fmt = "维护费 %d",
    btn_directive = "指令 ▾",
    btn_rename = "改名",
    btn_delete = "删除",
    btn_locate = "定位",
    btn_view_location = "查看位置",
    btn_setleader = "设帅",
    btn_remove = "移出",
    btn_join = "加入军团 ▾",
    prev_btn = "<",
    next_btn = ">",
    page_fmt = "%d / %d",
    input_ok = "确定",
    input_cancel = "取消",
    dialog_create_title = "新建军团",
    dialog_rename_title = "重命名军团",
    menu_directive_legion = "军团指令",
    menu_directive_force = "军队指令",
    menu_join_title = "加入军团",
    menu_close = "×",
    menu_idle_legion = "待命（取消指令）",
    menu_follow_default = "跟随主帅（默认）",
    menu_garrison = "驻守行省...",
    menu_rally = "集结攻击...",
    menu_single = "单独攻击...",
    menu_follow = "跟随主帅",
    menu_idle_force = "待命（取消指令）",
    menu_no_legion = "暂无军团，请先新建",
    menu_select_province = "选择驻守行省",
    menu_select_target = "选择攻击目标",
    menu_no_province = "当前与相邻行省内暂无己方行省",
    menu_no_target = "当前与相邻行省视野内无已开战敌军",
    menu_no_conquer_province = "当前与相邻行省内无可攻占敌方行省",
    menu_no_orders = "指令引擎未加载",
    menu_attack_enemy = "攻击敌军...",
    menu_conquer_province = "攻占行省...",
    menu_select_enemy_force = "选择敌军（当前与相邻行省）",
    menu_select_conquer_province = "选择攻占行省（当前与相邻行省）",
    menu_conquer_prov_fmt = "%s（%d 座敌城）",
    menu_province_tip = "包含 %d 个地区",
    menu_page_fmt = "%d / %d",
    menu_prev = "<",
    menu_next = ">",
    target_force_fmt = "[敌军] %s (%d队) - %s",
    target_region_fmt = "[敌城] %s - %s",
    dir_none = "待命",
    dir_follow = "跟随主帅",
    dir_garrison = "驻守",
    dir_garrison_province = "驻守：%s",
    dir_conquer = "攻占",
    dir_conquer_province = "攻占：%s",
    dir_attack = "攻击敌军",
    stance_default = "默认",
    stance_march = "强行军",
    stance_camp = "扎营",
    stance_camp_raiding = "扎营劫掠",
    stance_raid = "拦路劫掠",
    stance_ambush = "伏击",
    stance_tunneling = "地道行军",
    stance_channeling = "引导",
    stance_astromancy = "占星",
    stance_muster = "集结",
    stance_settle = "驻城",
    stance_stalking = "潜行",
    fmt_legion_row = "%s  %s  |  %s %d  |  %s %d  |  %s %d  |  %s %d  |  %s",
    fmt_member_row = "%s  |  %s %d  |  %s %d  |  %s %d  |  AP %d%%  |  %s  |  %s",
    fmt_force_row = "%s  |  %s %d  |  %s %d  |  %s %d  |  AP %d%%  |  %s  |  %s",
    tip_expand = "展开/收起军团成员",
    tip_directive_legion = "选择军团指令",
    tip_directive_force = "选择军队指令",
    tip_rename = "重命名军团",
    tip_delete = "删除军团",
    tip_locate = "镜头定位到该军队",
    tip_setleader = "将该成员设为军团主帅",
    tip_remove = "将该军队移出军团",
    tip_member_more = "更多操作",
    menu_member_more_title = "更多操作",
    menu_more_empty = "暂无可用操作",
    menu_recruit_units = "招募部队",
    tip_recruit_units = "打开原版招募部队界面",
    menu_recruit_elite = "精英招募",
    tip_recruit_elite = "打开原版精英部队招募界面",
    menu_save_template = "保存模板",
    tip_save_template = "将当前军队普通兵种构成保存为模板（不含领主与英雄）",
    menu_template_recruit = "模板招募",
    tip_template_recruit = "选择已保存的军队模板并补齐招募",
    menu_template_delete = "删除模板",
    tip_template_delete = "删除已保存的军队模板",
    dialog_save_template_title = "保存军队模板",
    menu_template_pick_title = "选择军队模板",
    menu_template_delete_title = "删除军队模板",
    menu_no_templates = "当前种族暂无已保存模板",
    menu_invalid_army = "未找到有效的己方军队",
    menu_template_item_fmt = "%s（%d 队）",
    status_template_saved = "已保存模板「%s」（%d 队）",
    status_template_name_empty = "模板名称不能为空",
    status_template_no_units = "当前军队除领主/英雄外没有普通兵种，无法保存模板",
    status_template_deleted = "已删除模板「%s」",
    status_template_save_failed = "保存模板失败",
    tip_join = "将散列军队加入指定军团",
    tip_idle_legion = "清除作战目标，团内副队默认跟随主帅",
    tip_idle_force = "清除该军队的个人指令",
    tip_follow = "持续跟随军团主帅移动",
    tip_garrison = "选择当前或相邻己方行省驻守并自动迎击省内敌军",
    tip_rally = "单次指令：选择当前或相邻行省内可见敌军，集结全军进攻",
    tip_conquer_legion = "选择当前或相邻敌方行省，优先攻占最近城市，全占后待命",
    tip_single = "选择当前或相邻行省内可见敌军单独进攻",
    tip_conquer_force = "选择当前或相邻敌方行省，优先攻占最近城市，全占后待命",
    tip_menu_prev = "上一页",
    tip_menu_next = "下一页",
    tip_prev = "上一页",
    tip_next = "下一页",
    status_created = "已新建军团：%s",
    status_renamed = "已重命名军团为：%s",
    status_deleted = "已删除军团：%s",
    status_joined = "已将「%s」加入军团「%s」",
    status_removed = "已将军队移出军团",
    status_setleader = "已设为军团主帅",
    status_follow = "已设为跟随主帅",
    status_idle = "已清空指令",
    status_stopped = "已停止当前指令队列。",
    status_garrison_order = "已下达驻守：%s",
    status_conquer_order = "已下达攻占行省：%s",
    status_rally_order = "已下达集结攻击敌军：%s",
    status_attack_order = "已下达攻击敌军：%s",
    orders_conquer_done = "目标行省已全部攻占，转为原地待命",
    orders_post_battle_follow = "战斗结束，军团已转为跟随主帅",
    status_order_failed = "指令下达失败",
    status_no_orders = "指令引擎未加载",
    err_no_state = "指令引擎尚未就绪",
    err_bad_force = "无效的军队",
    err_not_in_legion = "该军队不在军团中",
    err_no_legion = "军团不存在",
    err_is_leader = "主帅不能跟随自己",
    err_set_directive = "无法保存指令",
    err_bad_province = "无效的行省",
    err_bad_target = "无效的目标",
    err_no_force = "军队不可用",
    err_no_actor = "军队无法行动",
    err_no_character = "找不到将领",
    err_no_lookup = "目标已失效",
    err_not_player = "只能指挥己方军队",
    err_no_leader = "军团暂无可用主帅",
    err_no_ap = "行动力不足",
    orders_cancelled = "指令队列已取消",
    orders_waiting_allies = "等待军团大部分军队集结到位后再进攻",
    orders_garrison_avoid = "敌军实力明显占优，军团暂缓出击并继续驻守",
    orders_attack_done = "攻击指令已执行完毕",
    orders_target_gone = "目标敌军已消失，主帅转待命",
    orders_target_changed = "目标敌军已更换领主，主帅转待命",
    orders_target_friendly = "目标为友方，指令已清除",
    orders_target_peace = "目标已停战，指令已清除",
    orders_target_invisible = "目标暂不可见，等待中",
    orders_target_cleared = "目标已失效，指令已清除",
    status_refreshed = "已刷新",
    status_located = "已定位到军队",
    status_name_empty = "名称不能为空",
    status_no_elite_available = "当前没有可招募的精英部队",
    status_recruit_unavailable = "未找到原版招募按钮",
  },
  en = {
    title = "Legion Manager",
    entry_tip = "Legion Manager (click or press F to open/close)",
    new_btn = "+ New Legion",
    new_tip = "Create a new legion",
    stop_btn = "Stop",
    stop_tip = "Stop the current order queue",
    refresh_btn = "Refresh",
    refresh_tip = "Refresh legion and force data from the engine",
    close_btn = "×",
    close_tip = "Close Legion Manager panel",
    section_legions = "Legions (%d)",
    section_unassigned = "Unassigned Forces (%d)",
    lbl_forces = "%d Armies",
    lbl_units = "%d Units",
    lbl_units_ratio = "%d/20",
    lbl_units_cap = "%d/%d units",
    lbl_hp = "HP: %d%%",
    lbl_hp_short = "HP",
    lbl_ap_short = "Move",
    lbl_move = "Move %d%%",
    lbl_leader_tag = " [Leader]",
    lbl_strength = "Str",
    lbl_upkeep = "Upk",
    lbl_upkeep_fmt = "Upkeep %d",
    btn_directive = "Order ▾",
    btn_rename = "Rename",
    btn_delete = "Delete",
    btn_locate = "Locate",
    btn_view_location = "View",
    btn_setleader = "Lead",
    btn_remove = "Remove",
    btn_join = "Join Legion ▾",
    prev_btn = "<",
    next_btn = ">",
    page_fmt = "%d / %d",
    input_ok = "OK",
    input_cancel = "Cancel",
    dialog_create_title = "New Legion",
    dialog_rename_title = "Rename Legion",
    menu_directive_legion = "Legion Orders",
    menu_directive_force = "Force Orders",
    menu_join_title = "Join Legion",
    menu_close = "×",
    menu_idle_legion = "Idle (Cancel Order)",
    menu_follow_default = "Follow Leader (Default)",
    menu_garrison = "Garrison Province...",
    menu_rally = "Rally & Attack...",
    menu_single = "Attack Solo...",
    menu_follow = "Follow Leader",
    menu_idle_force = "Idle (Cancel Order)",
    menu_no_legion = "No legions yet — create one first",
    menu_select_province = "Choose Garrison Province",
    menu_select_target = "Choose Attack Target",
    menu_no_province = "No friendly provinces",
    menu_no_target = "No at-war enemy targets in sight",
    menu_no_orders = "Order engine not loaded",
    menu_no_conquer_province = "No enemy provinces within 1 hop",
    menu_attack_enemy = "Attack Army...",
    menu_conquer_province = "Conquer Province...",
    menu_select_enemy_force = "Select Enemy Army (Nearby)",
    menu_select_conquer_province = "Select Province to Conquer",
    menu_conquer_prov_fmt = "%s (%d enemy cities)",
    menu_province_tip = "%d regions",
    menu_page_fmt = "%d / %d",
    menu_prev = "<",
    menu_next = ">",
    target_force_fmt = "[Enemy] %s (%d units) - %s",
    target_region_fmt = "[Enemy City] %s - %s",
    dir_none = "Idle",
    dir_follow = "Follow Leader",
    dir_garrison = "Garrison",
    dir_garrison_province = "Garrison: %s",
    dir_conquer = "Conquer",
    dir_conquer_province = "Conquer: %s",
    dir_attack = "Attack Army",
    stance_default = "Default",
    stance_march = "Forced March",
    stance_camp = "Camp",
    stance_camp_raiding = "Camp Raiding",
    stance_raid = "Raiding",
    stance_ambush = "Ambush",
    stance_tunneling = "Tunneling",
    stance_channeling = "Channeling",
    stance_astromancy = "Astromancy",
    stance_muster = "Muster",
    stance_settle = "Settled",
    stance_stalking = "Stalking",
    fmt_legion_row = "%s  %s  |  %s %d  |  %s %d  |  %s %d  |  %s %d  |  %s",
    fmt_member_row = "%s  |  %s %d  |  %s %d  |  %s %d  |  AP %d%%  |  %s  |  %s",
    fmt_force_row = "%s  |  %s %d  |  %s %d  |  %s %d  |  AP %d%%  |  %s  |  %s",
    tip_expand = "Expand/collapse legion members",
    tip_directive_legion = "Choose a legion order",
    tip_directive_force = "Choose a force order",
    tip_rename = "Rename this legion",
    tip_delete = "Delete this legion",
    tip_locate = "Move the camera to this force",
    tip_setleader = "Make this member the legion leader",
    tip_remove = "Remove this force from the legion",
    tip_join = "Add this unassigned force to a legion",
    menu_recruit_units = "Recruit Units",
    tip_recruit_units = "Open the vanilla unit recruitment screen",
    menu_recruit_elite = "Elite Recruitment",
    tip_recruit_elite = "Open the vanilla Regiments of Renown screen",
    menu_save_template = "Save Template",
    tip_save_template = "Save this army's regular unit composition as a template (excluding Lord & Heroes)",
    menu_template_recruit = "Recruit from Template",
    tip_template_recruit = "Choose a saved army template and recruit missing units",
    menu_template_delete = "Delete Template",
    tip_template_delete = "Delete a saved army template",
    dialog_save_template_title = "Save Army Template",
    menu_template_pick_title = "Choose Army Template",
    menu_template_delete_title = "Delete Army Template",
    menu_no_templates = "No saved templates for this race yet",
    menu_invalid_army = "No valid player army found",
    menu_template_item_fmt = "%s (%d units)",
    status_template_saved = "Saved template '%s' (%d units)",
    status_template_name_empty = "Template name cannot be empty",
    status_template_no_units = "This army has no regular units (only Lord/Heroes) to save",
    status_template_deleted = "Deleted template '%s'",
    status_template_save_failed = "Failed to save template",
    tip_idle_legion = "Clear combat target; escorts follow the leader by default",
    tip_idle_force = "Clear this force's personal order",
    tip_follow = "Keep following the legion leader",
    tip_garrison = "Garrison a nearby province (within 1 hop) and engage enemies inside it",
    tip_rally = "One-shot: rally the legion and attack a nearby visible enemy army",
    tip_conquer_legion = "Conquer a nearby enemy province (nearest city first, then idle)",
    tip_single = "Attack a nearby visible enemy army with this force",
    tip_conquer_force = "Conquer a nearby enemy province with this force (nearest city first, then idle)",
    tip_menu_prev = "Previous page",
    tip_menu_next = "Next page",
    tip_prev = "Previous page",
    tip_next = "Next page",
    status_created = "Created legion: %s",
    status_renamed = "Renamed legion to: %s",
    status_deleted = "Deleted legion: %s",
    status_joined = "Added '%s' to legion '%s'",
    status_removed = "Removed force from legion",
    status_setleader = "Set as legion leader",
    status_follow = "Set to follow leader",
    status_idle = "Order cleared",
    status_stopped = "Stopped the current order queue.",
    status_garrison_order = "Garrison ordered: %s",
    status_conquer_order = "Conquer province ordered: %s",
    status_rally_order = "Rally & attack army ordered: %s",
    status_attack_order = "Attack army ordered: %s",
    orders_conquer_done = "Province conquered; standing by",
    orders_post_battle_follow = "Battle finished; legion set to follow leader",
    status_order_failed = "Failed to issue the order",
    status_no_orders = "Order engine not loaded",
    err_no_state = "Order engine is not ready",
    err_bad_force = "Invalid force",
    err_not_in_legion = "That force is not in a legion",
    err_no_legion = "Legion does not exist",
    err_is_leader = "The leader cannot follow itself",
    err_set_directive = "Could not save the order",
    err_bad_province = "Invalid province",
    err_bad_target = "Invalid target",
    err_no_force = "Force unavailable",
    err_no_actor = "The force cannot act",
    err_no_character = "Character not found",
    err_no_lookup = "Target is no longer valid",
    err_not_player = "Only your own forces can be ordered",
    err_no_leader = "The legion has no available leader",
    err_no_ap = "Not enough action points",
    orders_cancelled = "Order queue cancelled",
    orders_waiting_allies = "Waiting for most of the legion to gather before attacking",
    orders_garrison_avoid = "Enemy is too strong; holding garrison and avoiding battle",
    orders_attack_done = "Attack order finished",
    orders_target_gone = "Target destroyed; leader holding position",
    orders_target_changed = "Target leader changed; leader holding position",
    orders_target_friendly = "Target is friendly; order cleared",
    orders_target_peace = "Target no longer hostile; order cleared",
    orders_target_invisible = "Target out of sight; waiting",
    orders_target_cleared = "Target invalid; order cleared",
    status_refreshed = "Refreshed",
    status_located = "Located force",
    status_name_empty = "Name cannot be empty",
    status_no_elite_available = "No elite units available to recruit",
    status_recruit_unavailable = "Native recruit button not found",
  },
}

local unpack_fn = unpack or table.unpack

local function debug_enabled()
  local g = rawget(_G, "LEGION_MANAGER_DEBUG_LOG")
  if g ~= nil then
    return g == true
  end
  return DEBUG_LOG == true
end

local function file_log(msg)
  if not debug_enabled() then
    return
  end
  local io_lib = env.io or io
  if type(io_lib) == "table" and type(io_lib.open) == "function" then
    pcall(function()
      local f = io_lib.open("legion_manager_debug.log", "a")
      if f ~= nil then
        f:write("[ui] " .. tostring(msg) .. "\n")
        f:close()
      end
    end)
  end
end

local function log(msg)
  file_log(msg)
  if type(env.out) == "function" then
    pcall(env.out, "[legion_manager][ui] " .. tostring(msg))
  end
end

local function T(key, ...)
  local tbl = is_zh and STR.zh or STR.en
  local s = tbl[key]
  if s == nil then
    s = STR.en[key] or key
  end
  if select("#", ...) > 0 then
    local ok, formatted = pcall(string.format, s, ...)
    if ok then
      return formatted
    end
  end
  return s
end

local function detect_zh()
  local common = env.common
  if common ~= nil and type(common.get_context_value) == "function" then
    local ok, lang = pcall(common.get_context_value, "LocLanguage")
    if ok and type(lang) == "string" and lang ~= "" then
      local u = lang:upper()
      if u == "CN" or u == "ZH" or u:sub(1, 3) == "ZH_" then
        return true
      end
      return false
    end
  end
  return true
end

-- ---------------- 基础组件辅助 ----------------

local function valid(uic)
  if uic == nil then
    return false
  end
  local ok, r = pcall(function()
    return uic:IsValid()
  end)
  return ok and r == true
end

local function read_method(uic, method, fallback, ...)
  if uic == nil then
    return fallback
  end
  local args = { ... }
  local ok, val = pcall(function()
    return uic[method](uic, unpack_fn(args))
  end)
  if ok and val ~= nil then
    return val
  end
  return fallback
end

local function get_position(uic)
  if not valid(uic) then
    return 0, 0
  end
  local ok, x, y = pcall(function()
    return uic:Position()
  end)
  if ok and type(x) == "number" then
    return x, (type(y) == "number" and y or 0)
  end
  return 0, 0
end

local function place(uic, x, y, w, h)
  if not valid(uic) then
    return
  end
  if w ~= nil and h ~= nil then
    local cw = read_method(uic, "Width", nil)
    local ch = read_method(uic, "Height", nil)
    if cw ~= w or ch ~= h then
      pcall(function()
        uic:SetCanResizeWidth(true)
        uic:SetCanResizeHeight(true)
        uic:Resize(w, h, false)
      end)
    end
  end
  pcall(function()
    uic:SetDockingPoint(0)
    uic:SetDockOffset(0, 0)
    uic:MoveTo(x, y)
  end)
end

local function set_visible(uic, visible)
  if not valid(uic) then
    return
  end
  local cur = read_method(uic, "Visible", nil)
  if cur ~= visible then
    pcall(function()
      uic:SetVisible(visible)
    end)
  end
end

local function set_text(uic, text)
  if not valid(uic) then
    return
  end
  local t = tostring(text or "")
  local ok = pcall(function()
    uic:SetText(t, "")
  end)
  if not ok then
    pcall(function()
      uic:SetStateText(t)
    end)
  end
end

local function set_input_text(uic, text)
  if not valid(uic) then
    return
  end
  local t = tostring(text or "")
  local ok = pcall(function()
    uic:SetStateText(t)
  end)
  if not ok then
    pcall(function()
      uic:SetText(t, "")
    end)
  end
end

local function get_input_text(uic)
  if not valid(uic) then
    return ""
  end
  local v = read_method(uic, "GetStateText", nil)
  if type(v) ~= "string" then
    v = read_method(uic, "GetText", "")
  end
  if type(v) ~= "string" then
    return ""
  end
  local trimmed = v:match("^%s*(.-)%s*$")
  return trimmed or v
end

local function set_tooltip(uic, text)
  if not valid(uic) or text == nil then
    return
  end
  pcall(function()
    uic:SetTooltipText(tostring(text), "", true)
  end)
end

local function set_btn_disabled(btn, disabled)
  if not valid(btn) then
    return
  end
  local cur = read_method(btn, "CurrentState", "")
  if type(cur) ~= "string" then
    cur = ""
  end
  if disabled then
    if cur:sub(1, 8) ~= "inactive" then
      pcall(function()
        btn:SetState("inactive")
      end)
    end
    pcall(function()
      btn:SetDisabled(true)
    end)
  else
    if cur:sub(1, 8) == "inactive" then
      pcall(function()
        btn:SetState("active")
      end)
    end
    pcall(function()
      btn:SetDisabled(false)
    end)
  end
end

local function bump_priority(comp, priority)
  if valid(comp) then
    pcall(function()
      comp:PropagatePriority(priority)
    end)
  end
end

local function make(parent, name, template)
  if parent == nil then
    return nil
  end
  local ok, comp = pcall(function()
    return env.core:get_or_create_component(PREFIX .. name, template, parent)
  end)
  if ok and comp ~= nil then
    return comp
  end
  log("create component failed: " .. tostring(name) .. " tpl=" .. tostring(template) .. " err=" .. tostring(comp))
  return nil
end

local function defer(fn)
  local cm = env.cm
  if cm ~= nil and type(cm.real_callback) == "function" then
    local ok = pcall(function()
      cm:real_callback(fn, 10)
    end)
    if ok then
      return true
    end
  end
  if env.core ~= nil and type(env.core.real_callback) == "function" then
    local ok = pcall(function()
      env.core:real_callback(fn, 10)
    end)
    if ok then
      return true
    end
  end
  fn()
  return false
end

-- ---------------- 根节点 / HUD 定位 ----------------

local function get_root()
  local core = env.core
  if core == nil then
    return nil
  end
  if type(core.is_ui_created) == "function" then
    local ok_ui, created = pcall(function()
      return core:is_ui_created()
    end)
    if ok_ui and created == false then
      return nil
    end
  end
  local ok, root = pcall(function()
    return core:get_ui_root()
  end)
  if ok and root ~= nil then
    return root
  end
  return nil
end

local function get_root_geometry()
  local rx, ry, rw, rh = 0, 0, 1600, 900
  local root = get_root()
  if valid(root) then
    rx, ry = get_position(root)
    rw = tonumber(read_method(root, "Width", 1600)) or 1600
    rh = tonumber(read_method(root, "Height", 900)) or 900
  end
  return rx, ry, rw, rh
end

local function get_hud()
  if valid(hud) then
    return hud
  end
  local root = get_root()
  if root == nil then
    return nil
  end
  local ok, h = pcall(env.find_uicomponent, root, "hud_campaign")
  if ok and h ~= nil then
    hud = h
    return hud
  end
  return nil
end

local function get_group(h)
  if valid(group) then
    return group
  end
  if not valid(h) then
    return nil
  end
  local ok, g = pcall(env.find_uicomponent, h, "faction_buttons_docker", "button_group_management")
  if ok and g ~= nil then
    group = g
    return group
  end
  return nil
end

local function sync_entry_state()
  if not valid(entry) then
    return
  end
  local cur = read_method(entry, "CurrentState", "")
  local is_selected = type(cur) == "string" and cur:sub(1, 8) == "selected"
  if is_selected ~= panel_open then
    pcall(function()
      entry:SetState(panel_open and "selected" or "active")
    end)
  end
end

local function ensure_entry()
  local h = get_hud()
  if not valid(h) then
    return nil
  end
  local g = get_group(h)
  if not valid(g) then
    return nil
  end
  if not valid(entry) then
    local ok, comp = pcall(function()
      return env.core:get_or_create_component(ID_ENTRY, ENTRY_TEMPLATE, g)
    end)
    if not ok or comp == nil then
      return nil
    end
    entry = comp
    pcall(function()
      entry:SetImagePath(ENTRY_ICON, 0)
    end)
    set_tooltip(entry, T("entry_tip"))
    pcall(function()
      g:Layout()
    end)
  end
  sync_entry_state()
  return entry
end

-- ---------------- 文本/数据格式化 ----------------

local function fmt_int(v)
  local n = tonumber(v) or 0
  if n - n ~= 0 then
    return 0
  end
  return math.floor(n + 0.5)
end

local function localised(key)
  local common = env.common
  if common ~= nil and type(common.get_localised_string) == "function" then
    local ok, s = pcall(common.get_localised_string, key)
    if ok and type(s) == "string" and s ~= "" then
      return s
    end
  end
  return nil
end

local STANCE_LABEL_KEYS = {
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT = "stance_default",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_MARCH = "stance_march",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_DOUBLE_TIME = "stance_march",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_SET_CAMP = "stance_camp",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_FIXED_CAMP = "stance_camp",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_SET_CAMP_RAIDING = "stance_camp_raiding",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_LAND_RAID = "stance_raid",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_AMBUSH = "stance_ambush",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_TUNNELING = "stance_tunneling",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_CHANNELING = "stance_channeling",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_ASTROMANCY = "stance_astromancy",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_MUSTER = "stance_muster",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_SETTLE = "stance_settle",
  MILITARY_FORCE_ACTIVE_STANCE_TYPE_STALKING = "stance_stalking",
}

local function stance_text(stance_key)
  if type(stance_key) ~= "string" or stance_key == "" then
    return T("stance_default")
  end
  local label_key = STANCE_LABEL_KEYS[stance_key]
  if label_key ~= nil then
    return T(label_key)
  end
  local suffix = stance_key:match("STANCE_TYPE_(.+)$")
  if suffix ~= nil and suffix ~= "" then
    return suffix
  end
  return stance_key
end

local function directive_text(d)
  local mode = type(d) == "table" and d.mode or "none"
  if mode == "follow" then
    return T("dir_follow")
  elseif mode == "garrison" then
    local pk = d.province_key
    if type(pk) == "string" and pk ~= "" then
      local prov = localised("provinces_onscreen_" .. pk)
      if prov ~= nil then
        return T("dir_garrison_province", prov)
      end
      return T("dir_garrison_province", pk)
    end
    return T("dir_garrison")
  elseif mode == "conquer" then
    local pk = d.province_key
    if type(pk) == "string" and pk ~= "" then
      local prov = localised("provinces_onscreen_" .. pk)
      if prov ~= nil then
        return T("dir_conquer_province", prov)
      end
      return T("dir_conquer_province", pk)
    end
    return T("dir_conquer")
  elseif mode == "attack" then
    return T("dir_attack")
  end
  return T("dir_none")
end

-- ---------------- 指令引擎桥接 ----------------

local function orders_busy()
  if orders_ref == nil or type(orders_ref.is_busy) ~= "function" then
    return false
  end
  local ok, busy = pcall(orders_ref.is_busy)
  return ok and busy == true
end

local function call_order(name, ...)
  if orders_ref == nil or type(orders_ref[name]) ~= "function" then
    return false, "status_no_orders"
  end
  local ok, order_ok, msg_key = pcall(orders_ref[name], ...)
  if not ok then
    return false, "status_order_failed"
  end
  return order_ok == true, msg_key
end

local function order_message(msg_key)
  if type(msg_key) ~= "string" or msg_key == "" then
    return nil
  end
  local text = localised(msg_key)
  if type(text) == "string" and text ~= "" and text ~= msg_key then
    return text
  end
  local mapped = T(msg_key)
  if type(mapped) == "string" and mapped ~= "" and mapped ~= msg_key then
    return mapped
  end
  return nil
end

local function finish_order(order_ok, msg_key, success_text)
  if order_ok then
    status_text = success_text
    return true
  end
  status_text = order_message(msg_key) or T("status_order_failed")
  return false
end

local function set_idle_legion(legion_id)
  if state_ref ~= nil and type(state_ref.set_legion_directive) == "function" then
    pcall(state_ref.set_legion_directive, legion_id, { mode = "none" })
  end
  status_text = T("status_idle")
end

local function cancel_legion_orders(legion_id)
  if orders_ref ~= nil and type(orders_ref.cancel_legion) == "function" then
    pcall(orders_ref.cancel_legion, legion_id)
  end
end

local function force_province_text(force)
  local prov = force.province_name
  if type(prov) ~= "string" or prov == "" then
    prov = force.province_key
  end
  if type(prov) ~= "string" or prov == "" then
    return "-"
  end
  return prov
end

local function set_image(uic, path)
  if not valid(uic) or type(path) ~= "string" or path == "" then
    return
  end
  pcall(function()
    uic:SetImagePath(path, 0)
  end)
end

local function estimate_text_px(text, font_size)
  if type(text) ~= "string" or text == "" then
    return 0
  end
  local w = 0
  local i = 1
  local n = #text
  while i <= n do
    local b = text:byte(i)
    if b == nil then
      break
    end
    if b < 128 then
      w = w + font_size * 0.58
      i = i + 1
    elseif b < 224 then
      w = w + font_size * 0.62
      i = i + 2
    else
      w = w + font_size
      i = i + 3
    end
  end
  return math.floor(w + 0.5)
end

local function specs_width(specs, gap)
  local total = 0
  for i = 1, #specs do
    total = total + (specs[i].w or 60)
    if i > 1 then
      total = total + gap
    end
  end
  return total
end

local function layout_buttons(slot, specs, right_x, y, h, clicks)
  if slot == nil then
    return 0
  end
  local gap = 6
  local total_w = specs_width(specs, gap)
  local cur_x = right_x - total_w
  for i = 1, #specs do
    local spec = specs[i]
    local b = slot.buttons[i]
    local bw = spec.w or 60
    if valid(b) then
      place(b, cur_x, y, bw, h)
      set_text(b, spec.text or "")
      set_tooltip(b, spec.tip or spec.text or "")
      set_btn_disabled(b, spec.disabled == true)
      set_visible(b, true)
      local bi = slot.button_icons and slot.button_icons[i] or nil
      if valid(bi) then
        if type(spec.icon) == "string" and spec.icon ~= "" then
          local iw = spec.icon_w or 18
          local ih = spec.icon_h or 18
          place(bi, cur_x + math.floor((bw - iw) / 2), y + math.floor((h - ih) / 2), iw, ih)
          set_image(bi, spec.icon)
          set_visible(bi, true)
        else
          set_visible(bi, false)
        end
      end
      local bid = slot.button_ids[i]
      if bid ~= nil and spec.action ~= nil then
        clicks[bid] = spec.action
        button_rects[bid] = { x = cur_x, y = y, w = bw, h = h }
      end
    end
    cur_x = cur_x + bw + gap
  end
  for i = #specs + 1, slot.button_count do
    set_visible(slot.buttons[i], false)
    if slot.button_icons and slot.button_icons[i] then
      set_visible(slot.button_icons[i], false)
    end
  end
  return total_w
end

-- ---------------- 面板控件池 ----------------

local function make_row_child(pool_prefix, index, suffix, template, priority)
  local c = make(panel, pool_prefix .. "_row_" .. index .. "_" .. suffix, template)
  bump_priority(c, priority or 122)
  set_visible(c, false)
  return c
end

local function ensure_row_slot(pool, prefix, row_template, max_buttons, index)
  if widgets == nil or not valid(panel) then
    return nil
  end
  local slot = pool[index]
  if slot == nil then
    slot = { buttons = {}, button_ids = {}, button_icons = {}, button_count = max_buttons, decor = {} }
    slot.row = make(panel, prefix .. "_row_" .. index, row_template)
    slot.row_id = read_method(slot.row, "Id", "")
    bump_priority(slot.row, 121)
    if prefix == "legion" then
      slot.arrow = make_row_child(prefix, index, "arrow", TPL_BADGE, 122)
      slot.banner = make_row_child(prefix, index, "banner", TPL_ICON, 122)
      slot.title = make_row_child(prefix, index, "title", TPL_BADGE, 122)
      slot.status = make_row_child(prefix, index, "status", TPL_VALUE, 122)
      slot.ic_army = make_row_child(prefix, index, "ic_army", TPL_ICON, 122)
      slot.lbl_army = make_row_child(prefix, index, "lbl_army", TPL_VALUE, 122)
      slot.ic_units = make_row_child(prefix, index, "ic_units", TPL_ICON, 122)
      slot.lbl_units = make_row_child(prefix, index, "lbl_units", TPL_VALUE, 122)
      slot.ic_upkeep = make_row_child(prefix, index, "ic_upkeep", TPL_ICON, 122)
      slot.lbl_upkeep = make_row_child(prefix, index, "lbl_upkeep", TPL_VALUE, 122)
      slot.decor = {
        slot.arrow, slot.banner, slot.title, slot.status,
        slot.ic_army, slot.lbl_army, slot.ic_units, slot.lbl_units, slot.ic_upkeep, slot.lbl_upkeep,
      }
    else
      slot.pframe = make_row_child(prefix, index, "pframe", TPL_PORTRAIT, 122)
      slot.portrait = make(slot.pframe, prefix .. "_row_" .. index .. "_portrait", TPL_ICON)
      bump_priority(slot.portrait, 123)
      set_visible(slot.portrait, false)
      slot.star = make_row_child(prefix, index, "star", TPL_ICON, 125)
      slot.title = make_row_child(prefix, index, "title", TPL_BADGE, 122)
      slot.ic_prov = make_row_child(prefix, index, "ic_prov", TPL_ICON, 122)
      slot.lbl_prov = make_row_child(prefix, index, "lbl_prov", TPL_VALUE, 122)
      slot.status = make_row_child(prefix, index, "status", TPL_VALUE, 122)
      slot.ic_units = make_row_child(prefix, index, "ic_units", TPL_ICON, 122)
      slot.lbl_units = make_row_child(prefix, index, "lbl_units", TPL_VALUE, 122)
      slot.ic_upkeep = make_row_child(prefix, index, "ic_upkeep", TPL_ICON, 122)
      slot.lbl_upkeep = make_row_child(prefix, index, "lbl_upkeep", TPL_VALUE, 122)
      slot.lbl_hp = make_row_child(prefix, index, "lbl_hp", TPL_VALUE, 122)
      slot.ic_move = make_row_child(prefix, index, "ic_move", TPL_ICON, 122)
      slot.lbl_move = make_row_child(prefix, index, "lbl_move", TPL_VALUE, 122)
      slot.bar_hp_bg = make_row_child(prefix, index, "bar_hp_bg", TPL_BAR_BG, 122)
      slot.bar_hp_fill = make_row_child(prefix, index, "bar_hp_fill", TPL_BAR_FILL_HP, 123)
      slot.bar_hp_text = make_row_child(prefix, index, "bar_hp_text", TPL_BAR_LABEL, 124)
      slot.bar_ap_bg = make_row_child(prefix, index, "bar_ap_bg", TPL_BAR_BG, 122)
      slot.bar_ap_fill = make_row_child(prefix, index, "bar_ap_fill", TPL_BAR_FILL_AP, 123)
      slot.bar_ap_text = make_row_child(prefix, index, "bar_ap_text", TPL_BAR_LABEL, 124)
      slot.decor = {
        slot.pframe, slot.portrait, slot.star, slot.title,
        slot.ic_prov, slot.lbl_prov, slot.status,
        slot.ic_units, slot.lbl_units, slot.ic_upkeep, slot.lbl_upkeep, slot.lbl_hp, slot.ic_move, slot.lbl_move,
        slot.bar_hp_bg, slot.bar_hp_fill, slot.bar_hp_text, slot.bar_ap_bg, slot.bar_ap_fill, slot.bar_ap_text,
      }
    end
    for j = 1, max_buttons do
      local b = make(panel, prefix .. "_row_" .. index .. "_btn_" .. j, TPL_BUTTON)
      slot.buttons[j] = b
      slot.button_ids[j] = read_method(b, "Id", "")
      bump_priority(b, 123)
      local bi = make(panel, prefix .. "_row_" .. index .. "_btn_ic_" .. j, TPL_ICON)
      slot.button_icons[j] = bi
      bump_priority(bi, 124)
      set_visible(bi, false)
    end
    pool[index] = slot
  end
  return slot
end

local function ensure_section(index)
  if widgets == nil or not valid(panel) then
    return nil
  end
  local comp = widgets.sections[index]
  if comp == nil then
    comp = make(panel, "section_" .. index, TPL_LABEL)
    bump_priority(comp, 121)
    widgets.sections[index] = comp
  end
  return comp
end

local function ensure_divider(index)
  if widgets == nil or not valid(panel) then
    return nil
  end
  local comp = widgets.dividers[index]
  if comp == nil then
    comp = make(panel, "divider_" .. index, TPL_ACCENT)
    bump_priority(comp, 121)
    widgets.dividers[index] = comp
  end
  return comp
end

local function hide_panel_slots()
  if widgets == nil then
    return
  end
  local pools = { widgets.legion_rows, widgets.member_rows, widgets.unassigned_rows }
  for pi = 1, #pools do
    for _, slot in pairs(pools[pi]) do
      set_visible(slot.row, false)
      if type(slot.decor) == "table" then
        for d = 1, #slot.decor do
          set_visible(slot.decor[d], false)
        end
      end
      for j = 1, slot.button_count do
        set_visible(slot.buttons[j], false)
        if slot.button_icons and slot.button_icons[j] then
          set_visible(slot.button_icons[j], false)
        end
      end
    end
  end
  for _, c in pairs(widgets.sections) do
    set_visible(c, false)
  end
  for _, c in pairs(widgets.dividers) do
    set_visible(c, false)
  end
end

local function create_panel(h)
  local p = make(h, "panel", TPL_PANEL)
  if not valid(p) then
    return
  end
  panel = p
  widgets = {
    legion_rows = {},
    member_rows = {},
    unassigned_rows = {},
    sections = {},
    dividers = {},
  }
  widgets.title = make(panel, "title", TPL_HEADER)
  widgets.new_btn = make(panel, "new_btn", TPL_BUTTON)
  widgets.stop_btn = make(panel, "stop_btn", TPL_BUTTON)
  widgets.refresh_btn = make(panel, "refresh_btn", TPL_BUTTON)
  widgets.close_btn = make(panel, "close_btn", TPL_BUTTON)
  widgets.prev_btn = make(panel, "prev_btn", TPL_BUTTON)
  widgets.next_btn = make(panel, "next_btn", TPL_BUTTON)
  widgets.page_label = make(panel, "page_label", TPL_LABEL)
  widgets.status_label = make(panel, "status_label", TPL_LABEL)
  pcall(function()
    panel:PropagatePriority(120)
  end)
  bump_priority(widgets.title, 121)
  bump_priority(widgets.new_btn, 121)
  bump_priority(widgets.stop_btn, 121)
  bump_priority(widgets.refresh_btn, 121)
  bump_priority(widgets.close_btn, 121)
  bump_priority(widgets.prev_btn, 121)
  bump_priority(widgets.next_btn, 121)
  bump_priority(widgets.page_label, 121)
  bump_priority(widgets.status_label, 121)
  set_visible(widgets.prev_btn, false)
  set_visible(widgets.next_btn, false)
  set_visible(widgets.stop_btn, false)
  set_visible(widgets.page_label, false)
  set_visible(widgets.status_label, false)
  set_visible(panel, false)
end

-- ---------------- 菜单控件池 ----------------

local function create_menu(h)
  local mp = make(h, "menu_panel", TPL_PANEL)
  if not valid(mp) then
    return
  end
  menu_panel = mp
  menu_widgets = { items = {}, count = 0 }
  menu_widgets.title = make(menu_panel, "menu_title", TPL_HEADER)
  menu_widgets.close_btn = make(menu_panel, "menu_close", TPL_BUTTON)
  menu_widgets.close_id = read_method(menu_widgets.close_btn, "Id", ID_MENU_CLOSE)
  menu_widgets.prev_btn = make(menu_panel, "menu_prev", TPL_BUTTON)
  menu_widgets.next_btn = make(menu_panel, "menu_next", TPL_BUTTON)
  menu_widgets.page_label = make(menu_panel, "menu_page", TPL_LABEL)
  pcall(function()
    menu_panel:PropagatePriority(145)
  end)
  bump_priority(menu_widgets.title, 146)
  bump_priority(menu_widgets.close_btn, 146)
  bump_priority(menu_widgets.prev_btn, 146)
  bump_priority(menu_widgets.next_btn, 146)
  bump_priority(menu_widgets.page_label, 146)
  set_visible(menu_widgets.prev_btn, false)
  set_visible(menu_widgets.next_btn, false)
  set_visible(menu_widgets.page_label, false)
  set_visible(menu_panel, false)
end

local function ensure_menu_item(index)
  if menu_widgets == nil or not valid(menu_panel) then
    return nil
  end
  local item = menu_widgets.items[index]
  if item == nil then
    local comp = make(menu_panel, "menu_item_" .. index, TPL_BUTTON)
    if not valid(comp) then
      return nil
    end
    item = {
      comp = comp,
      id = read_method(comp, "Id", PREFIX .. "menu_item_" .. index),
    }
    menu_widgets.items[index] = item
    menu_widgets.count = menu_widgets.count + 1
    bump_priority(comp, 146)
    pcall(function()
      menu_panel:PropagatePriority(145)
    end)
    bump_priority(comp, 146)
  end
  return item
end

local function ensure_menu_delete(index)
  if menu_widgets == nil or not valid(menu_panel) then
    return nil, nil
  end
  local item = menu_widgets.items[index]
  if item == nil then
    return nil, nil
  end
  if item.del_comp == nil then
    local comp = make(menu_panel, "menu_del_" .. index, TPL_BUTTON)
    if not valid(comp) then
      return nil, nil
    end
    item.del_comp = comp
    item.del_id = read_method(comp, "Id", PREFIX .. "menu_del_" .. index)
    bump_priority(comp, 146)
  end
  return item.del_comp, item.del_id
end

-- ---------------- 输入弹窗控件池 ----------------

local function create_dialog(h)
  local dp = make(h, "dialog_panel", TPL_PANEL)
  if not valid(dp) then
    return
  end
  dialog_panel = dp
  dialog_widgets = {}
  dialog_widgets.title = make(dialog_panel, "dialog_title", TPL_HEADER)
  dialog_widgets.input = make(dialog_panel, "dialog_input", TPL_INPUT)
  dialog_widgets.ok = make(dialog_panel, "dialog_ok", TPL_BUTTON)
  dialog_widgets.cancel = make(dialog_panel, "dialog_cancel", TPL_BUTTON)
  pcall(function()
    dialog_panel:PropagatePriority(155)
  end)
  bump_priority(dialog_widgets.title, 156)
  bump_priority(dialog_widgets.input, 156)
  bump_priority(dialog_widgets.ok, 156)
  bump_priority(dialog_widgets.cancel, 156)
  set_visible(dialog_panel, false)
end

-- ---------------- 前向声明 ----------------

local request_ui_refresh
local apply_ui
local render_menu
local render_dialog
local close_menu

-- ---------------- 面板渲染 ----------------

local function build_panel_items()
  local items = {}
  local legions = (type(snapshot) == "table" and type(snapshot.legions) == "table") and snapshot.legions or {}
  local unassigned = (type(snapshot) == "table" and type(snapshot.unassigned) == "table") and snapshot.unassigned or {}

  items[#items + 1] = { kind = "section", text = T("section_legions", #legions), height = ITEM_H_SECTION }
  for i = 1, #legions do
    local legion = legions[i]
    if type(legion) == "table" then
      local is_exp = expanded_legions[legion.id] == true
      items[#items + 1] = {
        kind = "legion",
        legion = legion,
        expanded = is_exp,
        height = ITEM_H_LEGION,
      }
      if is_exp and type(legion.members) == "table" then
        for j = 1, #legion.members do
          local member = legion.members[j]
          if type(member) == "table" then
            items[#items + 1] = {
              kind = "member",
              legion = legion,
              force = member,
              is_leader = (member.mf_cqi == legion.leader_mf_cqi),
              height = ITEM_H_MEMBER,
            }
          end
        end
      end
    end
  end
  items[#items + 1] = { kind = "divider", height = ITEM_H_DIVIDER }
  items[#items + 1] = { kind = "section", text = T("section_unassigned", #unassigned), height = ITEM_H_SECTION }
  for i = 1, #unassigned do
    local force = unassigned[i]
    if type(force) == "table" then
      items[#items + 1] = { kind = "unassigned", force = force, height = ITEM_H_UNASSIGNED }
    end
  end
  return items
end

local function paginate_items(items, list_h)
  local pages = {}
  local cur = {}
  local cur_h = 0
  for i = 1, #items do
    local it = items[i]
    if #cur > 0 and cur_h + it.height > list_h then
      pages[#pages + 1] = cur
      cur = {}
      cur_h = 0
    end
    cur[#cur + 1] = it
    cur_h = cur_h + it.height
  end
  pages[#pages + 1] = cur
  return pages
end

local function render_panel()
  if not valid(panel) or widgets == nil then
    return
  end
  local rx, ry, rw, rh = get_root_geometry()
  local panel_w = 860
  local panel_h = math.floor(math.min(680, math.max(360, rh - 160)))
  local panel_x = rx + math.floor((rw - panel_w) * 0.56)
  local min_x = rx + 12
  local max_x = rx + rw - panel_w - 12
  if max_x < min_x then
    max_x = min_x
  end
  if panel_x < min_x then
    panel_x = min_x
  end
  if panel_x > max_x then
    panel_x = max_x
  end
  local panel_y = ry + math.floor((rh - panel_h) / 2)
  if panel_y < ry + 12 then
    panel_y = ry + 12
  end
  place(panel, panel_x, panel_y, panel_w, panel_h)
  set_visible(panel, true)

  panel_clicks = {}
  button_rects = {}

  -- 顶栏
  local title_x = panel_x + 14
  local top_y = panel_y + 10
  local top_h = 34
  local close_w = 34
  local close_x = panel_x + panel_w - 12 - close_w
  place(widgets.close_btn, close_x, top_y, close_w, top_h)
  set_text(widgets.close_btn, T("close_btn"))
  set_tooltip(widgets.close_btn, T("close_tip"))
  set_btn_disabled(widgets.close_btn, false)
  set_visible(widgets.close_btn, true)

  local refresh_w = 64
  local refresh_x = close_x - 6 - refresh_w
  place(widgets.refresh_btn, refresh_x, top_y, refresh_w, top_h)
  set_text(widgets.refresh_btn, T("refresh_btn"))
  set_tooltip(widgets.refresh_btn, T("refresh_tip"))
  set_btn_disabled(widgets.refresh_btn, false)
  set_visible(widgets.refresh_btn, true)

  local new_w = 116
  local new_x = refresh_x - 6 - new_w
  place(widgets.new_btn, new_x, top_y, new_w, top_h)
  set_text(widgets.new_btn, T("new_btn"))
  set_tooltip(widgets.new_btn, T("new_tip"))
  set_btn_disabled(widgets.new_btn, false)
  set_visible(widgets.new_btn, true)

  local stop_w = 64
  local stop_x = new_x - 6 - stop_w
  local busy = orders_busy()
  place(widgets.stop_btn, stop_x, top_y, stop_w, top_h)
  set_text(widgets.stop_btn, T("stop_btn"))
  set_tooltip(widgets.stop_btn, T("stop_tip"))
  set_btn_disabled(widgets.stop_btn, not busy)
  set_visible(widgets.stop_btn, busy)

  local title_w = stop_x - 6 - title_x
  if title_w < 100 then
    title_w = 100
  end
  place(widgets.title, title_x, top_y, title_w, top_h)
  set_text(widgets.title, T("title"))
  set_visible(widgets.title, true)

  -- 列表区（扁平化虚拟表 + 分页）
  local top_bar_h = 52
  local bottom_bar_h = 44
  local list_x = panel_x + 12
  local list_y = panel_y + top_bar_h
  local list_w = panel_w - 24
  local list_h = panel_h - top_bar_h - bottom_bar_h
  if list_h < 60 then
    list_h = 60
  end

  local items = build_panel_items()
  local pages = paginate_items(items, list_h)
  total_page_count = #pages
  if total_page_count < 1 then
    total_page_count = 1
  end
  if current_page < 1 then
    current_page = 1
  end
  if current_page > total_page_count then
    current_page = total_page_count
  end
  local page_items = pages[current_page] or {}

  hide_panel_slots()
  local y = list_y
  local leg_i, mem_i, una_i, sec_i, div_i = 0, 0, 0, 0, 0
  local content_right = list_x + list_w - 10

  local function render_force_card(slot, force, card_x, card_y, card_w, card_h, is_leader, specs, hide_status)
    place(slot.row, card_x, card_y, card_w, card_h)
    set_text(slot.row, "")
    set_visible(slot.row, true)

    -- 左侧 68x68 金边头像框（clipchildren=true）；Portholes 原图固定 300x164，等比 117x64 居中裁切只露高清大头、零变形
    local pf_x = card_x + 8
    local pf_y = card_y + 5
    place(slot.pframe, pf_x, pf_y, 68, 68)
    set_visible(slot.pframe, true)
    local has_portrait = (type(force.portrait_path) == "string" and force.portrait_path ~= "")
    local ppath = has_portrait and force.portrait_path or ICON_ARMY
    if has_portrait then
      place(slot.portrait, pf_x - 24, pf_y + 2, 117, 64)
    else
      place(slot.portrait, pf_x + 12, pf_y + 12, 44, 44)
    end
    set_image(slot.portrait, ppath)
    set_visible(slot.portrait, true)
    if is_leader then
      place(slot.star, card_x + 2, card_y + 1, 22, 22)
      set_image(slot.star, ICON_LEADER_STAR)
      bump_priority(slot.star, 125)
      set_visible(slot.star, true)
    else
      set_visible(slot.star, false)
    end

    -- 中间双行信息区
    local info_x = card_x + 88
    local top_row_y = card_y + 13
    local bot_row_y = card_y + 45
    local leader_text = tostring(force.leader_name or "")
    if is_leader then
      leader_text = leader_text .. T("lbl_leader_tag")
    end
    place(slot.title, info_x, top_row_y, 210, 22)
    set_text(slot.title, leader_text)
    set_visible(slot.title, true)

    place(slot.ic_prov, info_x + 214, top_row_y + 3, 16, 16)
    set_image(slot.ic_prov, ICON_PROVINCES)
    set_visible(slot.ic_prov, true)
    place(slot.lbl_prov, info_x + 234, top_row_y + 1, 130, 20)
    set_text(slot.lbl_prov, force_province_text(force))
    set_visible(slot.lbl_prov, true)

    place(slot.status, info_x + 368, top_row_y + 1, 110, 20)
    if hide_status then
      set_visible(slot.status, false)
    else
      set_text(slot.status, "[" .. directive_text(force.effective_directive) .. "]")
      set_visible(slot.status, true)
    end

    -- 下行：兵牌 13/20 + 金币维护费 + HP 100%（原行动力位置）+ 行动力 100%（HP 右侧）
    place(slot.ic_units, info_x, bot_row_y + 1, 16, 16)
    set_image(slot.ic_units, ICON_FORCES)
    set_visible(slot.ic_units, true)
    place(slot.lbl_units, info_x + 20, bot_row_y, 110, 20)
    set_text(slot.lbl_units, T("lbl_units_cap", fmt_int(force.unit_count), fmt_int(force.unit_capacity)))
    set_visible(slot.lbl_units, true)

    place(slot.ic_upkeep, info_x + 96, bot_row_y + 1, 16, 16)
    set_image(slot.ic_upkeep, ICON_INCOME)
    set_visible(slot.ic_upkeep, true)
    place(slot.lbl_upkeep, info_x + 116, bot_row_y, 84, 20)
    set_text(slot.lbl_upkeep, tostring(fmt_int(force.upkeep)))
    set_visible(slot.lbl_upkeep, true)

    place(slot.lbl_hp, info_x + 206, bot_row_y, 84, 20)
    set_text(slot.lbl_hp, T("lbl_hp", fmt_int(force.hp_percent)))
    set_visible(slot.lbl_hp, true)

    place(slot.ic_move, info_x + 296, bot_row_y + 1, 16, 16)
    set_image(slot.ic_move, ICON_MOVESPEED)
    set_visible(slot.ic_move, true)
    place(slot.lbl_move, info_x + 316, bot_row_y, 130, 20)
    set_text(slot.lbl_move, T("lbl_move", fmt_int(force.ap_percent)))
    set_visible(slot.lbl_move, true)

    layout_buttons(slot, specs, content_right, card_y + math.floor((card_h - 28) / 2), 28, panel_clicks)
  end

  local function render_member_card(slot, force, card_x, card_y, card_w, card_h, is_leader, legion)
    place(slot.row, card_x, card_y, card_w, card_h)
    set_text(slot.row, "")
    set_visible(slot.row, true)

    -- 头像框
    local pf_x = card_x + 8
    local pf_y = card_y + 22
    place(slot.pframe, pf_x, pf_y, 68, 68)
    set_visible(slot.pframe, true)
    local has_portrait = (type(force.portrait_path) == "string" and force.portrait_path ~= "")
    local ppath = has_portrait and force.portrait_path or ICON_ARMY
    if has_portrait then
      place(slot.portrait, pf_x - 24, pf_y + 2, 117, 64)
    else
      place(slot.portrait, pf_x + 12, pf_y + 12, 44, 44)
    end
    set_image(slot.portrait, ppath)
    set_visible(slot.portrait, true)
    if is_leader then
      place(slot.star, card_x + 2, card_y + 18, 22, 22)
      set_image(slot.star, ICON_LEADER_STAR)
      bump_priority(slot.star, 125)
      set_visible(slot.star, true)
    else
      set_visible(slot.star, false)
    end

    local info_x = card_x + 88
    local col3_x = card_x + 246
    local col4_x = card_x + 440

    -- 名称 / 人员
    local leader_text = tostring(force.leader_name or "")
    if is_leader then
      leader_text = leader_text .. T("lbl_leader_tag")
    end
    place(slot.title, info_x, card_y + 24, 150, 22)
    set_text(slot.title, leader_text)
    set_visible(slot.title, true)
    place(slot.lbl_units, info_x, card_y + 66, 150, 20)
    set_text(slot.lbl_units, T("lbl_units_cap", fmt_int(force.unit_count), fmt_int(force.unit_capacity)))
    set_visible(slot.lbl_units, true)
    set_visible(slot.ic_units, false)

    -- HP / 行动力 横向柱 + 维护费文本
    local bar_x = col3_x + 54
    local bar_w = 126
    local bar_h = 18
    local function place_metric_bar(bg, fill, txt, x, y, pct)
      local p = tonumber(pct) or 0
      if p < 0 then p = 0 end
      if p > 100 then p = 100 end
      place(bg, x, y, bar_w, bar_h)
      set_visible(bg, true)
      local fw = math.floor((bar_w - 2) * p / 100)
      if p > 0 and fw < 1 then fw = 1 end
      if fw < 0 then fw = 0 end
      place(fill, x + 1, y + 1, fw, bar_h - 2)
      set_visible(fill, fw > 0)
      place(txt, x, y, bar_w, bar_h)
      set_text(txt, fmt_int(p) .. "%")
      set_visible(txt, true)
    end

    place(slot.lbl_hp, col3_x, card_y + 11, 52, 18)
    set_text(slot.lbl_hp, T("lbl_hp_short"))
    set_visible(slot.lbl_hp, true)
    place_metric_bar(slot.bar_hp_bg, slot.bar_hp_fill, slot.bar_hp_text, bar_x, card_y + 11, force.hp_percent)

    place(slot.lbl_move, col3_x, card_y + 39, 52, 18)
    set_text(slot.lbl_move, T("lbl_ap_short"))
    set_visible(slot.lbl_move, true)
    place_metric_bar(slot.bar_ap_bg, slot.bar_ap_fill, slot.bar_ap_text, bar_x, card_y + 39, force.ap_percent)

    place(slot.ic_upkeep, col3_x, card_y + 70, 16, 16)
    set_image(slot.ic_upkeep, ICON_INCOME)
    set_visible(slot.ic_upkeep, true)
    place(slot.lbl_upkeep, col3_x + 20, card_y + 69, 170, 18)
    set_text(slot.lbl_upkeep, T("lbl_upkeep_fmt", fmt_int(force.upkeep)))
    set_visible(slot.lbl_upkeep, true)
    set_visible(slot.ic_move, false)

    -- 当前指令（与 HP 行对齐）/ 所在位置（与维护费行对齐）
    place(slot.status, col4_x, card_y + 11, 180, 18)
    set_text(slot.status, "[" .. directive_text(force.effective_directive) .. "]")
    set_visible(slot.status, true)
    place(slot.lbl_prov, col4_x, card_y + 69, 200, 18)
    set_text(slot.lbl_prov, force_province_text(force))
    set_visible(slot.lbl_prov, true)
    set_visible(slot.ic_prov, false)

    -- 右侧 2x2 按钮：设帅 | 查看位置 / 移出 | 指令(下拉图标)
    local gap = 6
    local btn_w = 60
    local btn_h = 26
    local grid_w = btn_w * 2 + gap
    local grid_left = content_right - grid_w
    local top_y = card_y + 26
    local bot_y = card_y + 58

    local function place_member_button(idx, bx, by, spec)
      local b = slot.buttons[idx]
      local bi = slot.button_icons and slot.button_icons[idx] or nil
      if not valid(b) then
        return
      end
      local is_visible = spec.visible ~= false
      place(b, bx, by, btn_w, btn_h)
      set_text(b, spec.text or "")
      set_tooltip(b, spec.tip or spec.text or "")
      set_btn_disabled(b, false)
      set_visible(b, is_visible)
      if valid(bi) then
        if is_visible and type(spec.icon) == "string" and spec.icon ~= "" then
          local iw = spec.icon_w or 16
          local ih = spec.icon_h or 16
          place(bi, bx + math.floor((btn_w - iw) / 2), by + math.floor((btn_h - ih) / 2), iw, ih)
          set_image(bi, spec.icon)
          set_visible(bi, true)
        else
          set_visible(bi, false)
        end
      end
      local bid = slot.button_ids[idx]
      if is_visible and bid ~= nil and spec.action ~= nil then
        panel_clicks[bid] = spec.action
        button_rects[bid] = { x = bx, y = by, w = btn_w, h = btn_h }
      end
    end

    place_member_button(1, grid_left, top_y, {
      visible = not is_leader,
      text = is_leader and "" or T("btn_setleader"),
      tip = T("tip_setleader"),
      action = { type = "set_leader", legion_id = legion.id, mf_cqi = force.mf_cqi },
    })
    place_member_button(2, grid_left + btn_w + gap, top_y, {
      text = "",
      tip = T("tip_locate"),
      icon = ICON_LOCATE,
      action = { type = "locate", force = force },
    })
    place_member_button(3, grid_left, bot_y, {
      text = T("btn_remove"),
      tip = T("tip_remove"),
      action = { type = "remove_member", legion_id = legion.id, mf_cqi = force.mf_cqi },
    })
    local more_bid = slot.button_ids[4]
    place_member_button(4, grid_left + btn_w + gap, bot_y, {
      text = "",
      tip = T("tip_member_more"),
      icon = ICON_DROPDOWN,
      icon_w = 18,
      icon_h = 18,
      action = {
        type = "open_member_more",
        legion_id = legion.id,
        mf_cqi = force.mf_cqi,
        char_cqi = tonumber(force.char_cqi) or 0,
        button_id = more_bid,
      },
    })
    if more_bid ~= nil then
      button_rects[more_bid] = { x = grid_left + btn_w + gap, y = bot_y, w = btn_w, h = btn_h }
    end
  end

  for ii = 1, #page_items do
    local it = page_items[ii]
    local ok_item, err_item = xpcall(function()
    if it.kind == "section" then
      sec_i = sec_i + 1
      local lbl = ensure_section(sec_i)
      if valid(lbl) then
        place(lbl, list_x, y + 2, list_w, 24)
        set_text(lbl, it.text or "")
        set_visible(lbl, true)
      end
    elseif it.kind == "divider" then
      div_i = div_i + 1
      local acc = ensure_divider(div_i)
      if valid(acc) then
        place(acc, list_x, y + 5, list_w, 2)
        set_visible(acc, true)
      end
    elseif it.kind == "legion" then
      leg_i = leg_i + 1
      local legion = it.legion
      local slot = ensure_row_slot(widgets.legion_rows, "legion", TPL_ROW, 4, leg_i)
      if slot ~= nil and valid(slot.row) then
        local arrow = it.expanded and "▼" or "▶"
        local specs = {
          {
            w = 84,
            text = T("btn_directive"),
            tip = T("tip_directive_legion"),
            action = {
              type = "open_directive_legion",
              legion_id = legion.id,
              button_id = slot.button_ids[1],
            },
          },
          {
            w = 56,
            text = T("btn_rename"),
            tip = T("tip_rename"),
            action = { type = "open_rename", legion_id = legion.id, name = legion.name },
          },
          {
            w = 56,
            text = T("btn_delete"),
            tip = T("tip_delete"),
            action = { type = "delete_legion", legion_id = legion.id, name = legion.name },
          },
        }
        local card_y = y + 2
        local card_h = 54
        place(slot.row, list_x, card_y, list_w, card_h)
        set_text(slot.row, "")
        set_tooltip(slot.row, T("tip_expand"))
        set_visible(slot.row, true)
        if slot.row_id ~= "" then
          panel_clicks[slot.row_id] = { type = "toggle_expand", legion_id = legion.id }
        end

        place(slot.arrow, list_x + 10, card_y + 15, 20, 24)
        set_text(slot.arrow, arrow)
        set_visible(slot.arrow, true)

        place(slot.banner, list_x + 32, card_y + 10, 34, 34)
        set_image(slot.banner, ICON_BANNER)
        set_visible(slot.banner, true)

        local info_x = list_x + 76
        local legion_name = tostring(legion.name or "")
        local leader_stance = legion.leader_stance
        if (type(leader_stance) ~= "string" or leader_stance == "")
          and type(legion.leader) == "table" then
          leader_stance = legion.leader.stance
        end
        local title_text = legion_name .. "[" .. stance_text(leader_stance) .. "]"
        local name_w = math.max(36, estimate_text_px(title_text, 14) + 10)
        place(slot.title, info_x, card_y + 6, name_w, 22)
        set_text(slot.title, title_text)
        set_visible(slot.title, true)

        place(slot.status, info_x + 140, card_y + 7, 200, 20)
        local legion_directive = legion.directive
        local legion_mode = type(legion_directive) == "table" and legion_directive.mode or "none"
        local status_cmd = directive_text(legion_directive)
        if legion_mode == "none" and (tonumber(legion.force_count) or 0) >= 2 then
          status_cmd = T("dir_follow")
        end
        set_text(slot.status, status_cmd)
        set_visible(slot.status, true)

        place(slot.ic_army, info_x, card_y + 31, 16, 16)
        set_image(slot.ic_army, ICON_ARMY)
        set_visible(slot.ic_army, true)
        place(slot.lbl_army, info_x + 20, card_y + 30, 92, 20)
        set_text(slot.lbl_army, T("lbl_forces", fmt_int(legion.force_count)))
        set_visible(slot.lbl_army, true)

        place(slot.ic_units, info_x + 120, card_y + 31, 16, 16)
        set_image(slot.ic_units, ICON_FORCES)
        set_visible(slot.ic_units, true)
        place(slot.lbl_units, info_x + 140, card_y + 30, 92, 20)
        set_text(slot.lbl_units, T("lbl_units", fmt_int(legion.total_unit_count)))
        set_visible(slot.lbl_units, true)

        place(slot.ic_upkeep, info_x + 240, card_y + 31, 16, 16)
        set_image(slot.ic_upkeep, ICON_INCOME)
        set_visible(slot.ic_upkeep, true)
        place(slot.lbl_upkeep, info_x + 260, card_y + 30, 100, 20)
        set_text(slot.lbl_upkeep, tostring(fmt_int(legion.total_upkeep)))
        set_visible(slot.lbl_upkeep, true)

        layout_buttons(slot, specs, content_right, card_y + 13, 28, panel_clicks)
      else
        log("legion slot invalid! idx=" .. tostring(leg_i) .. " row_valid=" .. tostring(slot ~= nil and valid(slot.row)))
      end
    elseif it.kind == "member" then
      mem_i = mem_i + 1
      local legion = it.legion
      local force = it.force
      local is_leader = it.is_leader == true
      local slot = ensure_row_slot(widgets.member_rows, "member", TPL_SUBROW, 4, mem_i)
      if slot ~= nil and valid(slot.row) then
        render_member_card(slot, force, list_x + 22, y + 2, list_w - 22, 112, is_leader, legion)
      end
    elseif it.kind == "unassigned" then
      una_i = una_i + 1
      local force = it.force
      local slot = ensure_row_slot(widgets.unassigned_rows, "unassigned", TPL_ROW, 4, una_i)
      if slot ~= nil and valid(slot.row) then
        local specs = {
          {
            w = 108,
            text = T("btn_join"),
            tip = T("tip_join"),
            action = {
              type = "open_join",
              mf_cqi = force.mf_cqi,
              force_name = force.leader_name,
              button_id = slot.button_ids[1],
            },
          },
          {
            w = 32,
            text = "",
            icon = ICON_LOCATE,
            tip = T("tip_locate"),
            action = { type = "locate", force = force },
          },
        }
        render_force_card(slot, force, list_x, y + 2, list_w, 78, false, specs, true)
      else
        log("unassigned slot invalid! idx=" .. tostring(una_i) .. " row_valid=" .. tostring(slot ~= nil and valid(slot.row)))
      end
    end
    end, function(e)
      if type(debug) == "table" and type(debug.traceback) == "function" then
        return debug.traceback(tostring(e), 2)
      end
      return tostring(e)
    end)
    if not ok_item then
      log("render item[" .. tostring(ii) .. "] kind=" .. tostring(it.kind) .. " ERROR: " .. tostring(err_item))
    end
    y = y + it.height
  end

  -- 底栏：分页 + 状态提示
  local bottom_y = panel_y + panel_h - 42
  local prev_x = panel_x + 14
  place(widgets.prev_btn, prev_x, bottom_y + 4, 32, 28)
  set_text(widgets.prev_btn, T("prev_btn"))
  set_tooltip(widgets.prev_btn, T("tip_prev"))
  set_btn_disabled(widgets.prev_btn, current_page <= 1)
  set_visible(widgets.prev_btn, true)

  place(widgets.page_label, prev_x + 38, bottom_y + 4, 84, 28)
  set_text(widgets.page_label, string.format(T("page_fmt"), current_page, total_page_count))
  set_visible(widgets.page_label, true)

  local next_x = prev_x + 38 + 84 + 6
  place(widgets.next_btn, next_x, bottom_y + 4, 32, 28)
  set_text(widgets.next_btn, T("next_btn"))
  set_tooltip(widgets.next_btn, T("tip_next"))
  set_btn_disabled(widgets.next_btn, current_page >= total_page_count)
  set_visible(widgets.next_btn, true)

  local status_x = next_x + 32 + 12
  local status_w = panel_x + panel_w - 14 - status_x
  place(widgets.status_label, status_x, bottom_y + 4, status_w, 28)
  set_text(widgets.status_label, status_text or "")
  set_visible(widgets.status_label, true)
end

-- ---------------- 菜单渲染 ----------------

local function menu_page_count()
  local items = (menu_state ~= nil and type(menu_state.items) == "table") and menu_state.items or {}
  local n = #items
  if n < 1 then
    n = 1
  end
  local pages = math.ceil(n / MENU_PAGE_SIZE)
  if pages < 1 then
    pages = 1
  end
  return pages
end

render_menu = function()
  if menu_state == nil then
    if valid(menu_panel) then
      set_visible(menu_panel, false)
    end
    menu_clicks = {}
    return
  end
  if menu_widgets == nil then
    return
  end
  local rx, ry, rw, rh = get_root_geometry()
  local items = type(menu_state.items) == "table" and menu_state.items or {}
  local total_items = #items
  if total_items < 1 then
    total_items = 1
  end
  local pages = menu_page_count()
  if menu_state.page == nil then
    menu_state.page = 1
  end
  if menu_state.page < 1 then
    menu_state.page = 1
  end
  if menu_state.page > pages then
    menu_state.page = pages
  end
  local page = menu_state.page
  local first = (page - 1) * MENU_PAGE_SIZE + 1
  local last = page * MENU_PAGE_SIZE
  if last > total_items then
    last = total_items
  end
  local shown_count = last - first + 1
  if shown_count < 0 then
    shown_count = 0
  end
  local menu_w = tonumber(menu_state.width) or 244
  local header_h = 34
  local item_h = 28
  local item_gap = 3
  local pager_h = pages > 1 and (item_h + item_gap) or 0
  local menu_h = header_h + shown_count * (item_h + item_gap) + pager_h + 8
  local anchor = button_rects[menu_state.anchor_id]
  local mx, my
  if type(anchor) == "table" then
    if menu_state.align_right then
      mx = anchor.x + anchor.w - menu_w
    else
      mx = anchor.x
    end
    if menu_state.up then
      my = anchor.y - menu_h - 4
      if my < ry + 8 then
        my = anchor.y + anchor.h + 4
      end
    else
      my = anchor.y + anchor.h + 4
      if my + menu_h > ry + rh - 8 then
        my = anchor.y - menu_h - 4
      end
    end
  else
    mx = rx + math.floor((rw - menu_w) / 2)
    my = ry + 120
  end
  if mx + menu_w > rx + rw - 8 then
    mx = rx + rw - 8 - menu_w
  end
  if mx < rx + 8 then
    mx = rx + 8
  end
  if my + menu_h > ry + rh - 8 then
    my = ry + rh - 8 - menu_h
  end
  if my < ry + 8 then
    my = ry + 8
  end
  place(menu_panel, mx, my, menu_w, menu_h)
  set_visible(menu_panel, true)

  place(menu_widgets.title, mx + 10, my + 4, menu_w - 10 - 34, 26)
  set_text(menu_widgets.title, menu_state.title or "")
  set_visible(menu_widgets.title, true)
  place(menu_widgets.close_btn, mx + menu_w - 30, my + 5, 22, 22)
  set_text(menu_widgets.close_btn, T("menu_close"))
  set_tooltip(menu_widgets.close_btn, T("close_tip"))
  set_btn_disabled(menu_widgets.close_btn, false)
  set_visible(menu_widgets.close_btn, true)

  menu_clicks = {}
  local slot = 0
  for i = first, last do
    local it = items[i]
    if it ~= nil then
      slot = slot + 1
      local item = ensure_menu_item(slot)
      if item ~= nil and valid(item.comp) then
        local iy = my + header_h + (slot - 1) * (item_h + item_gap)
        local has_del = type(it.on_delete) == "function"
        local del_w = 46
        local main_w = has_del and (menu_w - 16 - del_w - 4) or (menu_w - 16)
        place(item.comp, mx + 8, iy, main_w, item_h)
        set_text(item.comp, it.text or "")
        set_tooltip(item.comp, it.tip or it.text or "")
        local disabled = it.disabled == true
        set_btn_disabled(item.comp, disabled)
        set_visible(item.comp, true)
        if not disabled and type(it.on_click) == "function" then
          menu_clicks[item.id] = { enabled = true, on_click = it.on_click }
        end
        if has_del then
          local del_comp, del_id = ensure_menu_delete(slot)
          if del_comp ~= nil and valid(del_comp) then
            place(del_comp, mx + 8 + main_w + 4, iy, del_w, item_h)
            set_text(del_comp, T("btn_delete"))
            set_tooltip(del_comp, it.delete_tip or T("tip_template_delete"))
            set_btn_disabled(del_comp, false)
            set_visible(del_comp, true)
            if del_id ~= nil then
              menu_clicks[del_id] = { enabled = true, on_click = it.on_delete }
            end
          end
        elseif item.del_comp ~= nil then
          set_visible(item.del_comp, false)
        end
      end
    end
  end
  if menu_widgets.count > 0 then
    for i = slot + 1, menu_widgets.count do
      local item = menu_widgets.items[i]
      if item ~= nil then
        set_visible(item.comp, false)
        if item.del_comp ~= nil then
          set_visible(item.del_comp, false)
        end
      end
    end
  end

  if pages > 1 then
    local py = my + header_h + shown_count * (item_h + item_gap)
    place(menu_widgets.prev_btn, mx + 8, py, 30, item_h)
    set_text(menu_widgets.prev_btn, T("menu_prev"))
    set_tooltip(menu_widgets.prev_btn, T("tip_menu_prev"))
    set_btn_disabled(menu_widgets.prev_btn, page <= 1)
    set_visible(menu_widgets.prev_btn, true)
    local page_w = 80
    place(menu_widgets.page_label, mx + math.floor((menu_w - page_w) / 2), py + 2, page_w, 24)
    set_text(menu_widgets.page_label, string.format(T("menu_page_fmt"), page, pages))
    set_visible(menu_widgets.page_label, true)
    place(menu_widgets.next_btn, mx + menu_w - 8 - 30, py, 30, item_h)
    set_text(menu_widgets.next_btn, T("menu_next"))
    set_tooltip(menu_widgets.next_btn, T("tip_menu_next"))
    set_btn_disabled(menu_widgets.next_btn, page >= pages)
    set_visible(menu_widgets.next_btn, true)
  else
    set_visible(menu_widgets.prev_btn, false)
    set_visible(menu_widgets.next_btn, false)
    set_visible(menu_widgets.page_label, false)
  end
end

-- ---------------- 输入弹窗渲染 ----------------

render_dialog = function()
  if dialog_state == nil then
    if valid(dialog_panel) then
      set_visible(dialog_panel, false)
    end
    return
  end
  if dialog_widgets == nil then
    return
  end
  local rx, ry, rw, rh = get_root_geometry()
  local dw, dh = 420, 148
  local dx = rx + math.floor((rw - dw) / 2)
  local dy = ry + math.floor((rh - dh) / 2) - 30
  if dx < rx + 12 then
    dx = rx + 12
  end
  if dy < ry + 12 then
    dy = ry + 12
  end
  place(dialog_panel, dx, dy, dw, dh)
  set_visible(dialog_panel, true)

  place(dialog_widgets.title, dx + 16, dy + 8, dw - 32, 28)
  set_text(dialog_widgets.title, dialog_state.title or "")
  set_visible(dialog_widgets.title, true)

  place(dialog_widgets.input, dx + 16, dy + 44, dw - 32, 32)
  if dialog_state.needs_init then
    set_input_text(dialog_widgets.input, dialog_state.initial_text or "")
    dialog_state.needs_init = false
  end
  pcall(function()
    dialog_widgets.input:SetInteractive(true)
  end)
  set_visible(dialog_widgets.input, true)

  local bw, bh = 96, 30
  local by = dy + dh - 12 - bh
  local cancel_x = dx + dw - 16 - bw
  local ok_x = cancel_x - 8 - bw
  place(dialog_widgets.ok, ok_x, by, bw, bh)
  set_text(dialog_widgets.ok, T("input_ok"))
  set_tooltip(dialog_widgets.ok, T("input_ok"))
  set_btn_disabled(dialog_widgets.ok, false)
  set_visible(dialog_widgets.ok, true)
  place(dialog_widgets.cancel, cancel_x, by, bw, bh)
  set_text(dialog_widgets.cancel, T("input_cancel"))
  set_tooltip(dialog_widgets.cancel, T("input_cancel"))
  set_btn_disabled(dialog_widgets.cancel, false)
  set_visible(dialog_widgets.cancel, true)
end

-- ---------------- 统一刷新调度 ----------------

local mount_retry_count = 0
local mount_retry_scheduled = false

local function schedule_mount_retry()
  if mount_retry_scheduled or mount_retry_count >= 60 then
    return
  end
  local cm = env.cm
  if cm == nil or type(cm.real_callback) ~= "function" then
    return
  end
  mount_retry_scheduled = true
  mount_retry_count = mount_retry_count + 1
  local ok = pcall(function()
    cm:real_callback(function()
      mount_retry_scheduled = false
      request_ui_refresh()
    end, 500)
  end)
  if not ok then
    mount_retry_scheduled = false
  end
end

apply_ui = function()
  local h = get_hud()
  local hud_visible = false
  if valid(h) then
    local ok_v, v = pcall(function()
      return h:VisibleFromRoot()
    end)
    if ok_v then
      hud_visible = v == true
    else
      hud_visible = true
    end
    -- 轮盘入口按钮随 UI 创建而挂载（面板关闭时也需存在）
    ensure_entry()
    if valid(entry) then
      mount_retry_count = 0
    else
      schedule_mount_retry()
    end
  end

  if panel_open and valid(h) and hud_visible then
    if not valid(panel) then
      create_panel(h)
    end
    if valid(panel) then
      local ok, err = xpcall(render_panel, function(e)
        if type(debug) == "table" and type(debug.traceback) == "function" then
          return debug.traceback(tostring(e), 2)
        end
        return tostring(e)
      end)
      if not ok then
        log("render panel failed: " .. tostring(err))
      end
      set_visible(panel, true)
    end
  else
    if valid(panel) then
      set_visible(panel, false)
    end
    panel_clicks = {}
  end
  sync_entry_state()

  if menu_state ~= nil and panel_open and hud_visible and valid(h) then
    if not valid(menu_panel) then
      create_menu(h)
    end
    local ok, err = pcall(render_menu)
    if not ok then
      log("render menu failed: " .. tostring(err))
    end
  else
    if valid(menu_panel) then
      set_visible(menu_panel, false)
    end
    menu_clicks = {}
  end

  if dialog_state ~= nil and hud_visible and valid(h) then
    if not valid(dialog_panel) then
      create_dialog(h)
    end
    local ok, err = pcall(render_dialog)
    if not ok then
      log("render dialog failed: " .. tostring(err))
    end
  else
    if valid(dialog_panel) then
      set_visible(dialog_panel, false)
    end
  end
end

request_ui_refresh = function()
  if render_scheduled then
    return
  end
  render_scheduled = true
  defer(function()
    render_scheduled = false
    local ok, err = pcall(apply_ui)
    if not ok then
      log("UI refresh failed: " .. tostring(err))
    end
  end)
end

-- ---------------- 业务动作 ----------------

local function close_panel()
  panel_open = false
  menu_state = nil
  menu_clicks = {}
  dialog_state = nil
  request_ui_refresh()
end

local function toggle_panel()
  if panel_open then
    close_panel()
    return
  end
  -- 打开面板时优先 reconcile 刷新快照，确保本回合内兵力/行动力/行省等变化立即生效
  local got_snapshot = false
  if state_ref ~= nil and type(state_ref.reconcile) == "function" then
    local ok, changed, snap = pcall(state_ref.reconcile)
    if ok and type(snap) == "table" then
      snapshot = snap
      got_snapshot = true
    end
  end
  if not got_snapshot and state_ref ~= nil and type(state_ref.get_last_snapshot) == "function" then
    local ok, snap = pcall(state_ref.get_last_snapshot)
    if ok and type(snap) == "table" then
      snapshot = snap
    end
  end
  panel_open = true
  request_ui_refresh()
end

local function do_refresh()
  if state_ref ~= nil and type(state_ref.invalidate_force_cache) == "function" then
    pcall(state_ref.invalidate_force_cache)
  end
  if state_ref ~= nil and type(state_ref.reconcile) == "function" then
    local ok, changed, snap = pcall(state_ref.reconcile)
    if ok and type(snap) == "table" then
      snapshot = snap
    end
  end
  status_text = T("status_refreshed")
end

local function locate_force(force)
  if type(force) ~= "table" then
    return
  end
  local cm = env.cm
  if cm == nil then
    return
  end
  local d, b, h = 12, 0, 10
  if type(cm.get_camera_position) == "function" then
    local ok, packed = pcall(function()
      local out = { cm:get_camera_position() }
      return out
    end)
    if ok and type(packed) == "table" then
      -- 与 T0 实证一致：local _, _, d, b, h = cm:get_camera_position()
      if type(packed[3]) == "number" and type(packed[4]) == "number" and type(packed[5]) == "number" then
        d, b, h = packed[3], packed[4], packed[5]
      end
    end
  end
  local x = tonumber(force.display_x) or tonumber(force.pos_x) or 0
  local y = tonumber(force.display_y) or tonumber(force.pos_y) or 0
  if type(cm.scroll_camera_from_current) == "function" then
    pcall(function()
      cm:scroll_camera_from_current(false, 0.5, { x, y, d, b, h })
    end)
  end
  status_text = T("status_located")
end

close_menu = function()
  menu_state = nil
  menu_clicks = {}
end

local function open_menu(trigger_id, anchor_id, title, items, width, opts)
  if menu_state ~= nil and menu_state.trigger_id == trigger_id then
    close_menu()
    request_ui_refresh()
    return
  end
  opts = type(opts) == "table" and opts or {}
  menu_state = {
    trigger_id = trigger_id,
    anchor_id = anchor_id,
    title = title,
    items = items or {},
    page = 1,
    width = width,
    up = opts.up == true,
    align_right = opts.align_right == true,
  }
  request_ui_refresh()
end

-- ---------------- 军队模板辅助 ----------------

local function get_member_army(mf_cqi, char_cqi)
  if templates_ref == nil or type(templates_ref.get_army_info) ~= "function" then
    return nil
  end
  local ok, army = pcall(templates_ref.get_army_info, char_cqi, mf_cqi)
  if ok and type(army) == "table" then
    return army
  end
  return nil
end

local function default_template_name(army, zh)
  local list = {}
  if state_ref ~= nil and type(state_ref.list_templates) == "function" then
    local ok, res = pcall(state_ref.list_templates, army.culture)
    if ok and type(res) == "table" then
      list = res
    end
  end
  if templates_ref ~= nil and type(templates_ref.next_default_name) == "function" then
    local ok, name = pcall(templates_ref.next_default_name, army.culture, army.lord_name, list, zh)
    if ok and type(name) == "string" and name ~= "" then
      return name
    end
  end
  return zh and "军队模板 #1" or "Army Template #1"
end

local function open_save_template_dialog(mf_cqi, char_cqi)
  close_menu()
  local army = get_member_army(mf_cqi, char_cqi)
  if army == nil then
    status_text = T("menu_invalid_army")
    request_ui_refresh()
    return
  end
  dialog_state = {
    mode = "save_template",
    mf_cqi = tonumber(mf_cqi) or 0,
    char_cqi = tonumber(char_cqi) or 0,
    title = T("dialog_save_template_title"),
    initial_text = default_template_name(army, is_zh),
    needs_init = true,
  }
  request_ui_refresh()
end

local function open_dialog(mode, legion_id, initial_name)
  close_menu()
  local title_key = "dialog_create_title"
  if mode == "rename" then
    title_key = "dialog_rename_title"
  end
  dialog_state = {
    mode = mode,
    legion_id = legion_id,
    title = T(title_key),
    initial_text = (mode == "rename" and tostring(initial_name or "") or ""),
    needs_init = true,
  }
end

local function confirm_dialog()
  if dialog_state == nil then
    return
  end
  local text = ""
  if dialog_widgets ~= nil and valid(dialog_widgets.input) then
    text = get_input_text(dialog_widgets.input)
  end
  if type(text) ~= "string" then
    text = ""
  end
  local mode = dialog_state.mode
  if mode == "create" then
    local id = nil
    if state_ref ~= nil and type(state_ref.create_legion) == "function" then
      local ok, created = pcall(state_ref.create_legion, text, nil)
      if ok then
        id = created
      end
    end
    if id ~= nil and state_ref ~= nil then
      local legion = state_ref.get_legion ~= nil and state_ref.get_legion(id) or nil
      local display_name = text
      if type(legion) == "table" and type(legion.name) == "string" then
        display_name = legion.name
      end
      status_text = T("status_created", tostring(display_name))
      expanded_legions[id] = true
    end
    dialog_state = nil
  elseif mode == "rename" then
    if text == "" then
      status_text = T("status_name_empty")
      return
    end
    if state_ref ~= nil and type(state_ref.rename_legion) == "function" then
      local ok, renamed = pcall(state_ref.rename_legion, dialog_state.legion_id, text)
      if ok and renamed then
        status_text = T("status_renamed", text)
        dialog_state = nil
      end
    else
      dialog_state = nil
    end
  elseif mode == "save_template" then
    if text == "" then
      status_text = T("status_template_name_empty")
      return
    end
    local army = get_member_army(dialog_state.mf_cqi, dialog_state.char_cqi)
    if army == nil then
      status_text = T("menu_invalid_army")
      dialog_state = nil
      return
    end
    local comp = nil
    if templates_ref ~= nil and type(templates_ref.read_army_composition) == "function" then
      local ok, res = pcall(templates_ref.read_army_composition, army.mf)
      if ok and type(res) == "table" then
        comp = res
      end
    end
    if comp == nil or (tonumber(comp.total) or 0) <= 0 then
      status_text = T("status_template_no_units")
      dialog_state = nil
      return
    end
    local saved = nil
    if state_ref ~= nil and type(state_ref.save_template) == "function" then
      local ok, res = pcall(state_ref.save_template, army.culture, text, comp.ordered)
      if ok and type(res) == "table" then
        saved = res
      end
    end
    if saved ~= nil then
      status_text = T("status_template_saved", tostring(saved.name or text), tonumber(saved.total) or 0)
    else
      status_text = T("status_template_save_failed")
    end
    dialog_state = nil
  end
end

local function province_name_text(prov)
  local name = type(prov.province_name) == "string" and prov.province_name or ""
  if name == "" and type(prov.province_key) == "string" and prov.province_key ~= "" then
    name = localised("provinces_onscreen_" .. prov.province_key) or prov.province_key
  end
  if name == "" then
    name = "-"
  end
  return name
end

local function target_text(target)
  local prov = type(target.province_name) == "string" and target.province_name or ""
  if prov == "" then
    prov = "-"
  end
  local name = tostring(target.name or "")
  if target.kind == "force" then
    return T("target_force_fmt", name, fmt_int(target.unit_count), prov)
  end
  return T("target_region_fmt", name, prov)
end

local function get_legion_anchor_mf(legion_id)
  if state_ref ~= nil and type(state_ref.get_legion) == "function" then
    local ok, legion = pcall(state_ref.get_legion, legion_id)
    if ok and type(legion) == "table" then
      if legion.leader_mf_cqi ~= nil then
        return legion.leader_mf_cqi
      end
      if type(legion.members) == "table" and legion.members[1] ~= nil then
        return legion.members[1]
      end
    end
  end
  return nil
end

local function build_garrison_menu(legion_id, button_id)
  local items = {}
  local provinces = nil
  local anchor_mf = get_legion_anchor_mf(legion_id)
  if orders_ref ~= nil and type(orders_ref.get_player_provinces) == "function" then
    local ok, result = pcall(orders_ref.get_player_provinces, anchor_mf)
    if ok then
      provinces = result
    end
  end
  if type(provinces) ~= "table" or #provinces == 0 then
    if orders_ref == nil then
      items[1] = { text = T("menu_no_orders"), disabled = true }
    else
      items[1] = { text = T("menu_no_province"), disabled = true }
    end
  else
    for i = 1, #provinces do
      local prov = provinces[i]
      if type(prov) == "table" and type(prov.province_key) == "string" and prov.province_key ~= "" then
        local key = prov.province_key
        local label = province_name_text(prov)
        items[#items + 1] = {
          text = label,
          tip = T("menu_province_tip", fmt_int(prov.region_count)),
          on_click = function()
            local order_ok, msg_key = call_order("order_garrison_legion", legion_id, key)
            finish_order(order_ok, msg_key, T("status_garrison_order", label))
          end,
        }
      end
    end
    if #items == 0 then
      items[1] = { text = T("menu_no_province"), disabled = true }
    end
  end
  open_menu(button_id .. "_garrison", button_id, T("menu_select_province"), items, 380)
end

local function build_enemy_force_menu(order_name, id_arg, anchor_mf, button_id, success_key)
  local items = {}
  local targets = nil
  if orders_ref ~= nil and type(orders_ref.get_nearby_enemy_forces) == "function" then
    local ok, result = pcall(orders_ref.get_nearby_enemy_forces, anchor_mf)
    if ok then
      targets = result
    end
  end
  if type(targets) ~= "table" or #targets == 0 then
    if orders_ref == nil then
      items[1] = { text = T("menu_no_orders"), disabled = true }
    else
      items[1] = { text = T("menu_no_target"), disabled = true }
    end
  else
    for i = 1, #targets do
      local target = targets[i]
      if type(target) == "table" and target.id ~= nil then
        local label = target_text(target)
        local target_id = target.id
        items[#items + 1] = {
          text = label,
          tip = label,
          on_click = function()
            local order_ok, msg_key = call_order(order_name, id_arg, { kind = "force", id = target_id })
            finish_order(order_ok, msg_key, T(success_key, label))
          end,
        }
      end
    end
    if #items == 0 then
      items[1] = { text = T("menu_no_target"), disabled = true }
    end
  end
  open_menu(button_id .. "_enemy_force", button_id, T("menu_select_enemy_force"), items, 380)
end

local function build_conquer_province_menu(order_name, id_arg, anchor_mf, button_id)
  local items = {}
  local provinces = nil
  if orders_ref ~= nil and type(orders_ref.get_nearby_enemy_provinces) == "function" then
    local ok, result = pcall(orders_ref.get_nearby_enemy_provinces, anchor_mf)
    if ok then
      provinces = result
    end
  end
  if type(provinces) ~= "table" or #provinces == 0 then
    if orders_ref == nil then
      items[1] = { text = T("menu_no_orders"), disabled = true }
    else
      items[1] = { text = T("menu_no_conquer_province"), disabled = true }
    end
  else
    for i = 1, #provinces do
      local prov = provinces[i]
      if type(prov) == "table" and type(prov.province_key) == "string" and prov.province_key ~= "" then
        local key = prov.province_key
        local pname = province_name_text(prov)
        local label = T("menu_conquer_prov_fmt", pname, fmt_int(prov.enemy_region_count))
        items[#items + 1] = {
          text = label,
          tip = label,
          on_click = function()
            local order_ok, msg_key = call_order(order_name, id_arg, key)
            finish_order(order_ok, msg_key, T("status_conquer_order", pname))
          end,
        }
      end
    end
    if #items == 0 then
      items[1] = { text = T("menu_no_conquer_province"), disabled = true }
    end
  end
  open_menu(button_id .. "_conquer", button_id, T("menu_select_conquer_province"), items, 380)
end

local function build_directive_legion_menu(legion_id, button_id)
  local anchor_mf = get_legion_anchor_mf(legion_id)
  local items = {
    {
      text = T("menu_garrison"),
      tip = T("tip_garrison"),
      on_click = function()
        build_garrison_menu(legion_id, button_id)
      end,
    },
    {
      text = T("menu_attack_enemy"),
      tip = T("tip_rally"),
      on_click = function()
        build_enemy_force_menu("order_attack_legion", legion_id, anchor_mf, button_id, "status_rally_order")
      end,
    },
    {
      text = T("menu_conquer_province"),
      tip = T("tip_conquer_legion"),
      on_click = function()
        build_conquer_province_menu("order_conquer_legion", legion_id, anchor_mf, button_id)
      end,
    },
    {
      text = T("menu_follow_default"),
      tip = T("tip_idle_legion"),
      on_click = function()
        if orders_ref ~= nil and type(orders_ref.order_follow_legion) == "function" then
          local order_ok, msg_key = call_order("order_follow_legion", legion_id)
          finish_order(order_ok, msg_key, T("status_follow"))
        else
          set_idle_legion(legion_id)
        end
      end,
    },
  }
  open_menu(button_id, button_id, T("menu_directive_legion"), items)
end

local function build_join_menu(mf_cqi, force_name, button_id)
  local legions = (type(snapshot) == "table" and type(snapshot.legions) == "table") and snapshot.legions or {}
  local items = {}
  if #legions == 0 then
    items[1] = { text = T("menu_no_legion"), disabled = true }
  else
    for i = 1, #legions do
      local legion = legions[i]
      if type(legion) == "table" then
        local target_id = legion.id
        local target_name = tostring(legion.name or "")
        items[#items + 1] = {
          text = target_name,
          on_click = function()
            if state_ref ~= nil and type(state_ref.add_member) == "function" then
              local ok, added = pcall(state_ref.add_member, target_id, mf_cqi)
              if ok and added then
                expanded_legions[target_id] = true
                status_text = T("status_joined", tostring(force_name or ""), target_name)
              end
            end
          end,
        }
      end
    end
  end
  open_menu(button_id, button_id, T("menu_join_title"), items)
end

local function open_vanilla_recruit_for(char_cqi, native_button_id)
  if char_cqi == nil or char_cqi == 0 then
    return
  end
  native_button_id = native_button_id or "button_recruitment"
  local common = env.common
  if common ~= nil and type(common.call_context_command) == "function" then
    pcall(function()
      common.call_context_command("CcoCampaignCharacter", char_cqi, "Select(false)")
    end)
  end
  local function debug_trace(msg)
    if not debug_enabled() then
      return
    end
    local io_lib = env.io
    if io_lib ~= nil and type(io_lib.open) == "function" then
      pcall(function()
        local f = io_lib.open("legion_manager_debug.log", "a")
        if f ~= nil then
          f:write("[ui][recruit] " .. tostring(msg) .. "\n")
          f:close()
        end
      end)
    end
  end

  local function safe_comp_id(uic)
    local ok, id = pcall(function()
      return uic:Id()
    end)
    if ok and id ~= nil then
      return tostring(id)
    end
    return "?"
  end

  local function wrap_child(uic, addr)
    if env.UIComponent ~= nil then
      local ok, wrapped = pcall(function()
        return env.UIComponent(addr)
      end)
      if ok and wrapped ~= nil then
        return wrapped
      end
    end
    return addr
  end

  local function dump_army_buttons(root)
    if root == nil or env.find_uicomponent == nil then
      return
    end
    debug_trace("dump api UIComponent=" .. type(env.UIComponent) .. " find_uic=" .. type(env.find_uicomponent))
    local candidate_ids = {
      "button_nurgle_mercenaries", "button_recruitment", "mercenary_recruitment_button_container",
      "button_dechala_units", "button_renown", "button_detachments", "button_allied_recruitment",
      "button_blessed_spawn_pool", "button_imperial_supplies_pool", "button_contained_army_panel",
      "button_navy_panel", "button_army_panel", "button_setrapy", "button_raise_dead",
      "button_mercenaries", "button_great_maw", "button_deploy_camp", "button_summon_disciple_army",
      "button_flesh_lab_pool", "button_monster_pen_pool", "button_warbands_upgrade",
      "button_meat_transfer", "button_unit_banners", "button_purchase_unit_upgrades",
      "button_motherland", "button_twitch_unit_raffle", "button_devastation",
      "button_temple_of_ulric_army_rituals",
    }
    for i = 1, #candidate_ids do
      local id = candidate_ids[i]
      local ok_find, comp = pcall(function()
        return env.find_uicomponent(root, "hud_center_docker", "hud_center", id)
      end)
      if ok_find and comp ~= nil then
        local vis_tree = read_method(comp, "Visible", false, true) == true
        local vis_raw = read_method(comp, "Visible", nil)
        local st = read_method(comp, "CurrentState", "")
        if vis_tree or tostring(id):match("renown") or tostring(id):match("mercenar") then
          debug_trace("dump cand id=" .. tostring(id) .. " visible=" .. tostring(vis_tree)
            .. " raw=" .. tostring(vis_raw) .. " state=" .. tostring(st))
        end
      end
    end
    local group = nil
    local group_paths = {
      { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army" },
      { "hud_center", "small_bar", "button_group_army" },
      { "button_group_army" },
    }
    for pi = 1, #group_paths do
      local ok, found = pcall(function()
        return env.find_uicomponent(root, unpack_fn(group_paths[pi]))
      end)
      if ok and found ~= nil then
        group = found
        break
      end
    end
    if group ~= nil then
      local count = tonumber(read_method(group, "ChildCount", 0)) or 0
      debug_trace("dump group=found id=" .. safe_comp_id(group)
        .. " visible=" .. tostring(read_method(group, "Visible", false, true))
        .. " children=" .. tostring(count))
      for i = 0, count - 1 do
        local ok_f, addr = pcall(function()
          return group:Find(i)
        end)
        if ok_f and addr ~= nil then
          local child = wrap_child(group, addr)
          debug_trace("dump child[" .. tostring(i) .. "] addr_type=" .. type(addr)
            .. " comp_type=" .. type(child) .. " id=" .. safe_comp_id(child)
            .. " visible=" .. tostring(read_method(child, "Visible", false, true))
            .. " raw=" .. tostring(read_method(child, "Visible", nil))
            .. " state=" .. tostring(read_method(child, "CurrentState", "")))
        end
      end
    else
      debug_trace("dump group=not_found")
    end
    -- 兜底递归扫描 hud_campaign 下名字含 renown / mercenary 的组件，定位真正可见实例
    local ok_hud, hud = pcall(function()
      return env.find_uicomponent(root, "hud_campaign")
    end)
    if not ok_hud or hud == nil then
      return
    end
    local visited = 0
    local function walk(uic, depth)
      if uic == nil or depth > 8 or visited > 4000 then
        return
      end
      visited = visited + 1
      local cid = safe_comp_id(uic)
      local low = cid:lower()
      if low:match("renown") or low:match("mercenary") then
        debug_trace("dump tree id=" .. cid .. " depth=" .. tostring(depth)
          .. " visible=" .. tostring(read_method(uic, "Visible", false, true))
          .. " raw=" .. tostring(read_method(uic, "Visible", nil))
          .. " state=" .. tostring(read_method(uic, "CurrentState", "")))
      end
      local ok_c, cc = pcall(function()
        return uic:ChildCount()
      end)
      cc = ok_c and tonumber(cc) or 0
      for i = 0, cc - 1 do
        local ok_ch, addr = pcall(function()
          return uic:Find(i)
        end)
        if ok_ch and addr ~= nil then
          walk(wrap_child(uic, addr), depth + 1)
        end
      end
    end
    walk(hud, 0)
  end

  local max_attempts = 10
  local poll_interval = 0.15

  local function schedule_try(fn, delay)
    local cm = env.cm
    if cm ~= nil and type(cm.callback) == "function" then
      local ok = pcall(function()
        cm:callback(fn, delay)
      end)
      if ok then
        return
      end
    end
    defer(fn)
  end

  local function read_selected_cqi()
    local cuim = env.cuim
    if cuim == nil or type(cuim.get_char_selected_cqi) ~= "function" then
      return nil, false
    end
    local ok, val = pcall(function()
      return cuim:get_char_selected_cqi()
    end)
    if ok then
      return val, true
    end
    return nil, false
  end

  -- 原版按钮入口：从 ui_root 查找并优先返回 Visible(true) 的实例。
  -- 精英招募实际可见按钮是 button_group_army → mercenary_recruitment_button_container
  -- 下动态生成的 button_mercenary_recruit_renown，旧 button_renown 保留为回退。
  local function find_native_button(root)
    if root == nil or env.find_uicomponent == nil then
      return nil, 0, nil
    end
    local candidate_ids = { native_button_id }
    if native_button_id == "button_renown" then
      candidate_ids = { "button_mercenary_recruit_renown", "button_renown" }
    end
    local paths = {
      { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army", "mercenary_recruitment_button_container", "%ID%" },
      { "hud_center_docker", "hud_center", "mercenary_recruitment_button_container", "%ID%" },
      { "hud_center_docker", "hud_center", "%ID%" },
      { "hud_campaign", "hud_center", "button_group_army", "%ID%" },
      { "hud_campaign", "hud_center_docker", "hud_center", "small_bar", "button_subpanel_parent", "button_subpanel", "button_group_army", "%ID%" },
      { "%ID%" },
    }
    local fallback_btn, fallback_path, fallback_id = nil, 0, nil
    for ci = 1, #candidate_ids do
      local target_id = candidate_ids[ci]
      for pi = 1, #paths do
        local template = paths[pi]
        local path = {}
        for i = 1, #template do
          path[i] = template[i] == "%ID%" and target_id or template[i]
        end
        local ok_find, found = pcall(function()
          return env.find_uicomponent(root, unpack_fn(path))
        end)
        if ok_find and found ~= nil then
          if read_method(found, "Visible", false, true) == true then
            return found, pi, target_id
          end
          if fallback_btn == nil then
            fallback_btn, fallback_path, fallback_id = found, pi, target_id
          end
        end
      end
    end
    return fallback_btn, fallback_path, fallback_id
  end

  local attempt = 0
  local dumped = false
  local function try_click()
    attempt = attempt + 1
    local core = env.core
    local root = core ~= nil and type(core.get_ui_root) == "function" and core:get_ui_root() or nil
    local btn, path_idx, resolved_id = find_native_button(root)
    local visible = false
    if btn ~= nil then
      visible = read_method(btn, "Visible", false, true) == true
    end
    local state = btn ~= nil and read_method(btn, "CurrentState", "") or ""
    local selected, has_sel_api = read_selected_cqi()
    local sel_match = true
    if has_sel_api then
      sel_match = selected == char_cqi
    end
    local info = "char=" .. tostring(char_cqi) .. " button=" .. tostring(native_button_id)
      .. " resolved=" .. tostring(resolved_id)
      .. " attempt=" .. tostring(attempt) .. "/" .. tostring(max_attempts)
      .. " path=" .. tostring(path_idx)
      .. " selected=" .. tostring(selected)
      .. " found=" .. tostring(btn ~= nil) .. " visible=" .. tostring(visible)
      .. " state=" .. tostring(state)
    if not dumped and native_button_id == "button_renown" and (btn == nil or not visible) then
      dumped = true
      debug_trace("dump start found=" .. tostring(btn ~= nil)
        .. " id=" .. tostring(btn ~= nil and safe_comp_id(btn) or "-")
        .. " visible=" .. tostring(visible)
        .. " raw=" .. tostring(btn ~= nil and read_method(btn, "Visible", nil) or nil))
      dump_army_buttons(root)
    end
    if btn ~= nil and visible and sel_match then
      debug_trace(info .. " click")
      close_panel()
      pcall(function()
        btn:SimulateLClick()
      end)
      return
    end
    if attempt < max_attempts then
      debug_trace(info .. " retry")
      schedule_try(try_click, poll_interval)
      return
    end
    debug_trace(info .. " failed")
    if native_button_id == "button_renown" then
      status_text = T("status_no_elite_available")
    else
      status_text = T("status_recruit_unavailable")
    end
    request_ui_refresh()
  end

  schedule_try(try_click, 0.1)
end

-- 成员卡片「更多操作」下拉列：后续扩展按钮直接往 items 追加即可
local function build_template_recruit_menu(button_id, mf_cqi, char_cqi)
  local items = {}
  local army = get_member_army(mf_cqi, char_cqi)
  if army == nil then
    items[1] = { text = T("menu_invalid_army"), disabled = true }
  else
    local list = {}
    if state_ref ~= nil and type(state_ref.list_templates) == "function" then
      local ok, res = pcall(state_ref.list_templates, army.culture)
      if ok and type(res) == "table" then
        list = res
      end
    end
    if #list == 0 then
      items[1] = { text = T("menu_no_templates"), disabled = true }
    else
      for i = 1, #list do
        local tpl = list[i]
        local tip = ""
        if templates_ref ~= nil and type(templates_ref.format_composition_summary) == "function" then
          local ok_tip, res_tip = pcall(templates_ref.format_composition_summary, tpl.units, 8, is_zh)
          if ok_tip and type(res_tip) == "string" then
            tip = res_tip
          end
        end
        items[#items + 1] = {
          text = string.format(T("menu_template_item_fmt"), tostring(tpl.name or ""), tonumber(tpl.total) or 0),
          tip = tip ~= "" and tip or nil,
          delete_tip = T("tip_template_delete"),
          on_delete = function()
            local removed = false
            if state_ref ~= nil and type(state_ref.remove_template) == "function" then
              local ok, res = pcall(state_ref.remove_template, tpl.id)
              removed = ok and res == true
            end
            if removed then
              build_template_recruit_menu(button_id, mf_cqi, char_cqi)
            end
          end,
          on_click = function()
            local target_army = get_member_army(mf_cqi, char_cqi)
            if target_army == nil then
              status_text = T("menu_invalid_army")
              return
            end
            close_panel()
            if templates_ref ~= nil and type(templates_ref.apply_template) == "function" then
              local ok_apply, err_apply = pcall(templates_ref.apply_template, {
                army = target_army,
                tpl = tpl,
                char_cqi = tonumber(char_cqi) or 0,
                is_zh = is_zh,
                on_status = function(msg)
                  status_text = tostring(msg or "")
                  if panel_open then
                    request_ui_refresh()
                  end
                end,
              })
              if not ok_apply then
                log("apply_template failed: " .. tostring(err_apply))
                status_text = "Error: " .. tostring(err_apply)
              end
            end
          end,
        }
      end
    end
  end
  open_menu(button_id, button_id, T("menu_template_pick_title"), items, 300, { up = true, align_right = true })
end

local function build_member_more_menu(button_id, char_cqi, mf_cqi)
  local target_cqi = tonumber(char_cqi) or 0
  local target_mf = tonumber(mf_cqi) or 0
  local items = {
    {
      text = T("menu_recruit_units"),
      tip = T("tip_recruit_units"),
      on_click = function()
        open_vanilla_recruit_for(target_cqi, "button_recruitment")
      end,
    },
    {
      text = T("menu_recruit_elite"),
      tip = T("tip_recruit_elite"),
      on_click = function()
        open_vanilla_recruit_for(target_cqi, "button_renown")
      end,
    },
    {
      text = T("menu_save_template"),
      tip = T("tip_save_template"),
      on_click = function()
        open_save_template_dialog(target_mf, target_cqi)
      end,
    },
    {
      text = T("menu_template_recruit"),
      tip = T("tip_template_recruit"),
      on_click = function()
        build_template_recruit_menu(button_id, target_mf, target_cqi)
      end,
    },
  }
  open_menu(button_id, button_id, T("menu_member_more_title"), items, 150, { up = true, align_right = true })
end

local function handle_action(action)
  if type(action) ~= "table" then
    return
  end
  local t = action.type
  if t == "toggle_expand" then
    local id = action.legion_id
    if expanded_legions[id] then
      expanded_legions[id] = nil
    else
      expanded_legions[id] = true
    end
  elseif t == "open_directive_legion" then
    build_directive_legion_menu(action.legion_id, action.button_id)
  elseif t == "open_join" then
    build_join_menu(action.mf_cqi, action.force_name, action.button_id)
  elseif t == "open_member_more" then
    build_member_more_menu(action.button_id, action.char_cqi, action.mf_cqi)
  elseif t == "open_rename" then
    open_dialog("rename", action.legion_id, action.name)
  elseif t == "delete_legion" then
    cancel_legion_orders(action.legion_id)
    if state_ref ~= nil and type(state_ref.delete_legion) == "function" then
      local ok, deleted = pcall(state_ref.delete_legion, action.legion_id)
      if ok and deleted then
        expanded_legions[action.legion_id] = nil
        status_text = T("status_deleted", tostring(action.name or ""))
      end
    end
  elseif t == "locate" then
    locate_force(action.force)
  elseif t == "set_leader" then
    cancel_legion_orders(action.legion_id)
    if state_ref ~= nil and type(state_ref.set_leader) == "function" then
      local ok, done = pcall(state_ref.set_leader, action.legion_id, action.mf_cqi)
      if ok and done then
        status_text = T("status_setleader")
      end
    end
  elseif t == "remove_member" then
    cancel_legion_orders(action.legion_id)
    if state_ref ~= nil and type(state_ref.remove_member) == "function" then
      local ok, done = pcall(state_ref.remove_member, action.legion_id, action.mf_cqi)
      if ok and done then
        status_text = T("status_removed")
      end
    end
  end
end

local function is_menu_trigger_action(action)
  if type(action) ~= "table" then
    return false
  end
  return action.type == "open_directive_legion"
    or action.type == "open_join"
    or action.type == "open_member_more"
end

local function handle_click(id)
  if type(id) ~= "string" or id:sub(1, 10) ~= PREFIX then
    return
  end
  local action = panel_clicks[id]

  -- 浮层菜单：关闭按钮 / 菜单项 / 点击其他控件自动收起
  if menu_state ~= nil then
    if menu_widgets ~= nil and id == menu_widgets.close_id then
      close_menu()
      request_ui_refresh()
      return
    end
    if id == ID_MENU_PREV or id == ID_MENU_NEXT then
      local pages = menu_page_count()
      if id == ID_MENU_PREV and menu_state.page > 1 then
        menu_state.page = menu_state.page - 1
      elseif id == ID_MENU_NEXT and menu_state.page < pages then
        menu_state.page = menu_state.page + 1
      end
      request_ui_refresh()
      return
    end
    local menu_item = menu_clicks[id]
    if menu_item ~= nil then
      if menu_item.enabled ~= false and type(menu_item.on_click) == "function" then
        close_menu()
        local ok, err = pcall(menu_item.on_click)
        if not ok then
          log("menu action failed: " .. tostring(err))
        end
        request_ui_refresh()
      end
      return
    end
    if id ~= ID_ENTRY and not is_menu_trigger_action(action) then
      close_menu()
      request_ui_refresh()
    end
  end

  if id == ID_ENTRY then
    toggle_panel()
    return
  end

  -- 输入子弹窗
  if dialog_state ~= nil then
    if id == ID_DIALOG_OK then
      local ok, err = pcall(confirm_dialog)
      if not ok then
        log("dialog confirm failed: " .. tostring(err))
      end
      request_ui_refresh()
      return
    elseif id == ID_DIALOG_CANCEL then
      dialog_state = nil
      request_ui_refresh()
      return
    elseif id:sub(1, 22) == ID_DIALOG_INPUT or id == ID_DIALOG_PANEL then
      return
    else
      -- 弹窗打开期间屏蔽被遮挡控件点击
      return
    end
  end

  if id == ID_CLOSE_BTN then
    close_panel()
    return
  end
  if id == ID_NEW_BTN then
    open_dialog("create")
    request_ui_refresh()
    return
  end
  if id == ID_REFRESH_BTN then
    do_refresh()
    request_ui_refresh()
    return
  end
  if id == ID_STOP_BTN then
    if orders_ref ~= nil and type(orders_ref.cancel_queue) == "function" then
      pcall(orders_ref.cancel_queue)
    end
    status_text = T("status_stopped")
    request_ui_refresh()
    return
  end
  if id == ID_PREV_BTN then
    if current_page > 1 then
      current_page = current_page - 1
    end
    request_ui_refresh()
    return
  end
  if id == ID_NEXT_BTN then
    if current_page < total_page_count then
      current_page = current_page + 1
    end
    request_ui_refresh()
    return
  end

  if action ~= nil then
    local ok, err = pcall(handle_action, action)
    if not ok then
      log("action failed: " .. tostring(err))
    end
    request_ui_refresh()
    return
  end
end

-- ---------------- 生命周期 ----------------

local function reset_ui_components()
  entry = nil
  group = nil
  hud = nil
  panel = nil
  widgets = nil
  menu_panel = nil
  menu_widgets = nil
  dialog_panel = nil
  dialog_widgets = nil
  menu_state = nil
  dialog_state = nil
  panel_clicks = {}
  menu_clicks = {}
  button_rects = {}
  expanded_legions = {}
  current_page = 1
  total_page_count = 1
  panel_open = false
end

local function bind_click_listener()
  if listener_bound then
    return
  end
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  local ok, err = pcall(function()
    core:add_listener(
      "legion_manager_ui_click",
      "ComponentLClickUp",
      function(context)
        if context == nil then
          return false
        end
        local ok_id, id = pcall(function()
          return context.string
        end)
        return ok_id and type(id) == "string" and id:sub(1, 10) == "legion_mg_"
      end,
      function(context)
        local id = context.string
        defer(function()
          local ok_click, click_err = pcall(handle_click, id)
          if not ok_click then
            log("click failed: " .. tostring(click_err))
          end
        end)
      end,
      true
    )
  end)
  if ok then
    listener_bound = true
  else
    log("add_listener failed: " .. tostring(err))
  end
end

local function is_toggle_hotkey(key_name)
  if type(key_name) ~= "string" then
    return false
  end
  local low = key_name:lower()
  return low == "f" or low == "script_f"
end

local function is_hud_visible()
  local h = get_hud()
  if not valid(h) then
    return false
  end
  local v = read_method(h, "VisibleFromRoot", nil)
  if v == nil then
    v = read_method(h, "Visible", false)
  end
  return v == true
end

local function bind_hotkey_listener()
  if hotkey_bound then
    return
  end
  local core = env.core
  if core == nil or type(core.add_listener) ~= "function" then
    return
  end
  local ok, err = pcall(function()
    core:add_listener(
      "legion_manager_ui_hotkey",
      "ShortcutPressed",
      function(context)
        if context == nil then
          return false
        end
        local ok_key, key_name = pcall(function()
          return context.string
        end)
        return ok_key and is_toggle_hotkey(key_name)
      end,
      function(context)
        if dialog_state ~= nil then
          return
        end
        if not panel_open and not is_hud_visible() then
          return
        end
        defer(function()
          if dialog_state ~= nil then
            return
          end
          if not panel_open and not is_hud_visible() then
            return
          end
          toggle_panel()
        end)
      end,
      true
    )
  end)
  if ok then
    hotkey_bound = true
  else
    log("add hotkey listener failed: " .. tostring(err))
  end
end

local function bind_lifecycle()
  if lifecycle_bound then
    return
  end
  lifecycle_bound = true
  local core = env.core
  if core == nil then
    return
  end
  if type(core.add_ui_created_callback) == "function" then
    pcall(function()
      core:add_ui_created_callback(function()
        request_ui_refresh()
      end)
    end)
  end
  if type(core.add_ui_destroyed_callback) == "function" then
    pcall(function()
      core:add_ui_destroyed_callback(function()
        reset_ui_components()
      end)
    end)
  end
end

-- ---------------- 模块接口 ----------------

function M.set_env(new_env)
  env = new_env or {}
end

function M.init(state_module, orders_module, templates_module)
  state_ref = state_module
  orders_ref = orders_module
  templates_ref = templates_module
  is_zh = detect_zh()
  bind_click_listener()
  bind_hotkey_listener()
  bind_lifecycle()
  request_ui_refresh()
end

function M.on_state_changed(snap)
  if type(snap) == "table" then
    snapshot = snap
  end
  if panel_open then
    request_ui_refresh()
  end
end

-- 指令引擎状态回调：更新状态栏并刷新停止按钮可见性与队列进度展示。
function M.on_orders_status(msg_key)
  if type(msg_key) == "string" and msg_key ~= "" then
    local text = order_message(msg_key)
    if text ~= nil then
      status_text = text
    end
  end
  if panel_open then
    request_ui_refresh()
  end
end

return M
