# UI 层与打包（阶段一骨架 + 阶段二指令接线）

## 文件
- `src/script/legion_manager/ui.lua`：模块接口 `set_env(env)` / `init(state, orders)` / `on_state_changed(snapshot)` / `on_orders_status()`。单例聚合监听 `ComponentLClickUp`（`legion_mg_` 前缀），所有点击经 `cm:real_callback(fn, 10)` 延迟出同步栈后处理。
- `src/ui/legion_manager/`：`panel` / `header` / `label` / `row` / `subrow` / `button` / `accent` / `input` / `icon` / `portrait_frame` / `badge_label` / `value_label` 共 12 个 v142 模板；全部 `uniqueguid` 与 `this` 为独立 `8-4-4-16` UUID。
- `src/ui/skins/default/legion_manager_wheel.png`：64×64 透明底金色燕尾战旗轮盘图标。
- `tools/gen_twui.py`：重新生成模板（每次生成全新 UUID）。
- `tools/gen_assets.py`：Pillow 生成轮盘图标与 512×512 双语封面 `dist/!legion_manager.png`。
- `tools/build_pack.ps1`：零依赖 PFH5 打包，输出 `dist/!legion_manager.pack`。
- `tools/test_ui.lua`：mock UI/core/cm/orders 驱动真实 `state.lua + ui.lua` 的离线烟测。

## UI 结构约定
- 入口按钮：`hud_campaign -> faction_buttons_docker -> button_group_management`，模板 `round_hud_button_toggle.twui.xml`，id `legion_mg_entry`，创建后 `group:Layout()`，面板开关同步 `selected/active`。
- 面板 id `legion_mg_panel`，宽 860、自适应屏幕居中偏右、Priority 120；扁平化虚拟列表按像素高度分页，页内依次渲染「军团列表」分区、军团行/成员子行、金色分割线、「散列军队」分区、散列行。
- 菜单面板 Priority 145、输入弹窗 Priority 155；均挂 `hud_campaign`，菜单定位到被点按钮下方并做屏幕边界钳制，同一时刻仅 1 个。
- 控件池按需创建并复用：`get_or_create_component` 固定 id，渲染时仅更新文本/位置/显隐与 Lua 侧 `panel_clicks` 映射；新控件创建后单独 `PropagatePriority(121/122/146)`。

## 关键实现点
- `state.reconcile()` 在打开面板、刷新、存档前调用；面板显示数据全部来自 `on_state_changed` 快照。
- `on_state_changed` 只记录快照并按需调度刷新，避免在 state 写操作同步栈内重排 UI。
- 定位：`cm:get_camera_position()` 取第 3/4/5 返回值作为 `d/b/h`（与 T0 的 `local _, _, d, b, h` 一致），回退 `d=12,b=0,h=10`；`scroll_camera_from_current(false, 0.5, {display_x, display_y, d, b, h})`。
- 指令菜单：顶栏 `[停止]` 仅在 `orders.is_busy()` 为真时显示，点击调用 `orders.cancel_queue()`；军团指令菜单为「驻守行省... / 集结攻击... / 待命」，成员与散列菜单为「跟随主帅 / 单独攻击... / 待命」。
- 行省与攻击目标均复用同一浮层菜单：数据分别来自 `orders.get_player_provinces()` / `orders.get_visible_enemy_targets()`；超过 8 项时底部渲染 `< 页码 >` 翻页（组件槽位 1–8 复用，不按数据条数扩容）。
- 指令返回值 `(ok, msg_key)` 统一经 `finish_order` 处理：成功显示动作文案；失败优先 `common.get_localised_string(msg_key)`，其次 UI 内 `err_*` / `orders_cancelled` 中英映射，最后回退「指令下达失败」，不直接暴露原始 key。
- 模板与 UI 代码均不使用 `string.find` / `str:find`，包含判断统一 `sub` / `match`。

## 踩坑
- `set_image` 曾定义在 `layout_buttons` 之后，Lua 局部函数不提升，导致带图标的定位/加入按钮在渲染时调用全局 `set_image`（nil）并中断该行后续按钮的点击映射。已将其前移到 `layout_buttons` 之前。

## 验证
- `uv run --no-project --with lupa python tools/run_lua.py tools/test_state.lua` → 300 passed。
- `uv run --no-project --with lupa python tools/run_lua.py tools/test_ui.lua` → 128 passed（阶段二行省/目标选择、分页、停止队列、指令转发、错误文案映射）。
- `powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/build_pack.ps1` → 13 files；pack 内路径为 `script\...` 与 `ui\...`。
- 待办：游戏内实机验证入口挂载、中文输入、菜单/弹窗层级与 `lua_mod_log.txt` 零报错。

## 快捷键
- 常驻监听 `ShortcutPressed`（key `legion_manager_ui_hotkey`）：匹配 `f` / `script_f` / `key_f` 时 `defer` 后切换面板开关（输入弹窗打开时忽略；面板未开时额外校验 `hud_campaign` 可见性 `VisibleFromRoot()/Visible()`）；入口按钮 tooltip 已标注按 F。

## 成员卡片扩展（2026-12-15）
- 下行信息区：原「行动力」位置改为 `HP：xx%`（`force.hp_percent`，来自 `CcoCampaignMilitaryForce.AverageHealthPercentage/HealthPercent` 优先、`CcoCampaignUnit.HealthPercent` 平均回退）；行动力图标与文本右移到 HP 右侧。
- 成员卡片「移出」按钮右侧新增 `▾` 更多操作下拉按钮（`open_member_more` → `build_member_more_menu`）；下拉列 items 预留扩展，当前显示占位「暂无可用操作」，后续成员扩展按钮直接往 items 表追加。

## 性能缓存（2026-12-15）
- 打开面板（点击/按 F）优先调用 `state.reconcile()` 获取实时行动力/兵牌/维护费快照（重 CCO 属性命中缓存）；`刷新` 按钮调用 `state.invalidate_force_cache()` 后重新 `reconcile()`；切换主帅 `set_leader` 前先 `cancel_legion_orders(legion_id)` 清理旧主帅在途队列。

## 成员卡片布局 v2 & 快捷键（2026-12-15）
- 成员卡片高度 112，按参考图分列：头像框 | 名称/人员 | HP/行动力/维护费（纵向三行） | 当前指令/所在位置 | 右侧 2x2 按钮（设帅 | 图标下拉 / 查看位置 | 移出）。
- 下拉菜单按钮使用自绘金色上折角（原下折角竖直翻转）图标 `ui/skins/default/legion_manager_dropdown.png`（`tools/gen_assets.py` 生成，无文字；配合菜单向上展开）；`open_member_more` 打开纵向「更多操作」菜单列。
- F 快捷键依赖游戏快捷键集存在 `script_F` 功能（仅 F2-F4 默认存在）；已为本机 `custom_keys/SSS.keys.xml` 与游戏 `data/text/default_keys.xml` 补充 `script_F` → F（campaign），UI 监听 `ShortcutPressed` 的 `script_f/f`。

## 横向柱与按钮布局 v3（2026-12-15）
- 成员卡片 2x2 按钮位置更新为：`设帅 | 查看位置` / `移出 | 指令(下拉图标)`。
- HP 与行动力改为横向柱：左侧标签 HP/行动力，右侧 126x18 柱背景（`bar_bg`）+ 按百分比缩放的填充（`bar_fill_hp` 淡绿 #98C379、`bar_fill_ap` 蓝）+ 居中百分比文字（`bar_label`）；维护费文本置于其下。
- F 快捷键仅绑定 campaign 模式且无修饰键（`script_F` → F campaign），战斗与 Shift+F 不监听；本机 SSS.keys.xml 与 default_keys.xml 均已按 campaign 模式配置。

- 成员卡片「更多操作」下拉按钮改为**点击展开**（`open_member_more` 动作，携带 `char_cqi`）；菜单列为 `up=true, align_right=true`，在按钮上方右对齐展开。

## 成员卡片细节修正（2026-12-15）
- 查看位置恢复定位图标（icon_pin）；维护费恢复金币图标；兵牌显示改为 `xx/yy 队`（unit_count/unit_capacity）；当前指令与 HP 行对齐、所在位置与维护费行对齐；横向柱填充模板高度改为 16 与内区等高，消除底部空隙。

## 军团状态与成员更多操作（2026-12-15）
- 军团行状态文本按名称估算像素宽度紧贴名称右侧（`estimate_text_px`）。
- 军团行名称展示 `军团名[主帅姿态]`（如 `第一军团[强行军]`），右侧状态显示当前命令（去掉原 `|` 和 `[...]`，并与下方 `xx 队` 标签左对齐）：快照新增 `leader_stance`（来自主帅 force 的 `stance`）；`stance_text` 将常见姿态 key（默认/强行军/扎营/固定营地/扎营劫掠/拦路劫掠/伏击/地道/引导/占星/集结/驻城/潜行）映射为中英文短标签，未知 key 取 `STANCE_TYPE_` 后缀。
- 成员「更多操作」下拉列：
  - 「招募部队」→ 选中角色后模拟点击原版 `button_recruitment`；
  - 「精英招募」→ 选中角色后轮询原版 `button_renown`（Regiments of Renown）。
- 原版排查结论：`hud_campaign.twui.xml` 中旧 `button_renown` 默认 `is_visible="false"`、`marked_for_deletion="true"`（运行时始终隐藏）；WH3 实际可见的精英招募按钮是 `button_group_army → mercenary_recruitment_button_container` 下动态生成的 `button_mercenary_recruit_renown`（dump 实测 visible=true/raw=true/state=active），即使没有可招募精英也显示。
- `open_vanilla_recruit_for` 实现：`common.call_context_command("CcoCampaignCharacter", cqi, "Select(false)")` 选中角色；从 `ui_root` 按完整/短 HUD 路径查找（精英招募优先 `button_mercenary_recruit_renown`，回退旧 `button_renown`），并优先返回 `Visible(true)` 的实例；用 `cuim:get_char_selected_cqi()` 确认选中角色一致；10×0.15s 轮询至可点击后关闭本面板并 `SimulateLClick()`。超时未可见则保持面板打开并在状态栏提示「当前没有可招募的精英部队」/「未找到原版招募按钮」。
- 诊断日志写入游戏根目录 `legion_manager_debug.log`：`[ui][recruit] char=... button=... attempt=.../10 path=... selected=... found=... visible=... state=... retry|click|failed`。
- 全局调试日志开关：`LEGION_MANAGER_DEBUG_LOG`（入口脚本顶层默认 `false`），`ui.lua` / `orders.lua` 的 `file_log` 优先读取该全局值，未定义时回退各自 `DEBUG_LOG`（当前均为 `false`）；关闭时调试日志文件不再写入。
- 当 `button_renown` 首次不可见时，一次性 dump `button_group_army` 子按钮与 `hud_campaign` 下含 `renown`/`mercenary` 的组件树（id / Visible(true) / Visible() / CurrentState），用于定位原版实际显示的精锐招募按钮实例。

## 面板固定位置与浮层层级（2026-12-15）
- 面板固定为默认居中偏右位置，不实现拖动：曾尝试 `moveable="Movable XP"`、`SetMoveable/Adopt`、`ComponentMoved` 记忆等方案，但拖动后会复位且 Adopt 到 root 会导致浮层菜单被面板遮挡，现已全部移除。
- 面板仍挂 `hud_campaign`：面板优先级 120、子控件 121/122；浮层菜单 145/146、弹窗 155/156，保证成员「更多操作」下拉列与菜单始终在面板之上。
- 军团行：状态去掉 `|` 前缀，固定放在 `info_x + 140` 与下方 `xx 队` 标签左对齐；`lbl_units` 中英文标签为 `%d 队` / `%d Units`。

- 进度条内百分比文字保留原模板白色 `#FFF8D7FF`。

## 军队模板整合（2026-12-15）
- 成员卡片「更多操作」下拉列新增：`保存模板` / `模板招募`（位于原「招募部队」「精英招募」之后）。
- 保存模板：复用现有中文输入弹窗（mode=`save_template`），默认名按 `领主名 模板 #n` 生成；确认时通过 `templates.read_army_composition` 读取普通兵种（排除领主/英雄），调用 `state.save_template(culture, name, units)` 存入当前存档 JSON，状态栏提示 `已保存模板「x」（n 队）`。
- 模板招募：点击打开 `选择军队模板` 浮层菜单（`MENU_PAGE_SIZE=8` 自动分页），仅列出当前军队 `culture` 的模板；条目文本 `模板名（n 队）`，tooltip 展示兵种构成摘要；点击关闭本面板后调用 `templates.apply_template`（先 `Select(false)` 并轮询确认 `cuim:get_char_selected_cqi()` 选中目标将领，扣除已在招排队卡 `QueuedUnit*`/`temp_merc_*`，通过兵牌容器 `ChildCount()` 增长或国库减少判定入队成功以兼容 0 费兵种，并静态缓存 `ctx_id -> unit_key`）。
- 删除模板内置在「模板招募」列表中：每个模板项右侧带「删除」按钮（菜单项支持 `on_delete`），删除后直接刷新模板列表（不修改状态栏提示）。
- UI 通过 `ui.init(state, orders, templates)` 注入模板服务模块。

## 2026-12-17 扩展
- **菜单右侧多按钮**：`render_menu` 支持 `item.right_buttons = {{id,text,tip,on_click,width,disabled}}`，保留旧 `on_delete` 与 `legion_mg_menu_del_<n>` id 兼容；主按钮宽度按右侧按钮宽度扣减。
- **模板绑定/解绑**：模板列表（`build_template_recruit_menu` 宽 380）每行右侧增加「绑定/解绑」+「删除」；已绑定行主文本带「（已绑定）」；绑定调 `state.bind_template`，解绑调 `state.unbind_template`，操作后重建菜单并写状态栏。
- **模板补员**：成员「更多操作」保留模板 3 项（保存模板/模板招募/模板补员）；点击「模板补员」若已有绑定模板且存在 → 关闭面板调 `templates.apply_template` 执行一次招募；未绑定则提示并打开模板列表引导绑定（不自动执行）。
- **裁撤**：成员卡新增第 5 个独立下拉按钮「军队操作」（`open_force_ops`），菜单含 招募部队/精英招募/裁撤；原「更多操作」仅剩模板 3 项；散列行第 3 个下拉按钮含裁撤；成员卡按钮区改 3 列（上行设帅/定位，下行移出/更多操作/军队操作）。点击裁撤弹二次确认弹窗（`dialog_msg` + `hide_input`），确认调 `state.disband_force`，成功取消军团订单、`templates.cancel()`、`state.reconcile()` 并提示，失败显示错误文案。
- **行省状态具体化**：军团行/成员行指令文本与下发提示显示具体省名：`驻守行省：%s` / `攻占行省：%s`（英文对称），省名本地化失败（含返回原始 key）回退 `province_key`。
- **无背景纯图标按钮（2026-12-17 晚）**：新增透明可点击模板 `src/ui/legion_manager/icon_button.twui.xml`（`TPL_ICON_BUTTON`，保留交互状态与 tooltip、无背景色块）；`gen_assets.py` 生成 `legion_manager_{more,force_ops,command,rename,delete,new_legion,refresh}.png`。成员卡/散列卡定位移到右上角；更多操作（三点）、军队管理（齿轮）为透明图标按钮；军团行指令/改名/删除与顶栏新建军团/刷新均改为透明图标按钮。「军队操作」改名「军队管理」；散列军队与军团成员共用 `build_member_more_menu`（模板 3 项）与 `build_force_ops_menu`（招募部队/精英招募/裁撤），`get_force_army` 通用化支持散列军队模板保存/招募/补员。
- **卡片细节第二轮（2026-12-17 晚）**：成员卡隐藏指令状态（状态只在军团行展示，军团行状态区动态加宽防遮挡）；军团行 attack 状态显示目标名 `攻击敌军：<目标名>`（快照 force → 引擎 force forename/surname 本地化 → region 本地化 → 回退通用文案）；成员卡与散列卡下拉顺序统一为「军队管理(左) / 更多操作(右)」，并与右上角定位图标右边缘对齐；成员卡将领位置移到名字正下方（title → prov → units 纵排，第 4 列不再显示状态/位置）。
- **成员卡与散列卡统一（2026-12-17 深夜）**：删除旧紧凑横排 `render_force_card`，成员/主帅/散列统一用 `render_member_card(slot, force, x, y, w, h, opts)`（`opts.is_unassigned/is_leader/legion/force_name`）；统一行模板 `TPL_SUBROW`、`ITEM_H_MEMBER = ITEM_H_UNASSIGNED = 108`、`CARD_H_MEMBER = 104`。统一结构：68×68 头像 → 名字/位置(ic_prov+省名)/兵牌数 → HP/行动力条/维护费 → 右上定位 + 军队管理(齿轮)/更多操作(三点)右对齐 + 左列动作按钮（非主帅设帅/移出；主帅隐藏设帅占位；散列加入军团占位）。差异仅主帅头像星星+`[主帅]`与按钮业务动作。成员/散列均显示位置图标。
- **兵牌展示与军队管理菜单整合（2026-12-17 晚）**：面板加宽至 1000、高度上限 760，统一卡片高度 124；卡片右侧展示真实兵牌图（`resolve_unit_icon_paths`：`CcoCampaignUnit.UnitRecordContext.IconPath` → `CcoMainUnitRecord.IconPath` → 回退 `ui/units/icons/<unit_key>.png`，2 行 × 10 列、每格 28×60，最多 20 张，按 mf_cqi+unit_count 缓存）；加入军团/设帅/移出从卡片按钮移入「军队管理」菜单并按状态显隐（散列：加入军团；成员非主帅：设帅+移出；主帅：仅移出；后接招募部队/精英招募/裁撤），卡片旧槽位 1/3 隐藏。
- 兵牌区微调：单格 24×52（2 行 106px 垂直居中，上下各留 9px 防越界），整体右移至 `card_x+480`；左右各加一条淡金色竖线 `vline.twui.xml`（#D8B36AFF，2px 宽、卡片内上下留 8px），固定包围兵牌区。

## 暗金视觉改版（2026-12-17）
- **贴图与线性图标（`tools/gen_assets.py`）**：保留大地图轮盘 `legion_manager_wheel.png` 与封面图原风格；面板内操作与状态图标全部统一为纤细暗金线性风格（`new_legion / refresh / close / banner_line / command / rename / delete / locate / force_ops / more / pin / hp / ap / shield / coin / diamond / dot_red / dot_green / leader_star / chevron_*`）；新增 9-slice 暗金容器/胶囊/渐隐线贴图及精确 `299×119` 的暗凹 2×10 兵牌空槽托盘 `legion_manager_unit_tray.png`（20 格 `26×54` 暗框空槽，`GAP=3`，无星星装饰）。
- **31 套 TWUI v142 模板（`tools/gen_twui.py`）**：全部模板统一由 `gen_twui.py` 生成并保证全目录 `uniqueguid` 唯一；`panel` 用暖黑 `#13100C` + 四角青铜 L 角标；新增 `smoke_top.twui.xml` 与镜像翻转的 `smoke_bottom.twui.xml`（`y_flipped="true"`）复用原版 `ui/effects/materials/magic_flame.xml.material`（`effect_panel_smoke.dds`）实现顶部与底部 GPU 流动烟雾动画（`header_bg` 与 `footer_bg` 改半透明透出流雾，均置于 `scroll_list` 之前作为面板底衬）；`scroll_list.twui.xml` 复用原版 `Listview` + `list_clip` + `list_box`（启用 `callback_id="List"` + `<LayoutEngine type="List" spacing="0.00,0.00" sizetocontent="true"/>`，**严禁对 `list_box` 手动 `Resize()` 或对 `vslider` 调 `Layout()`**）+ 纤细 10px 暗金 `vslider`（`stepSize=132`、`maxValue="100"`），配合锁定缩放的行容器 `row_host.twui.xml`（`place_row_host` 设完尺寸即锁死 `SetCanResizeWidth/Height(false)`）及 `scroll_list` 带 `false` 的 1px 宽度抖动（当前帧 + 15ms 下一帧补抖 + 折叠越界复位）实现原版行高滚轮与防拉伸同步；军队卡片 `subrow` 与主帅底板 `subrow_commander` 外框统一为 `2px` 暗红 `#580D0B`（悬停 `#8A1D19`）；`portrait_frame` 保留 `clipchildren="true"` 居中裁切 `300×164` Portholes，主帅额外叠加透明中心 `portrait_frame_gold` 亮金边框与 `subrow_commander` 暖金微光底板。
- **渲染布局（`ui.lua`）**：
  - `TPL` / `ICON` 常量收拢为模块表，避免触发 Lua 200 局部变量上限；
  - 顶栏 `50px` 通栏渐变，左侧战旗 + 标题 + 竖线 + 全局汇总（`共 X 支军队 · 总维护 X,XXX`），右侧 `30×30` 暗金微框按钮（新建 / 排序 / 刷新 / 关闭，排序按钮位于刷新左侧，使用 `legion_manager_sort.png`，弹出「按名称 / 按维护费（从大到小）/ 按军队数量（从大到小）」菜单，仅对军团内部成员与散列军队内部排序，不改变军团本身顺序；关闭悬停暗红）；面板纵向位置上移（顶部留 `52px` 避开顶栏，底部固定预留 `260px` 避开原生军队兵牌详情栏，`panel_h` 上限 `760px`）；
  - 分组头「金色菱形 + 标题 + 计数胶囊 + 右侧渐隐金线」；军团折叠父条单行 `48px`（左 3px 金锚条 + 折角 + 暗框战旗 + 军团名 + 姿态小胶囊 + 指令胶囊 + 横向对齐汇总 + 幽灵三图标）；
  - 军队卡片 `CARD_H_MEMBER = 126` / `ITEM_H_MEMBER = 132`（1080p 一屏可完整显示 1 军团 + 2 成员 + 2 散列）；成员左缩进 `16px` 带左侧树形从属线，散列不缩进；四列从 `list_x + 258` 渐隐竖线起垂直严格对齐：身份列（`54×62` 头像 + 自动拆分 `『称号』 名` + 主帅胶囊 + `水滴针 地区 · xx/20队`）| 状态列（`8px` 深凹细进度条 + 左图标 + 右置右对齐百分比 + 下行维护费）| 兵牌槽（`299×119` 暗凹托盘 + `26×54` 真实游戏兵牌）| 右侧垂直三按钮（上准星定位 `btn_2` / 中齿轮管理 `btn_5` / 下三点更多 `btn_4`）；
  - **交互约束**：点击军队卡片空白处不做操作、不跳转（`slot.row` 不注册 `panel_clicks`）；点击将领头像区域（`portrait_btn`）关闭管理面板并调用 `Select(false)` 选中该角色打开底部原生军队详情面板；「军团列表」与「散列军队」隐藏计数胶囊，其中「散列军队」分组支持点击折角下拉折叠/展开（`unassigned_expanded`）。
