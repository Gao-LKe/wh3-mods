# 指令执行层（Orders Layer）

> **2026-12-15 重构后现状（以本节为准，下文旧描述仅供参考）**：只有军团指令（`none`=副队跟随主帅 / `garrison` / `attack` / `conquer`），无单队指令；调度为按军团隔离的 Task 队列 + 单飞 Step（400ms 起动探针判 `blocked`，8s 兜底）；`cancel_legion(id)` 精准取消；`PendingBattle` 记录 `post_battle_legion_id`（随存档），战后经 `BattleCompleted` 或 `first_tick` 调 `on_post_battle()` 切回跟随主帅；驻守遇敌引入自动分估算，军团分低于敌军分 65% 时避战并继续常规驻守。详见 `.Agent/Cache/plan.md`。

> 对应源码：`src/script/legion_manager/orders.lua`，离线测试：`tools/test_orders.lua`。

## 1. 核心调度机制
- **单飞串行队列（FIFO）**：`queue / in_flight / busy`；每次仅派发 1 支军队的移动或攻击，经 `cm:notify_on_character_movement` + `cm:notify_on_character_halt` 等待停步，延迟 150ms 推进下一步；配 8s `real_callback` 兜底（检测仍在移动则续等）。
- **执行期动态熔断**：队列启动时临时注册 `PendingBattle` 与 `DilemmaIssuedEvent` 监听，触发即清空队列；队列结束或取消时立刻 `core:remove_listener` 卸载（平时常驻监听为 **0**）。
- **玩家回合开始统一触发**：入口 `legion_manager.lua` 唯一常驻监听 `FactionTurnStart`（仅玩家派系）在 `reconcile()` 后延迟 0.5s 调 `orders.on_player_turn_start()`。

## 2. 四类指令与三阶段协同
1. **跟随主帅（单队持续态 `follow`）**：下发瞬间有 AP 立即向所属军团主帅移动，之后每回合玩家回合开始自动继续向主帅移动，直至改下其他指令或待命。
2. **驻守行省（军团持续态 `garrison`）**：扫描该行省内所有已开战且可见（`is_visible_to_faction`）敌方野战军，挑离主帅最近者。发现敌军时先做**自动分估算**：
   - 每支普通兵种 = 阶位权重（1/2/3/4/5 阶 → `1.0/1.5/2.2/3.2/4.5`）×（1 + `0.06` × 兵种经验等级 `experience_level()`）；
   - 领主 = `2.0 + 0.15` × 领主等级 `rank()`；每名嵌入英雄 = `1.0 + 0.10` × 英雄等级；军团分 = 团内各军分之和；
   - 兵种阶位读 `CcoMainUnitRecord` 的 `Tier`（`common.get_context_value` 优先、`cco` 回退，按 `unit_key` 缓存），角色单位（`unit_class == "com"` 或 category 为 `character/hero`）不计入普通兵种。
   - 若军团分 `<` 敌军分 × `0.65` 判定大幅落后：提示 `orders_garrison_avoid`，**跳过迎击**并继续常规驻守（省内收拢副队/待命，省外回防省会），驻守指令保留、下回合重新评估；否则走三阶段合击。
   - 省内无敌且主帅在省外时自动回防该省城池。
3. **攻击敌军（军团 / 单队 `attack`）**：
   - 军团走**三阶段合击 `rally_then_attack`**：
     - **① 先聚集**：离主帅 > 10 格（`RALLY_RADIUS_SQ`）的副队先聚拢到主帅身边；本回合未聚齐大部分则原地等待。
     - **② 一起走到目标旁**：全团（主帅 + 副队）依次 `move_to` 到目标外围待机点（退后 `STAGING_STANDOFF = 4` 格，不开战）。
     - **③ 大部分到位 → 末队主攻 → 不足轮换 → 敌逃重追**：进入目标 14 格（`ENGAGE_RADIUS_SQ`）内达到 `ceil(总数/2)` 后，由**最后一只到位军队**发起进攻；若该队 AP 不足或未接敌，自动倒序轮流换下一只有 AP 的到位军队；若目标位移 > 3 格（敌方撤退逃走），在单回合最多 3 轮内自动重复 `1 → 2 → 3` 继续追击。
   - 单队直接 `cm:attack`；目标消灭或停战自动清除指令。
4. **攻占行省（军团 / 单队 `conquer`）**：
   - 每次自动锁定目标行省内**离主帅/该军队最近**的已开战敌城（军团走三阶段合击，单队直接 `cm:attack_region`）；
   - 下回合自动续攻同省剩余最近敌城，**直到该行省内再无已开战敌城 → 自动清除指令转为原地待命**。

## 3. 目标范围约束（1 跳行省邻接 BFS）
- `NEARBY_PROVINCE_HOPS = 1`：以军团主帅或单队当前所在行省为 0 跳（在海上则取最近地区所属行省），按 `region:adjacent_region_list()` 往外扩 1 个相邻行省。
- UI 查询接口：
  - `get_player_provinces(anchor_mf_cqi)`：当前与相邻 1 省内的己方行省（驻守用）。
  - `get_nearby_enemy_forces(anchor_mf_cqi)`：当前与相邻 1 省内视野可见的已开战敌军（按距离升序）。
  - `get_nearby_enemy_provinces(anchor_mf_cqi)`：当前与相邻 1 省内含已开战敌城的行省（附敌城数，按跳数与最近敌城距离升序）。
