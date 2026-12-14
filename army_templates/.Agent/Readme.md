# 军队模板（Army Templates）

《全面战争：战锤3》纯 UI + Lua 脚本 Mod（`!army_templates.pack`），支持在招募面板顶栏一键保存当前军队编队（自动排除领主与英雄），并在招募时选择模板一键补齐招募。

## 核心设计
- **UI 入口**：挂在 `recruitment_options -> title_docker` 下的共享无边框横向工具栏 `wh3_recruit_side_bar`（原生 `SetDockingPoint(3)` 右上角停靠，偏移 `(-72, 8)`，与 `dont_recruit_it` 共用并按 `眼睛 → 保存模板 → 军队模板` 向左延伸；已打开弹窗时再点对应按钮可直接关闭）。
- **持久化**：游戏根目录纯文本 `army_templates.txt`，跨存档生效、按种族（`culture`）自动分组过滤、同种族同名直接覆盖、零存档污染。
- **一键招募**：直接读 `mf:unit_list()` 计算已有普通兵种与模板差额，按保存顺序通过“本地优先、全局兜底”异步 UI 点击下单（`real_callback(..., 10)` 启动、`100ms` 步进 + 国库扣费校验），天然遵守资金、建筑、槽位与军队人数上限。

## Experience
- 招募面板顶栏入口与 `dont_recruit_it` 共用 `title_docker -> wh3_recruit_side_bar`，顺序固定为 `眼睛 → 保存模板 → 军队模板`，切到精英/盟友招募时自动隐藏本 Mod 两个按钮。
- 跨 Mod 通用的 WH3 UI/Lua/CCO/弹窗优先级避坑见主目录 `../.Agent/Memory/WH3_Dev_Guide.md`。

## Advice
- 按钮与弹窗不得覆写原版 `units_panel.twui.xml`，保证与宽屏招募 UI、30 队上限等 Mod 兼容。
- 不可招募状态（敌方领土、行军姿态、围城等）必须前置拦截并给出明确提示，避免卡死或误点。

## TODO
- [x] 完成 MVP 切片开发并进游戏实测验证
- [x] 制作 `512×512` 封面图 `!army_templates.png` 并关闭调试日志打发布版
