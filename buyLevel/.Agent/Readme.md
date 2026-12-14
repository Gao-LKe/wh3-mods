# BuyLevel（买等级）

《全面战争：战锤3》战役 Mod。兵牌栏底部注入一个升级按钮（沿用原右侧按钮的位置与图标），花费金币升级当前军队。

- **无选中兵牌**：整队每个单位 +1 级（费用 = 军队总维护费 × army 倍率）。
- **选中兵牌（支持 Shift 点最左/最右范围多选）**：只升级选中的兵牌，费用为各项之和（普通单位按 `UpkeepCost` × army 倍率，实际维护费被减免至 0 时自动回退基础维护费 `UnitRecordContext.UpkeepCost`；角色按等级 × 100 × lord 倍率），Tooltip 按同类兵种合并展示（`名称 xN`）；升级后在脚本侧粘性保留本次选中目标，方便连点不跳回整队。
- **选中领主/嵌入式英雄/大地图独立英雄**：均可直接升级（`add_agent_experience`，按等级经验阈值；自动兼容 `button_group_army` 与 `button_group_agent`）。
- 点军队旗帜、关闭兵牌栏或点击除升级按钮外的任意位置自动清除粘性选中。
- MCT 提供两个独立倍率与保存按钮，关闭 MCT 时实时刷新按钮 tooltip。

> **当前状态（2026-12-13）**：整队、单选、Shift 范围多选（含 0 维护费回退与同类合并展示）、升级后粘性连点、嵌入式普通英雄与大地图独立英雄升级均已实测通过并完成最终打包部署。

## 目录结构

```
buyLevel/
├── src/script/campaign/mod/buyLevel.lua       # 主逻辑（按钮、多选扫描、整队/单位/角色升级）
├── src/script/mct/settings/buyLevel_mct.lua   # MCT 配置
├── src/ui/skins/default/                      # buyLevel_btn_army.png / buyLevel_btn_lord.png
├── tools/build_pack.ps1                       # 零依赖 PFH5 打包
├── tools/pack_tool.py                         # 解包 / 列表工具
├── dist/buyLevel.pack                         # 构建产物
└── asset/                                     # 历史发布包（与创意工坊 3751933623 同源）
```

## Experience

- **多选与粘性选中**：遍历 `units_panel -> main_units_panel -> units` 动态子组件，Shift 范围多选状态更新晚于点击事件，按钮刷新延迟 `50ms`（`cm:real_callback`）；加经验会重绘兵牌清空 UI 选中态，因此在升级成功后按当前 `force_cqi` 粘性保留 `sticky_card_cqis` 方便连点。
- **0 维护费回退**：多维护费减免 Mod 叠加会将部分兵牌 `UpkeepCost` 压至 `0`，需自动回退 `UnitRecordContext.UpkeepCost`；仅两者皆 `<= 0` 时跳过且绝不退化为整队。
- **部署**：测试包与封面放游戏 `data/buyLevel.pack`、`data/buyLevel.png`（游戏运行中文件被占用，需先退出再覆盖）。
- 跨 Mod 通用的 WH3 UI/Lua/CCO/启动器/缓存避坑见主目录 `../.Agent/Memory/WH3_Dev_Guide.md`。

## Advice

- 兵牌数量上限由其他 Mod 决定，动态遍历容器即可。
- 升级按钮只保留右侧一个（id `buyLevel_btn_lord`），旧版左侧 `buyLevel_btn_army` 在热加载场景下会被隐藏。

## TODO

- [x] 定位并修复大型 Mod 列表下多选/单选退化为整队的回归（改用标准 `cco("CcoCampaignUnit", id)` + `pcall` + 递归扫描 + `cm:real_callback`；0 实际维护费回退基础维护费 `UnitRecordContext.UpkeepCost`；全量合并展示同类兵种 `名称 xN`）
- [x] 移除临时诊断日志代码并重新打包
- [x] 修复嵌入式普通英雄（`is_embedded_in_military_force()`）与大地图独立英雄（`button_group_agent` 回退）升级不生效问题
- [x] 增加兵牌升级后粘性选中保留机制，支持单选/多选连点不跳回整队
- [x] 补齐 `data/buyLevel.png` 封面图并完成最终版部署与英文创意工坊介绍翻译
