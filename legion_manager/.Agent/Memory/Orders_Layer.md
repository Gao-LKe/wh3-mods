# 指令执行层（Orders Layer）

> **2026-12-15 重构后现状（以本节为准，下文旧描述仅供参考）**：只有军团指令（`none`=副队跟随主帅 / `garrison` / `attack` / `conquer`），无单队指令；调度为按军团隔离的 Task 队列 + 单飞 Step（400ms 起动探针判 `blocked`，8s 兜底）；`cancel_legion(id)` 精准取消；`PendingBattle` 记录 `post_battle_legion_id`（随存档），战后经 `BattleCompleted` 或 `first_tick` 调 `on_post_battle()` 切回跟随主帅；驻守遇敌引入自动分估算，军团分低于敌军分 65% 时避战并继续常规驻守；指令分**持久性**（`garrison` / `conquer`，每回合重新评估执行）与**单次**（`attack`，仅在尚未成功发起攻击时跨回合续派，攻击被引擎接受后自动清除）；作战先用原版 `model:character_can_reach_character/settlement` 判定主帅本回合能否攻击到目标：**不可达 → 主帅先移动靠近、副队自动跟随；可达 → 副队 R=3 扇形铺开、5 格支援圈过半后主帅压轴合击**；攻击仍被 400ms 探针判 `blocked` 时回退靠近流程；关键节点写 `legion_manager_orders.log`。详见 `.Agent/Cache/plan.md`。

> 对应源码：`src/script/legion_manager/orders.lua`，离线测试：`tools/test_orders.lua`。

## 0. 代码层次（2026-12-15 收口）
- **有界圆扩展 Move 算法（2026-12-17）**：`build_reachable_move_candidates` 统一跟随/回防/靠近/扇形铺桩选点：
  1. 锚点/环点 `can_reach_position_in_stance == true` → 直达（环位场景优先所有直接可达环点）；
  2. 否则调 `find_circle_expand_point`（以目标 A 为圆心从 r=1 起逐圈扩大，在 A→B 方位及两侧共 9 个方向采样，取第一圈可达点中离 B 最近者，即圆与可达区域的交点），走到本回合可达前沿、下回合重算；
  3. 兜底链：`build_nearest_reachable_candidates` 直线采样最近可达点（≤6 个，半径上限 `MOVE_LINE_FALLBACK_CAP=48`，全不可达退回 10/6/3 分段点）→ 环点/锚点本身交给引擎路径规划（`blocked` 探针换下一候选，耗尽本回合结束）。
  - 有限性保证：扩展半径 `MOVE_SEARCH_RADIUS_CAP=36`、方向 9 个、单次决策共享查询预算 `MOVE_SEARCH_QUERY_BUDGET=360`；可达性接口返回 nil 时立即停止采样直接走兜底。
  - 已移除旧 `build_engine_move_candidates`（与 `build_reachable_move_candidates` 合并）与 `filter_char_reachable`。
- **作战靠近（approach）改为引擎路径规划**：主帅无法攻击到目标时不再自己沿直线采样候选点，而是用 `cm:find_valid_spawn_location_for_character_from_position(faction_key, tx, ty, true)` 把目标坐标吸附到合法落点（失败则用原坐标），直接 `cm:move_to(char_str, goal_x, goal_y)`（经基础 `move` step），让引擎按真实地形路径移动并停在行动力尽头；本回合 `halt` 后收队跟随，下一回合由持久指令/单次指令重新规划继续靠近。若引擎直接目标被 `blocked`，才回退旧的 `build_reachable_move_candidates` 直线候选列表（每个候选仍走基础 `move` step）。
- **上层指令层（Task 状态机）**：`create_follow_task` / `create_defend_task` / `create_combat_task` 只负责“选谁、去哪、打谁、下一阶段”，通过 `new_move_step` / `new_attack_step` 产出基础指令，不直接碰引擎；`plan_garrison_task` / `plan_conquer_task` 组合上述 Task 实现驻守/攻占。
- **调度层**：`dispatch_next` / `finish_step` / `schedule_advance` / 队列与 guard 监听只做单飞调度、探针与回调分发。

## 1. 核心调度机制
- **单飞串行队列（FIFO）**：`queue / in_flight / busy`；每次仅派发 1 支军队的移动或攻击，经 `cm:notify_on_character_movement` + `cm:notify_on_character_halt` 等待停步，延迟 150ms 推进下一步；配 8s `real_callback` 兜底（检测仍在移动则续等）。
- **执行期动态熔断**：队列启动时临时注册 `PendingBattle` 与 `DilemmaIssuedEvent` 监听，触发即清空队列；队列结束或取消时立刻 `core:remove_listener` 卸载（平时常驻监听为 **0**）。
- **玩家回合开始统一触发**：入口 `legion_manager.lua` 常驻监听 `FactionTurnStart`（仅玩家派系）在 `reconcile()` 后延迟 0.5s 调 `orders.on_player_turn_start()`。
- **底层「到达目标」移动候选规划（统一抽象）**：`build_reachable_move_candidates(info, tx, ty, ref_x, ref_y, ring_radius, slot_idx, occupied, max_cands)` 见第 0 节有界圆扩展算法；`can_reach_position_in_stance` 使用角色当前 `info.stance`，空时回退 `"MILITARY_FORCE_ACTIVE_STANCE_TYPE_DEFAULT"`。
  - 上层复用：`create_follow_task`（跟随主帅 R=2）、`create_defend_task`（回防城池）、作战 `approach`（主帅靠近目标）、`stage_position`（副队扇形铺桩 R=3）全部调用该函数。
- **手动移动主帅跟随 & 手动操作跳过**：`orders.init` 注册 `CharacterFinishedMovingEvent` 常驻监听（前置 `state.get_legion_by_mf(mf_cqi)` O(1) 过滤与玩家派系校验），通过存放递增 `step.token` 的 `scripted_move_guard` 区分脚本移动与玩家手动移动（600ms 延迟清理仅在 token 匹配时置 `nil`，不误清后续新步骤）：
  - 手动移动主帅：取消该军团本回合非 follow 任务（指令保留）、取消旧 follow 任务，按新坐标重新派发副队跟随；
  - 手动移动任意军团成员：标记 `manual_controlled[mf]` 为当前回合，回合内 follow/defend/combat 任务跳过操纵该将领（副队仍可被其他副队跟随任务移动，主帅被手动控制时作战任务本回合不操纵主帅）；
  - 玩家通过模组面板显式下达军团指令（`order_follow_legion` / `order_garrison_legion` / `order_attack_legion` / `order_conquer_legion`）时清除该军团全员的本回合手动跳过标记，保证指令立即执行；
  - `on_player_turn_start` 清空上一回合手动标记。
- **跟随主帅姿态同步**：`get_force_info` 读取 `mf:active_stance()` 存入 `stance`（回退 `gen:active_stance/stance` 与 DEFAULT）。`sync_legion_follow_stance` 让副队镜像主帅当前姿态（强行军/扎营/拦路劫掠/伏击等，回到默认姿态也会同步回来）：
  - 通过 `mf:can_activate_stance(stance)` 预判（不可激活则跳过并写 trace），非默认姿态可行时调用 `cm:force_character_force_into_stance(char_str, stance)`；默认姿态直接切换；
  - `create_follow_task` 每次生成步骤前同步一次（单任务内同一目标姿态去重，移动前完成）；
  - `ForceAdoptsStance` 常驻监听 `on_leader_adopts_stance`（同样前置 `state.get_legion_by_mf(mf_cqi)` O(1) 过滤与玩家派系校验）：主帅切换姿态时立即同步副队（不再限制指令模式）；副队自身姿态事件因非主帅被忽略；同步后调用 `state.notify_state_changed()` 让 UI 立即刷新主帅姿态显示；
  - `has_pending_follow_changes` = 待移动 或 姿态不一致，回合开始/指令跟随/战后/手动移动等入口用它决定是否提交 follow 任务（即使副队已在身边也会同步姿态）。

## 2. 指令分类与执行
1. **跟随主帅（单队持续态 `follow`）**：下发瞬间有 AP 立即向所属军团主帅移动，之后每回合玩家回合开始自动继续向主帅移动，直至改下其他指令或待命。
2. **驻守行省（持久性指令 `garrison`）**：使用统一选敌器（`collect_province_targets`，kinds=`{"force","region"}`）在本省敌城与已开战可见敌军中按距主帅最近优先选择目标；最近为敌军且自动分大幅落后（`<` 敌军分 × `0.65`）时提示 `orders_garrison_avoid` 跳过迎击、继续常规驻守；最近为敌城则直接攻城；本省无目标时保持现有收拢/待命/回防省会逻辑。驻守指令永不清除、不跨省。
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
   - 每回合对当前目标省（`directive.province_key`）用统一选敌器在本省敌城与可见敌军中按距主帅最近者（预检通过、跳过驻城军），复用同一套「不可达先靠近 / 可达扇形铺开合击」作战任务；
   - 当前省既无交战敌城也无可见敌军时：若仍有不可见已开战敌军 → `orders_conquer_hold` 原地待命、不转省不清指令；否则视为已清省，从相邻省集合（`adj[current] ∪ adj[chain_provinces 各已完成锚点]`，排除已访问/已在链）按最近可见目标距离选下一敌省，更新 `province_key` + `chain_provinces` 并提示 `orders_conquer_next` 连续链式推进（单次规划上限 8 步，支持星型分叉）；
   - 无可转攻相邻敌省时清除指令并提示 `orders_conquer_done`；`on_post_battle` 同样复用 `plan_conquer_task`（战后可立即转省/收尾）。

## 4. 统一选敌与跨省攻占（2026-12-17）
- 统一选择器：`collect_enemy_region_candidates` / `collect_enemy_force_candidates` / `collect_province_targets(province_key, ax, ay, kinds, opts)`：
  - 距离只用 logical 坐标（`logical_position_x/y`，region 用 settlement logical 坐标）；缺失坐标按 `BIG_DISTANCE` 排最后；
  - 确定性排序：`dist_sq` 升序 → 同距 force 先于 region → `sort_id` 字典序；
  - force 候选过滤 `has_general`/非 armed_citizenry/同省、默认可见 `is_visible_to_faction`、跳过 `in_settlement()==true`；target 携带 `char_cqi`；构造后 `inspect_target` 预检失败跳过；
  - 敌城候选不依赖 region 可见性（原版接口未核实），过滤 abandoned/玩家所有/非交战派系。
- 空锚点修复：`get_player_provinces` / `get_nearby_enemy_forces` / `get_nearby_enemy_provinces` 在指定锚点但无法解析时返回空表（不再退化为全图列表）。

## 3. 目标范围约束（1 跳行省邻接 BFS）
- `NEARBY_PROVINCE_HOPS = 1`：以军团主帅或单队当前所在行省为 0 跳（在海上则取最近地区所属行省），按 `region:adjacent_region_list()` 往外扩 1 个相邻行省。
- UI 查询接口：
  - `get_player_provinces(anchor_mf_cqi)`：当前与相邻 1 省内的己方行省（驻守用）。
  - `get_nearby_enemy_forces(anchor_mf_cqi)`：当前与相邻 1 省内视野可见的已开战敌军（按距离升序）。
  - `get_nearby_enemy_provinces(anchor_mf_cqi)`：当前与相邻 1 省内含已开战敌城的行省（附敌城数，按跳数与最近敌城距离升序）。
- 合击顺序修正：`stage_position` 不再因副队距目标 ≤5 格而跳过铺桩，所有有 AP 且未手动控制的副队都先按 R=3 环点执行一次扇形铺开（每名副队依次走一个基础 move step，完成后才轮到下一名），所有副队处理完毕后主帅才在 `stage_engage` 发起攻击。
