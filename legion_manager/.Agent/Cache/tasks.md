# 军团管理（Legion Manager）任务清单

## 已完成阶段
- [x] **T0–T8**: 存储层、纯军团指令引擎、UI 面板、姿态同步、招募/模板整合初版

## 代码审查修复批次（2026-12-15 晚）
- [x] **T9**: 指令引擎修复（`orders.lua` + `test_orders.lua`：`scripted_move_guard` token 防竞态、常驻监听 `get_legion_by_mf` O(1) 前置过滤、`can_char_reach_position` 使用当前 `info.stance`）
- [x] **T10**: 存储缓存修复（`state.lua` + `test_state.lua`：缓存仅保留 `leader_name/portrait_path/hp_percent`，实时读取 `ap_percent/unit_count/unit_capacity/upkeep/strength`）
- [x] **T11**: 模板招募与 UI 守卫修复（`templates.lua` + `test_templates.lua` + `ui.lua` + `test_ui.lua`：模板招募选中角色、0 招募费与在招队列判定、`ctx_id -> unit_key` 缓存、打开面板实时 `reconcile`、`set_leader` 取消在途队列、F 快捷键 HUD 可见性守卫）
- [x] **T12**: 四套单测全量回归、`build_pack.ps1` 重新打包部署 `data/` 并同步 `.Agent/` 文档
