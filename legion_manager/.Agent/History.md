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
- 指令分类与攻占移动修复：持久性指令 `garrison/conquer` 每回合重评估续派，单次指令 `attack` 任务结束自动清除（跨回合残留自动清理）；修复单人远距直接 `attack_region` 超程不移动（≤8 格才直攻，否则先 `move_to` 靠近）、远距 `march_leader` 首候选点受阻后放弃（改最多 3 候选轮换）、`march_regroup` 副队无 AP/受阻时主帅原地等待（改主帅继续推进）；关键节点写 `legion_manager_orders.log`。单测 state 307 / orders 242 / ui 173 全绿，已打包部署 `data/`。
- 作战任务简化：移除多队扇形铺桩/支援圈过半/轮换主攻等复杂合击状态机，改为以主帅为核心直接攻击，400ms 探针判 `blocked`（超出行军/行动力范围）时底层自动先 `move_to` 主帅靠近再重试，其余将领仅自动跟随主帅；单次 `attack` 指令仅在未成功发起攻击的接近阶段跨回合续派，攻击被接受后自动清除。单测 state 307 / orders 242 / ui 173 全绿，已打包部署 `data/`。
- 攻击目标鲁棒性：攻击指令持久化 `target_char_cqi`，执行前校验目标被消灭（`gone`）或更换领主（`changed`）时自动清除指令、主帅原地待命并提示对应状态；补齐 UI 目标失效中英文文案。单测 state 307 / orders 260 / ui 173 全绿。
- 作战路由最终确认：底层用 `model:character_can_reach_character/settlement` 判定可达性——不可达时主帅先移动靠近、副队自动跟随；可达时恢复 R=3 扇形铺桩 + 5 格支援圈过半 + 主帅压轴合击，攻击 blocked 仍回退靠近。单测 state 307 / orders 272 / ui 173 全绿。
- 扇形合击细化：可达时主帅不参与铺桩，仅其他将领围绕目标 R=3 扇形铺开；全部副队进入 5 格支援圈后由主帅最后一个执行合击，副队未到位则等待。单测 state 307 / orders 277 / ui 173 全绿。
- 合击顺序最终调整：可达时副队按顺序扇形铺开后主帅最后发起合击，取消全部副队进入 5 格支援圈的等待限制。单测 state 307 / orders 277 / ui 173 全绿。
- 扇形铺开实机修正：日志显示副队 move_to 目标 R=3 点被引擎忽略（超程/受阻）导致主帅直接进攻；现副队不可达目标时自动朝目标分段靠近（10/6/3 格），扇形候选增至 5 个并在全部受阻时回退分段靠近，主帅仍最后发起合击。单测 state 307 / orders 277 / ui 173 全绿。
- 副队铺桩点位修正：接入原版 `character:can_reach_position_in_stance` 过滤 R=3 扇位，并在扇位不可达/受阻时沿目标连线从近到远搜索行动力内最接近目标的可达点（最多 6 个回退候选），避免副队停在半路且剩余行动力。单测 state 307 / orders 278 / ui 173 全绿。
- 手动移动主帅跟随：新增 `CharacterFinishedMovingEvent` 常驻监听，主帅手动移动结束后（同回合内第一次、第二次及以上）都让军团副队自动跟随；若该军团正在执行非 follow 任务则忽略脚本移动事件，避免冲突。单测 state 309 / orders 287 / ui 173 全绿。
- 手动操作跳过：以 `manual_controlled[mf]=当前回合` 记录玩家手动移动过的将领，回合内 follow/defend/combat 任务跳过对其移动/攻击（主帅手动移动会取消本回合作战/回防任务但保留指令）；脚本自身 move/attack 通过 `scripted_move_guard` 与事件回调区分，避免误标。单测 state 309 / orders 295 / ui 173 全绿，已打包部署 `data/`。
- 底层移​​动候选抽象：新增统一 `build_reachable_move_candidates`（原版 `can_reach_position_in_stance` 过滤扇形可达点 + 行动力不足时沿锚点连线取最近可达点回退），跟随/回防/靠近/扇形铺桩全部复用。单测 state 309 / orders 303 / ui 173 全绿。
- UI 快捷键：新增 `ShortcutPressed` 监听（匹配 `f` / `script_f` / `key_f`），按 F 开/关军团管理面板；输入弹窗打开时忽略；UI 烟测 180 项全绿。
- UI 成员卡片调整：新增 HP 百分比展示（替换原行动力位置，行动力右移），成员「移出」右侧新增 ▾ 更多操作下拉按钮（预留成员扩展动作列）；快照新增 `hp_percent` 字段。三套单测 UI 188 / state 309 / orders 303 全绿，已部署 `data/`。
- UI 性能缓存：军队详情重属性（头像/名称/兵力/维持费/行动力/HP/战力）按 `mf_cqi` 缓存，位置行省等轻量字段实时刷新；回合开始、手动刷新、战后自动失效；打开面板复用最近快照不再全量扫描。单测 state 321 / orders 303 / ui 188 全绿，已部署 `data/`。
- 成员卡片布局重排（参考图：头像/名称人员/HP行动力维护费/指令位置/2x2 按钮），下拉按钮改为图标；快捷键 F 未生效原因是游戏快捷键集仅有 script_F2-F4，无 script_F，已补齐本机 SSS.keys.xml 与 default_keys.xml 的 script_F→F 绑定。单测 state 321 / orders 303 / ui 191 全绿，已部署 `data/`。
- 成员卡片 UI v3：按钮排布改为「设帅/查看位置」「移出/指令(下拉图标)」2x2；HP 与行动力改为横向进度柱（红/蓝填充 + 居中百分比）；F 快捷键限定 campaign 无修饰键，排除战斗与 Shift+F。单测 state 321 / orders 303 / ui 195 全绿，已部署 `data/`。
- 成员下拉菜单改为鼠标悬停展开（ComponentMouseOn 监听），点击不再展开；单测 state 321 / orders 303 / ui 198 全绿，已部署 `data/`。
- 成员卡片细节修正：定位恢复图标、维护费恢复金币图标、兵牌显示 xx/yy 队、当前指令/位置行对齐、HP/行动力柱填充满高。单测 state 321 / orders 303 / ui 202 全绿。
- 下拉菜单按钮换用自绘金色 V 形下拉图标 `legion_manager_dropdown.png`（tools/gen_assets.py 生成）。单测 state 321 / orders 303 / ui 202 全绿。
- 军团状态紧贴名称右侧；成员更多操作新增「招募部队」按钮（选中对应角色并模拟点击原版 HUD button_recruitment 打开招募界面）。单测 state 321 / orders 303 / ui 208 全绿。
- 更多操作新增「精英招募」菜单项（选中角色后模拟点击原版 HUD button_renown）。单测 state 321 / orders 303 / ui 214 全绿。
- 修复更多操作悬停无反应：ComponentMouseOn 用 context.component 取实例 Id（context.string 仅模板 id）；更多菜单改为向上展开并与按钮右对齐。单测 ui 215 全绿。
- 更多操作悬停增强：下拉图标改为自绘金色横向三点；MouseOn 加入位置矩形兜底识别并映射图标组件 Id。单测 ui 218 全绿。
- 更多操作下拉图标改为金色上三角（配合菜单向上展开）。
- 更多操作图标改为下折角竖直翻转的上折角；悬停兜底增加前缀快速过滤与关闭面板清空映射，降低非本模组悬停事件开销。单测 ui 218 / state 321 / orders 303 全绿。
- 更多操作下拉回退为点击展开（移除 ComponentMouseOn 悬停监听与坐标兜底），保留向上右对齐菜单、招募部队/精英招募按钮与上折角图标。单测 ui 213 / state 321 / orders 303 全绿。
- 精英招募实机排查（日志 `visible=nil`）：原版 `button_renown` 模板默认 `is_visible="false"`，由引擎按选中角色/是否可招精英动态显示；参照原版序章脚本改为从 `ui_root` 沿 `hud_center_docker→hud_center→button_renown` 查找、以 `Visible(true)` 判定可见、校验 `cuim:get_char_selected_cqi()` 选中后再点击，并 10×0.15s 轮询至按钮可见；超时未可见时不关闭面板并在状态栏提示「当前没有可招募的精英部队」，日志记录 attempt/path/selected/found/visible/state。单测 ui 219 / state 321 / orders 303 全绿，已打包部署 `data/`。
- 精英招募二次排查：实测原版按钮在无可用 RoR 时仍显示，但脚本路径取到的 `button_renown` 始终 `visible=false`。新增全局调试日志开关 `LEGION_MANAGER_DEBUG_LOG`（入口脚本置 true，ui/orders 的 file_log 均读取该全局；ui 默认同步开启），并在 `button_renown` 不可见时一次性 dump `button_group_army` 子按钮（id/visible/raw/state）及 `hud_campaign` 下含 renown/mercenary 的组件树，用于定位真正可见的精英招募组件。单测 ui 219 / state 321 / orders 303 全绿，已打包部署 `data/`。
- 指令层分层收口：基础指令统一为 `move`（移动到目标）与 `attack`（攻击目标，target.kind 区分 force/region）两种 Step；新增 `new_move_step` / `new_attack_step` 与 `execute_move_step` / `execute_attack_step`，`cm:move_to` / `cm:attack` / `cm:attack_region` 只允许在基础执行层调用；上层 `create_follow_task` / `create_defend_task` / `create_combat_task` 及驻守/攻占规划只组合基础步骤，不直接操作引擎。单测 orders 303 / state 321 / ui 219 全绿，已打包同步 `data/`。
- 精英招募根因确认并修复：dump 显示旧 `button_renown` 为隐藏模板实例，真正可见的是 `button_group_army → mercenary_recruitment_button_container → button_mercenary_recruit_renown`（visible=true/raw=true/state=active）。`find_native_button` 对精英招募优先查找该动态按钮并回退旧按钮，且优先返回 `Visible(true)` 的实例；日志新增 `resolved=` 字段。单测 ui 219 全绿，已打包同步 `data/`。
- 跟随主帅同步姿态：`get_force_info` 读取 `active_stance`，`sync_legion_follow_stance` 让副队镜像主帅姿态（强行军/扎营/拦路劫掠/伏击等，含回到默认姿态），先过 `can_activate_stance` 过滤；follow 任务移动前同步；新增常驻 `ForceAdoptsStance` 监听在主帅切换姿态时即时同步；`has_pending_follow_changes` 把姿态不一致也纳入 follow 任务触发条件。单测 orders 318 / state 322 / ui 219 全绿，已打包同步 `data/`。
- 军团行展示主帅姿态：快照新增 `leader_stance`；军团行标题显示 `军团名[姿态]`，右侧状态改为 `|当前命令`（如 `第一军团[强行军]|跟随主帅`），新增常见姿态中英文短标签映射及未知 key 回退。单测 ui 220 / state 322 / orders 318 全绿，已打包同步 `data/`。
- 远距靠近改为引擎路径规划：排查发现原 `approach` 虽走底层 `move`，但候选点只沿目标直线采点导致中途停住；现改为 `find_valid_spawn_location_for_character_from_position` 吸附目标合法落点后直接 `cm:move_to` 交给引擎路径规划（按 AP 停在路径尽头，下回合重算），仅在引擎目标被 `blocked` 时回退旧候选列表。单测 orders 318 / state 322 / ui 220 全绿，已打包同步 `data/`。
- 副队移动改为引擎路径规划：新增 `build_engine_move_candidates`，跟随任务与作战扇形铺桩在环点本回合不可达时，直接把环点作为 `cm:move_to` 目标交给引擎按地形路径推进（走到 AP 尽头，下回合重算），不再沿副队↔主帅直线采最近可达点；仍有可达环点时保持原行为。单测 orders 317 / state 322 / ui 220 全绿，已打包同步 `data/`。
- 面板可拖动：`legion_mg_panel` 模板增加 `moveable="Movable XP"` 与 `TopmostWhenDraggingCallback`；`ui.lua` 新增 `ComponentMoved` 监听记录拖动后 `panel_pos`，渲染优先使用并钳制在屏幕内，`reset_ui_components` 复位。单测 ui 226 / state 322 / orders 317 全绿，已打包同步 `data/`。
- UI 细节：面板拖动位置在渲染/关闭时主动读取组件坐标确保关闭重开仍记住；军团行状态去掉 `|` 并固定与下方兵队数左对齐；`%d 队兵` 改为 `%d 队`。单测 ui 234 / state 322 / orders 317 全绿，已打包同步 `data/`。
- 修复面板拖动后复位：`create_panel` 参照原版 help_panel 执行 `panel:SetMoveable(true)` 与 `root:Adopt(panel:Address())`，并保留渲染/关闭时主动 `Position()` 捕获与日志。单测 ui 234 全绿，已打包同步 `data/`。
- 修复合击顺序：去掉 `stage_position` 里副队距目标 ≤5 格即视为到位的跳过条件，副队总是先扇形铺开一步，全部副队步骤结束后主帅才发起攻击。单测 orders 319 全绿，已打包同步 `data/`。
- 移除面板拖动（相关模板属性、监听、位置记忆与 root Adopt 全部回退），恢复面板/菜单层级，修复更多操作下拉菜单被面板遮挡。单测 ui 222 / state 322 / orders 319 全绿，已打包同步 `data/`。
- HP 横条填充颜色由 #EEA499 改为淡绿 #98C379。单测 ui 222 / state 322 / orders 319 全绿，已打包同步 `data/`。
- 进度条内百分比数字改为黑色（`bar_label.twui.xml` `font_m_colour="#000000FF"`）。已打包同步 `data/`。
- 整合 army_templates：新增 `templates.lua`（军队普通兵种读取、模板默认名/构成摘要、原版招募卡扫描与本地优先/全局兜底异步补招）；state 新增随存档 JSON 持久化的模板存储 API；成员「更多操作」加入保存模板/模板招募/删除模板；入口加载并注入 templates 模块。单测 state 350 / ui 255 / orders 319 / templates 18 全绿，已打包同步 `data/`。
- 模板删除并入「模板招募」列表：移除更多操作中的独立删除模板入口，菜单项新增右侧删除按钮支持，删除后刷新模板列表。单测 ui 256 全绿，已打包同步 `data/`。
- 模板列表删除行为调整：删除模板后直接刷新模板列表，不再写入「已删除模板」状态提示。单测 ui 256 全绿，已打包同步 `data/`。
- 修复跟随姿态不生效：移除 `on_leader_adopts_stance` 对非 `none` 指令的忽略，主帅切换姿态时始终同步副队；同步后调用 `state.notify_state_changed()` 通知 UI 立即刷新军团行姿态显示。单测 orders 321 / state 350 / ui 256 / templates 18 全绿，已打包同步 `data/`。
- 横条百分比文字模板颜色恢复为 `#FFF8D7FF`（保留白色）。
- 全量代码审查与健壮性修复：
  1. `templates.lua`：模板招募前先对目标将领 `char_cqi` 执行 `Select(false)` 并轮询校验 `cuim:get_char_selected_cqi()` 防错招；招募成功判定兼顾军队兵牌容器 `ChildCount()` 增长与国库减少（兼容古墓王/野兽人等 0 费兵种），待招数量自动扣除已在招排队卡（`QueuedUnit*` / `temp_merc_*`）；`get_card_unit_key` 新增 `ctx_id -> unit_key` 静态缓存。
  2. `state.lua` + `ui.lua`：`force_detail_cache` 仅缓存 `leader_name/portrait_path` 及与 `hp_unit_count` 绑定的 `hp_percent`，实时读取 `ap_percent/unit_count/unit_capacity/upkeep/strength`；打开面板优先调用 `state.reconcile()` 获取最新状态；切换主帅前先 `cancel_legion` 清理在途队列；F 快捷键在面板未开时校验 `hud_campaign` 可见性。
  3. `orders.lua`：`scripted_move_guard` 改为绑定 `step.token` 精确延迟释放避免跨步竞态误标；`CharacterFinishedMovingEvent` 与 `ForceAdoptsStance` 常驻监听前置 `state.get_legion_by_mf(mf_cqi)` O(1) 过滤与玩家派系校验；`can_char_reach_position` 传入当前真实 `info.stance`。
  4. 四套离线单测全绿（state 355 / orders 332 / ui 270 / templates 28，共 985 项），重新打包部署 `data/`。

## 2026-12-17
- 修复下达攻占行省/攻击敌军后主帅有行动力却不行动：根因是主帅本回合被手动移动过会留下 `manual_controlled` 标记，显式指令仍被跳过；现四个公开军团指令接口（跟随/驻守/攻击/攻占）下达时清除该军团全员的手动跳过标记。单测 orders 333 全绿（新增手动移动后下达攻占立即进攻用例），重新打包部署 `data/`。
- 统一 Move 到达点算法为有界圆扩展：锚点直达 → 不可直达时以目标 A 为圆心逐圈扩大、9 方向采样取可达前沿交点（`can_reach_position_in_stance` 判定）→ 直线采样兜底 → 引擎直投兜底；半径上限 36、方向基准朝 B、查询预算 360，接口返回 nil 立即停止采样。移除 `build_engine_move_candidates` 与 `filter_char_reachable`。单测 orders 352 全绿（新增障碍带/竖墙绕行、不可达预算有界、blocked 兜底续试、接口不可用、单点回防前沿等用例）。
- 四功能迭代（state/orders/ui 并行）：
  1. 统一选敌器（`collect_province_targets`）：攻占/驻守共用敌城+敌军按 logical 距离最近优先，确定性 tie-break（同距 force 先于 region → sort_id）、`inspect_target` 预检、跳过驻城军、force 目标携带 `char_cqi`；修复空锚点 UI 查询返回空表。
  2. 驻守也攻打本省敌城（最近为 force 且自动分不足时避战），完成后不跨省不清指令；攻占清完当前省敌城与可见敌军后按行省邻接（含 `chain_provinces` 已完成锚点，支持星型分支）连续链式推进最近敌省（`orders_conquer_next`），仅剩不可见敌军时 `orders_conquer_hold` 待命；清无可转省时 `orders_conquer_done` 清指令；`on_post_battle` 复用 `plan_conquer_task`。
  3. state 新增 directive `chain_provinces`、`template_bindings`（按 mf 绑定模板，持久化/级联/失效清理）、`disband_force`（`cm:kill_character(数字CQI,true,true)` 整军销毁 + pending 过滤 + 清理）。
  4. UI：模板列表行绑定/解绑；成员「更多操作」精简为模板 3 项（保存模板/模板招募/模板补员），新增独立「军队操作」下拉（招募部队/精英招募/裁撤）；散列行更多下拉含裁撤；裁撤二次确认弹窗；行省状态显示具体省名（`攻占行省：xxx` / `驻守行省：xxx`）。
  - 四套单测全绿：state 432 / orders 468 / ui 393 / templates 28，重新打包部署 `data/`。
- UI 图标化与菜单统一：新增透明图标按钮模板 `icon_button.twui.xml` 与 7 个自绘金色图标（三点/齿轮/令旗/铅笔/垃圾桶/加号圆徽/环形箭头）；定位移至卡片右上角；成员卡与散列军队统一提供「更多操作」（模板 3 项）与「军队管理」（招募部队/精英招募/裁撤）透明图标下拉，散列支持模板保存/招募/补员；军团行指令/改名/删除与顶栏新建军团/刷新改为无背景纯图标按钮。四套单测全绿（state 432 / orders 468 / ui 470 / templates 28），重新打包部署 `data/`。
- UI 细节调整：成员卡隐藏重复状态、位置移至名字下方；军团行 attack 状态显示敌军名 `攻击敌军：xxx`；成员/散列卡军队管理与更多操作交换顺序并与定位图标右对齐。单测全绿（state 432 / orders 468 / ui 484 / templates 28），重新打包部署 `data/`。
- 成员卡与散列军队统一为同一套卡片 UI（同头像框/信息列/HP·行动力·维护费/定位右上角/军队管理+更多操作右对齐/统一按钮槽位与高度 104），仅主帅保留头像星星与 `[主帅]` 后缀、按业务区分设帅/移出/加入军团；成员与散列均显示位置图标。单测全绿（state 432 / orders 468 / ui 570 / templates 28），重新打包部署 `data/`。
- 卡片兵牌展示与「军队管理」整合：面板加宽 1000/加高上限 760，卡片右侧按 2×10 网格展示真实兵牌图（IconPath 回退 `ui/units/icons/<unit_key>.png`，按军队缓存）；加入军团/设帅/移出移入军队管理菜单按状态显隐，卡片仅保留定位/军队管理/更多操作；单测全绿（state 432 / orders 468 / ui 594 / templates 28），重新打包部署 `data/`。
- 兵牌区适配与美化：单格缩为 24×52 并垂直居中（防上下越界）、整体右移 40px；兵牌区左右新增淡金色竖线分隔（新增 `vline.twui.xml` 模板）。单测全绿（state 432 / orders 468 / ui 604 / templates 28）。
- UI 暗金视觉改版（参考暗金设计稿全面重绘）：
  1. 美术资源（`tools/gen_assets.py`）：保留轮盘入口 `legion_manager_wheel.png` 与封面图原风格；重绘面板内全部按钮/状态图标为统一纤细暗金线性风格；新增 9-slice 暖黑暗金四角青铜角标面板底图、通栏渐变顶栏、暗底底栏、左 3px 金锚条军团父条、主帅暖金微光底板、299×119 暗凹 2×10 兵牌空槽托盘（无星星符号）、渐隐横/竖分隔线、树形从属线、细渐变进度条与姿态/指令/主帅胶囊贴图。
  2. TWUI 模板（`tools/gen_twui.py`）：统一纳管并生成全部 27 套 v142 独立 UUID 模板（同步菜单/弹窗暗金色系，保留 `portrait_frame` 的 `clipchildren="true"` 并以 `portrait_frame_gold` 叠加主帅亮金框）。
  3. 面板重构（`ui.lua`）：顶栏展示全局总军队数与千分位总维护费；分组头升级为菱形 + 标题 + 计数胶囊 + 渐隐金线；军团父条单行化（左金锚条 + 姿态/指令胶囊 + 中段横向汇总 + 右段幽灵按钮）；军团成员缩进 16px 带纵向树形线、散列左对齐，四列严格垂直对齐；状态列改 8px 细进度条 + 左图标 + 右置百分比；兵牌采用 26×54（间距 3px）原版真实兵牌铺于暗凹空槽托盘上；右侧独立垂直三按钮列；点击军队卡片空白处不触发跳转；收拢 `TPL` / `ICON` 表规避 Lua 200 局部变量上限。
  4. 四套单测全绿（state 432 / orders 468 / ui 595 / templates 28，共 1,523 项），打包 75 文件并部署至游戏 `data/`。
- UI 实机微调：移除分组标题旁的计数胶囊（军团数量/散列数量不再成框显示）；为将领头像叠加透明点击按钮，点击即关闭管理面板并选中该角色（`CcoCampaignCharacter -> Select(false)`）唤出底部原生军队详情栏；为「散列军队」分组增加折叠/展开下拉按钮（`unassigned_expanded` + 折角箭头）。UI 单测 608 passed, 0 failed，已重新打包部署 `data/`。
- UI 上移与原版烟雾/红框风格：面板顶部留 `52px`、底部固定预留 `260px` 完全避开底部原生军队详情栏；接入 WH3 原生顶部流动烟雾动画模板 `smoke_top.twui.xml`（复用 `ui/effects/materials/magic_flame.xml.material` 与 `effect_panel_smoke.dds`，顶栏底改半透明透出流雾）；全部军队卡片（含主帅与散列）外框统一改为 `2px` 暗红 `#580D0B`（悬停 `#8A1D19`）。UI 单测 608 passed, 0 failed，28 套 XML 零冲突。
- 列表区改为 WH3 原生 `Listview` 滚轮/滚动条模式：新增 `scroll_list.twui.xml`（`Listview` + `list_clip` + `list_box` + 原版 `vslider/handle/top/bottom`）；面板宽微调至 `1020px` 为右侧滚动条留 `20px`；全部列表条目迁入 `list_box` 取消分页切割（溢出自动显隐 `vslider`，1px 抖动 `Resize` + `Layout()` 同步滚轮上限）；移除底栏 `< 1 / 1 >` 分页按钮；下拉菜单锚点改为实时读取按钮 `Position()` 防滚动错位。UI 单测 615 passed, 0 failed，29 套 XML 零冲突，已打包部署 `data/`。
- 顶栏新增排序按钮：在刷新按钮左侧新增排序图标按钮（`legion_manager_sort.png` 纤细暗金上下双箭头），点击弹出「按名称 / 按维护费（从大到小）/ 按军队数量（从大到小）」3 项菜单并标记当前选中项；军团本身顺序不变，仅对各军团内部成员与散列军队内部浅拷贝排序。UI 单测 639 passed, 0 failed，已重新打包部署 `data/`。
- 防拉伸版 `row_host` 行容器滚动重构 + 底部原生流动烟雾：新增锁定缩放的行容器 `row_host.twui.xml`（`allowhorizontalresize/allowverticalresize="false"`，Lua `place_row_host` 设完尺寸后立刻锁死缩放），`list_box` 启用原版 `callback_id="List"` + `LayoutFinishedReporterCallback` + `<LayoutEngine type="List" spacing="0.00,0.00" sizetocontent="true"/>` 且严禁手动 `Resize(list_box)` 或 `vslider:Layout()`；修复 `VSlider` / `handle` / `top` / `bottom` 的 `<userproperties>` 层级使滑条上限完全动态生效；列表采用两阶段渲染（Pass 1 排布 `row_host` 骨架并执行 `list_box:Layout()`，Pass 2 按引擎排完的每行真实 `Position()` 填充行内控件）+ 高分屏缩放守卫消除滚动错位与缩半问题；浮层菜单开关/翻页仅调 `render_menu()` 不重绘主面板；保留底部镜像翻转流动烟雾 `smoke_bottom.twui.xml` 与半透明底栏；关闭全局调试日志开关（`LEGION_MANAGER_DEBUG_LOG = false`、`ui.lua`/`orders.lua` 默认 `DEBUG_LOG = false`）。四套单测全绿，31 套 XML 零冲突。
