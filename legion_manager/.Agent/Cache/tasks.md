# Tasks: 军团管理 UI 暗金视觉改版（2026-12-17）

- [x] **T13**: 重绘暗金背景/托盘/线性图标贴图并更新全套 TWUI v142 模板（`tools/gen_assets.py`、`tools/gen_twui.py`、`src/ui/skins/default/*.png`、`src/ui/legion_manager/*.twui.xml`）
  - 保留 `legion_manager_wheel.png` 与封面图原风格；生成面板/顶栏/底栏/军团父条/主帅卡片/299×119 暗凹兵牌空槽托盘/渐隐线/胶囊贴图与全套纤细暗金线性图标
  - 全套 `twui.xml` 模板（含新增 `footer`/`subrow_commander`/`header_icon_btn`/`close_icon_btn`/`portrait_frame_gold`/`pill_stance`/`pill_cmd`/`muted_label`）均由 `gen_twui.py` 统一生成且 UUID 全部唯一
- [x] **T14**: 重构 `src/script/legion_manager/ui.lua` 渲染层并同步更新 `tools/test_ui.lua`
  - 实现通栏顶栏（含总军队数与总维护费）、菱形+计数胶囊+渐隐线分组头、单行左金锚条军团父条、树形从属线、四列对齐军队卡片（身份/8px 细条右置数值/暗凹空槽真兵牌/垂直三按钮）、暗底底栏
  - 严格保证点击军队卡片空白处不触发跳转；兵牌不加星星符号；全量 `test_ui.lua` 通过
- [x] **T15**: 四套单测全量回归、禁用 API 检查、`build_pack.ps1` 重新打包部署 `data/` 并同步更新 `.Agent/` 文档
