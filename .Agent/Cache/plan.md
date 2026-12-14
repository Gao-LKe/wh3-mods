# Implementation Plan: buyLevel 单兵升级（指定兵牌）

## Overview

为 BuyLevel Mod 增加"升级领主军队中指定兵牌"的能力：兵牌栏打开时点击某张 unit 卡选中目标，底部 [兵种升级] 按钮从"整队升级"切换为"仅升级该单位"；未选中任何兵牌（或切换领主/关闭兵牌栏后）恢复整队升级语义。同时为 buyLevel 重建丢失的源码工程（src/tools/dist）。

## Architecture Decisions

- **目标单位定位**：监听 `ComponentLClickUp`，从被点击组件向上回溯到 `LandUnit N` / `AgentUnit N` 卡片根节点，用 `uic:GetContextObjectId("CcoCampaignUnit")` 取得 unit CQI（原版 `wh3_prologue_kislev_expedition_start.lua` 用同一方式取 `CcoCampaignCharacter` CQI，机制一致）。
- **CQI → unit 接口**：遍历 `military_force:unit_list()`，按 `unit:command_queue_index() == cqi` 匹配；找不到即视为目标失效，回退整队。
- **升级 API**：`cm:add_experience_to_unit(unit, RANKS_PER_CLICK)`。原版多个 DLC 脚本在用（`wh2_dlc16_flesh_lab.lua`、`wh3_dlc29_*`），第二参数为 rank 数，与现有整队接口语义一致。
- **费用**：单兵费用 = 卡片 CCO `UpkeepCost` × army 倍率（沿用 `buyLevel_army_multiplier`），向上取整。取不到有效维护费时不进入单升模式（tooltip 保持整队）。
- **角色单位卡**：CCO `IsCharacter == true` 的卡（领主/英雄单位）不作为单升目标，避免与 [领主升级] 重叠；选中它仍按整队处理。
- **选择生命周期**：点击其他兵牌替换目标；`CharacterSelected` 切换到不同 character、兵牌栏关闭 `PanelClosedCampaign("units_panel")`、目标在军队中失效时清空缓存。
- **工程结构**：对齐 `army_templates`/`dont_recruit_it`：`src/`（脚本与 UI 资源）、`tools/build_pack.ps1`（零依赖 PFH5 打包）、`dist/`（构建产物）。
- **部署**：构建产物同步到 `workshop/content/1142710/3751933623/buyLevel.pack`（该 Mod 实际生效位置，与工作区 `asset/buyLevel.pack` md5 一致）；覆盖前备份原包到 `.Agent/Cache/`。

## Task List

### Phase 1: 源码工程重建
- [ ] Task 1: 从现有 pack 解出源码，建立 `buyLevel/src`、`buyLevel/tools`，打通构建链

### Phase 2: 单兵升级功能
- [ ] Task 2: buyLevel.lua 实现兵牌选择、单兵升级、tooltip 与失效回退

### Checkpoint: 功能完成
- [ ] 打包成功，PFH5 内文件路径/数量与基线一致
- [ ] 游戏内：选中兵牌单升、未选中整队、切换领主清空，均符合预期

### Phase 3: 收尾
- [ ] Task 3: 部署到 workshop 目录并游戏内验证
- [ ] Task 4: 更新 buyLevel 项目文档（Readme/History/Memory）

## Risks and Mitigations

| Risk | Impact | Mitigation |
|------|--------|------------|
| `GetContextObjectId("CcoCampaignUnit")` 返回非 CQI 或空 | 单升无法定位 | 游戏内验证；空值/0 时回退整队，不影响现有功能 |
| 点击事件目标是卡片的子组件 | 选不中目标 | 沿 Parent 向上回溯，最多 12 层，到 `units` 容器为止 |
| 单位维护费取不到 | 费用错误 | 无有效 UpkeepCost 时不进入单升模式，按钮保持整队 |
| 选中卡所属单位在军队变化后失效 | 升错/无目标 | 点击瞬间遍历 unit_list 校验，找不到即清空并回退整队 |
| 重建源码与原 pack 行为不一致 | 回归 | 基线源码直接来自现有 pack；重新打包后对比文件清单与内容 |

## Open Questions

- 部署位置已确认：游戏 `data/` 目录。创意工坊包（3751933623）未同步，如需发布需另行复制/上传。
- 最终实现已从"单兵目标缓存"迭代为"按钮点击时实时扫描兵牌选中状态（含 Shift 范围多选）"，详细实现见 `buyLevel/.Agent/Memory/WH3_BuyLevel_Impl.md`。
