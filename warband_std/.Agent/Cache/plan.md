# Plan：全兵种战帮升级（Warband Std）

## 当前方案（2026-12-19 改为独立 Lua 运行时）
1. 进战役 first tick + 1s：`CcoMainUnitRecord.RecordList` 扫描全游戏 main unit records，按 5 类（`UiUnitGroupContext.ParentGroup.Key`）+ Tier + `IsRenown`/`IsRenown`/`IsNaval`/`IsRecruitmentDisabled` 过滤，建内存目录与组均价。
2. 兵牌栏注入 `warband_std_btn`；面板 `warband_std_panel` 分页展示所选普通兵种的跨 1/2 阶目标（等级门槛 7/9、扣级 3/5、费用公式、状态）。
3. 升级执行：扣金币 → `cm:convert_unit` → 定位新单位按目标等级 `cm:add_experience_to_unit` / `DevLevelUp`。
4. 日志 `warband_std_debug.txt` 供首次进游戏验证。

## 已废弃
- 原版战帮升级 DB 表离线生成方案（8 张 TWDB 表 + 原版页签皮肤）已全部移除。
