# 军团管理演进历史

## 2026-12-14
- 立项 `legion_manager`（`!legion_manager.pack`），从本机 `data_script.pack` 核实 WH3 对玩家军队的移动（`move_to` / `move_character`）、攻击（`attack` / `attack_region`）与姿态切换（`force_character_force_into_stance`）API 可行性。
- 确认第一版核心范围：1 主将 + N 成员互斥编组、存档绑定持久化、四大指令（跟随、行省驻守自动出击、攻击、扎营）、右下轮盘 UI 挂载方向，建立 `.Agent/Cache/plan.md` 与 `tasks.md`。
- 完成 T1 存储层：实现纯 Lua `json.lua`（无 `string.find` 扫描、UTF-8/转义/代理对/数字键转字符串）、`state.lua`（CRUD、跨团互斥、指令、reconcile、快照、存档往返）与入口 `legion_manager.lua`（存档回调、first_tick 初始化、唯一 `FactionTurnStart` 监听）；离线单元测试 279 项全绿（Python + lupa）。
- 阶段一任务 B：修复 5 处 WH3 实机接口兼容点（`item_at` 优先、`active_stance`、`logical_position_*`、多路径安全加载、存档前 `reconcile`），实现 `ui.lua`（轮盘入口、上下分区折叠面板、全局单一浮层菜单、新建/改名输入窗、镜头定位）与 8 个独立 UUID 的 v142 `twui.xml` 模板，生成轮盘战旗图标与 512×512 双语封面；新增 `build_pack.ps1` 构建 13 文件 pack。离线测试 294 项 + UI 烟测 55 项全绿。
- 阶段二 UI 与入口接线：入口多路径加载 `orders` 并 `set_env/init`，玩家回合开始先 `reconcile` + 通知 UI，再经 `cm:callback(..., 0.5)` 触发持续指令；`ui.init(state, orders)` 新增 `[停止]` 按钮（`is_busy`/`cancel_queue`）、军团「驻守行省/集结攻击/待命」与成员/散列「跟随主帅/单独攻击/待命」真实指令、行省与敌军敌城浮层选择（来源 `orders.get_player_provinces` / `get_visible_enemy_targets`）及超过 8 项的分页器；修复 `set_image` 局部函数声明顺序导致的图标按钮点击映射中断。UI 烟测 128 项、state 300 项全绿。
- 实机调试与 UI 视觉升级：修复 WH3 沙盒 `math.huge == nil`、`context` 为 `userdata`、`cco` 非 `"function"` 三处真机坑；重绘古铜色轮盘战旗图标，升级为 12 套对称 1px 金边控件模板与双行图标卡片（`13/20`、`行动力 100%`、原版金币/行省/定位图标）；利用 `Portholes` (`300×164`) + `clipchildren="true"` 在 `68×68` 金框内实现零变形高清大头头像；移除多余 `offset="1.00,1.00"` 消除按钮凹陷感。
- 阶段二指令引擎落地与战术迭代：实现 `orders.lua`（单飞串行队列、执行期动态 `PendingBattle`/`DilemmaIssuedEvent` 熔断、`test_orders.lua` 167 项通过）；将合击升级为三阶段（先聚集 → 一起走到目标旁 → 大部分到位由末队主攻，AP 不足轮换下一队，敌方撤退逃走自动重复追击）；将攻击拆分为「攻击敌军」与「攻占行省」（优先打该省最近敌城，全占后自动原地待命）；目标筛选范围收口为当前行省 + 往外扩 1 个相邻行省（1 跳 BFS）。

## 2026-12-15
- 同步更新项目与工作空间 `.Agent/` 文档，整理阶段二成果并推送至私有仓库 `Gao-LKe/wh3-mods`。
- 指令层重构：移除单个军队指令只保留军团指令（副队默认跟随主帅）；修复 `orders.lua` 调用未定义 `first_call` 的实机 Bug；改为按军团隔离的任务队列 + 400ms 起动探针（遇阻换侧翼点，不再干等 8s）；合击改为扇形铺桩 + 5 格支援圈过半 + 主帅优先主攻 + 敌逃直追；打完仗后（自动/手动战斗）自动切回跟随主帅；1 跳行省邻接图缓存。单测 state 307 / orders 184 / ui 173 全绿，已部署 `data/`。
- 驻守自动分避战：`orders.lua` 新增轻量自动分估算（兵种阶位权重 × 兵种经验等级加成 + 领主/英雄等级分，阶位按 `unit_key` 缓存），驻守发现敌军时若军团分低于敌军分 65% 则提示 `orders_garrison_avoid` 并跳过迎击、继续常规驻守（收拢/待命/回防省会）；`ui.lua` 补齐中英文提示。单测 state 307 / orders 207 / ui 173 全绿，已重新打包部署 `data/`。
