# Tasks: buyLevel 单兵升级

## Task 1: 重建 buyLevel 源码工程与构建链 ✅

**Description:** 从现有 `buyLevel/asset/buyLevel.pack` 解出的源码建立 `buyLevel/src/`（script + ui 资源）与 `buyLevel/tools/build_pack.ps1`，产出可加载的 PFH5 包。

**Acceptance criteria:**
- [x] `src/script/campaign/mod/buyLevel.lua`、`src/script/mct/settings/buyLevel_mct.lua`、`src/ui/skins/default/*.png` 与 pack 内文件一致
- [x] `tools/build_pack.ps1` 可执行，输出 `dist/buyLevel.pack`
- [x] 重新打包后的包内文件清单与原包一致（不含 rpfm_reserved 元数据）

**Verification:**
- [x] `powershell -File tools/build_pack.ps1` 成功
- [x] 用 `tools/pack_tool.py list` 对比新旧包条目

**Dependencies:** None

---

## Task 2: 实现兵牌选择与单兵升级 ✅

**Description:** 修改 `buyLevel.lua`：点击兵牌记录目标（CQI/名称/维护费），[兵种升级] 按钮在选中普通兵牌时只升该单位并显示单兵费用 tooltip；未选中、选中角色卡或目标失效时保持整队升级；切换领主/关闭兵牌栏清空选择。

**Acceptance criteria:**
- [x] 点击普通兵牌后按钮 tooltip 显示目标兵种名与单兵费用
- [x] 点击按钮仅该兵牌 +1 级，扣费 = ceil(该单位 UpkeepCost × army 倍率)
- [x] 未选中兵牌 / 选中角色单位卡 / 目标失效时，按钮行为与 tooltip 恢复整队语义
- [x] 切换 character、关闭兵牌栏后选择被清空
- [x] 不改变 [领主升级] 与 MCT 行为

**Verification:**
- [x] 构建脚本成功，pack 内容正确
- [x] 游戏内手动验证通过（用户确认功能正常）
- [x] 加载日志无 Lua 报错

**Dependencies:** Task 1

---

## Task 3: 部署与游戏内验证 ✅

**Description:** 将新包部署到游戏 `data/buyLevel.pack`（用户确认的测试位置），由用户启动游戏验证。

**Acceptance criteria:**
- [x] `dist/buyLevel.pack` 与 `data/buyLevel.pack` md5 一致
- [x] 用户确认游戏内行为符合预期（单兵升级、整队升级、tooltip 切换）

**Verification:**
- [x] md5sum 对比
- [x] 游戏内手动验证（用户执行）
- 备注：创意工坊 3751933623 仍为旧包，发布前需同步

**Dependencies:** Task 2

---

## Task 4: 更新项目文档 ✅

**Description:** 新建 `buyLevel/.Agent/`（Readme、History、Memory、Cache、Reference 与索引），记录工程结构、单兵升级实现要点与 CCO 定位经验；同步根目录 `History.md`。

**Acceptance criteria:**
- [x] `buyLevel/.Agent/Readme.md` 含项目简介、Experience、Advice、TODO
- [x] `buyLevel/.Agent/History.md` 记录本次改动
- [x] `Memory/` 记录 `GetContextObjectId("CcoCampaignUnit")` / `add_experience_to_unit` 用法要点
- [x] 根目录 `.Agent/History.md` 与 `WH3_Dev_Guide.md` 同步更新

**Verification:**
- [x] 按 `code.md` 目录规范检查文件结构

**Dependencies:** Task 2

---

## 交接期未完成任务（加大量 Mod 后回归）

- [ ] 读取 `buyLevel_debug.txt`（新版含 `ok_cco/ok_up/ok_ctx/target`），确认 `read_card_target` 哪一步返回 nil
- [ ] 修复多选/单选退化为整队的问题
- [ ] 移除诊断日志代码并重新构建部署
- [ ] 完整回归：整队、单选、Shift 多选、角色升级、MCT 倍率、点旗帜回整队
- [ ] 同步创意工坊发布包（workshop 3751933623 旧包已隔离为 `buyLevel.pack.disabled_bak`）
