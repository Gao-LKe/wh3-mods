# 工作空间演进历史

## 2026-12-11
- 确立 `S:\gameDev\wh3` 为《全面战争：战锤3》多 Mod 开发总工作空间，按子目录拆分独立 Mod 项目（当前包含 `buyLevel/` 与 `dont_recruit_it/`）。
- 安装 RPFM v5.3.4 至 `M:\devEnv\rpfm`，建立零依赖 PFH5 打包/解包与封面生成脚本实践。
- 沉淀根目录 `.Agent/` 通用知识库（`Memory/WH3_Dev_Guide.md`），统一收录游戏路径、日志排查、常用 UI 注入点、Lua/CCO/MCT 惯用法与避坑清单。
- 完成 `dont_recruit_it` 正常招募 + 精英招募（RoR）严格白名单、柔和遮罩配色、横向滚动条自底向上重排修复与中英双语封面生成，并将 WH3 9.0 精英招募 UI 判定规律回写至通用开发手册。
- 新增 `dcm_cn/` 独立汉化包（`!pwd5032_dynamic_movement_cn.pack`），完成 Dynamic Campaign Movement（3697013323）MCT 设置面板全部界面、分页与锁定提示的简体中文汉化并部署。
- 新增 `army_templates/` Mod（`!army_templates.pack`），实现招募面板右侧共享垂直工具栏（`wh3_recruit_side_bar`，与 `dont_recruit_it` 共享并按「隐藏管理眼睛 → 保存模板 → 军队模板」自动排版缩放）、跨存档纯文本保存（按种族过滤、同名覆盖、排除领主与英雄）、带中文输入框的保存弹窗、垂直滚动条模板列表与本地优先/全局兜底异步一键招募，并生成 `512×512` 双语封面 `!army_templates.png`。
- 同步升级 `dont_recruit_it`（`!dont_recruit_it.pack`）接入共享右侧垂直工具栏 `wh3_recruit_side_bar`，并将隐藏管理按钮图标更换为自定义 32×32 金色眼睛图标 `icon_eye.png`（单开 1 按钮、与 `army_templates` 双开自动合为 3 按钮，精英招募切池自动收为 1 按钮）。

## 2026-12-12
- 统一重构 `army_templates` 与 `dont_recruit_it` 共享工具栏 `wh3_recruit_side_bar`：固定挂载于 `recruitment_options -> title_docker` 下，改用原生右上角停靠 `SetDockingPoint(3)` + `SetDockOffset(-72, 8)` 的**无边框纯透明横向工具栏**（高 40px，按钮从右向左按需延伸：`眼睛 → 保存模板 → 军队模板`，原生父子 0ms 同显隐、避开原版 `?`/`×` 与 Full View 垂直滚动条，移除全部坐标探测与关闭按钮猜测代码）。
- 为 `army_templates` 补齐“已打开保存/列表弹窗时再点对应按钮直接关闭”的 Toggle 交互。
- 优化 `dont_recruit_it` 性能与体验：兵牌隐藏（0ms + 10ms 兜底）与工具栏绘制（0.25s）拆拍防闪现；增加 `ctx_id → unit_key` 静态缓存、UI 树剪枝与脏 `list_box` 按需重排（去掉外层整板 `Layout()`）；修复管理模式展开隐藏兵牌时横向滚动条上限未同步的问题（通过 `listview` 1px 抖动 `Resize` 强制触发 C++ `OnResized` 刷新 `hslider` 滚动上限）。

## 2026-12-13
- 完成 `buyLevel/`（`buyLevel.pack`）单按钮多选升级收尾与问题修复：修复多减免 Mod 叠加导致 0 维护费兵牌退化为整队的问题（自动回退基础维护费 `UnitRecordContext.UpkeepCost` + 同类兵种 `名称 xN` 合并 Tooltip）、修复嵌入式普通英雄（`is_embedded_in_military_force()`）与大地图独立英雄（`button_group_agent`）升级失效，新增升级后粘性选中保留机制，补齐 `data/buyLevel.png` 封面图并完成部署。

## 2026-12-13
- `buyLevel` 重建源码工程（`src/` + `tools/` + `dist/`），补齐项目 `.Agent/` 文档。
- `buyLevel` 升级按钮合并为单个（保留右侧按钮），升级逻辑改为按钮点击时实时扫描兵牌选中状态：无选中升整队，选中 1 张升该兵牌/角色，Shift 范围多选则升级全部选中项并合计费用；兵牌数量用 `ChildCount()` 动态遍历，不写死上限；点旗帜或清空选择自动回到整队。
- 角色卡通过 `CcoCampaignUnit -> CharacterContext -> CQI` 识别，角色用 `add_agent_experience`，普通单位用 `add_experience_to_unit`。
- 排查确认 WH3 脚本层无按钮右键事件（UI 事件表只有左键/悬停/快捷键等），放弃右键方案。
- 通用手册补录兵牌多选检测、角色卡 CCO 链路、`out()` 不落盘的日志坑。
- `buyLevel.pack` 部署至游戏 `data/`；仅启用 `buyLevel + groovy_mct` 时验证通过，加入大量其他 Mod 后多选/单选回归为整队，已加入 `buyLevel_debug.txt` 诊断日志并交接后续排查。

## 2026-12-14 ~ 2026-12-15
- 新增 `legion_manager/`（`!legion_manager.pack`）军团管理 Mod：右下角轮盘挂载古铜战旗按钮，实现上下分区折叠卡片面板（零变形 `Portholes` 裁剪大头头像、对称 1px 金边、原版图标与定位按钮）、内存哈希表 + JSON 随存档绑定持久化、唯一「玩家回合开始」常驻监听。
- 完成阶段二指令执行引擎 `orders.lua`：支持跟随主帅、驻守行省、攻击敌军（三阶段合击：先聚集 → 一起走 → 大部分到位末队主攻 + AP 不足轮换 + 敌逃重追）与攻占行省（优先最近敌城、全占原地待命），目标筛选限定当前行省 + 往外扩 1 个相邻行省（1 跳 BFS）。
- 沉淀 3 条 WH3 真机避坑至 `Memory/WH3_Dev_Guide.md`（`math.huge == nil`、`context` 为 `userdata`、`cco` 非 `"function"`），并将整个 `S:\gameDev\wh3` 工作空间托管至 GitHub 私有仓库 `Gao-LKe/wh3-mods`。

## 2026-12-17
- `legion_manager` 修复手动移动主帅后下达攻占行省/攻击敌军被跳过的问题：显式下达军团指令时清除该军团本回合手动跳过标记。
- `legion_manager` 统一 Move 到达点算法为有界圆扩展（直达 → 圆扩展可达前沿 → 直线/引擎兜底，半径与查询预算有上限），补充障碍与兜底单测。
- `legion_manager` 四项功能：统一距离优先选敌（敌城+敌军，驻守也攻城、攻占清省后沿邻接链式跨省推进、隐藏敌军待命）；成员/散列支持整军裁撤（二次确认）；模板按军队绑定并支持「模板补员」一键补招；成员卡拆分「军队操作」下拉与模板「更多操作」菜单，状态显示 `攻占行省：省名`/`驻守行省：省名`。
- `legion_manager` UI 图标化：新增透明图标按钮模板与 7 个金色图标；定位移右上角；成员卡与散列军队统一「更多操作 / 军队管理」透明图标下拉（散列也支持模板保存/招募/补员）；军团行指令/改名/删除与顶栏新建军团/刷新改为无背景纯图标。
