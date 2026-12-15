# 指令执行层（Orders Layer）

> **2026-12-15 重构后现状（以本节为准，下文旧描述仅供参考）**：只有军团指令（`none`=副队跟随主帅 / `garrison` / `attack` / `conquer`），无单队指令；调度为按军团隔离的 Task 队列 + 单飞 Step（400ms 起动探针判 `blocked`，8s 兜底）；`cancel_legion(id)` 精准取消；`PendingBattle` 记录 `post_battle_legion_id`（随存档），战后经 `BattleCompleted` 或 `first_tick` 调 `on_post_battle()` 切回跟随主帅；驻守遇敌引入自动分估算，军团分低于敌军分 65% 时避战并继续常规驻守；指令分**持久性**（`garrison` / `conquer`，每回合重新评估执行）与**单次**（`attack`，仅在尚未成功发起攻击时跨回合续派，攻击被引擎接受后自动清除）；作战先用原版 `model:character_can_reach_character/settlement` 判定主帅本回合能否攻击到目标：**不可达 → 主帅先移动靠近、副队自动跟随；可达 → 副队 R=3 扇形铺开、5 格支援圈过半后主帅压轴合击**；攻击仍被 400ms 探针判 `blocked` 时回退靠近流程；关键节点写 `legion_manager_orders.log`。详见 `.Agent/Cache/plan.md`。

> 对应源码：`src/script/legion_manager/orders.lua`，离线测试：`tools/test_orders.lua`。

## 1. 核心调度机制
- **单飞串行队列（FIFO）**：`queue / in_flight / busy`；每次仅派发 1 支军队的移动或攻击，经 `cm:notify_on_character_movement` + `cm:notify_on_character_halt` 等待停步，延迟 150ms 推进下一步；配 8s `real_callback` 兜底（检测仍在移动则续等）。
- **执行期动态熔断**：队列启动时临时注册 `PendingBattle` 与 `DilemmaIssuedEvent` 监听，触发即清空队列；队列结束或取消时立刻 `core:remove_listener` 卸载（平时常驻监听为 **0**）。
- **玩家回合开始统一触发**：入口 `legion_manager.lua` 常驻监听 `FactionTurnStart`（仅玩家派系）在 `reconcile()` 后延迟 0.5s 调 `orders.on_player_turn_start()`。
- **底层「到达目标」移动候选规划（统一抽象）**：`build_reachable_move_candidates(info, tx, ty, ref_x, ref_y, ring_radius, slot_idx, occupied, max_cands)`：
  1. 优先返回围绕锚点 `(tx,ty)`、朝参考点一侧的 R=ring_radius 扇形候选，并用 `character:can_reach_position_in_stance(..., "MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT")` 过滤本回合可达点；
  2. 追加沿「锚点 → 角色」连线从 `ring_radius` 向外搜索的行动力内最接近锚点可达点（最多 6 个回退候选；若一个都不可达则退回 10/6/3 格分段靠近）；
  3. `ring_radius <= 0` 时直接以锚点为首选（用于回防省会），不可达同样回退最近可达点。
  - 上层复用：`create_follow_task`（跟随主帅 R=2）、`create_defend_task`（回防城池）、作战 `approach`（主帅靠近目标）、`stage_position`（副队扇形铺桩 R=3）全部调用该函数。
- **手动移动主帅跟随 & 手动操作跳过**：`orders.init` 注册 `CharacterFinishedMovingEvent` 常驻监听，通过 `scripted_move_guard` 区分脚本移动与玩家手动移动：
  - 手动移动主帅：取消该军团本回合非 follow 任务（指令保留）、取消旧 follow 任务，按新坐标重新派发副队跟随；
  - 手动移动任意军团成员：标记 `manual_controlled[mf]` 为当前回合，回合内 follow/defend/combat 任务跳过操纵该将领（副队仍可被其他副队跟随任务移动，主帅被手动控制时作战任务本回合不操纵主帅）；
  - `on_player_turn_start` 清空上一回合手动标记。

## 2. 指令分类与执行
1. **跟随主帅（单队持续态 `follow`）**：下发瞬间有 AP 立即向所属军团主帅移动，之后每回合玩家回合开始自动继续向主帅移动，直至改下其他指令或待命。
2. **驻守行省（持久性指令 `garrison`）**：扫描该行省内所有已开战且可见（`is_visible_to_faction`）敌方野战军，挑离主帅最近者。发现敌军时先做**自动分估算**：
   - 每支普通兵种 = 阶位权重（1/2/3/4/5 阶 → `1.0/1.5/2.2/3.2/4.5`）×（1 + `0.06` × 兵种经验等级 `experience_level()`）；
   - 领主 = `2.0 + 0.15` × 领主等级 `rank()`；每名嵌入英雄 = `1.0 + 0.10` × 英雄等级；军团分 = 团内各军分之和；
   - 兵种阶位读 `CcoMainUnitRecord` 的 `Tier`（`common.get_context_value` 优先、`cco` 回退，按 `unit_key` 缓存），角色单位（`unit_class == "com"` 或 category 为 `character/hero`）不计入普通兵种。
   - 若军团分 `<` 敌军分 × `0.65` 判定大幅落后：提示 `orders_garrison_avoid`，**跳过迎击**并继续常规驻守（省内收拢副队/待命，省外回防省会），驻守指令保留、下回合重新评估；否则进入上述可达性/扇形合击作战流程。
   - 省内无敌且主帅在省外时自动回防该省城池。
3. **攻击敌军（单次指令 `attack`）**：
   - 下令时在指令中持久化目标领主 `target_char_cqi`（随存档）；每次执行前校验目标：敌军被消灭(`gone`)、更换领主(`changed`)、友方/停战均清除指令并令主帅原地待命，提示 `orders_target_gone` / `orders_target_changed` 等。
   - **可达性判定**：`init` 阶段调用 `model:character_can_reach_character(leader, target)` / `character_can_reach_settlement(leader, settlement)`（要求主帅 AP > 0）：
     - **不可达** → `approach`：主帅 `move_to` 目标周边 R=3 候选点靠近（受阻换下一候选），副队用 `create_follow_task` 自动跟随；本回合结束，下回合重新评估并续派。
     - **可达** → 多人军团进入 `stage_position`：**仅副队**按顺序围绕目标 R=3 扇形铺桩（交错扇位，受阻换侧翼），主帅不移动等待；副队铺桩步骤全部完成后进入 `stage_engage`，由**主帅最后一个发起合击**（不要求副队全部进入 5 格支援圈；主帅无 AP 则等待下回合，不轮换副队主攻）；单人军团直接攻击。
   - 攻击步骤若仍被 400ms 探针判 `blocked`，回退到 `approach` 先让主帅靠近。
   - 攻击指令被引擎接受后任务收队结束，单次指令自动清除（`orders_attack_done`）；若仅移动/铺桩尚未成功攻击，指令保留并在下回合继续。
4. **攻占行省（持久性指令 `conquer`）**：
   - 每回合自动锁定目标行省内**离主帅最近**的已开战敌城，复用同一套「不可达先靠近 / 可达扇形铺开合击」作战任务（最终执行 `attack_region`）；
   - 下回合自动续攻同省剩余最近敌城，**直到该行省内再无已开战敌城 → 自动清除指令转为原地待命**。

## 3. 目标范围约束（1 跳行省邻接 BFS）
- `NEARBY_PROVINCE_HOPS = 1`：以军团主帅或单队当前所在行省为 0 跳（在海上则取最近地区所属行省），按 `region:adjacent_region_list()` 往外扩 1 个相邻行省。
- UI 查询接口：
  - `get_player_provinces(anchor_mf_cqi)`：当前与相邻 1 省内的己方行省（驻守用）。
  - `get_nearby_enemy_forces(anchor_mf_cqi)`：当前与相邻 1 省内视野可见的已开战敌军（按距离升序）。
  - `get_nearby_enemy_provinces(anchor_mf_cqi)`：当前与相邻 1 省内含已开战敌城的行省（附敌城数，按跳数与最近敌城距离升序）。
