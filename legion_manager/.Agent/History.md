# 军团管理演进历史

## 2026-12-14
- 立项 `legion_manager`（`!legion_manager.pack`），从本机 `data_script.pack` 核实 WH3 对玩家军队的移动（`move_to` / `move_character`）、攻击（`attack` / `attack_region`）与姿态切换（`force_character_force_into_stance`）API 可行性。
- 确认第一版核心范围：1 主将 + N 成员互斥编组、存档绑定持久化、四大指令（跟随、行省驻守自动出击、攻击、扎营）、右下轮盘 UI 挂载方向，建立 `.Agent/Cache/plan.md` 与 `tasks.md`。
- 完成 T1 存储层：实现纯 Lua `json.lua`（无 `string.find` 扫描、UTF-8/转义/代理对/数字键转字符串）、`state.lua`（CRUD、跨团互斥、指令、reconcile、快照、存档往返）与入口 `legion_manager.lua`（存档回调、first_tick 初始化、唯一 `FactionTurnStart` 监听）；离线单元测试 279 项全绿（Python + lupa）。
- 阶段一任务 B：修复 5 处 WH3 实机接口兼容点（`item_at` 优先、`active_stance`、`logical_position_*`、多路径安全加载、存档前 `reconcile`），实现 `ui.lua`（轮盘入口、上下分区折叠面板、全局单一浮层菜单、新建/改名输入窗、镜头定位）与 8 个独立 UUID 的 v142 `twui.xml` 模板，生成轮盘战旗图标与 512×512 双语封面；新增 `build_pack.ps1` 构建 13 文件 pack。离线测试 294 项 + UI 烟测 55 项全绿。
