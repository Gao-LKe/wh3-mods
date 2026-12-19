# Tasks

- [x] 调研：原生战帮 DB 方案 → 确认原生表不可运行时扩充，改用独立 Lua
- [x] 调研 CCO/脚本 API：`RecordList`、`UiUnitGroupContext.ParentGroup.Key`、`Tier`、`BaseCost`、`IsRenown`、`IsRecruitmentDisabled`、`cm:convert_unit`、`cm:add_experience_to_unit`、`unit:experience_level()`
- [x] 编写单文件 `warband_std.lua`（扫描目录 / 规则 / 按钮 / 面板 / 换兵 / 日志）
- [x] 编写面板与文本 twui 模板、生成按钮图标与封面
- [x] Lua 语法检查通过、打包 `dist/warband_std.pack` 并部署到游戏 `data/`
- [x] 更新项目与工作空间 `.Agent/` 文档
- [ ] 进游戏实测（查看 `warband_std_debug.txt`，按结果修正接口细节）
