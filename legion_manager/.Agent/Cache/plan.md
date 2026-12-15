# 军团管理（Legion Manager）代码审查问题修复计划（2026-12-15 晚）

## 1. 确认修复范围
按审查结论执行「选项 2（Critical #1-#2 + Required #3-#6）+ #9（换帅清队列 & F 快捷键 HUD 守卫）+ #10（招募卡 `ctx_id -> unit_key` 静态缓存）」；暂不改动调试日志默认开关（#7）、军团行长名右推（#8）及死代码清理。

## 2. 模块修改要点
1. **指令引擎（`orders.lua` + `test_orders.lua`）**：
   - **#4 `scripted_move_guard` 令牌化防竞态**：`scripted_move_guard[mf]` 存递增 `step.token`；`clear_scripted_guard(mf, token, 600)` 回调内仅在 `scripted_move_guard[mf] == token` 时清除，防止上一步 600ms 延迟回调误清下一步（150ms 后启动）的脚本移动守卫。
   - **#5 常驻监听 O(1) 归属前置过滤**：`on_leader_finished_moving` 与 `on_leader_adopts_stance` 拿到 `mf_cqi` 后，在调用 `get_force_info` 之前优先查询 `state.get_legion_by_mf(mf_cqi)`（未入团或 AI 派系直接退出，零跨 C++ 查询），并补齐玩家派系校验。
   - **#6 可达性姿态一致**：`can_char_reach_position` 使用角色当前 `info.stance`（为空时回退 `STANCE_DEFAULT`）替代硬编码 `DEFAULT`。
2. **存储缓存（`state.lua` + `test_state.lua`）**：
   - **#3 拆分重 CCO 缓存与实时数值字段**：`force_detail_cache[mf_cqi]` 仅缓存 `char_cqi / leader_name / portrait_path` 以及与 `cached_unit_count` 绑定的 `hp_percent`；`unit_count / unit_capacity / strength / upkeep / ap_percent` 每次实时读取；若 `unit_count` 变化自动重算 `hp_percent`。
3. **模板招募与 UI 交互（`templates.lua` + `test_templates.lua` + `ui.lua` + `test_ui.lua`）**：
   - **#1 模板招募前切换选中目标角色**：对目标角色 `char_cqi` 调用 `common.call_context_command("CcoCampaignCharacter", char_cqi, "Select(false)")`，轮询校验 `cuim:get_char_selected_cqi() == char_cqi`（无 `cuim` API 时放行兼容）后再打开招募面板与点击卡片。
   - **#2 兼容 0 招募费与扣除在招队列**：扫描 `units_panel -> main_units_panel -> units` 容器统计总兵牌槽位数与排队中的招募卡（非现役 `LandUnit/AgentUnit` 节点读取 `CcoMainUnitRecord`），计算 `todo_queue` 时扣除排队数量；点击招募卡后以 `after_units_count > before_units_count or after_treasury < before_treasury` 判定入队成功。
   - **#10 招募卡 `unit_key` 静态缓存**：`templates.lua` 新增 `unit_key_cache[ctx_id]`（`set_env` 时重置）。
   - **#3 UI 面板打开实时同步**：`ui.lua` `toggle_panel()` 打开面板时调用 `state_ref.reconcile()` 获取实时快照。
   - **#9 换帅清队列 & F 键 HUD 可见性守卫**：`ui.lua` `set_leader` 前调用 `cancel_legion_orders(action.legion_id)`；`ShortcutPressed` 在 `!panel_open` 时校验 `hud_campaign` 可见性（`VisibleFromRoot()` 优先，回退 `Visible()`），隐藏时不弹出面板。
