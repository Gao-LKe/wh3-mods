"""从游戏原生数据生成细分兵种分组表。

数据源（全部读取本机游戏文件，不依赖网络）：
- db.pack : db/ui_unit_groupings_tables/data__  （593 行：col1 基础分类, col2 唯一 key, col3 parent_group）
- local_en.pack / local_cn.pack : ui_unit_groupings_onscreen_<key> 本地化名称

当前分组方案：
- 步兵（parent_group=infantry）按兵器长度/类型分 4 组：
  inf_long 长兵器 / inf_medium 中等兵器 / inf_short 短兵器 / other 其他（含原步兵特殊兵器）
- 其余四类各 1 组：shooter 射手 / cavalry 骑兵与战车 / missile_cavalry 骑射与远程战车 / artillery 炮兵与战争机器
输出：
- 更新 src/script/campaign/mod/warband_std.lua 中 `-- BEGIN NATIVE GROUPS` 与 `-- END NATIVE GROUPS` 之间的 Lua 表
- 工作空间 .Agent/Cache/native_unit_groupings.tsv 供查看全部五类原生分组
"""
from __future__ import annotations

import os
import re
import struct
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
from gen_assets import PackReader, GAME_DATA  # noqa: E402

LUA_PATH = Path(ROOT) / "src" / "script" / "campaign" / "mod" / "warband_std.lua"
TSV_PATH = Path(HERE).resolve().parents[1] / ".Agent" / "Cache" / "native_unit_groupings.tsv"

PARENT_GROUPS = {
    "infantry": None,  # 由下方兵器分组决定
    "missile_infantry": None,  # 普通射手 / 混合武器独立成组
    "cavalry_chariots": None,  # 骑兵 / 战车
    "missile_cavalry_chariots": None,  # 骑射 / 远程战车
    "artillery_war_machines": None,  # 炮兵 / 战争机器 / 战车（魔法战车等）
    "flying_war_machine": "war_machine",
}

INF_LONG = {
    "infantry_spear", "infantry_spear_halberd",
    "wh2_main_lzd_infantry_halberd", "wh2_main_skv_infantry_halberd",
    "vmp_infantry_scythe", "wh2_dlc14_skv_infantry_guandao", "wh3_cp1_inf_guandao",
    "wh_dlc05_wef_glaive_infantry",
}
INF_SHORT = {
    "wh2_main_def_infantry_dual_daggers", "wh3_dlc29_vmp_spirit_host",
    "wh3_dlc26_inf_dual_kataras", "infantry_dual_sword_goblin",
    "wh3_dlc29_vmp_lahmian_handmaidens_shadow", "wh_dlc06_grn_nasty_skulker",
    "wh2_dlc11_cst_syreens", "wh3_main_sla_daemonettes",
    "wh3_dlc26_kho_infantry_skullreapers",
}
MISSILE_HYBRID = {
    "chd_blunderbuss_great_weapons", "chd_fireglaive",
    "wh2_dlc15_hef_close_quarters_missile_infantry", "wh2_dlc15_hef_mistwalkers_hybrid",
    "wh3_main_ksl_bow_axe_infantry", "wh3_main_ksl_bow_dual_swords_infantry",
    "wh3_main_ksl_bow_glaive_infantry", "wh3_main_ksl_streltsi",
}
CHARIOT_KEYS = {
    "chariot", "monstrous_chariot", "wh3_dlc27_hef_skycutter_ror",
    "wh3_main_sla_exalted_seeker_chariot", "wh3_main_sla_seeker_chariot",
    "magic_chariot", "wh3_dlc24_veh_zhangu_war_drum",
}
MISSILE_CHARIOT_KEYS = {
    "missile_chariot", "missile_chariot_field_gun", "missile_chariot_mortar",
    "missile_chariot_rifle", "wh3_dlc27_hef_skycutter_bolt", "wh3_dlc27_hef_skycutter_bows",
    "wh3_main_ksl_sled_rifle", "wh3_main_tze_burning_chariot",
}
WAR_MACHINE_KEYS = {
    "chd_iron_daemon", "chd_skullcracker", "emp_marienburg_land_ship", "emp_steam_tank",
    "wh2_dlc15_snotling_pump_wagon", "wh2_dlc15_snotling_pump_wagon_flappa",
    "wh2_dlc15_snotling_pump_wagon_roller", "wh2_main_skv_doomwheel",
    "wh3_dlc29_skv_cauldron_of_a_thousand_poxes", "dwf_gyrocopter", "dwf_thunderbarge",
    "wh3_main_cth_balloon",
}
INF_SPECIAL = {
    "wh2_dlc10_def_whip_infantry", "wh2_main_skv_infantry_censer",
    "wh3_dlc26_kho_infantry_wrathmongers", "wh3_main_ksl_pistol_axe_infantry",
    "wh3_main_ksl_pistol_great_weapon_infantry", "wh3_main_nur_plaguebearers_missile",
    "wh2_dlc17_chameleon_stalkers", "wh2_dlc14_skv_weapon_team_warp_grinder",
    "wh3_main_nur_nurglings", "wh_dlc07_brt_grail_relique", "wh_dlc05_wef_dryad",
}


def read_twdb_strings_table(raw: bytes):
    pos = 4
    glen = struct.unpack_from("<H", raw, pos)[0]
    pos += 2 + glen * 2
    if raw[pos:pos + 4] == bytes.fromhex("fcfdfeff"):
        pos += 4
    _ver, _myst, rows = struct.unpack_from("<iBI", raw, pos)
    pos += 9

    def rs(p):
        n = struct.unpack_from("<H", raw, p)[0]
        p += 2
        return raw[p:p + n].decode("utf-8"), p + n

    out = []
    for _ in range(rows):
        a, pos = rs(pos)
        b, pos = rs(pos)
        c, pos = rs(pos)
        out.append((a, b, c))
    return out


def load_loc_names():
    cn, en = {}, {}
    for pack_name, target in (("local_cn.pack", cn), ("local_en.pack", en)):
        p = PackReader(GAME_DATA / pack_name)
        for name in p.entries:
            if not name.endswith(".loc"):
                continue
            raw = p.read(name)
            txt = raw[14:].decode("utf-16-le", "ignore") if raw[:2] == b"\xff\xfe" else raw.decode("utf-8", "ignore")
            for m in re.finditer(r"ui_unit_groupings_onscreen_([A-Za-z0-9_]+)", txt):
                key = m.group(1)
                pp = m.end()
                if pp >= len(txt):
                    continue
                n = ord(txt[pp])
                val = txt[pp + 1:pp + 1 + n]
                if 0 < n <= 120 and len(val) == n:
                    target.setdefault(key, val)
        p.close()
    return cn, en


def lua_escape(s):
    return str(s).replace("\\", "\\\\").replace('"', '\\"')


def classify(parent, key):
    if parent == "infantry":
        if key in INF_LONG:
            return "inf_long"
        if key in INF_SHORT:
            return "inf_short"
        if key in INF_SPECIAL:
            return "other"
        return "inf_medium"
    if parent == "missile_infantry":
        return "hybrid" if key in MISSILE_HYBRID else "shooter"
    if parent == "cavalry_chariots":
        return "chariot" if key in CHARIOT_KEYS else "cavalry"
    if parent == "missile_cavalry_chariots":
        return "missile_chariot" if key in MISSILE_CHARIOT_KEYS else "missile_cavalry"
    if parent == "artillery_war_machines":
        if key in CHARIOT_KEYS:
            return "chariot"
        if key in WAR_MACHINE_KEYS:
            return "war_machine"
        return "artillery"
    return PARENT_GROUPS.get(parent, "")


def main():
    p = PackReader(GAME_DATA / "db.pack")
    rows = read_twdb_strings_table(p.read("db/ui_unit_groupings_tables/data__"))
    p.close()
    cn, en = load_loc_names()

    entries = []
    for col1, key, parent in rows:
        if parent not in PARENT_GROUPS:
            continue
        cn_name = cn.get(key) or cn.get(col1) or ""
        en_name = en.get(key) or en.get(col1) or ""
        if cn_name.startswith("{{"):
            m = re.search(r"ui_unit_groupings_onscreen_([A-Za-z0-9_]+)", cn_name)
            if m:
                cn_name = cn.get(m.group(1), cn_name)
        entries.append({
            "key": key, "category": col1, "parent": parent,
            "cn": cn_name, "en": en_name, "group": classify(parent, key),
        })

    # col1 别名表：仅当该 col1 在五类内所有行归组一致时启用
    by_cat = {}
    for e in entries:
        by_cat.setdefault(e["category"], set()).add(e["group"])
    cat_groups = {
        cat: next(iter(gs)) for cat, gs in by_cat.items()
        if len(gs) == 1 and next(iter(gs))
    }

    TSV_PATH.parent.mkdir(parents=True, exist_ok=True)
    with TSV_PATH.open("w", encoding="utf-8", newline="") as f:
        f.write("native_key\tcategory\tparent_group\tcn_name\ten_name\tgroup\n")
        for e in sorted(entries, key=lambda x: (x["parent"], x["group"], x["key"])):
            f.write("\t".join([e["key"], e["category"], e["parent"], e["cn"], e["en"], e["group"]]) + "\n")

    lines = [
        "-- BEGIN NATIVE GROUPS (generated by tools/gen_native_groups.py from db/ui_unit_groupings_tables)",
        "local NATIVE_UNIT_GROUPS = {",
    ]
    for e in sorted(entries, key=lambda x: x["key"]):
        name = e["cn"] or e["en"] or e["key"]
        lines.append(
            '    ["%s"] = { group = "%s", parent = "%s", name = "%s" },'
            % (lua_escape(e["key"]), lua_escape(e["group"]), lua_escape(e["parent"]), lua_escape(name))
        )
    lines.append("}")
    lines.append("local NATIVE_CATEGORY_GROUPS = {")
    for cat in sorted(cat_groups):
        lines.append('    ["%s"] = "%s",' % (lua_escape(cat), lua_escape(cat_groups[cat])))
    lines.append("}")
    lines.append("""
local function classify_fine_group(cat_key, cat_name)
    local key = tostring(cat_key or "")
    local rec = NATIVE_UNIT_GROUPS[key]
    if rec and rec.group and rec.group ~= "" then
        return rec.group
    end
    local g = NATIVE_CATEGORY_GROUPS[key]
    if g then
        return g
    end
    -- 未出现在预定义分组表里的类型（含 Mod 新增 key）统一归入「其他」
    return "other"
end
-- END NATIVE GROUPS
""")
    block = "\n".join(lines)

    lua = LUA_PATH.read_text(encoding="utf-8")
    start_marker = "-- BEGIN NATIVE GROUPS"
    end_marker = "-- END NATIVE GROUPS"
    if start_marker in lua and end_marker in lua:
        s = lua.index(start_marker)
        e = lua.index(end_marker) + len(end_marker)
        lua = lua[:s] + block + lua[e:]
    else:
        a = lua.index("-- 细分兵种类型分组")
        b = lua.index("local function build_catalog()")
        lua = lua[:a] + block + "\n" + lua[b:]
    LUA_PATH.write_text(lua, encoding="utf-8", newline="")
    print(f"native grouping rows: {len(entries)}; TSV -> {TSV_PATH}; Lua table updated")


if __name__ == "__main__":
    main()
