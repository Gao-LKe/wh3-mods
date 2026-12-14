# 架构设计与技术方案

## 1. 目标与边界
- **Mod 名称**：我不想招募它（`!dont_recruit_it.pack` / `!dont_recruit_it.png`）
- **作用范围（严格白名单）**：
  1. 正常招募（本地 + 全局）：`recruitment_options/recruitment_listbox` 可见。
  2. 精英招募（RoR）：`recruitment_options/mercenary_display` 可见，且 `title_docker/title_plaque/tx_recruitment_options` 的 `CurrentState()` 为 `"Renown"`，或为 `"Available Mercenaries"` 且 `GetStateText()` 精确匹配官方 12 语言本地化键 `ui_text_replacements_localised_text_regiments_of_renown_header`（辅以 `"精英部队"` / `"Regiments of Renown"` 兜底）。
  3. 其余招募池（盟友、拉死、祝福孵化、雇佣兵、纳垢等）不介入并自动隐藏右上角管理按钮。
- **兼容性原则**：不覆写任何原版 `.twui.xml`，仅通过 Lua 动态注入按钮与卡片遮罩，与 `!better_recruitment_ui.pack` 等招募 UI Mod 兼容；纯视觉层隐藏，完全不影响 AI 招募。

## 2. UI 层级与注入点
基于参考 Mod `3743254314`（`!better_recruitment_ui.pack`）、`2790774407`（`pj_recruitment_ui.pack`）与实机验证确认：
- **面板与交互事件**：`PanelOpenedCampaign` / `PanelClosedCampaign`（`units_panel`、`units_recruitment`、`mercenary_recruitment`）、`CharacterSelected`、`CharacterDeselected`、`RecruitmentItemIssuedByPlayer`、以及精确招募切换按钮/筛选按钮/眼睛按钮/遮罩的 `ComponentLClickUp`。
- **共享无边框横向工具栏（`wh3_recruit_side_bar`）**：
  - 固定挂载于 `units_panel -> (main_units_panel) -> recruitment_docker -> recruitment_options -> title_docker` 下，原生父子 0ms 同显隐；
  - 纯透明无边框横向容器（`dont_recruit_side_bar.twui.xml` 的 `sidebar` 状态），原生 `SetDockingPoint(3)`（Top Right）+ `SetDockOffset(-72, 8)`，高 `40px`，宽度按可见按钮数自适应（1/2/3 按钮对应 `46 / 84 / 122px`，从右向左延伸），天然避开原版 `?`/`×` 与 Full View 垂直滚动条；
  - 按钮顺序与 `army_templates` 共享约定：`dont_recruit_manage_btn`（自定义 32×32 金色眼睛图标 `ui/dont_recruit_it/icon_eye.png`）→ `at_btn_save_template` → `at_btn_open_templates`（切到精英招募时自动收为 1 个眼睛按钮）。
- **拆拍与高性能卡片扫描**：
  - 打开招募栏时拆拍执行：兵牌隐藏 **0ms 当帧立即执行 + `10ms` 异步兜底**（消除兵牌闪现），工具栏延迟 `0.25s` 待宽屏 UI Mod 定型后与 `army_templates` 同拍显示；
  - 遍历剪枝跳过 `hslider / vslider / title_docker / buttons_holder / button_holder / header / dy_* / tx_* / icon_* / button_*`，仅对 `recruitment_item`、`*unit_card*` 或列表容器直接子项查 Context；
  - `ctx_id → unit_key` 建立本地静态缓存，避免重复跨 C++ 调 `cco("CcoMainUnitRecord", id):Call("Key")`。
- **脏列表局部重排与滚动条上限刷新**：
  - 仅对实际发生卡片显隐变动的 `list_box` 调 `SetCanResizeWidth(true)` + `Layout()` + 越界 `MoveTo` 归位，再调对应 `listview:Layout()`（不做整板 `recruitment_options:Layout()`，禁止手动 `list_box:Resize()`，严禁对 `hslider / list_clip / frame` 调 `:Layout()`）；
  - 管理模式把隐藏卡片重新展开时，对变脏的 `listview` 做一次 1px 抖动 `Resize(w - 1, h)` → `Resize(w, h)` + `Layout()`，并在下一帧 `real_callback(..., 10)` 补刷一次，强制触发 C++ `OnResized` 同步 `hslider` 完整滚动范围。

## 3. 管理模式与防误招募设计
- 正常模式：对隐藏列表中的兵种卡片执行 `SetVisible(false)` + 自底向上重排；仅恢复本 Mod 隐藏的卡片（`hidden_by_us`），避免覆盖其他筛选 Mod 的结果。
- 管理模式：临时显示被隐藏卡片，并在每张卡片上挂载 `dont_recruit_card_overlay.twui.xml` 遮罩层（`priority="100"`, `interactive="true"`），拦截左键点击防止触发原版招募扣费；悬停 Tooltip 仅显示对应的本地化兵种名。
  - `visible` 状态：全透明 `#00000000`（保留点击拦截，兵牌保持原色）
  - `hidden` 状态：柔和半透明暗灰 `#14101078` + 居中低饱和砖红叉（`ui/skins/default/icon_cross_small.png`, `46×46`, `#C85050CC`）
- 点击遮罩立即切换该 `unit_key` 状态，同步更新本地/全局同兵种遮罩，并即时落盘。

## 4. 跨存档持久化与鲁棒性
- **存储路径**：游戏根目录纯文本文件 `dont_recruit_it_hidden.txt`（每行一个 `unit_key`，便于备份与手改），读取时自动剥离 UTF-8 BOM 并跳过注释与空行。
- **零存档触碰**：不注册 `cm:add_saving_game_callback` / `cm:add_loading_game_callback`，不向战役存档写入任何 `named_value`，禁用或卸载本 Mod 不会坏档。
- **第三方 Mod 兼容性**：不查 DB 表，仅对当前面板真实存在的卡片查表匹配；第三方兵种 Mod 卸载后残留的 `unit_key` 无害，重新启用 Mod 时原隐藏配置自动恢复。

## 5. 本地构建工具链
- `tools/build_pack.ps1`：纯 PowerShell PFH5 打包脚本，沙盒内零依赖 1 秒打包至 `dist/!dont_recruit_it.pack`。
- `tools/gen_cover.ps1`：纯 PowerShell 封面生成脚本，生成经典金框暖金羊皮纸中英双语封面 `dist/!dont_recruit_it.png`（`512×512`，233 KB）。
- `tools/pack_tool.py`：Python PFH5 解包/打包脚本（供解包原版或第三方 `.pack` 使用）。
- `M:\devEnv\rpfm`：RPFM v5.3.4（用于图形化查看或发布 Steam 创意工坊）。

## 6. 踩坑记录
- **读档期崩溃（2026-12-11）**：首版在顶层注册 `cm:add_loading_game_callback` 并在旧存档中调用 `cm:load_named_value(SAVE_KEY, {}, context)`，导致在 `all mods loaded` → `first tick` 窗口与 `twwh3-memreader_plus.dll` 叠加崩溃（`0xc0000005`）。移除存档回调、改为纯文件读写并统一 `twui.xml` 为原版 `8-4-4-16` GUID 格式后彻底解决。
- **隐藏后滚动条未收缩 & 原版卡片变窄（2026-12-11）**：无序 `pairs()` 刷新导致先刷外层 `listview` 后刷内层 `list_box`；改为严格自底向上排序后，又发现手动 `list_box:Resize()` 在原版 UI 下会连带按比例压缩子卡片宽度（每点一次缩一次）。最终移除手动 `Resize()`，仅靠自底向上 `Layout()` + 越界 `MoveTo` 归位解决。
- **高危 `Layout()` 与宽泛点击匹配崩溃（2026-12-11）**：对 `hslider` / `list_clip` / `frame` 调用 `:Layout()` 及 `find("recruit")` 误命中兵牌 `recruitment_item` 存在 C++ CTD 风险；收紧 `Layout()` 白名单与招募切换按钮精确白名单后恢复稳定。
- **WH3 9.0 精英招募判定（2026-12-11）**：未选待招募兵种时 `button_hire_renown` 默认隐藏，且 WH3 9.0 精英招募实际走 `mercenary_display` 的 `"Available Mercenaries"` state + 本地化标题 `{{tr:regiments_of_renown_header}}`；改为 `CurrentState()` + 本地化标题精确白名单后正常识别。
- **双宽屏 Mod 叠加导致按钮消失（2026-12-11 → 12-12 收敛）**：`a_full_view_recruitment_ui` 与 `pj_recruitment_ui` 叠加会拉宽 `title_docker` 并将 `button_holder` 推出可见区；最终收敛为不再挂 `button_holder`，改挂 `title_docker` 下共享容器 `wh3_recruit_side_bar` 并使用原生 `SetDockingPoint(3)` + `SetDockOffset(-72, 8)`，彻底兼容原版、Better Recruitment UI 与 Full View。
- **打开常规招募卡顿与兵牌闪现（2026-12-12）**：兵牌隐藏与工具栏绘制共用 `0.25s` 延迟会导致闪现，全树节点调 `GetContextObjectId` + 整板 `recruitment_options:Layout()` 会导致打开卡顿；通过拆拍（卡片 0ms+10ms / 工具栏 0.25s）、静态缓存、遍历剪枝与脏 `list_box` 局部重排彻底解决。
- **管理模式展开卡片后横向滚动条滑不到底（2026-12-12）**：隐藏卡片恢复 `SetVisible(true)` 时，`listview` 自身宽高未变导致 C++ 不重算 `hslider` 最大滚动上限；通过对变脏 `listview` 做 1px 抖动 `Resize(w - 1, h)` → `Resize(w, h)` + `Layout()` 并在 `10ms` 后补刷一次解决。
