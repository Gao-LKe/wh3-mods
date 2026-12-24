-- 军团管理 UI 层
-- 职责：右下角轮盘入口按钮、上下分区折叠军团管理面板、全局单一浮层下拉菜单、
-- 中文输入子弹窗、镜头定位；通过唯一聚合点击监听（ComponentLClickUp）驱动。
-- 环境由入口脚本 set_env(env) 注入；严禁使用字符串查找函数，包含判断统一 sub / match。

local M = {}

local DEBUG_LOG = false

local env = {}
local state_ref = nil
local templates_ref = nil
local forces_ref = nil
local native_ops_ref = nil
local legion_ops_ref = nil
local snapshot = { faction_key = "", legions = {}, unassigned = {} }
local snapshot_dirty = false
local RENDER = {}

local function copy_force_view(f)
  return {
    mf_cqi = f.mf_cqi,
    char_cqi = f.char_cqi or 0,
    leader_name = f.leader_name or "",
    portrait_path = f.portrait_path or "",
    unit_count = f.unit_count or 0,
    unit_capacity = f.unit_capacity or 20,
    strength = f.strength or 0,
    upkeep = f.upkeep or 0,
    ap_percent = f.ap_percent or 0,
    hp_percent = f.hp_percent or 0,
    province_key = f.province_key or "",
    province_name = f.province_name or "",
    pos_x = f.pos_x or 0,
    pos_y = f.pos_y or 0,
    display_x = f.display_x or 0,
    display_y = f.display_y or 0,
    stance = f.stance or "",
  }
end

local function effective_directive_for(mf_cqi)
  if state_ref ~= nil and type(state_ref.get_effective_directive) == "function" then
    local ok, d = pcall(state_ref.get_effective_directive, mf_cqi)
    if ok and type(d) == "table" then
      return d
    end
  end
  return { mode = "none" }
end

local function build_view_snapshot()
  local forces_list = {}
  if forces_ref ~= nil and type(forces_ref.get_player_active_forces) == "function" then
    local ok_f, list, set, read_ok = pcall(forces_ref.get_player_active_forces)
    if not ok_f or read_ok == false or type(list) ~= "table" then
      return nil, "forces_read_failed"
    end
    forces_list = list
  end
  local legions = {}
  if state_ref ~= nil and type(state_ref.get_all_legions) == "function" then
    local ok_l, res = pcall(state_ref.get_all_legions)
    if ok_l and type(res) == "table" then
      legions = res
    end
  end

  local force_by_cqi = {}
  local ordered_forces = {}
  for _, f in ipairs(forces_list) do
    if type(f) == "table" and f.mf_cqi ~= nil then
      local view = copy_force_view(f)
      force_by_cqi[view.mf_cqi] = view
      ordered_forces[#ordered_forces + 1] = view
    end
  end

  local assigned = {}
  local snapshot_legions = {}
  for _, lg in ipairs(legions) do
    if type(lg) == "table" and lg.id ~= nil then
      local members_detail = {}
      local total_unit_count = 0
      local total_strength = 0
      local total_upkeep = 0
      local leader_detail = nil
      local members = type(lg.members) == "table" and lg.members or {}
      for _, mf in ipairs(members) do
        local view = force_by_cqi[mf]
        if view ~= nil and not assigned[mf] then
          assigned[mf] = true
          local detail = copy_force_view(view)
          detail.legion_id = lg.id
          detail.effective_directive = effective_directive_for(mf)
          members_detail[#members_detail + 1] = detail
          total_unit_count = total_unit_count + (detail.unit_count or 0)
          total_strength = total_strength + (detail.strength or 0)
          total_upkeep = total_upkeep + (detail.upkeep or 0)
          if mf == lg.leader_mf_cqi then
            leader_detail = detail
          end
        end
      end
      if leader_detail == nil and #members_detail > 0 then
        leader_detail = members_detail[1]
      end
      snapshot_legions[#snapshot_legions + 1] = {
        id = lg.id,
        name = lg.name,
        leader_mf_cqi = lg.leader_mf_cqi,
        leader_name = leader_detail ~= nil and leader_detail.leader_name or "",
        leader_stance = leader_detail ~= nil and (leader_detail.stance or "") or "",
        leader = leader_detail,
        members = members_detail,
        force_count = #members_detail,
        total_unit_count = total_unit_count,
        total_strength = total_strength,
        total_upkeep = total_upkeep,
        directive = type(lg.directive) == "table" and lg.directive or { mode = "none" },
        combat_style = type(lg.combat_style) == "string" and lg.combat_style or "balanced",
      }
    end
  end

  local unassigned = {}
  for _, view in ipairs(ordered_forces) do
    if not assigned[view.mf_cqi] then
      assigned[view.mf_cqi] = true
      local detail = copy_force_view(view)
      detail.legion_id = nil
      detail.effective_directive = effective_directive_for(view.mf_cqi)
      unassigned[#unassigned + 1] = detail
    end
  end

  return {
    faction_key = "",
    legions = snapshot_legions,
    unassigned = unassigned,
  }
end

local function rebuild_snapshot()
  local snap, err = build_view_snapshot()
  if type(snap) == "table" then
    snapshot = snap
    snapshot_dirty = false
    return true
  end
  snapshot_dirty = true
  return false, err
end
-- 兵牌展示配置与缓存（cache: mf_cqi -> { count, char_cqi, unit_sig, pending_sig, cards = { { path, recruiting, turns }... } }）
local UNIT_CARD = {
  cache = {},
  MAX = 20,
  CELL_W = 26,
  CELL_H = 54,
  TURNS_W = 26,
  TURNS_H = 18,
  TURNS_Y_OFF = 18,
  GAP = 3,
  COLS = 10,
  PAD_X = 6,
  PAD_Y = 4,
  TRAY_W = 299,
  TRAY_H = 119,
}

local is_zh = true
local panel_open = false
local expanded_legions = {}
local unassigned_expanded = true
local sort_mode = "none"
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
local button_uics = {}

local render_scheduled = false
local listener_bound = false
local hotkey_bound = false
local lifecycle_bound = false

local PREFIX = "legion_mg_"
local TPL_DIR = "ui/legion_manager/"
local TPL = {
  PANEL = TPL_DIR .. "panel.twui.xml",
  SMOKE_TOP = TPL_DIR .. "smoke_top.twui.xml",
  SMOKE_BOTTOM = TPL_DIR .. "smoke_bottom.twui.xml",
  SCROLL_LIST = TPL_DIR .. "scroll_list.twui.xml",
  ROW_HOST = TPL_DIR .. "row_host.twui.xml",
  HEADER = TPL_DIR .. "header.twui.xml",
  FOOTER = TPL_DIR .. "footer.twui.xml",
  LABEL = TPL_DIR .. "label.twui.xml",
  ROW = TPL_DIR .. "row.twui.xml",
  SUBROW = TPL_DIR .. "subrow.twui.xml",
  SUBROW_COMMANDER = TPL_DIR .. "subrow_commander.twui.xml",
  BUTTON = TPL_DIR .. "button.twui.xml",
  ICON_BUTTON = TPL_DIR .. "icon_button.twui.xml",
  HEADER_ICON_BTN = TPL_DIR .. "header_icon_btn.twui.xml",
  CLOSE_ICON_BTN = TPL_DIR .. "close_icon_btn.twui.xml",
  ACCENT = TPL_DIR .. "accent.twui.xml",
  INPUT = TPL_DIR .. "input.twui.xml",
  ICON = TPL_DIR .. "icon.twui.xml",
  UNIT_CARD = TPL_DIR .. "unit_card.twui.xml",
  UNIT_CARD_TURNS = TPL_DIR .. "unit_card_turns.twui.xml",
  PORTRAIT = TPL_DIR .. "portrait_frame.twui.xml",
  PORTRAIT_GOLD = TPL_DIR .. "portrait_frame_gold.twui.xml",
  PILL_STANCE = TPL_DIR .. "pill_stance.twui.xml",
  PILL_CMD = TPL_DIR .. "pill_cmd.twui.xml",
  PILL_LEADER = TPL_DIR .. "pill_leader.twui.xml",
  BADGE = TPL_DIR .. "badge_label.twui.xml",
  VALUE = TPL_DIR .. "value_label.twui.xml",
  MUTED = TPL_DIR .. "muted_label.twui.xml",
  BAR_BG = TPL_DIR .. "bar_bg.twui.xml",
  BAR_FILL_HP = TPL_DIR .. "bar_fill_hp.twui.xml",
  BAR_FILL_AP = TPL_DIR .. "bar_fill_ap.twui.xml",
  BAR_LABEL = TPL_DIR .. "bar_label.twui.xml",
  VLINE = TPL_DIR .. "vline.twui.xml",
}
local ENTRY_TEMPLATE = "ui/templates/round_hud_button_toggle.twui.xml"
local ENTRY_ICON = "ui/skins/default/legion_manager_wheel.png"

local ICON = {
  BANNER = "ui/skins/default/legion_manager_wheel.png",
  BANNER_LINE = "ui/skins/default/legion_manager_banner_line.png",
  BANNER_BOX = "ui/skins/default/legion_manager_banner_box.png",
  ARMY = "ui/skins/default/icon_army.png",
  FORCES = "ui/skins/default/icon_forces.png",
  INCOME = "ui/skins/default/legion_manager_coin.png",
  MOVESPEED = "ui/skins/default/icon_movespeed.png",
  PROVINCES = "ui/skins/default/legion_manager_pin.png",
  LEADER_STAR = "ui/skins/default/legion_manager_leader_star.png",
  LOCATE = "ui/skins/default/legion_manager_locate.png",
  DROPDOWN = "ui/skins/default/legion_manager_dropdown.png",
  MORE = "ui/skins/default/legion_manager_more.png",
  FORCE_OPS = "ui/skins/default/legion_manager_force_ops.png",
  COMMAND = "ui/skins/default/legion_manager_command.png",
  RENAME = "ui/skins/default/legion_manager_rename.png",
  DELETE = "ui/skins/default/legion_manager_delete.png",
  NEW_LEGION = "ui/skins/default/legion_manager_new_legion.png",
  REFRESH = "ui/skins/default/legion_manager_refresh.png",
  DEBUG = "ui/skins/default/legion_manager_debug.png",
  DEBUG_ON = "ui/skins/default/legion_manager_debug_on.png",
  SORT = "ui/skins/default/legion_manager_sort.png",
  CLOSE = "ui/skins/default/legion_manager_close.png",
  HP = "ui/skins/default/legion_manager_hp.png",
  AP = "ui/skins/default/legion_manager_ap.png",
  SHIELD = "ui/skins/default/legion_manager_shield.png",
  DIAMOND = "ui/skins/default/legion_manager_diamond.png",
  DOT_RED = "ui/skins/default/legion_manager_dot_red.png",
  DOT_GREEN = "ui/skins/default/legion_manager_dot_green.png",
  CHEVRON_DOWN = "ui/skins/default/legion_manager_chevron_down.png",
  CHEVRON_RIGHT = "ui/skins/default/legion_manager_chevron_right.png",
  UNIT_TRAY = "ui/skins/default/legion_manager_unit_tray.png",
  TREE_LINE = "ui/skins/default/legion_manager_tree_line.png",
  BAR_HP_FULL = "ui/skins/default/legion_manager_bar_hp_fill.png",
  BAR_HP_MID = "ui/skins/default/legion_manager_bar_hp_mid.png",
}

local ID_ENTRY = PREFIX .. "entry"
local ID_NEW_BTN = PREFIX .. "new_btn"
local ID_STOP_BTN = PREFIX .. "stop_btn"
local ID_SORT_BTN = PREFIX .. "sort_btn"
local ID_REFRESH_BTN = PREFIX .. "refresh_btn"
local ID_DEBUG_BTN = PREFIX .. "debug_btn"
local ID_CLOSE_BTN = PREFIX .. "close_btn"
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

local ITEM_H_LEGION = 54
local ITEM_H_MEMBER = 132
local ITEM_H_UNASSIGNED = ITEM_H_MEMBER
local ITEM_H_SECTION = 28
local ITEM_H_DIVIDER = 8
local CARD_H_MEMBER = 126
-- 统一军队卡片按钮槽位模板：2 定位，4 更多操作，5 军队管理（1/3 旧动作槽已移入军队管理菜单）
local CARD_ROW_BUTTON_TEMPLATES = {
  [2] = TPL.ICON_BUTTON,
  [4] = TPL.ICON_BUTTON,
  [5] = TPL.ICON_BUTTON,
}

local STR = {
  zh = {
    title = "军团管理",
    entry_tip = "军团管理（点击或按 F2 打开/关闭）",
    new_btn = "+ 新建军团",
    new_tip = "新建军团",
    stop_btn = "停止",
    stop_tip = "停止当前指令队列",
    refresh_btn = "刷新",
    refresh_tip = "从引擎刷新军团与军队数据",
    debug_btn_off = "调试",
    debug_btn_on = "调试✓",
    debug_tip = "调试日志开关（默认关闭；开启后写入 legion_manager_debug.log）",
    sort_tip = "排序（军团内部与散列军队内部）",
    menu_sort_title = "军队排序",
    sort_name = "按名称",
    sort_upkeep = "按维护费（从大到小）",
    sort_units = "按军队数量（从大到小）",
    sort_current_tag = "（当前）",
    status_sorted = "已切换排序：%s",
    close_btn = "×",
    close_tip = "关闭军团管理面板",
    section_legions = "军团列表 (%d)",
    section_unassigned = "散列军队 (%d)",
    section_legions_title = "军团列表",
    section_unassigned_title = "散列军队",
    header_summary = "共 %d 支军队 · 总维护 %s",
    lbl_forces = "%d 支军队",
    lbl_units = "%d 队",
    lbl_units_ratio = "%d/20",
    lbl_units_cap = "%d/%d队",
    lbl_hp = "HP：%d%%",
    lbl_hp_short = "HP",
    lbl_ap_short = "行动力",
    lbl_move = "行动力 %d%%",
    lbl_leader_tag = " [主帅]",
    lbl_leader_badge = "主帅",
    lbl_strength = "战力",
    lbl_upkeep = "维护",
    lbl_upkeep_word = "维护费",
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
    menu_follow_default = "跟随主帅（默认）",
    menu_garrison = "驻守行省...",
    menu_rally = "集结攻击...",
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
    dir_garrison_province = "驻守行省：%s",
    dir_conquer = "攻占",
    dir_conquer_province = "攻占行省：%s",
    dir_attack = "攻击敌军",
    dir_attack_fmt = "攻击敌军：%s",
    dir_status_no_winning_target = "（无可胜目标）",
    combat_style_cautious_short = "苟全性命",
    combat_style_balanced_short = "步步为营",
    combat_style_aggressive_short = "长驱直入",
    combat_style_cautious = "苟全性命，不求闻达",
    combat_style_balanced = "步步为营，稳扎稳打",
    combat_style_aggressive = "长驱直入，险中求胜",
    menu_combat_style_title = "作战风格",
    tip_combat_style = "作战风格：%s（点击切换）",
    status_combat_style = "作战风格已设为：%s",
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
    tip_expand_unassigned = "展开/收起散列军队",
    tip_select_force = "打开该军队底部详情面板",
    tip_directive_legion = "选择军团指令",
    tip_directive_force = "选择军队指令",
    tip_rename = "重命名军团",
    tip_delete = "删除军团",
    tip_locate = "镜头定位到该军队",
    tip_setleader = "将该成员设为军团主帅",
    tip_remove = "将该军队移出军团",
    tip_member_more = "更多操作",
    tip_force_more = "更多操作",
    tip_force_ops = "军队管理",
    menu_member_more_title = "更多操作",
    menu_force_ops_title = "军队管理",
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
    menu_template_bind = "绑定",
    tip_template_bind = "将该模板绑定到当前军队",
    menu_template_unbind = "解绑",
    tip_template_unbind = "解除当前军队的模板绑定",
    menu_template_bound_tag = "（已绑定）",
    menu_template_replenish = "模板补员",
    tip_template_replenish = "使用当前军队已绑定的模板补齐招募",
    menu_disband = "裁撤",
    tip_disband = "整军裁撤该军队（移除领主与全部兵牌）",
    dialog_disband_title = "裁撤军队",
    dialog_disband_message = "裁撤「%s」（%d 队）？不可撤销，将移除领主与全部兵牌。",
    dialog_disband_ok = "裁撤",
    dialog_delete_title = "删除军团",
    dialog_delete_message = "删除军团「%s」？仅移除编组，不会裁撤军队；已下达的指令将一并取消。",
    dialog_delete_ok = "删除",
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
    status_template_bound = "已绑定模板「%s」",
    status_template_unbound = "已解除模板绑定",
    status_template_not_bound = "当前军队尚未绑定模板，请先选择模板绑定",
    status_disbanded = "已裁撤军队「%s」",
    status_disbanded_legion = "已裁撤军队「%s」（军团「%s」）",
    tip_join = "将散列军队加入指定军团",
    tip_idle_legion = "清除作战目标，团内副队默认跟随主帅",
    tip_idle_force = "清除该军队的个人指令",
    tip_follow = "持续跟随军团主帅移动",
    tip_garrison = "选择当前或相邻己方行省驻守并自动迎击省内敌军",
    tip_rally = "单次指令：选择当前或相邻行省内可见敌军，集结全军进攻",
    tip_conquer_legion = "选择当前或相邻敌方行省，优先攻占最近城市，全占后待命",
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
    status_garrison_order = "已下达驻守行省：%s",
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
    err_bad_style = "无效的作战风格",
    err_bad_province = "无效的行省",
    err_bad_target = "无效的目标",
    err_no_force = "军队不可用",
    err_no_actor = "军队无法行动",
    err_no_character = "找不到将领",
    err_no_lookup = "目标已失效",
    err_not_player = "只能指挥己方军队",
    err_no_leader = "军团暂无可用主帅",
    err_no_ap = "行动力不足",
    err_no_engine = "游戏引擎尚未就绪",
    err_disband_battle = "战斗进行中，无法裁撤",
    err_not_player_turn = "当前不是你的回合，无法裁撤",
    err_disband_failed = "裁撤失败",
    orders_cancelled = "指令队列已取消",
    orders_waiting_allies = "等待军团大部分军队集结到位后再进攻",
    orders_garrison_avoid = "敌军实力明显占优，军团暂缓出击并继续驻守",
    orders_no_winning_target = "没有可战胜的目标，军团暂不出击",
    orders_attack_done = "攻击指令已执行完毕",
    orders_target_gone = "目标敌军已消失，主帅转待命",
    orders_target_changed = "目标敌军已更换领主，主帅转待命",
    orders_target_friendly = "目标为友方，指令已清除",
    orders_target_peace = "目标已停战，指令已清除",
    orders_target_invisible = "目标暂不可见，等待中",
    orders_target_cleared = "目标已失效，指令已清除",
    orders_target_invalid = "目标无效，指令已清除",
    orders_started = "军团开始执行指令",
    orders_done = "军团指令已执行完毕",
    orders_interrupted_battle = "战斗爆发，军团指令已中断",
    orders_interrupted_dilemma = "出现抉择事件，军团指令已中断",
    orders_target_bad_target = "目标无效，指令已清除",
    orders_target_no_player = "无法获取玩家阵营，等待重试",
    orders_target_no_orders = "指令引擎未加载，等待重试",
    orders_target_inspect_failed = "目标检查失败，等待重试",
    orders_target_err_no_force = "目标军队不可用，指令已清除",
    orders_target_err_no_actor = "军队无法行动",
    orders_target_err_no_character = "找不到将领，指令已清除",
    orders_target_err_no_ap = "行动力不足",
    orders_target_err_no_lookup = "目标已失效，指令已清除",
    orders_no_leader = "军团暂无可用主帅",
    orders_standby = "军团原地待命",
    orders_no_defend_target = "附近暂无可驻守目标",
    orders_conquer_hold = "行省尚未完全攻占，暂时驻守",
    orders_conquer_next = "当前行省已攻占，转攻下一目标",
    status_refreshed = "已刷新",
    status_located = "已定位到军队",
    status_locate_failed = "定位失败",
    status_snapshot_failed = "读取军队数据失败，请稍后重试",
    status_name_empty = "名称不能为空",
    status_no_elite_available = "当前没有可招募的精英部队",
    status_recruit_unavailable = "未找到原版招募按钮",
    status_recruit_disabled = "当前无法使用原版招募按钮",
    status_recruit_select_failed = "无法选中目标军队，请先手动选中后重试",
    status_recruit_failed = "打开招募界面失败",
    status_create_failed = "新建军团失败",
    status_rename_failed = "重命名军团失败",
    status_delete_failed = "删除军团失败",
    status_join_failed = "加入军团失败",
    status_setleader_failed = "设置主帅失败",
    status_remove_failed = "移出军团失败",
    status_idle_failed = "清空指令失败",
    status_template_bind_failed = "绑定模板失败",
    status_template_unbind_failed = "解除模板绑定失败",
    status_template_delete_failed = "删除模板失败",
  },
  en = {
    title = "Legion Manager",
    entry_tip = "Legion Manager (click or press F2 to open/close)",
    new_btn = "+ New Legion",
    new_tip = "Create a new legion",
    stop_btn = "Stop",
    stop_tip = "Stop the current order queue",
    refresh_btn = "Refresh",
    refresh_tip = "Refresh legion and force data from the engine",
    debug_btn_off = "Debug",
    debug_btn_on = "Debug✓",
    debug_tip = "Toggle debug logging (off by default; writes legion_manager_debug.log when enabled)",
    sort_tip = "Sort armies within legions and unassigned",
    menu_sort_title = "Sort Armies",
    sort_name = "By Name",
    sort_upkeep = "By Upkeep (High to Low)",
    sort_units = "By Unit Count (High to Low)",
    sort_current_tag = " (Current)",
    status_sorted = "Sorted: %s",
    close_btn = "×",
    close_tip = "Close Legion Manager panel",
    section_legions = "Legions (%d)",
    section_unassigned = "Unassigned Forces (%d)",
    section_legions_title = "Legions",
    section_unassigned_title = "Unassigned Forces",
    header_summary = "%d Armies · Upkeep %s",
    lbl_forces = "%d Armies",
    lbl_units = "%d Units",
    lbl_units_ratio = "%d/20",
    lbl_units_cap = "%d/%d",
    lbl_hp = "HP: %d%%",
    lbl_hp_short = "HP",
    lbl_ap_short = "Move",
    lbl_move = "Move %d%%",
    lbl_leader_tag = " [Leader]",
    lbl_leader_badge = "Leader",
    lbl_strength = "Str",
    lbl_upkeep = "Upk",
    lbl_upkeep_word = "Upkeep",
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
    menu_follow_default = "Follow Leader (Default)",
    menu_garrison = "Garrison Province...",
    menu_rally = "Rally & Attack...",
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
    dir_garrison_province = "Garrison Province: %s",
    dir_conquer = "Conquer",
    dir_conquer_province = "Conquer Province: %s",
    dir_attack = "Attack Army",
    dir_attack_fmt = "Attack Army: %s",
    dir_status_no_winning_target = " (No winnable target)",
    combat_style_cautious_short = "Cautious",
    combat_style_balanced_short = "Balanced",
    combat_style_aggressive_short = "Reckless",
    combat_style_cautious = "Cautious: Seek No Glory",
    combat_style_balanced = "Balanced: Hold and Fight Steady",
    combat_style_aggressive = "Reckless: Drive Deep, Win by Risk",
    menu_combat_style_title = "Combat Style",
    tip_combat_style = "Combat style: %s (click to change)",
    status_combat_style = "Combat style set to: %s",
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
    tip_expand_unassigned = "Expand/collapse unassigned forces",
    tip_select_force = "Select army and open its bottom details panel",
    tip_directive_legion = "Choose a legion order",
    tip_directive_force = "Choose a force order",
    tip_rename = "Rename this legion",
    tip_delete = "Delete this legion",
    tip_locate = "Move the camera to this force",
    tip_setleader = "Make this member the legion leader",
    tip_remove = "Remove this force from the legion",
    tip_member_more = "More actions",
    tip_force_more = "More actions",
    tip_force_ops = "Force management",
    tip_join = "Add this unassigned force to a legion",
    menu_more_empty = "No actions available",
    menu_member_more_title = "More Actions",
    menu_force_ops_title = "Force Management",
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
    menu_template_bind = "Bind",
    tip_template_bind = "Bind this template to the current army",
    menu_template_unbind = "Unbind",
    tip_template_unbind = "Unbind the current army's template",
    menu_template_bound_tag = " (Bound)",
    menu_template_replenish = "Replenish from Template",
    tip_template_replenish = "Recruit missing units using the army's bound template",
    menu_disband = "Disband",
    tip_disband = "Disband this force entirely (removes the lord and all units)",
    dialog_disband_title = "Disband Force",
    dialog_disband_message = "Disband '%s' (%d units)? This cannot be undone.",
    dialog_disband_ok = "Disband",
    dialog_delete_title = "Delete Legion",
    dialog_delete_message = "Delete legion '%s'? Only the grouping is removed; armies are not disbanded. Its orders will be cancelled.",
    dialog_delete_ok = "Delete",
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
    status_template_bound = "Bound template '%s'",
    status_template_unbound = "Template unbound",
    status_template_not_bound = "No template is bound to this army — choose a template to bind first",
    status_disbanded = "Disbanded force '%s'",
    status_disbanded_legion = "Disbanded force '%s' (legion '%s')",
    tip_idle_legion = "Clear combat target; escorts follow the leader by default",
    tip_idle_force = "Clear this force's personal order",
    tip_follow = "Keep following the legion leader",
    tip_garrison = "Garrison a nearby province (within 1 hop) and engage enemies inside it",
    tip_rally = "One-shot: rally the legion and attack a nearby visible enemy army",
    tip_conquer_legion = "Conquer a nearby enemy province (nearest city first, then idle)",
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
    status_garrison_order = "Garrison province ordered: %s",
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
    err_bad_style = "Invalid combat style",
    err_bad_province = "Invalid province",
    err_bad_target = "Invalid target",
    err_no_force = "Force unavailable",
    err_no_actor = "The force cannot act",
    err_no_character = "Character not found",
    err_no_lookup = "Target is no longer valid",
    err_not_player = "Only your own forces can be ordered",
    err_no_leader = "The legion has no available leader",
    err_no_ap = "Not enough action points",
    err_no_engine = "Game engine is not ready",
    err_disband_battle = "Cannot disband during battle",
    err_not_player_turn = "Not your turn — cannot disband",
    err_disband_failed = "Failed to disband the force",
    orders_cancelled = "Order queue cancelled",
    orders_waiting_allies = "Waiting for most of the legion to gather before attacking",
    orders_garrison_avoid = "Enemy is too strong; holding garrison and avoiding battle",
    orders_no_winning_target = "No winnable target; legion holds position",
    orders_attack_done = "Attack order finished",
    orders_target_gone = "Target destroyed; leader holding position",
    orders_target_changed = "Target leader changed; leader holding position",
    orders_target_friendly = "Target is friendly; order cleared",
    orders_target_peace = "Target no longer hostile; order cleared",
    orders_target_invisible = "Target out of sight; waiting",
    orders_target_cleared = "Target invalid; order cleared",
    orders_target_invalid = "Target invalid; order cleared",
    orders_started = "Legion order execution started",
    orders_done = "Legion order execution finished",
    orders_interrupted_battle = "Battle interrupted; legion orders halted",
    orders_interrupted_dilemma = "Dilemma interrupted; legion orders halted",
    orders_target_bad_target = "Invalid target; order cleared",
    orders_target_no_player = "Player faction unavailable; waiting to retry",
    orders_target_no_orders = "Order engine not loaded; waiting to retry",
    orders_target_inspect_failed = "Target check failed; waiting to retry",
    orders_target_err_no_force = "Target force unavailable; order cleared",
    orders_target_err_no_actor = "The force cannot act",
    orders_target_err_no_character = "Character not found; order cleared",
    orders_target_err_no_ap = "Not enough action points",
    orders_target_err_no_lookup = "Target no longer valid; order cleared",
    orders_no_leader = "The legion has no available leader",
    orders_standby = "Legion standing by",
    orders_no_defend_target = "No valid target to defend nearby",
    orders_conquer_hold = "Province not fully conquered; holding position",
    orders_conquer_next = "Province conquered; advancing to next target",
    status_refreshed = "Refreshed",
    status_located = "Located force",
    status_locate_failed = "Failed to locate force",
    status_snapshot_failed = "Failed to read army data - please try again",
    status_name_empty = "Name cannot be empty",
    status_no_elite_available = "No elite units available to recruit",
    status_recruit_unavailable = "Native recruit button not found",
    status_recruit_disabled = "Native recruit button is currently unavailable",
    status_recruit_select_failed = "Failed to select target army; select it manually and retry",
    status_recruit_failed = "Failed to open the recruitment screen",
    status_create_failed = "Failed to create legion",
    status_rename_failed = "Failed to rename legion",
    status_delete_failed = "Failed to delete legion",
    status_join_failed = "Failed to add force to legion",
    status_setleader_failed = "Failed to set leader",
    status_remove_failed = "Failed to remove force from legion",
    status_idle_failed = "Failed to clear order",
    status_template_bind_failed = "Failed to bind template",
    status_template_unbind_failed = "Failed to unbind template",
    status_template_delete_failed = "Failed to delete template",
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

-- 关键事件日志：受调试开关控制（LEGION_MANAGER_DEBUG_LOG）
local function event_log(msg)
  if not debug_enabled() then
    return
  end
  local io_lib = env.io or io
  if type(io_lib) == "table" and type(io_lib.open) == "function" then
    pcall(function()
      local f = io_lib.open("legion_manager_events.log", "a")
      if f ~= nil then
        f:write("[ui] " .. tostring(msg) .. "\n")
        f:close()
      end
    end)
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

-- 本地化字符串：空值或直接返回原 key 视为未命中
local function localised_strict(key)
  if type(key) ~= "string" or key == "" then
    return nil
  end
  local s = localised(key)
  if type(s) ~= "string" or s == "" or s == key then
    return nil
  end
  return s
end

-- 在快照（军团成员与散列军队）中按 mf_cqi 查找军队名
local function snapshot_force_name(mf_cqi)
  local target = tonumber(mf_cqi)
  if target == nil or type(snapshot) ~= "table" then
    return nil
  end
  local legions = type(snapshot.legions) == "table" and snapshot.legions or {}
  for i = 1, #legions do
    local members = type(legions[i]) == "table" and legions[i].members or nil
    if type(members) == "table" then
      for j = 1, #members do
        local m = members[j]
        if type(m) == "table" and tonumber(m.mf_cqi) == target then
          local name = tostring(m.leader_name or "")
          if name ~= "" then
            return name
          end
          return nil
        end
      end
    end
  end
  local unassigned = type(snapshot.unassigned) == "table" and snapshot.unassigned or {}
  for i = 1, #unassigned do
    local f = unassigned[i]
    if type(f) == "table" and tonumber(f.mf_cqi) == target then
      local name = tostring(f.leader_name or "")
      if name ~= "" then
        return name
      end
      return nil
    end
  end
  return nil
end

-- 通过引擎按 mf_cqi 查找领主 forename/surname 并本地化拼接
local function engine_force_name(mf_cqi)
  local cm = env.cm
  if cm == nil or type(cm.get_military_force_by_cqi) ~= "function" then
    return nil
  end
  local id = tonumber(mf_cqi) or mf_cqi
  local ok_f, force = pcall(function()
    return cm:get_military_force_by_cqi(id)
  end)
  if not ok_f or force == nil then
    return nil
  end
  local ok_g, gen = pcall(function()
    return force:general_character()
  end)
  if not ok_g or gen == nil then
    return nil
  end
  local ok_fore, fore_key = pcall(function()
    return gen:get_forename()
  end)
  local ok_sur, sur_key = pcall(function()
    return gen:get_surname()
  end)
  local fore = ok_fore and localised_strict(fore_key) or nil
  local sur = ok_sur and localised_strict(sur_key) or nil
  if fore ~= nil and sur ~= nil then
    return fore .. " " .. sur
  end
  if fore ~= nil then
    return fore
  end
  if sur ~= nil then
    return sur
  end
  return nil
end

local function attack_target_name(d)
  if type(d) ~= "table" then
    return nil
  end
  local tid = d.target_id
  if tid == nil or tid == "" then
    return nil
  end
  if d.target_kind == "region" then
    local id_text = tostring(tid)
    local prefixes = { "region_onscreen_", "regions_onscreen_", "province_onscreen_" }
    for i = 1, #prefixes do
      local name = localised_strict(prefixes[i] .. id_text)
      if name ~= nil then
        return name
      end
    end
    return id_text
  end
  local name = snapshot_force_name(tid)
  if name == nil or name == "" then
    name = engine_force_name(tid)
  end
  if type(name) == "string" and name ~= "" then
    return name
  end
  return nil
end

local COMBAT_STYLE_ORDER = { "cautious", "balanced", "aggressive" }
local COMBAT_STYLE_SHORT_KEYS = {
  cautious = "combat_style_cautious_short",
  balanced = "combat_style_balanced_short",
  aggressive = "combat_style_aggressive_short",
}
local COMBAT_STYLE_FULL_KEYS = {
  cautious = "combat_style_cautious",
  balanced = "combat_style_balanced",
  aggressive = "combat_style_aggressive",
}

local function normalize_combat_style_ui(style)
  if type(style) == "string" and COMBAT_STYLE_SHORT_KEYS[style] ~= nil then
    return style
  end
  return "balanced"
end

local function combat_style_short_text(style)
  local key = COMBAT_STYLE_SHORT_KEYS[normalize_combat_style_ui(style)]
  return T(key)
end

local function combat_style_full_text(style)
  local key = COMBAT_STYLE_FULL_KEYS[normalize_combat_style_ui(style)]
  return T(key)
end

local function directive_text(d)
  local mode = type(d) == "table" and d.mode or "none"
  local base
  if mode == "follow" then
    base = T("dir_follow")
  elseif mode == "garrison" then
    local pk = d.province_key
    if type(pk) == "string" and pk ~= "" then
      local loc_key = "provinces_onscreen_" .. pk
      local prov = localised(loc_key)
      if prov == nil or prov == "" or prov == loc_key then
        prov = pk
      end
      base = T("dir_garrison_province", prov)
    else
      base = T("dir_garrison")
    end
  elseif mode == "conquer" then
    local pk = d.province_key
    if type(pk) == "string" and pk ~= "" then
      local loc_key = "provinces_onscreen_" .. pk
      local prov = localised(loc_key)
      if prov == nil or prov == "" or prov == loc_key then
        prov = pk
      end
      base = T("dir_conquer_province", prov)
    else
      base = T("dir_conquer")
    end
  elseif mode == "attack" then
    local target_name = attack_target_name(d)
    if type(target_name) == "string" and target_name ~= "" then
      base = T("dir_attack_fmt", target_name)
    else
      base = T("dir_attack")
    end
  else
    base = T("dir_none")
  end
  if type(d) == "table" and d.target_status == "no_winning_target" then
    return base .. T("dir_status_no_winning_target")
  end
  return base
end

-- ---------------- 指令引擎桥接 ----------------

local function orders_busy()
  if legion_ops_ref ~= nil and type(legion_ops_ref.is_busy) == "function" then
    local ok, busy = pcall(legion_ops_ref.is_busy)
    return ok and busy == true
  end
  return false
end

local function call_legion_op(name, ...)
  if legion_ops_ref == nil or type(legion_ops_ref[name]) ~= "function" then
    return false, "status_no_orders"
  end
  local ok, order_ok, msg_key = pcall(legion_ops_ref[name], ...)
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
    snapshot_dirty = true
    return true
  end
  status_text = order_message(msg_key) or T("status_order_failed")
  return false
end

local function set_idle_legion(legion_id)
  local ok_idle = false
  if legion_ops_ref ~= nil and type(legion_ops_ref.set_idle_legion) == "function" then
    local ok, res = pcall(legion_ops_ref.set_idle_legion, legion_id)
    ok_idle = ok and res == true
  end
  if ok_idle then
    snapshot_dirty = true
    status_text = T("status_idle")
  else
    status_text = T("status_idle_failed")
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

-- 查询一支军队正在招募队列中的兵牌（优先由 CcoCampaignCharacter.MilitaryForceContext 获取 CcoCampaignMilitaryForce）
local function read_pending_recruitment_cards(mf_cqi, char_cqi)
  local pending = {}
  local sig_parts = {}
  if (mf_cqi == nil and char_cqi == nil) or env.cco == nil then
    return pending, ""
  end
  local mf_id = tostring(mf_cqi or 0)
  local mf_ctx = nil
  if char_cqi ~= nil and tonumber(char_cqi) ~= nil and tonumber(char_cqi) > 0 then
    local ok_ch, ch_ctx = pcall(function()
      return env.cco("CcoCampaignCharacter", tostring(char_cqi))
    end)
    if ok_ch and ch_ctx ~= nil then
      local ok_f, fctx = pcall(function()
        return ch_ctx:Call("MilitaryForceContext")
      end)
      if ok_f and fctx ~= nil then
        mf_ctx = fctx
      end
    end
  end
  if mf_ctx == nil and mf_cqi ~= nil then
    local ok_mf, fctx = pcall(function()
      return env.cco("CcoCampaignMilitaryForce", mf_id)
    end)
    if ok_mf and fctx ~= nil then
      mf_ctx = fctx
    end
  end
  if mf_ctx == nil then
    return pending, ""
  end

  local ok_sz, sz_val = pcall(function()
    return mf_ctx:Call("PendingRecruitmentUnitList.Size")
  end)
  local size_num = (ok_sz and tonumber(sz_val)) or 0

  -- 优先通过 CCO 索引表达式 PendingRecruitmentUnitList.At(idx) 读取
  if size_num > 0 then
    for idx = 0, size_num - 1 do
      local prefix = "PendingRecruitmentUnitList.At(" .. tostring(idx) .. ")"
      local path = nil
      local ok_p1, p1 = pcall(function()
        return mf_ctx:Call(prefix .. ".First.UnitRecordContext.IconPath")
      end)
      if ok_p1 and type(p1) == "string" and p1 ~= "" then
        path = p1
      end
      if path == nil then
        local ok_p2, p2 = pcall(function()
          return mf_ctx:Call(prefix .. ".First.IconPath")
        end)
        if ok_p2 and type(p2) == "string" and p2 ~= "" then
          path = p2
        end
      end
      if path == nil then
        local ok_k, k = pcall(function()
          return mf_ctx:Call(prefix .. ".First.UnitRecordContext.Key")
        end)
        if ok_k and type(k) == "string" and k ~= "" then
          path = "ui/units/icons/" .. k .. ".png"
        end
      end
      local turns = 1
      local ok_t, t = pcall(function()
        return mf_ctx:Call(prefix .. ".Second")
      end)
      if ok_t and tonumber(t) ~= nil then
        turns = math.max(1, math.floor(tonumber(t)))
      end
      if path ~= nil then
        pending[#pending + 1] = {
          path = path,
          recruiting = true,
          turns = turns,
        }
        sig_parts[#sig_parts + 1] = path .. ":" .. tostring(turns)
      end
    end
  end

  -- 回退：若 At(idx) 未拿到，尝试直接遍历 PendingRecruitmentUnitList
  if #pending == 0 then
    local ok_list, list_val = pcall(function()
      return mf_ctx:Call("PendingRecruitmentUnitList")
    end)
    if ok_list and type(list_val) == "table" and #list_val > 0 then
      for i = 1, #list_val do
        local pair_ctx = list_val[i]
        if pair_ctx ~= nil then
          local path = nil
          local ok_p1, p1 = pcall(function()
            return pair_ctx:Call("First.UnitRecordContext.IconPath")
          end)
          if ok_p1 and type(p1) == "string" and p1 ~= "" then
            path = p1
          else
            local ok_d, details = pcall(function()
              return pair_ctx:Call("First")
            end)
            if ok_d and details ~= nil then
              local ok_p2, p2 = pcall(function()
                return details:Call("UnitRecordContext.IconPath")
              end)
              if ok_p2 and type(p2) == "string" and p2 ~= "" then
                path = p2
              end
            end
          end
          local turns = 1
          local ok_t, t = pcall(function()
            return pair_ctx:Call("Second")
          end)
          if ok_t and tonumber(t) ~= nil then
            turns = math.max(1, math.floor(tonumber(t)))
          end
          if path ~= nil then
            pending[#pending + 1] = {
              path = path,
              recruiting = true,
              turns = turns,
            }
            sig_parts[#sig_parts + 1] = path .. ":" .. tostring(turns)
          end
        end
      end
    end
  end

  return pending, table.concat(sig_parts, "|")
end

-- 查询一支军队的兵牌列表（最多 20 张：先已招募兵牌，再追加正在招募兵牌）
local function resolve_unit_cards(force)
  local mf_cqi = tonumber(force ~= nil and force.mf_cqi or nil)
  if mf_cqi == nil then
    return {}
  end
  local cm_ref = env.cm
  if cm_ref == nil or type(cm_ref.get_military_force_by_cqi) ~= "function" then
    return {}
  end
  local count = tonumber(force.unit_count) or 0
  local char_cqi = tonumber(force.char_cqi) or 0
  local cached = UNIT_CARD.cache[mf_cqi]
  local function cached_or_empty()
    if cached ~= nil and type(cached.cards) == "table" then
      return cached.cards
    end
    return {}
  end

  -- 缓存签名纳入兵牌标识（unit cqi + unit_key）；引擎读取失败时返回旧缓存且不写入坏结果
  local ok_f, mf = pcall(function()
    return cm_ref:get_military_force_by_cqi(mf_cqi)
  end)
  if not ok_f or mf == nil then
    return cached_or_empty()
  end
  local ok_u, unit_list = pcall(function()
    return mf:unit_list()
  end)
  if not ok_u or unit_list == nil then
    return cached_or_empty()
  end
  local ok_n, num_raw = pcall(function()
    return unit_list:num_items()
  end)
  local num = ok_n and tonumber(num_raw) or nil
  if num == nil then
    return cached_or_empty()
  end
  local unit_entries = {}
  local unit_sig_parts = {}
  for i = 0, num - 1 do
    local unit = nil
    local read_failed = false
    local ok_i, u1 = pcall(function()
      return unit_list:item_at(i)
    end)
    if ok_i and u1 ~= nil then
      unit = u1
    else
      local ok_j, u2 = pcall(function()
        return unit_list:item(i)
      end)
      if ok_j and u2 ~= nil then
        unit = u2
      elseif not ok_i or not ok_j then
        read_failed = true
      end
    end
    if read_failed then
      return cached_or_empty()
    end
    if unit ~= nil then
      local key = nil
      local ok_k, k = pcall(function()
        return unit:unit_key()
      end)
      if ok_k and type(k) == "string" and k ~= "" then
        key = k
      end
      local ucqi = nil
      local ok_c1, c1 = pcall(function()
        return unit:command_queue_index()
      end)
      if ok_c1 and c1 ~= nil then
        ucqi = c1
      else
        local ok_c2, c2 = pcall(function()
          return unit:cqi()
        end)
        if ok_c2 and c2 ~= nil then
          ucqi = c2
        end
      end
      unit_entries[#unit_entries + 1] = { key = key, ucqi = ucqi }
      unit_sig_parts[#unit_sig_parts + 1] = tostring(ucqi or "") .. ":" .. tostring(key or "")
    end
  end
  local unit_sig = table.concat(unit_sig_parts, "|")

  local pending_cards, pending_sig = read_pending_recruitment_cards(mf_cqi, char_cqi)
  if cached ~= nil and cached.count == count and cached.char_cqi == char_cqi
    and cached.unit_sig == unit_sig and cached.pending_sig == pending_sig
    and type(cached.cards) == "table" then
    return cached.cards
  end
  local cards = {}
  for i = 1, #unit_entries do
    local entry = unit_entries[i]
    local key = entry.key
    local ucqi = entry.ucqi
    local path = nil
    if ucqi ~= nil and env.cco ~= nil then
      local ok_ctx, ctx = pcall(function()
        return env.cco("CcoCampaignUnit", tostring(ucqi))
      end)
      if ok_ctx and ctx ~= nil then
        local ok_p, p = pcall(function()
          return ctx:Call("UnitRecordContext.IconPath")
        end)
        if ok_p and type(p) == "string" and p ~= "" then
          path = p
        end
        if path == nil then
          local ok_p2, p2 = pcall(function()
            return ctx:Call("IconPath")
          end)
          if ok_p2 and type(p2) == "string" and p2 ~= "" then
            path = p2
          end
        end
      end
    end
    if path == nil and key ~= nil then
      local common = env.common
      if common ~= nil and type(common.get_context_value) == "function" then
        local ok_v, v = pcall(common.get_context_value, "CcoMainUnitRecord", key, "IconPath")
        if ok_v and type(v) == "string" and v ~= "" then
          path = v
        end
      end
    end
    if path == nil and key ~= nil and env.cco ~= nil then
      local ok_rec, rec = pcall(function()
        return env.cco("CcoMainUnitRecord", key)
      end)
      if ok_rec and rec ~= nil then
        local ok_p, p = pcall(function()
          return rec:Call("IconPath")
        end)
        if ok_p and type(p) == "string" and p ~= "" then
          path = p
        end
      end
    end
    if path == nil and key ~= nil then
      path = "ui/units/icons/" .. key .. ".png"
    end
    if path ~= nil then
      cards[#cards + 1] = {
        path = path,
        recruiting = false,
        turns = 0,
      }
      if #cards >= UNIT_CARD.MAX then
        break
      end
    end
  end
  for i = 1, #pending_cards do
    if #cards >= UNIT_CARD.MAX then
      break
    end
    cards[#cards + 1] = pending_cards[i]
  end
  UNIT_CARD.cache[mf_cqi] = {
    count = count,
    char_cqi = char_cqi,
    unit_sig = unit_sig,
    pending_sig = pending_sig,
    cards = cards,
  }
  return cards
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

local function layout_buttons(slot, specs, right_x, y, h, clicks, top_right_x, top_right_y)
  if slot == nil then
    return 0
  end
  local gap = 6
  local total_w = 0
  local normal_count = 0
  for i = 1, #specs do
    local spec = specs[i]
    if spec.top_right ~= true then
      if normal_count > 0 then
        total_w = total_w + gap
      end
      total_w = total_w + (spec.w or 60)
      normal_count = normal_count + 1
    end
  end
  local cur_x = right_x - total_w
  local used = {}
  for i = 1, #specs do
    local spec = specs[i]
    local si = spec.slot_index or i
    used[si] = true
    local b = slot.buttons[si]
    local bi = slot.button_icons and slot.button_icons[si] or nil
    local bw = spec.w or 60
    if valid(b) then
      local bx, by = cur_x, y
      if spec.top_right == true then
        bx = top_right_x or (right_x - bw)
        by = top_right_y or y
      end
      place(b, bx, by, bw, h)
      set_text(b, spec.text or "")
      set_tooltip(b, spec.tip or spec.text or "")
      set_btn_disabled(b, spec.disabled == true)
      set_visible(b, true)
      if valid(bi) then
        if type(spec.icon) == "string" and spec.icon ~= "" then
          local iw = spec.icon_w or 18
          local ih = spec.icon_h or 18
          place(bi, bx + math.floor((bw - iw) / 2), by + math.floor((h - ih) / 2), iw, ih)
          set_image(bi, spec.icon)
          set_visible(bi, true)
        else
          set_visible(bi, false)
        end
      end
      local bid = slot.button_ids[si]
      if bid ~= nil and spec.action ~= nil then
        clicks[bid] = spec.action
        button_rects[bid] = { x = bx, y = by, w = bw, h = h }
        button_uics[bid] = b
      end
      if spec.top_right ~= true then
        cur_x = cur_x + bw + gap
      end
    elseif spec.top_right ~= true then
      cur_x = cur_x + bw + gap
    end
  end
  for j = 1, slot.button_count do
    if not used[j] then
      if slot.buttons[j] ~= nil then
        set_visible(slot.buttons[j], false)
      end
      if slot.button_icons and slot.button_icons[j] ~= nil then
        set_visible(slot.button_icons[j], false)
      end
    end
  end
  return total_w
end

-- ---------------- 面板控件池 ----------------

local function fmt_thousands(n)
  local v = math.floor(tonumber(n) or 0)
  local neg = v < 0
  local s = tostring(neg and -v or v)
  local out = s
  while true do
    local next_s, k = out:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    out = next_s
    if k == 0 then
      break
    end
  end
  return neg and ("-" .. out) or out
end

local function split_leader_title(name)
  if type(name) ~= "string" or name == "" then
    return nil, ""
  end
  local t, n = name:match("^『(.-)』%s*(.+)$")
  if t ~= nil and n ~= nil and t ~= "" and n ~= "" then
    return t, n
  end
  t, n = name:match("^「(.-)」%s*(.+)$")
  if t ~= nil and n ~= nil and t ~= "" and n ~= "" then
    return t, n
  end
  return nil, name
end

local function compute_snapshot_totals()
  local legions = (type(snapshot) == "table" and type(snapshot.legions) == "table") and snapshot.legions or {}
  local unassigned = (type(snapshot) == "table" and type(snapshot.unassigned) == "table") and snapshot.unassigned or {}
  local total_forces = 0
  local total_upkeep = 0
  for i = 1, #legions do
    local lg = legions[i]
    if type(lg) == "table" then
      total_forces = total_forces + (tonumber(lg.force_count) or (type(lg.members) == "table" and #lg.members or 0))
      total_upkeep = total_upkeep + (tonumber(lg.total_upkeep) or 0)
    end
  end
  for i = 1, #unassigned do
    local f = unassigned[i]
    if type(f) == "table" then
      total_forces = total_forces + 1
      total_upkeep = total_upkeep + (tonumber(f.upkeep) or 0)
    end
  end
  return total_forces, total_upkeep
end

local function find_child_uic(parent_uic, child_name)
  if not valid(parent_uic) or type(child_name) ~= "string" or child_name == "" then
    return nil
  end
  local ok, raw = pcall(function()
    return parent_uic:Find(child_name)
  end)
  if not ok or raw == nil then
    return nil
  end
  if type(raw) == "table" and valid(raw) then
    return raw
  end
  if env.UIComponent ~= nil then
    local ok_w, wrapped = pcall(function()
      return env.UIComponent(raw)
    end)
    if ok_w and valid(wrapped) then
      return wrapped
    end
  end
  if valid(raw) then
    return raw
  end
  return nil
end

local function list_parent()
  if widgets ~= nil and valid(widgets.list_box) then
    return widgets.list_box
  end
  return panel
end

local function adopt_into_list(container)
  if widgets == nil or not valid(widgets.list_box) or not valid(container) then
    return
  end
  pcall(function()
    local addr = container:Address()
    if addr ~= nil then
      widgets.list_box:Adopt(addr)
    end
  end)
end

local function place_row_host(host, x, y, w, h)
  if not valid(host) then
    return
  end
  place(host, x, y, w, h)
  pcall(function()
    host:SetCanResizeWidth(false)
    host:SetCanResizeHeight(false)
  end)
end

local function make_row_child(parent_uic, pool_prefix, index, suffix, template, priority)
  local c = make(parent_uic, pool_prefix .. "_row_" .. index .. "_" .. suffix, template)
  bump_priority(c, priority or 122)
  set_visible(c, false)
  return c
end

local function ensure_row_slot(pool, prefix, row_template, max_buttons, index, button_templates)
  if widgets == nil or not valid(panel) then
    return nil
  end
  local slot = pool[index]
  if slot == nil then
    local container = make(list_parent(), prefix .. "_host_" .. index, TPL.ROW_HOST)
    bump_priority(container, 121)
    set_visible(container, false)
    local host = valid(container) and container or list_parent()
    slot = { container = container, buttons = {}, button_ids = {}, button_icons = {}, button_count = max_buttons, decor = {}, unit_icons = {}, unit_turns = {}, prefix = prefix, index = index }
    slot.row = make(host, prefix .. "_row_" .. index, row_template)
    slot.row_id = read_method(slot.row, "Id", "")
    bump_priority(slot.row, 122)
    if prefix == "legion" then
      slot.arrow = make_row_child(host, prefix, index, "arrow", TPL.ICON, 122)
      slot.banner_box = make_row_child(host, prefix, index, "banner_box", TPL.ICON, 122)
      slot.banner = make_row_child(host, prefix, index, "banner", TPL.ICON, 123)
      slot.title = make_row_child(host, prefix, index, "title", TPL.BADGE, 122)
      slot.stance_pill = make_row_child(host, prefix, index, "stance_pill", TPL.PILL_STANCE, 122)
      slot.status = make_row_child(host, prefix, index, "status", TPL.PILL_CMD, 122)
      slot.ic_army = make_row_child(host, prefix, index, "ic_army", TPL.ICON, 122)
      slot.lbl_army = make_row_child(host, prefix, index, "lbl_army", TPL.VALUE, 122)
      slot.ic_units = make_row_child(host, prefix, index, "ic_units", TPL.ICON, 122)
      slot.lbl_units = make_row_child(host, prefix, index, "lbl_units", TPL.VALUE, 122)
      slot.ic_upkeep = make_row_child(host, prefix, index, "ic_upkeep", TPL.ICON, 122)
      slot.lbl_upkeep = make_row_child(host, prefix, index, "lbl_upkeep", TPL.VALUE, 122)
      slot.decor = {
        slot.arrow, slot.banner_box, slot.banner, slot.title, slot.stance_pill, slot.status,
        slot.ic_army, slot.lbl_army, slot.ic_units, slot.lbl_units, slot.ic_upkeep, slot.lbl_upkeep,
      }
    else
      slot.tree_line = make_row_child(host, prefix, index, "tree_line", TPL.ICON, 122)
      slot.leader_bg = make_row_child(host, prefix, index, "leader_bg", TPL.SUBROW_COMMANDER, 122)
      slot.pframe = make_row_child(host, prefix, index, "pframe", TPL.PORTRAIT, 122)
      slot.portrait = make(slot.pframe, prefix .. "_row_" .. index .. "_portrait", TPL.ICON)
      bump_priority(slot.portrait, 123)
      set_visible(slot.portrait, false)
      slot.pframe_gold = make_row_child(host, prefix, index, "pframe_gold", TPL.PORTRAIT_GOLD, 124)
      slot.portrait_btn = make_row_child(host, prefix, index, "portrait_btn", TPL.ICON_BUTTON, 124)
      slot.portrait_btn_id = read_method(slot.portrait_btn, "Id", "")
      slot.star = make_row_child(host, prefix, index, "star", TPL.ICON, 125)
      slot.subtitle = make_row_child(host, prefix, index, "subtitle", TPL.MUTED, 122)
      slot.title = make_row_child(host, prefix, index, "title", TPL.BADGE, 122)
      slot.leader_badge = make_row_child(host, prefix, index, "leader_badge", TPL.PILL_LEADER, 122)
      slot.ic_prov = make_row_child(host, prefix, index, "ic_prov", TPL.ICON, 122)
      slot.lbl_prov = make_row_child(host, prefix, index, "lbl_prov", TPL.MUTED, 122)
      slot.status = make_row_child(host, prefix, index, "status", TPL.VALUE, 122)
      slot.ic_units = make_row_child(host, prefix, index, "ic_units", TPL.ICON, 122)
      slot.lbl_units = make_row_child(host, prefix, index, "lbl_units", TPL.VALUE, 122)
      slot.ic_upkeep = make_row_child(host, prefix, index, "ic_upkeep", TPL.ICON, 122)
      slot.lbl_upkeep_tag = make_row_child(host, prefix, index, "lbl_upkeep_tag", TPL.MUTED, 122)
      slot.lbl_upkeep = make_row_child(host, prefix, index, "lbl_upkeep", TPL.BAR_LABEL, 122)
      slot.ic_hp = make_row_child(host, prefix, index, "ic_hp", TPL.ICON, 122)
      slot.lbl_hp = make_row_child(host, prefix, index, "lbl_hp", TPL.VALUE, 122)
      slot.ic_move = make_row_child(host, prefix, index, "ic_move", TPL.ICON, 122)
      slot.lbl_move = make_row_child(host, prefix, index, "lbl_move", TPL.VALUE, 122)
      slot.bar_hp_bg = make_row_child(host, prefix, index, "bar_hp_bg", TPL.BAR_BG, 122)
      slot.bar_hp_fill = make_row_child(host, prefix, index, "bar_hp_fill", TPL.BAR_FILL_HP, 123)
      slot.bar_hp_text = make_row_child(host, prefix, index, "bar_hp_text", TPL.BAR_LABEL, 124)
      slot.bar_ap_bg = make_row_child(host, prefix, index, "bar_ap_bg", TPL.BAR_BG, 122)
      slot.bar_ap_fill = make_row_child(host, prefix, index, "bar_ap_fill", TPL.BAR_FILL_AP, 123)
      slot.bar_ap_text = make_row_child(host, prefix, index, "bar_ap_text", TPL.BAR_LABEL, 124)
      slot.unit_tray = make_row_child(host, prefix, index, "unit_tray", TPL.ICON, 122)
      slot.vline_1 = make_row_child(host, prefix, index, "vline_1", TPL.VLINE, 122)
      slot.vline_left = make_row_child(host, prefix, index, "vline_l", TPL.VLINE, 122)
      slot.vline_right = make_row_child(host, prefix, index, "vline_r", TPL.VLINE, 122)
      slot.decor = {
        slot.tree_line, slot.leader_bg, slot.pframe, slot.portrait, slot.pframe_gold, slot.portrait_btn, slot.star,
        slot.subtitle, slot.title, slot.leader_badge,
        slot.ic_prov, slot.lbl_prov, slot.status,
        slot.ic_units, slot.lbl_units, slot.ic_upkeep, slot.lbl_upkeep_tag, slot.lbl_upkeep,
        slot.ic_hp, slot.lbl_hp, slot.ic_move, slot.lbl_move,
        slot.bar_hp_bg, slot.bar_hp_fill, slot.bar_hp_text, slot.bar_ap_bg, slot.bar_ap_fill, slot.bar_ap_text,
        slot.unit_tray, slot.vline_1, slot.vline_left, slot.vline_right,
      }
    end
    for j = 1, max_buttons do
      local btn_tpl = (type(button_templates) == "table" and button_templates[j]) or TPL.BUTTON
      local b = make(host, prefix .. "_row_" .. index .. "_btn_" .. j, btn_tpl)
      slot.buttons[j] = b
      slot.button_ids[j] = read_method(b, "Id", "")
      bump_priority(b, 123)
      local bi = make(host, prefix .. "_row_" .. index .. "_btn_ic_" .. j, TPL.ICON)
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
  local sec = widgets.sections[index]
  if sec == nil then
    local container = make(list_parent(), "section_host_" .. index, TPL.ROW_HOST)
    bump_priority(container, 121)
    set_visible(container, false)
    local host = valid(container) and container or list_parent()
    local toggle_btn = make(host, "section_" .. index .. "_toggle", TPL.ICON_BUTTON)
    sec = {
      container = container,
      diamond = make(host, "section_" .. index .. "_diamond", TPL.ICON),
      label = make(host, "section_" .. index, TPL.LABEL),
      count_pill = make(host, "section_" .. index .. "_count", TPL.PILL_STANCE),
      line = make(host, "section_" .. index .. "_line", TPL.ACCENT),
      toggle_btn = toggle_btn,
      toggle_id = read_method(toggle_btn, "Id", ""),
    }
    bump_priority(sec.diamond, 121)
    bump_priority(sec.label, 121)
    bump_priority(sec.count_pill, 121)
    bump_priority(sec.line, 121)
    bump_priority(sec.toggle_btn, 122)
    set_visible(sec.toggle_btn, false)
    widgets.sections[index] = sec
  end
  return sec
end

local function ensure_divider(index)
  if widgets == nil or not valid(panel) then
    return nil
  end
  local comp = widgets.dividers[index]
  if comp == nil then
    comp = make(list_parent(), "divider_" .. index, TPL.ROW_HOST)
    bump_priority(comp, 121)
    set_visible(comp, false)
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
      set_visible(slot.container, false)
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
      if type(slot.unit_icons) == "table" then
        for _, uc in pairs(slot.unit_icons) do
          set_visible(uc, false)
        end
      end
      if type(slot.unit_turns) == "table" then
        for _, ut in pairs(slot.unit_turns) do
          set_visible(ut, false)
        end
      end
    end
  end
  for _, sec in pairs(widgets.sections) do
    if type(sec) == "table" then
      set_visible(sec.container, false)
      set_visible(sec.diamond, false)
      set_visible(sec.label, false)
      set_visible(sec.count_pill, false)
      set_visible(sec.line, false)
      set_visible(sec.toggle_btn, false)
    else
      set_visible(sec, false)
    end
  end
  for _, c in pairs(widgets.dividers) do
    set_visible(c, false)
  end
end

local function create_panel(h)
  local p = make(h, "panel", TPL.PANEL)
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
  widgets.header_smoke = make(panel, "header_smoke", TPL.SMOKE_TOP)
  widgets.footer_smoke = make(panel, "footer_smoke", TPL.SMOKE_BOTTOM)
  widgets.header_bg = make(panel, "header_bg", TPL.HEADER)
  widgets.scroll_list = make(panel, "scroll_list", TPL.SCROLL_LIST)
  if valid(widgets.scroll_list) then
    widgets.list_clip = find_child_uic(widgets.scroll_list, "list_clip")
    if valid(widgets.list_clip) then
      widgets.list_box = find_child_uic(widgets.list_clip, "list_box")
    end
    widgets.vslider = find_child_uic(widgets.scroll_list, "vslider")
  end
  widgets.header_banner = make(panel, "header_banner", TPL.ICON)
  widgets.title = make(panel, "title", TPL.BADGE)
  widgets.header_sep = make(panel, "header_sep", TPL.VLINE)
  widgets.header_summary = make(panel, "header_summary", TPL.MUTED)
  widgets.new_btn = make(panel, "new_btn", TPL.HEADER_ICON_BTN)
  widgets.new_btn_icon = make(panel, "new_btn_icon", TPL.ICON)
  widgets.sort_btn = make(panel, "sort_btn", TPL.HEADER_ICON_BTN)
  widgets.sort_btn_icon = make(panel, "sort_btn_icon", TPL.ICON)
  widgets.stop_btn = make(panel, "stop_btn", TPL.BUTTON)
  widgets.refresh_btn = make(panel, "refresh_btn", TPL.HEADER_ICON_BTN)
  widgets.refresh_btn_icon = make(panel, "refresh_btn_icon", TPL.ICON)
  widgets.debug_btn = make(panel, "debug_btn", TPL.HEADER_ICON_BTN)
  widgets.debug_btn_icon = make(panel, "debug_btn_icon", TPL.ICON)
  widgets.close_btn = make(panel, "close_btn", TPL.CLOSE_ICON_BTN)
  widgets.close_btn_icon = make(panel, "close_btn_icon", TPL.ICON)
  widgets.footer_bg = make(panel, "footer_bg", TPL.FOOTER)
  widgets.prev_btn = make(panel, "prev_btn", TPL.BUTTON)
  widgets.next_btn = make(panel, "next_btn", TPL.BUTTON)
  widgets.page_label = make(panel, "page_label", TPL.PILL_STANCE)
  widgets.status_dot = make(panel, "status_dot", TPL.ICON)
  widgets.status_label = make(panel, "status_label", TPL.MUTED)
  pcall(function()
    panel:PropagatePriority(120)
  end)
  bump_priority(widgets.header_smoke, 121)
  bump_priority(widgets.footer_smoke, 121)
  bump_priority(widgets.header_bg, 121)
  bump_priority(widgets.scroll_list, 121)
  bump_priority(widgets.list_clip, 121)
  bump_priority(widgets.list_box, 121)
  bump_priority(widgets.vslider, 123)
  bump_priority(widgets.header_banner, 122)
  bump_priority(widgets.title, 122)
  bump_priority(widgets.header_sep, 122)
  bump_priority(widgets.header_summary, 122)
  bump_priority(widgets.new_btn, 122)
  bump_priority(widgets.new_btn_icon, 123)
  bump_priority(widgets.sort_btn, 122)
  bump_priority(widgets.sort_btn_icon, 123)
  bump_priority(widgets.stop_btn, 122)
  bump_priority(widgets.refresh_btn, 122)
  bump_priority(widgets.refresh_btn_icon, 123)
  bump_priority(widgets.debug_btn, 122)
  bump_priority(widgets.debug_btn_icon, 123)
  bump_priority(widgets.close_btn, 122)
  bump_priority(widgets.close_btn_icon, 123)
  bump_priority(widgets.footer_bg, 121)
  bump_priority(widgets.prev_btn, 122)
  bump_priority(widgets.next_btn, 122)
  bump_priority(widgets.page_label, 122)
  bump_priority(widgets.status_dot, 122)
  bump_priority(widgets.status_label, 122)
  set_visible(widgets.prev_btn, false)
  set_visible(widgets.next_btn, false)
  set_visible(widgets.stop_btn, false)
  set_visible(widgets.page_label, false)
  set_visible(widgets.status_dot, false)
  set_visible(widgets.status_label, false)
  set_visible(panel, false)
  RENDER.last_render_cache = nil
end

-- ---------------- 菜单控件池 ----------------

local function create_menu(h)
  local mp = make(h, "menu_panel", TPL.PANEL)
  if not valid(mp) then
    return
  end
  menu_panel = mp
  menu_widgets = { items = {}, count = 0 }
  menu_widgets.title = make(menu_panel, "menu_title", TPL.HEADER)
  menu_widgets.close_btn = make(menu_panel, "menu_close", TPL.BUTTON)
  menu_widgets.close_id = read_method(menu_widgets.close_btn, "Id", ID_MENU_CLOSE)
  menu_widgets.prev_btn = make(menu_panel, "menu_prev", TPL.BUTTON)
  menu_widgets.next_btn = make(menu_panel, "menu_next", TPL.BUTTON)
  menu_widgets.page_label = make(menu_panel, "menu_page", TPL.LABEL)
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
    local comp = make(menu_panel, "menu_item_" .. index, TPL.BUTTON)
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

-- 菜单项右侧附加按钮池：key 为 "del" 时 id 保持 menu_del_<n> 兼容旧测试
local function ensure_menu_right(index, key)
  if menu_widgets == nil or not valid(menu_panel) then
    return nil, nil
  end
  local item = menu_widgets.items[index]
  if item == nil then
    return nil, nil
  end
  if item.right == nil then
    item.right = {}
  end
  local entry = item.right[key]
  if entry == nil then
    local comp = make(menu_panel, "menu_" .. key .. "_" .. index, TPL.BUTTON)
    if not valid(comp) then
      return nil, nil
    end
    entry = {
      comp = comp,
      id = read_method(comp, "Id", PREFIX .. "menu_" .. key .. "_" .. index),
    }
    item.right[key] = entry
    pcall(function()
      menu_panel:PropagatePriority(145)
    end)
    bump_priority(comp, 146)
  end
  return entry.comp, entry.id
end

-- ---------------- 输入弹窗控件池 ----------------

local function create_dialog(h)
  local dp = make(h, "dialog_panel", TPL.PANEL)
  if not valid(dp) then
    return
  end
  dialog_panel = dp
  dialog_widgets = {}
  dialog_widgets.title = make(dialog_panel, "dialog_title", TPL.HEADER)
  dialog_widgets.input = make(dialog_panel, "dialog_input", TPL.INPUT)
  dialog_widgets.msg = make(dialog_panel, "dialog_msg", TPL.LABEL)
  dialog_widgets.ok = make(dialog_panel, "dialog_ok", TPL.BUTTON)
  dialog_widgets.cancel = make(dialog_panel, "dialog_cancel", TPL.BUTTON)
  pcall(function()
    dialog_panel:PropagatePriority(155)
  end)
  bump_priority(dialog_widgets.title, 156)
  bump_priority(dialog_widgets.input, 156)
  bump_priority(dialog_widgets.msg, 156)
  bump_priority(dialog_widgets.ok, 156)
  bump_priority(dialog_widgets.cancel, 156)
  set_visible(dialog_widgets.msg, false)
  set_visible(dialog_panel, false)
end

-- ---------------- 前向声明 ----------------

local request_ui_refresh
local apply_ui
local render_menu
local render_dialog
local close_menu

-- ---------------- 面板渲染 ----------------

function RENDER.render_member_card(slot, force, card_x, card_y, card_w, card_h, opts, layout)
  opts = type(opts) == "table" and opts or {}
  layout = type(layout) == "table" and layout or {}
  local is_unassigned = opts.is_unassigned == true
  local is_leader = opts.is_leader == true and not is_unassigned
  local legion = opts.legion
  local leader_name = tostring(force.leader_name or opts.force_name or "")
  local char_cqi = tonumber(force.char_cqi) or 0

  place(slot.row, card_x, card_y, card_w, card_h)
  bump_priority(slot.row, 122)
  pcall(function()
    slot.row:SetInteractive(true)
  end)
  set_text(slot.row, "")
  set_tooltip(slot.row, "")
  set_visible(slot.row, true)

  -- 树形从属线（仅军团成员显示）
  if not is_unassigned and valid(slot.tree_line) then
    local th = opts.is_last_member and (card_h + 3) or ITEM_H_MEMBER
    place(slot.tree_line, layout.list_x + 6, card_y - 3, 2, th)
    set_image(slot.tree_line, ICON.TREE_LINE)
    set_visible(slot.tree_line, true)
  else
    set_visible(slot.tree_line, false)
  end

  -- 主帅暖金微光底板（静态叠加，不响应点击）
  if is_leader and valid(slot.leader_bg) then
    place(slot.leader_bg, card_x, card_y, card_w, card_h)
    set_visible(slot.leader_bg, true)
  else
    set_visible(slot.leader_bg, false)
  end

  -- 列 1：左侧 54×62 头像框（居中裁切 300×164 Portholes）；主帅叠加亮金边框与左上角星徽
  local pf_w, pf_h = 54, 62
  local pf_x = card_x + 14
  local pf_y = card_y + math.floor((card_h - pf_h) / 2)
  place(slot.pframe, pf_x, pf_y, pf_w, pf_h)
  set_visible(slot.pframe, true)
  local has_portrait = (type(force.portrait_path) == "string" and force.portrait_path ~= "")
  local ppath = has_portrait and force.portrait_path or ICON.ARMY
  if has_portrait then
    place(slot.portrait, pf_x - 28, pf_y + 1, 110, 60)
  else
    place(slot.portrait, pf_x + 9, pf_y + 13, 36, 36)
  end
  set_image(slot.portrait, ppath)
  set_visible(slot.portrait, true)
  if is_leader then
    if valid(slot.pframe_gold) then
      place(slot.pframe_gold, pf_x, pf_y, pf_w, pf_h)
      set_visible(slot.pframe_gold, true)
    end
    place(slot.star, pf_x + 2, pf_y + 2, 16, 16)
    set_image(slot.star, ICON.LEADER_STAR)
    bump_priority(slot.star, 125)
    set_visible(slot.star, true)
  else
    set_visible(slot.pframe_gold, false)
    set_visible(slot.star, false)
  end
  if valid(slot.portrait_btn) then
    place(slot.portrait_btn, pf_x, pf_y, pf_w, pf_h)
    set_text(slot.portrait_btn, "")
    set_tooltip(slot.portrait_btn, T("tip_select_force"))
    set_btn_disabled(slot.portrait_btn, char_cqi <= 0)
    set_visible(slot.portrait_btn, true)
    if slot.portrait_btn_id ~= nil and slot.portrait_btn_id ~= "" then
      if char_cqi > 0 then
        panel_clicks[slot.portrait_btn_id] = {
          type = "select_force",
          char_cqi = char_cqi,
          force = force,
        }
      else
        panel_clicks[slot.portrait_btn_id] = nil
      end
    end
  end

  -- 列 1 文本：头衔与名字同一行显示（主帅附「主帅」胶囊）+ 水滴定位针 行省 · xx/20队
  local info_x = pf_x + pf_w + 12
  local info_right = layout.col_v1_x - 8
  local info_w = math.max(96, info_right - info_x)
  local title_part, name_part = split_leader_title(leader_name)
  local display_name = name_part
  if type(display_name) ~= "string" or display_name == "" then
    display_name = leader_name
  end
  if type(title_part) == "string" and title_part ~= "" and type(name_part) == "string" and name_part ~= "" then
    display_name = title_part .. " " .. name_part
  end
  local badge_w = is_leader and 38 or 0
  local badge_gap = is_leader and 6 or 0

  local name_y = card_y + 38
  set_visible(slot.subtitle, false)

  local max_name_w = math.max(48, info_w - badge_w - badge_gap)
  local name_est = math.min(max_name_w, math.max(36, estimate_text_px(display_name, 15) + 8))
  place(slot.title, info_x, name_y, is_leader and name_est or max_name_w, 22)
  set_text(slot.title, display_name)
  set_visible(slot.title, true)
  if is_leader and valid(slot.leader_badge) then
    place(slot.leader_badge, info_x + name_est + badge_gap, name_y + 2, badge_w, 18)
    set_text(slot.leader_badge, T("lbl_leader_badge"))
    set_visible(slot.leader_badge, true)
  else
    set_visible(slot.leader_badge, false)
  end

  local meta_y = card_y + 66
  place(slot.ic_prov, info_x, meta_y + 2, 13, 13)
  set_image(slot.ic_prov, ICON.PROVINCES)
  set_visible(slot.ic_prov, true)
  local prov_str = force_province_text(force)
  local unit_str = T("lbl_units_cap", fmt_int(force.unit_count), fmt_int(force.unit_capacity))
  local unit_w = math.max(48, estimate_text_px("· " .. unit_str, 12) + 8)
  local prov_w = math.max(40, info_w - 16 - unit_w)
  local prov_est = math.min(prov_w, math.max(28, estimate_text_px(prov_str, 12) + 6))
  place(slot.lbl_prov, info_x + 16, meta_y, prov_est, 18)
  set_text(slot.lbl_prov, prov_str)
  set_visible(slot.lbl_prov, true)
  place(slot.lbl_units, info_x + 16 + prov_est + 2, meta_y, unit_w, 18)
  set_text(slot.lbl_units, "· " .. unit_str)
  set_visible(slot.lbl_units, true)
  set_visible(slot.ic_units, false)

  -- 渐隐竖线 1
  place(slot.vline_1, layout.col_v1_x, card_y + 10, 2, card_h - 20)
  set_visible(slot.vline_1, true)

  -- 列 2：状态区（8px 细进度条 + 左置图标 + 右置百分比；下行维护费）
  local bar_x = layout.col_metric_x + 22
  local bar_w = 144
  local bar_h = 8
  local pct_x = bar_x + bar_w + 6
  local pct_w = 38
  local function place_slim_bar(bg, fill, txt, row_y, pct, fill_img)
    local p = tonumber(pct) or 0
    if p < 0 then p = 0 end
    if p > 100 then p = 100 end
    local by = row_y + 5
    place(bg, bar_x, by, bar_w, bar_h)
    set_visible(bg, true)
    local fw = math.floor((bar_w - 2) * p / 100)
    if p > 0 and fw < 1 then fw = 1 end
    if fw < 0 then fw = 0 end
    place(fill, bar_x + 1, by + 1, fw, bar_h - 2)
    if type(fill_img) == "string" and fill_img ~= "" then
      set_image(fill, fill_img)
    end
    set_visible(fill, fw > 0)
    place(txt, pct_x, row_y, pct_w, 18)
    set_text(txt, fmt_int(p) .. "%")
    set_visible(txt, true)
  end

  -- HP 行
  local hp_y = card_y + 24
  local hp_val = tonumber(force.hp_percent) or 0
  place(slot.ic_hp, layout.col_metric_x, hp_y + 2, 14, 14)
  set_image(slot.ic_hp, ICON.HP)
  set_visible(slot.ic_hp, true)
  set_visible(slot.lbl_hp, false)
  place_slim_bar(slot.bar_hp_bg, slot.bar_hp_fill, slot.bar_hp_text, hp_y, hp_val,
    hp_val < 80 and ICON.BAR_HP_MID or ICON.BAR_HP_FULL)

  -- 行动力行
  local ap_y = card_y + 54
  place(slot.ic_move, layout.col_metric_x, ap_y + 2, 14, 14)
  set_image(slot.ic_move, ICON.AP)
  set_visible(slot.ic_move, true)
  set_visible(slot.lbl_move, false)
  place_slim_bar(slot.bar_ap_bg, slot.bar_ap_fill, slot.bar_ap_text, ap_y, force.ap_percent)

  -- 维护费行
  local upk_y = card_y + 84
  place(slot.ic_upkeep, layout.col_metric_x, upk_y + 2, 14, 14)
  set_image(slot.ic_upkeep, ICON.INCOME)
  set_visible(slot.ic_upkeep, true)
  if valid(slot.lbl_upkeep_tag) then
    place(slot.lbl_upkeep_tag, layout.col_metric_x + 22, upk_y, 76, 18)
    set_text(slot.lbl_upkeep_tag, T("lbl_upkeep_word"))
    set_visible(slot.lbl_upkeep_tag, true)
  end
  place(slot.lbl_upkeep, layout.col_metric_x + 100, upk_y, 110, 18)
  set_text(slot.lbl_upkeep, fmt_thousands(force.upkeep))
  set_visible(slot.lbl_upkeep, true)

  -- 成员卡/散列卡均不显示指令状态（仅在军团行显示）
  set_text(slot.status, "")
  set_visible(slot.status, false)

  -- 渐隐竖线 2
  place(slot.vline_left, layout.col_v2_x, card_y + 10, 2, card_h - 20)
  set_visible(slot.vline_left, true)

  -- 列 3：暗凹兵牌托盘底槽（299×119）+ 2×10 真实游戏兵牌（26×54，间距 3，无星星符号）
  local tray_x = layout.col_tray_x
  local tray_y = card_y + math.floor((card_h - UNIT_CARD.TRAY_H) / 2)
  if valid(slot.unit_tray) then
    place(slot.unit_tray, tray_x, tray_y, UNIT_CARD.TRAY_W, UNIT_CARD.TRAY_H)
    set_image(slot.unit_tray, ICON.UNIT_TRAY)
    set_visible(slot.unit_tray, true)
  end
  local unit_area_x = tray_x + UNIT_CARD.PAD_X
  local unit_area_y = tray_y + UNIT_CARD.PAD_Y
  local unit_cards = resolve_unit_cards(force)
  local unit_icons = slot.unit_icons
  if type(unit_icons) ~= "table" then
    unit_icons = {}
    slot.unit_icons = unit_icons
  end
  local unit_turns = slot.unit_turns
  if type(unit_turns) ~= "table" then
    unit_turns = {}
    slot.unit_turns = unit_turns
  end
  local shown_units = 0
  for i = 1, #unit_cards do
    if i > UNIT_CARD.MAX then
      break
    end
    local card = unit_cards[i]
    local col = (i - 1) % UNIT_CARD.COLS
    local row = math.floor((i - 1) / UNIT_CARD.COLS)
    local ux = unit_area_x + col * (UNIT_CARD.CELL_W + UNIT_CARD.GAP)
    local uy = unit_area_y + row * (UNIT_CARD.CELL_H + UNIT_CARD.GAP)
    local comp = unit_icons[i]
    if comp == nil then
      local prefix = slot.prefix or "member"
      local index = slot.index or 0
      local uc_parent = valid(slot.container) and slot.container or list_parent()
      comp = make(uc_parent, prefix .. "_row_" .. index .. "_uc_" .. i, TPL.UNIT_CARD)
      bump_priority(comp, 123)
      set_visible(comp, false)
      unit_icons[i] = comp
    end
    if valid(comp) then
      pcall(function()
        comp:SetState(card.recruiting and "queued" or "active")
      end)
      place(comp, ux, uy, UNIT_CARD.CELL_W, UNIT_CARD.CELL_H)
      set_image(comp, card.path)
      set_visible(comp, true)
    end
    local tcomp = unit_turns[i]
    if card.recruiting then
      if tcomp == nil then
        local prefix = slot.prefix or "member"
        local index = slot.index or 0
        local uc_parent = valid(slot.container) and slot.container or list_parent()
        tcomp = make(uc_parent, prefix .. "_row_" .. index .. "_ut_" .. i, TPL.UNIT_CARD_TURNS)
        bump_priority(tcomp, 124)
        set_visible(tcomp, false)
        unit_turns[i] = tcomp
      end
      if valid(tcomp) then
        local turns_num = tonumber(card.turns) or 1
        local tstate = (turns_num <= 1) and "queued" or "not_queued"
        pcall(function()
          tcomp:SetState(tstate)
        end)
        place(tcomp, ux, uy + UNIT_CARD.TURNS_Y_OFF, UNIT_CARD.TURNS_W, UNIT_CARD.TURNS_H)
        set_text(tcomp, tostring(turns_num))
        set_visible(tcomp, true)
      end
    elseif valid(tcomp) then
      set_visible(tcomp, false)
    end
    shown_units = i
  end
  for i = shown_units + 1, #unit_icons do
    if valid(unit_icons[i]) then
      set_visible(unit_icons[i], false)
    end
  end
  for i = shown_units + 1, #unit_turns do
    if valid(unit_turns[i]) then
      set_visible(unit_turns[i], false)
    end
  end

  -- 渐隐竖线 3
  place(slot.vline_right, layout.col_v3_x, card_y + 10, 2, card_h - 20)
  set_visible(slot.vline_right, true)

  -- 列 4：紧凑右侧垂直三按钮（上：准星定位 btn_2 / 中：齿轮军队管理 btn_5 / 下：三点更多 btn_4）
  local act_w, act_h = 28, 28
  local act_gap = 7
  local act_y0 = card_y + math.floor((card_h - (act_h * 3 + act_gap * 2)) / 2)

  local function place_card_button(idx, bx, by, spec)
    local b = slot.buttons[idx]
    local bi = slot.button_icons and slot.button_icons[idx] or nil
    if not valid(b) then
      return
    end
    local bw = spec.w or act_w
    local bh = spec.h or act_h
    local is_visible = spec.visible ~= false
    place(b, bx, by, bw, bh)
    set_text(b, spec.text or "")
    set_tooltip(b, spec.tip or spec.text or "")
    set_btn_disabled(b, false)
    set_visible(b, is_visible)
    if valid(bi) then
      if is_visible and type(spec.icon) == "string" and spec.icon ~= "" then
        local iw = spec.icon_w or 16
        local ih = spec.icon_h or 16
        place(bi, bx + math.floor((bw - iw) / 2), by + math.floor((bh - ih) / 2), iw, ih)
        set_image(bi, spec.icon)
        set_visible(bi, true)
      else
        set_visible(bi, false)
      end
    end
    local bid = slot.button_ids[idx]
    if is_visible and bid ~= nil and spec.action ~= nil then
      panel_clicks[bid] = spec.action
      button_rects[bid] = { x = bx, y = by, w = bw, h = bh }
      button_uics[bid] = b
    end
  end

  -- 槽位 1/3 旧动作占位固定隐藏
  place_card_button(1, card_x, card_y, { visible = false, text = "", tip = "", w = 1, h = 1 })
  place_card_button(3, card_x, card_y, { visible = false, text = "", tip = "", w = 1, h = 1 })

  -- 槽位 2（上）：准星定位
  place_card_button(2, layout.col_ops_x, act_y0, {
    w = act_w,
    h = act_h,
    text = "",
    tip = T("tip_locate"),
    icon = ICON.LOCATE,
    icon_w = 16,
    icon_h = 16,
    action = { type = "locate", force = force },
  })

  -- 槽位 5（中）：齿轮军队管理
  local ops_bid = slot.button_ids[5]
  local ops_action = {
    type = "open_force_ops",
    mf_cqi = force.mf_cqi,
    char_cqi = char_cqi,
    force_name = force.leader_name,
    button_id = ops_bid,
    is_leader = is_leader,
    is_unassigned = is_unassigned,
  }
  if not is_unassigned and legion ~= nil then
    ops_action.legion_id = legion.id
  end
  place_card_button(5, layout.col_ops_x, act_y0 + act_h + act_gap, {
    w = act_w,
    h = act_h,
    text = "",
    tip = T("tip_force_ops"),
    icon = ICON.FORCE_OPS,
    icon_w = 16,
    icon_h = 16,
    action = ops_action,
  })

  -- 槽位 4（下）：三点更多操作
  local more_bid = slot.button_ids[4]
  local more_action = {
    type = "open_member_more",
    mf_cqi = force.mf_cqi,
    char_cqi = char_cqi,
    force_name = force.leader_name,
    button_id = more_bid,
  }
  if not is_unassigned and legion ~= nil then
    more_action.legion_id = legion.id
  end
  place_card_button(4, layout.col_ops_x, act_y0 + (act_h + act_gap) * 2, {
    w = act_w,
    h = act_h,
    text = "",
    tip = T("tip_member_more"),
    icon = ICON.MORE,
    icon_w = 16,
    icon_h = 16,
    action = more_action,
  })
end

local function sort_forces(list)
  if type(list) ~= "table" or #list <= 1 or sort_mode == "none" then
    return list
  end
  local copy = {}
  for i = 1, #list do
    copy[i] = list[i]
  end
  if sort_mode == "name" then
    table.sort(copy, function(a, b)
      local fa = type(a) == "table" and tostring(a.leader_name or "") or ""
      local fb = type(b) == "table" and tostring(b.leader_name or "") or ""
      local _, na = split_leader_title(fa)
      local _, nb = split_leader_title(fb)
      if na ~= nb then
        return na < nb
      end
      if fa ~= fb then
        return fa < fb
      end
      return (tonumber(a and a.mf_cqi) or 0) < (tonumber(b and b.mf_cqi) or 0)
    end)
  elseif sort_mode == "upkeep" then
    table.sort(copy, function(a, b)
      local ua = tonumber(a and a.upkeep) or 0
      local ub = tonumber(b and b.upkeep) or 0
      if ua ~= ub then
        return ua > ub
      end
      return (tonumber(a and a.mf_cqi) or 0) < (tonumber(b and b.mf_cqi) or 0)
    end)
  elseif sort_mode == "units" then
    table.sort(copy, function(a, b)
      local ca = tonumber(a and a.unit_count) or 0
      local cb = tonumber(b and b.unit_count) or 0
      if ca ~= cb then
        return ca > cb
      end
      return (tonumber(a and a.mf_cqi) or 0) < (tonumber(b and b.mf_cqi) or 0)
    end)
  end
  return copy
end

local function build_panel_items()
  local items = {}
  local legions = (type(snapshot) == "table" and type(snapshot.legions) == "table") and snapshot.legions or {}
  local unassigned = (type(snapshot) == "table" and type(snapshot.unassigned) == "table") and snapshot.unassigned or {}

  items[#items + 1] = {
    kind = "section",
    text = T("section_legions_title"),
    count = #legions,
    height = ITEM_H_SECTION,
  }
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
        local ordered_members = sort_forces(legion.members)
        for j = 1, #ordered_members do
          local member = ordered_members[j]
          if type(member) == "table" then
            items[#items + 1] = {
              kind = "member",
              legion = legion,
              force = member,
              is_leader = (member.mf_cqi == legion.leader_mf_cqi),
              is_last_member = (j == #ordered_members),
              height = ITEM_H_MEMBER,
            }
          end
        end
      end
    end
  end
  items[#items + 1] = { kind = "divider", height = ITEM_H_DIVIDER }
  items[#items + 1] = {
    kind = "section",
    text = T("section_unassigned_title"),
    count = #unassigned,
    collapsible = true,
    expanded = unassigned_expanded == true,
    height = ITEM_H_SECTION,
  }
  if unassigned_expanded == true then
    local ordered_unassigned = sort_forces(unassigned)
    for i = 1, #ordered_unassigned do
      local force = ordered_unassigned[i]
      if type(force) == "table" then
        items[#items + 1] = { kind = "unassigned", force = force, height = ITEM_H_UNASSIGNED }
      end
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

function RENDER.copy_map(src)
  local out = {}
  if type(src) == "table" then
    for k, v in pairs(src) do
      out[k] = v
    end
  end
  return out
end

function RENDER.row_key(it)
  if type(it) ~= "table" then
    return nil
  end
  if it.kind == "legion" and type(it.legion) == "table" then
    return "legion:" .. tostring(it.legion.id)
  end
  if it.kind == "member" and type(it.force) == "table" then
    local lid = type(it.legion) == "table" and it.legion.id or 0
    return "member:" .. tostring(it.force.mf_cqi) .. ":" .. tostring(lid)
  end
  if it.kind == "unassigned" and type(it.force) == "table" then
    return "unassigned:" .. tostring(it.force.mf_cqi)
  end
  return nil
end

function RENDER.apply_status_footer(panel_x, panel_y, panel_w, panel_h)
  if widgets == nil then
    return
  end
  local footer_h = 42
  local footer_y = panel_y + panel_h - footer_h - 1
  set_visible(widgets.prev_btn, false)
  set_visible(widgets.page_label, false)
  set_visible(widgets.next_btn, false)
  local dot_x = panel_x + 20
  local has_status = type(status_text) == "string" and status_text ~= ""
  if valid(widgets.status_dot) then
    place(widgets.status_dot, dot_x, footer_y + 17, 8, 8)
    set_image(widgets.status_dot, ICON.DOT_GREEN)
    set_visible(widgets.status_dot, has_status)
  end
  local status_x = dot_x + 14
  local status_w = panel_x + panel_w - 20 - status_x
  place(widgets.status_label, status_x, footer_y + 11, status_w, 20)
  set_text(widgets.status_label, status_text or "")
  set_visible(widgets.status_label, true)
end

function RENDER.log_debug_state(tag)
  if not debug_enabled() then
    return
  end
  file_log("---- debug state: " .. tostring(tag) .. " ----")
  file_log("panel_open=" .. tostring(panel_open) .. " snapshot_dirty=" .. tostring(snapshot_dirty)
    .. " panel_valid=" .. tostring(valid(panel)) .. " widgets=" .. tostring(widgets ~= nil))
  local cache = RENDER.last_render_cache
  if type(cache) == "table" then
    local row_count = 0
    for key, rec in pairs(cache.rows or {}) do
      row_count = row_count + 1
      local row_ok = rec.slot ~= nil and valid(rec.slot.row)
      local cont_ok = rec.slot ~= nil and valid(rec.slot.container)
      file_log("  row key=" .. tostring(key)
        .. " kind=" .. tostring(rec.kind)
        .. " card_y=" .. tostring(rec.card_y)
        .. " row_offset=" .. tostring(rec.row_offset)
        .. " row_valid=" .. tostring(row_ok)
        .. " row_vis=" .. tostring(row_ok and read_method(rec.slot.row, "Visible", nil) or nil)
        .. " cont_valid=" .. tostring(cont_ok)
        .. " cont_vis=" .. tostring(cont_ok and read_method(rec.slot.container, "Visible", nil) or nil))
    end
    local lay = type(cache.layout) == "table" and cache.layout or {}
    file_log("  cache rows=" .. tostring(row_count)
      .. " list_y=" .. tostring(lay.list_y)
      .. " list_box_y=" .. tostring(lay.list_box_y)
      .. " max_scroll=" .. tostring(lay.max_scroll)
      .. " panel=" .. tostring(lay.panel_x) .. "," .. tostring(lay.panel_y)
      .. "," .. tostring(lay.panel_w) .. "," .. tostring(lay.panel_h))
  else
    file_log("  cache=nil")
  end
  if widgets ~= nil and valid(widgets.list_box) then
    local ok_pos, px, py = pcall(function()
      return widgets.list_box:Position()
    end)
    file_log("  runtime list_box pos ok=" .. tostring(ok_pos) .. " x=" .. tostring(px) .. " y=" .. tostring(py)
      .. " vis=" .. tostring(read_method(widgets.list_box, "Visible", nil)))
  end
  local ok_items, items = pcall(build_panel_items)
  if ok_items and type(items) == "table" then
    file_log("  current items=" .. tostring(#items))
    for i = 1, #items do
      local it = items[i]
      file_log("    item " .. tostring(i) .. " kind=" .. tostring(it.kind)
        .. " key=" .. tostring(RENDER.row_key(it))
        .. " h=" .. tostring(it.height)
        .. " exp=" .. tostring(it.expanded))
    end
  end
  if type(RENDER.log_runtime_geometry) == "function" then
    RENDER.log_runtime_geometry("debug_state_" .. tostring(tag))
  end
end

function RENDER.log_runtime_geometry(tag)
  if not debug_enabled() then
    return
  end
  local function desc(name, uic)
    if not valid(uic) then
      file_log("  geo " .. name .. " invalid")
      return
    end
    local px, py = get_position(uic)
    local w = read_method(uic, "Width", nil)
    local h = read_method(uic, "Height", nil)
    local v = read_method(uic, "Visible", nil)
    local uid_str = read_method(uic, "Id", nil)
    local pri = read_method(uic, "Priority", nil)
    local st = read_method(uic, "CurrentState", nil)
    local img0 = nil
    local ok_i0, p0 = pcall(function()
      return uic:GetImagePath(0)
    end)
    if ok_i0 and type(p0) == "string" and p0 ~= "" then
      img0 = p0
    end
    local img1 = nil
    local ok_i1, p1 = pcall(function()
      return uic:GetImagePath(1)
    end)
    if ok_i1 and type(p1) == "string" and p1 ~= "" then
      img1 = p1
    end
    file_log("  geo " .. name .. " id=" .. tostring(uid_str)
      .. " pos=" .. tostring(px) .. "," .. tostring(py)
      .. " size=" .. tostring(w) .. "x" .. tostring(h)
      .. " vis=" .. tostring(v)
      .. " pri=" .. tostring(pri)
      .. " st=" .. tostring(st)
      .. (img0 ~= nil and (" img0=" .. img0) or "")
      .. (img1 ~= nil and (" img1=" .. img1) or ""))
  end
  local rx, ry, rw, rh = get_root_geometry()
  file_log("  geo [" .. tostring(tag) .. "] root_geo=" .. tostring(rx) .. "," .. tostring(ry)
    .. "," .. tostring(rw) .. "," .. tostring(rh))
  desc("root", get_root())
  desc("panel", panel)
  if valid(panel) then
    local ok_p, parent = pcall(function()
      return panel:Parent()
    end)
    if ok_p and parent ~= nil then
      desc("panel_parent", parent)
    end
  end
  if widgets ~= nil then
    desc("header_bg", widgets.header_bg)
    desc("scroll_list", widgets.scroll_list)
    desc("list_clip", widgets.list_clip)
    desc("list_box", widgets.list_box)
    desc("vslider", widgets.vslider)
  end
  local cache = RENDER.last_render_cache
  if type(cache) == "table" then
    for key, rec in pairs(cache.rows or {}) do
      if type(rec) == "table" and type(rec.slot) == "table" then
        desc("row[" .. tostring(key) .. "].container", rec.slot.container)
        desc("row[" .. tostring(key) .. "].row", rec.slot.row)
      end
    end
  end
end

function RENDER.log_panel_size(tag)
  if not debug_enabled() then
    return
  end
  local function sz(name, uic)
    if not valid(uic) then
      return name .. "=invalid"
    end
    local px, py = get_position(uic)
    local w = read_method(uic, "Width", nil)
    local h = read_method(uic, "Height", nil)
    return name .. "(" .. tostring(px) .. "," .. tostring(py) .. "," .. tostring(w) .. "x" .. tostring(h) .. ")"
  end
  local rx, ry, rw, rh = get_root_geometry()
  local parts = {
    "size[" .. tostring(tag) .. "]",
    "root(" .. tostring(rx) .. "," .. tostring(ry) .. "," .. tostring(rw) .. "x" .. tostring(rh) .. ")",
    sz("panel", panel),
  }
  if widgets ~= nil then
    parts[#parts + 1] = sz("header", widgets.header_bg)
    parts[#parts + 1] = sz("scroll", widgets.scroll_list)
    parts[#parts + 1] = sz("clip", widgets.list_clip)
    parts[#parts + 1] = sz("list", widgets.list_box)
    parts[#parts + 1] = sz("vslider", widgets.vslider)
  end
  file_log(table.concat(parts, " "))
end

function RENDER.toggle_debug()
  local new_on = not debug_enabled()
  if new_on then
    rawset(_G, "LEGION_MANAGER_DEBUG_LOG", true)
    file_log("===== debug logging enabled =====")
    RENDER.log_debug_state("toggle_on")
  else
    file_log("===== debug logging disabled =====")
    rawset(_G, "LEGION_MANAGER_DEBUG_LOG", false)
  end
end

function RENDER.render_legion_row(slot, legion, expanded, card_y, layout)
  local list_x = layout.list_x
  local list_w = layout.list_w
  local content_right = layout.content_right
  local card_h = 48
    local specs = {
      {
        w = 28,
        text = "",
        icon = ICON.COMMAND,
        icon_w = 16,
        icon_h = 16,
        tip = T("tip_directive_legion"),
        action = {
          type = "open_directive_legion",
          legion_id = legion.id,
          button_id = slot.button_ids[1],
        },
      },
      {
        w = 28,
        text = "",
        icon = ICON.RENAME,
        icon_w = 15,
        icon_h = 15,
        tip = T("tip_rename"),
        action = { type = "open_rename", legion_id = legion.id, name = legion.name },
      },
      {
        w = 28,
        text = "",
        icon = ICON.DELETE,
        icon_w = 15,
        icon_h = 15,
        tip = T("tip_delete"),
        action = { type = "delete_legion", legion_id = legion.id, name = legion.name },
      },
      {
        w = 68,
        text = combat_style_short_text(legion.combat_style),
        tip = T("tip_combat_style", combat_style_full_text(legion.combat_style)),
        action = {
          type = "open_combat_style",
          legion_id = legion.id,
          button_id = slot.button_ids[4],
        },
      },
    }
    place(slot.row, list_x, card_y, list_w, card_h)
    set_text(slot.row, "")
    set_tooltip(slot.row, T("tip_expand"))
    set_visible(slot.row, true)
    if slot.row_id ~= "" then
      panel_clicks[slot.row_id] = { type = "toggle_expand", legion_id = legion.id }
    end

    -- 左段：折叠折角 + 暗框战旗 + 军团名 + 姿态小胶囊 + 指令胶囊
    place(slot.arrow, list_x + 14, card_y + 17, 14, 14)
    set_image(slot.arrow, expanded and ICON.CHEVRON_DOWN or ICON.CHEVRON_RIGHT)
    set_visible(slot.arrow, true)

    if valid(slot.banner_box) then
      place(slot.banner_box, list_x + 36, card_y + 9, 30, 30)
      set_image(slot.banner_box, ICON.BANNER_BOX)
      set_visible(slot.banner_box, true)
    end
    place(slot.banner, list_x + 43, card_y + 16, 16, 16)
    set_image(slot.banner, ICON.BANNER_LINE)
    set_visible(slot.banner, true)

    local info_x = list_x + 78
    local legion_name = tostring(legion.name or "")
    local leader_stance = legion.leader_stance
    if (type(leader_stance) ~= "string" or leader_stance == "")
      and type(legion.leader) == "table" then
      leader_stance = legion.leader.stance
    end
    local stance_str = stance_text(leader_stance)
    local name_w = math.min(180, math.max(30, estimate_text_px(legion_name, 15) + 8))
    place(slot.title, info_x, card_y + 13, name_w, 22)
    set_text(slot.title, legion_name)
    set_visible(slot.title, true)

    local stance_x = info_x + name_w + 6
    local stance_w = math.max(38, estimate_text_px(stance_str, 11) + 14)
    if valid(slot.stance_pill) then
      place(slot.stance_pill, stance_x, card_y + 14, stance_w, 20)
      set_text(slot.stance_pill, stance_str)
      set_visible(slot.stance_pill, true)
    end

    -- 中段汇总基准 X（与多军团严格对齐，与右侧操作按钮留足缓冲）
    local summary_x = list_x + 540
    local legion_directive = legion.directive
    local legion_mode = type(legion_directive) == "table" and legion_directive.mode or "none"
    local status_cmd = directive_text(legion_directive)
    if legion_mode == "none" and (tonumber(legion.force_count) or 0) >= 2 then
      status_cmd = T("dir_follow")
    end
    local status_x = stance_x + stance_w + 8
    local status_max_w = math.max(64, summary_x - 14 - status_x)
    local status_w = math.min(status_max_w, math.max(58, estimate_text_px(status_cmd, 12) + 22))
    place(slot.status, status_x, card_y + 13, status_w, 22)
    set_text(slot.status, status_cmd)
    set_visible(slot.status, true)

    -- 中段：横向排开 军队数 / 总兵队 / 总维护费
    place(slot.ic_army, summary_x, card_y + 20, 8, 8)
    set_image(slot.ic_army, ICON.DOT_RED)
    set_visible(slot.ic_army, true)
    place(slot.lbl_army, summary_x + 14, card_y + 14, 54, 20)
    set_text(slot.lbl_army, T("lbl_forces", fmt_int(legion.force_count)))
    set_visible(slot.lbl_army, true)

    local sum_units_x = summary_x + 72
    place(slot.ic_units, sum_units_x, card_y + 17, 14, 14)
    set_image(slot.ic_units, ICON.SHIELD)
    set_visible(slot.ic_units, true)
    place(slot.lbl_units, sum_units_x + 18, card_y + 14, 54, 20)
    set_text(slot.lbl_units, T("lbl_units", fmt_int(legion.total_unit_count)))
    set_visible(slot.lbl_units, true)

    local sum_upk_x = sum_units_x + 72
    place(slot.ic_upkeep, sum_upk_x, card_y + 17, 14, 14)
    set_image(slot.ic_upkeep, ICON.INCOME)
    set_visible(slot.ic_upkeep, true)
    place(slot.lbl_upkeep, sum_upk_x + 18, card_y + 14, 60, 20)
    set_text(slot.lbl_upkeep, fmt_thousands(legion.total_upkeep))
    set_visible(slot.lbl_upkeep, true)

    -- 右段：3 个 28×28 幽灵图标按钮 + 最右侧作战风格按钮
    layout_buttons(slot, specs, content_right, card_y + 10, 28, panel_clicks)
end

local schedule_geometry_guard
local geometry_fix_count = 0

local function render_panel()
  if not valid(panel) or widgets == nil then
    return
  end
  RENDER.gen = (tonumber(RENDER.gen) or 0) + 1
  local render_gen = RENDER.gen
  RENDER.last_render_cache = nil
  local rx, ry, rw, rh = get_root_geometry()
  local panel_w = 1020
  local top_margin = 52
  local bottom_reserve = 265
  local avail_h = rh - top_margin - bottom_reserve
  local panel_h = math.floor(math.min(760, math.max(400, avail_h)))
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
  -- 面板尽量居中偏下，紧贴底部原生军队详情栏上方（不遮挡底部详情栏）
  local panel_y = ry + rh - bottom_reserve - panel_h
  if panel_y < ry + top_margin then
    panel_y = ry + top_margin
  end
  place(panel, panel_x, panel_y, panel_w, panel_h)
  set_visible(panel, true)
  RENDER.log_panel_size("full_after_place_panel")

  panel_clicks = {}
  button_rects = {}
  button_uics = {}

  -- 1. 通栏顶栏（50px 高，底衬原版顶部流动烟雾动画 + 半透明暗金底与渐隐金线）
  local top_bar_h = 50
  if valid(widgets.header_smoke) then
    place(widgets.header_smoke, panel_x + 2, panel_y + 2, panel_w - 4, 180)
    set_visible(widgets.header_smoke, true)
  end
  place(widgets.header_bg, panel_x + 1, panel_y + 1, panel_w - 2, top_bar_h)
  set_text(widgets.header_bg, "")
  set_visible(widgets.header_bg, true)

  local top_y = panel_y + 10
  local top_h = 30
  local close_w = 30
  local close_x = panel_x + panel_w - 18 - close_w
  place(widgets.close_btn, close_x, top_y, close_w, top_h)
  set_text(widgets.close_btn, "")
  set_tooltip(widgets.close_btn, T("close_tip"))
  set_btn_disabled(widgets.close_btn, false)
  set_visible(widgets.close_btn, true)
  if valid(widgets.close_btn_icon) then
    place(widgets.close_btn_icon, close_x + 8, top_y + 8, 14, 14)
    set_image(widgets.close_btn_icon, ICON.CLOSE)
    set_visible(widgets.close_btn_icon, true)
  end

  local refresh_w = 30
  local refresh_x = close_x - 8 - refresh_w
  place(widgets.refresh_btn, refresh_x, top_y, refresh_w, top_h)
  set_text(widgets.refresh_btn, "")
  set_tooltip(widgets.refresh_btn, T("refresh_tip"))
  set_btn_disabled(widgets.refresh_btn, false)
  set_visible(widgets.refresh_btn, true)
  if valid(widgets.refresh_btn_icon) then
    place(widgets.refresh_btn_icon, refresh_x + 7, top_y + 7, 16, 16)
    set_image(widgets.refresh_btn_icon, ICON.REFRESH)
    set_visible(widgets.refresh_btn_icon, true)
  end

  local debug_w = 30
  local debug_x = refresh_x - 8 - debug_w
  place(widgets.debug_btn, debug_x, top_y, debug_w, top_h)
  set_text(widgets.debug_btn, "")
  set_tooltip(widgets.debug_btn, T("debug_tip"))
  set_btn_disabled(widgets.debug_btn, false)
  set_visible(widgets.debug_btn, true)
  if valid(widgets.debug_btn_icon) then
    place(widgets.debug_btn_icon, debug_x + 7, top_y + 7, 16, 16)
    set_image(widgets.debug_btn_icon, debug_enabled() and ICON.DEBUG_ON or ICON.DEBUG)
    set_visible(widgets.debug_btn_icon, true)
  end

  local sort_w = 30
  local sort_x = debug_x - 8 - sort_w
  if valid(widgets.sort_btn) then
    place(widgets.sort_btn, sort_x, top_y, sort_w, top_h)
    set_text(widgets.sort_btn, "")
    set_tooltip(widgets.sort_btn, T("sort_tip"))
    set_btn_disabled(widgets.sort_btn, false)
    set_visible(widgets.sort_btn, true)
    panel_clicks[ID_SORT_BTN] = { type = "open_sort_menu", button_id = ID_SORT_BTN }
    button_rects[ID_SORT_BTN] = { x = sort_x, y = top_y, w = sort_w, h = top_h }
    button_uics[ID_SORT_BTN] = widgets.sort_btn
  end
  if valid(widgets.sort_btn_icon) then
    place(widgets.sort_btn_icon, sort_x + 7, top_y + 7, 16, 16)
    set_image(widgets.sort_btn_icon, ICON.SORT)
    set_visible(widgets.sort_btn_icon, true)
  end

  local new_w = 30
  local new_x = sort_x - 8 - new_w
  place(widgets.new_btn, new_x, top_y, new_w, top_h)
  set_text(widgets.new_btn, "")
  set_tooltip(widgets.new_btn, T("new_tip"))
  set_btn_disabled(widgets.new_btn, false)
  set_visible(widgets.new_btn, true)
  if valid(widgets.new_btn_icon) then
    place(widgets.new_btn_icon, new_x + 7, top_y + 7, 16, 16)
    set_image(widgets.new_btn_icon, ICON.NEW_LEGION)
    set_visible(widgets.new_btn_icon, true)
  end

  local stop_w = 64
  local stop_x = new_x - 8 - stop_w
  local busy = orders_busy()
  place(widgets.stop_btn, stop_x, top_y, stop_w, top_h)
  set_text(widgets.stop_btn, T("stop_btn"))
  set_tooltip(widgets.stop_btn, T("stop_tip"))
  set_btn_disabled(widgets.stop_btn, not busy)
  set_visible(widgets.stop_btn, busy)

  if valid(widgets.header_banner) then
    place(widgets.header_banner, panel_x + 20, panel_y + 16, 18, 18)
    set_image(widgets.header_banner, ICON.BANNER_LINE)
    set_visible(widgets.header_banner, true)
  end
  local title_str = T("title")
  local title_x = panel_x + 44
  local title_w = math.max(80, estimate_text_px(title_str, 16) + 12)
  place(widgets.title, title_x, panel_y + 12, title_w, 26)
  set_text(widgets.title, title_str)
  set_visible(widgets.title, true)

  local total_forces, total_upkeep = compute_snapshot_totals()
  local sep_x = title_x + title_w + 8
  if valid(widgets.header_sep) then
    place(widgets.header_sep, sep_x, panel_y + 16, 2, 18)
    set_visible(widgets.header_sep, true)
  end
  if valid(widgets.header_summary) then
    local sum_x = sep_x + 12
    local sum_max_right = (busy and stop_x or new_x) - 12
    local sum_w = math.max(120, sum_max_right - sum_x)
    place(widgets.header_summary, sum_x, panel_y + 15, sum_w, 20)
    set_text(widgets.header_summary, T("header_summary", total_forces, fmt_thousands(total_upkeep)))
    set_visible(widgets.header_summary, true)
  end

  -- 2. 原生 Listview 滚动列表区（取消分页，全部条目铺入 list_box，右侧 vslider 滚动）
  local list_top_pad = 12
  local bottom_bar_h = 44
  local list_x = panel_x + 20
  local list_y = panel_y + top_bar_h + list_top_pad
  local list_w = 960
  local scroll_w = list_w + 24
  local list_h = panel_h - top_bar_h - list_top_pad - bottom_bar_h - 6
  if list_h < 60 then
    list_h = 60
  end

  local items = build_panel_items()
  local total_h = 0
  for i = 1, #items do
    total_h = total_h + (tonumber(items[i].height) or 0)
  end
  total_h = total_h + 6
  local page_items = items

  local max_scroll = math.max(0, total_h - list_h)
  if valid(widgets.scroll_list) then
    place(widgets.scroll_list, list_x, list_y, scroll_w, list_h)
    set_visible(widgets.scroll_list, true)
  end
  if valid(widgets.list_clip) then
    place(widgets.list_clip, list_x, list_y, list_w, list_h)
    set_visible(widgets.list_clip, true)
  end
  if valid(widgets.vslider) then
    local vs_h = math.max(40, list_h - 32)
    place(widgets.vslider, list_x + list_w + 8, list_y + 16, 10, vs_h)
    set_visible(widgets.vslider, max_scroll > 0)
  end

  local base_y = list_y
  if valid(widgets.list_box) then
    local ok_pos, _, cur_lb_y = pcall(function()
      return widgets.list_box:Position()
    end)
    if max_scroll <= 0 then
      base_y = list_y
      if not ok_pos or cur_lb_y ~= list_y then
        pcall(function()
          widgets.list_box:MoveTo(list_x, list_y)
        end)
      end
    elseif ok_pos and type(cur_lb_y) == "number" then
      local clamped_y = cur_lb_y
      if clamped_y > list_y then
        clamped_y = list_y
      elseif clamped_y < list_y - max_scroll then
        clamped_y = list_y - max_scroll
      end
      base_y = clamped_y
      if clamped_y ~= cur_lb_y then
        pcall(function()
          widgets.list_box:MoveTo(list_x, clamped_y)
        end)
      end
    else
      pcall(function()
        widgets.list_box:MoveTo(list_x, list_y)
      end)
    end
    set_visible(widgets.list_box, true)
  end

  hide_panel_slots()
  RENDER.log_panel_size("full_after_hide_slots")
  local y = base_y
  local leg_i, mem_i, una_i, sec_i, div_i = 0, 0, 0, 0, 0
  local content_right = list_x + list_w - 12

  -- 统一四列军队卡片（军团成员与散列军队共用同一套列对齐基准）：
  --   列 1 身份区（头像 + 称号/名字 + 主帅胶囊 + 地区/兵力）；
  --   列 2 状态区（8px 细进度条 + 右置数值 + 维护费）；
  --   列 3 暗凹兵牌托盘（2×10 真实兵牌，无星星装饰）；
  --   列 4 紧凑垂直三按钮（上准星定位 / 中齿轮管理 / 下三点更多）；
  --   点击卡片空白处不做操作、不跳转。
  local col_v1_x = list_x + 258
  local col_metric_x = list_x + 272
  local col_v2_x = list_x + 498
  local col_tray_x = list_x + 550
  local col_v3_x = list_x + 900
  local col_ops_x = list_x + 916
  local layout = {
    list_x = list_x,
    list_w = list_w,
    content_right = content_right,
    col_v1_x = col_v1_x,
    col_metric_x = col_metric_x,
    col_v2_x = col_v2_x,
    col_tray_x = col_tray_x,
    col_v3_x = col_v3_x,
    col_ops_x = col_ops_x,
    panel_x = panel_x,
    panel_y = panel_y,
    panel_w = panel_w,
    panel_h = panel_h,
    list_y = list_y,
    list_box_y = base_y,
    list_h = list_h,
    scroll_w = scroll_w,
    max_scroll = max_scroll,
  }
  local row_records = {}
  file_log("render_panel FULL start items=" .. tostring(#items) .. " busy=" .. tostring(busy)
    .. " geo=" .. tostring(rx) .. "," .. tostring(ry) .. "," .. tostring(rw) .. "," .. tostring(rh))

  -- Pass 1：先构建所有可见项的 row_host 骨架（锁定尺寸、按序 Adopt），再调 list_box:Layout() 让引擎算出真实屏幕坐标
  local row_entries = {}
  local p1_y = base_y
  for ii = 1, #page_items do
    local it = page_items[ii]
    local rec = { it = it, y_fallback = p1_y }
    if it.kind == "section" then
      sec_i = sec_i + 1
      local sec = ensure_section(sec_i)
      rec.sec = sec
      rec.container = type(sec) == "table" and sec.container or nil
    elseif it.kind == "divider" then
      div_i = div_i + 1
      local div = ensure_divider(div_i)
      rec.div = div
      rec.container = div
    elseif it.kind == "legion" then
      leg_i = leg_i + 1
      local slot = ensure_row_slot(widgets.legion_rows, "legion", TPL.ROW, 4, leg_i, {
        [1] = TPL.ICON_BUTTON,
        [2] = TPL.ICON_BUTTON,
        [3] = TPL.ICON_BUTTON,
        [4] = TPL.BUTTON,
      })
      rec.slot = slot
      rec.idx = leg_i
      rec.container = slot ~= nil and slot.container or nil
    elseif it.kind == "member" then
      mem_i = mem_i + 1
      local slot = ensure_row_slot(widgets.member_rows, "member", TPL.SUBROW, 5, mem_i, CARD_ROW_BUTTON_TEMPLATES)
      rec.slot = slot
      rec.idx = mem_i
      rec.container = slot ~= nil and slot.container or nil
    elseif it.kind == "unassigned" then
      una_i = una_i + 1
      local slot = ensure_row_slot(widgets.unassigned_rows, "unassigned", TPL.SUBROW, 5, una_i, CARD_ROW_BUTTON_TEMPLATES)
      rec.slot = slot
      rec.idx = una_i
      rec.container = slot ~= nil and slot.container or nil
    end
    if valid(rec.container) then
      place_row_host(rec.container, list_x, p1_y, list_w, it.height)
      set_visible(rec.container, true)
      adopt_into_list(rec.container)
    end
    row_entries[ii] = rec
    p1_y = p1_y + it.height
  end
  if valid(widgets.list_box) then
    pcall(function()
      widgets.list_box:SetCanResizeWidth(false)
      widgets.list_box:SetCanResizeHeight(true)
      widgets.list_box:Layout()
    end)
  end
  RENDER.log_panel_size("full_after_pass1_layout")

  -- Pass 2：按引擎 Layout 后每个 row_host 的真实屏幕坐标填充行内控件，与滚动偏移彻底解耦
  for ii = 1, #row_entries do
    local rec = row_entries[ii]
    local it = rec.it
    y = rec.y_fallback
    if valid(rec.container) then
      local ok_rp, _, ry_c = pcall(function()
        return rec.container:Position()
      end)
      if ok_rp and type(ry_c) == "number" then
        y = ry_c
      end
    end
    local ok_item, err_item = xpcall(function()
    if it.kind == "section" then
      local sec = rec.sec
      if type(sec) == "table" and valid(sec.label) then
        local sec_text = tostring(it.text or "")
        local lbl_w = math.max(60, estimate_text_px(sec_text, 14) + 12)
        local is_collapsible = it.collapsible == true
        if valid(sec.diamond) then
          if is_collapsible then
            place(sec.diamond, list_x, y + 8, 12, 12)
            set_image(sec.diamond, it.expanded and ICON.CHEVRON_DOWN or ICON.CHEVRON_RIGHT)
          else
            place(sec.diamond, list_x, y + 10, 8, 8)
            set_image(sec.diamond, ICON.DIAMOND)
          end
          set_visible(sec.diamond, true)
        end
        local lbl_x = is_collapsible and (list_x + 18) or (list_x + 14)
        place(sec.label, lbl_x, y + 3, lbl_w, 22)
        set_text(sec.label, sec_text)
        set_visible(sec.label, true)
        -- 隐藏分组计数胶囊（军团数量与散列计数均不单独成框，保持简洁无遮挡）
        set_visible(sec.count_pill, false)
        if is_collapsible and valid(sec.toggle_btn) then
          local tog_w = lbl_x + lbl_w - list_x + 8
          place(sec.toggle_btn, list_x - 2, y + 2, tog_w, 24)
          set_text(sec.toggle_btn, "")
          set_tooltip(sec.toggle_btn, T("tip_expand_unassigned"))
          set_btn_disabled(sec.toggle_btn, false)
          set_visible(sec.toggle_btn, true)
          if sec.toggle_id ~= nil and sec.toggle_id ~= "" then
            panel_clicks[sec.toggle_id] = { type = "toggle_unassigned" }
          end
        else
          set_visible(sec.toggle_btn, false)
        end
        local line_x = lbl_x + lbl_w + 10
        local line_w = list_x + list_w - line_x
        if valid(sec.line) and line_w > 12 then
          place(sec.line, line_x, y + 13, line_w, 2)
          set_visible(sec.line, true)
        end
      end
    elseif it.kind == "divider" then
      -- 留白容器已在 Pass 1 定位并 Adopt
    elseif it.kind == "legion" then
      local legion = it.legion
      local slot = rec.slot
      if slot ~= nil and valid(slot.row) then
        RENDER.render_legion_row(slot, legion, it.expanded == true, y + 3, layout)
        local key = RENDER.row_key(it)
        if key ~= nil then
          row_records[key] = {
            kind = "legion",
            slot = slot,
            container = rec.container,
            card_y = y + 3,
            row_offset = y - base_y,
            layout = layout,
          }
        end
      else
        log("legion slot invalid! idx=" .. tostring(leg_i) .. " row_valid=" .. tostring(slot ~= nil and valid(slot.row)))
      end
    elseif it.kind == "member" then
      local legion = it.legion
      local force = it.force
      local is_leader = it.is_leader == true
      local slot = rec.slot
      if slot ~= nil and valid(slot.row) then
        RENDER.render_member_card(slot, force, list_x + 16, y + 3, list_w - 16, CARD_H_MEMBER, {
          is_leader = is_leader,
          is_last_member = it.is_last_member == true,
          legion = legion,
        }, layout)
        local key = RENDER.row_key(it)
        if key ~= nil then
          row_records[key] = {
            kind = "member",
            slot = slot,
            container = rec.container,
            card_x = list_x + 16,
            card_y = y + 3,
            row_offset = y - base_y,
            card_w = list_w - 16,
            card_h = CARD_H_MEMBER,
            layout = layout,
          }
        end
      end
    elseif it.kind == "unassigned" then
      local force = it.force
      local slot = rec.slot
      if slot ~= nil and valid(slot.row) then
        RENDER.render_member_card(slot, force, list_x, y + 3, list_w, CARD_H_MEMBER, {
          is_unassigned = true,
          force_name = force.leader_name,
        }, layout)
        local key = RENDER.row_key(it)
        if key ~= nil then
          row_records[key] = {
            kind = "unassigned",
            slot = slot,
            container = rec.container,
            card_x = list_x,
            card_y = y + 3,
            row_offset = y - base_y,
            card_w = list_w,
            card_h = CARD_H_MEMBER,
            layout = layout,
          }
        end
      else
        log("unassigned slot invalid! idx=" .. tostring(rec.idx) .. " row_valid=" .. tostring(slot ~= nil and valid(slot.row)))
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
  end

  RENDER.log_panel_size("full_after_pass2")
  -- 仅由 list_box 原生 LayoutEngine(sizetocontent) 汇总真实高度，并用带 false 的 1px 宽度抖动通知 Listview 刷新 vslider 上限
  local function nudge_scroll_list(tag)
    if not valid(panel) or widgets == nil then
      return
    end
    RENDER.log_panel_size("nudge_start_" .. tostring(tag or "?"))
    if valid(widgets.list_box) then
      pcall(function()
        widgets.list_box:SetCanResizeWidth(false)
        widgets.list_box:SetCanResizeHeight(true)
        widgets.list_box:Layout()
      end)
    end
    if valid(widgets.scroll_list) then
      pcall(function()
        widgets.scroll_list:SetCanResizeWidth(true)
        widgets.scroll_list:SetCanResizeHeight(true)
        widgets.scroll_list:Resize(scroll_w - 1, list_h, false)
        widgets.scroll_list:Resize(scroll_w, list_h, false)
        widgets.scroll_list:Layout()
      end)
    end
    if valid(widgets.list_clip) and (read_method(widgets.list_clip, "Width", 0) ~= list_w or read_method(widgets.list_clip, "Height", 0) ~= list_h) then
      place(widgets.list_clip, list_x, list_y, list_w, list_h)
    end
    if valid(widgets.vslider) then
      local vs_h = math.max(40, list_h - 32)
      if read_method(widgets.vslider, "Height", 0) ~= vs_h then
        place(widgets.vslider, list_x + list_w + 8, list_y + 16, 10, vs_h)
      end
    end
    if valid(widgets.list_box) then
      pcall(function()
        local ok_p, _, cur_y = pcall(function()
          return widgets.list_box:Position()
        end)
        if ok_p and type(cur_y) == "number" then
          if max_scroll <= 0 and cur_y ~= list_y then
            widgets.list_box:MoveTo(list_x, list_y)
          elseif max_scroll > 0 and cur_y < list_y - max_scroll then
            widgets.list_box:MoveTo(list_x, list_y - max_scroll)
          end
        end
      end)
    end
    local lb_h = valid(widgets.list_box) and read_method(widgets.list_box, "Height", -1) or -1
    local lc_h = valid(widgets.list_clip) and read_method(widgets.list_clip, "Height", -1) or -1
    local vs_max, vs_val = "?", "?"
    if valid(widgets.vslider) and type(widgets.vslider.GetProperty) == "function" then
      local ok1, v1 = pcall(function() return widgets.vslider:GetProperty("maxValue") end)
      local ok2, v2 = pcall(function() return widgets.vslider:GetProperty("Value") end)
      if ok1 then vs_max = tostring(v1) end
      if ok2 then vs_val = tostring(v2) end
    end
    file_log("scroll items=" .. tostring(#page_items) .. " total_h=" .. tostring(total_h)
      .. " list_h=" .. tostring(list_h) .. " max_scroll=" .. tostring(max_scroll)
      .. " lb_h=" .. tostring(lb_h) .. " lc_h=" .. tostring(lc_h)
      .. " vs_max=" .. vs_max .. " vs_val=" .. vs_val)
    RENDER.log_panel_size("nudge_end_" .. tostring(tag or "?"))
  end
  nudge_scroll_list("sync")
  local cm = env.cm
  if cm ~= nil and type(cm.real_callback) == "function" then
    pcall(function()
      cm:real_callback(function()
        if panel_open and RENDER.gen == render_gen then
          nudge_scroll_list("async")
        end
      end, 15)
    end)
  end

  -- 3. 底部栏（42px 半透明暗金底 + 底部原版流动烟雾动画 + 顶部渐隐金线）：移除分页按钮，仅保留绿点 + 状态提示
  local footer_h = 42
  local footer_y = panel_y + panel_h - footer_h - 1
  if valid(widgets.footer_smoke) then
    place(widgets.footer_smoke, panel_x + 2, panel_y + panel_h - 182, panel_w - 4, 180)
    set_visible(widgets.footer_smoke, true)
  end
  if valid(widgets.footer_bg) then
    place(widgets.footer_bg, panel_x + 1, footer_y, panel_w - 2, footer_h)
    set_visible(widgets.footer_bg, true)
  end

  RENDER.apply_status_footer(panel_x, panel_y, panel_w, panel_h)

  RENDER.last_render_cache = {
    rows = row_records,
    layout = layout,
    clicks = RENDER.copy_map(panel_clicks),
    rects = RENDER.copy_map(button_rects),
    uics = RENDER.copy_map(button_uics),
  }
  if debug_enabled() then
    local nrows = 0
    for _ in pairs(row_records) do nrows = nrows + 1 end
    file_log("render_panel FULL done rows=" .. tostring(nrows))
  end
  if type(schedule_geometry_guard) == "function" then
    schedule_geometry_guard()
  end
end

-- 高分屏（200% 缩放）下 Listview Layout 后引擎会延迟把面板几何按 0.5 重算：下一帧校验并重排一次
schedule_geometry_guard = function()
  local cm = env.cm
  if cm == nil or type(cm.real_callback) ~= "function" then
    return
  end
  pcall(function()
    cm:real_callback(function()
      if not panel_open or not valid(panel) then
        return
      end
      local cache = RENDER.last_render_cache
      local layout = type(cache) == "table" and cache.layout or nil
      if type(layout) ~= "table" then
        return
      end
      local px, py = get_position(panel)
      local w = tonumber(read_method(panel, "Width", nil)) or 0
      local h = tonumber(read_method(panel, "Height", nil)) or 0
      local exp_x = tonumber(layout.panel_x) or 0
      local exp_y = tonumber(layout.panel_y) or 0
      local exp_w = tonumber(layout.panel_w) or 0
      local exp_h = tonumber(layout.panel_h) or 0
      local mismatch = (w ~= exp_w or h ~= exp_h
        or math.abs(px - exp_x) > 2 or math.abs(py - exp_y) > 2)
      if not mismatch and widgets ~= nil and valid(widgets.scroll_list) then
        local sw = tonumber(read_method(widgets.scroll_list, "Width", nil)) or 0
        local sh = tonumber(read_method(widgets.scroll_list, "Height", nil)) or 0
        local exp_sw = tonumber(layout.scroll_w) or 0
        local exp_lh = tonumber(layout.list_h) or 0
        if exp_sw > 0 and (sw ~= exp_sw or sh ~= exp_lh) then
          mismatch = true
        end
      end
      if not mismatch then
        return
      end
      file_log("geometry guard mismatch panel pos=" .. tostring(px) .. "," .. tostring(py)
        .. " size=" .. tostring(w) .. "x" .. tostring(h)
        .. " expected=" .. tostring(exp_x) .. "," .. tostring(exp_y)
        .. " " .. tostring(exp_w) .. "x" .. tostring(exp_h)
        .. " fix=" .. tostring(geometry_fix_count))
      if geometry_fix_count >= 2 then
        file_log("geometry guard give up")
        return
      end
      geometry_fix_count = geometry_fix_count + 1
      local ok, err = xpcall(render_panel, function(e)
        if type(debug) == "table" and type(debug.traceback) == "function" then
          return debug.traceback(tostring(e), 2)
        end
        return tostring(e)
      end)
      if not ok then
        log("geometry guard rerender failed: " .. tostring(err))
      end
    end, 35)
  end)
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
  if not valid(menu_panel) and valid(hud) then
    create_menu(hud)
  end
  if menu_widgets == nil then
    return
  end
  local rx, ry, rw, rh = get_root_geometry()
  local items = type(menu_state.items) == "table" and menu_state.items or {}
  local total_items = #items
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
  local anchor_uic = button_uics[menu_state.anchor_id]
  if valid(anchor_uic) then
    local ok_p, ax, ay = pcall(function()
      return anchor_uic:Position()
    end)
    local ok_w, aw = pcall(function()
      return anchor_uic:Width()
    end)
    local ok_h, ah = pcall(function()
      return anchor_uic:Height()
    end)
    if ok_p and type(ax) == "number" and type(ay) == "number" then
      anchor = {
        x = ax,
        y = ay,
        w = (ok_w and type(aw) == "number") and aw or (anchor and anchor.w or 28),
        h = (ok_h and type(ah) == "number") and ah or (anchor and anchor.h or 28),
      }
    end
  end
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
        -- 右侧按钮支持多枚：item.right_buttons = {{id, text, tip, on_click, width, disabled}, ...}；
        -- 旧 item.on_delete 仍兼容，映射为 id="del" 的删除按钮（保持 legion_mg_menu_del_<n>）。
        local right_list = {}
        if type(it.right_buttons) == "table" and #it.right_buttons > 0 then
          for k = 1, #it.right_buttons do
            local rb = it.right_buttons[k]
            if type(rb) == "table" then
              local rkey = (type(rb.id) == "string" and rb.id ~= "") and rb.id or ("rb" .. tostring(k))
              right_list[#right_list + 1] = {
                key = rkey,
                text = rb.text or "",
                tip = rb.tip or rb.text or "",
                on_click = rb.on_click,
                disabled = rb.disabled == true,
                width = tonumber(rb.width) or 46,
              }
            end
          end
        elseif type(it.on_delete) == "function" then
          right_list[1] = {
            key = "del",
            text = T("btn_delete"),
            tip = it.delete_tip or T("tip_template_delete"),
            on_click = it.on_delete,
            disabled = false,
            width = 46,
          }
        end
        local right_w = 0
        for k = 1, #right_list do
          right_w = right_w + right_list[k].width
          if k > 1 then
            right_w = right_w + 4
          end
        end
        local main_w = menu_w - 16
        if #right_list > 0 then
          main_w = menu_w - 16 - right_w - 4
        end
        place(item.comp, mx + 8, iy, main_w, item_h)
        set_text(item.comp, it.text or "")
        set_tooltip(item.comp, it.tip or it.text or "")
        local disabled = it.disabled == true
        set_btn_disabled(item.comp, disabled)
        set_visible(item.comp, true)
        if not disabled and type(it.on_click) == "function" then
          menu_clicks[item.id] = { enabled = true, on_click = it.on_click }
        end
        local used_right = {}
        local rb_x = mx + 8 + main_w + 4
        for k = 1, #right_list do
          local rb = right_list[k]
          used_right[rb.key] = true
          local rcomp, rid = ensure_menu_right(slot, rb.key)
          if rcomp ~= nil and valid(rcomp) then
            place(rcomp, rb_x, iy, rb.width, item_h)
            set_text(rcomp, rb.text)
            set_tooltip(rcomp, rb.tip)
            set_btn_disabled(rcomp, rb.disabled == true)
            set_visible(rcomp, true)
            if not rb.disabled and rid ~= nil and type(rb.on_click) == "function" then
              menu_clicks[rid] = { enabled = true, on_click = rb.on_click }
            end
          end
          rb_x = rb_x + rb.width + 4
        end
        if type(item.right) == "table" then
          for rkey, entry in pairs(item.right) do
            if not used_right[rkey] and entry.comp ~= nil then
              set_visible(entry.comp, false)
            end
          end
        end
      end
    end
  end
  if menu_widgets.count > 0 then
    for i = slot + 1, menu_widgets.count do
      local item = menu_widgets.items[i]
      if item ~= nil then
        set_visible(item.comp, false)
        if type(item.right) == "table" then
          for _, entry in pairs(item.right) do
            if entry.comp ~= nil then
              set_visible(entry.comp, false)
            end
          end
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
  local hide_input = dialog_state.hide_input == true
  local dw, dh = 420, (hide_input and 118 or 148)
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

  if hide_input then
    -- 二次确认弹窗：隐藏输入框，显示确认说明文本
    set_visible(dialog_widgets.input, false)
    if valid(dialog_widgets.msg) then
      place(dialog_widgets.msg, dx + 16, dy + 44, dw - 32, 34)
      set_text(dialog_widgets.msg, dialog_state.message or "")
      set_visible(dialog_widgets.msg, true)
    end
  else
    if valid(dialog_widgets.msg) then
      set_visible(dialog_widgets.msg, false)
    end
    place(dialog_widgets.input, dx + 16, dy + 44, dw - 32, 32)
    if dialog_state.needs_init then
      set_input_text(dialog_widgets.input, dialog_state.initial_text or "")
      dialog_state.needs_init = false
    end
    pcall(function()
      dialog_widgets.input:SetInteractive(true)
    end)
    set_visible(dialog_widgets.input, true)
  end

  local bw, bh = 96, 30
  local by = dy + dh - 12 - bh
  local cancel_x = dx + dw - 16 - bw
  local ok_x = cancel_x - 8 - bw
  local ok_text = T("input_ok")
  if type(dialog_state.ok_text) == "string" and dialog_state.ok_text ~= "" then
    ok_text = dialog_state.ok_text
  end
  place(dialog_widgets.ok, ok_x, by, bw, bh)
  set_text(dialog_widgets.ok, ok_text)
  set_tooltip(dialog_widgets.ok, ok_text)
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
  if snapshot_dirty and panel_open then
    local ok_snap = rebuild_snapshot()
    if not ok_snap then
      status_text = T("status_snapshot_failed")
    end
  end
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
      set_visible(panel, true)
      if debug_enabled() then
        file_log("apply_ui panel_open=true render=full")
      end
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
  geometry_fix_count = 0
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
  UNIT_CARD.cache = {}
  request_ui_refresh()
end

local function toggle_panel()
  if panel_open then
    close_panel()
    return
  end
  -- 打开面板：先清理业务状态，再从实时军队数据重建 UI 快照
  UNIT_CARD.cache = {}
  if legion_ops_ref ~= nil and type(legion_ops_ref.reconcile_state) == "function" then
    local ok_r, err_r = pcall(legion_ops_ref.reconcile_state)
    if not ok_r then
      log("reconcile_state failed on open: " .. tostring(err_r))
    end
  end
  local ok_snap = rebuild_snapshot()
  if not ok_snap then
    status_text = T("status_snapshot_failed")
  end
  panel_open = true
  request_ui_refresh()
end

local function do_refresh()
  UNIT_CARD.cache = {}
  if forces_ref ~= nil and type(forces_ref.invalidate_cache) == "function" then
    pcall(forces_ref.invalidate_cache)
  end
  if legion_ops_ref ~= nil and type(legion_ops_ref.reconcile_state) == "function" then
    pcall(legion_ops_ref.reconcile_state)
  end
  local ok_snap = rebuild_snapshot()
  if ok_snap then
    status_text = T("status_refreshed")
  else
    status_text = T("status_snapshot_failed")
  end
end

local function locate_force(force)
  if type(force) ~= "table" then
    return
  end
  close_panel()
  local cm = env.cm
  if cm == nil then
    status_text = T("status_locate_failed")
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
  local scrolled = false
  if type(cm.scroll_camera_from_current) == "function" then
    local ok_scroll, scroll_res = pcall(function()
      return cm:scroll_camera_from_current(false, 0.5, { x, y, d, b, h })
    end)
    scrolled = ok_scroll and scroll_res ~= false
  end
  if scrolled then
    status_text = T("status_located")
  else
    status_text = T("status_locate_failed")
  end
end

close_menu = function()
  menu_state = nil
  menu_clicks = {}
end

local function open_menu(trigger_id, anchor_id, title, items, width, opts)
  if menu_state ~= nil and menu_state.trigger_id == trigger_id then
    close_menu()
    render_menu()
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
  render_menu()
end

-- ---------------- 军队模板辅助 ----------------

local function template_army(mf_cqi, char_cqi)
  if templates_ref == nil or type(templates_ref.get_force_army) ~= "function" then
    return nil
  end
  local ok, army = pcall(templates_ref.get_force_army, char_cqi, mf_cqi)
  if ok and type(army) == "table" then
    return army
  end
  return nil
end

local function open_save_template_dialog(mf_cqi, char_cqi)
  close_menu()
  local army = template_army(mf_cqi, char_cqi)
  if army == nil then
    status_text = T("menu_invalid_army")
    request_ui_refresh()
    return
  end
  local initial = ""
  if templates_ref ~= nil and type(templates_ref.default_template_name) == "function" then
    local ok_name, name = pcall(templates_ref.default_template_name, mf_cqi, char_cqi, is_zh)
    if ok_name and type(name) == "string" then
      initial = name
    end
  end
  if initial == "" then
    initial = is_zh and "军队模板 #1" or "Army Template #1"
  end
  dialog_state = {
    mode = "save_template",
    mf_cqi = tonumber(mf_cqi) or 0,
    char_cqi = tonumber(char_cqi) or 0,
    title = T("dialog_save_template_title"),
    initial_text = initial,
    needs_init = true,
  }
  request_ui_refresh()
end

-- 在最新快照中查找军队（成员或散列），用于裁撤确认弹窗展示名称与兵牌数
local function find_force_in_snapshot(mf_cqi)
  local mf = tonumber(mf_cqi)
  if mf == nil or type(snapshot) ~= "table" then
    return nil
  end
  local legions = type(snapshot.legions) == "table" and snapshot.legions or {}
  for i = 1, #legions do
    local members = type(legions[i]) == "table" and legions[i].members or nil
    if type(members) == "table" then
      for j = 1, #members do
        local m = members[j]
        if type(m) == "table" and tonumber(m.mf_cqi) == mf then
          return m
        end
      end
    end
  end
  local unassigned = type(snapshot.unassigned) == "table" and snapshot.unassigned or {}
  for i = 1, #unassigned do
    local f = unassigned[i]
    if type(f) == "table" and tonumber(f.mf_cqi) == mf then
      return f
    end
  end
  return nil
end

local function open_disband_confirm(mf_cqi, char_cqi, fallback_name)
  close_menu()
  local mf = tonumber(mf_cqi) or 0
  local force = find_force_in_snapshot(mf)
  local force_name = force ~= nil and tostring(force.leader_name or "") or ""
  if force_name == "" then
    force_name = tostring(fallback_name or "")
  end
  if force_name == "" then
    force_name = "-"
  end
  local unit_count = force ~= nil and fmt_int(force.unit_count) or 0
  dialog_state = {
    mode = "confirm_disband",
    mf_cqi = mf,
    char_cqi = tonumber(char_cqi) or 0,
    force_name = force_name,
    title = T("dialog_disband_title"),
    hide_input = true,
    message = T("dialog_disband_message", force_name, unit_count),
    ok_text = T("dialog_disband_ok"),
  }
  request_ui_refresh()
end

local function open_delete_confirm(legion_id, name)
  close_menu()
  local id = tonumber(legion_id) or legion_id
  local legion_name = tostring(name or "")
  if legion_name == "" then
    local legions = (type(snapshot) == "table" and type(snapshot.legions) == "table") and snapshot.legions or {}
    for i = 1, #legions do
      local lg = legions[i]
      if type(lg) == "table" and lg.id == id then
        legion_name = tostring(lg.name or "")
        break
      end
    end
  end
  if legion_name == "" then
    legion_name = "-"
  end
  dialog_state = {
    mode = "confirm_delete_legion",
    legion_id = id,
    name = legion_name,
    title = T("dialog_delete_title"),
    hide_input = true,
    message = T("dialog_delete_message", legion_name),
    ok_text = T("dialog_delete_ok"),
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
  local mode = dialog_state.mode
  local text = ""
  if dialog_state.hide_input ~= true and dialog_widgets ~= nil and valid(dialog_widgets.input) then
    text = get_input_text(dialog_widgets.input)
  end
  if type(text) ~= "string" then
    text = ""
  end
  if mode == "create" then
    local call_ok, ok_c, res_c = true, false, nil
    if legion_ops_ref ~= nil and type(legion_ops_ref.create_legion) == "function" then
      call_ok, ok_c, res_c = pcall(legion_ops_ref.create_legion, text)
    end
    if call_ok and ok_c and type(res_c) == "table" and res_c.id ~= nil then
      status_text = T("status_created", tostring(res_c.name or text))
      expanded_legions[res_c.id] = true
      snapshot_dirty = true
    else
      status_text = T("status_create_failed")
    end
    dialog_state = nil
  elseif mode == "rename" then
    if text == "" then
      status_text = T("status_name_empty")
      return
    end
    local renamed_ok = false
    if legion_ops_ref ~= nil and type(legion_ops_ref.rename_legion) == "function" then
      local ok_r, renamed = pcall(legion_ops_ref.rename_legion, dialog_state.legion_id, text)
      if ok_r and renamed then
        renamed_ok = true
        status_text = T("status_renamed", text)
        snapshot_dirty = true
      end
    else
      dialog_state = nil
    end
    if renamed_ok then
      dialog_state = nil
    else
      status_text = T("status_rename_failed")
    end
  elseif mode == "save_template" then
    if text == "" then
      status_text = T("status_template_name_empty")
      return
    end
    local ok_s, res_s = false, nil
    if templates_ref ~= nil and type(templates_ref.save_template_from_army) == "function" then
      ok_s, res_s = templates_ref.save_template_from_army(dialog_state.mf_cqi, dialog_state.char_cqi, text)
    end
    if ok_s then
      local saved = type(res_s) == "table" and res_s.saved or nil
      if type(saved) == "table" then
        status_text = T("status_template_saved", tostring(saved.name or text), tonumber(saved.total) or 0)
        snapshot_dirty = true
      else
        status_text = T("status_template_save_failed")
      end
    else
      local err_key = type(res_s) == "table" and res_s.err_key or "status_template_save_failed"
      status_text = T(err_key)
    end
    dialog_state = nil
  elseif mode == "confirm_disband" then
    local mf = tonumber(dialog_state.mf_cqi) or 0
    local char_cqi = tonumber(dialog_state.char_cqi) or 0
    local force_name = tostring(dialog_state.force_name or "")
    local ok_d, info = false, nil
    if native_ops_ref ~= nil and type(native_ops_ref.disband_force) == "function" then
      ok_d, info = native_ops_ref.disband_force(mf, char_cqi)
    end
    if ok_d then
      local info_tbl = type(info) == "table" and info or {}
      snapshot_dirty = true
      local legion_name = info_tbl.legion_name
      if legion_name ~= nil then
        status_text = T("status_disbanded_legion", force_name, legion_name)
      else
        status_text = T("status_disbanded", force_name)
      end
    else
      local err_key = type(info) == "table" and info.err_key or nil
      local msg = nil
      if type(err_key) == "string" and err_key ~= "" then
        msg = order_message(err_key)
      end
      if msg == nil or msg == "" then
        msg = T("err_disband_failed")
      end
      status_text = msg
    end
    dialog_state = nil
  elseif mode == "confirm_delete_legion" then
    local legion_id = dialog_state.legion_id
    local legion_name = tostring(dialog_state.name or "")
    local ok_del, deleted = false, false
    if legion_ops_ref ~= nil and type(legion_ops_ref.delete_legion) == "function" then
      ok_del, deleted = pcall(legion_ops_ref.delete_legion, legion_id)
    end
    event_log("confirm delete_legion id=" .. tostring(legion_id) .. " name=" .. legion_name
      .. " ok=" .. tostring(ok_del) .. " deleted=" .. tostring(deleted))
    if ok_del and deleted then
      expanded_legions[legion_id] = nil
      status_text = T("status_deleted", legion_name)
      snapshot_dirty = true
    else
      status_text = T("status_delete_failed")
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
  if legion_ops_ref ~= nil and type(legion_ops_ref.get_legion_anchor_mf) == "function" then
    local ok, mf = pcall(legion_ops_ref.get_legion_anchor_mf, legion_id)
    if ok then
      return mf
    end
  end
  return nil
end

local function build_garrison_menu(legion_id, button_id)
  local items = {}
  local provinces = nil
  local anchor_mf = get_legion_anchor_mf(legion_id)
  if anchor_mf == nil then
    items[1] = { text = T("err_no_leader"), disabled = true }
    open_menu(button_id .. "_garrison", button_id, T("menu_select_province"), items, 380)
    return
  end
  if legion_ops_ref ~= nil and type(legion_ops_ref.get_player_provinces) == "function" then
    local ok, result = pcall(legion_ops_ref.get_player_provinces, anchor_mf)
    if ok then
      provinces = result
    end
  end
  if type(provinces) ~= "table" or #provinces == 0 then
    if legion_ops_ref == nil then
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
            local order_ok, msg_key = call_legion_op("garrison_legion", legion_id, key)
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

local function build_enemy_force_menu(id_arg, anchor_mf, button_id, success_key)
  local items = {}
  local targets = nil
  if anchor_mf == nil then
    items[1] = { text = T("err_no_leader"), disabled = true }
    open_menu(button_id .. "_enemy_force", button_id, T("menu_select_enemy_force"), items, 380)
    return
  end
  if legion_ops_ref ~= nil and type(legion_ops_ref.get_nearby_enemy_forces) == "function" then
    local ok, result = pcall(legion_ops_ref.get_nearby_enemy_forces, anchor_mf)
    if ok then
      targets = result
    end
  end
  if type(targets) ~= "table" or #targets == 0 then
    if legion_ops_ref == nil then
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
            local order_ok, msg_key = call_legion_op("attack_legion", id_arg, target_id)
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

local function build_conquer_province_menu(id_arg, anchor_mf, button_id)
  local items = {}
  local provinces = nil
  if anchor_mf == nil then
    items[1] = { text = T("err_no_leader"), disabled = true }
    open_menu(button_id .. "_conquer", button_id, T("menu_select_conquer_province"), items, 380)
    return
  end
  if legion_ops_ref ~= nil and type(legion_ops_ref.get_nearby_enemy_provinces) == "function" then
    local ok, result = pcall(legion_ops_ref.get_nearby_enemy_provinces, anchor_mf)
    if ok then
      provinces = result
    end
  end
  if type(provinces) ~= "table" or #provinces == 0 then
    if legion_ops_ref == nil then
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
            local order_ok, msg_key = call_legion_op("conquer_legion", id_arg, key)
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
  if anchor_mf == nil then
    open_menu(button_id, button_id, T("menu_directive_legion"), {
      { text = T("err_no_leader"), disabled = true },
    })
    return
  end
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
        build_enemy_force_menu(legion_id, anchor_mf, button_id, "status_rally_order")
      end,
    },
    {
      text = T("menu_conquer_province"),
      tip = T("tip_conquer_legion"),
      on_click = function()
        build_conquer_province_menu(legion_id, anchor_mf, button_id)
      end,
    },
    {
      text = T("menu_follow_default"),
      tip = T("tip_idle_legion"),
      on_click = function()
        local order_ok, msg_key = false, "status_no_orders"
        if legion_ops_ref ~= nil and type(legion_ops_ref.follow_legion) == "function" then
          local ok, res_ok, res_key = pcall(legion_ops_ref.follow_legion, legion_id)
          if ok then
            order_ok = res_ok == true
            msg_key = res_key
          else
            msg_key = "status_order_failed"
          end
        end
        if msg_key == "status_no_orders" then
          set_idle_legion(legion_id)
        else
          finish_order(order_ok, msg_key, T("status_follow"))
        end
      end,
    },
  }
  open_menu(button_id, button_id, T("menu_directive_legion"), items)
end

local function build_combat_style_menu(legion_id, button_id)
  local current = "balanced"
  local legions = (type(snapshot) == "table" and type(snapshot.legions) == "table") and snapshot.legions or {}
  for i = 1, #legions do
    local lg = legions[i]
    if type(lg) == "table" and lg.id == legion_id then
      current = normalize_combat_style_ui(lg.combat_style)
      break
    end
  end
  local items = {}
  file_log("combat_style menu open legion=" .. tostring(legion_id) .. " current=" .. tostring(current))
  for i = 1, #COMBAT_STYLE_ORDER do
    local style_key = COMBAT_STYLE_ORDER[i]
    local full = combat_style_full_text(style_key)
    local label = full
    if style_key == current then
      label = "✓ " .. full
    end
    items[#items + 1] = {
      text = label,
      tip = full,
      on_click = function()
        local order_ok, msg_key = call_legion_op("set_combat_style", legion_id, style_key)
        finish_order(order_ok, msg_key, T("status_combat_style", full))
      end,
    }
  end
  open_menu(button_id, button_id, T("menu_combat_style_title"), items, 300, { align_right = true })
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
            local joined = false
            if legion_ops_ref ~= nil and type(legion_ops_ref.add_member) == "function" then
              local ok, added = pcall(legion_ops_ref.add_member, target_id, mf_cqi)
              if ok and added then
                joined = true
                expanded_legions[target_id] = true
                status_text = T("status_joined", tostring(force_name or ""), target_name)
                snapshot_dirty = true
              end
            end
            if not joined then
              status_text = T("status_join_failed")
            end
          end,
        }
      end
    end
  end
  open_menu(button_id .. "_join", button_id, T("menu_join_title"), items)
end

-- 原版招募/精英招募：交由 native_ops 执行业务流程
local function open_native_recruit(char_cqi, native_button_id)
  local cqi = tonumber(char_cqi) or 0
  if cqi <= 0 then
    status_text = T("err_no_character")
    return
  end
  if native_ops_ref == nil or type(native_ops_ref.open_recruit) ~= "function" then
    status_text = T("status_recruit_unavailable")
    return
  end
  local ok, err = pcall(native_ops_ref.open_recruit, cqi, native_button_id, {
    on_close = close_panel,
    on_status = function(key)
      if key ~= nil and key ~= "" then
        status_text = T(key)
      end
    end,
    on_refresh = request_ui_refresh,
  })
  if not ok then
    log("open_native_recruit failed: " .. tostring(err))
    status_text = T("status_recruit_failed")
  end
end

-- 通用：按指定模板为军队执行一次模板招募/补员（关闭面板并交由 template_ops 执行）
local function apply_template_for_force(mf_cqi, char_cqi, tpl)
  if templates_ref == nil or type(templates_ref.apply_for_force) ~= "function" then
    status_text = T("menu_invalid_army")
    return
  end
  local army = template_army(mf_cqi, char_cqi)
  if army == nil then
    status_text = T("menu_invalid_army")
    return
  end
  close_panel()
  local ok_res, res = templates_ref.apply_for_force(mf_cqi, char_cqi, tpl, {
    is_zh = is_zh,
    on_status = function(msg)
      status_text = tostring(msg or "")
      if panel_open then
        request_ui_refresh()
      end
    end,
  })
  if not ok_res then
    local err_key = type(res) == "table" and res.err_key or nil
    if err_key ~= nil then
      status_text = T(err_key)
    else
      local err_msg = type(res) == "table" and res.error or res
      log("apply_template failed: " .. tostring(err_msg))
      status_text = "Error: " .. tostring(err_msg)
    end
  end
end

-- 模板列表菜单：每行主按钮应用模板，右侧「绑定/解绑」+「删除」（删除按钮 id 保持 legion_mg_menu_del_<n>）
local function build_template_recruit_menu(button_id, mf_cqi, char_cqi)
  local items = {}
  local army, list, bound_tid = nil, {}, nil
  if templates_ref ~= nil and type(templates_ref.list_for_army) == "function" then
    local ok_l, a, l, b = pcall(templates_ref.list_for_army, mf_cqi, char_cqi)
    if ok_l then
      army = a
      if type(l) == "table" then
        list = l
      end
      bound_tid = b
    end
  end
  if army == nil then
    items[1] = { text = T("menu_invalid_army"), disabled = true }
  else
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
        local is_bound = bound_tid ~= nil and tpl.id == bound_tid
        local row_text = string.format(T("menu_template_item_fmt"), tostring(tpl.name or ""), tonumber(tpl.total) or 0)
        if is_bound then
          row_text = row_text .. T("menu_template_bound_tag")
        end
        items[#items + 1] = {
          text = row_text,
          tip = tip ~= "" and tip or nil,
          right_buttons = {
            {
              id = "bind",
              width = 52,
              text = is_bound and T("menu_template_unbind") or T("menu_template_bind"),
              tip = is_bound and T("tip_template_unbind") or T("tip_template_bind"),
              on_click = function()
                local ok_state = false
                if is_bound then
                  if templates_ref ~= nil and type(templates_ref.unbind_template) == "function"
                    and templates_ref.unbind_template(mf_cqi) then
                    ok_state = true
                    status_text = T("status_template_unbound")
                  end
                else
                  if templates_ref ~= nil and type(templates_ref.bind_template) == "function"
                    and templates_ref.bind_template(mf_cqi, tpl.id) then
                    ok_state = true
                    status_text = T("status_template_bound", tostring(tpl.name or ""))
                  end
                end
                if ok_state then
                  snapshot_dirty = true
                  build_template_recruit_menu(button_id, mf_cqi, char_cqi)
                else
                  status_text = T(is_bound and "status_template_unbind_failed" or "status_template_bind_failed")
                end
              end,
            },
            {
              id = "del",
              width = 46,
              text = T("btn_delete"),
              tip = T("tip_template_delete"),
              on_click = function()
                local removed = false
                if templates_ref ~= nil and type(templates_ref.remove_template) == "function" then
                  removed = templates_ref.remove_template(tpl.id) == true
                end
                if removed then
                  status_text = T("status_template_deleted", tostring(tpl.name or ""))
                  snapshot_dirty = true
                  build_template_recruit_menu(button_id, mf_cqi, char_cqi)
                else
                  status_text = T("status_template_delete_failed")
                end
              end,
            },
          },
          on_click = function()
            apply_template_for_force(mf_cqi, char_cqi, tpl)
          end,
        }
      end
    end
  end
  open_menu(button_id .. "_template", button_id, T("menu_template_pick_title"), items, 380, { up = true, align_right = true })
end

-- 军队（军团成员与散列军队共用）「更多操作」：模板相关 3 项（保存模板 / 模板招募 / 模板补员）
local function build_member_more_menu(button_id, char_cqi, mf_cqi, force_name)
  local target_cqi = tonumber(char_cqi) or 0
  local target_mf = tonumber(mf_cqi) or 0
  local items = {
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
    {
      text = T("menu_template_replenish"),
      tip = T("tip_template_replenish"),
      on_click = function()
        local tpl = nil
        if templates_ref ~= nil and type(templates_ref.get_bound_template) == "function" then
          tpl = templates_ref.get_bound_template(target_mf)
        end
        if tpl == nil then
          -- 未绑定或绑定模板已失效：提示并打开模板列表引导绑定
          status_text = T("status_template_not_bound")
          build_template_recruit_menu(button_id, target_mf, target_cqi)
          return
        end
        apply_template_for_force(target_mf, target_cqi, tpl)
      end,
    },
  }
  open_menu(button_id, button_id, T("menu_member_more_title"), items, 150, { up = true, align_right = true })
end

-- 军队「军队管理」下拉：按状态显示 加入军团 / 设帅 / 移出 + 招募部队 / 精英招募 / 裁撤
local function build_force_ops_menu(button_id, char_cqi, mf_cqi, force_name, legion_id, is_leader, is_unassigned)
  local target_cqi = tonumber(char_cqi) or 0
  local target_mf = tonumber(mf_cqi) or 0
  local items = {}
  if is_unassigned then
    items[#items + 1] = {
      text = T("menu_join_title"),
      tip = T("tip_join"),
      on_click = function()
        build_join_menu(target_mf, force_name, button_id)
      end,
    }
  elseif legion_id ~= nil then
    if is_leader ~= true then
      items[#items + 1] = {
        text = T("btn_setleader"),
        tip = T("tip_setleader"),
        on_click = function()
          local done_ok = false
          if legion_ops_ref ~= nil and type(legion_ops_ref.set_leader) == "function" then
            local ok, done = pcall(legion_ops_ref.set_leader, legion_id, target_mf)
            if ok and done then
              done_ok = true
              status_text = T("status_setleader")
              snapshot_dirty = true
            end
          end
          if not done_ok then
            status_text = T("status_setleader_failed")
          end
        end,
      }
    end
    items[#items + 1] = {
      text = T("btn_remove"),
      tip = T("tip_remove"),
      on_click = function()
        local done_ok = false
        if legion_ops_ref ~= nil and type(legion_ops_ref.remove_member) == "function" then
          local ok, done = pcall(legion_ops_ref.remove_member, legion_id, target_mf)
          if ok and done then
            done_ok = true
            status_text = T("status_removed")
            snapshot_dirty = true
          end
        end
        if not done_ok then
          status_text = T("status_remove_failed")
        end
      end,
    }
  end
  items[#items + 1] = {
    text = T("menu_recruit_units"),
    tip = T("tip_recruit_units"),
    on_click = function()
      open_native_recruit(target_cqi, "button_recruitment")
    end,
  }
  items[#items + 1] = {
    text = T("menu_recruit_elite"),
    tip = T("tip_recruit_elite"),
    on_click = function()
      open_native_recruit(target_cqi, "button_renown")
    end,
  }
  items[#items + 1] = {
    text = T("menu_disband"),
    tip = T("tip_disband"),
    on_click = function()
      open_disband_confirm(target_mf, target_cqi, force_name)
    end,
  }
  open_menu(button_id, button_id, T("menu_force_ops_title"), items, 150, { up = true, align_right = true })
end

local function build_sort_menu(button_id)
  local options = {
    { mode = "name", label = T("sort_name") },
    { mode = "upkeep", label = T("sort_upkeep") },
    { mode = "units", label = T("sort_units") },
  }
  local items = {}
  for i = 1, #options do
    local opt = options[i]
    local is_cur = (sort_mode == opt.mode)
    items[#items + 1] = {
      text = is_cur and (opt.label .. T("sort_current_tag")) or opt.label,
      tip = opt.label,
      on_click = function()
        sort_mode = opt.mode
        status_text = T("status_sorted", opt.label)
      end,
    }
  end
  open_menu(button_id, button_id, T("menu_sort_title"), items, 200, { align_right = true })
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
  elseif t == "toggle_unassigned" then
    unassigned_expanded = not unassigned_expanded
  elseif t == "select_force" then
    local char_cqi = tonumber(action.char_cqi) or 0
    if char_cqi > 0 then
      close_panel()
      if native_ops_ref ~= nil and type(native_ops_ref.select_force) == "function" then
        native_ops_ref.select_force(char_cqi)
      else
        local common = env.common
        if common ~= nil and type(common.call_context_command) == "function" then
          pcall(function()
            common.call_context_command("CcoCampaignCharacter", char_cqi, "Select(false)")
          end)
        end
      end
    end
  elseif t == "open_sort_menu" then
    build_sort_menu(action.button_id)
  elseif t == "open_directive_legion" then
    build_directive_legion_menu(action.legion_id, action.button_id)
  elseif t == "open_combat_style" then
    build_combat_style_menu(action.legion_id, action.button_id)
  elseif t == "open_member_more" then
    build_member_more_menu(action.button_id, action.char_cqi, action.mf_cqi, action.force_name)
  elseif t == "open_force_ops" then
    build_force_ops_menu(action.button_id, action.char_cqi, action.mf_cqi, action.force_name,
      action.legion_id, action.is_leader, action.is_unassigned)
  elseif t == "open_rename" then
    open_dialog("rename", action.legion_id, action.name)
  elseif t == "delete_legion" then
    -- 删除军团需二次确认，避免误触
    event_log("delete_legion requested id=" .. tostring(action.legion_id) .. " name=" .. tostring(action.name))
    open_delete_confirm(action.legion_id, action.name)
  elseif t == "locate" then
    locate_force(action.force)
  end
end

local function is_menu_trigger_action(action)
  if type(action) ~= "table" then
    return false
  end
  return action.type == "open_directive_legion"
    or action.type == "open_combat_style"
    or action.type == "open_sort_menu"
    or action.type == "open_member_more"
    or action.type == "open_force_ops"
end

local function handle_click(id, captured)
  if type(id) ~= "string" or id:sub(1, 10) ~= PREFIX then
    return
  end
  -- 点击时同步捕获 action，避免 defer 异步执行期间重渲染导致槽位复用命中错误 action
  local has_capture = type(captured) == "table"
  local action = nil
  if has_capture then
    action = captured.panel_action
  else
    action = panel_clicks[id]
  end

  -- 浮层菜单：关闭按钮 / 菜单项 / 点击其他控件自动收起
  if menu_state ~= nil then
    if menu_widgets ~= nil and id == menu_widgets.close_id then
      close_menu()
      render_menu()
      return
    end
    if id == ID_MENU_PREV or id == ID_MENU_NEXT then
      local pages = menu_page_count()
      if id == ID_MENU_PREV and menu_state.page > 1 then
        menu_state.page = menu_state.page - 1
      elseif id == ID_MENU_NEXT and menu_state.page < pages then
        menu_state.page = menu_state.page + 1
      end
      render_menu()
      return
    end
    local menu_item = nil
    if has_capture then
      menu_item = captured.menu_item
    else
      menu_item = menu_clicks[id]
    end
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
      render_menu()
    end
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
      -- 弹窗打开期间屏蔽被遮挡控件点击（含入口按钮）
      return
    end
  end

  if id == ID_ENTRY then
    toggle_panel()
    return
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
  if id == ID_DEBUG_BTN then
    if type(RENDER.toggle_debug) == "function" then
      RENDER.toggle_debug()
    end
    request_ui_refresh()
    return
  end
  if id == ID_STOP_BTN then
    if legion_ops_ref ~= nil and type(legion_ops_ref.cancel_queue) == "function" then
      pcall(legion_ops_ref.cancel_queue)
    end
    status_text = T("status_stopped")
    request_ui_refresh()
    return
  end

  if action ~= nil then
    local ok, err = pcall(handle_action, action)
    if not ok then
      log("action failed: " .. tostring(err))
    end
    if is_menu_trigger_action(action) then
      render_menu()
    else
      request_ui_refresh()
    end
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
  button_uics = {}
  expanded_legions = {}
  sort_mode = "none"
  status_text = ""
  panel_open = false
  geometry_fix_count = 0
  render_scheduled = false
  mount_retry_count = 0
  mount_retry_scheduled = false
  UNIT_CARD.cache = {}
  RENDER.last_render_cache = nil
  RENDER.gen = (tonumber(RENDER.gen) or 0) + 1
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
        -- 放行非本模块点击，用于点击原生 HUD/地图时自动收起浮层菜单
        return ok_id and type(id) == "string"
      end,
      function(context)
        local ok_id, id = pcall(function()
          return context.string
        end)
        if not ok_id or type(id) ~= "string" then
          return
        end
        if id:sub(1, 10) ~= PREFIX then
          if menu_state ~= nil and dialog_state == nil then
            close_menu()
            render_menu()
          end
          return
        end
        local captured = {
          panel_action = panel_clicks[id],
          menu_item = menu_clicks[id],
        }
        defer(function()
          local ok_click, click_err = pcall(handle_click, id, captured)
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
  -- 原版自带隐藏快捷键 script_F2（F2），所有玩家按键集均有绑定；本地不依赖自定义按键文件
  return low == "script_f2" or low == "f2"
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
  local core = env.core
  if core == nil then
    return
  end
  local has_created = type(core.add_ui_created_callback) == "function"
  local has_destroyed = type(core.add_ui_destroyed_callback) == "function"
  if not has_created and not has_destroyed then
    return
  end
  local bound_any = false
  if has_created then
    local ok_created = pcall(function()
      core:add_ui_created_callback(function()
        request_ui_refresh()
      end)
    end)
    if ok_created then
      bound_any = true
    end
  end
  if has_destroyed then
    local ok_destroyed = pcall(function()
      core:add_ui_destroyed_callback(function()
        reset_ui_components()
      end)
    end)
    if ok_destroyed then
      bound_any = true
    end
  end
  if bound_any then
    lifecycle_bound = true
  end
end

-- ---------------- 模块接口 ----------------

function M.set_env(new_env)
  env = new_env or {}
  UNIT_CARD.cache = {}
end

function M.init(state_module, orders_module, templates_module, forces_module, native_ops_module, legion_ops_module)
  state_ref = state_module
  templates_ref = templates_module
  forces_ref = forces_module or (type(env) == "table" and env.forces) or nil
  native_ops_ref = native_ops_module or (type(env) == "table" and env.native_ops) or nil
  legion_ops_ref = legion_ops_module or (type(env) == "table" and env.legion_ops) or nil
  snapshot_dirty = false
  is_zh = detect_zh()
  bind_click_listener()
  bind_hotkey_listener()
  bind_lifecycle()
  request_ui_refresh()
end

-- 引擎侧状态变化（回合开始核对、指令规划改写入 state）后强制重建快照并刷新面板
function M.refresh_from_engine()
  UNIT_CARD.cache = {}
  snapshot_dirty = true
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
    snapshot_dirty = true
    request_ui_refresh()
  end
end

return M
