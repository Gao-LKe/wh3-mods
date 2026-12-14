# Total War: WARHAMMER III Mod 通用开发手册

> 面向 `S:\gameDev\wh3` 下所有 Mod 的跨项目通用参考。

## 1. 本地路径与日志速查
- **游戏根目录**：`S:\SteamLibrary\steamapps\common\Total War WARHAMMER III`
- **本地 Mod 部署目录**：`<游戏根目录>\data\`（`.pack` 与同名 `.png` 封面图放置于此）
- **创意工坊目录**：`S:\SteamLibrary\steamapps\workshop\content\1142710\<workshop_id>`
- **常用排错日志**：
  - `<游戏根目录>\lua_mod_log.txt`：Mod 脚本加载顺序、报错与 `out()` 输出
  - `<游戏根目录>\loadfast_log.txt`：脚本加载阶段时间线（`all mods loaded` → `first tick + 3 s`）
  - `%APPDATA%\The Creative Assembly\Warhammer3\logs\modified.log`：实际挂载的 Mod 列表（本地 `data/` 下的 pack 可能显示为 `unknown file`）
  - `%APPDATA%\The Creative Assembly\Warhammer3\crash_report\` & Windows Application EventLog：崩溃模块与异常码（如 `0xc0000005`）

## 2. 打包与美术工具链
- **RPFM**：`M:\devEnv\rpfm`（v5.3.4，`rpfm_ui.exe` 用于图形化检查与创意工坊发布；v5.0+ 已无 `rpfm_cli.exe`）。
- **PFH5 二进制规范**（自研零依赖 PowerShell/Python 打包参考）：
  - Header（28 字节）：`PFH5` (4B) + `flags=3` (Mod, uint32) + `dep_count=0` (4B) + `dep_size=0` (4B) + `file_count` (4B) + `index_size` (4B) + `unix_timestamp` (4B)
  - Index Entry：`file_size` (uint32) + `is_compressed` (uint8，0=无压缩，1=压缩；RPFM 新版常用 4 字节解压后长度 + `28 b5 2f fd` Zstandard 流) + `relative_path`（反斜杠 `\` 分隔，UTF-8 + `\0`）
  - 紧接按序拼接各文件原始字节。
- **封面图规范**：与 `.pack` 同名 `.png`，建议 `512×512`，体积 `< 1 MB`（满足 Steam 创意工坊限制）。

## 3. 常用 Campaign UI 注入点与结构
- **兵牌栏底部军队按钮栏**（如 `buyLevel`）：
  `hud_campaign -> hud_center_docker -> hud_center -> small_bar -> button_subpanel_parent -> button_subpanel -> button_group_army`
  - 常用模板：`ui/templates/square_medium_button.twui.xml`
  - 推荐创建方式：`core:get_or_create_component(id, template, parent)`
  - **兵牌卡单位定位与多选**：`ComponentLClickUp` 的 `context.component` 经 `UIComponent` 包装后可沿 `:Parent()` 向上回溯到 `LandUnit N` / `AgentUnit N` 卡片根节点（点击可能落在卡内子组件上）；`card:GetContextObjectId("CcoCampaignUnit")` 返回该单位 CQI，再在 `military_force:unit_list()` 中按 `unit:command_queue_index()` 匹配拿到 unit 接口。卡片 CCO 可直接读 `Name` / `UpkeepCost` / `IsCharacter`。
  - **兵牌多选状态**：遍历 `units_panel -> main_units_panel -> units` 容器时用 `container:ChildCount()` + `container:Find(i)` 动态取子组件（不要写死兵牌数量上限，其他 Mod 可能扩充）；**`UIComponent` 在 lua 中没有 `IsSelected` 方法**，选中状态用 `uic:CurrentState()` 是否包含 `selected` 判断（实证：选中为 `selected`，未选中为 `active`）。Shift 范围多选的选中状态更新晚于 `ComponentLClickUp`，点击后读取需延迟（如 `real_callback(..., 50)`）。
  - **角色卡取角色 CQI**：`CcoCampaignUnit` 的 `CharacterContext` 属性返回角色 CCO（原版单位卡 DevKill 按钮即用它），`character_ctx:Call("CQI")` 得到角色 CQI；CCO 调用建议用 `pcall` 包裹。
- **招募面板顶栏右侧共享工具栏**（`dont_recruit_it` 与 `army_templates` 共用，零覆写 `units_panel.twui.xml`）：
  `units_panel -> (main_units_panel) -> recruitment_docker -> recruitment_options -> title_docker -> wh3_recruit_side_bar`
  - **挂载与停靠**：直接挂在 `title_docker` 下（无 `LayoutEngine`、原生父子 0ms 同显隐），采用纯透明无边框横向容器，原生 `SetDockingPoint(3)`（Top Right）+ `SetDockOffset(-72, 8)`（高 `40px`，宽度按可见按钮数 `8 + n*30 + (n-1)*8 + 8` 自适应，从右向左延伸，天然避开原版右上角 `?`/`×` 与 Full View 右侧垂直滚动条）。
  - **常规与精英招募卡片容器**：
    - 本地/全局招募：`recruitment_options -> recruitment_listbox` 下的 `recruitment_item`
    - 精英部队（RoR）：`recruitment_options -> mercenary_display`；WH3 9.0 实证 `title_docker/title_plaque/tx_recruitment_options` 的 `CurrentState()` 为 `"Available Mercenaries"`，需结合 `GetStateText()` 与官方本地化键 `ui_text_replacements_localised_text_regiments_of_renown_header`（中文 `"精英部队"` / 英文 `"Regiments of Renown"`）精确判定
  - **单位 Key 与本地化名称提取**：`card:GetContextObjectId("CcoMainUnitRecord")` → `cco("CcoMainUnitRecord", id):Call("Key")` / `:Call("Name")`，建议对 `ctx_id → unit_key` 做本地静态缓存，避免每次打开重复跨 C++ 边界查询。
  - **招募面板打开事件**：`PanelOpenedCampaign` 除 `units_panel` 外，还需同时监听 `units_recruitment`（常规招募）与 `mercenary_recruitment`（精英/雇佣招募）；注入固定大小按钮后需立刻 `SetCanResizeWidth/Height(false)`，避免宽屏 UI Mod 拉伸按钮。
  - **隐藏/展开卡片后的局部重排与滚动条刷新**：
    - 仅对实际发生卡片显隐变动的 `list_box` 调 `SetCanResizeWidth(true)` + `Layout()` 并复位越界滚动，再调对应 `listview:Layout()`（**禁止对 `list_box` 手动 `Resize()`**，会连带按比例压窄子卡片；**禁止对 `hslider` / `list_clip` / `frame` 调 `:Layout()`**；也不要做整板 `recruitment_options:Layout()` 以免打开卡顿）。
    - 当隐藏卡片重新 `SetVisible(true)` 展开时，因 `listview` 自身宽高未变，单调 `listview:Layout()` 不会触发 C++ 重算 `hslider` 最大滚动上限；需对 `listview` 做一次 1px 抖动 `Resize(w - 1, h)` → `Resize(w, h)` + `Layout()`（并在下一帧 `real_callback(..., 10)` 补一次），强制同步滚动条上限。

## 4. Lua / UI / MCT 通用惯用法
- **多语言检测**：
  ```lua
  local lang = common.get_context_value("LocLanguage")
  local is_zh = (lang == "CN" or lang == "ZH" or lang == "ZH_CN")
  ```
- **MCT（`groovy_mct`）接入**：
  - 配置文件放 `script/mct/settings/<mod_key>_mct.lua`，调用 `get_mct():register_mod("<mod_key>")`
  - 主脚本读取：`core:get_static_object("mod_configuration_tool"):get_mod_by_key("<mod_key>")`，并监听 `MctFinalized` 事件实时刷新 UI
- **跨存档持久化**：
  - 直接用 Lua `io.open("<filename>.txt", "r"/"w")` 读写游戏根目录纯文本文件，零存档触碰、禁用 Mod 不坏档；读取时注意剥离 UTF-8 BOM（`\239\187\191`）。
- **单位加经验**：
  - 单个单位：`cm:add_experience_to_unit(unit_interface, ranks)`，第二参数为等级数（原版 `wh2_dlc16_flesh_lab.lua`、`wh3_dlc29_*` 等多个 DLC 脚本在用）。
  - 整队：`cm:add_experience_to_units_commanded_by_character(char_lookup_str, ranks)`。
  - 角色：`cm:add_agent_experience(char_lookup_str, xp)`，升级一级所需 xp 为 `cm.character_xp_per_level[rank+1] - cm.character_xp_per_level[rank]`。
  - 单兵维保费用可从兵牌卡 CCO 的 `UpkeepCost` 读取，与 `military_force:upkeep()` 的整队口径分开计价。
- **`twui.xml` v142 规范**：
  - 颜色格式为 `#RRGGBBAA`（Alpha 在末尾）
  - `uniqueguid` 标准格式为 `8-4-4-16`（如 `9F1A2B3C-4D5E-4678-9ABC112233445501`）
  - 省略 `imagepath` 的 `<component_image>` 渲染为纯白矩形，可配合 `colour` 做任意半透明纯色遮罩。

## 5. 常见避坑清单
1. **避免无必要的存档回调**：跨存档功能不要注册 `cm:add_loading_game_callback` 或向 `cm:load_named_value` 传 `{}` 表默认值，易在旧存档加载期触发崩溃。
2. **不覆写原版核心 `.twui.xml`**：优先 Lua 动态注入组件与自定义轻量模板，保证与 `Better Recruitment UI` 等大型 UI Mod 兼容。
3. **C++ 状态异步回读**：如连续点击给领主加经验，立即读 `character:rank()` 可能拿到旧值，需按 `cqi` 做向上单调的本地缓存并用 `cm:callback(..., 0.5)` 延迟刷新 UI。
4. **`require` 子模块环境隔离**：WH3 仅向 `script/campaign/mod/*.lua` 入口沙盒注入 `core / cm / cco / find_uicomponent / UIComponent` 等全局对象，通过 `require()` 加载的子模块拿不到这些全局，须由入口在 `first_tick` 显式通过 `set_env(env)` 传入。
5. **严禁使用 `str:find(..., 1, true)`**：部分大型整合包/前置库会覆写或污染 `string.find` 导致调用时静默卡死并锁死 UI 事件分发；字符串包含判断统一使用 `str:match(...) ~= nil` 或 `str:sub(...)`。
6. **`real_callback(fn, 0)` 在 WH3 中可能同步执行**：如需跳出当前 `ComponentLClickUp` 同步栈再执行 `SimulateLClick()`（避免点击重入），需传大于 0 的毫秒数（如 `real_callback(fn, 10)`）。
7. **弹窗 `PropagatePriority` 必须在子控件创建完成后调用**：否则后创建的按钮/输入框 priority 低于底板会被吞掉点击；同时招募面板顶栏注入按钮推荐挂 `recruitment_options -> title_docker` 并用原生 `SetDockingPoint(3)` + `SetDockOffset(-72, 8)`，天然 0ms 同显隐且同时兼容原版 `?`/`×` 与宽屏 Mod 右侧滚动条。
8. **横向 `Listview` 展开隐藏卡片后 `hslider` 上限不更新**：若 `listview` 自身宽高未变化，单调 `listview:Layout()` 不会触发 C++ `OnResized()` 重算滚动条上限；对 `listview` 做 1px 抖动 `Resize(w - 1, h)` → `Resize(w, h)` + `Layout()`（并在下一帧 `real_callback(..., 10)` 补一次）可强制刷新 `hslider` 完整滚动范围。
9. **避免对非卡片节点滥调 `GetContextObjectId` 与整板 `recruitment_options:Layout()`**：遍历招募栏时需跳过滚动条/标题/图标/按钮分支，对 `ctx_id → unit_key` 做静态缓存，且仅对实际发生显隐变动的 `list_box` 及其 `listview` 做局部 `Layout()`。
10. **嵌入式英雄与独立英雄接口**：嵌入式普通英雄 `has_military_force()` 返回 `false`，须先判 `is_embedded_in_military_force()` 再调 `embedded_in_military_force()`（直接对非嵌入式角色调用会触发 C++ `0xc0000409` 硬崩）；独立英雄底部按钮栏位于 `button_subpanel -> button_group_agent`。
11. **官方启动器创意工坊“更新”按钮前提**：`data/` 下须同时存在 `<mod>.pack` 与同名 `<mod>.png` 封面图，且 Steam 账号已订阅对应创意工坊条目；本地测试注意不要同时勾选本地版与工坊版。
12. **兵牌选中态与脚本缓存**：`UIComponent` 在 Lua 中无 `IsSelected` 方法，须用 `CurrentState():match("selected") ~= nil` 判断；WH3 脚本层无按钮右键事件；启用 `faster_loading_script_cache` 时更新 `.pack` 后需清理游戏根目录 `loadfast_cache_*.bin` 防止加载旧字节码。
10. **`out()` 调试输出不一定落盘**：未启用脚本日志的环境下，`lua_mod_log.txt` 只记录 Mod 加载与报错，`out()` 不会写入任何文件；关键分支日志可以先用 `out()` 留痕，但不要假定能查到，排查以游戏内行为验证为准（或安装脚本日志 Mod / 启用对应启动参数）。
11. **WH3 脚本层没有按钮右键事件**：UI 事件表只有 `ComponentLClickUp`、`ComponentMouseOn/Off`、`ComponentLinkClicked`、`ShortcutPressed` 等，不存在 `ComponentRClickUp`；需要区分不同操作时不要依赖右键，改用组件 id、选中状态或显式按钮。
12. **更新 Mod 后仍运行旧脚本**：排查顺序——(1) 确认游戏加载的 pack 路径，`workshop/content/1142710/<id>/` 与 `data/` 下的同名 `*.pack` 可能同时存在并冲突，隔离旧包；(2) 删除游戏根目录 `loadfast_cache_*.bin`（`faster_loading_script_cache` 类 Mod 的脚本缓存），否则更新 pack 后可能继续执行旧版脚本；(3) 可在脚本里写版本标记文件（如 `io.open("xxx_debug.txt","w")`）确认实际运行版本。
13. **WH3 Lua 沙盒中 `math.huge` 为 `nil`**：切勿引用 `math.huge` / `-math.huge`（会报 `attempt to perform arithmetic on field 'huge' (a nil value)`）；判断有限实数统一用 `n - n == 0`（对 `NaN`、`+Inf`、`-Inf` 均为 `false`）。
14. **WH3 事件回调 `context` 是 `userdata` 而非 `table`**：条件过滤中禁止写 `type(context) == "table"`，应判 `context ~= nil` 并用 `pcall` 读取字段。
15. **WH3 的 `cco` 是可调用对象而非 `"function"`**：禁止用 `type(cco) == "function"` 判断可用性，应直接判 `cco ~= nil` 并用 `pcall(function() return cco(...) end)` 调用。
16. **角色 2D 竖版头像卡片 CCO**：`cco("CcoCampaignCharacter", tostring(char_cqi)):Call("ImageCardPath")`（实证自 `ui3.pack` 的 `character_details_panel.twui.xml`）。
