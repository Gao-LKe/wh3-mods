# 演进历史

## 2026-12-13
- 从 `asset/buyLevel.pack` 解包重建源码工程：`src/`（脚本 + 图标）、`tools/build_pack.ps1`（零依赖 PFH5 打包）、`tools/pack_tool.py`；构建产物输出 `dist/buyLevel.pack`。
- 初版单兵升级：点击兵牌卡记录目标，未选中时整队；后按反馈合并为单按钮。
- 最终交互：按钮点击时实时扫描兵牌选中状态，0 个选中升整队、1 个升该兵牌/角色、Shift 范围多选升全部选中项，费用合计；兵牌数量用 `ChildCount()` 动态遍历。
- 排查确认：`UIComponent` 无 `IsSelected` 方法，选中状态靠 `CurrentState()` 的 `selected`/`active`；Shift 多选的选中状态更新晚于点击事件，按钮刷新改为 50ms 延迟。
- 排查确认 WH3 脚本层无按钮右键事件，放弃右键方案。
- 用户加入大量其他 Mod 后出现回归（多选/单选都退化为整队），已加入诊断日志 `buyLevel_debug.txt` 但尚未拿到最终结论；交接给后续 Agent 继续。
- 隔离了 workshop 旧版包（`3751933623/buyLevel.pack.disabled_bak`），并删除过游戏脚本缓存 `loadfast_cache_*.bin`。
- 通过 `buyLevel_debug.txt` 实锤大型 Mod 列表下退化为整队的根因：多维护费减免 Mod（如 `3054563687` `-25%` 叠加领主/科技减免）将部分兵牌 `UpkeepCost` 压至 `0`，原逻辑直接丢弃导致 `#targets == 0` 误走整队升级；同时补齐标准 `cco("CcoCampaignUnit", id)` + `pcall`、递归扫描与 `cm:real_callback`。
- 实装最终规则：实际维护费为 0 时自动回退兵种基础维护费 `UnitRecordContext.UpkeepCost`（仅天生 0 维护费跳过且不退化为整队）；Tooltip 按同类兵种合并展示（`名称 xN：费用 金币`）；移除临时诊断日志并重新打包。
- 修复普通英雄升级失效：兼容嵌入式英雄（先检 `is_embedded_in_military_force()` 再读 `embedded_in_military_force()`，纯角色升级不强依赖军队）与大地图独立英雄（`find_parent` 回退 `button_group_agent` 并用 `get_forename()` 取本地化名）。
- 新增兵牌升级后粘性选中机制（绑定 `force_cqi` 保留 `card_cqi` 集合），解决加经验重绘兵牌后 UI 选中态被清空导致连点误升整队的问题；点击除升级按钮外任意位置/切角色/关面板自动清除。
- 补齐游戏 `data/buyLevel.png` 同名封面图，确认启动器更新按钮依赖“本地 pack + 同名 png + 已订阅工坊条目”，并输出英文版创意工坊介绍。
