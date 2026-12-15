# 军团管理（Legion Manager）

《全面战争：战锤3》战役 Mod（产物 `!legion_manager.pack`）。通过右下角回合结束轮盘上的独立古铜战旗按钮打开管理面板，将多支己方军队编成“1 主帅 + N 成员”的军团（任何活跃军队要么在军团内、要么在散列区），在 UI 内闭环下达**跟随主帅、驻守行省、攻击敌军、攻占行省**指令，数据采用内存哈希表 + JSON 随战役存档绑定。

> **当前状态（2026-12-15）**：阶段一（存储层 + 美化版右下轮盘 UI）与阶段二（三大指令引擎、三阶段合击、攻击敌军/攻占行省拆分、当前+相邻 1 省范围筛选、驻守自动分避战、持久性/单次指令分类）均已完成打包部署至游戏 `data/`。

## 目录结构

```
legion_manager/
├── src/
│   ├── script/campaign/mod/legion_manager.lua   # 薄入口：存档 JSON 桥接、env 注入、唯一玩家回合开始监听
│   ├── script/legion_manager/
│   │   ├── json.lua                             # 无依赖纯 Lua JSON 编解码
│   │   ├── state.lua                            # 军团逻辑管理、reconcile 与序列化
│   │   ├── orders.lua                           # 指令引擎（串行队列、三阶段合击、1 跳行省筛选）
│   │   └── ui.lua                               # 右下轮盘入口、上下分区折叠卡片面板与浮层选择器
│   └── ui/
│       ├── legion_manager/*.twui.xml            # 12 套独立 UUID v142 金边/头像/控件模板
│       └── skins/default/legion_manager_wheel.png
├── tools/
│   ├── build_pack.ps1                           # 零依赖 PFH5 打包
│   ├── gen_twui.py / gen_assets.py              # 皮肤模板与轮盘图标/封面生成
│   ├── run_lua.py                               # lupa 离线 Lua 测试运行器
│   └── test_{state,orders,ui}.lua               # 离线单元测试套件
└── dist/!legion_manager.pack / !legion_manager.png
```

## Experience

- **WH3 实机真坑**：`math.huge` 为 `nil`（有限数判断统一用 `n - n ~= 0`）；事件回调 `context` 是 `userdata`（严禁 `type(context) == "table"`）；`cco` 是可调用对象非 `"function"`（直接判 `cco ~= nil`）；`Portholes` 头像原图固定 `300×164`，通过 `clipchildren="true"` 按 `117×64` 居中裁切进 `68×68` 金框实现零变形高清大头特写；双层金边内层 `dockpoint="Center"` 时不能叠加 `offset="1.00,1.00"`，否则左上边框被遮产生凹陷感。
- 跨 Mod 通用避坑已同步沉淀至 `../.Agent/Memory/WH3_Dev_Guide.md`。

## Advice

- 数据按军队实体 `mf_cqi` 绑定，换将/领主重伤不丢编组；存档走 `cm:save_named_value` 存单条 JSON 字符串，默认值 `""`。
- 常驻战役监听只保留 1 个「玩家回合开始」(`FactionTurnStart` + `is_human()`)，配合打开 UI 时惰性 `reconcile()`，过回合零多余开销。

## TODO

- [x] T0：右下轮盘挂点、领主头像 CCO、行省/敌军 API 与存档机制调研
- [x] T1：`json.lua` + `state.lua` + 入口存档桥接与离线单测
- [x] T2：`orders.lua`（跟随主帅、驻守行省、攻击敌军、攻占行省、三阶段合击、1 跳行省筛选）
- [x] T3：右下轮盘古铜入口 + 上下分区折叠卡片 UI + 领主裁剪大头头像 + 定位图标 + 目标选择浮层
- [x] T4：打包部署 `!legion_manager.pack` / `!legion_manager.png` 与 GitHub 仓库托管
- [ ] 二期可选扩展：扎营/伏击姿态指令、同步更新 `test_orders.lua` / `test_ui.lua` 覆盖三阶段合击与攻占行省新用例
