# 军团管理（Legion Manager）

《全面战争：战锤3》战役 Mod（产物 `!legion_manager.pack`）。支持将多支己方军队编成“1 主将 + N 成员”的军团，通过右下角轮盘入口打开管理面板，对单支军队或整支军团统一下达**跟随、驻守（守卫整行省并自动攻击省内敌军）、攻击、扎营**指令，军团数据随战役存档绑定。

> **当前状态（2026-12-14）**：T0 调研与 T1 存储层（`json.lua` / `state.lua` / 入口骨架，离线测试全绿）已完成；阶段一任务 B 已完成：修复 5 处 WH3 实机接口兼容点，交付 `ui.lua`（轮盘入口 + 上下分区折叠面板 + 全局单一浮层菜单 + 新建/改名输入窗 + 定位）、8 个独立 UUID 的 `twui.xml` 模板、轮盘图标与 512×512 双语封面，`!legion_manager.pack` 可构建。指令执行引擎（T2）仍待二期接入。

## 目录结构（现状）

```
legion_manager/
├── src/
│   ├── script/campaign/mod/legion_manager.lua
│   ├── script/legion_manager/
│   │   ├── json.lua
│   │   ├── state.lua
│   │   └── ui.lua
│   └── ui/
│       ├── legion_manager/*.twui.xml
│       └── skins/default/legion_manager_wheel.png
├── tools/
│   ├── build_pack.ps1
│   ├── gen_twui.py
│   ├── gen_assets.py
│   ├── run_lua.py
│   ├── test_state.lua
│   └── test_ui.lua
└── dist/!legion_manager.pack / !legion_manager.png
```

## Experience

- 跨 Mod 通用的 WH3 UI/Lua/CCO/缓存避坑见主目录 `../.Agent/Memory/WH3_Dev_Guide.md`。

## Advice

- 数据按军队 `mf_cqi` 绑定，避免领主换将/重伤丢失编组。
- 存档序列化使用纯字符串 + `cm:save_named_value`，禁止向 `load_named_value` 传 `{}` 默认表。

## TODO

- [x] T0：完成右下轮盘 UI、行省敌军 API、派系扎营姿态与存档 API 调研
- [x] T1：实现 `state.lua` 军团逻辑管理与存档持久化
- [ ] T2：实现 `orders.lua` 单队/军团四大指令与串行队列
- [ ] T3：UI 骨架已完成（轮盘入口/面板/菜单/输入/定位）；行省与敌军敌城选择子窗待 T2 二期接入
- [ ] T4：打包脚本、封面与 pack 已完成；待游戏内实测与回写日志
