# 军团管理（Legion Manager）任务清单

## T0: WH3 底层技术调研（Claude Code 只读执行）
- **状态**：`completed`
- **交付物**：`.Agent/Memory/Tech_Research.md`
- **内容**：右下轮盘 UI 容器路径与按钮模板；玩家活跃野战军队/兵力人数/维护费/行动力 API；行省与可见已开战敌军/敌城查询 API；存档回调签名与 `army_templates` 可复用 UI/打包规范。

## T1: 存储层 `json.lua` + `state.lua` + 入口骨架（Slice 1）
- **状态**：`completed`（2026-12-14，离线测试 279 项全绿）
- **依赖**：T0
- **交付物**：`json.lua`、`state.lua`、`legion_manager.lua`（存档桥接 + 玩家回合开始监听骨架）、离线单元测试脚本。
- **验收**：编组 CRUD、跨团互斥、入团自动补主帅、灭队直接移除与主帅顺延、JSON 往返编解码（含中文与数字键）测试全绿。

## T2: 指令引擎 `orders.lua`（Slice 2）
- **状态**：`pending`
- **依赖**：T1
- **交付物**：`orders.lua` + 挂接 `legion_manager.lua` 玩家回合开始自动执行。
- **验收**：单队跟随（含回合开始自动跟）、军团驻守行省扫敌 + `rally_then_attack`、单队/军团攻击、串行单飞队列 + 执行期临时遇战/弹窗熔断 + 离线 mock 测试全绿。

## T3: 右下轮盘 UI 与上下分区折叠面板 `ui.lua`（Slice 3）
- **状态**：`in_progress`（2026-12-14 阶段一 UI 骨架完成：轮盘入口、上下分区折叠面板、全局单一浮层菜单、新建/改名输入窗、定位；行省/敌军敌城选择子窗与指令执行随 T2 二期接入）
- **依赖**：T0（轮盘挂点确认）、T1、T2
- **交付物**：`ui.lua` + `src/ui/legion_manager/*.twui.xml` + 轮盘图标。
- **验收**：轮盘 1 按钮开关面板；上区军团折叠下拉、下区散列军队；展示兵力/维护费/AP%/状态；全局单一浮层下拉菜单（`[指令 ▾]`、`[加入军团 ▾]`）与行省/敌军敌城选择子窗；中英双语；严禁 `str:find(..., 1, true)`。

## T4: 打包、封面、审查与游戏实测（Slice 4）
- **状态**：`in_progress`（2026-12-14 打包脚本、512×512 双语封面与 `!legion_manager.pack` 构建完成；待游戏内实测）
- **依赖**：T3
- **交付物**：`tools/build_pack.ps1`、`dist/!legion_manager.pack`、`dist/!legion_manager.png`（512×512）。
- **验收**：部署至 `data/`，`lua_mod_log.txt` 零报错，全流程游戏实测通过，回写文档。

## T3.5: 阶段一 UI 视觉升级（2026-12-14，当前执行）

### S1: 头像数据与文案数据层
- **状态**：`pending`
- **交付物**：`state.lua`（`portrait_path`、`unit_capacity`）、`test_state.lua`。
- **验收**：CCO `PortraitPath` 经 pcall 写入详情并透传快照；读不到为空串；单元测试全绿。

### S2: twui 模板升级与新增
- **状态**：`pending`
- **交付物**：`gen_twui.py`、`src/ui/legion_manager/{row,subrow,button,panel,label}.twui.xml`、新增 `icon/portrait_frame/badge_label/value_label.twui.xml`。
- **验收**：全部 v142、独立 `8-4-4-16` UUID；row/subrow/button 双层金边；icon/portrait_frame 支持缩放；按钮文字居中。

### S3: ui.lua 双行图标卡片重构
- **状态**：`pending`
- **交付物**：`ui.lua`。
- **验收**：860px 面板；军团卡 56px、成员子行缩进 22px、散列卡 60px；全图标化数值、头像/金星、无 `|`、无 strength、无 AP；无正常渲染日志。

### S4: 测试、打包与文档
- **状态**：`pending`
- **交付物**：`test_ui.lua`、`dist/!legion_manager.pack`、`.Agent/Memory/Tech_Research.md` 等文档。
- **验收**：state + UI 测试全绿；pack 包含全部新模板与源码；文档记录 CCO 实测路径。

## Checkpoint: After T3.5-S1..S4
- [ ] `run_lua.py tools/test_state.lua` 返回 0
- [ ] `run_lua.py tools/test_ui.lua` 返回 0
- [ ] `build_pack.ps1` 构建成功且文件列表包含新模板
- [ ] 打包内容与源码一致，无调试脚本进入 pack
