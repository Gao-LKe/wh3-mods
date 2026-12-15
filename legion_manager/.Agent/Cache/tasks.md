# 军团管理 可达性判定与扇形合击任务清单

### Task 1: 可达性判定 + 靠近/扇形合击双路由
- [x] `can_reach_target` 接入 `model:character_can_reach_character/settlement`
- [x] 不可达：主帅 `move_to` 靠近 + 副队自动跟随，本回合结束
- [x] 可达：仅副队 R=3 扇形铺桩、副队按顺序扇形铺开完主帅最后合击（不要求全部进入支援圈）；攻击 blocked 回退靠近
- [x] 更新 mock 可达性与测试（`test_orders` 277 项全绿）
- [x] 三套回归、打包部署、文档同步
