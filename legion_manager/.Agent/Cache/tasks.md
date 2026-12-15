# 军团管理 驻守自动分避战任务清单

### Task 1: 实现自动分估算与驻守避战判定
- [x] 在 `orders.lua` 实现阶位权重/兵种等级/领主英雄等级评分与 `unit_tier_cache`
- [x] `plan_garrison_task` 发现敌军时比较军团分与敌军队分，`< 敌军分 * 0.65` 则提示 `orders_garrison_avoid` 并走常规驻守
- [x] `ui.lua` 补齐 `orders_garrison_avoid` 中英文文案
- [x] `tools/test_orders.lua` 扩展 mock（兵种阶位/经验、英雄、角色列表、`rank`）并新增避战/迎击/阈值/属性权重用例
- **验收**：`test_orders.lua` 全绿；弱军驻守不出击且提示避战、强军正常出击、阈值两侧行为符合 65%
- **涉及文件**：`src/script/legion_manager/orders.lua`、`src/script/legion_manager/ui.lua`、`tools/test_orders.lua`

### Task 2: 回归测试、打包部署与文档同步
- [x] `test_state.lua`、`test_orders.lua`、`test_ui.lua` 全部通过
- [x] 运行 `tools/build_pack.ps1` 并同步 `dist/!legion_manager.pack` 到游戏 `data/`
- [x] 更新 `.Agent/Memory/Orders_Layer.md`、`.Agent/History.md`（必要时 `Readme.md`）
- **验收**：三套测试 0 失败，pack 已更新，文档与实现一致
- **涉及文件**：`dist/!legion_manager.pack`、游戏 `data/`、`.Agent/` 文档
