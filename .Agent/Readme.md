# Total War: WARHAMMER III 多 Mod 开发工作空间

本目录 `S:\gameDev\wh3` 为《全面战争：战锤3》多个独立 Mod 的总工作空间。各 Mod 在各自子目录下独立维护源码、构建产物与专属 `.Agent/` 文档；本目录 `.Agent/` 仅沉淀**跨 Mod 通用的环境配置、工具链、UI/Lua 开发规范与排错经验**。

## 子 Mod 清单

| 目录 | Mod 名称 | 简介 |
|---|---|---|
| `buyLevel/` | BuyLevel（买等级） | 兵牌栏底部注入按钮，花费金币升级整队、选中兵牌（支持 Shift 范围多选）或领主/英雄，接入 MCT 倍率配置 |
| `dont_recruit_it/` | 我不想招募它（Don't Recruit It） | 正常招募与精英招募（RoR）兵种隐藏管理，支持面板内防误触遮罩、滚动条自适应与跨存档纯文本持久化 |
| `dcm_cn/` | 动态战役移动力 MCT 汉化 | 独立汉化包（`!pwd5032_dynamic_movement_cn.pack`），覆盖原 Mod（3697013323）的 MCT 设置面板简体中文文本 |
| `army_templates/` | 军队模板（Army Templates） | 招募面板顶栏右侧共享工具栏注入保存/应用双按钮（与 `dont_recruit_it` 共用无边框横向工具栏），排除领主与英雄跨存档保存编队，支持按种族过滤、同名覆盖、弹窗再点关闭与本地优先/全局兜底一键补齐招募 |
| `legion_manager/` | 军团管理（Legion Manager） | 右下角回合结束轮盘注入古铜战旗按钮，上下分区折叠卡片管理军团与散列军队（含零变形领主大头头像与原生图标），内存哈希表 + JSON 随存档持久化、仅监听玩家回合开始，支持跟随主帅、驻守行省、攻击敌军（三阶段合击）与攻占行省（1 跳邻省筛选、全占待命） |

## 基础环境

- **游戏根目录**：`S:\SteamLibrary\steamapps\common\Total War WARHAMMER III`
- **游戏 Data 目录**：`S:\SteamLibrary\steamapps\common\Total War WARHAMMER III\data`
- **Steam 创意工坊目录**：`S:\SteamLibrary\steamapps\workshop\content\1142710`
- **RPFM 安装路径**：`M:\devEnv\rpfm`（v5.3.4，含 `rpfm_ui.exe` 与 `rpfm_server.exe`）

## Experience

- RPFM v5.0+ 已移除 `rpfm_cli.exe`，改为 `rpfm_server.exe`；纯 Lua/UI Mod 构建直接使用轻量 PFH5 PowerShell 脚本（零外部依赖、沙盒内秒级打包）。
- 排查启动或读档崩溃时，联合查看游戏根目录 `loadfast_log.txt`、`lua_mod_log.txt`、`%APPDATA%\The Creative Assembly\Warhammer3\logs\modified.log` 与 Windows Application EventLog，可定位到具体阶段与崩溃模块。
- RPFM v4/v5 压缩的 PFH5 文件条目常见 Zstandard（`comp=1`，4 字节解压后大小 + `28 b5 2f fd` Zstd 流），解包时可用 `zstandard` 处理。
- WH3 UI / Lua / CCO / MCT 详细规范与避坑清单统一沉淀在 `Memory/WH3_Dev_Guide.md`（改动或踩新坑时直接更新该手册，不在此处重复堆砌）。

## Advice

- `S:\gameDev\wh3` 作为多 Mod 总目录，跨项目通用知识沉淀在根目录 `.Agent/`，单个 Mod 的架构与演进留存在各自子目录 `.Agent/` 中。
- Mod 封面图保持简洁实用风格，与 `.pack` 同名 `.png`、`512×512` 且 `< 1 MB`。
- UI 注入优先走引擎原生父子关系与停靠点（如 `title_docker` + `SetDockingPoint(3)`），避免手写脆弱的坐标探测与关闭按钮猜测补丁。

## TODO

- [ ] 后续如多个 Mod 共享打包/封面脚本，可按需在根目录抽离公共 `tools/` 目录
