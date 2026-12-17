# 军团管理（Legion Manager）

《全面战争：战锤3》战役 Mod（产物 `!legion_manager.pack`）。通过右下角回合结束轮盘上的独立古铜战旗按钮打开管理面板，将多支己方军队编成“1 主帅 + N 成员”的军团（任何活跃军队要么在军团内、要么在散列区），在 UI 内闭环下达**跟随主帅、驻守行省、攻击敌军、攻占行省**指令，数据采用内存哈希表 + JSON 随战役存档绑定。

> **当前状态（2026-12-17）**：阶段一（存储层 + 右下轮盘 UI）与阶段二（军团指令引擎、攻击/攻占/驻守拆分、持久性/单次指令、底层有界圆扩展 Move、手动操作跳过、F 快捷键、HP/行动力、姿态同步、招募部队/精英招募、军队模板保存/模板招募/删除）已完成；2026-12-17 新增：统一距离优先选敌（敌城+敌军，驻守也攻城不跨省，攻占清省后按邻接连续跨省链式推进）、整军裁撤（二次确认）、模板绑定与模板补员、成员卡「军队操作」独立下拉与「更多操作」模板菜单、行省状态显示具体省名；均已打包部署至游戏 `data/`。

## 目录结构

```
legion_manager/
├── src/
│   ├── script/campaign/mod/legion_manager.lua   # 薄入口：存档 JSON 桥接、env 注入、唯一玩家回合开始监听
│   ├── script/legion_manager/
│   │   ├── json.lua                             # 无依赖纯 Lua JSON 编解码
│   │   ├── state.lua                            # 军团逻辑管理、reconcile 与序列化
│   │   ├── orders.lua                           # 指令引擎（串行队列、可达性移动抽象、扇形合击、自动分避战、调试日志）
│   │   ├── templates.lua                        # 军队模板服务（构成读取、模板补招引擎）
│   │   └── ui.lua                               # 右下轮盘入口、折叠卡片面板、F 快捷键、HP/行动力、浮层菜单与更多操作列
│   └── ui/
│       ├── legion_manager/*.twui.xml            # 12 套独立 UUID v142 金边/头像/控件模板
│       └── skins/default/legion_manager_wheel.png
├── tools/
│   ├── build_pack.ps1                           # 零依赖 PFH5 打包
│   ├── gen_twui.py / gen_assets.py              # 皮肤模板与轮盘图标/封面生成
│   ├── run_lua.py                               # lupa 离线 Lua 测试运行器
│   └── test_{state,orders,ui,templates}.lua     # 离线单元测试套件
└── dist/!legion_manager.pack / !legion_manager.png
```

## Experience

- **WH3 实机真坑**：`math.huge` 为 `nil`（有限数判断统一用 `n - n ~= 0`）；事件回调 `context` 是 `userdata`（严禁 `type(context) == "table"`）；`cco` 是可调用对象非 `"function"`（直接判 `cco ~= nil`）；`Portholes` 头像原图固定 `300×164`，通过 `clipchildren="true"` 按 `117×64` 居中裁切进 `68×68` 金框实现零变形高清大头特写；双层金边内层 `dockpoint="Center"` 时不能叠加 `offset="1.00,1.00"`，否则左上边框被遮产生凹陷感。
- 跨 Mod 通用避坑已同步沉淀至 `../.Agent/Memory/WH3_Dev_Guide.md`。

## Advice

- 数据按军队实体 `mf_cqi` 绑定，换将/领主重伤不丢编组；存档走 `cm:save_named_value` 存单条 JSON 字符串，默认值 `""`。
- 常驻战役监听：入口 1 个「玩家回合开始」(`FactionTurnStart` + `is_human()`)；`orders.init` 另加 2 个监听——`CharacterFinishedMovingEvent` 区分脚本移动与玩家手动移动（手动移动主帅后同回合内让未受控副队跟随，被手动操作的将领本回合跳过模组操纵）与 `ForceAdoptsStance`（主帅切换强行军/扎营/劫掠等姿态时让副队镜像同步）；`ui.init` 另加 1 个 `ShortcutPressed` 监听响应 F 快捷键（需快捷键集含 `script_F` 绑定，已补本机 SSS.keys.xml / default_keys.xml）。

## TODO

- [x] T0：右下轮盘挂点、领主头像 CCO、行省/敌军 API 与存档机制调研
- [x] T1：`json.lua` + `state.lua` + 入口存档桥接与离线单测
- [x] T2：`orders.lua`（跟随主帅、驻守行省、攻击敌军、攻占行省、三阶段合击、1 跳行省筛选）
- [x] T3：右下轮盘古铜入口 + 上下分区折叠卡片 UI + 领主裁剪大头头像 + 定位图标 + 目标选择浮层
- [x] T4：打包部署 `!legion_manager.pack` / `!legion_manager.png` 与 GitHub 仓库托管
- [x] T5：持久性/单次指令分类、目标被消灭/换领主转待命、人手操作跳过、底层可达性移动抽象、F 快捷键、HP 展示与成员更多下拉菜单
- [x] T6（2026-12-17）：统一距离优先选敌、驻守攻城、攻占跨省链式推进、整军裁撤、模板绑定与模板补员、成员卡「军队操作」下拉拆分、行省状态具体化
- [ ] 后续扩展：成员「更多操作」下拉列追加按钮、扎营/伏击姿态指令
