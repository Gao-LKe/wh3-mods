# 战帮升级标准化（Warband Std）

《全面战争：战锤3》战役 Mod。**独立 Lua 运行时方案**：不依赖原版战帮升级 DB / UI，进战役后通过 CCO 扫描游戏当前加载的全部兵种（含其他 Mod 新增兵种），在内存中构建升级目录，自建兵牌栏按钮与升级面板。

## 规则

- **覆盖兵种类别（5 类，取自 `CcoMainUnitRecord.UiUnitGroupContext.ParentGroup.Key`）**：
  - `infantry` 步兵 / `missile_infantry` 射手 / `cavalry_chariots` 骑兵 / `missile_cavalry_chariots` 骑射 / `artillery_war_machines` 炮兵（`flying_war_machine` 归入炮兵）
  - 怪兽/巨兽/领主英雄/海军等一律不做。
- **排除精英**：`IsRenown == true` 或 unit key 含 `ror` 词元。
- **限制玩家派系兵种**：运行时用 `CcoMainUnitRecord.IsRecruitmentDisabled`（缺省按玩家派系判断）过滤非本派系单位。
- **不分支、同阶可转、最多跨 2 阶**：同类别内按 `Tier` 分组；`t → t`（同阶转换，不扣级）、`t → t+1`、`t → t+2` 可升级；目标必须与源兵种处于同一**细分兵种类型小组**（原生 `ui_unit_groupings` 表按 key 静态分组：步兵分长兵器/中等兵器/短兵器/特殊兵器 4 组，射手分普通射手/混合武器 2 组，骑兵与战车 1 组，骑射与远程战车 1 组，炮兵与战争机器 1 组），组内任意转换（排除自身），未识别类型单独成组。
- **等级门槛**：跨 1 阶需单位 7 级（升级后扣 3 级），跨 2 阶需 9 级（升级后扣 5 级）；同阶转换无等级要求且保持当前等级。
- **费用**：因独立 Lua 运行时可直接读取具体兵种招募价，采用精确兵种公式：
  `(目标兵种招募价 − 原始兵种招募价) × 0.1 × (6 + (10 − 原始阶级))`，四舍五入，负数按 0；
  招募价取 `CcoMainUnitRecord.BaseCost`。每条目标行的费用按该目标兵种单独计算。

## 运行时流程

1. **不随进游戏自动扫描**：首个 tick 仅注册监听器；首次点击兵牌栏升级按钮时（`open_panel`）才延迟构建目录。兵种范围复刻原版「部队与法术浏览器」：由玩家派系文化（`CcoCampaignFaction.CultureContext.Key`）查 `CcoCultureRecord.GroupedUnitList(true)` 拿到浏览器同款该文化兵种 key 集合；再用 `cco("CcoCampaignRoot", ""):Call("DatabaseRecords(\"CcoMainUnitRecord\")")`（失败回退 `DefaultDatabaseRecord("CcoMainUnitRecord"):Call("RecordList")`）逐条 `rec:Call(字段)` 读取 `Key / Name / Tier / BaseCost（回退 RecruitmentCost / Cost）/ IsRenown / IsNaval / UiUnitGroupContext.ParentGroup.Key / IconPath`，只保留该文化集合内兵种，再按 5 类/阶级过滤后建内存目录（按类别 × 阶级，含组均价）。
2. 兵牌栏 `button_group_army` 注入按钮 `warband_std_btn`（暗金长剑图标），tooltip 显示当前选中兵种。
3. 点击按钮打开 1500×900 大面板（参考原版战帮升级树）：左上源兵种大兵牌（红框）+ 名称牌 +「选择一项升级」；右侧 5 个自绘圆形大类按钮；主区按细分小分组泳道 × 阶级 1..5 列一次展示当前大类全部兵牌（带横向金色连接线与列间箭头，自适应牌宽），有源兵种时不可转换兵牌灰度+锁图标+暗框、可转换目标彩色，点击目标牌后底部栏显示所需金币与「确认升级」。
4. 点击目标卡片选中（亮金框高亮），底部操作栏显示已选目标、等级要求/升级后等级、所需金币与「确认升级」按钮；确认后校验等级与金币 → `cm:treasury_mod` 扣费 → `cm:convert_unit(unit_cqi, target_key)` 换兵 → 找到新单位后按目标等级差调用 `cm:add_experience_to_unit`（过低时尝试 `DevLevelUp`）。

## 目录结构

```
warband_std/
├── src/script/campaign/mod/warband_std.lua   # 目录扫描、规则、按钮、面板、换兵（单文件）
├── src/ui/campaign ui/
│   ├── warband_std_panel.twui.xml            # 面板 + 兵牌卡片/源卡/底栏/图标模板
│   └── warband_std_label.twui.xml            # 多状态文本模板
├── src/ui/skins/default/
│   ├── warband_std_btn.png                 # 64×64 按钮图标（暗金长剑）
│   ├── warband_std_icon_{inf,mis,cav,mcav,art}.png  # 五类兵种暗金图标（标题栏类别标志）
│   ├── warband_std_panel_bg.png            # 780×600 面板底纹
│   ├── warband_std_arrow.png               # 暗金升级指向箭头
│   └── warband_std_lock.png                # 等级不足锁定图标
├── tools/
│   ├── gen_assets.py                          # 生成贴图资源与 512×512 封面
│   └── build_pack.ps1                         # 零依赖 PFH5 打包
├── dist/warband_std.pack / .png
└── asset/
```

## 构建与部署

```bash
uv run --no-project --with pillow python tools/gen_assets.py
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/build_pack.ps1
```

部署：复制 `dist/warband_std.pack` 与封面到游戏 `data/`（已部署，2026-12-19）。

## 调试

- 当前 `DEBUG = true`，日志追加写入游戏根目录 `warband_std_debug.txt`：目录扫描起点/数量/各分类阶级统计、点击升级前后 cqi/等级/费用/convert 结果。
- 验证通过后可把 `DEBUG` 改为 `false`。

## Experience

- 原生战帮升级（DB 表 + 原版 UI）在运行时无法由 Lua 扩充，要“加载 Mod 后扫描全兵种（含其他 Mod）”只能自建 Lua 系统。
- WH3 脚本侧可用接口（来自游戏脚本实证 / CCO 文档）：
  - `common.get_context_value("CcoMainUnitRecord", seed, "RecordList.At(i).Key")`：遍历所有 main unit records（`RecordList` 文档："Return a context list of all main units"）
  - `CcoMainUnitRecord` 字段：`Key / Name / Tier / BaseCost / Cost / IsRenown / IsNaval / UiUnitGroupContext.ParentGroup.Key / IsRecruitmentDisabled`（缺省按玩家派系）
  - 换兵：`cm:convert_unit(cqi, target_key)`（`wh3_dlc29_nag_mortarchs.lua` 实证；会删除旧单位并生成新单位）
  - 等级：`unit:experience_level()`、`cm:add_experience_to_unit(unit, delta)`
  - CCO 方法带参表达式语法：`:Call("Func(DatabaseRecordContext(\"CcoX\", \"key\"))")`（`wh3_campaign_magic_items.lua` 实证）

## Advice

- 规则常量在 `warband_std.lua` 顶部：`CLASS_DEFS`、`TIER_STEP`（等级门槛/扣级）、`calc_cost()`。
- 面板/行/标签均为自建 twui 模板，不覆盖任何原版界面文件，与主要 UI Mod 兼容。

## TODO

- [ ] 进游戏实测：`RecordList` 表达式是否可用与扫描耗时、`IsRecruitmentDisabled` 是否准确过滤本派系兵种、`convert_unit` 后新单位定位与等级设置、面板点击/分页/关闭交互
- [ ] 根据 `warband_std_debug.txt` 结果修正接口细节后关闭 `DEBUG`
- [ ] 可选：成功后补充多选/批量升级、MCT 费用倍率配置
