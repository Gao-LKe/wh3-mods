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
- `force_detail_cache[mf_cqi]` 仅缓存昂贵稳定的 CCO 字段 `char_cqi / leader_name / portrait_path` 及与 `hp_unit_count` 绑定的 `hp_percent`；`unit_count / unit_capacity / strength / upkeep / ap_percent` 与位置、行省、姿态等轻量字段每次 `reconcile()` 实时刷新。
- `invalidate_force_cache()` 清空缓存；清理时机：玩家回合开始（入口 FactionTurnStart）、UI 刷新按钮、战后 `on_post_battle`、`set_env/reset`。
- 打开面板 `toggle_panel` 优先调用 `reconcile()` 获取实时快照（保留重属性缓存命中）；`do_refresh` 先清重属性缓存再重新扫描。`peek/get_last_snapshot` 供 UI 按需读取最近快照。

## 军队模板存储（2026-12-15）
- store 新增 `next_template_id` 与 `templates` 数组；模板结构 `{ id, culture, name, units={{key,count}}, total }`，随本存档 JSON 序列化/反序列化（不再使用跨存档 `army_templates.txt`）。
- 新增 API：`list_templates(culture)`（空 culture 返回全部）、`get_template(id)`、`save_template(culture, name, units)`（同 culture+name 覆盖更新，返回深拷贝）、`remove_template(id)`；所有写操作 `notify_change()`。
- 反序列化兼容旧存档（无 templates 字段按空处理），清洗非法项并按最大 id 修复 `next_template_id`。

- 外部事件（姿态切换等）可调用 `state.notify_state_changed()` 主动触发 on_change/UI 快照刷新。
