# 存储层与入口骨架（T1 实现记录）

## 文件
- `src/script/legion_manager/json.lua`：纯 Lua JSON 编解码（`encode` / `decode`），UTF-8 原样透传，支持 `\uXXXX` 与代理对；对象键转字符串，空表编码 `{}`；全程 `string.byte/sub/match`，无 `find`。
- `src/script/legion_manager/state.lua`：`set_env` / `set_force_provider` / `set_on_change` / `reset`、`serialize` / `deserialize`、`get_player_active_forces`、`reconcile`、`get_ui_snapshot`、CRUD 与指令/查询 API。`deserialize` 还原数字键并重建 `mf_to_legion`，失败安全回退空状态；`reconcile` 只做数据修正不触发 `on_change`（由入口统一通知 UI，避免重复刷新）。
- `src/script/campaign/mod/legion_manager.lua`：顶层注册存档/读档回调（`load_named_value` 默认 `""`）；`first_tick` 注入 env、加载可选 `ui`、反序列化或重置、初始 `reconcile`、注册唯一 `FactionTurnStart` 监听，暴露 `_G.LEGION_MANAGER`。
- `tools/test_state.lua` + `tools/run_lua.py`：离线单元测试（mock 引擎对象与入口沙盒）。

## 验证
- 运行：`cd S:\gameDev\wh3\legion_manager && env -u HTTP_PROXY -u HTTPS_PROXY uv run --no-project --with lupa python tools/run_lua.py tools/test_state.lua`
- 本机无独立 `lua.exe`，经由 Python + `lupa`（Lua 5.5）执行；测试返回失败数作退出码。
- 结果：279 passed, 0 failed（2026-12-14）。

## 约定
- 快照结构：`{ faction_key, legions = { { id, name, leader_mf_cqi, leader_name, leader, members, force_count, total_unit_count, total_strength, total_upkeep, directive } }, unassigned = { force... } }`；成员与散列详情均带 `legion_id`、`effective_directive`。
- `get_legion_by_mf(mf_cqi)` 返回 `legion_id`。
- UI 模块约定接口：`set_env(env)`、`on_state_changed(snapshot)`（T3 实现时对齐）。

- 2026-12-15：军队快照新增 `hp_percent`（军队平均血量百分比，优先 `CcoCampaignMilitaryForce.AverageHealthPercentage/HealthPercent`，回退 `CcoCampaignUnit.HealthPercent` 求平均）。

## 军队重属性缓存（2026-12-15）
- `force_detail_cache[mf_cqi]` 缓存 `leader_name / portrait_path / unit_count / unit_capacity / strength / upkeep / ap_percent / hp_percent / char_cqi`；位置、行省、姿态等轻量字段每次刷新。
- `invalidate_force_cache()` 清空缓存；清理时机：玩家回合开始（入口 FactionTurnStart）、UI 刷新按钮、战后 `on_post_battle`、`set_env/reset`。
- 打开面板 `toggle_panel` 优先使用 `get_last_snapshot()`，不调用 `reconcile()` 全量扫描；`do_refresh` 才清缓存并重新扫描。`peek/get_last_snapshot` 供 UI 读取最近快照。
