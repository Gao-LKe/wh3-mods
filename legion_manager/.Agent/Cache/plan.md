# 军团管理（Legion Manager）开发规划（定稿）

> 目标：为《全面战争：战锤3》打造“军团管理”战役 Mod（产物 `!legion_manager.pack`），所有编组与指令均由玩家通过右下角轮盘触发的军团管理 UI 闭环下发。

## 1. 定稿需求边界
- **全 UI 闭环交互**：
  - 右下角回合结束轮盘挂载 **1 个触发按钮**，点击开关军团管理悬浮面板。
  - 面板采用**上下分区**：
    - **上区：军团列表**（每行展示军团名、主帅、队数/总兵力/总维护费、当前状态；点击 `▶/▼` 下拉展开所属成员军队，右侧为 `[指令 ▾]`、`[改名]`、`[删除]`）。
    - **下区：散列军队**（未编入任何军团的单独军队；任何活跃野战军队要么在军团内、要么在散列区，不重不漏；右侧为 `[指令 ▾]`、`[加入军团 ▾]`、`[定位]`）。
  - 所有指令与目标选择（行省 / 可见敌军或敌城）均通过浮层下拉菜单与选择子窗在 UI 内完成。
- **军团编组模型**：1 名主帅 + N 名成员（跨军团互斥）；军队消灭/解散直接移除（主帅所在军队被灭则顺延下一成员，空团置空）；领主重伤/换将保留军队编组并实时显示新领主名。
- **MVP 三大指令（扎营暂缓至二期）**：
  1. **跟随（单队持续态）**：军团内非主帅成员设为 `follow` 后，玩家每回合开始判定自身处于跟随状态并向主帅移动（下发当下有行动力也立即走一次），直至改下其他指令或取消。
  2. **驻守（军团持续态）**：守卫选定我方行省（含下属全部城池/地区）；玩家回合开始及下发瞬间扫描省内可见已开战敌军 → 发现敌军执行 `rally_then_attack`（**先全部跟随主帅集结，再一起进攻**）；无敌军原地/省内待命。
  3. **攻击（军团 / 单队）**：在 UI 选择可见已开战敌军或敌城 → 军团走 `rally_then_attack`（先全部跟随主帅集结，再一起进攻），单队直接进攻；目标消灭或占领后自动清除。
- **极简监听架构**：
  - **常驻战役事件监听仅 1 个**：玩家回合开始（`FactionTurnStart` 且 `is_human()`），集中更新玩家全势力活跃军队状态（清理消灭/解散、顺延主帅、换将刷新）并执行持续指令（跟随、驻守扫敌）。
  - **UI 监听仅 1 个聚合监听**：`ComponentLClickUp`（按前缀 `legion_mg_` 过滤，打开面板时顺手做一次轻量校验）。
  - **引擎钩子**：`SavingGame` / `LoadingGame`（存读档 JSON 序列化）。
  - **队列执行期临时保护**：仅指令串行队列运行的数秒内临时挂遇战/抉择熔断与停步监控，跑完即卸载。

## 2. 存储设计（内存哈希表 + JSON 落盘 + Single Writer）
- **运行时主存**：`state.lua` 内标准 Lua 哈希表 `store` + 内存反向索引 `mf_to_legion[mf_cqi]`（绝不存 C++ interface 句柄）。
- **持久化**：轻量纯 Lua `json.lua` 编解码，以标准 JSON 字符串存入 `cm:save_named_value("legion_manager_json", json_str, context)`（随当前存档绑定、S/L 一致、禁用 Mod 零坏档，`load_named_value` 默认值 `""`）。
- **持久化 Schema**：
```lua
store = {
  version = 1,
  faction_key = "",
  next_legion_id = 1,
  legion_order = { 1, 2 },
  legions = {
    [1] = {
      id = 1,
      name = "瑞克领第一军团",
      leader_mf_cqi = 1042,
      members = { 1042, 1088 },
      directive = {
        mode = "none",          -- "none" | "garrison" | "attack"
        province_key = nil,     -- garrison 目标行省
        target_kind = nil,      -- attack 目标类型: "force" | "region"
        target_id = nil,        -- attack 目标: mf_cqi 或 region_key
      },
    },
  },
  -- 单队指令表（覆盖军团指令；未入团散列军队也统一存此）
  force_directives = {
    [1088] = {
      mode = "follow",          -- "none" | "follow" | "attack"
      target_kind = nil,        -- "force" | "region"
      target_id = nil,
    },
  },
}
```
- **不落盘派生数据**（每次实时从引擎读）：领主名、兵牌数、总人数、维护费、行动力%、所在行省、`mf_to_legion`。
- **Single Writer**：所有写操作统一走 `state.lua` Mutation API，同步维护 `mf_to_legion` 并通知 UI 刷新。

## 3. 阶段一 UI 视觉升级（2026-12-14，当前执行）

> 目标：把首版“纯文本表格”面板升级为原版战锤质感的双行图标卡片，并补齐领主真实 2D 头像。

### 3.1 已核实事实
- 2D 头像表达式为 CCO 上下文函数 `PortraitPath`：
  - 实证：`ui3.pack` → `ui\campaign ui\augment_panel.twui.xml` 中
    `callback_id="ContextImageSetter" context_object_id="CcoCampaignCharacter" context_function_id="PortraitPath"`。
  - Lua 侧沿用现有 CCO 用法：`cco("CcoCampaignCharacter", tostring(char_cqi)):Call("PortraitPath")`。
  - `radar_things.twui.xml` 在全部 `*.pack` 索引中不存在，不作为依据。
- 原版图标均在 `ui2.pack` 的 `ui/skins/default/`：`icon_army`、`icon_forces`、`icon_income`、`icon_movespeed`、`icon_provinces`、`icon_reputation_star_gold`。
- 兵牌上限：UI 文案固定展示 `/20`（原版上限）；数据侧 `unit_capacity` 优先读引擎，读不到回退 20。

### 3.2 设计决策
- 布局：上区军团卡 56px；成员子行缩进 22px；下区散列军队卡 60px；面板宽 860px。
- 文字全部拆成独立 `label` 子控件，图标用 `icon.twui.xml` 子控件绝对定位；行底板只负责背景与点击，不再拼接 `|` 文本。
- 头像：48×48 `portrait_frame` 金框 + 44×44 `icon` 头像，主帅叠 18×18 金星。
- 模板：row/subrow/button 统一双层 `imagemetrics`（外框 1px + 内底），新增 `icon`、`portrait_frame`、`badge_label`、`value_label`。
- 点击穿透：行底板 priority 121，子图标/标签 122 且 XML `interactive="false"`，右侧按钮 123。

### 3.3 风险
| 风险 | 影响 | 缓解 |
|---|---|---|
| 标签绝对定位在行外，长名字可能压住状态/按钮 | 视觉重叠 | 名称/行省/状态设固定列宽并截断文本长度；按钮区预留 270px |
| `PortraitPath` 对部分角色返回空 | 头像空白 | 空路径回退 `icon_army.png` |
| 双层内底图片 resize 后不跟随 | 边框错位 | 内外层均设 `canresizewidth/height="true"`，内层 `offset="1.00,1.00"` |
| 新子控件过多 | 首帧卡顿 | 按行槽位复用控件池，只创建当前页可见行 |

## 4. 模块结构
```
legion_manager/
├── src/
│   ├── script/campaign/mod/legion_manager.lua   # 入口：env 注入、玩家回合开始监听、存档桥接
│   ├── script/legion_manager/
│   │   ├── json.lua                             # 轻量无依赖纯 Lua JSON 编解码
│   │   ├── state.lua                            # 1. 军团逻辑管理、reconcile 与 JSON 持久化
│   │   ├── orders.lua                           # 3. 跟随/驻守/攻击 + rally_then_attack 串行队列
│   │   └── ui.lua                               # 2. 右下轮盘入口 + 上下分区折叠面板 + 下拉菜单
│   └── ui/legion_manager/                       # 轻量自定义 twui.xml 与图标（零覆写原版）
├── tools/build_pack.ps1
├── dist/!legion_manager.pack
└── .Agent/
```
