# BuyLevel 实现与交接笔记

## 架构

- 入口：`src/script/campaign/mod/buyLevel.lua`，`cm:add_first_tick_callback` 中注册全部监听。
- 配置：`src/script/mct/settings/buyLevel_mct.lua`，两个 `text_input` 倍率 + 一个 `action` 保存按钮。
- 构建：`tools/build_pack.ps1` 将 `src/` 递归打包为 PFH5（无压缩、MOD 类型），输出 `dist/buyLevel.pack`；测试包复制到游戏 `data/buyLevel.pack`。
- 按钮：只保留右侧按钮（id `buyLevel_btn_lord`，图标 `buyLevel_btn_lord.png`），旧 `buyLevel_btn_army` 在热加载残留时隐藏。

## 事件与刷新

| 事件 | 作用 |
|---|---|
| `PanelOpenedCampaign("units_panel")` | 重建 / 刷新按钮 |
| `ComponentLClickUp`（任意 UI 点击） | `real_callback(create_button, 50)` 延迟刷新（等待选中状态更新） |
| `CharacterSelected` | 点旗帜 / 切换角色时刷新 |
| `ComponentLClickUp`（按钮 id） | 执行升级 |
| `MctFinalized` | 刷新倍率相关 tooltip |

## 多选扫描与粘性选中（最终实现）

1. 优先从 `units_panel -> main_units_panel -> units`（回退 `units_panel`）递归扫描全部子组件，按 `LandUnit` / `AgentUnit` 前缀识别卡片，不写死兵牌数量。
2. **选中状态**：`UIComponent` 无 `IsSelected` 方法，用 `card:CurrentState():match("selected") ~= nil` 判断。
3. **CCO 读取**：统一通过 `card:GetContextObjectId("CcoCampaignUnit")` + 全局 `cco("CcoCampaignUnit", cqi_str)`（全 `pcall` 防护）读取 `Name`、`UpkeepCost`、`CharacterContext`。
4. **0 维护费回退**：若当前实际维护费 `UpkeepCost <= 0`（多减免 Mod 叠加导致），自动回退读 `UnitRecordContext.UpkeepCost`（基础维护费）；仅两者都 `<= 0` 时标记跳过，且选中数 `> 0` 时绝不退化为整队升级。
5. **Tooltip 合并展示**：多选时按 `(name, skipped)` 合并同类兵种计数与费用（`名称 xN：总费用 金币`）。
6. **粘性选中**：升级兵牌后引擎重绘会清空 UI `selected` 状态，脚本绑定当前军队缓存 `sticky_card_cqis` 方便连点；点击除升级按钮外任意位置、`CharacterSelected` 或关闭 `units_panel` 时立即清除。

## 英雄与升级执行

- **军队获取（`get_character_military_force`）**：领主走 `has_military_force() → military_force()`；嵌入式普通英雄走 `is_embedded_in_military_force() → embedded_in_military_force()`（严禁未判 `is_embedded_in_military_force()` 直接调用，否则触发 C++ `0xc0000409`）。
- **大地图独立英雄**：`find_parent()` 在 `button_group_army` 不可见时自动回退 `button_group_agent`；无军队且无兵牌选中时直接构造单角色目标，用 `get_forename()` + `common.get_localised_string()` 取名。
- **扣款与升级**：0 选中且有军队升整队；选中普通兵牌按 `UpkeepCost × army 倍率` 扣款并调用 `cm:add_experience_to_unit`；角色按 `rank × 100 × lord 倍率` 扣款并调用 `cm:add_agent_experience`。

## 验证记录与踩坑

- **多 Mod 叠加退化为整队**：实锤是减维护费 Mod（如 `3054563687` `-25%` 叠加领主/科技减免）将部分兵牌 `UpkeepCost` 压至 `0`，原逻辑直接丢弃导致 `#targets == 0` 误走整队；改为回退 `UnitRecordContext.UpkeepCost` + 区分 `all_selected` 与 `upgradable` 后解决。
- **普通英雄升级失效**：原逻辑无条件要求 `character:has_military_force()`，直接拦死了嵌入式英雄与独立英雄；修复后均已通过实测。
- **启动器缺少更新按钮**：本地 `data/` 必须同时有 `buyLevel.pack` + 同名 `buyLevel.png` 且 Steam 已订阅 `3751933623`。

## 已知限制

- WH3 脚本层无右键点击事件，右键入口不可实现。
- 原版引擎限制 Shift 多选仅支持普通兵牌，角色卡不能与普通兵牌混选。
