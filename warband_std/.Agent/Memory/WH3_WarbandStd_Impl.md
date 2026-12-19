# WH3 Warband Std 实现说明（独立 Lua 运行时版）

## 1. 背景与架构选择

- 最初做过「原版战帮升级 DB 表离线生成」方案（8 张 TWDB 表 + 皮肤），但用户要求**不预置任何兵种/文化清单，进游戏加载 Mod 后再扫描所有兵种**（含其他 Mod 新增兵种）。
- 原生战帮升级数据（升级组/路线/费用/UI）是启动时编译的 DB 表，Lua 运行时无法扩充；因此改为**纯 Lua 独立实现**：运行时 CCO 扫描 → 内存目录 → 自建按钮/面板 → `convert_unit` 换兵 + 手动调等级 + 扣金币。原 DB 表与生成工具已全部移除。

## 2. 运行时数据（catalog）

首个 `cm:add_first_tick_callback` 只注册监听器，**不在进游戏第一个 tick 自动扫描**；用户首次点击兵牌栏升级按钮（`open_panel`）时才执行 `build_catalog()`：

- 兵种范围（复刻原生「部队与法术浏览器」）：由 `cm:get_local_faction():command_queue_index()` 查 `common.get_context_value("CcoCampaignFaction", cqi, "CultureContext.Key")` 得玩家文化 key；再查 `common.get_context_value("CcoCultureRecord", culture_key, "GroupedUnitList(true)...")`（与原版 `spell_browser.twui.xml` 单位页列表同源的 `CcoCultureRecord.GroupedUnitList(true)`），遍历 `At(g).GroupedList.At(u).UnitContext.Key` 收集该文化在浏览器中展示的全部兵种 key 作为白名单；查不到白名单时不回退全量、直接失败并写日志。
- 全量字段来源：`cco("CcoCampaignRoot", ""):Call("DatabaseRecords(\"CcoMainUnitRecord\")")`（1-based，`#list`；失败回退 `DefaultDatabaseRecord("CcoMainUnitRecord"):Call("RecordList")`），逐条 `rec:Call(字段)` 读取：
  - `Key`、`Name`、`Tier`、`BaseCost`（缺省回退 `RecruitmentCost`、`Cost`）、`IsRenown`、`IsNaval`、`IconPath`（缺省回退 `ui/units/icons/<key>.png`）、`UiUnitGroupContext.ParentGroup.Key`（兼容拆开逐级调用）
- 过滤顺序：非白名单文化兵种 → RoR/IsRenown → IsNaval → 非 5 类 → Tier 不在 1..5。
- 过滤：
  - key 含 `ror` 词元 或 `IsRenown == true` → 精英排除
  - `IsNaval == true` → 排除
  - parent group 映射：`flying_war_machine`→`artillery_war_machines`，仅保留 5 类（infantry / missile_infantry / cavalry_chariots / missile_cavalry_chariots / artillery_war_machines）
  - `Tier` 必须在 1..5
  - `IsRecruitmentDisabled == true` → 非玩家派系可招募范围，排除
- 目录结构：`units[key] = {key,name,tier,cost,class}`；`groups[class][tier] = {units={...}, avg_cost=均值}`。

## 3. 规则

- 选中一个普通兵种（领主/英雄卡通过 `CcoCampaignUnit.CharacterContext.CQI` 识别并拒绝）。
- 可升级目标：同 class 的 `tier+1`（需等级 7，扣 3 级）与 `tier+2`（需等级 9，扣 5 级）；
  目标列表为该阶级本派系全部兵种，可任意选（不分支）。
- 费用（独立运行时可直接拿单兵招募价，已改为精确兵种公式）：`raw = (目标兵种 BaseCost − 原始兵种 BaseCost) × 0.1 × (6 + (10 − 原始阶级))`；`raw<=0 → 0`；否则 `floor(raw+0.5)`。每个目标行单独计算。
- 目标等级：`max(0, cur_rank − subtracted_rank)`。

## 4. 换兵执行

1. 重新定位源单位（force cqi → `cm:get_military_force_by_cqi`，按 cqi 匹配）。
2. 校验等级 / 金币；`cm:treasury_mod(faction_key, -cost)` 扣费（失败则回滚）。
3. `cm:convert_unit(old_cqi, target_key)`（游戏脚本 `wh3_dlc29_nag_mortarchs.lua` 实证可用；会删除旧单位并生成新单位）。
4. 对比转换前后 force 内单位 CQI 集合定位新单位（找不到则按 target_key 查）。
5. `cur = new_unit:experience_level()`；`delta = desired − cur`：>0 调 `cm:add_experience_to_unit(new_unit, delta)`；<0 尝试 `cco("CcoCampaignUnit", cqi):Call("DevLevelUp("..delta..")")`。

## 5. UI

- 按钮：沿用 buyLevel 方案注入 `button_group_army`（`ui/templates/square_medium_button.twui.xml` + `warband_std_btn.png`），id `warband_std_btn`；tooltip 显示选中兵种；点击开/关面板。
- 面板：`warband_std_panel.twui.xml`（900×600，`default` / `icon` / `card` / `card_sel` / `card_locked` / `source` / `bar` / `tab` / `tab_sel` 状态）、`warband_std_label.twui.xml`（多状态文本模板）。参照 `army_templates` 的 CreateComponent + label + text button + `PropagatePriority` 模式。
- 五类兵牌浏览器布局（900×600，支持同阶转换）：
  - 右侧竖排 5 个类别页签按钮（id `wstd_tab_<class>`，56×56，x=824 / y=120+66*i，`tab` 暗金框 / `tab_sel` 亮金框 + 五类暗金图标 `warband_std_icon_*.png`）；默认 `active_class="infantry"`；打开时若选中普通兵种则 `active_class = entry.class` 并 `page_of_unit_in_class` 定位到源兵种所在页。
  - 主区展示当前类别全部兵牌（`get_class_cards(cls)` 按 tier/cost/key 排序），5 列 × 2 行 = 10 张/页，单组分页按钮 `wstd_prev` / `wstd_next`、页码 `wstd_page_lbl`；卡片 124×160，卡片 id `wstd_card_<unit_key>`。
  - 卡片状态：`source` 红框（源兵种）、`card_sel` 亮金框（点击高亮选中）、`card_locked` 暗化边框 + 锁图标（可升级目标但等级不足）、`card` 普通；卡面图标 62×100、名称、阶级（可升级则显示同阶/需 X 级）、升级费用或「当前兵种 / 不可升级」。
  - 底部 `bar`（860×108）显示已选兵牌图标/名称/阶级；若选中项是该源兵种合法目标（同阶/跨 1/跨 2 阶）显示等级要求/升级后等级、所需金币与「确认升级」按钮（`wstd_upgrade`）；无源兵种或跨类时进入浏览模式，仅显示征募价格与提示，不出现升级按钮。
  - `CARD_PREFIX` / 状态与模板内 `SetImagePath` 图标（源卡、目标卡、锁定、箭头、页签图标）都走 `warband_std_panel.twui.xml` 的 `icon` 空白图状态。
- 点击统一由 `ComponentLClickUp` 分发；其他区域点击延迟 50ms 刷新按钮 tooltip。

## 6. 日志与未验证点

- `DEBUG = true`，日志文件：游戏根目录 `warband_std_debug.txt`（`io.open` 追加）。
- 进游戏需重点验证（首次实测看日志）：
  1. `DatabaseRecords("CcoMainUnitRecord")` 是否返回全量记录（日志 `source=` 与 `size=`；若失败看是否回退 `DefaultDatabaseRecord.RecordList` 及 rec[1..3] 字段探针）。
  2. `IsRecruitmentDisabled` 是否按玩家派系过滤（若全部为 false，需改用其它过滤策略，如 `military_force:can_recruit_unit` 或 `UiUnitGroupContext` + 派系信息）。
  3. `BaseCost` / `RecruitmentCost` 哪个返回招募价（否则回退 `Cost`）。
  4. `cm:convert_unit` 后新单位是否即时出现在 force 中、等级是否重置；`add_experience_to_unit` / `DevLevelUp` 是否生效。
  5. 面板/行组件创建、优先级、点击事件是否正常。
- 扫描 2800+ 条记录 × 8 次 CCO 查询可能有 1–3s 卡顿（日志记录 `os.clock()` 耗时）；若过慢可改成分帧/仅按需扫描。

## 7. 参考

- CCO 文档：`chadvandy/tw_modding_resources` → `WH3/cco/documentation.html`（`CcoMainUnitRecord`、`CcoCampaignUnit`、`CcoUiUnitGroupingRecord`）。
- 游戏脚本：`wh3_dlc29_nag_mortarchs.lua`（`cm:convert_unit`、遍历 force unit_list）、`wh3_campaign_magic_items.lua`（CCO Call 带 `DatabaseRecordContext` 参数）、`wh3_dlc29_glottkin_marks_of_nurgle.lua`（`unit:experience_level()`）。
- 本地 UI/按钮模式：`buyLevel/src/script/campaign/mod/buyLevel.lua`、`army_templates/src/script/army_templates/ui.lua`。
