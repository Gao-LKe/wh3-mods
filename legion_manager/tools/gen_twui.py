"""生成军团管理自定义 UI 模板（WH3 twui v142，全量 27 套独立 UUID）。

用法：
    uv run --no-project python tools/gen_twui.py
输出：
    src/ui/legion_manager/*.twui.xml
"""

import os
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.normpath(os.path.join(HERE, "..", "src", "ui", "legion_manager"))


def uid():
    h = uuid.uuid4().hex.upper()
    return "%s-%s-%s-%s" % (h[0:8], h[8:12], h[12:16], h[16:32])


ROOT_TMPL = """\t\t<root this="{root}" id="root" uniqueguid="{root}" tooltipslocalised="true"
\t\t\tcurrentstate="{state}" defaultstate="{state}">
\t\t\t<states>
\t\t\t\t<newstate this="{state}" name="NewState" uniqueguid="{state}"
\t\t\t\t\twidth="1600" height="900" interactive="false"/>
\t\t\t</states>
\t\t</root>"""


def root_block():
    r = uid()
    s = uid()
    return r, s, ROOT_TMPL.format(root=r, state=s)


def component_text(size, colour, align="Left", cat="body_12", offset=None):
    off = ""
    if offset:
        off = '\n\t\t\t\t\ttextxoffset="%s"' % offset
    return (
        '\t\t\t\t\t<component_text\n'
        '\t\t\t\t\t\ttext=""\n'
        '\t\t\t\t\t\ttextvalign="Center"\n'
        '\t\t\t\t\t\ttexthalign="%s"%s\n'
        '\t\t\t\t\t\ttexthbehaviour="Never split"\n'
        '\t\t\t\t\t\tfont_m_size="%d"\n'
        '\t\t\t\t\t\tfont_m_colour="%s"\n'
        '\t\t\t\t\t\tfont_m_leading="3"\n'
        '\t\t\t\t\t\tfontcat_name="%s"/>'
    ) % (align, off, size, colour, cat)


def wrap_layout(root, elem_id, comp, comp_xml, root_xml):
    return (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<%s this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, elem_id, comp, comp_xml, root_xml)


def write(name, content):
    os.makedirs(OUT_DIR, exist_ok=True)
    with open(os.path.join(OUT_DIR, name), "w", encoding="utf-8", newline="\n") as f:
        f.write(content)


# ---------------- 单图静态模板（panel / header / footer / subrow_commander / bar_fill / pill / divider / icon） ----------------

def gen_image_static(filename, elem_id, width, height, imagepath, colour="#FFFFFFFF",
                     interactive=False, margin=None, text_spec=None):
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    margin_attr = (' tile="false" margin="%s"' % margin) if margin else ""
    inter = "true" if interactive else "false"
    text_block = ""
    if text_spec is not None:
        text_block = "\n" + component_text(*text_spec)
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="{path}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{st}" name="active" uniqueguid="{st}" width="{w}" height="{h}" interactive="{inter}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="{w}" height="{h}" colour="{col}" dockpoint="Center" canresizeheight="true" canresizewidth="true"{m}/>\n'
        '\t\t\t\t\t</imagemetrics>{txt}\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(
        elem=elem_id, comp=comp, st=state, ci=ci, path=imagepath,
        w=width, h=height, inter=inter, img=img, col=colour, m=margin_attr, txt=text_block,
    )
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


def gen_double_rect_static(filename, elem_id, width, height, outer_col, inner_col, clipchildren=False):
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img_o = uid()
    img_i = uid()
    clip_attr = ' clipchildren="true"' if clipchildren else ""
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120"{clip} tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{st}" name="active" uniqueguid="{st}" width="{w}" height="{h}" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{io}" uniqueguid="{io}" componentimage="{ci}" width="{w}" height="{h}" colour="{oc}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t\t<image this="{ii}" uniqueguid="{ii}" componentimage="{ci}" width="{iw}" height="{ih}" colour="{ic}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(
        elem=elem_id, comp=comp, clip=clip_attr, st=state, ci=ci, w=width, h=height,
        io=img_o, ii=img_i, iw=width - 2, ih=height - 2, oc=outer_col, ic=inner_col,
    )
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


# ---------------- 有状态双层矩形按钮控件 ----------------

def gen_stateful(filename, elem_id, width, height, states, align="Center", offset="8.00,8.00",
                 font_size=12, fontcat="body_12", border_px=1):
    root, _, root_xml = root_block()
    comp = uid()
    ci = uid()
    parts = []
    first_state = uid()
    inset = border_px * 2
    for idx, (name, outer, inner, tc, disabled) in enumerate(states):
        st = first_state if idx == 0 else uid()
        dis = ' disabled="true"' if disabled else ""
        metrics = ""
        if outer is not None and inner is not None:
            img_o = uid()
            img_i = uid()
            metrics = (
                '\t\t\t\t\t<imagemetrics>\n'
                '\t\t\t\t\t\t<image this="{io}" uniqueguid="{io}" componentimage="{ci}" width="{w}" height="{h}" colour="{outer}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
                '\t\t\t\t\t\t<image this="{ii}" uniqueguid="{ii}" componentimage="{ci}" width="{iw}" height="{ih}" colour="{inner}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
                '\t\t\t\t\t</imagemetrics>\n'
            ).format(io=img_o, ii=img_i, ci=ci, w=width, h=height, iw=width - inset, ih=height - inset,
                     outer=outer, inner=inner)
        parts.append(
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="{w}" height="{h}" interactive="true"{dis}>\n'
            '{metrics}'
            '{text}\n'
            '\t\t\t\t</{name}>'.format(
                name=name, st=st, w=width, h=height, dis=dis, metrics=metrics,
                text=component_text(font_size, tc, align, fontcat, offset),
            )
        )
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{first}" defaultstate="{first}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="Button"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{states}\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(elem=elem_id, comp=comp, first=first_state, ci=ci, states="\n".join(parts))
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


def gen_row():
    """军团折叠父条：使用 9-slice 暗金左锚条贴图（普通态 / 悬停态）。"""
    root, _, root_xml = root_block()
    comp = uid()
    ci_norm = uid()
    ci_hov = uid()
    first_state = uid()
    state_defs = [
        ("active", ci_norm, "#F4E9D0FF", False),
        ("hover", ci_hov, "#FFF4DCFF", False),
        ("down", ci_norm, "#E8DEC8FF", False),
        ("down_off", ci_norm, "#E8DEC8FF", False),
        ("inactive", ci_norm, "#817969FF", True),
        ("selected", ci_hov, "#FFE2A3FF", False),
        ("selected_hover", ci_hov, "#FFF0CAFF", False),
        ("selected_down", ci_hov, "#FFE2A3FF", False),
        ("selected_down_off", ci_hov, "#FFE2A3FF", False),
    ]
    parts = []
    for idx, (name, ci_use, tc, disabled) in enumerate(state_defs):
        st = first_state if idx == 0 else uid()
        img = uid()
        dis = ' disabled="true"' if disabled else ""
        parts.append(
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="960" height="48" interactive="true"{dis}>\n'
            '\t\t\t\t\t<imagemetrics>\n'
            '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="960" height="48" colour="#FFFFFFFF" dockpoint="Center" canresizeheight="true" canresizewidth="true" tile="false" margin="8.00,12.00,8.00,12.00"/>\n'
            '\t\t\t\t\t</imagemetrics>\n'
            '{text}\n'
            '\t\t\t\t</{name}>'.format(
                name=name, st=st, img=img, ci=ci_use, dis=dis,
                text=component_text(13, tc, "Left", "body_12", "10.00,10.00"),
            )
        )
    comp_xml = (
        '\t\t<legion_mg_row this="{comp}" id="legion_mg_row" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{first}" defaultstate="{first}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="Button"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{cn}" uniqueguid="{cn}" imagepath="ui/skins/default/legion_manager_legion_bar.png"/>\n'
        '\t\t\t\t<component_image this="{ch}" uniqueguid="{ch}" imagepath="ui/skins/default/legion_manager_legion_bar_hover.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{states}\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_row>'
    ).format(comp=comp, first=first_state, cn=ci_norm, ch=ci_hov, states="\n".join(parts))
    write("row.twui.xml", wrap_layout(root, "legion_mg_row", comp, comp_xml, root_xml))


def gen_subrow():
    """普通军队/散列卡片：暖黑底 #1B1712 + 2px 暗红外框 #580D0B；悬停提亮至 #221D16 + #8A1D19。"""
    gen_stateful(
        "subrow.twui.xml", "legion_mg_subrow", 944, 126,
        [
            ("active", "#580D0BFF", "#1B1712FF", "#E8DEC8FF", False),
            ("hover", "#8A1D19FF", "#221D16FF", "#F4EBD6FF", False),
            ("down", "#580D0BFF", "#1B1712FF", "#E8DEC8FF", False),
            ("down_off", "#580D0BFF", "#1B1712FF", "#E8DEC8FF", False),
            ("inactive", "#3D0A08FF", "#17130FFF", "#817969FF", True),
            ("selected", "#8A1D19FF", "#221D16FF", "#F4EBD6FF", False),
            ("selected_hover", "#A82822FF", "#282219FF", "#FFF4DCFF", False),
            ("selected_down", "#8A1D19FF", "#221D16FF", "#F4EBD6FF", False),
            ("selected_down_off", "#8A1D19FF", "#221D16FF", "#F4EBD6FF", False),
        ],
        align="Left", offset="8.00,8.00", border_px=2,
    )


def gen_smoke_top():
    """复刻 WH3 原生顶部流动烟雾动画（ui/effects/materials/magic_flame.xml.material + effect_panel_smoke.dds）。"""
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    comp_xml = (
        '\t\t<legion_mg_smoke_top this="{comp}" id="legion_mg_smoke_top" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="ContextVisibilitySetter" context_object_id="CcoStaticObject" context_function_id="IsLoadingScreenActive == false"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{st}" name="default" width="996" height="180" interactive="false" material_name="ui/effects/materials/magic_flame.xml.material" uniqueguid="{st}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="996" height="180" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t\t<material_m_parameter_overrides>\n'
        '\t\t\t\t\t\t<property name="distortion_strength" x="0.200000003" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="flow_speed" x="-0.00999999978" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_distortion" x="0.100000001" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_ro" x="0" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_speed1" x="0.150000006" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_speed2" x="0.100000001" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_strength" x="0" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_tiling" x="2" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="uv_distortion_pan" x="0.100000001" y="0.100000001" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="u_tiling" x="8" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="v_tiling" x="5" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="heat_percent" x="1" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t</material_m_parameter_overrides>\n'
        '\t\t\t\t\t<material_m_texture_overrides>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_effect_colours" filepath="ui\\effects\\textures\\effect_panel_smoke.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_heat_mask" filepath="ui\\effects\\textures\\panel_smoke_heat_DU.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_shape_flow" filepath="ui\\effects\\textures\\magic_flame_flow_UD.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_uv_distortion" filepath="commontextures\\cloud_shadow_02.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_uv_element" filepath="commontextures\\default_noise1.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_general_mask" filepath="commontextures\\default_white.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_sparkle1" filepath="commontextures\\volumetric_noise.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t</material_m_texture_overrides>\n'
        '\t\t\t\t</default>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_smoke_top>'
    ).format(comp=comp, st=state, ci=ci, img=img)
    write("smoke_top.twui.xml", wrap_layout(root, "legion_mg_smoke_top", comp, comp_xml, root_xml))


def gen_button():
    """通用暗金按钮（菜单项、弹窗按钮、分页按钮、停止按钮）。"""
    gen_stateful(
        "button.twui.xml", "legion_mg_button", 160, 30,
        [
            ("active", "#4A3D28FF", "#1E1913FF", "#E8DEC8FF", False),
            ("hover", "#A88749FF", "#2E261BFF", "#FFF4DCFF", False),
            ("down", "#7C653EFF", "#241E15FF", "#E8DEC8FF", False),
            ("down_off", "#4A3D28FF", "#1E1913FF", "#E8DEC8FF", False),
            ("inactive", "#2E271CFF", "#15120EFF", "#6E6350FF", True),
            ("selected", "#C89F52FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_hover", "#D8B36AFF", "#3F3322FF", "#FFF0CAFF", False),
            ("selected_down", "#C89F52FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_down_off", "#C89F52FF", "#342A1CFF", "#FFE2A3FF", False),
        ],
        align="Center", offset="4.00,4.00",
    )


def gen_icon_button():
    """行内幽灵图标按钮：默认透明无框，悬停浮现柔和暗金微框。"""
    gen_stateful(
        "icon_button.twui.xml", "legion_mg_icon_button", 28, 28,
        [
            ("active", None, None, "#C9B182FF", False),
            ("hover", "#786138B8", "#322819C8", "#F4E6C5FF", False),
            ("down", "#78613888", "#241D13C8", "#E8DEC8FF", False),
            ("down_off", None, None, "#C9B182FF", False),
            ("inactive", None, None, "#6E6350FF", True),
            ("selected", "#8C7142B8", "#342919C8", "#FFE2A3FF", False),
            ("selected_hover", "#B39256D0", "#3F321FD8", "#FFF0CAFF", False),
            ("selected_down", "#8C7142B8", "#342919C8", "#FFE2A3FF", False),
            ("selected_down_off", "#8C7142B8", "#342919C8", "#FFE2A3FF", False),
        ],
        align="Center", offset="2.00,2.00",
    )


def gen_header_icon_btn():
    """顶栏暗金微框方形图标按钮（新建、刷新）。"""
    gen_stateful(
        "header_icon_btn.twui.xml", "legion_mg_header_icon_btn", 30, 30,
        [
            ("active", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("hover", "#B39256FF", "#342A1CFF", "#F4E6C5FF", False),
            ("down", "#7A633BFF", "#241D14FF", "#E8DEC8FF", False),
            ("down_off", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("inactive", "#2E271CFF", "#15120EFF", "#6E6350FF", True),
            ("selected", "#B39256FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_hover", "#CFA862FF", "#3E3220FF", "#FFF0CAFF", False),
            ("selected_down", "#B39256FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_down_off", "#B39256FF", "#342A1CFF", "#FFE2A3FF", False),
        ],
        align="Center", offset="2.00,2.00",
    )


def gen_close_icon_btn():
    """顶栏关闭按钮：常态同暗金微框，悬停暗红警示。"""
    gen_stateful(
        "close_icon_btn.twui.xml", "legion_mg_close_icon_btn", 30, 30,
        [
            ("active", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("hover", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
            ("down", "#8F3D36FF", "#351614FF", "#F8C4BEFF", False),
            ("down_off", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("inactive", "#2E271CFF", "#15120EFF", "#6E6350FF", True),
            ("selected", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
            ("selected_hover", "#CE6258FF", "#582420FF", "#FFDAD6FF", False),
            ("selected_down", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
            ("selected_down_off", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
        ],
        align="Center", offset="2.00,2.00", font_size=14, fontcat="body_14",
    )


# ---------------- 输入框 ----------------

def gen_input():
    root = uid()
    root_state = uid()
    comp = uid()
    active_state = uid()
    ci = uid()
    img_outer = uid()
    img_inner = uid()
    hl_comp = uid()
    hl_state = uid()
    hl_ci = uid()
    hl_img = uid()
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="{root}">\n'
        '\t\t\t<legion_mg_input this="{comp}">\n'
        '\t\t\t\t<highlight this="{hl_comp}"/>\n'
        '\t\t\t</legion_mg_input>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '\t\t<root this="{root}" id="root" tooltipslocalised="true" uniqueguid="{root}" currentstate="{root_state}" defaultstate="{root_state}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{root_state}" name="default" width="1600" height="900" uniqueguid="{root_state}"/>\n'
        '\t\t\t</states>\n'
        '\t\t</root>\n'
        '\t\t<legion_mg_input this="{comp}" id="legion_mg_input" priority="155" tooltipslocalised="true" uniqueguid="{comp}" currentstate="{active_state}" defaultstate="{active_state}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="TextInput"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{active_state}" name="active" width="380" height="32" interactive="true" uniqueguid="{active_state}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img_outer}" uniqueguid="{img_outer}" componentimage="{ci}" width="380" height="32" colour="#7C653EFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t\t<image this="{img_inner}" uniqueguid="{img_inner}" componentimage="{ci}" width="378" height="30" colour="#0F0D0AFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t\t<component_text text="" textvalign="Center" texthalign="Left" textxoffset="8.00,8.00" texthbehaviour="Never split" font_m_size="12" font_m_colour="#F4EBD6FF" font_m_leading="3" fontcat_name="body_12"/>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_input>\n'
        '\t\t<highlight this="{hl_comp}" id="highlight" docking="Center" component_anchor_point="0.50,0.50" priority="156" tooltipslocalised="true" uniqueguid="{hl_comp}" currentstate="{hl_state}" defaultstate="{hl_state}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{hl_ci}" uniqueguid="{hl_ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{hl_state}" name="default" width="10" height="20" uniqueguid="{hl_state}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{hl_img}" uniqueguid="{hl_img}" componentimage="{hl_ci}" width="10" height="20" colour="#F4EBD655" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</default>\n'
        '\t\t\t</states>\n'
        '\t\t</highlight>\n'
        '\t</components>\n'
        '</layout>\n'
    ).format(
        root=root, root_state=root_state, comp=comp, active_state=active_state,
        ci=ci, img_outer=img_outer, img_inner=img_inner,
        hl_comp=hl_comp, hl_state=hl_state, hl_ci=hl_ci, hl_img=hl_img,
    )
    write("input.twui.xml", content)


# ---------------- 纯文本标签 ----------------

def gen_text_only(filename, elem_id, width, height, size, colour, fontcat, offset, align="Left"):
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{state}" defaultstate="{state}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="{state}" name="NewState" uniqueguid="{state}" width="{w}" height="{h}" interactive="false">\n'
        '{text}\n'
        '\t\t\t\t</newstate>\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(
        elem=elem_id, comp=comp, state=state, w=width, h=height,
        text=component_text(size, colour, align, fontcat, offset),
    )
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


def main():
    # 1. 容器背景
    gen_image_static("panel.twui.xml", "legion_mg_panel", 1000, 680,
                     "ui/skins/default/legion_manager_panel_bg.png",
                     interactive=True, margin="18.00,18.00,18.00,18.00")
    gen_image_static("header.twui.xml", "legion_mg_header", 998, 50,
                     "ui/skins/default/legion_manager_header_bg.png",
                     interactive=False,
                     text_spec=(16, "#EFE0BDFF", "Left", "body_14", "14.00,8.00"))
    gen_image_static("footer.twui.xml", "legion_mg_footer", 998, 42,
                     "ui/skins/default/legion_manager_footer_bg.png",
                     interactive=False)
    gen_image_static("subrow_commander.twui.xml", "legion_mg_subrow_commander", 944, 126,
                     "ui/skins/default/legion_manager_card_commander.png",
                     interactive=False, margin="8.00,12.00,8.00,12.00")
    gen_smoke_top()

    # 2. 交互控件
    gen_row()
    gen_subrow()
    gen_button()
    gen_icon_button()
    gen_header_icon_btn()
    gen_close_icon_btn()
    gen_input()

    # 3. 进度条、头像框、胶囊
    gen_double_rect_static("bar_bg.twui.xml", "legion_mg_bar_bg", 144, 8, "#362D20FF", "#0F0D0AFF")
    gen_image_static("bar_fill_hp.twui.xml", "legion_mg_bar_fill_hp", 142, 6,
                     "ui/skins/default/legion_manager_bar_hp_fill.png")
    gen_image_static("bar_fill_ap.twui.xml", "legion_mg_bar_fill_ap", 142, 6,
                     "ui/skins/default/legion_manager_bar_ap_fill.png")
    gen_text_only("bar_label.twui.xml", "legion_mg_bar_label", 44, 18,
                  12, "#DDD0B6FF", "body_12", "0.00,0.00", align="Right")

    gen_double_rect_static("portrait_frame.twui.xml", "legion_mg_portrait_frame", 54, 62, "#544632FF", "#110E0AFF", clipchildren=True)
    gen_image_static("portrait_frame_gold.twui.xml", "legion_mg_portrait_frame_gold", 54, 62,
                     "ui/skins/default/legion_manager_portrait_gold_border.png")

    gen_image_static("pill_stance.twui.xml", "legion_mg_pill_stance", 56, 20,
                     "ui/skins/default/legion_manager_pill_stance.png",
                     margin="3.00,5.00,3.00,5.00",
                     text_spec=(11, "#D6B97EFF", "Center", "body_12", "4.00,4.00"))
    gen_image_static("pill_cmd.twui.xml", "legion_mg_pill_cmd", 96, 22,
                     "ui/skins/default/legion_manager_pill_cmd.png",
                     margin="4.00,10.00,4.00,10.00",
                     text_spec=(12, "#B8D49EFF", "Center", "body_12", "8.00,8.00"))
    gen_image_static("pill_leader.twui.xml", "legion_mg_pill_leader", 40, 18,
                     "ui/skins/default/legion_manager_pill_leader.png",
                     margin="3.00,5.00,3.00,5.00",
                     text_spec=(11, "#F2D388FF", "Center", "body_12", "3.00,3.00"))

    # 4. 分隔线、图标与文字标签
    gen_image_static("accent.twui.xml", "legion_mg_accent", 520, 2,
                     "ui/skins/default/legion_manager_hdivider.png")
    gen_image_static("vline.twui.xml", "legion_mg_vline", 2, 108,
                     "ui/skins/default/legion_manager_vdivider.png")
    gen_image_static("icon.twui.xml", "legion_mg_icon", 32, 32,
                     "ui/skins/default/1x1_blank_white.png")

    gen_text_only("label.twui.xml", "legion_mg_label", 360, 24,
                  13, "#BFA77AFF", "body_12", "2.00,2.00")
    gen_text_only("badge_label.twui.xml", "legion_mg_badge_label", 320, 24,
                  14, "#F4EBD6FF", "body_14", "2.00,2.00")
    gen_text_only("value_label.twui.xml", "legion_mg_value_label", 320, 22,
                  12, "#C8B99DFF", "body_12", "2.00,2.00")
    gen_text_only("muted_label.twui.xml", "legion_mg_muted_label", 320, 20,
                  11, "#8E7D60FF", "body_12", "2.00,2.00")

    print("Generated 28 twui templates in", OUT_DIR)


if __name__ == "__main__":
    main()
