-- BuyLevel — MCT 配置
-- 依赖：groovy_mct（提供 text_input / action 类型）

local language = common.get_context_value("LocLanguage")
local is_cn = (language == "CN" or language == "ZH")

local mct = get_mct()
if not mct then
    out("BuyLevel: get_mct() returned nil, mod configuration unavailable")
    return
end

local mct_mod = mct:register_mod("buyLevel")
mct_mod:set_title(is_cn and "BuyLevel 一键升级" or "BuyLevel - One Click Upgrade")
mct_mod:set_author("BuyLevel")
mct_mod:set_description(is_cn
    and "兵牌栏底部一个升级按钮：\n未选中兵牌：扣 (军队总维护费 × army 倍率) 金币 = 整队每个单位 +1 级\n选中兵牌（支持 Shift 范围多选）：升级选中的兵牌，费用为各兵牌维护费 × army 倍率之和\n选中领主/英雄：扣 (当前 rank × lord 倍率 × 100) 金币 = 该角色 +1 级"
    or "One upgrade button in the unit panel:\nNo selection: spend (army upkeep × army multiplier) gold = every unit +1 rank\nSelected cards (Shift range select supported): upgrade selected units, cost = sum of unit upkeep × army multiplier\nSelected lord/hero: spend (rank × lord multiplier × 100) gold = that character +1 level")

-- 1. 兵种升级倍率（army units）
local opt_army = mct_mod:add_new_option("buyLevel_army_multiplier", "text_input")
opt_army:set_text(is_cn and "兵种升级倍率 (×维护费)" or "Unit upgrade multiplier (× upkeep)")
opt_army:set_tooltip_text(is_cn
    and "输入数字 0.1 ~ 100\n公式：整队扣金币 = 军队总维护费 × 此值；选中兵牌时 = 该单位维护费 × 此值\n默认 1 = 1 个月维护费换 +1 级"
    or "Number 0.1 ~ 100\nFormula: whole army = army upkeep × this value; selected units = unit upkeep × this value\nDefault 1 = 1 month upkeep for +1 rank")
opt_army:set_default_value("1")

-- 2. 领主升级倍率（lord rank）
local opt_lord = mct_mod:add_new_option("buyLevel_lord_multiplier", "text_input")
opt_lord:set_text(is_cn and "角色升级倍率 (×rank ×100)" or "Character upgrade multiplier (× rank × 100)")
opt_lord:set_tooltip_text(is_cn
    and "输入数字 0.1 ~ 100\n公式：扣金币 = 选中领主/英雄当前 rank × 此值 × 100\n默认 1 = 升 1 级花 (rank × 100) 金币"
    or "Number 0.1 ~ 100\nFormula: gold spent = selected lord/hero rank × this value × 100\nDefault 1 = (rank × 100) gold for +1 level")
opt_lord:set_default_value("1")

-- 3. 保存按钮（action 类型，groovy_mct 提供）
local save_btn = mct_mod:add_new_option("buyLevel_save_btn", "action")
save_btn:set_button_text(is_cn and "保存" or "Save / Apply")
save_btn:set_tooltip_text(is_cn
    and "点击后立即把当前值应用到兵牌栏按钮（无需关闭 MCT）"
    or "Apply the current value to the in-game button immediately")
save_btn:set_callback(function()
    out("BuyLevel: settings saved")
end)
