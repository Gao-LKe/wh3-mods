# 军队模板（Army Templates）架构设计与技术方案

## 1. 目标与边界
- **Mod 名称**：军队模板（`!army_templates.pack` / `!army_templates.png`）
- **核心能力**：保存当前己方野战军队的普通兵种组成（自动排除领主与所有嵌入英雄），在常规招募时选择同种族模板，按差额一键补齐招募。
- **兼容性原则**：零覆写原版 `.twui.xml`、零存档触碰（跨存档纯文本存储），兼容原版、Better Recruitment UI、Full View 及兵种/编队上限扩展 Mod。

## 2. 模块划分与环境注入
WH3 引擎仅向 `script/campaign/mod/*.lua` 注入战役沙盒全局对象，入口在 `first_tick` 通过 `set_env(env)` 显式向各子模块注入 `cm / core / cco / common / effect / find_uicomponent / UIComponent / out`：
- `script/campaign/mod/army_templates.lua`：入口、多路径模块加载、`0.25s` 工具栏刷新调度，以及 4 个完全独立的 `ComponentLClickUp` 监听器（关闭 / 删除 / 招募 / 弹窗动作，彼此隔离绝不互相阻断）。
- `script/army_templates/store.lua`：跨存档纯文本 `army_templates.txt`（TAB 分隔、按 `culture` 分组过滤、同种族同名直接覆盖、UTF-8 BOM 剥离）。
- `script/army_templates/army_reader.lua`：读取当前己方野战军队（支持 CQI 读取与 UI 回退读取），纯读 `mf:unit_list()` 并三重排除领主与英雄（`unit_class == "com"`、`unit_category`、`CcoCampaignUnit.CharacterContext`）。
- `script/army_templates/recruiter.lua`：不可招募前置拦截（敌方领土/行军姿态等）、按 `模板 - mf:unit_list()` 计算差额、`real_callback(..., 10)` 启动 + `100ms` 步进异步模拟点击兵牌（本地优先、全局兜底、国库扣费增量校验、余额不足跳过贵的继续招便宜的）。
- `script/army_templates/ui.lua`：顶栏右侧共享工具栏、保存模板弹窗（原生 `TextInput` 中文输入框）与模板选择弹窗（原生 `Listview + VSlider` 垂直滚动条）。

## 3. UI 结构与共享工具栏
- **共享无边框横向工具栏（`wh3_recruit_side_bar`）**：
  - 固定挂在 `recruitment_options -> title_docker` 下，原生 `SetDockingPoint(3)`（Top Right）+ `SetDockOffset(-72, 8)`，高 `40px`，纯透明无边框，随招募栏原生 0ms 同显隐；
  - 与 `dont_recruit_it` 共用同一容器，按 `dont_recruit_manage_btn → at_btn_save_template → at_btn_open_templates` 从右向左自适应延伸；
  - 仅在常规招募（`recruitment_listbox` 可见且非精英/盟友招募）时显示本 Mod 的两个按钮；
  - 对应弹窗已打开时再次点击原按钮直接关闭（Toggle 体验）。
- **自定义轻量化模板（`src/ui/campaign ui/`，v142 + 8-4-4-16 GUID）**：
  - `army_templates_panel.twui.xml`（弹窗底板 `default` / 列表行 `row` / 透明工具栏 `sidebar`）
  - `army_templates_label.twui.xml`（文本标签）
  - `army_templates_input.twui.xml`（原生 `TextInput` 输入框）
  - `army_templates_listview.twui.xml`（垂直滚动条列表容器）

## 4. 构建工具链
- `tools/build_pack.ps1`：纯 PowerShell PFH5 打包脚本，输出 `dist/!army_templates.pack`。
- `tools/gen_cover.ps1`：纯 PowerShell 封面生成脚本，输出 `dist/!army_templates.png`（`512×512`）。

## 5. 关键踩坑记录
- **严禁使用 `str:find(..., 1, true)`**：部分大型 Mod 整合包会污染 `string.find`，调用后静默中断并锁死当次 `ComponentLClickUp` 分发；全模块统一改为 `str:match(...) ~= nil` 或 `str:sub(...)`。
- **`real_callback(fn, 0)` 同步重入陷阱**：传 `0` 毫秒在 WH3 中会同步立即执行，在点击回调栈内重入 `SimulateLClick()` 会锁死点击；统一改传 `10` 毫秒异步跳出当前栈。
- **弹窗 `PropagatePriority` 顺序**：必须在创建完所有子控件后再对底板 `PropagatePriority(150)`、再对按钮与输入框 `PropagatePriority(160)`，且静态标签设 `interactive="false"`。
