# 我不想招募它（WH3 UI Mod）

## 项目简介

《我不想招募它》是一个面向《全面战争：战锤3》（Total War: WARHAMMER III）的 UI / Lua 脚本 Mod，用于在招募栏中隐藏不需要的兵种（兼容原版与所有第三方兵种 Mod），解决后期及多 Mod 环境下招募栏过于臃肿的问题。

- **技术路线**：Lua 脚本动态控制招募面板 UI（`UIComponent` 可见性与局部布局重排）+ 顶栏右侧共享无边框横向工具栏 `wh3_recruit_side_bar`（挂载 `title_docker`，原生 `SetDockingPoint(3)` 右上角停靠，自定义 32×32 金色眼睛图标，与 `army_templates` 共用）+ 管理模式卡片防误触遮罩层（零覆写原版 `units_panel.twui.xml`）。
- **数据持久化**：跨存档读写游戏根目录 `dont_recruit_it_hidden.txt`（零存档触碰，兼容 UTF-8 BOM）。
- **管辖范围**：严格白名单，仅管辖**正常招募（本地 + 全局）**与**精英招募（RoR）**；盟友招募、拉死、祝福孵化、雇佣兵等其他招募池不介入并自动隐藏管理按钮。
- **游戏路径**：`S:\SteamLibrary\steamapps\common\Total War WARHAMMER III`

## Experience

- 本 Mod 仅对正常招募与精英招募（RoR）严格白名单生效；打开时拆拍（兵牌 0ms+10ms 藏卡防闪现，工具栏 0.25s 同拍显示），并与 `army_templates` 共用 `title_docker -> wh3_recruit_side_bar`。
- 跨 Mod 通用的打包、日志排错、WH3 UI/Lua/滚动条重排避坑见主目录 `../.Agent/Memory/WH3_Dev_Guide.md`。

## Advice

- 交互方式采用招募面板内“管理隐藏”开关按钮，管理模式下展示全部兵种并标记已隐藏项，点击切换状态，关闭管理模式立即生效。
- 遮罩去绿、弱化红色压暗并放大红叉；按钮无多余 Tooltip；管理模式卡片悬停仅显示对应兵种名称。
- 隐藏配置需跨存档全局记住；仅管辖正常招募与精英招募（严格白名单），不管盟友及其他特殊招募池。

## TODO

- [x] 安装 RPFM v5.3.4 并搭建零依赖 PFH5 打包工具链
- [x] 摸底 WH3 招募面板 UI 层级结构与刷新事件
- [x] 实现正常招募 + 精英招募（RoR）严格白名单管理、柔和遮罩、兵种名 Tooltip、滚动条自底向上重排与封面生成
- [x] 修复读档期崩溃与高危 Layout 调用，部署最新 `!dont_recruit_it.pack` 与 `!dont_recruit_it.png` 至游戏 `data/`
- [x] 修复原版单开时 `list_box:Resize()` 压缩卡片宽度的问题（改为纯引擎自底向上 `Layout()`）
- [x] 修复与宽屏招募 UI Mod 叠加兼容性并升级为 `title_docker` 原生右上角停靠的共享无边框横向工具栏（含自定义 32×32 眼睛图标）
- [x] 完成兵牌隐藏拆拍防闪现、扫描剪枝/静态缓存/局部重排性能优化，以及管理模式展开卡片后横向滚动条上限刷新修复
