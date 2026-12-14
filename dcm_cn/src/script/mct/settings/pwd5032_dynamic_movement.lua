--[[
================================================================================
Dynamic Campaign Movement - MCT Configuration (简体中文汉化)
================================================================================

Original Author: pwd5032
Version: 2.0.0
Created: 2026-02-19
Updated: 2026-04-26

Layout:
    Default page (1 column):
        Movement Profile, Custom Settings, Territory Bonuses, Climate Effects, Tunnelling Modifier
    Page 2 "海战、英雄与调试" (2 columns):
        Naval Speed, Seafaring Bonus, Hero Movement, Debug

================================================================================
--]]

local MCT_MOD_KEY = "pwd5032_dynamic_movement"
local PAGE_NAVAL_KEY = "海战、英雄与调试"

local mct = get_mct()
if not mct then return end

local mct_mod = mct:register_mod(MCT_MOD_KEY)

mct_mod:set_title("动态战役移动力")
mct_mod:set_author("pwd5032")
mct_mod:set_description(
    "动态战役移动力（Dynamic Campaign Movement）会根据部队的兵种构成动态调整战役地图移动距离。"
    .. "轻快部队（骑兵、飞行单位）走得更远；笨重部队（炮兵、重步兵）走得更近。\n\n"
    .. "--- 速度评分 ---\n"
    .. "每支军队都会根据所有单位战场移速的调和平均数计算一个速度评分，"
    .. "且每多 1 队兵额外降低 1%。一支典型的 20 队满编混编军团，其速度评分约为 30。"
    .. "1 队慢速单位对评分的拖累，远大于 1 队高速单位的拉升。小规模部队天生移动更快。\n\n"
    .. "--- 移动力缩放 ---\n"
    .. "速度评分通过两段线性曲线映射为移动力百分比修正：\n"
    .. "  - 评分低于 30：陡峭滑向“最低值”（慢速部队惩罚明显）\n"
    .. "  - 评分高于 30：平缓趋向“最高值”（存在收益递减）\n\n"
    .. "--- 加成叠加 ---\n"
    .. "领土基础设施、气候适宜度与海战航速均以加法叠加。"
    .. "所有加成会合并为单个图标显示，鼠标悬停即可查看分项明细。\n\n"
    .. "--- 海战航速 ---\n"
    .. "出海后，兵种构成机制会被海战航速取代。通过“最低/最高”滑块控制舰队移速——"
    .. "两者设为相同值即为固定加成；设为不同值则按舰队规模缩放（小舰队更快、大舰队更慢）。\n\n"
    .. "--- 劫掠收入 ---\n"
    .. "随部队构成动态缩放：高速部队劫掠收益更高，慢速部队更低。可独立配置。\n\n"
    .. "--- 英雄移动力 ---\n"
    .. "独行英雄（未编入军队）会根据自身战场移速获得移动力加成。"
    .. "骑乘英雄跑得更远，徒步英雄较近。采用对数缩放曲线，既让坐骑收益显著，"
    .. "又避免飞行坐骑过于超模。新战役默认关闭——可在“海战、英雄与调试”页中开启。\n\n"
    .. "--- 设置说明 ---\n"
    .. "可直接选用预设方案（轻度 / 标准 / 严苛 / 原版），或启用“自定义移动力方案”自由调节所有滑块。"
    .. "“原版”仅关闭基于兵种构成的部队移动力与劫掠收入；领土、气候、海战与英雄移动力仍可独立开关。\n"
    .. "固定加成模式（位于自定义方案内）会直接赋予所有部队“基准值”，跳过逐队速度计算。\n"
    .. "领土与气候默认使用预设模式；启用对应的自定义开关后，可直接用滑块微调各等级/气候档位。\n"
    .. "修改在点击 MCT 确认后立即生效，并在部队构成变化（招募、解散、合并）时自动刷新。"
    .. "随时可安全增删本 Mod——不向存档写入永久脏数据。所有设置按存档独立保存。"
)

-- ============================================================================
-- DEFAULT PAGE: Movement Profile + Territory + Climate
-- ============================================================================

-- ---- Movement Profile Section ----

local speed_section = mct_mod:add_new_section("movement_speed")
speed_section:set_localised_text("移动力方案")
speed_section:set_option_sort_function("index_sort")
speed_section:set_description(
    "部队移动力由“速度评分”决定——即军中所有单位战场移速的调和平均数，"
    .. "再按部队规模每队降低 1%（20 队满编比单队评分低 20%）。"
    .. "炮兵等慢速单位会大幅拉低评分，骑兵与飞行单位则会拉高评分。"
    .. "精锐小股部队天生比满编大军机动性更强。\n\n"
    .. "一支典型的 20 队混编军团（例如帝国：剑士、弩手、大剑士、骑兵加一门火炮）"
    .. "的速度评分约为 30。这就是“基准”部队——也是缩放曲线的拐点。\n\n"
    .. "预设档位：\n"
    .. "  轻度 — 基准：-20%  |  最低：-45%  |  最高：+85%  |  劫掠：0/75/200%\n"
    .. "  标准 — 基准：-35%  |  最低：-60%  |  最高：+60%  |  劫掠：0/75/200%\n"
    .. "  严苛 — 基准：-50%  |  最低：-75%  |  最高：+35%  |  劫掠：0/75/200%\n"
    .. "  原版 — 仅关闭基于兵种构成的移动力与劫掠收入（领土、气候、海战与英雄仍可独立设置）",
    false
)

local preset = mct_mod:add_new_option("movement_preset", "dropdown")
preset:set_text("移动力预设")
preset:set_tooltip_text("选择一套移动力预设方案。启用“自定义移动力方案”时此项将被锁定。")
preset:add_dropdown_value("light", "轻度", "基准：-20%。惩罚温和，推荐新手玩家使用。\n最低：-45%，最高：+85%，劫掠：0/75/200%")
preset:add_dropdown_value("standard", "标准", "基准：-35%。平衡体验，适合老玩家。\n最低：-60%，最高：+60%，劫掠：0/75/200%")
preset:add_dropdown_value("harsh", "严苛", "基准：-50%。高强度惩罚，适合硬核挑战玩家。\n最低：-75%，最高：+35%，劫掠：0/75/200%")
preset:add_dropdown_value("vanilla", "原版", "关闭基于兵种构成的部队移动力与劫掠收入。领土、气候、海战、航海传统与英雄移动力仍可独立控制。")
preset:set_default_value("standard")
preset:set_is_global(false)
preset:set_assigned_section("movement_speed")

local custom_enabled = mct_mod:add_new_option("custom_profile_enabled", "checkbox")
custom_enabled:set_text("启用自定义移动力方案")
custom_enabled:set_tooltip_text("启用后将锁定上方的“移动力预设”下拉框，改由下方滑块直接控制兵种移动力与劫掠收入缩放。")
custom_enabled:set_default_value(false)
custom_enabled:set_is_global(false)
custom_enabled:set_assigned_section("movement_speed")

local movement_flat = mct_mod:add_new_option("movement_flat", "checkbox")
movement_flat:set_text("固定加成模式")
movement_flat:set_tooltip_text("启用后，所有部队无论兵种构成一律套用“基准值”，忽略最低/最高移动力与劫掠上下限，并跳过逐队速度计算。需先启用自定义移动力方案。")
movement_flat:set_default_value(false)
movement_flat:set_is_global(false)
movement_flat:set_assigned_section("movement_speed")

-- ---- Custom Settings Section (visual divider via separate section) ----

local custom_section = mct_mod:add_new_section("custom_settings")
custom_section:set_localised_text("自定义设置")
custom_section:set_option_sort_function("index_sort")
custom_section:set_description(
    "以下滑块仅在上方启用“自定义移动力方案”后生效。\n\n"
    .. "“基准值”是典型混编部队（速度评分约 30）的移动力修正。"
    .. "更慢的部队（重炮偏多、评分较低）会向“最低值”滑落；"
    .. "更快的部队（骑兵/飞行单位偏多、评分较高）会向“最高值”攀升。"
    .. "慢速端的下滑斜率比高速端的上升斜率更陡峭。\n\n"
    .. "劫掠收入遵循同样规律：慢速部队劫掠赚得少，高速部队赚得多。\n\n"
    .. "大小顺序规则：最低值不得高于基准值，最高值不得低于基准值。"
    .. "若设置冲突，回合开始时会自动钳制修正。劫掠收入同理。\n\n"
    .. "“部队规模惩罚”会在映射为移动力前先扣减速度评分，"
    .. "并非直接扣减移动距离——实际影响幅度取决于部队当前在缩放曲线上的位置。",
    false
)

local CUSTOM_LOCK = "请先启用“自定义移动力方案”以编辑"
local PRESET_LOCK = "请先关闭“自定义移动力方案”以使用预设"

local baseline_slider = mct_mod:add_new_option("movement_baseline", "slider")
baseline_slider:set_text("基准移动力 %")
baseline_slider:set_tooltip_text("典型混编部队（速度评分约 30）的移动力修正百分比。\n预设参考：轻度=-20%，标准=-35%，严苛=-50%")
baseline_slider:slider_set_min_max(-80, 25)
baseline_slider:slider_set_step_size(5)
baseline_slider:set_default_value(-20)
baseline_slider:set_is_global(false)
baseline_slider:set_assigned_section("custom_settings")

local min_slider = mct_mod:add_new_option("movement_min", "slider")
min_slider:set_text("最低移动力 %")
min_slider:set_tooltip_text("最慢部队（纯炮兵，速度评分约 16）的移动力下限。\n必须低于或等于基准值，设高时会自动钳制。")
min_slider:slider_set_min_max(-100, 25)
min_slider:slider_set_step_size(5)
min_slider:set_default_value(-45)
min_slider:set_is_global(false)
min_slider:set_assigned_section("custom_settings")

local max_slider = mct_mod:add_new_option("movement_max", "slider")
max_slider:set_text("最高移动力 %")
max_slider:set_tooltip_text("最快部队（精锐骑兵/飞行单位，速度评分约 100）的移动力上限。\n必须高于或等于基准值，设低时会自动钳制。")
max_slider:slider_set_min_max(-80, 100)
max_slider:slider_set_step_size(5)
max_slider:set_default_value(85)
max_slider:set_is_global(false)
max_slider:set_assigned_section("custom_settings")

local raid_baseline_slider = mct_mod:add_new_option("raid_baseline", "slider")
raid_baseline_slider:set_text("基准劫掠收入 %")
raid_baseline_slider:set_tooltip_text("典型混编部队的劫掠收入百分比，对应移动力基准部队。")
raid_baseline_slider:slider_set_min_max(0, 300)
raid_baseline_slider:slider_set_step_size(5)
raid_baseline_slider:set_default_value(75)
raid_baseline_slider:set_is_global(false)
raid_baseline_slider:set_assigned_section("custom_settings")

local raid_min_slider = mct_mod:add_new_option("raid_min", "slider")
raid_min_slider:set_text("最低劫掠收入 %")
raid_min_slider:set_tooltip_text("最慢部队（纯炮兵）的劫掠收入下限。\n必须低于或等于基准劫掠收入，设高时会自动钳制。")
raid_min_slider:slider_set_min_max(0, 300)
raid_min_slider:slider_set_step_size(5)
raid_min_slider:set_default_value(0)
raid_min_slider:set_is_global(false)
raid_min_slider:set_assigned_section("custom_settings")

local raid_max_slider = mct_mod:add_new_option("raid_max", "slider")
raid_max_slider:set_text("最高劫掠收入 %")
raid_max_slider:set_tooltip_text("最快部队（精锐骑兵/飞行单位）的劫掠收入上限。\n必须高于或等于基准劫掠收入，设低时会自动钳制。")
raid_max_slider:slider_set_min_max(0, 400)
raid_max_slider:slider_set_step_size(10)
raid_max_slider:set_default_value(200)
raid_max_slider:set_is_global(false)
raid_max_slider:set_assigned_section("custom_settings")

local size_penalty_slider = mct_mod:add_new_option("army_size_penalty", "slider")
size_penalty_slider:set_text("部队规模惩罚")
size_penalty_slider:set_tooltip_text("每多 1 队兵，部队速度评分（而非直接移动力）降低的百分比。\n速度评分随后输入移动力曲线，因此实际移动力变化幅度因队而异。\n1.0 = 默认值；0 = 无视部队规模；2.0 = 大规模满编惩罚加倍。\n示例：设为 1.0 时，20 队满编在代入曲线前速度评分会先降低 20%。")
size_penalty_slider:slider_set_min_max(0, 2)
size_penalty_slider:slider_set_step_size(0.1)
size_penalty_slider:slider_set_precision(1)
size_penalty_slider:set_default_value(1)
size_penalty_slider:set_is_global(false)
size_penalty_slider:set_assigned_section("custom_settings")

-- ---- Column-balance spacer ----
-- Default page auto-distributes sections via ceil(N / cols). With 5 real
-- sections (movement_speed, custom_settings, territory_bonuses, climate_effects,
-- tunneling_bonus) on a 2-column page the split is 3+2, pushing territory into
-- col 1. This hidden spacer makes it 6 -> 3+3 so col 2 holds territory + climate
-- + tunneling, matching the original layout.
local default_page_spacer = mct_mod:add_new_section("default_page_spacer", " ", false)
default_page_spacer:set_visibility(false)

-- ---- Territory Bonuses Section ----

local territory_section = mct_mod:add_new_section("territory_bonuses")
territory_section:set_localised_text("领土加成")
territory_section:set_option_sort_function("index_sort")
territory_section:set_description(
    "身处己方领土的部队得益于熟悉地形、完善补给线与地方协作。"
    .. "城镇等级越高，基础设施与后勤支持越发达。"
    .. "该加成不适用于域外领土——即使是盟友领土也不会提供此类便利。\n\n"
    .. "中等：1级=+5%，2级=+10%，3级+=+15%\n"
    .. "轻度：1级=+2.5%，2级=+5%，3级+=+7.5%\n\n"
    .. "启用“自定义领土方案”后将锁定下拉框，可通过滑块直接设置各等级加成（步长 0.5%）。",
    false
)

local territory_mode = mct_mod:add_new_option("territory_mode", "dropdown")
territory_mode:set_text("领土模式")
territory_mode:set_tooltip_text("己方已开发行省会为在此开始回合的部队提供移动力加成。不适用于盟友、敌方或无主领土。")
territory_mode:add_dropdown_value("moderate", "中等", "己方领土内：1级=+5%，2级=+10%，3级+=+15%。")
territory_mode:add_dropdown_value("light", "轻度", "己方领土内：1级=+2.5%，2级=+5%，3级+=+7.5%。")
territory_mode:add_dropdown_value("off", "关闭", "关闭领土移动力加成。")
territory_mode:set_default_value("light")
territory_mode:set_is_global(false)
territory_mode:set_assigned_section("territory_bonuses")

local territory_custom_enabled = mct_mod:add_new_option("territory_custom_enabled", "checkbox")
territory_custom_enabled:set_text("启用自定义领土方案")
territory_custom_enabled:set_tooltip_text("启用后将锁定“领土模式”下拉框，改由下方三个城镇等级滑块直接控制加成。")
territory_custom_enabled:set_default_value(false)
territory_custom_enabled:set_is_global(false)
territory_custom_enabled:set_assigned_section("territory_bonuses")

local territory_tier1_slider = mct_mod:add_new_option("territory_tier1", "slider")
territory_tier1_slider:set_text("1级城镇领土加成 %")
territory_tier1_slider:set_tooltip_text("在己方 1 级行省（小型定居点）中的移动力加成。")
territory_tier1_slider:slider_set_min_max(-25, 25)
territory_tier1_slider:slider_set_step_size(0.5)
territory_tier1_slider:slider_set_precision(1)
territory_tier1_slider:set_default_value(0)
territory_tier1_slider:set_is_global(false)
territory_tier1_slider:set_assigned_section("territory_bonuses")

local territory_tier2_slider = mct_mod:add_new_option("territory_tier2", "slider")
territory_tier2_slider:set_text("2级城镇领土加成 %")
territory_tier2_slider:set_tooltip_text("在己方 2 级行省（城镇）中的移动力加成。")
territory_tier2_slider:slider_set_min_max(-25, 25)
territory_tier2_slider:slider_set_step_size(0.5)
territory_tier2_slider:slider_set_precision(1)
territory_tier2_slider:set_default_value(0)
territory_tier2_slider:set_is_global(false)
territory_tier2_slider:set_assigned_section("territory_bonuses")

local territory_tier3_slider = mct_mod:add_new_option("territory_tier3", "slider")
territory_tier3_slider:set_text("3级及以上城镇领土加成 %")
territory_tier3_slider:set_tooltip_text("在己方 3 级及以上行省（大城、首府）中的移动力加成。")
territory_tier3_slider:slider_set_min_max(-25, 25)
territory_tier3_slider:slider_set_step_size(0.5)
territory_tier3_slider:slider_set_precision(1)
territory_tier3_slider:set_default_value(0)
territory_tier3_slider:set_is_global(false)
territory_tier3_slider:set_assigned_section("territory_bonuses")

-- ---- Climate Effects Section ----

local climate_section = mct_mod:add_new_section("climate_effects")
climate_section:set_localised_text("气候影响")
climate_section:set_option_sort_function("index_sort")
climate_section:set_description(
    "行军速度会受派系对当地气候适应程度的影响。"
    .. "部队在熟悉气候下行军更快，在陌生恶劣环境下更慢。"
    .. "判定依据为派系对该地区的气候适宜度：适宜、不适或恶劣。\n\n"
    .. "“平衡”方案会奖励适宜气候并惩罚恶劣气候；"
    .. "“纯惩罚”方案则仅施加惩罚。\n\n"
    .. "平衡（轻度）：+2.5% / 0% / -2.5%（适宜 / 不适 / 恶劣）\n"
    .. "平衡（标准）：+5% / 0% / -5%\n"
    .. "纯惩罚（轻度）：0% / -2.5% / -5%\n"
    .. "纯惩罚（标准）：0% / -5% / -10%\n\n"
    .. "启用“自定义气候方案”后将锁定下拉框，可通过滑块直接设置各气候档位修正（步长 0.5%）。",
    false
)

local climate_mode = mct_mod:add_new_option("climate_mode", "dropdown")
climate_mode:set_text("气候模式")
climate_mode:set_tooltip_text("平衡方案会奖励适宜气候并惩罚恶劣气候；纯惩罚方案仅在“不适/恶劣”气候下施加惩罚。")
climate_mode:add_dropdown_value("balanced_light", "平衡（轻度）", "+2.5% / 0% / -2.5%（适宜 / 不适 / 恶劣）")
climate_mode:add_dropdown_value("balanced_standard", "平衡（标准）", "+5% / 0% / -5%（适宜 / 不适 / 恶劣）")
climate_mode:add_dropdown_value("penalty_light", "纯惩罚（轻度）", "0% / -2.5% / -5% — 仅施加惩罚（不适 / 恶劣）")
climate_mode:add_dropdown_value("penalty_standard", "纯惩罚（标准）", "0% / -5% / -10% — 较强惩罚（不适 / 恶劣）")
climate_mode:add_dropdown_value("off", "关闭", "关闭气候移动力影响。")
climate_mode:set_default_value("balanced_light")
climate_mode:set_is_global(false)
climate_mode:set_assigned_section("climate_effects")

local climate_custom_enabled = mct_mod:add_new_option("climate_custom_enabled", "checkbox")
climate_custom_enabled:set_text("启用自定义气候方案")
climate_custom_enabled:set_tooltip_text("启用后将锁定“气候模式”下拉框，改由下方三个气候适宜度滑块直接控制修正。")
climate_custom_enabled:set_default_value(false)
climate_custom_enabled:set_is_global(false)
climate_custom_enabled:set_assigned_section("climate_effects")

local climate_habitable_slider = mct_mod:add_new_option("climate_habitable", "slider")
climate_habitable_slider:set_text("适宜气候 %")
climate_habitable_slider:set_tooltip_text("派系适应良好地区（适宜气候）的移动力加成。")
climate_habitable_slider:slider_set_min_max(-25, 25)
climate_habitable_slider:slider_set_step_size(0.5)
climate_habitable_slider:slider_set_precision(1)
climate_habitable_slider:set_default_value(0)
climate_habitable_slider:set_is_global(false)
climate_habitable_slider:set_assigned_section("climate_effects")

local climate_unpleasant_slider = mct_mod:add_new_option("climate_unpleasant", "slider")
climate_unpleasant_slider:set_text("不适气候 %")
climate_unpleasant_slider:set_tooltip_text("派系耐受较差地区（不适气候）的移动力加成或惩罚。")
climate_unpleasant_slider:slider_set_min_max(-25, 25)
climate_unpleasant_slider:slider_set_step_size(0.5)
climate_unpleasant_slider:slider_set_precision(1)
climate_unpleasant_slider:set_default_value(0)
climate_unpleasant_slider:set_is_global(false)
climate_unpleasant_slider:set_assigned_section("climate_effects")

local climate_uninhabitable_slider = mct_mod:add_new_option("climate_uninhabitable", "slider")
climate_uninhabitable_slider:set_text("恶劣气候 %")
climate_uninhabitable_slider:set_tooltip_text("对派系极端不友好地区（恶劣气候）的移动力加成或惩罚。")
climate_uninhabitable_slider:slider_set_min_max(-25, 25)
climate_uninhabitable_slider:slider_set_step_size(0.5)
climate_uninhabitable_slider:slider_set_precision(1)
climate_uninhabitable_slider:set_default_value(0)
climate_uninhabitable_slider:set_is_global(false)
climate_uninhabitable_slider:set_assigned_section("climate_effects")

-- ---- Tunnelling Modifier Section ----

local tunneling_bonus_section = mct_mod:add_new_section("tunneling_bonus")
tunneling_bonus_section:set_localised_text("地道行军修正")
tunneling_bonus_section:set_option_sort_function("index_sort")
tunneling_bonus_section:set_description(
    "处于地道类姿态（地下通道 / 野兽小径 / 世界树根 / 暗影界通路 / 传送 / 飞艇穿梭）的部队"
    .. "将获得固定加法移动力修正。正值为加成，负值为惩罚。"
    .. "该数值直接叠加在本 Mod 常规移动力修正与原版地道加成之上。",
    false
)

local tunneling_bonus_pct_slider = mct_mod:add_new_option("tunneling_bonus_pct", "slider")
tunneling_bonus_pct_slider:set_text("地道移动力修正 (%)")
tunneling_bonus_pct_slider:set_tooltip_text("部队处于地道类姿态（地下通道、野兽小径、世界树根、暗影界通路、传送、飞艇穿梭）时生效的固定移动力修正。纯加法叠加于本 Mod 常规移动力修正之上。\n\n正值为加成，负值为惩罚。\n\n默认：0（关闭）。")
tunneling_bonus_pct_slider:slider_set_min_max(-50, 50)
tunneling_bonus_pct_slider:slider_set_step_size(2.5)
tunneling_bonus_pct_slider:slider_set_precision(1)
tunneling_bonus_pct_slider:set_default_value(0)
tunneling_bonus_pct_slider:set_is_global(false)
tunneling_bonus_pct_slider:set_assigned_section("tunneling_bonus")

-- ============================================================================
-- PAGE 2: Naval & Seafaring
-- ============================================================================

local page_naval = mct_mod:create_settings_page(PAGE_NAVAL_KEY, 2)

local naval_section = mct_mod:add_new_section("naval_speed")
naval_section:set_localised_text("海战航速")
naval_section:set_option_sort_function("index_sort")
naval_section:set_description(
    "海战航速控制部队在海上的移动力。出海后兵种构成不再参与计算——"
    .. "完全由海战航速取代。\n\n"
    .. "将“最低”和“最高”设为相同值，即可为所有舰队提供固定加成；"
    .. "设为不同值则按舰队规模缩放航速——小舰队更快，大舰队更慢。\n\n"
    .. "舰队规模分档：\n"
    .. "  侦察舰队(1-4) | 劫掠舰队(5-8) | 常规舰队(9-12) | 战列舰队(13-16) | 无敌舰队(17-20)\n\n"
    .. "“最低值”对应最大舰队（无敌舰队），“最高值”对应最小舰队（侦察舰队）。"
    .. "中间档位按 5 档线性插值计算。\n\n"
    .. "两项均设为 0 可关闭海战航速加成（恢复原版表现）。",
    false
)
naval_section:assign_to_page(page_naval)

local naval_min_slider = mct_mod:add_new_option("naval_min", "slider")
naval_min_slider:set_text("最低海战航速 %")
naval_min_slider:set_tooltip_text("最大舰队（无敌舰队，17-20 队）的海上移动力修正。设为与“最高海战航速”相等即为全舰队固定加成。")
naval_min_slider:slider_set_min_max(-50, 100)
naval_min_slider:slider_set_step_size(5)
naval_min_slider:set_default_value(0)
naval_min_slider:set_is_global(false)
naval_min_slider:set_assigned_section("naval_speed")

local naval_max_slider = mct_mod:add_new_option("naval_max", "slider")
naval_max_slider:set_text("最高海战航速 %")
naval_max_slider:set_tooltip_text("最小舰队（侦察舰队，1-4 队）的海上移动力修正。设为与“最低海战航速”相等即为全舰队固定加成。")
naval_max_slider:slider_set_min_max(-50, 100)
naval_max_slider:slider_set_step_size(5)
naval_max_slider:set_default_value(20)
naval_max_slider:set_is_global(false)
naval_max_slider:set_assigned_section("naval_speed")

local seafaring_section = mct_mod:add_new_section("seafaring_bonus")
seafaring_section:set_localised_text("航海传统加成")
seafaring_section:set_option_sort_function("index_sort")
seafaring_section:set_description(
    "为擅长航海的派系提供额外海上移动力：吸血鬼海岸、黑暗精灵、高等精灵、诺斯卡。\n"
    .. "可与海战航速叠加。设为 0 关闭。",
    false
)
seafaring_section:assign_to_page(page_naval)

local seafaring_slider = mct_mod:add_new_option("seafaring_bonus", "slider")
seafaring_slider:set_text("航海传统加成 %")
seafaring_slider:set_tooltip_text("航海派系（吸血鬼海岸、黑暗精灵、高等精灵、诺斯卡）的额外海上移动力，与海战航速叠加。设为 0 关闭。")
seafaring_slider:slider_set_min_max(0, 50)
seafaring_slider:slider_set_step_size(5)
seafaring_slider:set_default_value(0)
seafaring_slider:set_is_global(false)
seafaring_slider:set_assigned_section("seafaring_bonus")

-- ---- Hero Movement Section ----

local hero_section = mct_mod:add_new_section("hero_movement")
hero_section:set_localised_text("英雄移动力")
hero_section:set_option_sort_function("index_sort")
hero_section:set_description(
    "独行英雄（未编入军队）会根据其战场移速获得战役地图移动力加成。"
    .. "速度越快的英雄——尤其是骑乘坐骑后——每回合跑得越远。\n\n"
    .. "计算采用对数压缩曲线：从徒步到骑乘提升最为显著，"
    .. "从骑乘到飞行提升较小，不同飞行单位之间差异微弱。"
    .. "参考基准移速为 35（典型徒步英雄）。"
    .. "移速高于 35 趋向“最高值”，低于 35 趋向“最低值”。",
    false
)
hero_section:assign_to_page(page_naval)

local hero_enabled = mct_mod:add_new_option("hero_enabled", "checkbox")
hero_enabled:set_text("启用英雄移动力")
hero_enabled:set_tooltip_text("启用后，独行英雄将依据战场移速获得移动力修正；关闭则使用原版英雄移动力。新战役默认关闭，旧存档保持原有设置。")
hero_enabled:set_default_value(false)
hero_enabled:set_is_global(false)
hero_enabled:set_assigned_section("hero_movement")

local hero_flat = mct_mod:add_new_option("hero_flat", "checkbox")
hero_flat:set_text("英雄固定加成模式")
hero_flat:set_tooltip_text("启用后，所有独行英雄无视战场移速一律套用“英雄基准值”，忽略英雄最低/最高值并跳过移速查询。需先启用“英雄移动力”。")
hero_flat:set_default_value(false)
hero_flat:set_is_global(false)
hero_flat:set_assigned_section("hero_movement")

local hero_baseline_slider = mct_mod:add_new_option("hero_baseline", "slider")
hero_baseline_slider:set_text("英雄基准移动力 %")
hero_baseline_slider:set_tooltip_text("典型徒步英雄（移速 35，如帝国队长、符文铁匠、法师）的移动力修正百分比。")
hero_baseline_slider:slider_set_min_max(-80, 25)
hero_baseline_slider:slider_set_step_size(5)
hero_baseline_slider:set_default_value(0)
hero_baseline_slider:set_is_global(false)
hero_baseline_slider:set_assigned_section("hero_movement")

local hero_min_slider = mct_mod:add_new_option("hero_min", "slider")
hero_min_slider:set_text("英雄最低移动力 %")
hero_min_slider:set_tooltip_text("最慢英雄（尸车死灵法师，移速 23）的移动力下限。\n必须低于或等于英雄基准值，设高时会自动钳制。")
hero_min_slider:slider_set_min_max(-100, 25)
hero_min_slider:slider_set_step_size(5)
hero_min_slider:set_default_value(-15)
hero_min_slider:set_is_global(false)
hero_min_slider:set_assigned_section("hero_movement")

local hero_max_slider = mct_mod:add_new_option("hero_max", "slider")
hero_max_slider:set_text("英雄最高移动力 %")
hero_max_slider:set_tooltip_text("最快英雄（月鸟炼金术士，移速 120）的移动力上限。\n必须高于或等于英雄基准值，设低时会自动钳制。")
hero_max_slider:slider_set_min_max(-80, 100)
hero_max_slider:slider_set_step_size(5)
hero_max_slider:set_default_value(40)
hero_max_slider:set_is_global(false)
hero_max_slider:set_assigned_section("hero_movement")

local debug_section = mct_mod:add_new_section("debug")
debug_section:set_localised_text("调试")
debug_section:set_option_sort_function("index_sort")
debug_section:set_description("诊断与日志选项。", false)
debug_section:assign_to_page(page_naval)

local logging_enabled = mct_mod:add_new_option("logging_enabled", "checkbox")
logging_enabled:set_text("启用详细日志")
logging_enabled:set_tooltip_text("向 script_log 输出详细诊断信息：包含每支军队的速度评分、挡位选择与效果包数值。")
logging_enabled:set_default_value(false)
logging_enabled:set_is_global(false)
logging_enabled:set_assigned_section("debug")

-- ============================================================================
-- LOCKING: Custom Profile toggle
-- ============================================================================

local custom_sliders = {
    baseline_slider, min_slider, max_slider,
    raid_baseline_slider, raid_min_slider, raid_max_slider,
    size_penalty_slider,
}

-- Sliders overridden by Flat Bonus Mode (Min/Max for movement + raid, plus size penalty).
-- Baseline sliders stay active so the user can still set the flat value.
local flat_locked_sliders = {
    min_slider, max_slider,
    raid_min_slider, raid_max_slider,
    size_penalty_slider,
}

local hero_sliders = {
    hero_baseline_slider, hero_min_slider, hero_max_slider,
}

local hero_flat_locked_sliders = {
    hero_min_slider, hero_max_slider,
}

local HERO_LOCK = "请先启用“英雄移动力”以编辑"
local FLAT_LOCK_REASON = "固定加成模式已开启——全军统一套用基准值"
local FLAT_REQUIRES_CUSTOM = "请先启用“自定义移动力方案”"
local HERO_FLAT_LOCK_REASON = "英雄固定加成模式已开启——所有英雄统一套用基准值"
local HERO_FLAT_REQUIRES_HERO = "请先启用“英雄移动力”"
local TERRITORY_CUSTOM_LOCK = "请先启用“自定义领土方案”以编辑"
local TERRITORY_PRESET_LOCK = "请先关闭“自定义领土方案”以使用预设"
local CLIMATE_CUSTOM_LOCK = "请先启用“自定义气候方案”以编辑"
local CLIMATE_PRESET_LOCK = "请先关闭“自定义气候方案”以使用预设"

local territory_sliders = {
    territory_tier1_slider, territory_tier2_slider, territory_tier3_slider,
}

local climate_sliders = {
    climate_habitable_slider, climate_unpleasant_slider, climate_uninhabitable_slider,
}

-- Helper: apply movement lock state based on current custom + flat toggles.
-- Call whenever either toggle changes.
local function apply_movement_locks()
    local is_custom = custom_enabled:get_selected_setting()
    local is_flat = movement_flat:get_selected_setting()

    preset:set_locked(is_custom, PRESET_LOCK)

    if not is_custom then
        -- Custom off: every custom slider + flat checkbox locked with "enable custom" reason
        movement_flat:set_locked(true, FLAT_REQUIRES_CUSTOM)
        for _, slider in ipairs(custom_sliders) do
            slider:set_locked(true, CUSTOM_LOCK)
        end
    else
        -- Custom on: flat checkbox unlocked; slider locks depend on flat state
        movement_flat:set_locked(false, "")
        baseline_slider:set_locked(false, CUSTOM_LOCK)
        raid_baseline_slider:set_locked(false, CUSTOM_LOCK)
        if is_flat then
            for _, slider in ipairs(flat_locked_sliders) do
                slider:set_locked(true, FLAT_LOCK_REASON)
            end
        else
            for _, slider in ipairs(flat_locked_sliders) do
                slider:set_locked(false, CUSTOM_LOCK)
            end
        end
    end
end

-- Helper: apply hero lock state based on current hero_enabled + hero_flat toggles.
local function apply_hero_locks()
    local is_hero = hero_enabled:get_selected_setting()
    local is_hero_flat = hero_flat:get_selected_setting()

    if not is_hero then
        hero_flat:set_locked(true, HERO_FLAT_REQUIRES_HERO)
        for _, slider in ipairs(hero_sliders) do
            slider:set_locked(true, HERO_LOCK)
        end
    else
        hero_flat:set_locked(false, "")
        hero_baseline_slider:set_locked(false, HERO_LOCK)
        if is_hero_flat then
            for _, slider in ipairs(hero_flat_locked_sliders) do
                slider:set_locked(true, HERO_FLAT_LOCK_REASON)
            end
        else
            for _, slider in ipairs(hero_flat_locked_sliders) do
                slider:set_locked(false, HERO_LOCK)
            end
        end
    end
end

-- Helper: apply territory lock state based on custom toggle.
local function apply_territory_locks()
    local is_custom = territory_custom_enabled:get_selected_setting()
    if is_custom then
        territory_mode:set_locked(true, TERRITORY_PRESET_LOCK)
        for _, slider in ipairs(territory_sliders) do
            slider:set_locked(false, "")
        end
    else
        territory_mode:set_locked(false, "")
        for _, slider in ipairs(territory_sliders) do
            slider:set_locked(true, TERRITORY_CUSTOM_LOCK)
        end
    end
end

-- Helper: apply climate lock state based on custom toggle.
local function apply_climate_locks()
    local is_custom = climate_custom_enabled:get_selected_setting()
    if is_custom then
        climate_mode:set_locked(true, CLIMATE_PRESET_LOCK)
        for _, slider in ipairs(climate_sliders) do
            slider:set_locked(false, "")
        end
    else
        climate_mode:set_locked(false, "")
        for _, slider in ipairs(climate_sliders) do
            slider:set_locked(true, CLIMATE_CUSTOM_LOCK)
        end
    end
end

-- Runtime toggles: fire when user checks/unchecks the checkboxes
custom_enabled:add_option_set_callback(function(context) apply_movement_locks() end, true)
movement_flat:add_option_set_callback(function(context) apply_movement_locks() end, true)
hero_enabled:add_option_set_callback(function(context) apply_hero_locks() end, true)
hero_flat:add_option_set_callback(function(context) apply_hero_locks() end, true)
territory_custom_enabled:add_option_set_callback(function(context) apply_territory_locks() end, true)
climate_custom_enabled:add_option_set_callback(function(context) apply_climate_locks() end, true)

-- Initial lock state: fires after Registry:load() to restore correct lock state.
-- Uses get_selected_setting() to track un-finalized UI state on page switches.
-- Route locks to the page being populated — calling set_locked on a dropdown
-- whose page was destroyed (DestroyChildren on page switch) crashes MCT:
-- the dropdown's _uics cache holds a stale UIC ref, find_uicomponent returns
-- false, and dropdown.lua:104 indexes a boolean.
core:add_listener(
    "pwd_dcm_panel_lock",
    "MctPanelPopulated",
    function(context) return context:mod():get_key() == MCT_MOD_KEY end,
    function(context)
        local page_key = context:page():get_key()
        local function apply_locks()
            if page_key == PAGE_NAVAL_KEY then
                apply_hero_locks()
            else
                apply_movement_locks()
                apply_territory_locks()
                apply_climate_locks()
            end
        end
        -- Defer one tick so MCT finishes wiring popup_menu children before
        -- set_locked fires. Use core's timer_manager (not cm:callback) because
        -- MCT settings files load in both campaign and frontend — `cm` is nil
        -- in frontend. MCT itself uses this pattern for UI timing.
        core:get_tm():real_callback(apply_locks, 0)
    end,
    true
)

out("[PWD5032_DCM] MCT settings panel registered successfully (zh-CN)")
