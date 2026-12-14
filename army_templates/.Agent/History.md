# 军队模板（Army Templates）开发历史

## 2026-12-11
- 完成需求确认与参考 Mod `3814465106`（`druw_adjustable_army_cap.pack`）顶栏按钮注入研读。
- 建立项目结构并输出分阶段实施计划 `.Agent/Cache/plan.md` 与任务清单 `.Agent/Cache/tasks.md`。
- 完成全链路实测与封版发布：按钮挂载 `recruitment_options -> title_docker` 精准贴紧筛选栏左侧（0ms 同帧显隐、零闪烁）、原生中文输入框与同名覆盖、垂直滚动条模板列表、四类独立点击监听、纯 `mf:unit_list()` 差额计算与本地优先/全局兜底异步一键招募（规避 `str:find` 污染与 `real_callback(0)` 同步重入）、完整中英双语、以及 `512×512` 金框双语封面 `!army_templates.png`。

## 2026-12-12
- 升级为与 `dont_recruit_it` 共用的招募面板顶栏右侧无边框横向工具栏 `wh3_recruit_side_bar`（挂载 `recruitment_options -> title_docker`，原生 `SetDockingPoint(3)` + `SetDockOffset(-72, 8)`，移除全部坐标探测与关闭按钮猜测补丁，原生 0ms 同显隐，同时兼容原版、Better Recruitment UI 与 Full View）。
- 新增保存/列表弹窗按钮的 Toggle 开关：对应弹窗已打开时再次点击原按钮直接关闭。
